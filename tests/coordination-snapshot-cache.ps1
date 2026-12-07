[CmdletBinding()]
param()

# Source snapshots reuse a content hash only while a file keeps its length and write time and was written well
# before it was hashed. Snapshot values must match a full rehash, and reparse points stay rejected.
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$temp = Join-Path ([IO.Path]::GetTempPath()) "coordination-snapshot-cache-$([guid]::NewGuid().ToString('N'))"
$hostExecutable = (Get-Process -Id $PID).Path
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Coordination.Common.ps1')
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Invoke-AgentCli.ps1')

function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "Assertion failed: $Message" } }

function Get-UncachedSnapshot {
    param($Context, [string]$CacheDirectory)
    $hidden = "$CacheDirectory.off"
    if (Test-Path -LiteralPath $CacheDirectory) { [IO.Directory]::Move($CacheDirectory, $hidden) }
    try { return Get-CoordinationSnapshot $Context }
    finally {
        if (Test-Path -LiteralPath $CacheDirectory) { Get-ChildItem -LiteralPath $CacheDirectory -File | ForEach-Object { [IO.File]::Delete($_.FullName) }; [IO.Directory]::Delete($CacheDirectory) }
        if (Test-Path -LiteralPath $hidden) { [IO.Directory]::Move($hidden, $CacheDirectory) }
    }
}

try {
    $project = Join-Path $temp 'project'
    New-Item -ItemType Directory -Path (Join-Path $project 'src/nested') -Force | Out-Null
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Temporary Git repository initialized.'
    & git -C $project config user.name 'Coordination Test'
    & git -C $project config user.email 'coordination-test@example.invalid'
    & git -C $project config core.autocrlf false
    $stable = Join-Path $project 'src/nested/stable.txt'
    $edited = Join-Path $project 'src/edited.txt'
    [IO.File]::WriteAllText($stable, 'stable content')
    [IO.File]::WriteAllText($edited, 'version-one')
    $old = [DateTime]::UtcNow.AddHours(-1)
    [IO.File]::SetLastWriteTimeUtc($stable, $old)
    [IO.File]::SetLastWriteTimeUtc($edited, $old)
    & git -C $project add -A
    & git -C $project commit --quiet -m 'fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Temporary fixture committed.'
    & $hostExecutable -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'scripts/coordination.ps1') init -ProjectPath $project | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'Board initialized.'

    $context = Get-CoordinationContext $project
    $cacheDirectory = Join-Path $context.board 'artifacts/snapshot-cache'
    $first = Get-CoordinationSnapshot $context
    Assert-True (@(Get-ChildItem -LiteralPath $cacheDirectory -Filter '*.tsv' -File).Count -eq 1) 'The first snapshot writes one hash cache for the checkout.'
    Assert-True ((Get-CoordinationSnapshot $context) -eq $first) 'A cached snapshot equals the first snapshot.'
    Assert-True ((Get-UncachedSnapshot $context $cacheDirectory) -eq $first) 'A cached snapshot equals a full rehash.'

    [IO.File]::WriteAllText($edited, 'version-two')
    [IO.File]::SetLastWriteTimeUtc($edited, $old.AddMinutes(1))
    $changed = Get-CoordinationSnapshot $context
    Assert-True ($changed -ne $first) 'A same-length edit with a new write time changes the snapshot.'
    Assert-True ($changed -eq (Get-UncachedSnapshot $context $cacheDirectory)) 'The changed snapshot equals a full rehash.'

    $fresh = Join-Path $project 'src/fresh.txt'
    [IO.File]::WriteAllText($fresh, 'aaaa')
    $writtenAt = [IO.File]::GetLastWriteTimeUtc($fresh)
    $beforeRacyEdit = Get-CoordinationSnapshot $context
    [IO.File]::WriteAllText($fresh, 'bbbb')
    [IO.File]::SetLastWriteTimeUtc($fresh, $writtenAt)
    $afterRacyEdit = Get-CoordinationSnapshot $context
    Assert-True ($afterRacyEdit -ne $beforeRacyEdit) 'A file hashed right after it was written is hashed again even when length and write time match.'
    Assert-True ($afterRacyEdit -eq (Get-UncachedSnapshot $context $cacheDirectory)) 'The racy-write snapshot equals a full rehash.'

    $cacheFile = @(Get-ChildItem -LiteralPath $cacheDirectory -Filter '*.tsv' -File)[0].FullName
    [IO.File]::WriteAllText($cacheFile, "src/edited.txt`tnot-a-number`t0`tZZ`t0`ngarbage line`nsrc/nested/stable.txt`t1`t2`t$('A' * 64)`t3`n")
    Assert-True ((Get-CoordinationSnapshot $context) -eq $afterRacyEdit) 'Malformed or mismatched cache lines are rehashed, not trusted.'

    [IO.File]::Delete($fresh)
    $deleted = Get-CoordinationSnapshot $context -WithFiles
    Assert-True (-not $deleted.files.ContainsKey('src/fresh.txt')) 'A removed untracked file leaves the listing.'
    Assert-True ($deleted.snapshot -eq (Get-UncachedSnapshot $context $cacheDirectory)) 'The snapshot after removal equals a full rehash.'

    $outside = Join-Path $temp 'outside'
    New-Item -ItemType Directory -Path $outside -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $outside 'target.txt'), 'outside')
    $junction = Join-Path $project 'src/linked'
    New-Item -ItemType Junction -Path $junction -Target $outside | Out-Null
    $verified = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    Assert-CoordinationPath $stable $verified
    Assert-True ($verified.Contains([IO.Path]::GetFullPath((Join-Path $project 'src')))) 'Checked directories are remembered.'
    $rejected = $false
    try { Assert-CoordinationPath (Join-Path $junction 'target.txt') $verified } catch { $rejected = $_.Exception.Message -like '*reparse point*' }
    Assert-True $rejected 'A junction under an already verified directory is still rejected.'
    $rejected = $false
    try { Assert-CoordinationPath (Join-Path $junction 'target.txt') } catch { $rejected = $_.Exception.Message -like '*reparse point*' }
    Assert-True $rejected 'A junction is rejected without a verified set.'
    [IO.Directory]::Delete($junction)

    Write-Host 'coordination snapshot cache checks passed.'
} finally {
    $base = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $resolved = [IO.Path]::GetFullPath($temp)
    if ($resolved.StartsWith($base, [StringComparison]::OrdinalIgnoreCase) -and $resolved -ne $base -and (Test-Path -LiteralPath $resolved)) {
        $link = Join-Path $resolved 'project/src/linked'
        if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
