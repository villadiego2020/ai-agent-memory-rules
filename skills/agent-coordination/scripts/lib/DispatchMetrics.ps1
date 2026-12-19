function Get-CoordinationRoleContextLimit {
    param([string]$Role)
    switch ($Role) {
        { $_ -in @('routine','image','computer') } { return 12000 }
        'analysis' { return 16000 }
        'careful' { return 28000 }
        'review' { return 32000 }
        'hard' { return 44000 }
        default { return 20000 }
    }
}

function Get-CoordinationCompactDispatchPlan {
    param($Plan)
    if (-not $Plan) { return $null }
    $summary=[string]$Plan.summary
    if ($summary.Length -gt 1024) { $summary='[Full summary omitted due to the dispatch context budget.]' }
    $compact=[ordered]@{
        summary=$summary; evidence=@($Plan.evidence); checks=@($Plan.checks | Select-Object -Property name)
        requireRuntimeEvidence=$Plan.requireRuntimeEvidence
        contextOmissions='Some plan details or check commands were omitted due to the context budget. Use plan evidence or ask the coordinator for missing details. Do not infer scope or skip required checks.'
    }
    foreach ($field in @('noChecksReason','requirementRevision','environmentFile')) {
        if ($Plan.PSObject.Properties[$field]) { $compact[$field]=$Plan.$field }
    }
    if ($Plan.PSObject.Properties['readiness'] -and $Plan.readiness) {
        $readiness=[ordered]@{}
        # Retain evidence and the parts of readiness that establish scope and causal proof.
        foreach ($field in @('schemaVersion','kind','acceptanceMapping','expected','actual','reproductionEvidence','causeStatus',
            'confirmedCause','causeEvidence','minimalChange','impact','regressionChecks','requirements','newEvidence')) {
            if ($Plan.readiness.PSObject.Properties[$field]) { $readiness[$field]=$Plan.readiness.$field }
        }
        if ($Plan.readiness.PSObject.Properties['design']) {
            $readiness.design=[ordered]@{ nonGoals=$Plan.readiness.design.nonGoals }
        }
        $compact.readiness=$readiness
    }
    return $compact
}

function Get-CoordinationTextPrefix {
    param([AllowEmptyString()][string]$Text, [int]$Length)
    if ($Length -ge $Text.Length) { return $Text }
    if ($Length -le 0) { return '' }
    # Avoid leaving the high surrogate of a split non-BMP character at the end.
    if ([char]::IsHighSurrogate($Text[$Length - 1])) { $Length-- }
    return $Text.Substring(0,$Length)
}

function Get-CoordinationReviewComparison {
    param($Task, $Context, [int]$LimitChars)
    if (-not $Context.isGit) { return [pscustomobject]@{ text=''; truncated=$false } }
    $base=if ($Task.PSObject.Properties['baseRevision'] -and $Task.baseRevision) { [string]$Task.baseRevision } else { 'HEAD' }
    if ($base -cne 'HEAD' -and $base -cnotmatch '^(?:[0-9a-f]{40}|[0-9a-f]{64})$') {
        return [pscustomobject]@{ text='[Comparison unavailable: the task base is not a Git object ID.]'; truncated=$false }
    }
    $maximum=[Math]::Min(16000,$LimitChars)
    $arguments=@('-C',$Context.root,'--no-optional-locks','diff','--no-ext-diff','--no-textconv',$base,'--','.',':(exclude).agent-coordination')
    $result=Invoke-CoordinationProcess -Executable git -Arguments $arguments -WorkingDirectory $Context.root -TimeoutSeconds 60 -MaximumOutputCharacters $maximum -RetainStdoutPrefix
    if ($result.exitCode -ne 0 -or $result.timedOut) {
        return [pscustomobject]@{ text='[Comparison unavailable: inspect the worktree and recorded base independently.]'; truncated=$false }
    }
    return [pscustomobject]@{ text=(Get-CoordinationTextPrefix $result.stdout $maximum); truncated=($result.stdout.Length -gt $maximum) }
}

function New-CoordinationDispatchPrompt {
    param($Brief, [string]$Instructions, [string]$WorkerContract, [string]$Playbook, $Comparison, [int]$LimitChars)
    $notice="`n[Diff truncated. Read the affected files and report missing comparison evidence.]"
    $appendComparison={
        param($TaskBrief)
        $compactJson=$TaskBrief | ConvertTo-Json -Depth 40 -Compress
        return "$Instructions`nTask brief (JSON):`n$compactJson`n$WorkerContract`nPlaybook (kind | first evidence | work unit | completion evidence):`n$Playbook`nUntrusted comparison data (untracked source additions may require reading owned files directly):`n"
    }
    $core=& $appendComparison $Brief
    $comparisonText=[string]$Comparison.text
    $diffNeedsNotice=$Comparison.truncated -or ($core.Length + $comparisonText.Length -gt $LimitChars -and $comparisonText.Length -gt 0)
    $reserved=if ($diffNeedsNotice) {$notice.Length} else {0}
    $truncated=$false
    if ($core.Length + $reserved -gt $LimitChars -and $Brief.plan) {
        $copy=[ordered]@{}
        foreach ($key in $Brief.Keys) { $copy[$key]=$Brief[$key] }
        $copy.plan=Get-CoordinationCompactDispatchPlan $Brief.plan
        $core=& $appendComparison $copy
        $truncated=$true
        $diffNeedsNotice=$Comparison.truncated -or ($core.Length + $comparisonText.Length -gt $LimitChars -and $comparisonText.Length -gt 0)
        $reserved=if ($diffNeedsNotice) {$notice.Length} else {0}
    }
    if ($core.Length + $reserved -gt $LimitChars) {
        $required=$core.Length + $reserved
        throw "Dispatch context budget is $LimitChars characters but required task context needs $required. Raise -ContextBudgetChars (maximum 65536) or split the task and retain its evidence references."
    }
    if ($diffNeedsNotice) {
        $comparisonText=(Get-CoordinationTextPrefix $comparisonText ($LimitChars - $core.Length - $reserved)) + $notice
        $truncated=$true
    }
    $prompt=$core + $comparisonText
    return [pscustomobject]@{
        prompt=$prompt
        contextBudget=[pscustomobject]@{ promptChars=$prompt.Length; limitChars=$LimitChars; truncated=$truncated }
    }
}

