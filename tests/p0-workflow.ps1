[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "workflow-reliability-$([guid]::NewGuid().ToString('N'))"
$sourceRoot = Join-Path $fixtureRoot 'source'
$codexHome = Join-Path $fixtureRoot 'codex'
$codexSkills = Join-Path $fixtureRoot 'codex-skills'
$claudeHome = Join-Path $fixtureRoot 'claude'
$homeArguments = @('-CodexHome', $codexHome, '-CodexSkillsHome', $codexSkills, '-ClaudeHome', $claudeHome)
$powerShellPath = (Get-Process -Id $PID).Path
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-WorkflowScript {
    param([string]$Name, [string[]]$Arguments, [string[]]$ExpectedFailureTargets = @())

    $ErrorActionPreference = 'Continue'
    $scriptPath = Join-Path $sourceRoot "scripts/$Name.ps1"
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -File $scriptPath @homeArguments @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join [Environment]::NewLine
    Assert-True (($exitCode -ne 0) -eq ($ExpectedFailureTargets.Count -gt 0)) (
        "$Name $($Arguments -join ' ') unexpected exit $exitCode.$([Environment]::NewLine)$output"
    )
    # The Windows PowerShell error formatter can wrap inside long paths.
    $unwrappedOutput = $output.Replace('\', '/') -replace '\s+'
    foreach ($target in $ExpectedFailureTargets) {
        $portablePath = $target.Replace('\', '/') -replace '\s+'
        Assert-True ($unwrappedOutput.Contains($portablePath)) "Expected $Name to identify $target. Output: $output"
    }
}

function Test-InstalledSourceFreshness {
    New-Item -ItemType Directory -Path $sourceRoot, $codexHome | Out-Null
    $sourcePaths = 'README.md', 'RULES.md', 'agents', 'codex', 'coordination', 'scripts', 'skills', 'templates', 'tests'
    foreach ($relativePath in $sourcePaths) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $relativePath) -Destination $sourceRoot -Recurse
    }
    $overlayPath = Join-Path $codexHome 'AGENTS.local.md'
    $codexConfig = Join-Path $codexHome 'config.toml'
    $claudeSettings = Join-Path $claudeHome 'settings.json'
    New-Item -ItemType Directory -Path $claudeHome | Out-Null
    [IO.File]::WriteAllText($overlayPath, "- initial local rule`n", $utf8)
    $codexConfigContents = "# user configuration`n"
    $claudeSettingsContents = '{"env":{"EXAMPLE_SETTING":"user-owned"}}'
    [IO.File]::WriteAllText($codexConfig, $codexConfigContents, $utf8)
    [IO.File]::WriteAllText($claudeSettings, $claudeSettingsContents, $utf8)

    Invoke-WorkflowScript 'install' @('-Platform', 'Both', '-Mode', 'Copy')
    foreach ($platform in 'Codex', 'Claude') {
        Invoke-WorkflowScript 'validate' @('-Installed', '-Platform', $platform)
    }
    $policyRelative = 'agent-coordination/model-policy.json'
    $sourcePolicy = Join-Path $sourceRoot "skills/$policyRelative"
    $sourceCodexProfile = Join-Path $sourceRoot 'codex/agents/system-tester.toml'
    $sourceClaudeProfile = Join-Path $sourceRoot 'agents/system-tester.md'
    [IO.File]::AppendAllText($sourcePolicy, " `n", $utf8)
    [IO.File]::AppendAllText($sourceCodexProfile, "`n# current source profile`n", $utf8)
    [IO.File]::AppendAllText($sourceClaudeProfile, "`nCurrent source profile.`n", $utf8)
    $newSkillRelative = 'agent-coordination/references/current-source-fixture.md'
    [IO.File]::WriteAllText((Join-Path $sourceRoot "skills/$newSkillRelative"), 'Current source fixture.', $utf8)
    [IO.File]::WriteAllText($overlayPath, "- revised local rule`n", $utf8)

    $codexPolicy = Join-Path $codexSkills $policyRelative
    $claudeSkills = Join-Path $claudeHome 'skills'
    Invoke-WorkflowScript 'validate' @('-Installed', '-Platform', 'Codex') @(
        $codexPolicy, (Join-Path $codexHome 'agents/system-tester.toml'),
        (Join-Path $codexSkills $newSkillRelative), (Join-Path $codexHome 'AGENTS.md')
    )
    Invoke-WorkflowScript 'validate' @('-Installed', '-Platform', 'Claude') @(
        (Join-Path $claudeSkills $policyRelative), (Join-Path $claudeHome 'agents/system-tester.md'),
        (Join-Path $claudeSkills $newSkillRelative)
    )

    Invoke-WorkflowScript 'install' @('-Platform', 'Both', '-Mode', 'Copy', '-Force')
    foreach ($platform in 'Codex', 'Claude') {
        Invoke-WorkflowScript 'validate' @('-Installed', '-Platform', $platform)
    }
    Assert-True ([IO.File]::ReadAllText((Join-Path $codexHome 'AGENTS.md')).Contains('- revised local rule')) 'The reinstall did not apply the updated Codex overlay.'
    Assert-True ([IO.File]::ReadAllText($codexConfig) -ceq $codexConfigContents) 'The reinstall changed the user-owned Codex configuration.'
    Assert-True ([IO.File]::ReadAllText($claudeSettings) -ceq $claudeSettingsContents) 'The reinstall changed the user-owned Claude settings.'
    Write-Host 'Codex and Claude Copy installs reject stale policy, profiles and missing managed skill files. Codex rejects changed local rules. Both pass after sync.'
}

function Test-CliStdinBytes {
    . (Join-Path $repositoryRoot 'skills/agent-coordination/scripts/lib/Coordination.Common.ps1')
    . (Join-Path $repositoryRoot 'skills/agent-coordination/scripts/lib/Invoke-AgentCli.ps1')

    # Build the literal with character codes because Windows PowerShell reads BOM-less scripts as ANSI.
    $thai = -join ([char[]]@(0x0E20, 0x0E32, 0x0E29, 0x0E32, 0x0E44, 0x0E17, 0x0E22))
    $emoji = [char]::ConvertFromUtf32(0x1F680)
    $prompt = "$thai $emoji" + "`r`n" + 'second line without a trailing newline'
    $receiver = @'
$inputPipe = [Console]::OpenStandardInput()
$bytes = [IO.MemoryStream]::new()
try {
    $inputPipe.CopyTo($bytes)
    [Console]::Write([Convert]::ToBase64String($bytes.ToArray()))
} finally {
    $bytes.Dispose()
    $inputPipe.Dispose()
}
'@
    $previousInputEncoding = [Console]::InputEncoding
    try {
        foreach ($runtime in 'Codex', 'Claude') {
            $mockCLI = Join-Path $fixtureRoot "mock-$runtime.ps1"
            [IO.File]::WriteAllText($mockCLI, $receiver, $utf8)
            $schemaPath = Join-Path $repositoryRoot 'skills/agent-coordination/schemas/result.schema.json'
            $resultPath = Join-Path $fixtureRoot "$runtime.json"
            $model = [pscustomobject]@{ model = 'placeholder'; effort = 'medium' }
            $invocation = Get-CoordinationCliInvocation -Runtime $runtime -Phase 'analyze' -Model $model -Root $fixtureRoot -ResponsePath $resultPath -SchemaPath $schemaPath -CliPath $mockCLI
            foreach ($codePage in 437, 65001) {
                $selectedEncoding = [Text.Encoding]::GetEncoding($codePage)
                [Console]::InputEncoding = $selectedEncoding
                foreach ($inputText in @($prompt, '')) {
                    $expected = [Convert]::ToBase64String($utf8.GetBytes($inputText))
                    $result = Invoke-CoordinationProcess -Executable $invocation.executable -Arguments $invocation.arguments -WorkingDirectory $fixtureRoot -InputText $inputText -TimeoutSeconds 30
                    Assert-True (-not $result.timedOut -and $result.exitCode -eq 0) "$runtime mock CLI failed: $($result.stderr)"
                    Assert-True ($result.stdout -ceq $expected) (
                        "$runtime stdin differs on PowerShell $($PSVersionTable.PSVersion) with code page $codePage. Expected $expected, received $($result.stdout)."
                    )
                    Assert-True ([Console]::InputEncoding.Equals($selectedEncoding)) 'The runner changed the parent console input encoding.'
                }
            }
        }
    } finally {
        [Console]::InputEncoding = $previousInputEncoding
    }
    Write-Host 'Both CLI adapters send exact UTF-8 stdin bytes without a BOM or added newline, close empty stdin, and preserve the parent console encoding.'
}

try {
    Test-InstalledSourceFreshness
    Test-CliStdinBytes
} finally {
    if (Test-Path -LiteralPath $fixtureRoot) {
        $safePrefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        if (-not ([IO.Path]::GetFullPath($fixtureRoot).StartsWith($safePrefix, [StringComparison]::OrdinalIgnoreCase))) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $fixtureRoot -Recurse -Force | Sort-Object { $_.FullName.Length } -Descending | Remove-Item -Force
        Remove-Item -LiteralPath $fixtureRoot -Force
    }
}
