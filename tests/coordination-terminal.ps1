[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boardCommand = Join-Path $repositoryRoot 'scripts/coordination.ps1'
$dispatchCommand = Join-Path $repositoryRoot 'scripts/orchestrate.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "coordination-terminal-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $fixtureRoot 'project'
$taskId = 'T-000001'
$taskPath = Join-Path $project ".agent-coordination/tasks/$taskId.json"
$artifactDirectory = Join-Path $project ".agent-coordination/artifacts/$taskId"
$fixtureBin = Join-Path $fixtureRoot 'bin'
$mockCodex = Join-Path $fixtureBin 'codex.ps1'
$mockClaude = Join-Path $fixtureBin 'claude.ps1'
$sentinel = Join-Path $fixtureRoot 'cli-started.txt'
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-Workflow([string]$Script, [string[]]$Arguments, [switch]$Fails) {
    $ErrorActionPreference = 'Continue'
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -File $Script @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join "`n"
    Assert-True (($exitCode -ne 0) -eq [bool]$Fails) "Unexpected exit $exitCode for $($Arguments -join ' ').`n$output"
    return $output
}

function Read-Task {
    return [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
}

function Test-TerminalTransport {
    $library = Join-Path $repositoryRoot 'skills/agent-coordination/scripts/lib'
    . (Join-Path $library 'Coordination.Common.ps1')
    . (Join-Path $library 'Invoke-AgentCli.ps1')
    . (Join-Path $library 'DispatchMetrics.ps1')
    . (Join-Path $library 'WindowsTerminal.ps1')

    # Mock only the process-launch boundary. The production transport creates
    # the permit, checks the receipt and handles deadlines on disk.
    $neutral = Join-Path $fixtureRoot 'neutral directory'
    New-Item -ItemType Directory -Path $neutral | Out-Null
    $transport = [pscustomobject]@{
        terminal = Join-Path $neutral 'never launch wt.exe'
        system = $neutral
        powerShell = $powerShellPath
        entry = Join-Path $library 'Invoke-TerminalEntry.ps1'
        cli = $mockCodex
    }
    $model = [pscustomobject]@{ model = 'gpt-fixture'; effort = 'medium' }
    $state = [pscustomobject]@{ mode = ''; path = ''; launches = 0 }
    function Start-Process {
        param([string]$FilePath, [string]$ArgumentList, [string]$WorkingDirectory, [switch]$PassThru)
        Assert-True ($FilePath -ceq $transport.terminal -and $WorkingDirectory -ceq $neutral -and $PassThru) 'Terminal transport used the wrong launcher or inherited worktree working directory.'
        Assert-True ($ArgumentList -match '(?:^|\s)-w new new-tab --reloadEnvironment -d ' -and -not $ArgumentList.Contains($project)) 'Terminal arguments include a worktree path or lost the new-window and environment options.'
        $match = [regex]::Match($ArgumentList, '-RequestBase64 ([A-Za-z0-9+/=]+)$')
        Assert-True $match.Success 'Terminal launcher did not pass a single encoded request.'
        $requestText = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($match.Groups[1].Value))
        $request = $requestText | ConvertFrom-Json
        Assert-True ($request.artifactDirectory -ceq $state.path -and $request.root -ceq $project -and $request.phase -ceq 'review' -and $request.role -ceq 'review' -and $request.cli -ceq $mockCodex -and $request.model -ceq $model.model -and $request.effort -ceq $model.effort) 'Terminal request lost fixture paths, routing, or dispatch phase.'
        $permit = Join-Path $state.path 'terminal-permit'
        Assert-True ([IO.File]::ReadAllText($permit) -ceq $request.token -and $request.parentPid -eq $PID) 'Terminal launch did not receive its unique permit and coordinator process identity.'
        $state.launches++
        if ($state.mode -eq 'accepted') {
            [IO.File]::Move($permit, (Join-Path $state.path 'terminal-claimed'))
        }
        if ($state.mode -in @('accepted','wrong-token')) {
            $token = if ($state.mode -eq 'accepted') { $request.token } else { 'ffffffffffffffffffffffffffffffff' }
            $receipt = @{
                token = $token; exitCode = 0; timedOut = $false; failure = ''
                usage = @{ inputTokens = 24; outputTokens = 11; cacheReadTokens = $null; cacheWriteTokens = $null; costUsd = $null; observedModel = $null; source = 'codex-turn-completed' }
                commandEvidence = @{ successfulCommandCount = 2; provisioningFailed = $false }
            }
            [IO.File]::WriteAllText((Join-Path $state.path 'terminal-receipt.json'), ($receipt | ConvertTo-Json -Depth 6), $utf8)
        }
        $launcher = [pscustomobject]@{ HasExited = $true; ExitCode = $(if ($state.mode -eq 'launcher-failed') { 17 } else { 0 }) }
        $launcher | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
        return $launcher
    }

    foreach ($mode in 'accepted','wrong-token','launcher-failed','delayed-entry') {
        $state.mode = $mode
        $state.path = Join-Path $artifactDirectory ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $state.path -Force | Out-Null
        $timeoutSeconds = if ($mode -eq 'delayed-entry') { 1 } else { 4 }
        $receipt = Invoke-CoordinationWindowsTerminal -Transport $transport -ArtifactDirectory $state.path -Root $project -Phase 'review' -Role 'review' -Model $model -TimeoutSeconds $timeoutSeconds
        switch ($mode) {
            'accepted' {
                Assert-True (-not $receipt.failure -and $receipt.exitCode -eq 0 -and -not $receipt.timedOut -and $receipt.commandEvidence.successfulCommandCount -eq 2 -and $receipt.usage.inputTokens -eq 24) "Terminal transport did not accept a matching completed receipt: $($receipt.failure)"
                Assert-True (Test-Path -LiteralPath (Join-Path $state.path 'terminal-claimed')) 'Completed mocked entry did not claim the permit.'
            }
            'wrong-token' {
                Assert-True ($receipt.failure -match 'receipt does not match' -and $null -eq $receipt.exitCode -and -not $receipt.timedOut) "Terminal transport accepted a mismatched receipt token: $($receipt.failure)"
            }
            'launcher-failed' {
                Assert-True ($receipt.failure -match 'launcher exited with code 17' -and $null -eq $receipt.exitCode -and -not $receipt.timedOut) "Terminal launcher failure was swallowed or retried: $($receipt.failure)"
            }
            'delayed-entry' {
                Assert-True ($receipt.failure -match 'exceeded its time budget' -and $receipt.timedOut -and $null -eq $receipt.exitCode) "An unclaimed delayed Terminal launch did not time out cleanly: $($receipt.failure)"
            }
        }
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $state.path 'terminal-permit'))) "Terminal permit remained available after $mode."
        if ($mode -ne 'accepted') {
            Assert-True (Test-Path -LiteralPath (Join-Path $state.path 'terminal-revoked')) "Unused Terminal permit was not revoked after $mode."
        }
    }
    Assert-True ($state.launches -eq 4) 'Terminal transport unexpectedly retried or launched a fallback.'
}

