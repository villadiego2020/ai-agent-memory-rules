Set-StrictMode -Version Latest
$script:CoordinationEncoding = [Text.UTF8Encoding]::new($false)
# Git is a local tool, not an agent: its file listings for the 100,000-file snapshot guard need far more than the 4 Mi agent/check bound.
$script:CoordinationGitOutputCharacters = 67108864

function Get-CoordinationPathAttributes {
    param([string]$Path)
    try { return [IO.File]::GetAttributes($Path) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $null }
}

function Assert-CoordinationPath {
    # $Verified holds directories already proven free of reparse points up to the drive root; the walk stops there.
    param([string]$Path, [Collections.Generic.HashSet[string]]$Verified)
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        if ($null -ne $Verified -and $Verified.Contains($current)) { return }
        $attributes = Get-CoordinationPathAttributes $current
        if ($null -ne $attributes -and ($attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Coordination path cannot traverse a reparse point: $current" }
        if ($null -ne $Verified -and $null -ne $attributes -and ($attributes -band [IO.FileAttributes]::Directory)) { [void]$Verified.Add($current) }
        $parent = [IO.Path]::GetDirectoryName($current)
        if ($parent -eq $current) { break }
        $current = $parent
    }
}

function Invoke-CoordinationGit {
    param([string]$Root, [string[]]$Arguments, [switch]$AllowFailure)
    $result = Invoke-CoordinationProcess -Executable 'git' -Arguments (@('-C',$Root)+@($Arguments)) -WorkingDirectory $Root -TimeoutSeconds 60 -MaximumOutputCharacters $script:CoordinationGitOutputCharacters
    if ($AllowFailure) { return [pscustomobject]@{ output=$result.stdout; exitCode=$result.exitCode; timedOut=$result.timedOut } }
    if ($result.timedOut -or $result.exitCode -ne 0) { throw "Git failed ($($result.exitCode)): $($result.stderr)" }
    return $result.stdout.TrimEnd("`r","`n")
}

function Get-CoordinationContext {
    param([string]$ProjectPath)
    $requested = [IO.Path]::GetFullPath($ProjectPath)
    if (-not (Test-Path -LiteralPath $requested -PathType Container)) { throw "Project directory does not exist: $requested" }
    Assert-CoordinationPath $requested
    $probe = Invoke-CoordinationGit $requested @('rev-parse','--show-toplevel') -AllowFailure
    $isGit = $probe.exitCode -eq 0
    $root = if ($isGit) { [IO.Path]::GetFullPath($probe.output.Trim()) } else { $requested }
    $primary = $root
    if ($isGit) {
        $worktrees = Invoke-CoordinationGit $root @('-c','core.quotepath=false','worktree', 'list', '--porcelain')
        $first = @($worktrees -split "`n" | Where-Object { $_ -like 'worktree *' })[0]
        if (-not $first) { throw 'Cannot resolve the primary Git worktree.' }
        $primary = [IO.Path]::GetFullPath($first.Substring(9).TrimEnd("`r"))
    }
    $board = Join-Path $primary '.agent-coordination'
    if ($root -ne $primary -and (Test-Path -LiteralPath (Join-Path $root '.agent-coordination'))) {
        throw "Ambiguous per-worktree board at '$root/.agent-coordination'. Preserve it and migrate its records explicitly before using the shared board '$board'."
    }
    Assert-CoordinationPath $board
    [pscustomobject]@{ root = $root; primary = $primary; board = $board; tasks = (Join-Path $board 'tasks'); isGit = $isGit }
}

function Invoke-CoordinationLock {
    param($Context, [scriptblock]$Operation)
    if (-not (Test-Path -LiteralPath $Context.tasks -PathType Container)) { throw "Board is not initialized: $($Context.board). Run init first." }
    Assert-CoordinationPath $Context.tasks
    $lockPath = Join-Path $Context.board '.lock'
    Assert-CoordinationPath $lockPath
    $handle = $null
    try {
        try { $handle = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
        catch [IO.IOException] { throw 'Board is busy. Retry this command after the current update finishes; no state was changed.' }
        & $Operation
    } finally { if ($handle) { $handle.Dispose() } }
}

function Get-CoordinationTaskPath {
    param($Context, [string]$Id)
    if ($Id -cnotmatch '^T-[0-9]{6,12}$') { throw "Invalid task ID: $Id" }
    $path = Join-Path $Context.tasks "$Id.json"
    Assert-CoordinationPath $path
    return $path
}

function Write-CoordinationJson {
    param([string]$Path, $Value)
    Assert-CoordinationPath $Path
    $temp = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    $backup = "$Path.$([Guid]::NewGuid().ToString('N')).bak"
    try {
        [IO.File]::WriteAllText($temp, (($Value | ConvertTo-Json -Depth 40) + "`n"), $script:CoordinationEncoding)
        if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temp, $Path, $backup) }
        else { [IO.File]::Move($temp, $Path) }
    } finally {
        if (Test-Path -LiteralPath $temp) { [IO.File]::Delete($temp) }
        if (Test-Path -LiteralPath $backup) { [IO.File]::Delete($backup) }
    }
}

function Set-CoordinationProperty {
    param($Value, [string]$Name, $Content)
    $Value | Add-Member -MemberType NoteProperty -Name $Name -Value $Content -Force
}

function Assert-CoordinationIdentity {
    param([string]$Identity)
    if ([string]::IsNullOrWhiteSpace($Identity) -or $Identity -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,79}$') { throw 'Actor identity must be 1-80 letters/digits/dots/colons/hyphens. Prefer runtime:session, such as codex:lead-01.' }
}

