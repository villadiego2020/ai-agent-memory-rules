[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boardCommand = Join-Path $repositoryRoot 'scripts/coordination.ps1'
$dispatchCommand = Join-Path $repositoryRoot 'scripts/orchestrate.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "p1-dispatch-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $fixtureRoot 'project'
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-Fixture([string]$Script, [string[]]$Arguments, [switch]$Fails) {
    $ErrorActionPreference = 'Continue'
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -File $Script @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join "`n"
    Assert-True (($exitCode -ne 0) -eq [bool]$Fails) "Unexpected exit $exitCode for $($Arguments -join ' ').`n$output"
    return $output
}

$previousFixtureMode = $env:P1_DISPATCH_FIXTURE_MODE
try {
    New-Item -ItemType Directory -Path (Join-Path $project 'src') -Force | Out-Null
    $sourcePath = Join-Path $project 'src/target.txt'
    [IO.File]::WriteAllText($sourcePath, 'before', $utf8)
    [IO.File]::WriteAllText((Join-Path $project 'verify.ps1'), @'
if ([IO.File]::ReadAllText((Join-Path (Get-Location).ProviderPath 'src/target.txt')) -ne 'implemented') {
    throw 'The coordinator did not observe the planned implementation.'
}
'@, $utf8)
    $checks = @(@{
        name = 'verify-edit'
        executable = $powerShellPath
        arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'verify.ps1')
        workingDirectory = '.'
        timeoutSeconds = 20
    })
    [IO.File]::WriteAllText((Join-Path $project 'checks.json'), (ConvertTo-Json -InputObject $checks -Depth 8), $utf8)

    $mockCli = Join-Path $fixtureRoot 'agent stub.ps1'
    [IO.File]::WriteAllText($mockCli, @'
$ErrorActionPreference = 'Stop'
$mode = $env:P1_DISPATCH_FIXTURE_MODE
if ($args[0] -eq '--version') { Write-Output 'cli-fixture 1.42.7 (private-fixture-marker)'; exit 0 }
if ($args[0] -eq 'login' -and $args[1] -eq 'status') {
    if ($mode -eq 'signed-out') { [Console]::Error.WriteLine('Not logged in private-fixture-marker'); exit 1 }
    [Console]::Error.WriteLine('Logged in using ChatGPT private-fixture-marker')
    exit 0
}
if ($args[0] -eq 'auth' -and $args[1] -eq 'status' -and $args[2] -eq '--json') {
    @{ loggedIn = $mode -ne 'signed-out'; accountLabel = 'private-fixture-marker' } | ConvertTo-Json -Compress
    exit 0
}
if ($mode -eq 'probe-only' -or $mode -eq 'signed-out') { throw 'Preflight unexpectedly dispatched an implementation.' }
$null = [Console]::In.ReadToEnd()
$limitations = if ($mode -eq 'coordinator-qa') { 'coordinator-qa' } else { 'needs-user-choice' }
[IO.File]::WriteAllText((Join-Path (Get-Location).ProviderPath 'src/target.txt'), 'implemented')
$report = [ordered]@{
    schemaVersion = 1
    outcome = 'needs-input'
    summary = 'Implementation attempted; check permission example'
    evidence = @('Fixture edit written to src/target.txt')
    limitations = @($limitations)
    changedFiles = @('src/target.txt')
}
@{ structured_output = $report } | ConvertTo-Json -Depth 8 -Compress
'@, $utf8)

    Invoke-Fixture $boardCommand @('init', '-ProjectPath', $project) | Out-Null
    $taskId = 'T-000001'
    $owner = 'claude:dispatch'
    Invoke-Fixture $boardCommand @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'Dispatch checks', '-Goal', 'Run pending QA through coordinator', '-Acceptance', 'Coordinator validates fixture edit', '-Owner', $owner, '-OwnedFile', 'src/target.txt') | Out-Null
    $taskPath = Join-Path $project ".agent-coordination/tasks/$taskId.json"
    $dispatchArguments = @('-ProjectPath', $project, '-Id', $taskId, '-Phase', 'implement', '-CliPath', $mockCli, '-TimeoutSeconds', '20')
    $taskBefore = [IO.File]::ReadAllText($taskPath)
    $policyPath = Join-Path $repositoryRoot 'skills/agent-coordination/model-policy.json'
    $policy = [IO.File]::ReadAllText($policyPath) | ConvertFrom-Json

    foreach ($runtime in 'codex', 'claude') {
        $env:P1_DISPATCH_FIXTURE_MODE = 'probe-only'
        $probeOutput = Invoke-Fixture $dispatchCommand ($dispatchArguments + @('-Runtime', $runtime, '-Preflight', '-Json', '-RequiredTool', 'git'))
        $healthy = $probeOutput | ConvertFrom-Json
        Assert-True ($healthy.ready -and $healthy.cliAvailable -and $healthy.runtime -eq $runtime -and $healthy.version -eq '1.42.7' -and $healthy.auth -eq 'authenticated') "$runtime preflight missed healthy local requirements."
        Assert-True ($healthy.model -eq $policy.runtimes.$runtime.routine.model -and $healthy.modelAccess -eq 'unverified' -and $healthy.desktopTools -eq 'unverified') "$runtime preflight misrepresented model routing or unprobed capabilities."
        Assert-True ($probeOutput -notmatch 'private-fixture-marker') "$runtime preflight exposed private probe text."

        $env:P1_DISPATCH_FIXTURE_MODE = 'signed-out'
        $missingTool = 'p1-fixture-absent-cli'
        $probeOutput = Invoke-Fixture $dispatchCommand ($dispatchArguments + @('-Runtime', $runtime, '-Preflight', '-Json', '-RequiredTool', $missingTool))
        $notReady = $probeOutput | ConvertFrom-Json
        Assert-True (-not $notReady.ready -and $notReady.cliAvailable -and $notReady.auth -eq 'missing' -and @($notReady.missingTools) -contains $missingTool) "$runtime preflight did not report sign-out and the missing required tool."
        Assert-True ($probeOutput -notmatch 'private-fixture-marker') "$runtime preflight exposed private sign-out text."
    }
    Assert-True ([IO.File]::ReadAllText($taskPath) -ceq $taskBefore -and [IO.File]::ReadAllText($sourcePath) -ceq 'before') 'Preflight changed the task or source.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $project ".agent-coordination/artifacts/$taskId"))) 'Preflight wrote dispatch artifacts.'
    $blocked = Invoke-Fixture $dispatchCommand ($dispatchArguments + @('-Runtime', 'claude', '-Actor', $owner, '-Execute', '-RequiredTool', 'p1-fixture-absent-cli')) -Fails
    Assert-True ($blocked -match 'Preflight failed before dispatch' -and [IO.File]::ReadAllText($taskPath) -ceq $taskBefore) 'Failed required-tool preflight started execution or changed the task.'

    $env:P1_DISPATCH_FIXTURE_MODE = 'coordinator-qa'
    Invoke-Fixture $boardCommand @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Manual-only fixture', '-Evidence', 'No machine check in plan', '-NoChecksReason', 'This fixture tests rejection') | Out-Null
    $executionArguments = $dispatchArguments + @('-Runtime', 'claude', '-Actor', $owner, '-Execute', '-Json')
    $blocked = Invoke-Fixture $dispatchCommand $executionArguments -Fails
    Assert-True ($blocked -match 'Agent returned needs-input') 'Coordinator QA marker was accepted without executable checks.'

    Invoke-Fixture $boardCommand @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Executable fixture verification', '-Evidence', 'Local plan', '-CheckFile', 'checks.json') | Out-Null
    $env:P1_DISPATCH_FIXTURE_MODE = 'ordinary-needs-input'
    $blocked = Invoke-Fixture $dispatchCommand $executionArguments -Fails
    $task = [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
    Assert-True ($blocked -match 'Agent returned needs-input' -and $task.status -eq 'blocked' -and -not $task.runs[-1].passed -and -not $task.runs[-1].pendingQa) 'An ordinary needs-input report did not block properly.'

    $env:P1_DISPATCH_FIXTURE_MODE = 'coordinator-qa'
    $pending = Invoke-Fixture $dispatchCommand $executionArguments | ConvertFrom-Json
    $task = [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
    Assert-True ($pending.pendingQa -and $pending.outcome -eq 'needs-input' -and $task.status -eq 'claimed') 'The permission marker did not leave a claimed task pending coordinator QA.'
    Assert-True ($task.runs[-1].pendingQa -and -not $task.runs[-1].passed -and -not $task.qa -and -not $task.execution) 'A coordinator QA marker was recorded as passing or left a running lease.'
    $resume = Invoke-Fixture $boardCommand @('resume', '-ProjectPath', $project, '-Id', $taskId, '-Json') | ConvertFrom-Json
    Assert-True ($resume.pendingQa -and $resume.nextAction -eq 'qa' -and $resume.latestRun.id -eq $task.runs[-1].id) 'Resume did not direct the coordinator to the current pending QA handoff.'
    Invoke-Fixture $boardCommand @('complete', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-QaSummary', 'Premature', '-Evidence', 'Fixture') -Fails | Out-Null
    Invoke-Fixture $boardCommand @('qa', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner) | Out-Null
    Invoke-Fixture $boardCommand @('complete', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-QaSummary', 'Verified planned check', '-Evidence', 'Fixture edit') | Out-Null
    $task = [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
    Assert-True ($task.status -eq 'complete' -and $task.qa.passed -and $task.qa.checks[0].name -eq 'verify-edit') 'Coordinator QA did not validate and complete the edited fixture.'
    Write-Host 'Claude and Codex preflight passed authentication, tool discovery, redaction and read-only checks. Coordinator QA accepted only a planned permission handoff and still required a passing check.'
} finally {
    $env:P1_DISPATCH_FIXTURE_MODE = $previousFixtureMode
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
