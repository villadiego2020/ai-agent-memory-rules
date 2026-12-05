[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) "codex-overlay-$([Guid]::NewGuid().ToString('N'))"
$runtime = (Get-Process -Id $PID).Path
$codexHome = Join-Path $temporaryRoot 'codex'
$skillsHome = Join-Path $temporaryRoot 'codex-skills'
$baseArguments = @('-Platform', 'Codex', '-CodexHome', $codexHome, '-CodexSkillsHome', $skillsHome)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-RepositoryScript([string]$Name, [string[]]$Extra, [bool]$ShouldFail = $false) {
    $ErrorActionPreference = 'Continue'
    $output = & $runtime -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repositoryRoot "scripts/$Name.ps1") @($baseArguments + $Extra) 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if (($exitCode -ne 0) -ne $ShouldFail) { throw "$Name unexpected exit $exitCode`n$($output -join "`n")" }
    return ($output -join "`n")
}

try {
    $installedRules = Join-Path $codexHome 'AGENTS.md'
    $overlayPath = Join-Path $codexHome 'AGENTS.local.md'
    $sourceRules = [IO.File]::ReadAllText((Join-Path $repositoryRoot 'codex/AGENTS.md'))

    Invoke-RepositoryScript 'install' @('-Mode', 'Copy') | Out-Null
    Assert-True ([IO.File]::ReadAllText($installedRules) -eq $sourceRules) 'Without an overlay the installed rules must equal the source.'

    [IO.File]::WriteAllText($overlayPath, " `r`n`t`n")
    Invoke-RepositoryScript 'install' @('-Mode', 'Copy') | Out-Null
    Assert-True ([IO.File]::ReadAllText($installedRules) -eq $sourceRules) 'A whitespace-only overlay must be treated as absent.'

    $sourceBytesBefore = [IO.File]::ReadAllBytes($installedRules)
    [IO.File]::WriteAllBytes($overlayPath, [byte[]](0x63, 0x61, 0x66, 0xE9, 0x0A))
    $invalidOutput = Invoke-RepositoryScript 'install' @('-Mode', 'Copy', '-Force') -ShouldFail $true
    Assert-True ($invalidOutput -like '*not valid UTF-8 or UTF-16*') 'Invalid overlay bytes must be refused.'
    Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($installedRules)) -eq [Convert]::ToBase64String($sourceBytesBefore)) 'A refused overlay must not change the installed rules.'
    Remove-Item -LiteralPath $overlayPath -Force

    New-Item -ItemType Directory -Path $overlayPath | Out-Null
    $directoryOutput = Invoke-RepositoryScript 'install' @('-Mode', 'Copy', '-Force') -ShouldFail $true
    Assert-True ($directoryOutput -like '*overlay is not a file*') 'A directory overlay must be refused.'
    Remove-Item -LiteralPath $overlayPath -Force

    [IO.File]::WriteAllText($overlayPath, "## Machine-only rule`n`n- overlay-marker-one`n")
    $conflictOutput = Invoke-RepositoryScript 'install' @('-Mode', 'Copy') -ShouldFail $true
    Assert-True ($conflictOutput -like '*already contain different content*') 'A new overlay must be reported as a conflict without Force.'
    Assert-True ([IO.File]::ReadAllText($installedRules) -eq $sourceRules) 'A refused install must leave the rules unchanged.'
    Invoke-RepositoryScript 'install' @('-Mode', 'Copy', '-Force') | Out-Null
    $expectedComposed = $sourceRules.TrimEnd() + "`n`n<!-- Local additions from AGENTS.local.md; edit that file and reinstall instead of editing here. -->`n`n## Machine-only rule`n`n- overlay-marker-one`n"
    $expectedBytes = [Text.UTF8Encoding]::new($false).GetBytes($expectedComposed)
    Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($installedRules)) -eq [Convert]::ToBase64String($expectedBytes)) 'Composed rules must match the exact expected UTF-8 bytes without BOM.'
    Invoke-RepositoryScript 'validate' @('-Installed') | Out-Null

    $manifestPath = Join-Path $codexHome '.ai-agent-memory-rules/install-manifest.json'
    $manifestBefore = [IO.File]::ReadAllText($manifestPath)
    Invoke-RepositoryScript 'install' @('-Mode', 'Copy') | Out-Null
    Assert-True ($manifestBefore -eq [IO.File]::ReadAllText($manifestPath)) 'Reinstall with an unchanged overlay must be idempotent.'
    Assert-True ($overlayPath -notin @(($manifestBefore | ConvertFrom-Json).managedFiles.target)) 'The overlay must stay user-owned.'

    [IO.File]::WriteAllText($overlayPath, "- overlay-marker-two`n")
    Invoke-RepositoryScript 'install' @('-Mode', 'Copy', '-Force') | Out-Null
    $updated = [IO.File]::ReadAllText($installedRules)
    Assert-True ($updated.Contains('overlay-marker-two') -and -not $updated.Contains('overlay-marker-one')) 'Reinstall must apply the updated overlay.'
    Invoke-RepositoryScript 'validate' @('-Installed') | Out-Null

    $manifestBeforeLink = [IO.File]::ReadAllText($manifestPath)
    $backupCountBeforeLink = @(Get-ChildItem -LiteralPath (Join-Path $codexHome '.ai-agent-memory-rules/backups') -Recurse -File).Count
    $linkOutput = Invoke-RepositoryScript 'install' @('-Mode', 'Link', '-Force') -ShouldFail $true
    Assert-True ($linkOutput -like '*Link mode cannot include the local rules overlay*') 'Link mode must refuse an existing overlay.'
    Assert-True ([IO.File]::ReadAllText($installedRules).Contains('overlay-marker-two')) 'Refused Link install must leave the composed rules in place.'
    Assert-True ($manifestBeforeLink -eq [IO.File]::ReadAllText($manifestPath)) 'Refused Link install must leave the manifest unchanged.'
    Assert-True ($backupCountBeforeLink -eq @(Get-ChildItem -LiteralPath (Join-Path $codexHome '.ai-agent-memory-rules/backups') -Recurse -File).Count) 'Refused Link install must not create backups.'

    Invoke-RepositoryScript 'uninstall' @() | Out-Null
    Assert-True (-not (Test-Path -LiteralPath $installedRules)) 'Uninstall must remove the managed rules.'
    Assert-True ([IO.File]::ReadAllText($overlayPath) -eq "- overlay-marker-two`n") 'Uninstall must preserve the user overlay unchanged.'

    Write-Host 'Codex local rules overlay checks passed.'
} finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        $resolvedTemporary = [IO.Path]::GetFullPath($temporaryRoot)
        if (-not $resolvedTemporary.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe cleanup path.' }
        Get-ChildItem -LiteralPath $resolvedTemporary -Recurse -Force | Sort-Object { $_.FullName.Length } -Descending | Remove-Item -Force
        Remove-Item -LiteralPath $resolvedTemporary -Force
    }
}