function ConvertTo-CoordinationScope {
    param([string]$Path)
    $value = $Path.Replace('\', '/').TrimEnd('/')
    if ($value -eq '.') { return '.' }
    if ([string]::IsNullOrWhiteSpace($value) -or [IO.Path]::IsPathRooted($value) -or $value -match '[:*?\[\]\x00-\x1f]' -or @($value -split '/' | Where-Object { $_ -in @('', '.', '..', '.git', '.agent-coordination') }).Count -gt 0) { throw "Ownership must be a relative file/directory path without traversal or wildcards: $Path" }
    foreach ($segment in @($value -split '/')) { if ($segment -match '[. ]$' -or $segment -match '^(?i:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)') { throw "Ownership contains an ambiguous Windows path segment: $Path" } }
    return $value
}

function Test-CoordinationScopeOverlap {
    param([string]$First, [string]$Second)
    return $First -eq '.' -or $Second -eq '.' -or $First -ieq $Second -or $First.StartsWith($Second + '/', [StringComparison]::OrdinalIgnoreCase) -or $Second.StartsWith($First + '/', [StringComparison]::OrdinalIgnoreCase)
}

function Assert-CoordinationOwnership {
    param($Context, $Task)
    if (-not $Task.owner -and -not $Task.pendingOwner) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $Context.tasks -Filter 'T-*.json' -File)) {
        if ($file.BaseName -eq $Task.id) { continue }
        Assert-CoordinationPath $file.FullName
        $other = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json
        if ($other.status -eq 'complete' -or (-not $other.owner -and -not $other.pendingOwner)) { continue }
        foreach ($scope in @($Task.ownedFiles)) {
            foreach ($otherScope in @($other.ownedFiles)) {
                if (Test-CoordinationScopeOverlap $scope $otherScope) { throw "Ownership overlap with $($other.id): '$scope' conflicts with '$otherScope'. Split ownership or release the other task first." }
            }
        }
    }
}

function Read-CoordinationTask {
    param($Context, [string]$Id, [switch]$AllowLegacy)
    $path = Get-CoordinationTaskPath $Context $Id
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Task not found: $Id" }
    if ((Get-Item -LiteralPath $path).Length -gt 2097152) { throw 'Task record exceeds the 2 MiB bound. Preserve it and split follow-up work into another task.' }
    $task = [IO.File]::ReadAllText($path) | ConvertFrom-Json
    if ($task.id -cne $Id -or $task.schemaVersion -notin @(1, 2)) { throw "Invalid task document: $path" }
    if ($task.schemaVersion -eq 1 -and -not $AllowLegacy) { throw 'Legacy task is read-only. Run migrate explicitly; old review/QA is preserved as history but cannot pass the new gates.' }
    if ($task.schemaVersion -eq 2) { Assert-CoordinationTask $task }
    return $task
}

