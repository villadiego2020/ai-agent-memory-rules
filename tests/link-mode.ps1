[CmdletBinding()]
param([switch]$RequireLink)

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "link-mode-$([guid]::NewGuid().ToString('N'))"
$sourceRoot = Join-Path $fixtureRoot 'source'
$codexHome = Join-Path $fixtureRoot 'codex'
$codexSkills = Join-Path $fixtureRoot 'codex-skills'
$claudeHome = Join-Path $fixtureRoot 'claude'
$powerShellPath = (Get-Process -Id $PID).Path
$utf8 = [Text.UTF8Encoding]::new($false)
$pathComparison = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Assert-PhysicalScratchPath([string]$Path) {
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        $item = Get-Item -LiteralPath $current -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Scratch directory or its parent is not a regular directory: $current"
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function Remove-FixtureContents([string]$Directory) {
    $resolved = [IO.Path]::GetFullPath($Directory)
    $root = [IO.Path]::GetFullPath($fixtureRoot)
    $prefix = $root + [IO.Path]::DirectorySeparatorChar
    if (-not ([string]::Equals($resolved, $root, $pathComparison) -or $resolved.StartsWith($prefix, $pathComparison))) {
        throw "Cleanup escaped the fixture: $resolved"
    }
    $item = Get-Item -LiteralPath $resolved -Force
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Refusing to traverse a linked cleanup directory: $resolved"
    }
    foreach ($entry in Get-ChildItem -LiteralPath $resolved -Force) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if ($entry.PSIsContainer -or $entry.LinkType -ne 'SymbolicLink') { throw "Unexpected linked cleanup entry: $($entry.FullName)" }
            # File.Delete removes the link itself, including a dangling file link.
            [IO.File]::Delete($entry.FullName)
        } elseif ($entry.PSIsContainer) {
            Remove-FixtureContents $entry.FullName
        } else {
            Remove-Item -LiteralPath $entry.FullName -Force
        }
    }
    [IO.Directory]::Delete($resolved, $false)
}

