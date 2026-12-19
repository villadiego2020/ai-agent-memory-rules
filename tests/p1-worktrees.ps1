[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boardCommand = Join-Path $repositoryRoot 'scripts/coordination.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "parallel-worktrees-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $fixtureRoot 'project'
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-Board([string[]]$Arguments, [switch]$Fails) {
    $ErrorActionPreference = 'Continue'
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -File $boardCommand @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join "`n"
    Assert-True (($exitCode -ne 0) -eq [bool]$Fails) (
        "Unexpected board exit $exitCode for $($Arguments -join ' ').`n$output"
    )
    return $output
}

function Start-WorktreeQa($Case) {
    # -EncodedCommand transports the worktree and script paths literally on both hosts.
    $payload = @{ script = $boardCommand; project = $Case.root; id = $Case.id; owner = $Case.owner } | ConvertTo-Json -Compress
    $base64 = [Convert]::ToBase64String($utf8.GetBytes($payload))
    $entry = @'
$ErrorActionPreference = 'Stop'
$raw = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__PAYLOAD__'))
$invocation = $raw | ConvertFrom-Json
try {
    & $invocation.script qa -ProjectPath $invocation.project -Id $invocation.id -Owner $invocation.owner -TimeoutSeconds 45
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
'@
    $encodedEntry = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($entry.Replace('__PAYLOAD__', $base64)))
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $powerShellPath
    $startInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedEntry"
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $child = [Diagnostics.Process]::Start($startInfo)
    return [pscustomobject]@{
        process = $child
        stdoutTask = $child.StandardOutput.ReadToEndAsync()
        stderrTask = $child.StandardError.ReadToEndAsync()
    }
}

$running = @()
try {
    New-Item -ItemType Directory -Path (Join-Path $project 'src') -Force | Out-Null
    $checkScript = Join-Path $project 'verify-worktree.ps1'
    $checkSource = @'
param([string]$Mine, [string]$Peer, [string]$ExpectedRoot, [string]$BarrierRoot)
$ErrorActionPreference = 'Stop'
$root = (Get-Location).ProviderPath
if ($root -ne $ExpectedRoot) { throw "Check ran in '$root' instead of '$ExpectedRoot'." }
if ([IO.File]::ReadAllText((Join-Path $root "src/$Mine.txt")) -ne "edit-$Mine") { throw 'Check did not see its own edit.' }
if ([IO.File]::ReadAllText((Join-Path $root "src/$Peer.txt")) -ne "base-$Peer") { throw 'Check saw the peer edit in the wrong worktree.' }
$mineMarker = Join-Path $BarrierRoot "$Mine.started"
$peerMarker = Join-Path $BarrierRoot "$Peer.started"
[IO.File]::WriteAllText($mineMarker, $root)
$watch = [Diagnostics.Stopwatch]::StartNew()
while (-not [IO.File]::Exists($peerMarker)) {
    if ($watch.Elapsed.TotalSeconds -ge 30) { throw 'The peer QA did not reach the barrier within 30 seconds.' }
    Start-Sleep -Milliseconds 100
}
# Both acceptance checks are running at this point. Allow the first receipt to
# finish before the second check returns because board writes fail fast on its lock.
if ($Mine -eq 'codex') {
    $released = Join-Path $BarrierRoot 'claude.finalized'
    while (-not [IO.File]::Exists($released)) {
        if ($watch.Elapsed.TotalSeconds -ge 30) { throw 'Claude QA did not finalize within 30 seconds.' }
        Start-Sleep -Milliseconds 100
    }
}
[Console]::Write("isolated-$Mine")
'@
    [IO.File]::WriteAllText($checkScript, $checkSource, $utf8)
    foreach ($runtime in 'claude', 'codex') {
        [IO.File]::WriteAllText((Join-Path $project "src/$runtime.txt"), "base-$runtime", $utf8)
    }
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not initialize the worktree fixture.'
    & git -C $project add -- .
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not stage the worktree fixture.'
    & git -C $project -c user.name='Worktree Fixture' -c user.email='worktree@example.invalid' commit --quiet -m 'Worktree fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not commit the worktree fixture.'

    Invoke-Board @('init', '-ProjectPath', $project) | Out-Null
    $cases = @(
        [pscustomobject]@{ id = 'T-000001'; runtime = 'claude'; peer = 'codex'; owner = 'claude:parallel' }
        [pscustomobject]@{ id = 'T-000002'; runtime = 'codex'; peer = 'claude'; owner = 'codex:parallel' }
    )
    foreach ($case in $cases) {
        $runtime = $case.runtime
        $case | Add-Member NoteProperty root (Join-Path $project ".agent-coordination/worktrees/$($case.id)")
        Invoke-Board @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Runtime', $runtime, '-Title', "Parallel $runtime", '-Goal', 'Source isolation', '-Acceptance', 'Private worktree edit', '-OwnedFile', "src/$runtime.txt", '-Owner', $case.owner) | Out-Null
        Invoke-Board @('worktree', '-ProjectPath', $project, '-Id', $case.id, '-Owner', $case.owner) | Out-Null
        Assert-True (Test-Path -LiteralPath (Join-Path $case.root '.git') -PathType Leaf) "$runtime did not get a linked Git worktree."
        [IO.File]::WriteAllText((Join-Path $case.root "src/$runtime.txt"), "edit-$runtime", $utf8)
        $check = @{
            name = "worktree-$runtime"
            executable = $powerShellPath
            arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'verify-worktree.ps1', $runtime, $case.peer, $case.root, $fixtureRoot)
            workingDirectory = '.'
            timeoutSeconds = 40
        }
        [IO.File]::WriteAllText((Join-Path $case.root 'checks.json'), (ConvertTo-Json -InputObject @($check) -Depth 8), $utf8)
        Invoke-Board @('plan', '-ProjectPath', $case.root, '-Id', $case.id, '-Owner', $case.owner, '-Summary', 'Run concurrent QA', '-Evidence', 'Fixture worktree and barrier', '-CheckFile', 'checks.json') | Out-Null
    }

    $conflict = Invoke-Board @('new', '-ProjectPath', $cases[0].root, '-Kind', 'feature', '-Risk', 'low', '-Title', 'Conflicting reservation', '-Goal', 'Reject overlapping ownership', '-Acceptance', 'Conflict is rejected', '-OwnedFile', 'src', '-Owner', 'codex:conflict') -Fails
    Assert-True ($conflict -match '(?i)overlap|ownership') "Ownership rejection did not identify the conflict.`n$conflict"
    $records = Invoke-Board @('list', '-ProjectPath', $cases[1].root, '-Json') | ConvertFrom-Json
    Assert-True (@($records).Count -eq 2) 'Rejected ownership created a phantom task.'

    $running += Start-WorktreeQa $cases[0]
    # The first process now owns its QA lease and has released the board lock.
    $startWatch = [Diagnostics.Stopwatch]::StartNew()
    $claudeMarker = Join-Path $fixtureRoot 'claude.started'
    while (-not [IO.File]::Exists($claudeMarker)) {
        if ($running[0].process.HasExited) { throw "First QA exited before its barrier: $($running[0].stderrTask.Result)" }
        Assert-True ($startWatch.Elapsed.TotalSeconds -lt 20) 'First QA did not start its acceptance check.'
        Start-Sleep -Milliseconds 100
    }
    $active = Invoke-Board @('resume', '-ProjectPath', $cases[0].root, '-Id', $cases[0].id, '-Json') | ConvertFrom-Json
    Assert-True ($active.nextAction -eq 'wait' -and $active.executionState -eq 'active' -and $active.execution.pid -eq $running[0].process.Id) 'Resume did not recognize the active worktree QA lease.'
    $running += Start-WorktreeQa $cases[1]
    foreach ($run in $running) {
        Assert-True ($run.process.WaitForExit(55000)) 'A coordinator did not exit within the test bound.'
        if ($run.process.ExitCode -ne 0) {
            $coordinatorErrors = $running | Where-Object { $_.process.HasExited } |
                ForEach-Object { $_.stdoutTask.Result; $_.stderrTask.Result }
            $checkErrors = Get-ChildItem -LiteralPath (Join-Path $project '.agent-coordination/artifacts') -Recurse -File -Filter '*.stderr.log' |
                ForEach-Object { [IO.File]::ReadAllText($_.FullName) }
            throw "Concurrent QA failed.`n$($coordinatorErrors -join [Environment]::NewLine)`n$($checkErrors -join [Environment]::NewLine)"
        }
        if ($run -eq $running[0]) { [IO.File]::WriteAllText((Join-Path $fixtureRoot 'claude.finalized'), 'released', $utf8) }
    }

    $snapshots = @()
    foreach ($case in $cases) {
        $runtime = $case.runtime
        $receiptTask = Invoke-Board @('show', '-ProjectPath', $project, '-Id', $case.id) | ConvertFrom-Json
        Assert-True ($receiptTask.worktree -eq $case.root -and $receiptTask.owner -eq $case.owner) 'Task lost its worktree or owner during concurrent QA.'
        Assert-True ($receiptTask.qa.passed -and -not $receiptTask.execution) "$runtime QA receipt was not finalized."
        $snapshots += $receiptTask.qa.snapshot
        $checks = @($receiptTask.qa.checks)
        Assert-True ($checks.Count -eq 1 -and $checks[0].workingDirectory -eq $case.root) "$runtime retained the wrong QA working directory."
        Assert-True ([IO.File]::ReadAllText($checks[0].stdout) -ceq "isolated-$runtime") "$runtime receipt references the wrong check output."
        $receiptPath = (Get-Item -LiteralPath $receiptTask.artifacts[-1]).FullName
        $taskArtifacts = (Join-Path $project ".agent-coordination/artifacts/$($case.id)") + [IO.Path]::DirectorySeparatorChar
        Assert-True ($receiptPath.StartsWith($taskArtifacts, [StringComparison]::OrdinalIgnoreCase)) "$runtime receipt was written outside its task artifacts."
        $onDisk = [IO.File]::ReadAllText($receiptPath) | ConvertFrom-Json
        Assert-True ($onDisk.passed -and $onDisk.snapshot -eq $receiptTask.qa.snapshot) "$runtime disk receipt differs from the board."
        Assert-True ([IO.File]::ReadAllText((Join-Path $fixtureRoot "$runtime.started")) -eq $case.root) "$runtime barrier marker references the wrong worktree."
        Assert-True ([IO.File]::ReadAllText((Join-Path $project "src/$runtime.txt")) -eq "base-$runtime") "$runtime edit leaked into the primary checkout."
    }
    Assert-True ($snapshots[0] -ne $snapshots[1]) 'The two worktrees produced the same source fingerprint.'

    # Drift in one tree invalidates only that tree's receipt.
    [IO.File]::AppendAllText((Join-Path $cases[0].root 'src/claude.txt'), '-after-qa', $utf8)
    $stale = Invoke-Board @('complete', '-ProjectPath', $cases[0].root, '-Id', $cases[0].id, '-Owner', $cases[0].owner, '-QaSummary', 'Source changed', '-Evidence', 'Fixture') -Fails
    Assert-True ($stale -match '(?i)stale') "Changed Claude source did not produce a stale receipt diagnosis.`n$stale"
    Invoke-Board @('complete', '-ProjectPath', $cases[1].root, '-Id', $cases[1].id, '-Owner', $cases[1].owner, '-QaSummary', 'Passing receipt', '-Evidence', 'Fixture') | Out-Null
    Write-Host 'Concurrent Claude and Codex worktree QA passed the two-process barrier, isolation, shared ownership conflict, and independent receipt checks.'
} finally {
    foreach ($run in $running) {
        $null = $run.process.WaitForExit(55000)
        $run.process.Dispose()
    }
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
