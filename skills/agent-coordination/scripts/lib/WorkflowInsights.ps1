# Read only structured board receipts. Never import prompts, responses or process logs.
function Get-InsightField {
    param($Record, [string]$Field)
    if ($null -ne $Record -and $Record.PSObject.Properties[$Field]) { return ,$Record.$Field }
    return $null
}

function Add-InsightValue {
    param($Metric, $Value, [switch]$Money)
    if ($null -eq $Value) { return }
    if ($Value -isnot [int] -and $Value -isnot [long] -and
        -not ($Money -and ($Value -is [decimal] -or $Value -is [double]))) { return }
    if (-not ($Value -ge 0 -and $Value -le 9007199254740991)) { return }
    $Metric.knownCount++
    $Metric.knownSubtotal += [decimal]$Value
}

function Get-RepeatedCheckSuggestions {
    param($Context, $Task, [ref]$Bytes)
    $failed = @{}
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $Task.artifacts) {
        if ($entry -isnot [string] -or $entry.Replace('\','/') -notmatch '/([a-f0-9]{32})/qa\.json$') { continue }
        $runId = $Matches[1]
        $path = Join-Path $Context.board "artifacts/$($Task.id)/$runId/qa.json"
        if ($entry.Replace('\','/') -ne $path.Replace('\','/') -or -not $seen.Add($runId)) { continue }
        Assert-CoordinationPath $path
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $size = (Get-Item -LiteralPath $path).Length
        $Bytes.Value += $size
        if ($size -gt 2097152 -or $Bytes.Value -gt 67108864) { throw 'QA evidence exceeds the insights size limit.' }
        $receipt = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        if ($receipt.passed -isnot [bool] -or $receipt.passed -or $receipt.checks -isnot [array]) { continue }
        foreach ($check in $receipt.checks) {
            if ($check.name -isnot [string] -or $check.name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,79}$') { continue }
            if ($check.timedOut -ne $false -or $check.exitCode -eq 0) { continue }
            if (-not $failed.ContainsKey($check.name)) { $failed[$check.name] = [Collections.Generic.List[string]]::new() }
            $failed[$check.name].Add("$($Task.id)/$runId")
            break
        }
    }
    foreach ($name in ($failed.Keys | Sort-Object)) {
        $refs = $failed[$name]
        if ($refs.Count -lt 2) { continue }
        [pscustomobject]@{code='repeated-check'; check=$name; count=$refs.Count; evidence=@($refs | Select-Object -First 8)
            recommendation='Inspect the repeated check failures. If the cause matches, propose a regression case and a preventive rule for human review.'}
    }
}

function Get-WorkflowInsights {
    param($Context, [string]$Id)
    Assert-CoordinationPath $Context.tasks
    if (-not (Test-Path -LiteralPath $Context.tasks -PathType Container)) { throw 'An initialized board is required for insights.' }
    $ids = if ($Id) { $Id } else {
        Get-ChildItem -LiteralPath $Context.tasks -Filter 'T-*.json' -File | Sort-Object Name | ForEach-Object BaseName
    }
    $groups = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $metrics = @('durationMs','promptChars','inputTokens','outputTokens','cacheReadTokens','cacheWriteTokens','costUsd')
    $guidance = [ordered]@{
        'repeated-failure' = 'Compare failed verdicts and add a focused regression case for a confirmed common cause.'
        'repeated-error' = 'Check CLI availability, authentication and runtime logs before retrying this phase.'
        'repeated-input' = 'Check whether the task brief omits a required input or capability.'
        'repeated-delegation' = 'Assign the planned checks to the coordinator when worker permissions are insufficient.'
        'repeated-truncation' = 'Split the task or narrow the supplied evidence while preserving the acceptance criteria.'
    }
    $events = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $suggestions = [Collections.Generic.List[object]]::new()
    $runCount = 0
    $legacyTasks = 0
    $bytes = 0L
    foreach ($taskId in $ids) {
        $path = Get-CoordinationTaskPath $Context $taskId
        $bytes += (Get-Item -LiteralPath $path -ErrorAction Stop).Length
        if ($bytes -gt 67108864) { throw 'Board exceeds the 64 MiB insights limit. Select one task with -Id.' }
        $task = Read-CoordinationTask $Context $taskId -AllowLegacy
        if ($task.schemaVersion -eq 1) { $legacyTasks++; continue }
        foreach ($proposal in Get-RepeatedCheckSuggestions $Context $task ([ref]$bytes)) { $suggestions.Add($proposal) }
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $awaitingCorrection = $false
        foreach ($run in $task.runs) {
            if (++$runCount -gt 20000) { throw 'Too many runs. Select one task with -Id.' }
            foreach ($field in 'id','runtime','model','phase') {
                $label = Get-InsightField $run $field
                if ($label -isnot [string] -or $label -cnotmatch '^[a-zA-Z0-9_.:/+-]{1,160}$') { throw "Invalid $field in $taskId run receipt." }
            }
            if (-not $seenIds.Add($run.id)) { throw "Duplicate run ID in $taskId." }
            $key = "$($run.runtime)|$($run.model)|$($run.phase)"
            if (-not $groups.ContainsKey($key)) {
                $group = [ordered]@{
                    runtime=$run.runtime; model=$run.model; phase=$run.phase; attempts=0; retries=0; retryRate=0
                    reworkAttempts=0; reworkRate=$null
                    passed=0; failed=0; pendingQa=0; needsInput=0; errors=0; truncated=0; observedModels=@()
                }
                foreach ($name in $metrics) { $group[$name] = @{status='unknown'; total=$null; knownCount=0; knownSubtotal=[decimal]0} }
                $groups.Add($key,$group)
                $events[$key] = @{}
            }
            $group = $groups[$key]
            $group.attempts++
            if (-not $seen.Add($key)) { $group.retries++ }
            $outcome = Get-InsightField $run 'outcome'
            if (-not $outcome) {
                $outcome = if ((Get-InsightField $run 'pendingQa') -eq $true) { 'pending-qa' }
                    elseif ((Get-InsightField $run 'passed') -eq $true) { 'pass' } else { 'error' }
            }
            # A second benchmark or a permissions handoff alone is not evidence of a correction.
            if ($run.phase -eq 'implement') {
                if ($awaitingCorrection) { $group.reworkAttempts++ }
                $awaitingCorrection = ($outcome -eq 'fail')
            } elseif ($run.phase -eq 'review' -and $outcome -in 'fail','pass') {
                $awaitingCorrection = ($outcome -eq 'fail')
            }
            $signals = @(switch ($outcome) {
                'pass' { $group.passed++ }
                'fail' { $group.failed++; 'repeated-failure' }
                'pending-qa' { $group.pendingQa++; 'repeated-delegation' }
                'needs-input' { $group.needsInput++; 'repeated-input' }
                default { $group.errors++; 'repeated-error' }
            })
            $budget = Get-InsightField $run 'contextBudget'
            if ((Get-InsightField $budget 'truncated') -eq $true) { $group.truncated++; $signals += 'repeated-truncation' }
            foreach ($signal in $signals) {
                if (-not $events[$key].ContainsKey($signal)) { $events[$key][$signal] = [Collections.Generic.List[string]]::new() }
                $events[$key][$signal].Add("$taskId/$($run.id)")
            }
            $usage = Get-InsightField $run 'usage'
            $observed = Get-InsightField $usage 'observedModel'
            if ($observed -is [string] -and $observed -cmatch '^[a-zA-Z0-9_.:/+-]{1,160}$' -and $observed -cnotin $group.observedModels) {
                $group.observedModels += $observed
            }
            Add-InsightValue $group.durationMs (Get-InsightField $run 'durationMs')
            Add-InsightValue $group.promptChars (Get-InsightField $budget 'promptChars')
            foreach ($name in $metrics[2..6]) {
                Add-InsightValue $group[$name] (Get-InsightField $usage $name) -Money:($name -eq 'costUsd')
            }
        }
    }
    foreach ($key in $groups.Keys) {
        $group = $groups[$key]
        $group.retryRate = $group.retries / $group.attempts
        if ($group.phase -eq 'implement') { $group.reworkRate = $group.reworkAttempts / $group.attempts }
        foreach ($name in $metrics) {
            $metric = $group[$name]
            if ($metric.knownSubtotal -gt 9007199254740991) {
                # Preserve the exact subtotal for clients that decode every JSON number as a double.
                $metric.status = 'overflow'
                $metric.knownSubtotal = $metric.knownSubtotal.ToString([Globalization.CultureInfo]::InvariantCulture)
            } elseif ($metric.knownCount -eq $group.attempts) {
                $metric.status = 'known'
                $metric.total = $metric.knownSubtotal
            }
        }
        foreach ($code in $guidance.Keys) {
            $refs = $events[$key][$code]
            if ($null -eq $refs -or $refs.Count -lt 2) { continue }
            $suggestions.Add(@{code=$code; count=$refs.Count; evidence=@($refs | Select-Object -First 8)
                runtime=$group.runtime; model=$group.model; phase=$group.phase; recommendation=$guidance[$code]})
        }
    }
    [pscustomobject]@{runCount=$runCount; skippedLegacyTasks=$legacyTasks; groups=@($groups.Values); suggestions=$suggestions.ToArray()}
}