function Assert-CoordinationTask {
    param($Task)
    foreach ($name in @('id','title','goal','acceptance','status','stage','risk','kind','playbook','stack','runtime','worktree','owner','pendingOwner','ownedFiles','implementationParticipants','handoffs','artifacts','runs','plan','review','qa','execution','createdAt','updatedAt')) {
        if (-not $Task.PSObject.Properties[$name]) { throw "Task is missing required property '$name'." }
    }
    if ($Task.schemaVersion -ne 2 -or $Task.id -cnotmatch '^T-[0-9]{6,12}$') { throw 'Unsupported task schema or ID.' }
    if ($Task.PSObject.Properties['hardProblem'] -and $Task.hardProblem -isnot [string]) { throw 'hardProblem must describe the difficult problem as a string.' }
    if ($Task.status -notin @('open','claimed','review','blocked','complete') -or $Task.stage -notin @('plan','implement','analysis','review','qa','complete') -or $Task.risk -notin @('low','medium','high') -or $Task.kind -notin @('feature','bugfix','refactor','analysis','performance','prototype') -or $Task.runtime -notin @('codex','claude')) { throw 'Invalid task state, risk, kind, or runtime.' }
    if ([string]::IsNullOrWhiteSpace($Task.title) -or [string]::IsNullOrWhiteSpace($Task.goal) -or @($Task.acceptance).Count -eq 0) { throw 'Task requires title, goal and acceptance criteria.' }
    foreach ($item in @($Task.acceptance)) { if ($item -isnot [string] -or [string]::IsNullOrWhiteSpace($item)) { throw 'Acceptance criteria must be non-empty strings.' } }
    foreach ($name in @('acceptance','ownedFiles','implementationParticipants','handoffs','artifacts','runs')) { if ($Task.$name -isnot [array]) { throw "Task.$name must be an array." } }
    if ($Task.owner) { Assert-CoordinationIdentity $Task.owner }
    if ($Task.pendingOwner) { Assert-CoordinationIdentity $Task.pendingOwner }
    if ($Task.owner -and $Task.pendingOwner) { throw 'A task cannot be owned and pending handoff simultaneously.' }
    foreach ($scope in @($Task.ownedFiles)) { $null = ConvertTo-CoordinationScope $scope }
    if ($Task.plan) {
        foreach ($name in @('summary','evidence','checks','noChecksReason','requireRuntimeEvidence','recordedAt')) { if (-not $Task.plan.PSObject.Properties[$name]) { throw "Task plan is missing '$name'." } }
        if ($Task.plan.checks -isnot [array] -or $Task.plan.evidence -isnot [array] -or $Task.plan.requireRuntimeEvidence -isnot [bool] -or (-not $Task.plan.checks.Count -and -not $Task.plan.noChecksReason)) { throw 'Malformed plan checks/manual acceptance contract.' }
        $checkNames=@{}
        foreach ($check in @($Task.plan.checks)) {
            Assert-CoordinationCheck $check
            if ($checkNames.ContainsKey($check.name)) { throw 'Plan has duplicate QA check names.' }
            $checkNames[$check.name]=$true
        }
        if ($Task.plan.PSObject.Properties['readiness']) { Assert-CoordinationReadiness $Task $Task.plan.readiness }
    }
    if ($Task.PSObject.Properties['validationFailures']) {
        if ($Task.validationFailures -isnot [array] -or $Task.validationFailures.Count -gt 2) { throw 'validationFailures must be an array of at most two rounds.' }
        foreach ($round in $Task.validationFailures) {
            Assert-CoordinationFields $round @('check','failure','recordedAt') @() 'Validation failure'
            Assert-CoordinationText $round.check 'Validation check'
            Assert-CoordinationText $round.failure 'Validation failure'
        }
    }
    if ($Task.PSObject.Properties['investigationEvidence']) {
        if ($Task.investigationEvidence -isnot [array] -or $Task.investigationEvidence.Count -gt 256) { throw 'investigationEvidence must be an array of at most 256 strings.' }
        foreach ($fact in $Task.investigationEvidence) { Assert-CoordinationText $fact 'Investigation evidence' }
    }
    if ($Task.review) {
        foreach ($name in @('actor','runtime','verdict','summary','evidence','snapshot','verification','recordedAt')) { if (-not $Task.review.PSObject.Properties[$name]) { throw "Task review is missing '$name'." } }
        Assert-CoordinationIdentity $Task.review.actor
        if ($Task.review.verdict -notin @('pass','fail') -or $Task.review.snapshot -notmatch '^[0-9a-f]{64}$' -or $Task.review.evidence -isnot [array] -or -not $Task.review.evidence.Count -or $Task.review.actor -in @($Task.implementationParticipants)) { throw 'Malformed or non-independent review.' }
    }
    if ($Task.qa) {
        foreach ($name in @('snapshot','passed','checks','manualSummary','manualEvidence','failure','recordedAt')) { if (-not $Task.qa.PSObject.Properties[$name]) { throw "Task QA is missing '$name'." } }
        if ($Task.qa.passed -isnot [bool] -or $Task.qa.snapshot -notmatch '^[0-9a-f]{64}$' -or $Task.qa.checks -isnot [array] -or $Task.qa.manualEvidence -isnot [array]) { throw 'Malformed QA receipt.' }
        if ($Task.qa.passed -and $Task.plan) {
            $requiredChecks=@($Task.plan.checks | ForEach-Object name)
            if ($Task.qa.PSObject.Properties['selection']) {
                Assert-CoordinationQaSelection $Task $Task.qa.selection
                $requiredChecks=@($Task.qa.selection.selected)
            }
            if (-not (Test-CoordinationSequenceEqual @($Task.qa.checks | ForEach-Object name) $requiredChecks) -or @($Task.qa.checks | Where-Object { $_.exitCode -ne 0 -or $_.timedOut }).Count -gt 0) { throw 'Successful QA must contain a passing receipt for every selected planned check.' }
            if (($Task.plan.requireRuntimeEvidence -or -not $Task.plan.checks.Count) -and (-not $Task.qa.manualSummary -or -not $Task.qa.manualEvidence.Count)) { throw 'Successful QA is missing required manual/runtime acceptance evidence.' }
        }
    }
    if ($Task.status -eq 'complete' -and ($Task.stage -ne 'complete' -or -not $Task.qa -or -not $Task.qa.passed)) { throw 'Completed task is missing successful QA evidence.' }
}

function Save-CoordinationTask {
    param($Context, $Task)
    $Task.updatedAt = [DateTime]::UtcNow.ToString('o')
    Assert-CoordinationTask $Task
    Write-CoordinationJson (Get-CoordinationTaskPath $Context $Task.id) $Task
}

function Assert-CoordinationOwner {
    param($Task, [string]$Actor)
    Assert-CoordinationIdentity $Actor
    if ($Task.owner -ine $Actor) { throw "Task is owned by '$($Task.owner)'; '$Actor' cannot perform this operation." }
    if ($Task.status -eq 'complete') { throw 'Completed tasks are immutable. Create a follow-up task.' }
    if ($Task.execution) { throw "Task has an active execution lease: $($Task.execution.id). Inspect its process before recovery." }
}

# A cached content hash is reused only while the file keeps its length and write time and had been
# written well before it was hashed, so a rewrite inside that window is always hashed again (Git's racy-write rule).
$script:CoordinationHashCacheRacyTicks = [TimeSpan]::FromSeconds(2).Ticks

