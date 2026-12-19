[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$evaluationCommand = Join-Path $repositoryRoot 'scripts/evaluate-offline.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "p2-offline-comparison-$([guid]::NewGuid().ToString('N'))"
$baselinePath = Join-Path $fixtureRoot 'baseline.json'
$candidatePath = Join-Path $fixtureRoot 'candidate.json'
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Write-Manifest([string]$Path, $Manifest) {
    [IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $Manifest -Depth 12), $utf8)
}

function Invoke-Evaluation([string[]]$Arguments, [int]$ExpectedExit = 0) {
    $ErrorActionPreference = 'Continue'
    $lines = & $powerShellPath -NoProfile -ExecutionPolicy Bypass -File $evaluationCommand -InputPath $candidatePath @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $lines -join "`n"
    Assert-True ($exitCode -eq $ExpectedExit) "Unexpected evaluation exit $exitCode (expected $ExpectedExit).`n$output"
    return $output
}

function New-Manifest([object[]]$Runs, $InputTokens, [int]$OutputTokens, [int]$CacheWriteTokens) {
    return @{
        schemaVersion = 1
        evaluator = @{ id = 'synthetic-integration'; version = '1' }
        fixture = @{ id = 'paired-claude-codex-evidence'; version = '1' }
        expectedRuns = $Runs
        usage = @(
            @{
                callId = 'aggregate-fixture-call'
                runtime = 'codex'
                requestedModel = 'fixture-requested'
                observedModel = 'fixture-served'
                observationSource = 'synthetic-provider-receipt'
                inputTokens = $InputTokens
                outputTokens = $OutputTokens
                cacheReadTokens = 0
                cacheWriteTokens = $CacheWriteTokens
            }
        )
    }
}

