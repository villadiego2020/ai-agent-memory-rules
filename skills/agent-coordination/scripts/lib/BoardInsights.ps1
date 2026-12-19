function Get-CoordinationReceiptState {
    param($Receipt, [bool]$Passed, [string]$Snapshot, [string]$Freshness, [bool]$Unavailable)
    if (-not $Receipt) { return 'missing' }
    if ($Unavailable) { return 'unknown' }
    if ($Receipt.snapshot -cne $Snapshot -or
        ($Freshness -and (-not $Receipt.PSObject.Properties['freshness'] -or $Receipt.freshness -cne $Freshness))) { return 'stale' }
    if (-not $Passed) { return 'failed' }
    return 'current'
}

function Test-CoordinationRecentEvidence {
    param($Record, [string]$TimestampField, $Since)
    if (-not $Record -or -not $Record.PSObject.Properties[$TimestampField]) { return $false }
    try { return ([DateTimeOffset]$Record.$TimestampField) -ge ([DateTimeOffset]$Since) }
    catch { return $false }
}

function Get-CoordinationResumeAction {
    param($Task, $State)
    if ($Task.schemaVersion -eq 1) { return @{ nextAction='migrate'; reason='The legacy task is read-only until explicitly migrated.' } }
    if ($Task.status -eq 'complete') { return @{ nextAction='done'; reason='The completed task is immutable. Follow-up changes need a new task.' } }
    switch ($State.executionState) {
        'active' { return @{ nextAction='wait'; reason='The coordinator process still holds its execution lease.' } }
        'stale' { return @{ nextAction='recover'; reason='The coordinator process no longer matches the lease. The owner may explicitly recover it.' } }
        'unknown' { return @{ nextAction='inspect'; reason='Confirm the execution lease before continuing.' } }
    }
    if (-not $Task.owner) { return @{ nextAction='claim'; reason='Claim the task using its pending owner, if assigned.' } }
    if (-not $Task.plan) { return @{ nextAction='plan'; reason='Record acceptance checks or the manual verification plan.' } }
    try { Assert-CoordinationImplementationReady $Task }
    catch { return @{ nextAction='replan'; reason=$_.Exception.Message } }
    if ($State.sourceError -or $State.freshnessError) { return @{ nextAction='inspect'; reason='Resolve the unavailable source or requirement evidence before verification.' } }
    if ($Task.review -and ($Task.review.verdict -eq 'fail' -or $State.reviewState -eq 'stale')) { return @{ nextAction='review'; reason='Address review findings or stale evidence, then obtain a fresh independent review.' } }
    if ($Task.status -eq 'blocked' -and $Task.PSObject.Properties['recovery'] -and
        (Test-CoordinationRecentEvidence $Task.recovery 'recordedAt' $Task.plan.recordedAt) -and
        -not (Test-CoordinationRecentEvidence $State.latestRun 'finishedAt' $Task.recovery.recordedAt)) {
        return @{ nextAction='inspect'; reason='Inspect the recovered worktree and the interrupted phase before resuming verification.' }
    }
    if ($Task.status -eq 'blocked' -and $State.latestRun -and -not $State.pendingQa -and
        (-not $State.latestRun.PSObject.Properties['passed'] -or -not $State.latestRun.passed)) {
        return @{ nextAction='inspect'; reason='Review the latest blocked run and its evidence before retrying or handing off.' }
    }
    if (-not $Task.review -and -not $Task.qa -and
        -not (Test-CoordinationRecentEvidence $State.latestHandoff 'createdAt' $Task.plan.recordedAt) -and
        -not (Test-CoordinationRecentEvidence $State.latestRun 'finishedAt' $Task.plan.recordedAt)) {
        if ($Task.kind -eq 'analysis') { return @{ nextAction='analysis'; reason='Carry out the planned read-only investigation and record evidence.' } }
        return @{ nextAction='implement'; reason='Carry out the accepted plan or record evidence from work already performed.' }
    }
    if ((Test-CoordinationIndependentReviewRequired $Task) -and $State.reviewState -ne 'current') { return @{ nextAction='review'; reason='The final source needs a current independent review.' } }
    if ($State.qaState -ne 'current') {
        if ($State.pendingQa) { return @{ nextAction='qa'; reason='The implementer handed off checks for the current snapshot. Run them as the coordinator.' } }
        return @{ nextAction='qa'; reason='Review the latest evidence, confirm implementation is ready, then run the configured acceptance checks.' }
    }
    return @{ nextAction='complete'; reason='Review and QA gates permit explicit completion with evidence.' }
}