function Get-CoordinationHashCachePath {
    param($Context)
    $artifacts = Join-Path $Context.board 'artifacts'
    if (-not [IO.Directory]::Exists($artifacts)) { return $null }
    $rootText = [IO.Path]::GetFullPath($Context.root).TrimEnd('\','/').ToLowerInvariant()
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { $key = ([BitConverter]::ToString($algorithm.ComputeHash($script:CoordinationEncoding.GetBytes($rootText)))).Replace('-','').Substring(0,16).ToLowerInvariant() }
    finally { $algorithm.Dispose() }
    return (Join-Path $artifacts "snapshot-cache/$key.tsv")
}

function Read-CoordinationHashCache {
    param([string]$Path)
    $entries = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    if (-not $Path -or -not [IO.File]::Exists($Path)) { return ,$entries }
    foreach ($line in [IO.File]::ReadAllLines($Path, $script:CoordinationEncoding)) {
        $fields = $line.Split([char]9)
        if ($fields.Count -ne 5 -or $fields[3] -notmatch '^[0-9A-F]{64}$') { continue }
        $length = 0L; $ticks = 0L; $recorded = 0L
        if (-not ([long]::TryParse($fields[1], [ref]$length) -and [long]::TryParse($fields[2], [ref]$ticks) -and [long]::TryParse($fields[4], [ref]$recorded))) { continue }
        $entries[$fields[0]] = [pscustomobject]@{ length = $length; ticks = $ticks; hash = $fields[3]; recorded = $recorded }
    }
    return ,$entries
}

function Get-CoordinationFileHash {
    param([string]$Path, [string]$Name, $Cached, $Current, [Security.Cryptography.HashAlgorithm]$Hasher)
    $info = [IO.FileInfo]::new($Path)
    $length = $info.Length
    $ticks = $info.LastWriteTimeUtc.Ticks
    $entry = $null
    if ($Cached.TryGetValue($Name, [ref]$entry) -and $entry.length -eq $length -and $entry.ticks -eq $ticks -and $ticks -lt ($entry.recorded - $script:CoordinationHashCacheRacyTicks)) {
        $Current[$Name] = $entry
        return $entry.hash
    }
    $recorded = [DateTime]::UtcNow.Ticks
    $stream = [IO.File]::OpenRead($Path)
    try { $digest = $Hasher.ComputeHash($stream) } finally { $stream.Dispose() }
    $hash = ([BitConverter]::ToString($digest)).Replace('-','')
    if ($Name.IndexOfAny([char[]]@(9,10,13)) -lt 0) { $Current[$Name] = [pscustomobject]@{ length = $length; ticks = $ticks; hash = $hash; recorded = $recorded } }
    return $hash
}

function Save-CoordinationHashCache {
    param([string]$Path, $Cached, $Current)
    if (-not $Path) { return }
    $unchanged = $Cached.Count -eq $Current.Count
    if ($unchanged) {
        foreach ($pair in $Current.GetEnumerator()) {
            $previous = $null
            if (-not ($Cached.TryGetValue($pair.Key, [ref]$previous) -and [object]::ReferenceEquals($previous, $pair.Value))) { $unchanged = $false; break }
        }
    }
    if ($unchanged) { return }
    $directory = [IO.Path]::GetDirectoryName($Path)
    Assert-CoordinationPath $directory
    [void][IO.Directory]::CreateDirectory($directory)
    $builder = [Text.StringBuilder]::new()
    foreach ($pair in $Current.GetEnumerator()) {
        $entry = $pair.Value
        [void]$builder.Append($pair.Key).Append("`t").Append($entry.length).Append("`t").Append($entry.ticks).Append("`t").Append($entry.hash).Append("`t").Append($entry.recorded).Append("`n")
    }
    $temporary = "$Path.$PID.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($temporary, $builder.ToString(), $script:CoordinationEncoding)
    try {
        # [NullString]::Value: PowerShell would pass $null to a string parameter as '' (an illegal backup path).
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) } else { [IO.File]::Move($temporary, $Path) }
    }
    catch [IO.IOException], [UnauthorizedAccessException] {
        Write-Warning "Snapshot hash cache was not saved ($($_.Exception.Message)); the next snapshot hashes those files again."
    }
    finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Get-CoordinationSnapshot {
    param($Context, [switch]$WithFiles, [switch]$NoCacheWrite)
    $root = $Context.root
    Assert-CoordinationPath $root
    $head = 'no-git'
    $index = ''
    if ($Context.isGit) {
        $headProbe = Invoke-CoordinationGit $root @('rev-parse','--verify','HEAD') -AllowFailure
        $head = if ($headProbe.exitCode -eq 0) { $headProbe.output.Trim() } else { 'unborn' }
        $index = Invoke-CoordinationGit $root @('ls-files', '--stage', '-z')
        $index = (@($index -split [char]0 | Where-Object { $_ -and $_ -notmatch '\t\.agent-coordination/' }) -join "`n")
        $listing = Invoke-CoordinationGit $root @('ls-files', '--cached', '--others', '--exclude-standard', '-z')
        $names = @($listing -split [char]0 | Where-Object { $_ -and $_ -notmatch '^\.agent-coordination/' } | Sort-Object -Unique)
    } else {
        $names = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($root.TrimEnd('\','/').Length + 1).Replace('\','/') } | Where-Object { $_ -notmatch '^(\.agent-coordination|\.git)/' } | Sort-Object)
    }
    if ($names.Count -gt 100000) { throw 'Source snapshot exceeds 100,000 files. Add generated artifacts to the project ignore policy before proceeding.' }
    $lines = [Collections.Generic.List[string]]::new()
    $fileMap = @{}
    $lines.Add("HEAD=$head"); $lines.Add("INDEX=$index")
    # Each directory is checked for reparse points once per snapshot instead of once per file below it.
    $verified = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $cachePath = Get-CoordinationHashCachePath $Context
    $cached = Read-CoordinationHashCache $cachePath
    $current = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $fileHasher = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($name in $names) {
            $path = Join-Path $root $name
            Assert-CoordinationPath $path $verified
            if ([IO.File]::Exists($path)) { $hash = Get-CoordinationFileHash $path $name $cached $current $fileHasher }
            elseif ([IO.Directory]::Exists($path)) { throw "Submodule/directory '$name' needs its own task board; source snapshot cannot certify its contents." }
            else { $hash = 'DELETED' }
            $lines.Add("$name=$hash")
            $fileMap[$name] = $hash
        }
    }
    finally { $fileHasher.Dispose() }
    if (-not $NoCacheWrite) { Save-CoordinationHashCache $cachePath $cached $current }
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $algorithm.ComputeHash($script:CoordinationEncoding.GetBytes(($lines -join "`n")))
        $snapshot = ([BitConverter]::ToString($bytes)).Replace('-','').ToLowerInvariant()
        if ($WithFiles) { return [pscustomobject]@{ snapshot=$snapshot; files=$fileMap } }
        return $snapshot
    }
    finally { $algorithm.Dispose() }
}

