[CmdletBinding()]
param()

# Git listings of large repositories (a Unity project with ~56k files lists ~7 M characters) must not hit
# the 4 Mi agent/check output bound, while agent and check output stays bounded.
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$temp = Join-Path ([IO.Path]::GetTempPath()) "coordination-large-output-$([guid]::NewGuid().ToString('N'))"
$hostExecutable = (Get-Process -Id $PID).Path
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Coordination.Common.ps1')
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Invoke-AgentCli.ps1')

function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "Assertion failed: $Message" } }

$agentBound = 4194304
$largeLength = $agentBound + 300000
try {
    $project = Join-Path $temp 'project'
    New-Item -ItemType Directory -Path $project -Force | Out-Null
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Temporary Git repository initialized.'
    & git -C $project config user.name 'Coordination Test'
    & git -C $project config user.email 'coordination-test@example.invalid'
    & git -C $project config core.autocrlf false
    [IO.File]::WriteAllText((Join-Path $project 'large.txt'), ('a' * $largeLength))
    & git -C $project add large.txt
    & git -C $project commit --quiet -m 'fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Temporary fixture committed.'

    $shown = Invoke-CoordinationGit $project @('show', 'HEAD:large.txt')
    Assert-True ($shown.Length -eq $largeLength) "Git output over the agent bound is returned whole (got $($shown.Length))."

    $context = Get-CoordinationContext $project
    $snapshot = Get-CoordinationSnapshot $context -WithFiles
    Assert-True ($snapshot.files.ContainsKey('large.txt')) 'Snapshot lists the large tracked file.'

    $writer = "[Console]::Out.Write(('a' * $largeLength))"
    $rejected = $false
    try { $null = Invoke-CoordinationProcess -Executable $hostExecutable -Arguments @('-NoProfile', '-Command', $writer) -WorkingDirectory $project -TimeoutSeconds 120 }
    catch { $rejected = $_.Exception.Message -like "*bounded capture limit of $agentBound characters*" }
    Assert-True $rejected 'Agent/check output over the default bound is still rejected with the bound in the message.'

    $accepted = Invoke-CoordinationProcess -Executable $hostExecutable -Arguments @('-NoProfile', '-Command', $writer) -WorkingDirectory $project -TimeoutSeconds 120 -MaximumOutputCharacters ($largeLength + 16)
    Assert-True ($accepted.exitCode -eq 0 -and $accepted.stdout.Length -eq $largeLength) 'An explicit larger bound accepts the same output.'

    Write-Host 'coordination large-output checks passed.'
} finally {
    $base = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $resolved = [IO.Path]::GetFullPath($temp)
    if ($resolved.StartsWith($base, [StringComparison]::OrdinalIgnoreCase) -and $resolved -ne $base -and (Test-Path -LiteralPath $resolved)) {
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