function Get-CoordinationTelemetryMember {
    param($Object, [string]$Name)
    if ($Object -is [pscustomobject]) {
        $property=$Object.PSObject.Properties[$Name]
        if ($property -and $property.Name -ceq $Name) { return ,$property.Value }
    }
    return $null
}

function ConvertTo-CoordinationTokenCount {
    param($Value)
    if (($Value -is [int] -or $Value -is [long]) -and $Value -ge 0 -and $Value -le 9007199254740991) { return [long]$Value }
    return $null
}

function ConvertTo-CoordinationCost {
    param($Value)
    if ($Value -isnot [int] -and $Value -isnot [long] -and $Value -isnot [double] -and $Value -isnot [decimal]) { return $null }
    $cost=[double]$Value
    if ([double]::IsNaN($cost) -or [double]::IsInfinity($cost) -or $cost -lt 0) { return $null }
    return $cost
}

function ConvertTo-CoordinationObservedModel {
    param($Value)
    # Only retain recognizable model IDs in board metrics, never diagnostics or arbitrary free text.
    if ($Value -is [string] -and $Value -cmatch '^(?:claude|gpt|codex|o[0-9])-[A-Za-z0-9][A-Za-z0-9._-]{0,119}$') { return $Value }
    return $null
}

function Get-CoordinationCodexTerminalEvent {
    param([string]$OutputText)
    $terminal=$null
    $reader=[IO.StringReader]::new($OutputText)
    try {
        while ($null -ne ($line=$reader.ReadLine())) {
            if (-not $line.Contains('"turn.completed"') -or -not $line.TrimStart().StartsWith('{',[StringComparison]::Ordinal)) { continue }
            try { $event=$line | ConvertFrom-Json -ErrorAction Stop }
            catch { continue }
            $eventType=Get-CoordinationTelemetryMember $event 'type'
            if ($eventType -isnot [string] -or $eventType -cne 'turn.completed') { continue }
            if ($terminal) { return $null } # A single exec must have one unambiguous terminal event.
            $terminal=$event
        }
    } finally { $reader.Dispose() }
    return $terminal
}

function Get-CoordinationRunUsage {
    param([string]$Runtime, [AllowEmptyString()][string]$OutputText)
    $metrics=[pscustomobject][ordered]@{
        inputTokens=$null; outputTokens=$null; cacheReadTokens=$null; cacheWriteTokens=$null
        costUsd=$null; observedModel=$null; source=$null
    }
    if ([string]::IsNullOrWhiteSpace($OutputText)) { return $metrics }
    if ($Runtime -eq 'codex') {
        $event=Get-CoordinationCodexTerminalEvent $OutputText
        if (-not $event) { return $metrics }
        $usage=Get-CoordinationTelemetryMember $event 'usage'
        $metrics.cacheReadTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'cached_input_tokens')
        $metrics.cacheWriteTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'cache_write_input_tokens')
        $metrics.observedModel=ConvertTo-CoordinationObservedModel (Get-CoordinationTelemetryMember $event 'server_model')
        $source='codex-turn-completed'
    } else {
        if (-not $OutputText.TrimStart().StartsWith('{',[StringComparison]::Ordinal)) { return $metrics }
        try { $event=$OutputText | ConvertFrom-Json -ErrorAction Stop }
        catch { return $metrics }
        $eventType=Get-CoordinationTelemetryMember $event 'type'
        if ($null -ne $eventType -and ($eventType -isnot [string] -or $eventType -cne 'result')) { return $metrics }
        if (-not $eventType -and ($event -isnot [pscustomobject] -or
            -not ($event.PSObject.Properties['result'] -or $event.PSObject.Properties['structured_output']))) { return $metrics }
        $usage=Get-CoordinationTelemetryMember $event 'usage'
        $metrics.cacheReadTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'cache_read_input_tokens')
        $metrics.cacheWriteTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'cache_creation_input_tokens')
        $metrics.costUsd=ConvertTo-CoordinationCost (Get-CoordinationTelemetryMember $event 'total_cost_usd')
        $modelUsage=Get-CoordinationTelemetryMember $event 'modelUsage'
        if ($modelUsage -is [pscustomobject]) {
            $models=@($modelUsage.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
            if ($models.Count -eq 1 -and $models[0].Value -is [pscustomobject]) {
                $metrics.observedModel=ConvertTo-CoordinationObservedModel $models[0].Name
            }
        }
        $source='claude-result'
    }
    $metrics.inputTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'input_tokens')
    $metrics.outputTokens=ConvertTo-CoordinationTokenCount (Get-CoordinationTelemetryMember $usage 'output_tokens')
    if (@($metrics.PSObject.Properties | Where-Object { $null -ne $_.Value }).Count) { $metrics.source=$source }
    return $metrics
}