function Resolve-CoordinationDirectory {
    param($Context, [string]$RelativePath)
    if ([string]::IsNullOrWhiteSpace($RelativePath) -or $RelativePath -eq '.') { return $Context.root }
    $safe = ConvertTo-CoordinationScope $RelativePath
    $path = [IO.Path]::GetFullPath((Join-Path $Context.root $safe))
    Assert-CoordinationPath $path
    if (-not (Test-Path -LiteralPath $path -PathType Container)) { throw "Check working directory does not exist: $path" }
    return $path
}

function Read-CoordinationChecks {
    param($Context, [string]$CheckFile)
    if (-not $CheckFile) { return @() }
    $safe = ConvertTo-CoordinationScope $CheckFile
    $path = Join-Path $Context.root $safe
    Assert-CoordinationPath $path
    if ((Get-Item -LiteralPath $path).Length -gt 131072) { throw 'QA configuration exceeds the 128 KiB bound.' }
    $parsedChecks = [IO.File]::ReadAllText($path) | ConvertFrom-Json
    $checks = @($parsedChecks)
    if ($checks.Count -gt 64) { throw 'At most 64 acceptance checks may be configured per task.' }
    $names = @{}
    foreach ($check in $checks) {
        Assert-CoordinationCheck $check
        if ($names.ContainsKey($check.name)) { throw 'Check names must be unique, safe identifiers.' }
        $names[$check.name] = $true
        $null = Resolve-CoordinationDirectory $Context $check.workingDirectory
    }
    return $checks
}

function Test-CoordinationReadinessRequired {
    param($Task)
    return $Task.kind -eq 'bugfix' -or ($Task.kind -eq 'feature' -and $Task.risk -ne 'low')
}

function Assert-CoordinationFields {
    param($Object, [string[]]$Required, [string[]]$Optional=@(), [string]$Label)
    if ($null -eq $Object -or $Object -isnot [pscustomobject]) { throw "$Label must be a JSON object." }
    $names=@($Object.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($name in $Required) { if ($name -cnotin $names) { throw "$Label is missing '$name'." } }
    foreach ($name in $names) { if ($name -cnotin @($Required + $Optional)) { throw "$Label has unknown field '$name'." } }
}

function Assert-CoordinationText {
    param($Value, [string]$Label)
    if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value) -or $Value.Length -gt 4096) { throw "$Label must be a non-empty string up to 4096 characters." }
}

function Assert-CoordinationTextList {
    param($Value, [string]$Label)
    if ($Value -isnot [array] -or $Value.Count -lt 1 -or $Value.Count -gt 32) { throw "$Label must contain 1-32 strings." }
    foreach ($item in $Value) { Assert-CoordinationText $item $Label }
}

function Assert-CoordinationReadiness {
    param($Task, $Readiness)
    Assert-CoordinationFields $Readiness @('schemaVersion','kind','acceptanceMapping') @('expected','actual','reproductionEvidence','causeStatus','confirmedCause','causeEvidence','minimalChange','impact','regressionChecks','requirements','design','newEvidence') 'Readiness'
    if (($Readiness.schemaVersion -isnot [int] -and $Readiness.schemaVersion -isnot [long]) -or $Readiness.schemaVersion -ne 1) { throw 'Readiness schemaVersion must be numeric 1.' }
    if ($Readiness.kind -isnot [string] -or $Readiness.kind -cne $Task.kind) { throw 'Readiness kind must match the task kind exactly.' }
    if ($Readiness.acceptanceMapping -isnot [array] -or $Readiness.acceptanceMapping.Count -ne $Task.acceptance.Count) { throw 'Readiness must map every task acceptance item.' }
    $covered=@{}
    foreach ($mapping in $Readiness.acceptanceMapping) {
        Assert-CoordinationFields $mapping @('acceptance','verification') @() 'Acceptance mapping'
        Assert-CoordinationText $mapping.acceptance 'Acceptance mapping item'
        Assert-CoordinationText $mapping.verification 'Acceptance verification'
        if ($mapping.acceptance -cnotin @($Task.acceptance) -or $covered.ContainsKey($mapping.acceptance)) { throw 'Acceptance mapping must reference each exact task acceptance item once.' }
        $covered[$mapping.acceptance]=$true
    }
    if ($Readiness.PSObject.Properties['newEvidence']) { Assert-CoordinationTextList $Readiness.newEvidence 'newEvidence' }
    if ($Task.kind -eq 'bugfix') {
        if (-not $Readiness.PSObject.Properties['causeStatus'] -or $Readiness.causeStatus -isnot [string] -or $Readiness.causeStatus -cne 'confirmed') { throw 'Bugfix implementation requires causeStatus: confirmed; investigate unresolved causes in analysis.' }
        foreach ($name in @('expected','actual','confirmedCause','minimalChange','impact')) { if (-not $Readiness.PSObject.Properties[$name]) { throw "Bugfix readiness is missing '$name'." }; Assert-CoordinationText $Readiness.$name $name }
        foreach ($name in @('reproductionEvidence','causeEvidence')) { if (-not $Readiness.PSObject.Properties[$name]) { throw "Bugfix readiness is missing '$name'." }; Assert-CoordinationTextList $Readiness.$name $name }
        if (-not $Readiness.PSObject.Properties['regressionChecks'] -or $Readiness.regressionChecks -isnot [array] -or $Readiness.regressionChecks.Count -lt 1 -or $Readiness.regressionChecks.Count -gt 32) { throw 'Bugfix readiness requires 1-32 regression checks.' }
        foreach ($check in $Readiness.regressionChecks) {
            Assert-CoordinationFields $check @('scenario','verification') @() 'Regression check'
            Assert-CoordinationText $check.scenario 'Regression scenario'
            Assert-CoordinationText $check.verification 'Regression verification'
        }
        foreach ($name in @('requirements','design')) { if ($Readiness.PSObject.Properties[$name]) { throw "Bugfix readiness cannot include '$name'." } }
    } elseif ($Task.kind -eq 'feature') {
        foreach ($name in @('expected','actual','reproductionEvidence','causeStatus','confirmedCause','causeEvidence','minimalChange','impact','regressionChecks')) { if ($Readiness.PSObject.Properties[$name]) { throw "Feature readiness cannot include '$name'." } }
        if (-not $Readiness.PSObject.Properties['requirements']) { throw 'Feature readiness requires requirements.' }
        Assert-CoordinationTextList $Readiness.requirements 'requirements'
        if (-not $Readiness.PSObject.Properties['design']) { throw 'Feature readiness requires design.' }
        Assert-CoordinationFields $Readiness.design @('ownership','data','interfaces','states','failureHandling','compatibility','nonGoals') @() 'Feature design'
        foreach ($name in @('ownership','data','interfaces','states','failureHandling','compatibility','nonGoals')) { Assert-CoordinationText $Readiness.design.$name "design.$name" }
    } else { throw 'Readiness applies only to bugfix and substantive feature tasks.' }
}