function Invoke-FixtureScript {
    param([string]$Name, [hashtable]$Options, [string]$ExpectedTarget)
    $arguments = @{
        CodexHome = $codexHome
        CodexSkillsHome = $codexSkills
        ClaudeHome = $claudeHome
    } + $Options
    $invocation = @{ file = (Join-Path $sourceRoot "scripts/$Name.ps1"); arguments = $arguments } | ConvertTo-Json -Depth 7 -Compress
    $payload = [Convert]::ToBase64String($utf8.GetBytes($invocation))
    $entry = @'
$ErrorActionPreference = 'Stop'
$ConfirmPreference = 'None'
$ProgressPreference = 'SilentlyContinue'
$request = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__INVOCATION__')) | ConvertFrom-Json
$parameters = @{}
foreach ($property in $request.arguments.PSObject.Properties) { $parameters[$property.Name] = $property.Value }
try {
    & $request.file @parameters
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
'@
    $encodedEntry = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($entry.Replace('__INVOCATION__', $payload)))
    $ErrorActionPreference = 'Continue'
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedEntry 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join [Environment]::NewLine
    Assert-True (($exitCode -ne 0) -eq [bool]$ExpectedTarget) "$Name unexpected exit $exitCode.`n$output"
    if ($ExpectedTarget) {
        # The Windows PowerShell native error formatter can wrap long paths.
        $unwrapped = $output.Replace('\', '/') -replace '\s+'
        $target = $ExpectedTarget.Replace('\', '/') -replace '\s+'
        Assert-True ($unwrapped.Contains($target)) "$Name did not identify the wrong link at $ExpectedTarget.`n$output"
    }
}

function Assert-FileLink([string]$Path, [string]$ExpectedSource) {
    $item = Get-Item -LiteralPath $Path -Force
    Assert-True ($item.LinkType -eq 'SymbolicLink' -and -not $item.PSIsContainer) "Managed path is not a file symbolic link: $Path"
    $targets = @($item.Target)
    Assert-True ($targets.Count -eq 1 -and [bool]$targets[0]) "Link does not report exactly one target: $Path"
    $target = $targets[0]
    if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $item.DirectoryName $target }
    Assert-True ([string]::Equals([IO.Path]::GetFullPath($target), [IO.Path]::GetFullPath($ExpectedSource), $pathComparison)) "Incorrect link target at $Path. Expected $ExpectedSource, got $target."
}

$ownsFixture = $false
try {
    Assert-PhysicalScratchPath $scratchRoot
    New-Item -ItemType Directory -Path $fixtureRoot | Out-Null
    $ownsFixture = $true
    $probeTarget = Join-Path $fixtureRoot 'probe.txt'
    $probeLink = Join-Path $fixtureRoot 'probe.link'
    [IO.File]::WriteAllText($probeTarget, 'link privilege probe', $utf8)
    try {
        New-Item -ItemType SymbolicLink -Path $probeLink -Target $probeTarget -ErrorAction Stop | Out-Null
    } catch {
        $missingPrivilege = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and
            ($_.FullyQualifiedErrorId -like 'NewItemSymbolicLinkElevationRequired,*' -or
             ($_.Exception.InnerException -is [ComponentModel.Win32Exception] -and $_.Exception.InnerException.NativeErrorCode -eq 1314)))
        if (-not $missingPrivilege) { throw }
        if ($RequireLink) { throw "Link Mode required, but symbolic-link creation needs Windows privilege in this PowerShell process. $($_.Exception.Message)" }
        Write-Host 'Link Mode SKIPPED: the Windows symbolic-link privilege probe was denied.'
        return
    }
    Assert-FileLink $probeLink $probeTarget
    [IO.File]::Delete($probeLink)
    [IO.File]::Delete($probeTarget)

    New-Item -ItemType Directory -Path $sourceRoot, $codexHome, $claudeHome | Out-Null
    foreach ($relativePath in 'README.md', 'RULES.md', 'agents', 'codex', 'coordination', 'scripts', 'skills', 'templates', 'tests') {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $relativePath) -Destination $sourceRoot -Recurse
    }
    $claudeSkills = Join-Path $claudeHome 'skills'
    $customCodex = Join-Path $codexSkills 'agent-coordination/custom-local.md'
    $customClaude = Join-Path $claudeSkills 'agent-coordination/custom-local.md'
    $codexConfig = Join-Path $codexHome 'config.toml'
    $claudeSettings = Join-Path $claudeHome 'settings.json'
    $hooksPath = Join-Path $codexHome 'hooks.json'
    $customFiles = @(
        @{ path = $customCodex; text = 'user-owned Codex skill customization' }
        @{ path = $customClaude; text = 'user-owned Claude skill customization' }
        @{ path = $codexConfig; text = "# user-owned Codex configuration`n" }
        @{ path = $claudeSettings; text = '{"env":{"LINK_FIXTURE":"user-owned"}}' }
    )
    foreach ($file in $customFiles) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $file.path) -Force | Out-Null
        [IO.File]::WriteAllText($file.path, $file.text, $utf8)
    }
    [IO.File]::WriteAllText($hooksPath, '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"fixture-hook","statusMessage":"custom-link-fixture"}]}]}}', $utf8)

    $cases = @(
        @{ platform = 'Codex'; home = $codexHome; skills = $codexSkills; rule = 'AGENTS.md' }
        @{ platform = 'Claude'; home = $claudeHome; skills = $claudeSkills; rule = 'CLAUDE.md' }
    )
    $sharedFile = 'agent-coordination/references/commands.md'
    $expectedSource = Join-Path $sourceRoot "skills/$sharedFile"
    Invoke-FixtureScript 'install' @{ Platform = 'Both'; Mode = 'Link' }
    foreach ($case in $cases) {
        $case.manifest = Join-Path $case.home '.ai-agent-memory-rules/install-manifest.json'
        $case.before = [IO.File]::ReadAllText($case.manifest)
        $case.target = Join-Path $case.skills $sharedFile
        $manifest = $case.before | ConvertFrom-Json
        Assert-True ($manifest.mode -eq 'Link' -and $manifest.platform -eq $case.platform -and $manifest.managedFiles.Count -gt 1) "$($case.platform) did not write a Link manifest."
        foreach ($record in $manifest.managedFiles) {
            Assert-True ([IO.Path]::GetFullPath($record.source).StartsWith($sourceRoot + [IO.Path]::DirectorySeparatorChar, $pathComparison)) 'Manifest source escaped the private source copy.'
            Assert-FileLink $record.target $record.source
        }
        Assert-FileLink $case.target $expectedSource
        Invoke-FixtureScript 'validate' @{ Platform = $case.platform; Installed = $true }
    }
    Invoke-FixtureScript 'install' @{ Platform = 'Both'; Mode = 'Link' }
    foreach ($case in $cases) {
        Assert-True ([IO.File]::ReadAllText($case.manifest) -ceq $case.before) "$($case.platform) unchanged Link reinstall rewrote the manifest."
    }

    $original = [IO.File]::ReadAllText($expectedSource)
    [IO.File]::AppendAllText($expectedSource, "`nLink Mode fixture source update.`n", $utf8)
    $updated = [IO.File]::ReadAllText($expectedSource)
    Assert-True ($updated -cne $original) 'Fixture source did not change.'
    $impostor = Join-Path $fixtureRoot 'identical-but-wrong.md'
    Copy-Item -LiteralPath $expectedSource -Destination $impostor
    foreach ($case in $cases) {
        Assert-True ([IO.File]::ReadAllText($case.target) -ceq $updated) "$($case.platform) link did not follow its updated source."
        Assert-True ([IO.File]::ReadAllText($case.manifest) -ceq $case.before) 'Source link update unexpectedly rewrote the manifest.'
        Invoke-FixtureScript 'validate' @{ Platform = $case.platform; Installed = $true }
        [IO.File]::Delete($case.target)
        New-Item -ItemType SymbolicLink -Path $case.target -Target $impostor -ErrorAction Stop | Out-Null
        Assert-FileLink $case.target $impostor
        Assert-True ([IO.File]::ReadAllText($case.target) -ceq $updated) 'Wrong link fixture must retain identical source contents.'
        Invoke-FixtureScript 'validate' @{ Platform = $case.platform; Installed = $true } -ExpectedTarget $case.target
        Invoke-FixtureScript 'install' @{ Platform = $case.platform; Mode = 'Link' } -ExpectedTarget $case.target
        Invoke-FixtureScript 'uninstall' @{ Platform = $case.platform } -ExpectedTarget $case.target
        Assert-FileLink $case.target $impostor
        Assert-True (Test-Path -LiteralPath (Join-Path $case.home $case.rule) -PathType Leaf) "$($case.platform) failed uninstall removed other managed files."
        [IO.File]::Delete($case.target)
        New-Item -ItemType SymbolicLink -Path $case.target -Target $expectedSource -ErrorAction Stop | Out-Null
        Invoke-FixtureScript 'validate' @{ Platform = $case.platform; Installed = $true }
    }

    Invoke-FixtureScript 'uninstall' @{ Platform = 'Both' }
    foreach ($case in $cases) {
        Assert-True (-not (Test-Path -LiteralPath $case.manifest)) "$($case.platform) uninstall left its manifest."
        foreach ($record in ($case.before | ConvertFrom-Json).managedFiles) {
            Assert-True (-not (Get-Item -LiteralPath $record.target -Force -ErrorAction SilentlyContinue)) "Uninstall left a managed target: $($record.target)"
            Assert-True (Test-Path -LiteralPath $record.source -PathType Leaf) "Uninstall removed a source file: $($record.source)"
        }
    }
    foreach ($file in $customFiles) {
        Assert-True ([IO.File]::ReadAllText($file.path) -ceq $file.text) "Custom content changed: $($file.path)"
    }
    $hooks = [IO.File]::ReadAllText($hooksPath) | ConvertFrom-Json
    Assert-True ((@($hooks.hooks.SessionStart).hooks.statusMessage -join ',') -ceq 'custom-link-fixture') 'Uninstall lost the custom Codex hook or retained a managed hook.'
    Assert-True ([IO.File]::ReadAllText($expectedSource) -ceq $updated -and [IO.File]::ReadAllText($impostor) -ceq $updated) 'Uninstall followed a link and changed its source.'
    Write-Host 'Claude and Codex Link Mode passed real symlink installation, source updates, idempotence, wrong-link rejection, and non-destructive uninstall.'
} finally {
    if ($ownsFixture) {
        Assert-PhysicalScratchPath $scratchRoot
        Remove-FixtureContents $fixtureRoot
    }
}