$oldMode = $env:TERMINAL_TEST_MODE
$oldSentinel = $env:TERMINAL_TEST_SENTINEL
$oldPath = $env:PATH
$oldLocalAppData = $env:LOCALAPPDATA
try {
    New-Item -ItemType Directory -Path $project, $fixtureBin -Force | Out-Null
    $source = Join-Path $project 'source.txt'
    [IO.File]::WriteAllText($source, 'terminal fixture source', $utf8)
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not initialize the Terminal fixture.'
    & git -C $project add -- .
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not stage the Terminal fixture.'
    & git -C $project -c user.name='Terminal Fixture' -c user.email='terminal@example.invalid' commit --quiet -m 'Terminal fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not commit the Terminal fixture.'

    [IO.File]::WriteAllText($mockCodex, @'
$ErrorActionPreference = 'Stop'
[IO.File]::AppendAllText($env:TERMINAL_TEST_SENTINEL, "codex fixture launched`n")
if ($args[0] -eq '--version') { Write-Output 'codex fixture 1.2.3'; exit 0 }
if ($args[0] -eq 'login') { [Console]::Error.WriteLine('Logged in using ChatGPT'); exit 0 }
$null = [Console]::In.ReadToEnd()
$message = 'Failed to create unified exec process: app runtime provisioning service is unavailable; refusing helper fallback'
$mode = $env:TERMINAL_TEST_MODE
if ($mode -eq 'runtime-failed') {
    @{ type = 'item.completed'; item = @{ type = 'command_execution'; status = 'failed'; exit_code = -1; aggregated_output = $message } } | ConvertTo-Json -Depth 8 -Compress
} elseif ($mode -eq 'benign') {
    @{ type = 'item.completed'; item = @{ type = 'agent_message'; text = $message } } | ConvertTo-Json -Depth 8 -Compress
    @{ type = 'item.completed'; item = @{ type = 'command_execution'; status = 'completed'; exit_code = 0; aggregated_output = $message } } | ConvertTo-Json -Depth 8 -Compress
    @{ type = 'item.completed'; item = @{ type = 'command_execution'; status = 'failed'; exit_code = 1; aggregated_output = "fixture.md: $message" } } | ConvertTo-Json -Depth 8 -Compress
}
$response = @{
    schemaVersion = 1
    outcome = 'pass'
    summary = 'The model claims all review checks passed'
    evidence = @('Synthetic provider claimed success')
    limitations = @()
    changedFiles = @()
}
$responseIndex = [Array]::IndexOf(@($args), '--output-last-message')
if ($responseIndex -lt 0) { throw 'Missing output-last-message argument in Codex fixture.' }
[IO.File]::WriteAllText($args[$responseIndex + 1], ($response | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
@{ type = 'turn.completed'; usage = @{ input_tokens = 24; output_tokens = 11 } } | ConvertTo-Json -Depth 8 -Compress
exit 0
'@, $utf8)
    [IO.File]::WriteAllText($mockClaude, @'
[IO.File]::AppendAllText($env:TERMINAL_TEST_SENTINEL, "claude fixture launched`n")
throw 'Claude fixture was unexpectedly launched.'
'@, $utf8)
    $env:PATH = $fixtureBin + [IO.Path]::PathSeparator + $oldPath
    $env:LOCALAPPDATA = Join-Path $fixtureRoot 'no-real-terminal'
    $env:TERMINAL_TEST_SENTINEL = $sentinel
    $env:TERMINAL_TEST_MODE = 'benign'

    Invoke-Workflow $boardCommand @('init', '-ProjectPath', $project) | Out-Null
    $owner = 'claude:terminal-owner'
    Invoke-Workflow $boardCommand @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'Windows Terminal guard fixture', '-Goal', 'Do not promote a runtime failure to a passing review', '-Acceptance', 'A failed tool check blocks a false pass', '-Owner', $owner, '-OwnedFile', 'source.txt') | Out-Null
    Invoke-Workflow $boardCommand @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Review fixture source', '-Evidence', 'Fixture', '-NoChecksReason', 'Synthetic review fixture') | Out-Null
    $common = @('-Id', $taskId, '-ProjectPath', $project, '-Phase', 'review', '-TimeoutSeconds', '20')
    $codex = $common + @('-Runtime', 'codex', '-Actor', 'codex:terminal-peer')
    $before = [IO.File]::ReadAllText($taskPath)
    $guards = @(
        @{ args = $codex + @('-WindowsTerminal'); message = 'Execute' }
        @{ args = $codex + @('-WindowsTerminal', '-Preflight'); message = 'WindowsTerminal|Preflight' }
        @{ args = $codex + @('-WindowsTerminal', '-Preflight', '-Execute'); message = 'Preflight' }
        @{ args = $common + @('-Runtime', 'claude', '-Actor', 'claude:fixture-peer', '-WindowsTerminal', '-Execute'); message = 'Codex' }
        @{ args = $codex + @('-WindowsTerminal', '-Execute', '-CliPath', $mockCodex); message = 'CliPath|default CLI' }
    )
    foreach ($guard in $guards) {
        $blocked = Invoke-Workflow $dispatchCommand $guard.args -Fails
        Assert-True ($blocked -match $guard.message) "Wrong Terminal guard diagnostic for $($guard.args -join ' '): $blocked"
        Assert-True (-not (Test-Path -LiteralPath $sentinel) -and [IO.File]::ReadAllText($taskPath) -ceq $before -and -not (Test-Path -LiteralPath $artifactDirectory)) 'A rejected Terminal invocation started a fixture CLI, wrote dispatch artifacts, or changed the task.'
    }
    $preview = Invoke-Workflow $dispatchCommand ($codex + @('-CliPath', $mockCodex)) | ConvertFrom-Json
    Assert-True (-not $preview.execute -and -not (Test-Path -LiteralPath $sentinel) -and [IO.File]::ReadAllText($taskPath) -ceq $before) 'Ordinary preview launched the CLI or changed the board.'

    $normal = $codex + @('-Execute', '-CliPath', $mockCodex, '-Json')
    Invoke-Workflow $dispatchCommand $normal | Out-Null
    $benign = Read-Task
    Assert-True ($benign.review.verdict -eq 'pass' -and $benign.runs[-1].passed -and $benign.runs[-1].outcome -eq 'pass') 'Benign text or successful command output incorrectly blocked a valid direct review.'
    Assert-True ($benign.runs[-1].dispatchTransport -eq 'direct' -and $benign.runs[-1].successfulCommandCount -eq 1) 'The normal route did not record direct transport and distinguish successful from failed command events.'
    $env:TERMINAL_TEST_MODE = 'runtime-failed'
    $failure = Invoke-Workflow $dispatchCommand $normal -Fails
    $failed = Read-Task
    $receipt = $failed.runs[-1]
    Assert-True ($failure -match '(?i)provision' -and $receipt.exitCode -eq 0) 'The false pass did not fail closed on the structured runtime event from a zero-exit CLI.'
    Assert-True ($failed.status -eq 'blocked' -and -not $failed.review -and -not $failed.qa -and -not $failed.execution -and -not $receipt.passed -and $receipt.outcome -eq 'error' -and $receipt.dispatchTransport -eq 'direct') 'A false pass preserved verification, leaked the dispatch lease, or lost its failure receipt.'
    Assert-True ([IO.File]::ReadAllText($source) -ceq 'terminal fixture source') 'This review fixture changed project source.'
    Test-TerminalTransport
    Write-Host 'Windows Terminal option guards, synthetic receipt and permit behavior, and direct Codex runtime provisioning event handling passed without launching Windows Terminal.'
} finally {
    $env:TERMINAL_TEST_MODE = $oldMode
    $env:TERMINAL_TEST_SENTINEL = $oldSentinel
    $env:PATH = $oldPath
    $env:LOCALAPPDATA = $oldLocalAppData
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
