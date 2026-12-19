function Read-ReconciliationText {
    param([string]$Path)
    Assert-CoordinationPath $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    if ((Get-Item -LiteralPath $Path).Length -gt 1048576) { throw "Memory file exceeds 1 MiB: $Path" }
    return [IO.File]::ReadAllText($Path)
}

function Get-CoordinationReconciliation {
    param($Context)
    $memory = Join-Path $Context.root '.agent-memory'
    Assert-CoordinationPath $memory
    $present = Test-Path -LiteralPath $memory -PathType Container
    Assert-CoordinationPath $Context.tasks
    $boardPresent = Test-Path -LiteralPath $Context.tasks -PathType Container
    $findings = [Collections.Generic.List[object]]::new()
    $report = [pscustomobject]@{
        memoryPresent=$present; boardPresent=$boardPresent; root=$Context.root
        mappedTasks=0; findings=$findings
    }
    if (-not $present) { return $report }
    $open = @{}
    $archive = @{}
    foreach ($name in 'project_open_work.md','project_archive.md') {
        $indexPath = Join-Path $memory $name
        $text = Read-ReconciliationText $indexPath
        if (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) {
            $findings.Add(@{code='missing-index'; id=$name})
            continue
        }
        $entries = if ($name -eq 'project_open_work.md') { $open } else { $archive }
        foreach ($line in ($text -split '\r?\n')) {
            if ($line -notmatch '^\s*[-*]\s+([A-Za-z][\w-]*-\d+)\s*:') { continue }
            $id = $Matches[1]
            if ($entries.ContainsKey($id)) { $findings.Add(@{code='duplicate-entry'; id=$id; index=$name}) }
            $entries[$id] = $line
        }
    }
    $work = Join-Path $memory 'work'
    Assert-CoordinationPath $work
    if (Test-Path -LiteralPath $work -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $work -File -Filter '*.md') {
            if (-not $open.ContainsKey($file.BaseName)) { $findings.Add(@{code='unindexed-detail'; id=$file.BaseName}) }
        }
    }
    foreach ($id in ($open.Keys | Sort-Object)) {
        if ($archive.ContainsKey($id)) { $findings.Add(@{code='open-and-archived'; id=$id}) }
        $path = Join-Path $work "$id.md"
        $detail = Read-ReconciliationText $path
        if (-not $detail) { $findings.Add(@{code='missing-detail'; id=$id}); continue }
        if ($open[$id] -notlike "*(work/$id.md)*") { $findings.Add(@{code='wrong-detail-link'; id=$id}) }
        if ($detail -notmatch '(?m)^\*\*Ready status:\*\* (Ready|BLOCKED - waiting for [^\r\n]+)\r?$') {
            $findings.Add(@{code='missing-readiness'; id=$id})
        } elseif (-not $open[$id].Contains($Matches[1])) {
            $findings.Add(@{code='readiness-mismatch'; id=$id})
        }
        # Resolve only explicitly declared project-relative source paths. Never follow links from prose.
        foreach ($match in [regex]::Matches($detail,'(?m)^\*\*Source:\*\* `([^`\r\n]+)`\r?$')) {
            $scope = ConvertTo-CoordinationScope $match.Groups[1].Value
            $source = Join-Path $Context.root $scope
            Assert-CoordinationPath $source
            if (-not (Test-Path -LiteralPath $source)) { $findings.Add(@{code='missing-source'; id=$id; path=$scope}) }
        }
    }
    if ($boardPresent) {
        foreach ($file in Get-ChildItem -LiteralPath $Context.tasks -Filter 'T-*.json' -File | Sort-Object Name) {
            $task = Read-CoordinationTask $Context $file.BaseName -AllowLegacy
            if ($task.title -notmatch '^([A-Za-z][\w-]*-\d+)(?=\s|:|$)') { continue }
            $id = $Matches[1]
            if (-not ($open.ContainsKey($id) -or $archive.ContainsKey($id))) { continue }
            $report.mappedTasks++
            if ($task.status -eq 'complete' -and $open.ContainsKey($id)) {
                $findings.Add(@{code='closed-on-board'; id=$id; task=$task.id})
            } elseif ($task.status -ne 'complete' -and $archive.ContainsKey($id)) {
                $findings.Add(@{code='active-in-archive'; id=$id; task=$task.id})
            }
            if ($task.status -ne 'complete' -and $task.schemaVersion -eq 2 -and $task.worktree -eq $Context.root) {
                foreach ($scope in $task.ownedFiles) {
                    $source = Join-Path $Context.root (ConvertTo-CoordinationScope $scope)
                    Assert-CoordinationPath $source
                    if (-not (Test-Path -LiteralPath $source)) { $findings.Add(@{code='missing-source'; id=$id; task=$task.id; path=$scope}) }
                }
            }
        }
    }
    return $report
}