try {
    New-Item -ItemType Directory -Path $fixtureRoot | Out-Null
    $pass = @{ status = 'completed'; passed = 1; failed = 0; skipped = 0; outcome = 'pass' }
    $fail = @{ status = 'completed'; passed = 0; failed = 1; skipped = 0; outcome = 'fail' }
    $baseline = New-Manifest @(
        @{ runId = 'claude-case'; result = $pass }
        @{ runId = 'codex-case'; result = $pass }
    ) 100 20 5
    $candidate = New-Manifest @(
        @{ runId = 'codex-case'; result = $pass }
        @{ runId = 'claude-case'; result = $pass }
    ) 130 12 8
    Write-Manifest $baselinePath $baseline
    Write-Manifest $candidatePath $candidate
    $baselineHash = (Get-FileHash -LiteralPath $baselinePath).Hash
    $candidateHash = (Get-FileHash -LiteralPath $candidatePath).Hash
    $outputPath = Join-Path $fixtureRoot 'comparison.json'
    $compareArgs = @('-BaselinePath', $baselinePath)

    $single = Invoke-Evaluation @() | ConvertFrom-Json
    Assert-True (-not $single.PSObject.Properties['comparison'] -and $single.denominator.expected -eq 2 -and $single.certificationStatus -eq 'complete') 'Single-manifest evaluation changed shape.'
    $comparison = Invoke-Evaluation ($compareArgs + @('-OutputPath', $outputPath)) | ConvertFrom-Json
    Assert-True ($comparison.certificationStatus -eq 'complete' -and $comparison.baseline.certificationStatus -eq 'complete' -and $comparison.candidate.certificationStatus -eq 'complete') 'Two complete, comparable reports did not certify.'
    Assert-True ($comparison.baseline.provenance.rawSha256 -eq $baselineHash -and $comparison.candidate.provenance.rawSha256 -eq $candidateHash) 'The comparison lost one of the source manifest byte hashes.'
    Assert-True ($comparison.comparison.passDelta -eq 0 -and @($comparison.comparison.regressions).Count -eq 0 -and @($comparison.comparison.improvements).Count -eq 0 -and @($comparison.comparison.coverageLoss).Count -eq 0) 'Stable outcomes were reported as changed, or order affected the comparison.'
    $delta = $comparison.comparison.usageDelta
    Assert-True ($delta.inputTokens -eq 30 -and $delta.outputTokens -eq -8 -and $delta.cacheReadTokens -eq 0 -and $delta.cacheWriteTokens -eq 3) 'Known deltas must be candidate minus baseline without combining cache and token fields.'
    $outputHash = (Get-FileHash -LiteralPath $outputPath).Hash
    Invoke-Evaluation ($compareArgs + @('-OutputPath', $outputPath)) 1 | Out-Null
    Invoke-Evaluation ($compareArgs + @('-OutputPath', $baselinePath)) 1 | Out-Null
    Invoke-Evaluation ($compareArgs + @('-OutputPath', $candidatePath)) 1 | Out-Null
    Assert-True ((Get-FileHash -LiteralPath $outputPath).Hash -eq $outputHash -and (Get-FileHash -LiteralPath $baselinePath).Hash -eq $baselineHash -and (Get-FileHash -LiteralPath $candidatePath).Hash -eq $candidateHash) 'Comparison modified a source manifest or previously published report.'

    $baseline = New-Manifest @(
        @{ runId = 'regressed'; result = $pass }
        @{ runId = 'improved'; result = $fail }
        @{ runId = 'coverage-lost'; result = $pass }
        @{ runId = 'coverage-gained'; result = @{ status = 'skipped' } }
        @{ runId = 'stable'; result = $pass }
    ) 100 20 5
    $candidate = New-Manifest @(
        @{ runId = 'stable'; result = $pass }
        @{ runId = 'coverage-lost'; result = @{ status = 'timedOut' } }
        @{ runId = 'coverage-gained'; result = $fail }
        @{ runId = 'improved'; result = $pass }
        @{ runId = 'regressed'; result = $fail }
    ) $null 20 5
    Write-Manifest $baselinePath $baseline
    Write-Manifest $candidatePath $candidate
    $comparison = Invoke-Evaluation $compareArgs 2 | ConvertFrom-Json
    Assert-True ($comparison.certificationStatus -eq 'incomplete' -and $comparison.comparison.passDelta -eq -1) 'Incomplete evidence must preserve the report and expose loss of passing outcomes.'
    Assert-True (($comparison.comparison.regressions -join ',') -ceq 'regressed' -and ($comparison.comparison.improvements -join ',') -ceq 'improved' -and ($comparison.comparison.coverageLoss -join ',') -ceq 'coverage-lost' -and ($comparison.comparison.coverageGain -join ',') -ceq 'coverage-gained') 'Quality changes and coverage changes were not distinguished by run ID.'
    Assert-True ($null -eq $comparison.comparison.usageDelta.inputTokens -and $comparison.comparison.usageDelta.outputTokens -eq 0) 'Unknown usage was coerced to a measured delta.'

    $candidateText = [IO.File]::ReadAllText($candidatePath)
    $candidate.fixture.version = '2'
    Write-Manifest $candidatePath $candidate
    Invoke-Evaluation $compareArgs 1 | Out-Null
    $candidate.fixture.version = '1'
    $candidate.evaluator.id = 'other-evaluator'
    Write-Manifest $candidatePath $candidate
    Invoke-Evaluation $compareArgs 1 | Out-Null
    $candidate = $candidateText | ConvertFrom-Json
    $candidate.expectedRuns[0].runId = 'STABLE'
    Write-Manifest $candidatePath $candidate
    Invoke-Evaluation $compareArgs 1 | Out-Null
    Assert-True (@(Get-ChildItem -LiteralPath $fixtureRoot -Filter '.offline-*.tmp' -File -Force).Count -eq 0) 'Comparison left staging files behind.'
    Write-Host 'Offline comparison passed exact paired run IDs, quality and coverage changes, usage deltas, provenance, incomplete status, and immutable paths.'
} finally {
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