function Get-CoordinationResume {
    param($Context, [string]$Id)
    $task=Read-CoordinationTask $Context $Id -AllowLegacy
    $state=[pscustomobject][ordered]@{
        id=$Id; status=$task.status; stage=$null; owner=$task.owner; pendingOwner=$null; worktree=$null; updatedAt=$task.updatedAt
        goal=$task.goal; acceptance=@($task.acceptance); ownedFiles=@($task.ownedFiles)
        currentSnapshot=$null; currentFreshness=$null; sourceError=''; freshnessError=''
        reviewState='missing'; qaState='missing'; executionState='none'; execution=$null
        latestHandoff=$null; latestRun=$null; pendingQa=$false; evidence=@(); nextAction=''; reason=''
    }
    if ($task.PSObject.Properties['pendingOwner']) { $state.pendingOwner=$task.pendingOwner }
    if ($task.handoffs.Count) { $state.latestHandoff=$task.handoffs[-1] }
    if ($task.schemaVersion -eq 2) {
        $state.stage=$task.stage
        $state.worktree=$task.worktree
        $state.execution=$task.execution
        $state.executionState=Get-CoordinationLeaseState $task.execution
        if ($task.runs.Count) { $state.latestRun=$task.runs[-1] }
        $target=$null
        try {
            $target=Get-CoordinationTaskContext $Context $task
            $state.currentSnapshot=Get-CoordinationSnapshot $target -NoCacheWrite
        } catch { $state.sourceError=$_.Exception.Message }
        try { $state.currentFreshness=Get-CoordinationFreshness $task }
        catch { $state.freshnessError=$_.Exception.Message }
        $unavailable=[bool]($state.sourceError -or $state.freshnessError)
        $state.reviewState=Get-CoordinationReceiptState $task.review ($null -ne $task.review -and $task.review.verdict -eq 'pass') $state.currentSnapshot $state.currentFreshness $unavailable
        $state.qaState=Get-CoordinationReceiptState $task.qa ($null -ne $task.qa -and $task.qa.passed) $state.currentSnapshot $state.currentFreshness $unavailable
        if ($state.qaState -eq 'current' -and $task.qa.PSObject.Properties['selection']) {
            try { Assert-CoordinationCurrentQaSelection $task $target $task.qa.selection }
            catch { $state.qaState='stale' }
        }
        $pendingRun=$state.latestRun
        if (-not $unavailable -and $pendingRun -and $pendingRun.PSObject.Properties['pendingQa'] -and $pendingRun.pendingQa -eq $true -and
            $pendingRun.PSObject.Properties['postSnapshot'] -and $pendingRun.postSnapshot -ceq $state.currentSnapshot -and
            (-not $pendingRun.PSObject.Properties['freshness'] -or $pendingRun.freshness -ceq $state.currentFreshness)) {
            $state.pendingQa=$true
        }
        $state.evidence=@(
            if ($state.latestHandoff -and $state.latestHandoff.PSObject.Properties['evidence']) { $state.latestHandoff.evidence }
            if ($state.latestRun -and $state.latestRun.PSObject.Properties['artifactDirectory']) { $state.latestRun.artifactDirectory }
            if ($task.plan) { $task.plan.evidence }
            if ($task.review) { $task.review.evidence }
            if ($task.qa) { $task.qa.manualEvidence }
            if ($task.artifacts.Count) { $task.artifacts[-1] }
        ) | Where-Object { $_ } | Sort-Object -Unique
        $state.evidence=@($state.evidence | Where-Object { $_ })
    }
    $now=Read-CoordinationTask $Context $Id -AllowLegacy
    $action=if ($now.updatedAt -ne $task.updatedAt -or $now.schemaVersion -ne $task.schemaVersion) {
        @{ nextAction='inspect'; reason='The board changed during this observation. Read resume again before acting.' }
    } else { Get-CoordinationResumeAction $task $state }
    $state.nextAction=$action.nextAction
    $state.reason=$action.reason
    return $state
}
