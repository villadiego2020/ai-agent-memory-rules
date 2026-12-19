[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boardCommand = Join-Path $repositoryRoot 'scripts/coordination.ps1'
$dispatchCommand = Join-Path $repositoryRoot 'scripts/orchestrate.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "p2-dispatch-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $fixtureRoot 'project'
$taskId = 'T-000001'
$taskPath = Join-Path $project ".agent-coordination/tasks/$taskId.json"
$mockCli = Join-Path $fixtureRoot 'mock agent.ps1'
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

function Read-Task {
    return [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
}

function Invoke-Dispatch([string]$Runtime, [int]$Budget, [switch]$Execute, [switch]$Fails) {
    $arguments = @('-Id', $taskId, '-ProjectPath', $project, '-Phase', 'review', '-Runtime', $Runtime, '-Actor', "$($Runtime):p2-review", '-CliPath', $mockCli, '-TimeoutSeconds', '25', '-ContextBudgetChars', [string]$Budget)
    if ($Execute) { $arguments += @('-Execute', '-Json') }
    return Invoke-Fixture $dispatchCommand $arguments -Fails:$Fails
}

$previousCaptureRoot = $env:P2_TEST_CAPTURE_ROOT
$previousFixtureMode = $env:P2_TEST_USAGE_MODE
try {
    New-Item -ItemType Directory -Path $project -Force | Out-Null
    $sourcePath = Join-Path $project 'source.txt'
    [IO.File]::WriteAllText($sourcePath, "initial fixture`n", $utf8)
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not initialize the dispatch fixture.'
    & git -C $project add -- .
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not stage the dispatch fixture.'
    & git -C $project -c user.name='Dispatch Fixture' -c user.email='dispatch@example.invalid' commit --quiet -m 'Dispatch fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not commit the dispatch fixture.'
    [IO.File]::WriteAllText($mockCli, @'
$ErrorActionPreference = 'Stop'
$mode = $env:P2_TEST_USAGE_MODE
$argv = @($args)
$responseIndex = [Array]::IndexOf($argv, '--output-last-message')
$runtime = if ($responseIndex -ge 0) { 'codex' } else { 'claude' }
$reader = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.UTF8Encoding]::new($false, $true))
try { $prompt = $reader.ReadToEnd() } finally { $reader.Dispose() }
[IO.File]::WriteAllText((Join-Path $env:P2_TEST_CAPTURE_ROOT "$runtime.txt"), $prompt, [Text.UTF8Encoding]::new($false))
$report = @{
    schemaVersion = 1
    outcome = if ($mode -eq 'known') { 'pass' } else { 'fail' }
    summary = 'Private-fixture-marker from worker'
    evidence = @('Synthetic review inspected the supplied content')
    limitations = @()
    changedFiles = @()
}
if ($runtime -eq 'codex') {
    if ($argv -cnotcontains '--json') { throw 'Codex fixture expected --json events.' }
    [IO.File]::WriteAllText($argv[$responseIndex + 1], ($report | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
    @{ type = 'item.completed'; usage = @{ input_tokens = 9999 }; model = 'irrelevant-fixture-model' } | ConvertTo-Json -Depth 8 -Compress
    if ($mode -eq 'known') {
        @{ type = 'turn.completed'; usage = @{ input_tokens = 130; output_tokens = 21; cached_input_tokens = 47; cache_write_input_tokens = 3 } } | ConvertTo-Json -Depth 8 -Compress
    } elseif ($mode -eq 'invalid') {
        @{ type = 'turn.completed'; usage = @{ input_tokens = $true; output_tokens = '6'; cached_input_tokens = -10; cache_write_input_tokens = 9007199254740992 } } | ConvertTo-Json -Depth 8 -Compress
    }
} else {
    $envelope = @{ structured_output = $report }
    if ($mode -eq 'known') {
        $envelope.usage = @{ input_tokens = 90; output_tokens = 13; cache_read_input_tokens = 17; cache_creation_input_tokens = 7 }
        $envelope.modelUsage = @{ 'claude-fixture-served' = @{ inputTokens = 90 } }
        $envelope.total_cost_usd = 0.0125
    } else {
        $envelope.usage = @{ input_tokens = '90'; output_tokens = 6 }
        $envelope.modelUsage = @{ 'claude-fixture-served' = @{}; 'other-fixture-model' = @{} }
        $envelope.total_cost_usd = '0.0125'
    }
    $envelope | ConvertTo-Json -Depth 10 -Compress
}
'@, $utf8)
    $env:P2_TEST_CAPTURE_ROOT = $fixtureRoot
    $env:P2_TEST_USAGE_MODE = 'known'
    $owner = 'codex:fixture-owner'
    Invoke-Fixture $boardCommand @('init', '-ProjectPath', $project) | Out-Null
    Invoke-Fixture $boardCommand @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'P2 dispatch fixture', '-Goal', 'Retain the required task context', '-Acceptance', 'The kept acceptance criterion', '-Owner', $owner, '-OwnedFile', 'source.txt') | Out-Null
    Invoke-Fixture $boardCommand @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Manual fixture review', '-Evidence', 'Review fixture', '-NoChecksReason', 'No product code in this fixture') | Out-Null

    $compact = Invoke-Dispatch 'codex' 65536 | ConvertFrom-Json
    $targetBudget = $compact.prompt.Length + 1000
    $rocket = [char]::ConvertFromUtf32(0x1F680)
    $rows = @('DIFF-START-FIXTURE') + @(1..145 | ForEach-Object { "Row $_ with Unicode $rocket and enough filler to exceed the explicit context budget." }) + @('DIFF-TAIL-FIXTURE')
    [IO.File]::WriteAllLines($sourcePath, $rows, $utf8)
    $uncut = Invoke-Dispatch 'codex' 65536 | ConvertFrom-Json
    Assert-True (-not $uncut.contextBudget.truncated -and $uncut.prompt.Contains('DIFF-TAIL-FIXTURE')) 'A generous context budget lost review evidence unexpectedly.'
    $before = [IO.File]::ReadAllText($taskPath)
    $tooSmall = Invoke-Dispatch 'codex' 1024 -Execute -Fails
    Assert-True ($tooSmall -match '(?i)context|budget' -and [IO.File]::ReadAllText($taskPath) -ceq $before -and -not (Test-Path -LiteralPath (Join-Path $fixtureRoot 'codex.txt'))) 'An impossible budget should reject before executing or leasing the task.'

    foreach ($runtime in 'codex', 'claude') {
        $preview = Invoke-Dispatch $runtime $targetBudget | ConvertFrom-Json
        Assert-True ($preview.contextBudget.truncated -and $preview.contextBudget.limitChars -eq $targetBudget -and $preview.prompt.Length -le $targetBudget -and $preview.contextBudget.promptChars -eq $preview.prompt.Length) "$runtime preview budget does not match its emitted prompt."
        foreach ($requiredText in 'P2 dispatch fixture', 'The kept acceptance criterion', 'source.txt', 'DIFF-START-FIXTURE') {
            Assert-True ($preview.prompt.Contains($requiredText)) "$runtime truncation removed required task or diff context: $requiredText"
        }
        Assert-True (-not $preview.prompt.Contains('DIFF-TAIL-FIXTURE') -and -not $preview.prompt.Contains([string][char]0xFFFD)) "$runtime budget leaked the diff tail or produced broken Unicode."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $fixtureRoot "$runtime.txt"))) "$runtime preview launched the worker."
        Invoke-Dispatch $runtime $targetBudget -Execute | Out-Null
        $receipt = (Read-Task).runs[-1]
        $sent = [IO.File]::ReadAllText((Join-Path $fixtureRoot "$runtime.txt"))
        Assert-True ($sent -ceq $preview.prompt -and $receipt.contextBudget.truncated -and $receipt.contextBudget.promptChars -eq $sent.Length -and $receipt.contextBudget.limitChars -eq $targetBudget) "$runtime sent prompt differs from its preview or receipt."
        Assert-True ($receipt.passed -and $receipt.outcome -eq 'pass' -and $null -ne $receipt.durationMs -and $receipt.durationMs -ge 0) "$runtime lost the run verdict or duration."
        $usage = $receipt.usage
        if ($runtime -eq 'codex') {
            Assert-True ($usage.source -eq 'codex-turn-completed' -and $usage.inputTokens -eq 130 -and $usage.outputTokens -eq 21 -and $usage.cacheReadTokens -eq 47 -and $usage.cacheWriteTokens -eq 3 -and $null -eq $usage.costUsd -and $null -eq $usage.observedModel) 'Codex receipt confused terminal usage with unrelated events or invented unreported cost/model.'
        } else {
            Assert-True ($usage.source -eq 'claude-result' -and $usage.inputTokens -eq 90 -and $usage.outputTokens -eq 13 -and $usage.cacheReadTokens -eq 17 -and $usage.cacheWriteTokens -eq 7 -and [decimal]$usage.costUsd -eq [decimal]0.0125 -and $usage.observedModel -eq 'claude-fixture-served') 'Claude receipt lost reported model, cost or cache accounting.'
            Assert-True ($receipt.model -ne $usage.observedModel) 'Claude requested model was overwritten with observed identity.'
        }
    }
    foreach ($mode in 'invalid', 'missing') {
        $env:P2_TEST_USAGE_MODE = $mode
        Invoke-Dispatch 'codex' $targetBudget -Execute -Fails | Out-Null
        $receipt = (Read-Task).runs[-1]
        Assert-True ($receipt.outcome -eq 'fail' -and -not $receipt.passed -and $null -eq $receipt.usage.inputTokens -and $null -eq $receipt.usage.outputTokens -and $null -eq $receipt.usage.cacheReadTokens -and $null -eq $receipt.usage.cacheWriteTokens) "Codex accepted invalid or missing terminal usage ($mode)."
    }
    $env:P2_TEST_USAGE_MODE = 'invalid'
    Invoke-Dispatch 'claude' $targetBudget -Execute -Fails | Out-Null
    $receipt = (Read-Task).runs[-1]
    Assert-True ($receipt.outcome -eq 'fail' -and $null -eq $receipt.usage.inputTokens -and $receipt.usage.outputTokens -eq 6 -and $null -eq $receipt.usage.observedModel -and $null -eq $receipt.usage.costUsd) 'Claude coerced malformed usage or selected a model from ambiguous telemetry.'

    Invoke-Fixture $boardCommand @('new', '-ProjectPath', $project, '-Kind', 'analysis', '-Risk', 'low', '-Title', 'Legacy receipt fixture', '-Goal', 'Report legacy failures accurately', '-Acceptance', 'Classify historical receipt', '-Owner', 'codex:legacy') | Out-Null
    $legacyPath = Join-Path $project '.agent-coordination/tasks/T-000002.json'
    $legacyTask = [IO.File]::ReadAllText($legacyPath) | ConvertFrom-Json
    $legacyTask.runs = @(@{ id = 'legacy-fixture-run'; runtime = 'codex'; phase = 'analysis'; model = 'legacy-fixture-model'; passed = $false; failure = 'Private-fixture-marker from legacy run' })
    [IO.File]::WriteAllText($legacyPath, ($legacyTask | ConvertTo-Json -Depth 25), $utf8)
    $before = [IO.File]::ReadAllText($taskPath)
    $legacyBefore = [IO.File]::ReadAllText($legacyPath)
    $insightsArgs = @('insights', '-ProjectPath', $project, '-Json')
    $insights = Invoke-Fixture $boardCommand ($insightsArgs + @('-Id', $taskId)) | ConvertFrom-Json
    Assert-True ($insights.runCount -eq 5 -and @($insights.groups).Count -eq 2) 'Insights did not filter to the requested task or group by runtime, requested model and phase.'
    $codexGroup = $insights.groups | Where-Object runtime -eq 'codex'
    $claudeGroup = $insights.groups | Where-Object runtime -eq 'claude'
    Assert-True ($codexGroup.phase -eq 'review' -and $codexGroup.model -eq (Read-Task).runs[0].model -and $codexGroup.attempts -eq 3 -and $codexGroup.retries -eq 2 -and $codexGroup.passed -eq 1 -and $codexGroup.failed -eq 2) 'Codex attempts, retry count or outcomes are incorrect.'
    Assert-True ($null -eq $codexGroup.inputTokens.total -and $codexGroup.inputTokens.knownCount -eq 1 -and $codexGroup.inputTokens.knownSubtotal -eq 130 -and $codexGroup.durationMs.knownCount -eq 3 -and $null -ne $codexGroup.durationMs.total) 'Codex partial telemetry was treated as a complete total.'
    Assert-True ($codexGroup.truncated -eq 3 -and $codexGroup.promptChars.knownCount -eq 3 -and [Math]::Abs($codexGroup.retryRate - (2.0 / 3.0)) -lt 0.000001) 'Context and retry aggregates do not match the dispatch history.'
    Assert-True ($claudeGroup.phase -eq 'review' -and $claudeGroup.attempts -eq 2 -and $claudeGroup.retries -eq 1 -and $claudeGroup.outputTokens.total -eq 19 -and $null -eq $claudeGroup.costUsd.total -and $claudeGroup.costUsd.knownCount -eq 1 -and [decimal]$claudeGroup.costUsd.knownSubtotal -eq [decimal]0.0125 -and ($claudeGroup.observedModels -join ',') -ceq 'claude-fixture-served') 'Claude aggregate lost its complete output or authoritative observed model, or overstated cost coverage.'
    $repeat = @($insights.suggestions | Where-Object code -eq 'repeated-failure')
    Assert-True ($repeat.Count -eq 1 -and $repeat[0].count -eq 2 -and ($repeat[0].evidence | ConvertTo-Json -Compress -Depth 8) -match $taskId) 'Insights did not trace repeated failures to task evidence.'
    $allText = Invoke-Fixture $boardCommand $insightsArgs
    $all = $allText | ConvertFrom-Json
    $legacy = $all.groups | Where-Object model -eq 'legacy-fixture-model'
    Assert-True ($all.runCount -eq 6 -and $legacy.errors -eq 1 -and $legacy.failed -eq 0 -and $null -eq $legacy.durationMs.total) 'Legacy unclassified failures must remain errors with unknown metrics.'
    Assert-True ($allText -notmatch 'Private-fixture-marker' -and [IO.File]::ReadAllText($taskPath) -ceq $before -and [IO.File]::ReadAllText($legacyPath) -ceq $legacyBefore) 'Insights leaked raw worker text or mutated task records.'

    $reworkId = 'T-000003'
    Invoke-Fixture $boardCommand @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'Rework fixture', '-Goal', 'Separate confirmed rework from retries', '-Acceptance', 'One implementation follows an explicit failure', '-OwnedFile', 'rework.txt', '-Owner', 'codex:rework') | Out-Null
    $reworkPath = Join-Path $project ".agent-coordination/tasks/$reworkId.json"
    $reworkTask = [IO.File]::ReadAllText($reworkPath) | ConvertFrom-Json
    $reworkTask.runs = @(
        @{ id = 'review-failed'; runtime = 'claude'; phase = 'review'; model = 'claude-fixture'; outcome = 'fail'; passed = $false }
        @{ id = 'implementation-after-failure'; runtime = 'codex'; phase = 'implement'; model = 'codex-fixture'; outcome = 'pass'; passed = $true; usage = @{ inputTokens = 9007199254740991 } }
        @{ id = 'review-needs-input'; runtime = 'claude'; phase = 'review'; model = 'claude-fixture'; outcome = 'needs-input'; passed = $false }
        @{ id = 'review-unclassified'; runtime = 'claude'; phase = 'review'; model = 'claude-fixture'; passed = $false }
        @{ id = 'ordinary-rerun'; runtime = 'codex'; phase = 'implement'; model = 'codex-fixture'; outcome = 'pass'; passed = $true; usage = @{ inputTokens = 2 } }
    )
    [IO.File]::WriteAllText($reworkPath, ($reworkTask | ConvertTo-Json -Depth 25), $utf8)
    $reworkReport = Invoke-Fixture $boardCommand ($insightsArgs + @('-Id', $reworkId)) | ConvertFrom-Json
    $implementation = $reworkReport.groups | Where-Object phase -eq 'implement'
    Assert-True ($implementation.attempts -eq 2 -and $implementation.retries -eq 1 -and $implementation.reworkAttempts -eq 1 -and $implementation.reworkRate -eq 0.5) 'Rework must count the first implementation after an explicit failure and ignore later needs-input and unknown verdicts.'
    $overflow = $implementation.inputTokens
    Assert-True ($overflow.status -eq 'overflow' -and $null -eq $overflow.total -and $overflow.knownCount -eq 2 -and $overflow.knownSubtotal -is [string] -and $overflow.knownSubtotal -ceq '9007199254740993') 'An out-of-range aggregate must retain its precise decimal text without an unsafe JSON number.'

    $extraArgument = 'OMIT-NONESSENTIAL-CHECK-ARGUMENT'
    $check = @{ name = 'retained-check-name'; executable = $powerShellPath; arguments = @('-NoProfile', '-Command', $extraArgument); workingDirectory = '.'; timeoutSeconds = 20 }
    $checksPath = 'preview-checks.json'
    [IO.File]::WriteAllText((Join-Path $project $checksPath), (ConvertTo-Json -InputObject @($check) -Depth 6), $utf8)
    $longSummary = 'OMIT-NONESSENTIAL-SUMMARY ' + ('filler ' * 800)
    Invoke-Fixture $boardCommand @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', $longSummary, '-Evidence', 'RETAIN-PLAN-EVIDENCE', '-CheckFile', $checksPath) | Out-Null
    $defaultPreview = Invoke-Fixture $dispatchCommand @('-Id', $taskId, '-ProjectPath', $project, '-Phase', 'review', '-Runtime', 'codex', '-Actor', 'codex:p2-review', '-CliPath', $mockCli) | ConvertFrom-Json
    Assert-True ($defaultPreview.contextBudget.limitChars -eq 32000 -and -not $defaultPreview.contextBudget.truncated -and $defaultPreview.prompt.Contains($extraArgument)) 'The review role did not use its default context budget.'
    $compressed = Invoke-Dispatch 'codex' $targetBudget | ConvertFrom-Json
    Assert-True ($compressed.contextBudget.truncated -and $compressed.prompt.Length -le $targetBudget -and $compressed.prompt.Contains('contextOmissions') -and $compressed.prompt.Contains('RETAIN-PLAN-EVIDENCE') -and $compressed.prompt.Contains('retained-check-name') -and -not $compressed.prompt.Contains($extraArgument) -and -not $compressed.prompt.Contains('OMIT-NONESSENTIAL-SUMMARY')) 'Compaction omitted required evidence or did not disclose omitted plan details.'
    Write-Host 'Claude and Codex context budgets, provider usage, outcome and rework metrics, partial-coverage insights, and read-only suggestions passed.'
} finally {
    $env:P2_TEST_CAPTURE_ROOT = $previousCaptureRoot
    $env:P2_TEST_USAGE_MODE = $previousFixtureMode
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