function Read-CoordinationReadiness {
    param($Context, [string]$ReadinessFile, $Task)
    if ([string]::IsNullOrWhiteSpace($ReadinessFile)) { throw 'This task requires -ReadinessFile before implementation.' }
    $safe=if ($ReadinessFile.StartsWith('.agent-coordination/',[StringComparison]::Ordinal)) {
        '.agent-coordination/' + (ConvertTo-CoordinationScope $ReadinessFile.Substring('.agent-coordination/'.Length))
    } else { ConvertTo-CoordinationScope $ReadinessFile }
    $path=Join-Path $Context.root $safe
    Assert-CoordinationPath $path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Readiness file does not exist: $path" }
    if ((Get-Item -LiteralPath $path).Length -gt 65536) { throw 'Readiness file exceeds 64 KiB.' }
    $readiness=[IO.File]::ReadAllText($path) | ConvertFrom-Json
    Assert-CoordinationReadiness $Task $readiness
    return $readiness
}

function Assert-CoordinationImplementationReady {
    param($Task)
    if (-not $Task.plan) { throw 'Implementation requires a recorded plan.' }
    if (Test-CoordinationReadinessRequired $Task) {
        if (-not $Task.plan.PSObject.Properties['readiness'] -or -not $Task.plan.readiness) { throw 'Implementation requires a validated readiness contract. Replan with -ReadinessFile.' }
        Assert-CoordinationReadiness $Task $Task.plan.readiness
    }
    if ($Task.PSObject.Properties['validationFailures'] -and @($Task.validationFailures).Count -ge 2) { throw 'Two validation rounds failed. Investigate and replan with fresh evidence before implementation.' }
}

