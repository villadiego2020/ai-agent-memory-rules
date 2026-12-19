[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boardCommand = Join-Path $repositoryRoot 'scripts/coordination.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$scratchRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $scratchRoot "p1-qa-resume-$([guid]::NewGuid().ToString('N'))"
$project = Join-Path $fixtureRoot 'project'
$utf8 = [Text.UTF8Encoding]::new($false)
$taskId = 'T-000001'
$owner = 'codex:qa-fixture'
$taskPath = Join-Path $project ".agent-coordination/tasks/$taskId.json"
$artifactsPath = Join-Path $project ".agent-coordination/artifacts/$taskId"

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

function Get-TreeFileHashes {
    $files = Get-ChildItem -LiteralPath $project -Recurse -Force -File |
        Where-Object { -not $_.FullName.StartsWith((Join-Path $project '.git') + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) } |
        Sort-Object FullName
    foreach ($file in $files) {
        $hash = (Get-FileHash -LiteralPath $file.FullName).Hash
        "$($file.FullName)=$hash"
    }
}

function Read-Task {
    return [IO.File]::ReadAllText($taskPath) | ConvertFrom-Json
}

function Assert-QaSelection {
    param([string]$Mode, [string]$Reason, [string[]]$Selected, [string[]]$Skipped)
    Invoke-Board @('qa', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner) | Out-Null
    $task = Read-Task
    Assert-True ($task.qa.passed) 'QA did not record a passing receipt.'
    $receiptPath = Get-Item -LiteralPath $task.artifacts[-1]
    Assert-True ($receiptPath.Directory.FullName.StartsWith($artifactsPath, [StringComparison]::OrdinalIgnoreCase)) 'QA wrote outside the expected artifact directory.'
    $selectionPath = Join-Path $receiptPath.Directory.FullName 'selection.json'
    Assert-True (Test-Path -LiteralPath $selectionPath -PathType Leaf) 'QA selection evidence is missing.'
    $selection = [IO.File]::ReadAllText($selectionPath) | ConvertFrom-Json
    Assert-True ($selection.mode -eq $Mode -and $selection.reason -eq $Reason) "Unexpected selection: $($selection | ConvertTo-Json -Compress)"
    Assert-True (($selection.selected -join ',') -eq ($Selected -join ',') -and ($selection.skipped -join ',') -eq ($Skipped -join ',')) 'Selection artifact does not match the expected checks.'
    Assert-True (($task.qa.checks.name -join ',') -eq ($Selected -join ',')) 'Executed QA checks differ from the selection artifact.'
    Assert-True (($task.qa.selection | ConvertTo-Json -Depth 12 -Compress) -ceq ($selection | ConvertTo-Json -Depth 12 -Compress)) 'Board QA selection differs from the disk artifact.'
    return $selection
}

try {
    New-Item -ItemType Directory -Path (Join-Path $project 'src/alpha'), (Join-Path $project 'src/alpha-extra') -Force | Out-Null
    $alpha = Join-Path $project 'src/alpha/main.txt'
    [IO.File]::WriteAllText($alpha, 'alpha baseline', $utf8)
    [IO.File]::WriteAllText((Join-Path $project 'src/alpha-extra/main.txt'), 'neighbor baseline', $utf8)
    $checks = @(
        @{ name = 'required'; executable = $powerShellPath; arguments = @('-NoProfile', '-Command', 'exit 0'); workingDirectory = '.'; timeoutSeconds = 20 }
        @{ name = 'alpha'; executable = $powerShellPath; arguments = @('-NoProfile', '-Command', 'exit 0'); workingDirectory = '.'; timeoutSeconds = 20; paths = @('src/alpha') }
        @{ name = 'neighbor'; executable = $powerShellPath; arguments = @('-NoProfile', '-Command', 'exit 0'); workingDirectory = '.'; timeoutSeconds = 20; paths = @('src/alpha-extra') }
    )
    [IO.File]::WriteAllText((Join-Path $project 'checks.json'), (ConvertTo-Json -InputObject $checks -Depth 8), $utf8)
    $scopedOnly = $checks[1], $checks[2]
    $scopedChecksPath = 'scoped-only.json'
    [IO.File]::WriteAllText((Join-Path $project $scopedChecksPath), (ConvertTo-Json -InputObject $scopedOnly -Depth 8), $utf8)
    & git init --quiet $project
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not initialize the QA fixture.'
    & git -C $project add -- .
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not stage the QA fixture.'
    & git -C $project -c user.name='QA Fixture' -c user.email='qa@example.invalid' commit --quiet -m 'QA fixture'
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not commit the QA fixture.'
    $base = (& git -C $project rev-parse HEAD).Trim()

    Invoke-Board @('init', '-ProjectPath', $project) | Out-Null
    Invoke-Board @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'PROJ-421 Scoped QA', '-Goal', 'Select checks safely', '-Acceptance', 'Mandatory and matching checks run', '-Owner', $owner, '-OwnedFile', 'src') | Out-Null
    $initialResume = Invoke-Board @('resume', '-ProjectPath', $project, '-Id', $taskId, '-Json') | ConvertFrom-Json
    Assert-True ($initialResume.nextAction -eq 'plan' -and $initialResume.qaState -eq 'missing') 'Resume did not identify the missing plan and QA.'
    Invoke-Board @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Path-scoped checks', '-Evidence', 'Fixture change map', '-CheckFile', 'checks.json') | Out-Null

    $unchanged = Assert-QaSelection -Mode 'full' -Reason 'no-changes' -Selected @('required', 'alpha', 'neighbor') -Skipped @()
    Assert-True (@($unchanged.changedPaths).Count -eq 0) 'A clean checkout produced changed paths.'

    [IO.File]::WriteAllText($alpha, 'edited alpha', $utf8)
    & git -C $project add -- src/alpha/main.txt
    Assert-True ($LASTEXITCODE -eq 0) 'Git could not stage the targeted edit.'
    [IO.File]::WriteAllText((Join-Path $project 'src/alpha/new.txt'), 'untracked alpha', $utf8)
    $targeted = Assert-QaSelection -Mode 'targeted' -Reason 'mapped-changes' -Selected @('required', 'alpha') -Skipped @('neighbor')
    Assert-True ($targeted.baseRevision -eq $base -and ($targeted.changedPaths -join ',') -eq 'src/alpha/main.txt,src/alpha/new.txt') 'Scoped QA lost the base revision, a tracked edit, or an untracked path.'

    $beforeResume = @(Get-TreeFileHashes)
    $current = Invoke-Board @('resume', '-ProjectPath', $project, '-Id', $taskId, '-Json') | ConvertFrom-Json
    Assert-True ($current.nextAction -eq 'complete' -and $current.qaState -eq 'current' -and $current.currentSnapshot -eq (Read-Task).qa.snapshot) 'Resume did not identify current QA.'
    Assert-True (($beforeResume -join "`n") -ceq (@(Get-TreeFileHashes) -join "`n")) 'Resume wrote into the source, board, or snapshot cache.'

    [IO.File]::WriteAllText((Join-Path $project 'src/unmapped.txt'), 'unmapped source', $utf8)
    $beforeResume = @(Get-TreeFileHashes)
    $stale = Invoke-Board @('resume', '-ProjectPath', $project, '-Id', $taskId, '-Json') | ConvertFrom-Json
    Assert-True ($stale.nextAction -eq 'qa' -and $stale.qaState -eq 'stale' -and $stale.currentSnapshot -ne (Read-Task).qa.snapshot) 'Resume did not detect stale source evidence.'
    Assert-True (($beforeResume -join "`n") -ceq (@(Get-TreeFileHashes) -join "`n")) 'Stale-state resume wrote into the source, board, or snapshot cache.'
    Invoke-Board @('complete', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-QaSummary', 'Premature', '-Evidence', 'Fixture') -Fails | Out-Null
    $full = Assert-QaSelection -Mode 'full' -Reason 'unmapped-changes' -Selected @('required', 'alpha', 'neighbor') -Skipped @()
    Assert-True ($full.changedPaths -contains 'src/unmapped.txt') 'Full QA fallback omitted the unmapped path.'

    Invoke-Board @('plan', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-Summary', 'Scoped-only checks', '-Evidence', 'No mandatory check fixture', '-CheckFile', $scopedChecksPath) | Out-Null
    Assert-QaSelection -Mode 'full' -Reason 'no-unscoped-check' -Selected @('alpha', 'neighbor') -Skipped @() | Out-Null
    Invoke-Board @('complete', '-ProjectPath', $project, '-Id', $taskId, '-Owner', $owner, '-QaSummary', 'All fixture checks passed', '-Evidence', 'QA artifact') | Out-Null

    $missingMemory = Invoke-Board @('reconcile', '-ProjectPath', $project, '-Json') | ConvertFrom-Json
    Assert-True (-not $missingMemory.memoryPresent -and -not (Test-Path -LiteralPath (Join-Path $project '.agent-memory'))) 'Read-only reconciliation created missing Memory.'
    $memory = Join-Path $project '.agent-memory'
    $work = Join-Path $memory 'work'
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $openLines = @(
        '- PROJ-421: Ready. [detail](work/PROJ-421.md)'
        '- PROJ-422: Ready. [detail](work/PROJ-422.md)'
    )
    [IO.File]::WriteAllLines((Join-Path $memory 'project_open_work.md'), $openLines, $utf8)
    [IO.File]::WriteAllText((Join-Path $memory 'project_archive.md'), '# BUGS', $utf8)
    [IO.File]::WriteAllLines((Join-Path $work 'PROJ-421.md'), @('**Ready status:** Ready', '**Source:** `src/missing.txt`'), $utf8)
    $beforeReconcile = @(Get-TreeFileHashes)
    $reconciliation = Invoke-Board @('reconcile', '-ProjectPath', $project, '-Json') | ConvertFrom-Json
    Assert-True ($reconciliation.memoryPresent -and $reconciliation.mappedTasks -eq 1) 'Reconciliation did not correlate the explicitly mapped task.'
    $findingKeys = @($reconciliation.findings | ForEach-Object { "$($_.code) $($_.id)" })
    foreach ($finding in 'closed-on-board PROJ-421', 'missing-source PROJ-421', 'missing-detail PROJ-422') {
        Assert-True ($findingKeys -contains $finding) "Reconciliation did not report $finding."
    }
    Assert-True (($beforeReconcile -join "`n") -ceq (@(Get-TreeFileHashes) -join "`n")) 'Reconciliation changed project Memory, source, or board data.'

    $recoveryId = 'T-000002'
    Invoke-Board @('new', '-ProjectPath', $project, '-Kind', 'feature', '-Risk', 'low', '-Title', 'Recovery fixture', '-Goal', 'Detect a stale lease even when its PID exists', '-Acceptance', 'Explicit recovery releases only the abandoned lease', '-Owner', $owner, '-OwnedFile', 'src/alpha') | Out-Null
    Invoke-Board @('plan', '-ProjectPath', $project, '-Id', $recoveryId, '-Owner', $owner, '-Summary', 'Recovery fixture plan', '-Evidence', 'Synthetic old process identity', '-NoChecksReason', 'This fixture verifies lease state') | Out-Null
    $recoveryPath = Join-Path $project ".agent-coordination/tasks/$recoveryId.json"
    $recoveryTask = [IO.File]::ReadAllText($recoveryPath) | ConvertFrom-Json
    $oldStart = [DateTime]::UtcNow.AddYears(-1).ToString('o')
    $recoveryTask.execution = @{ id = [guid]::NewGuid().ToString('N'); pid = $PID; processStartedAt = $oldStart; startedAt = $oldStart; actor = $owner; phase = 'qa' }
    [IO.File]::WriteAllText($recoveryPath, ($recoveryTask | ConvertTo-Json -Depth 40), $utf8)
    $leaseBefore = [IO.File]::ReadAllText($recoveryPath)
    $abandoned = Invoke-Board @('resume', '-ProjectPath', $project, '-Id', $recoveryId, '-Json') | ConvertFrom-Json
    Assert-True ($abandoned.nextAction -eq 'recover' -and $abandoned.executionState -eq 'stale') 'Resume confused a matching PID with a matching process identity.'
    Assert-True ([IO.File]::ReadAllText($recoveryPath) -ceq $leaseBefore) 'Inspecting a stale lease recovered it without owner authorization.'
    Invoke-Board @('recover', '-ProjectPath', $project, '-Id', $recoveryId, '-Owner', $owner, '-Reason', 'Confirmed stale process identity') | Out-Null
    $recovered = Invoke-Board @('resume', '-ProjectPath', $project, '-Id', $recoveryId, '-Json') | ConvertFrom-Json
    Assert-True ($recovered.nextAction -eq 'inspect' -and $recovered.executionState -eq 'none' -and $recovered.status -eq 'blocked') 'Explicit recovery did not require inspection of the interrupted work.'
    Write-Host 'QA selection, full fallback, disk receipts, stale evidence and lease recovery, and read-only Memory reconciliation passed.'
} finally {
    if (Test-Path -LiteralPath $fixtureRoot) {
        $prefix = $scratchRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        $resolved = [IO.Path]::GetFullPath($fixtureRoot)
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe fixture cleanup path.' }
        Get-ChildItem -LiteralPath $resolved -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
        [IO.Directory]::Delete($resolved, $true)
    }
}
