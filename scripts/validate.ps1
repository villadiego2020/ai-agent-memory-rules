[CmdletBinding()]
param(
    [string]$RepositoryRoot = '',
    [switch]$Installed,
    [ValidateSet('Codex', 'Claude')]
    [string]$Platform = 'Codex',
    [string]$CodexHome = '',
    [string]$CodexSkillsHome = '',
    [string]$ClaudeHome = '',
    [string]$ProjectPath = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib/MemoryRules.Common.ps1')

$resolvedRepositoryRoot = if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    Get-MemoryRulesRepositoryRoot -CallingScriptRoot $PSScriptRoot
} else {
    [System.IO.Path]::GetFullPath($RepositoryRoot)
}
$failures = [System.Collections.Generic.List[string]]::new()

function Add-ValidationFailure {
    param([Parameter(Mandatory)][string]$Message)
    $failures.Add($Message)
}

function Test-RequiredPath {
    param(
        [Parameter(Mandatory)][string]$RelativePath,
        [ValidateSet('Leaf', 'Container')]
        [string]$PathType = 'Leaf'
    )

    $path = Join-Path $resolvedRepositoryRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType $PathType)) {
        Add-ValidationFailure -Message "Missing required $PathType path: $RelativePath"
    }
}

function Test-MemoryIndexMapping {
    param(
        [Parameter(Mandatory)][string[]]$IndexPaths,
        [Parameter(Mandatory)][string]$IndexDisplayName,
        [Parameter(Mandatory)][string]$DetailDirectory,
        [Parameter(Mandatory)][string]$RelativeDirectory
    )

    $existingIndexPaths = @($IndexPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    if ($existingIndexPaths.Count -eq 0) {
        return
    }
    if (-not (Test-Path -LiteralPath $DetailDirectory -PathType Container)) {
        return
    }

    $escapedDirectory = [regex]::Escape($RelativeDirectory)
    $indexLinks = @(
        foreach ($indexPath in $existingIndexPaths) {
            $indexItem = Get-Item -LiteralPath $indexPath -Force
            if (($indexItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                continue
            }

            $indexContent = Get-Content -LiteralPath $indexPath -Raw
            [regex]::Matches($indexContent, "(?i)\[([^\]]+)\]\((?:\./)?$escapedDirectory/([^)]+\.md)\)") |
                ForEach-Object {
                    [pscustomobject]@{
                        Label = $_.Groups[1].Value.Trim()
                        FileName = $_.Groups[2].Value
                    }
                }
        }
    )
    $detailFileNames = @(
        Get-ChildItem -LiteralPath $DetailDirectory -Filter '*.md' -File |
            ForEach-Object Name
    )
    foreach ($detailFileName in $detailFileNames) {
        $matchingLinks = @($indexLinks | Where-Object { $_.FileName -eq $detailFileName })
        if ($matchingLinks.Count -eq 0) {
            Add-ValidationFailure -Message "$IndexDisplayName does not index $RelativeDirectory/$detailFileName. Add one [detail] link."
            continue
        }

        $primaryLinks = @($matchingLinks | Where-Object { $_.Label -eq 'detail' })
        if ($primaryLinks.Count -gt 1) {
            Add-ValidationFailure -Message "$IndexDisplayName contains $($primaryLinks.Count) primary [detail] links to $RelativeDirectory/$detailFileName; keep exactly one."
        }
    }
    foreach ($linkedFileName in @($indexLinks | ForEach-Object FileName | Sort-Object -Unique)) {
        if ($linkedFileName -notin $detailFileNames) {
            Add-ValidationFailure -Message "$IndexDisplayName links to a missing file: $RelativeDirectory/$linkedFileName"
        }
    }
}

foreach ($requiredFile in @(
    'README.md',
    'RULES.md',
    'codex/AGENTS.md',
    'codex/hooks.fragment.json',
    'codex/hooks/load-project-memory.ps1',
    'templates/memory/MEMORY.md',
    'templates/memory/user_and_feedback.md',
    'templates/memory/project_open_work.md',
    'templates/memory/project_archive.md',
    'scripts/install.ps1',
    'scripts/initialize-memory.ps1',
    'scripts/migrate-memory.ps1',
    'scripts/validate.ps1',
    'scripts/uninstall.ps1',
    'scripts/lib/MemoryRules.Common.ps1',
    'skills/game-workflow/SKILL.md',
    'skills/agent-coordination/SKILL.md',
    'skills/agent-coordination/model-policy.json',
    'skills/agent-coordination/references/playbooks.md',
    'skills/agent-coordination/references/principles.md',
    'skills/agent-coordination/references/worker-brief.md',
    'skills/agent-coordination/references/commands.md',
    'skills/agent-coordination/scripts/coordination.ps1',
    'skills/agent-coordination/scripts/orchestrate.ps1',
    'skills/agent-coordination/scripts/lib/Coordination.Common.ps1',
    'skills/agent-coordination/scripts/lib/Invoke-AgentCli.ps1',
    'skills/agent-coordination/scripts/lib/Invoke-ScriptEntry.ps1',
    'skills/agent-coordination/schemas/task.schema.json',
    'skills/agent-coordination/schemas/handoff.schema.json',
    'skills/agent-coordination/schemas/checks.schema.json',
    'skills/agent-coordination/schemas/result.schema.json',
    'scripts/orchestrate.ps1',
    'tests/integration.ps1',
    'coordination/README.md',
    'coordination/task.schema.json',
    'coordination/handoff.schema.json',
    'coordination/adapters/claude.md',
    'coordination/adapters/codex.md',
    'scripts/coordination.ps1',
    'tests/coordination.ps1'
)) {
    Test-RequiredPath -RelativePath $requiredFile
}

$coordinationSkillRoot = Join-Path $resolvedRepositoryRoot 'skills/agent-coordination'
$coordinationSkillPath = Join-Path $coordinationSkillRoot 'SKILL.md'
if (Test-Path -LiteralPath $coordinationSkillPath -PathType Leaf) {
    $coordinationSkillContent = Get-Content -LiteralPath $coordinationSkillPath -Raw
    if ($coordinationSkillContent -notmatch '(?s)\A---\r?\n.*?\r?\n---' -or $coordinationSkillContent -notmatch '(?m)^name:\s*agent-coordination\s*$' -or $coordinationSkillContent -notmatch '(?m)^description:\s*\S.+$') {
        Add-ValidationFailure -Message 'Invalid agent-coordination skill frontmatter.'
    }
    foreach ($reference in [regex]::Matches($coordinationSkillContent, 'references/[A-Za-z0-9._/-]+\.md')) {
        $referencePath = Join-Path $coordinationSkillRoot $reference.Value
        if (-not (Test-MemoryPathInsideRoot -Path $referencePath -Root $coordinationSkillRoot) -or -not (Test-Path -LiteralPath $referencePath -PathType Leaf)) {
            Add-ValidationFailure -Message "Invalid agent-coordination reference: $($reference.Value)"
        }
    }
}
foreach ($requiredDirectory in @(
    'templates/memory/work',
    'templates/memory/archive',
    'templates/memory/analysis',
    'codex/agents'
)) {
    Test-RequiredPath -RelativePath $requiredDirectory -PathType Container
}

$skillRoot = Join-Path $resolvedRepositoryRoot 'skills/game-workflow'
$skillPath = Join-Path $skillRoot 'SKILL.md'
if (Test-Path -LiteralPath $skillPath -PathType Leaf) {
    $skillContent = Get-Content -LiteralPath $skillPath -Raw
    if ($skillContent -notmatch '(?s)\A---\r?\n.*?\r?\n---') {
        Add-ValidationFailure -Message 'game-workflow requires YAML frontmatter.'
    }
    foreach ($fieldPattern in @('(?m)^name:\s*game-workflow\s*$', '(?m)^description:\s*\S.+$')) {
        if ($skillContent -notmatch $fieldPattern) { Add-ValidationFailure -Message "Invalid game-workflow skill field: $fieldPattern" }
    }
    foreach ($reference in [regex]::Matches($skillContent, 'references/[A-Za-z0-9._/-]+\.md')) {
        $referencePath = Join-Path $skillRoot $reference.Value
        if (-not (Test-MemoryPathInsideRoot -Path $referencePath -Root $skillRoot) -or -not (Test-Path -LiteralPath $referencePath -PathType Leaf)) {
            Add-ValidationFailure -Message "Invalid skill reference: $($reference.Value)"
        }
    }
}

$agentsPath = Join-Path $resolvedRepositoryRoot 'codex/AGENTS.md'
if (Test-Path -LiteralPath $agentsPath -PathType Leaf) {
    $agentsBytes = ([System.Text.Encoding]::UTF8).GetByteCount([System.IO.File]::ReadAllText($agentsPath))
    if ($agentsBytes -ge 24576) {
        Add-ValidationFailure -Message "codex/AGENTS.md is $agentsBytes bytes; it must stay below 24576 bytes."
    }
}

$expectedClaudeAgentNames = @(
    '3d-animator', '3d-modeller', '3d-rigger', '3d-sculptor',
    'backend-architect', 'game-architect', 'network-expert', 'project-manager',
    'system-planner', 'system-tester', 'unity-expert', 'uxui-expert', 'web-expert'
)
$expectedCodexAgentNames = @($expectedClaudeAgentNames) + @('computer-operator', 'image-creator') | Sort-Object
$readOnlyAgentNames = @(
    'backend-architect',
    'game-architect',
    'network-expert',
    'project-manager',
    'system-planner',
    'uxui-expert'
)
$agentFiles = @(Get-ChildItem -LiteralPath (Join-Path $resolvedRepositoryRoot 'codex/agents') -Filter '*.toml' -File -ErrorAction SilentlyContinue)
if ($agentFiles.Count -ne $expectedCodexAgentNames.Count) {
    Add-ValidationFailure -Message "Expected $($expectedCodexAgentNames.Count) Codex agent files, found $($agentFiles.Count)."
}
foreach ($agentName in $expectedCodexAgentNames) {
    $agentPath = Join-Path $resolvedRepositoryRoot "codex/agents/$agentName.toml"
    if (-not (Test-Path -LiteralPath $agentPath -PathType Leaf)) {
        Add-ValidationFailure -Message "Missing Codex agent: $agentName"
        continue
    }

    $agentContent = Get-Content -LiteralPath $agentPath -Raw
    foreach ($requiredField in @('name', 'description', 'developer_instructions')) {
        if ($agentContent -notmatch "(?m)^$requiredField\s*=") {
            Add-ValidationFailure -Message "$agentName.toml is missing required field '$requiredField'."
        }
    }
    if ($agentContent -notmatch "(?m)^name\s*=\s*`"$([regex]::Escape($agentName))`"\s*$") {
        Add-ValidationFailure -Message "$agentName.toml has a name that does not match its filename."
    }
    if ($agentContent -notmatch '(?im)^model\s*=\s*"gpt-6(?:-luna|\.1-terra|\.2-sol|\.3-astra)"') {
        Add-ValidationFailure -Message "$agentName.toml must select a supported GPT-6 model."
    }
    if ($agentContent -notmatch '(?im)^model_reasoning_effort\s*=\s*"(?:low|medium|high|xhigh|max|ultra)"') {
        Add-ValidationFailure -Message "$agentName.toml must select a supported reasoning effort."
    }
    if ($agentName -in $readOnlyAgentNames -and $agentContent -notmatch '(?m)^sandbox_mode\s*=\s*"read-only"\s*$') {
        Add-ValidationFailure -Message "$agentName.toml must enforce a read-only sandbox."
    }
    if ($agentContent -notmatch '<project-root>/\.agent-memory' -or $agentContent -notmatch 'read-only') {
        Add-ValidationFailure -Message "$agentName.toml must use project-local .agent-memory as read-only context."
    }
}

$claudeAgentFiles = @(Get-ChildItem -LiteralPath (Join-Path $resolvedRepositoryRoot 'agents') -Filter '*.md' -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'README.md')
if ($claudeAgentFiles.Count -ne $expectedClaudeAgentNames.Count) {
    Add-ValidationFailure -Message "Expected $($expectedClaudeAgentNames.Count) Claude agent files, found $($claudeAgentFiles.Count)."
}
foreach ($agentName in $expectedClaudeAgentNames) {
    $claudeAgentPath = Join-Path $resolvedRepositoryRoot "agents/$agentName.md"
    if (-not (Test-Path -LiteralPath $claudeAgentPath -PathType Leaf)) {
        Add-ValidationFailure -Message "Missing Claude agent: $agentName"
        continue
    }
    $claudeAgentContent = Get-Content -LiteralPath $claudeAgentPath -Raw
    if ($claudeAgentContent -notmatch '<project-root>/\.agent-memory/' -or $claudeAgentContent -notmatch 'อ่านอย่างเดียว') {
        Add-ValidationFailure -Message "$agentName.md must use project-local .agent-memory as read-only context."
    }
    if ($claudeAgentContent -notmatch '(?m)^model:\s*(?:haiku|sonnet|opus|claude-opus-5-6|fable)\s*$') {
        Add-ValidationFailure -Message "$agentName.md must select a supported Claude model alias or ID."
    }
    if ($claudeAgentContent -match '(?m)^effort:' -and $claudeAgentContent -notmatch '(?m)^effort:\s*(?:low|medium|high|xhigh|max)\s*$') {
        Add-ValidationFailure -Message "$agentName.md must select a supported effort level."
    }
}

$commitConventionLines = @(
    'Work files and Memory must be separate commits by default.',
    'Follow the project''s commit message convention when one is defined. Otherwise, write a concise, action-oriented subject that describes the change, without a required type prefix.',
    'Use a subject that describes the update for commits containing only `.agent-memory/**`, for example `Record Unity verification results`.',
    'Keep unrelated changes in separate commits.',
    'Commit Memory to the current project repository and branch.',
    'Push follows the current project''s normal authorization and policy. Never auto-push merely because Memory changed.'
)
foreach ($rulesRelativePath in @('README.md', 'RULES.md', 'codex/AGENTS.md')) {
    $rulesContent = Get-Content -LiteralPath (Join-Path $resolvedRepositoryRoot $rulesRelativePath) -Raw
    foreach ($commitConventionLine in $commitConventionLines) {
        if (-not $rulesContent.Contains($commitConventionLine)) {
            Add-ValidationFailure -Message "$rulesRelativePath is missing a required commit convention line: $commitConventionLine"
        }
    }
}

$fragmentPath = Join-Path $resolvedRepositoryRoot 'codex/hooks.fragment.json'
if (Test-Path -LiteralPath $fragmentPath -PathType Leaf) {
    try {
        $fragment = Get-Content -LiteralPath $fragmentPath -Raw | ConvertFrom-Json
        if (-not $fragment.hooks.SessionStart -or -not $fragment.hooks.SubagentStart) {
            Add-ValidationFailure -Message 'Hook fragment must define SessionStart and SubagentStart.'
        }
        if ([string]@($fragment.hooks.SessionStart)[0].matcher -ne 'startup|resume|clear|compact') {
            Add-ValidationFailure -Message 'SessionStart matcher must cover startup, resume, clear, and compact.'
        }
    } catch {
        Add-ValidationFailure -Message "codex/hooks.fragment.json is invalid JSON: $($_.Exception.Message)"
    }
}

$parser = [System.Management.Automation.Language.Parser]
$forbiddenInvokeCommand = 'Invoke' + '-Expression'
$recursiveRemovalPattern = '(?i)Remove' + '-Item[^\r\n]*-Recurse'
$powershellFiles = @(
    Get-ChildItem -LiteralPath (Join-Path $resolvedRepositoryRoot 'scripts') -Filter '*.ps1' -File -Recurse
) + @(
    Get-ChildItem -LiteralPath (Join-Path $resolvedRepositoryRoot 'tests') -Filter '*.ps1' -File -Recurse
)
$powershellFiles |
    ForEach-Object {
        $tokens = $parseErrors = $null
        $parser::ParseFile($_.FullName, [ref]$tokens, [ref]$parseErrors) | Out-Null
        foreach ($parseError in $parseErrors) {
            Add-ValidationFailure -Message "$($_.FullName): $($parseError.Message)"
        }
        $scriptContent = Get-Content -LiteralPath $_.FullName -Raw
        if ($scriptContent -match [regex]::Escape($forbiddenInvokeCommand)) {
            Add-ValidationFailure -Message "$($_.FullName) uses forbidden dynamic command evaluation."
        }
        if ($scriptContent -match $recursiveRemovalPattern) {
            Add-ValidationFailure -Message "$($_.FullName) uses recursive deletion."
        }
    }

$legacyRuntimePatterns = @(
    ('\.codex' + '[/\\]projects'),
    ('\.claude' + '[/\\]projects'),
    ('CODEX_HOME' + '[/\\]projects'),
    ('CLAUDE_HOME' + '[/\\]projects'),
    ('ConvertTo-Memory' + 'ProjectKey'),
    ('claude-' + 'memory'),
    ('claude-' + 'agents'),
    ('C:\\Users\\' + '[^<\\\s]+')
)
$legacyScanFiles = @(Get-ChildItem -LiteralPath $resolvedRepositoryRoot -Recurse -File) |
    Where-Object {
        $relativePath = $_.FullName.Substring($resolvedRepositoryRoot.Length).TrimStart('\', '/')
        $relativePath -notmatch '^(?i:tests)[/\\]' -and
        $relativePath -ne 'scripts\migrate-memory.ps1' -and
        $relativePath -ne 'scripts/migrate-memory.ps1' -and
        $relativePath -notmatch '^(?i:\.git)[/\\]'
    }
foreach ($scanFile in $legacyScanFiles) {
    $relativePath = $scanFile.FullName.Substring($resolvedRepositoryRoot.Length).TrimStart('\', '/') -replace '\\', '/'
    if ($relativePath -ceq '.agents/skills/impeccable/scripts/bin/windows-x64/impeccable.exe') {
        # The official engine-v0.1.27 asset embeds Rust dependency paths from its release runner.
        $releaseHash = 'ba9627d4552bca5666020624d8e994aea8b8b44c46b995e18b5babad0f431fc8'
        $engineStream = [IO.File]::OpenRead($scanFile.FullName)
        try {
            $digest = [Security.Cryptography.SHA256]::Create()
            try { $engineHash = [BitConverter]::ToString($digest.ComputeHash($engineStream)).Replace('-', '') }
            finally { $digest.Dispose() }
        } finally { $engineStream.Dispose() }
        if ($engineHash -eq $releaseHash) { continue }
        Add-ValidationFailure -Message "Vendored Impeccable engine does not match the verified release digest: $relativePath"
    }
    $scanContent = Get-Content -LiteralPath $scanFile.FullName -Raw -ErrorAction SilentlyContinue
    foreach ($legacyPattern in $legacyRuntimePatterns) {
        if ($scanContent -match $legacyPattern) {
            Add-ValidationFailure -Message "Legacy or personal runtime path found outside migration/tests: $relativePath"
            break
        }
    }
}

$archiveTemplatePath = Join-Path $resolvedRepositoryRoot 'templates/memory/project_archive.md'
if (Test-Path -LiteralPath $archiveTemplatePath -PathType Leaf) {
    $archiveTemplate = Get-Content -LiteralPath $archiveTemplatePath -Raw
    foreach ($heading in @('BUGS', 'IMPROVE / OPTIMIZE', 'REFACTOR', 'FEATURE', 'ANALYSIS')) {
        if ($archiveTemplate -notmatch "(?m)^# $([regex]::Escape($heading))\s*$") {
            Add-ValidationFailure -Message "Archive template is missing exact heading '$heading'."
        }
    }
}

if (-not [string]::IsNullOrWhiteSpace($ProjectPath)) {
    $requestedProjectPath = Get-MemoryCanonicalPath -Path $ProjectPath
    if (-not (Test-Path -LiteralPath $requestedProjectPath -PathType Container)) {
        Add-ValidationFailure -Message "Project path does not exist or is not a directory: $requestedProjectPath"
    } else {
        $projectRoot = Get-MemoryProjectRoot -WorkingDirectory $requestedProjectPath
        $memoryRoot = Join-Path $projectRoot '.agent-memory'
        if (-not (Test-Path -LiteralPath $memoryRoot -PathType Container)) {
            Add-ValidationFailure -Message "Project Memory is not initialized: $memoryRoot"
        } else {
            try {
                Assert-MemoryPathIsNotReparsePoint -Path $memoryRoot -Purpose 'Project Memory directory'
            } catch {
                Add-ValidationFailure -Message $_.Exception.Message
            }

            foreach ($requiredIndex in @('MEMORY.md', 'user_and_feedback.md', 'project_open_work.md', 'project_archive.md')) {
                $indexPath = Join-Path $memoryRoot $requiredIndex
                if (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) {
                    Add-ValidationFailure -Message "Project Memory is missing required index: $indexPath"
                    continue
                }
                try {
                    Assert-MemoryPathIsNotReparsePoint -Path $indexPath -Purpose 'Project Memory index'
                } catch {
                    Add-ValidationFailure -Message $_.Exception.Message
                }
            }
            foreach ($requiredDetailDirectory in @('work', 'archive', 'analysis')) {
                $detailPath = Join-Path $memoryRoot $requiredDetailDirectory
                if (-not (Test-Path -LiteralPath $detailPath -PathType Container)) {
                    Add-ValidationFailure -Message "Project Memory is missing required directory: $detailPath"
                }
            }

            $openIndexPath = Join-Path $memoryRoot 'project_open_work.md'
            $archiveIndexPath = Join-Path $memoryRoot 'project_archive.md'
            $workDirectory = Join-Path $memoryRoot 'work'
            $archiveIndexPaths = @()
            $currentArchiveIndexItem = Get-Item -LiteralPath $archiveIndexPath -Force -ErrorAction SilentlyContinue
            if ($currentArchiveIndexItem -and -not (($currentArchiveIndexItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
                $archiveIndexPaths += $currentArchiveIndexItem.FullName
            }
            foreach ($annualIndexItem in @(Get-ChildItem -LiteralPath $memoryRoot -Filter 'project_archive_*.md' -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
                if ($annualIndexItem.PSIsContainer) {
                    Add-ValidationFailure -Message "Annual project archive index is not a file: $($annualIndexItem.FullName)"
                    continue
                }
                if (($annualIndexItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    Add-ValidationFailure -Message "Annual project archive index cannot be a symbolic link or reparse point: $($annualIndexItem.FullName)"
                    continue
                }
                if (-not (Test-MemoryPathInsideRoot -Path $annualIndexItem.FullName -Root $memoryRoot)) {
                    Add-ValidationFailure -Message "Annual project archive index escaped the project Memory directory: $($annualIndexItem.FullName)"
                    continue
                }
                $archiveIndexPaths += $annualIndexItem.FullName
            }

            if ($currentArchiveIndexItem -and $currentArchiveIndexItem.FullName -in $archiveIndexPaths) {
                $projectArchiveContent = Get-Content -LiteralPath $archiveIndexPath -Raw
                foreach ($heading in @('BUGS', 'IMPROVE / OPTIMIZE', 'REFACTOR', 'FEATURE', 'ANALYSIS')) {
                    if ($projectArchiveContent -notmatch "(?m)^#{1,2} $([regex]::Escape($heading))\s*$") {
                        Add-ValidationFailure -Message "Project archive is missing exact heading '$heading': $archiveIndexPath"
                    }
                }
            }
            Test-MemoryIndexMapping -IndexPaths @($openIndexPath) -IndexDisplayName 'project_open_work.md' -DetailDirectory $workDirectory -RelativeDirectory 'work'
            Test-MemoryIndexMapping -IndexPaths $archiveIndexPaths -IndexDisplayName 'project_archive.md and annual indexes' -DetailDirectory (Join-Path $memoryRoot 'archive') -RelativeDirectory 'archive'
            Test-MemoryIndexMapping -IndexPaths $archiveIndexPaths -IndexDisplayName 'project_archive.md and annual indexes' -DetailDirectory (Join-Path $memoryRoot 'analysis') -RelativeDirectory 'analysis'

            if (Test-Path -LiteralPath $workDirectory -PathType Container) {
                foreach ($workFile in @(Get-ChildItem -LiteralPath $workDirectory -Filter '*.md' -File)) {
                    $workContent = Get-Content -LiteralPath $workFile.FullName -Raw
                    if ($workContent -notmatch '(?m)^\*\*Ready status:\*\* (?:Ready|BLOCKED - waiting for [^\r\n]+)\r?$') {
                        Add-ValidationFailure -Message "Open work file is missing a valid Ready status line: $($workFile.FullName)"
                    }
                }
            }
        }
    }
}

if ($Installed) {
    $configurationHome = if ($Platform -eq 'Codex') {
        Get-CodexConfigurationHome -OverridePath $CodexHome
    } else {
        Get-ClaudeConfigurationHome -OverridePath $ClaudeHome
    }
    $manifestPath = Join-Path $configurationHome '.ai-agent-memory-rules/install-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        Add-ValidationFailure -Message "Installation manifest not found: $manifestPath"
    } else {
        try {
            Assert-MemoryPathIsNotReparsePoint -Path $manifestPath -Purpose 'Installation manifest'
            Assert-ManagedParentPathsSafe -Path $manifestPath
            $manifest = [System.IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
            if ($manifest.tool -ne 'ai-agent-memory-rules' -or $manifest.platform -ne $Platform -or
                $manifest.mode -notin @('Link', 'Copy') -or $manifest.managedFiles -isnot [array]) {
                throw "Expected a $Platform installation manifest with a supported mode and managed file list."
            }

            $pathComparer = if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) {
                [System.StringComparer]::OrdinalIgnoreCase
            } else {
                [System.StringComparer]::Ordinal
            }
            $recordsByTarget = [System.Collections.Generic.Dictionary[string, object]]::new($pathComparer)
            foreach ($record in $manifest.managedFiles) {
                if ($record.target -isnot [string] -or -not [System.IO.Path]::IsPathRooted($record.target)) {
                    throw 'Expected an absolute managed target path.'
                }
                $target = Get-MemoryCanonicalPath -Path $record.target
                if ($recordsByTarget.ContainsKey($target)) {
                    throw "Duplicate managed target: $target"
                }
                $recordsByTarget.Add($target, $record)
            }

            $expectedFiles = Get-MemoryRulesManagedFiles -SelectedPlatform $Platform -RepositoryRoot $resolvedRepositoryRoot -ConfigurationHome $configurationHome -CodexSkillsHome $CodexSkillsHome
            foreach ($expectedFile in $expectedFiles) {
                $target = Get-MemoryCanonicalPath -Path $expectedFile.Target
                if (-not $recordsByTarget.ContainsKey($target)) {
                    Add-ValidationFailure -Message "Expected installed file is not managed: $target"
                    continue
                }
                $record = $recordsByTarget[$target]
                $null = $recordsByTarget.Remove($target)
                Assert-ManagedParentPathsSafe -Path $target
                if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
                    Add-ValidationFailure -Message "Installed managed file is missing: $target"
                    continue
                }
                if ($manifest.mode -eq 'Link' -and (Get-ManagedFileOverlayPath -ManagedFile $expectedFile)) {
                    Add-ValidationFailure -Message "Link mode cannot include the local rules overlay: $($expectedFile.Overlay)"
                }
                if (-not (Test-ManagedFileCurrent -ManagedFile $expectedFile -InstallMode $manifest.mode)) {
                    Add-ValidationFailure -Message "Installed managed file does not match the current repository or local overlay: $target"
                    continue
                }
                # Link mode follows the current source automatically, so its historical hash can differ.
                if ($manifest.mode -eq 'Copy' -and (Get-FileSha256 -Path $target) -ne [string]$record.installedHash) {
                    Add-ValidationFailure -Message "Installed managed file does not match its manifest hash: $target"
                }
            }
            foreach ($unexpectedTarget in $recordsByTarget.Keys) {
                Add-ValidationFailure -Message "Manifest contains a target outside the current managed file list: $unexpectedTarget"
            }

            if ($Platform -eq 'Codex') {
                $installedHooksPath = Join-Path $configurationHome 'hooks.json'
                if (-not (Test-Path -LiteralPath $installedHooksPath -PathType Leaf)) {
                    Add-ValidationFailure -Message "Installed Codex hooks file is missing: $installedHooksPath"
                } else {
                    $installedHooks = Get-Content -LiteralPath $installedHooksPath -Raw | ConvertFrom-Json
                    foreach ($eventName in @('SessionStart', 'SubagentStart')) {
                        $managedHandlerCount = @(
                            @($installedHooks.hooks.$eventName).hooks |
                                Where-Object { [string]$_.statusMessage -like '*(ai-agent-memory-rules)*' }
                        ).Count
                        if ($managedHandlerCount -ne 1) {
                            Add-ValidationFailure -Message "Installed hooks must contain one managed $eventName handler; found $managedHandlerCount."
                        }
                    }
                }
            }
        } catch {
            Add-ValidationFailure -Message "Installation manifest is invalid: $($_.Exception.Message)"
        }
    }
}

if ($failures.Count -gt 0) {
    Write-Error ("Validation failed:`n- " + ($failures -join "`n- "))
    exit 1
}

Write-Host "Validation passed for '$resolvedRepositoryRoot'."
if ($Installed) {
    Write-Host "$Platform installation validation passed."
}
