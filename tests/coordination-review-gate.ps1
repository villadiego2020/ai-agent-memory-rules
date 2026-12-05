[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$hostExecutable = (Get-Process -Id $PID).Path
$boardCommand = Join-Path $repo 'scripts/coordination.ps1'
$orchestrator = Join-Path $repo 'scripts/orchestrate.ps1'
$temp = Join-Path ([IO.Path]::GetTempPath()) "coordination-review-gate-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $temp 'project'
$stub = Join-Path $temp 'review stub.ps1'

function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "Assertion failed: $Message" } }

function Invoke-CommandFile {
    param([string]$Script, [string[]]$Arguments, [switch]$Fails)
    $ErrorActionPreference = 'Continue'
    $output = @(& $hostExecutable -NoProfile -ExecutionPolicy Bypass -File $Script @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($Fails -and $exitCode -eq 0) { throw "Expected rejection: $Script $($Arguments -join ' ')`n$output" }
    if (-not $Fails -and $exitCode -ne 0) { throw "Command failed ($exitCode): $Script $($Arguments -join ' ')`n$output" }
    return ($output -join "`n")
}

function Read-Task([string]$Id) {
    return Get-Content -LiteralPath (Join-Path $project ".agent-coordination/tasks/$Id.json") -Raw | ConvertFrom-Json
}

try {
    New-Item -ItemType Directory -Path $project -Force | Out-Null
    & git init --quiet $project
    & git -C $project config user.name 'Review Gate Test'
    & git -C $project config user.email 'review-gate@example.invalid'
    [IO.File]::WriteAllText((Join-Path $project 'value.txt'), 'initial')
    [IO.File]::WriteAllText((Join-Path $project '.gitignore'), ".agent-coordination/artifacts/`n")
    & git -C $project add -A
    & git -C $project commit --quiet -m 'fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Fixture committed.'

    [IO.File]::WriteAllText($stub, @'
$ErrorActionPreference = 'Stop'
$argv = @($args)
$null = [Console]::In.ReadToEnd()
$report = if ($env:REVIEW_GATE_OUTCOME -eq 'fail') {
    [ordered]@{ schemaVersion = 1; outcome = 'fail'; summary = 'Reviewer found a defect.'; evidence = @('value.txt keeps an unhandled edge case'); limitations = @(); changedFiles = @() }
} elseif ($env:REVIEW_GATE_OUTCOME -eq 'needs-input') {
    [ordered]@{ schemaVersion = 1; outcome = 'needs-input'; summary = 'Reviewer lacked access.'; evidence = @(); limitations = @('no access'); changedFiles = @() }
} else {
    [ordered]@{ schemaVersion = 1; outcome = 'pass'; summary = 'Reviewer found no defects.'; evidence = @('value.txt inspected'); limitations = @(); changedFiles = @() }
}
$index = [Array]::IndexOf($argv, '--output-last-message')
[IO.File]::WriteAllText($argv[$index + 1], ($report | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
'@, [Text.UTF8Encoding]::new($false))

    $checks = @(@{ name = 'always-pass'; executable = $hostExecutable; arguments = @('-NoProfile', '-Command', 'exit 0'); workingDirectory = '.'; timeoutSeconds = 60 })
    [IO.File]::WriteAllText((Join-Path $project 'checks.json'), (ConvertTo-Json -InputObject $checks -Depth 6), [Text.UTF8Encoding]::new($false))
    & git -C $project add checks.json
    & git -C $project commit --quiet -m 'checks'

    Invoke-CommandFile $boardCommand @('init', '-ProjectPath', $project) | Out-Null
    Invoke-CommandFile $boardCommand @('new', '-ProjectPath', $project, '-Stack', 'tooling', '-Kind', 'feature', '-Risk', 'low', '-Title', 'Low risk change', '-Goal', 'Change value', '-Acceptance', 'Check passes', '-Owner', 'claude:impl', '-OwnedFile', 'value.txt') | Out-Null
    Invoke-CommandFile $boardCommand @('plan', '-ProjectPath', $project, '-Id', 'T-000001', '-Owner', 'claude:impl', '-Summary', 'Edit value.txt', '-Evidence', 'value.txt', '-CheckFile', 'checks.json') | Out-Null
    [IO.File]::WriteAllText((Join-Path $project 'value.txt'), 'changed')

    $env:REVIEW_GATE_OUTCOME = 'needs-input'
    Invoke-CommandFile $orchestrator @('-ProjectPath', $project, '-Id', 'T-000001', '-Phase', 'review', '-Actor', 'codex:reviewer', '-CliPath', $stub, '-Execute', '-TimeoutSeconds', '60') -Fails | Out-Null
    Assert-True (-not (Read-Task 'T-000001').review) 'A needs-input review is not recorded as a verdict.'

    $env:REVIEW_GATE_OUTCOME = 'fail'
    Invoke-CommandFile $orchestrator @('-ProjectPath', $project, '-Id', 'T-000001', '-Phase', 'review', '-Actor', 'codex:reviewer', '-CliPath', $stub, '-Execute', '-TimeoutSeconds', '60') -Fails | Out-Null
    $failed = Read-Task 'T-000001'
    Assert-True ($failed.review.verdict -eq 'fail' -and $failed.review.actor -eq 'codex:reviewer' -and $failed.review.verification -eq 'cli') 'A failing CLI review is recorded as a fail verdict.'
    Assert-True ($failed.status -eq 'blocked') 'A failing review blocks the task.'

    $qaOutput = Invoke-CommandFile $boardCommand @('qa', '-ProjectPath', $project, '-Id', 'T-000001', '-Owner', 'claude:impl') -Fails
    Assert-True ($qaOutput -like '*independent review failed*') 'QA refuses to certify a snapshot with a failing review on a low-risk task.'
    $completeOutput = Invoke-CommandFile $boardCommand @('complete', '-ProjectPath', $project, '-Id', 'T-000001', '-Owner', 'claude:impl', '-QaSummary', 'attempt', '-Evidence', 'value.txt') -Fails
    Assert-True ((Read-Task 'T-000001').status -ne 'complete') 'A low-risk task with a failing review cannot complete.'

    [IO.File]::WriteAllText((Join-Path $project 'value.txt'), 'fixed')
    $env:REVIEW_GATE_OUTCOME = 'pass'
    Invoke-CommandFile $orchestrator @('-ProjectPath', $project, '-Id', 'T-000001', '-Phase', 'review', '-Actor', 'codex:reviewer', '-CliPath', $stub, '-Execute', '-TimeoutSeconds', '60') | Out-Null
    Assert-True ((Read-Task 'T-000001').review.verdict -eq 'pass') 'A passing re-review replaces the failing verdict.'
    Invoke-CommandFile $boardCommand @('qa', '-ProjectPath', $project, '-Id', 'T-000001', '-Owner', 'claude:impl') | Out-Null
    Invoke-CommandFile $boardCommand @('complete', '-ProjectPath', $project, '-Id', 'T-000001', '-Owner', 'claude:impl', '-QaSummary', 'Re-reviewed and passed', '-Evidence', 'value.txt') | Out-Null
    Assert-True ((Read-Task 'T-000001').status -eq 'complete') 'The task completes after a passing re-review and QA.'

    Invoke-CommandFile $boardCommand @('new', '-ProjectPath', $project, '-Stack', 'tooling', '-Kind', 'feature', '-Risk', 'low', '-Title', 'Unreviewed low risk', '-Goal', 'Change value again', '-Acceptance', 'Check passes', '-Owner', 'claude:impl', '-OwnedFile', 'value.txt') | Out-Null
    Invoke-CommandFile $boardCommand @('plan', '-ProjectPath', $project, '-Id', 'T-000002', '-Owner', 'claude:impl', '-Summary', 'Edit value.txt', '-Evidence', 'value.txt', '-CheckFile', 'checks.json') | Out-Null
    [IO.File]::WriteAllText((Join-Path $project 'value.txt'), 'second change')
    Invoke-CommandFile $boardCommand @('qa', '-ProjectPath', $project, '-Id', 'T-000002', '-Owner', 'claude:impl') | Out-Null
    Invoke-CommandFile $boardCommand @('complete', '-ProjectPath', $project, '-Id', 'T-000002', '-Owner', 'claude:impl', '-QaSummary', 'Low risk without review', '-Evidence', 'value.txt') | Out-Null
    Assert-True ((Read-Task 'T-000002').status -eq 'complete') 'A low-risk task without any review still completes.'

    Write-Host 'Coordination review gate checks passed.'
} finally {
    Remove-Item Env:REVIEW_GATE_OUTCOME -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $temp) {
        $resolvedTemporary = [IO.Path]::GetFullPath($temp)
        if (-not $resolvedTemporary.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe cleanup path.' }
        Get-ChildItem -LiteralPath $resolvedTemporary -Recurse -Force | Sort-Object { $_.FullName.Length } -Descending | Remove-Item -Force
        Remove-Item -LiteralPath $resolvedTemporary -Force
    }
}