function Assert-CoordinationCheck {
    param($Check)
    foreach ($field in @('name','executable','arguments','workingDirectory','timeoutSeconds')) { if (-not $Check.PSObject.Properties[$field]) { throw "QA check is missing '$field'." } }
    if ($Check.name -isnot [string] -or $Check.name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$') { throw 'Check names must be safe identifiers.' }
    if ($Check.executable -isnot [string] -or [string]::IsNullOrWhiteSpace($Check.executable) -or $Check.arguments -isnot [array] -or ($Check.timeoutSeconds -isnot [int] -and $Check.timeoutSeconds -isnot [long]) -or $Check.timeoutSeconds -lt 1 -or $Check.timeoutSeconds -gt 3600) { throw 'Each check requires an executable, string-array arguments, and a 1-3600 second integer timeout.' }
    foreach ($arg in $Check.arguments) { if ($arg -isnot [string]) { throw 'QA arguments must be strings; shell expression evaluation is not supported.' } }
    $null=ConvertTo-CoordinationScope $Check.workingDirectory
    if ($Check.PSObject.Properties['paths']) {
        Assert-CoordinationTextList $Check.paths 'QA check paths'
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($path in $Check.paths) {
            $scope=ConvertTo-CoordinationScope $path
            if (-not $seen.Add($scope)) { throw "QA check paths contains a duplicate scope: $scope" }
        }
    }
}

function Get-CoordinationQaBase {
    param($Task)
    if ($Task.PSObject.Properties['baseRevision'] -and $Task.baseRevision -is [string] -and $Task.baseRevision -cmatch '^(?:[0-9a-f]{40}|[0-9a-f]{64})$') {
        return $Task.baseRevision
    }
    return $null
}

function Get-CoordinationQaChangedPaths {
    param($Context, [string]$BaseRevision)
    $ancestry=Invoke-CoordinationGit $Context.root @('merge-base','--is-ancestor',$BaseRevision,'HEAD') -AllowFailure
    if ($ancestry.exitCode -ne 0 -or $ancestry.timedOut) { throw 'Task base is unavailable or not an ancestor of HEAD.' }
    $gitDiff=@('--no-optional-locks','diff','--no-ext-diff','--no-textconv','--name-only','--no-renames','-z')
    $conflicts=Invoke-CoordinationGit $Context.root ($gitDiff + @('--diff-filter=U','--'))
    if ($conflicts) { throw 'The worktree has unresolved conflicts.' }
    # Include committed, staged, working tree and untracked paths, even if a later
    # layer reverses an earlier layer. Disabling rename detection retains both names.
    $changes=@(
        Invoke-CoordinationGit $Context.root ($gitDiff + @($BaseRevision,'HEAD','--'))
        Invoke-CoordinationGit $Context.root ($gitDiff + @('--cached',$BaseRevision,'--'))
        Invoke-CoordinationGit $Context.root ($gitDiff + @($BaseRevision,'--'))
        Invoke-CoordinationGit $Context.root @('ls-files','--others','--exclude-standard','-z')
    )
    $names=@($changes | ForEach-Object { $_ -split [char]0 } | Where-Object { $_ -and $_ -notmatch '^\.agent-coordination/' } | Sort-Object -Unique)
    if ($names.Count -gt 256) { throw 'Changed paths exceed the QA selection bound.' }
    foreach ($name in $names) {
        if ($name.Length -gt 4096 -or (ConvertTo-CoordinationScope $name) -cne $name) { throw 'A changed path cannot be represented safely by QA scopes.' }
    }
    return $names
}

function Get-CoordinationMatchedQaChecks {
    param([array]$Checks, [string[]]$ChangedPaths)
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $selected=@(
        foreach ($check in $Checks) {
            if (-not $check.PSObject.Properties['paths']) { $check.name; continue }
            $scopes=@($check.paths | ForEach-Object { ConvertTo-CoordinationScope $_ })
            $applies=$false
            foreach ($path in $ChangedPaths) {
                foreach ($scope in $scopes) {
                    if (Test-CoordinationScopeOverlap $path $scope) {
                        $null=$known.Add($path)
                        $applies=$true
                        break
                    }
                }
            }
            if ($applies) { $check.name }
        }
    )
    [pscustomobject]@{ selected=@($selected); unmapped=@($ChangedPaths | Where-Object { -not $known.Contains($_) }) }
}

function Get-CoordinationQaSelection {
    param($Task, $Context)
    $checks=@($Task.plan.checks)
    $selection=[pscustomobject]@{
        mode='full'; reason=''; baseRevision=(Get-CoordinationQaBase $Task)
        changedPaths=@(); selected=@($checks | ForEach-Object name); skipped=@()
    }
    if (-not $checks.Count) { $selection.mode='manual'; $selection.reason='no-executable-checks'; return $selection }
    if ($Task.risk -eq 'high') { $selection.reason='high-risk'; return $selection }
    $scopedCount=@($checks | Where-Object { $_.PSObject.Properties['paths'] }).Count
    if (-not $scopedCount) { $selection.reason='no-scoped-check'; return $selection }
    if ($scopedCount -eq $checks.Count) { $selection.reason='no-unscoped-check'; return $selection }
    if (-not $Context.isGit -or -not $selection.baseRevision) { $selection.reason='missing-base'; return $selection }
    try { $selection.changedPaths=@(Get-CoordinationQaChangedPaths $Context $selection.baseRevision) }
    catch { $selection.reason='uncertain-diff'; return $selection }
    if (-not $selection.changedPaths.Count) { $selection.reason='no-changes'; return $selection }
    $matched=Get-CoordinationMatchedQaChecks $checks $selection.changedPaths
    if ($matched.unmapped.Count) { $selection.reason='unmapped-changes'; return $selection }
    if ($matched.selected.Count -eq $checks.Count) { $selection.reason='all-checks-match'; return $selection }
    $selection.mode='targeted'
    $selection.reason='mapped-changes'
    $selection.selected=@($matched.selected)
    $selection.skipped=@($checks | Where-Object { $_.name -cnotin $selection.selected } | ForEach-Object name)
    return $selection
}

function Test-CoordinationSequenceEqual {
    param([array]$First, [array]$Second)
    if ($First.Count -ne $Second.Count) { return $false }
    for ($index=0; $index -lt $First.Count; $index++) {
        if ($First[$index] -cne $Second[$index]) { return $false }
    }
    return $true
}

function Assert-CoordinationQaSelection {
    param($Task, $Selection)
    Assert-CoordinationFields $Selection @('mode','reason','baseRevision','changedPaths','selected','skipped') @() 'QA selection'
    $checks=@($Task.plan.checks)
    $names=@($checks | ForEach-Object name)
    foreach ($field in @('selected','skipped','changedPaths')) {
        if ($Selection.$field -isnot [array]) { throw "QA selection $field must be an array." }
        foreach ($value in $Selection.$field) { Assert-CoordinationText $value "QA selection $field" }
    }
    if ($Selection.mode -cnotin @('manual','full','targeted') -or $Selection.baseRevision -cne (Get-CoordinationQaBase $Task)) { throw 'Invalid QA selection mode or task base.' }
    Assert-CoordinationText $Selection.reason 'QA selection reason'
    if ($Selection.changedPaths.Count -gt 256 -or ($Selection.mode -eq 'manual') -ne (-not $checks.Count)) { throw 'QA selection is inconsistent with the plan.' }
    if ($Selection.mode -eq 'targeted') {
        $mandatory=@($checks | Where-Object { -not $_.PSObject.Properties['paths'] })
        if ($Task.risk -eq 'high' -or -not $Selection.baseRevision -or -not $Selection.changedPaths.Count -or -not $mandatory.Count -or -not $Selection.skipped.Count) { throw 'Targeted QA requires low/medium risk, mapped paths, a Git base and mandatory checks.' }
        foreach ($path in $Selection.changedPaths) {
            if ((ConvertTo-CoordinationScope $path) -cne $path) { throw 'QA selection contains an invalid changed path.' }
        }
        $match=Get-CoordinationMatchedQaChecks $checks $Selection.changedPaths
        $skipped=@($names | Where-Object { $_ -cnotin $match.selected })
        if ($match.unmapped.Count -or -not (Test-CoordinationSequenceEqual $Selection.selected $match.selected) -or -not (Test-CoordinationSequenceEqual $Selection.skipped $skipped)) { throw 'Targeted QA selection does not match the configured path scopes.' }
    } elseif (-not (Test-CoordinationSequenceEqual $Selection.selected $names) -or $Selection.skipped.Count) {
        throw 'Full or manual QA cannot omit planned checks.'
    }
}

function Assert-CoordinationCurrentQaSelection {
    param($Task, $Context, $Selection)
    if ($Selection.mode -ne 'targeted') { return }
    $current=Get-CoordinationQaSelection $Task $Context
    if ($current.mode -ne 'targeted' -or -not (Test-CoordinationSequenceEqual $current.selected $Selection.selected) -or
        -not (Test-CoordinationSequenceEqual $current.changedPaths $Selection.changedPaths)) {
        throw 'QA selection is stale: current changed paths no longer match the executed checks. Rerun QA.'
    }
}

function Test-CoordinationIndependentReviewRequired {
    param($Task)
    return $Task.kind -ne 'analysis' -and $Task.risk -ne 'low'
}

function Assert-CoordinationCurrentReview {
    param($Task, [string]$Snapshot)
    if ($Task.review) { Assert-CoordinationFreshReceipt $Task $Task.review }
    # A recorded failing review blocks completion at every risk level until a passing review replaces it.
    if ($Task.review -and $Task.review.verdict -eq 'fail') { throw 'An independent review failed. Fix the findings and record a passing independent review of the current source snapshot, or replan.' }
    if (-not (Test-CoordinationIndependentReviewRequired $Task)) { return }
    if (-not $Task.review -or $Task.review.verdict -ne 'pass' -or $Task.review.snapshot -ne $Snapshot -or $Task.review.actor -in @($Task.implementationParticipants)) { throw 'A passing independent review of the current source snapshot is required.' }
}

function Get-CoordinationTaskContext {
    param($Context, $Task)
    $target = Get-CoordinationContext $Task.worktree
    if ($target.board -ine $Context.board) { throw 'Task worktree does not belong to this shared repository board.' }
    return $target
}

function Get-CoordinationActorRuntime {
    param([string]$Actor, [string]$Fallback = 'codex')
    if ($Actor -match '^(codex|claude)(:|$)') { return $Matches[1] }
    return $Fallback
}

function Clear-CoordinationGates {
    param($Task)
    $Task.review = $null; $Task.qa = $null
}

function New-CoordinationLease {
    param([string]$Actor, [string]$Phase, [string]$Id)
    [pscustomobject]@{ id=$Id; actor=$Actor; phase=$Phase; pid=$PID; processStartedAt=(Get-Process -Id $PID).StartTime.ToUniversalTime().ToString('o'); startedAt=[DateTime]::UtcNow.ToString('o') }
}

function Get-CoordinationLeaseState {
    param($Lease)
    if (-not $Lease) { return 'none' }
    try {
        if ($Lease.pid -isnot [int] -and $Lease.pid -isnot [long] -or $Lease.pid -le 0) { return 'unknown' }
        $recordedStart=if ($Lease.processStartedAt -is [DateTime]) { $Lease.processStartedAt }
        else { [DateTime]::Parse($Lease.processStartedAt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) }
        $process=Get-Process -Id $Lease.pid -ErrorAction SilentlyContinue
        if (-not $process) { return 'stale' }
        if ($process.StartTime.ToUniversalTime() -eq $recordedStart.ToUniversalTime()) { return 'active' }
        return 'stale'
    } catch { return 'unknown' }
}

function Get-CoordinationFreshness {
    param($Task)
    if (-not $Task.plan -or -not $Task.plan.PSObject.Properties['requirementRevision']) { return '' }
    if ($Task.plan.requirementRevision -isnot [string] -or [string]::IsNullOrWhiteSpace($Task.plan.requirementRevision) -or $Task.plan.requirementRevision.Length -gt 128) { throw 'Invalid requirementRevision (1-128 characters required).' }
    if (-not $Task.plan.PSObject.Properties['environmentFile'] -or $Task.plan.environmentFile -isnot [string]) { throw 'Invalid environmentFile.' }
    $environment='none'
    if ($Task.plan.environmentFile) {
        $path=Join-Path $Task.worktree (ConvertTo-CoordinationScope $Task.plan.environmentFile)
        Assert-CoordinationPath $path
        $item=Get-Item -LiteralPath $path -ErrorAction Stop
        if ($item.PSIsContainer -or $item.Length -gt 65536) { throw 'Environment descriptor must be a JSON file no larger than 64 KiB.' }
        $null=[IO.File]::ReadAllText($path) | ConvertFrom-Json
        $environment=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    $contract=[ordered]@{ goal=$Task.goal; acceptance=@($Task.acceptance); kind=$Task.kind; risk=$Task.risk; stack=$Task.stack; ownedFiles=@($Task.ownedFiles); plan=$Task.plan; environment=$environment }
    # Windows PowerShell escapes these raw JSON string characters by default;
    # PS7 does not. Normalize raw characters only, preserving literal backslash-u.
    $canonical=($contract | ConvertTo-Json -Depth 40 -Compress).Replace('<','\u003c').Replace('>','\u003e').Replace('&','\u0026').Replace("'",'\u0027')
    $algorithm=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($algorithm.ComputeHash($script:CoordinationEncoding.GetBytes($canonical)))).Replace('-','').ToLowerInvariant() }
    finally { $algorithm.Dispose() }
}

function Assert-CoordinationFreshReceipt {
    param($Task, $Receipt)
    $current=Get-CoordinationFreshness $Task
    if ($current -and (-not $Receipt -or -not $Receipt.PSObject.Properties['freshness'] -or $Receipt.freshness -cne $current)) { throw 'Verification is stale: requirement contract or environment changed. Re-review and rerun QA.' }
}
