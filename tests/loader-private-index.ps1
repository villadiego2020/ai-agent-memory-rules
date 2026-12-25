[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repo = Join-Path $PSScriptRoot '..'
$exe = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("memory-privacy-" + [Guid]::NewGuid())
$dir = Join-Path $root '.agent-memory'
try {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $root '.git') | Out-Null
    $fake = 'gh' + 'p_' + ('x' * 36)
    [IO.File]::WriteAllText((Join-Path $dir 'MEMORY.md'), "restricted-marker $fake")
    [IO.File]::WriteAllText((Join-Path $dir 'user_and_feedback.md'), 'safe-index-marker')
    $hook = Join-Path $repo 'codex/hooks/load-project-memory.ps1'
    foreach ($event in @('SessionStart', 'SubagentStart')) {
        $payload = @{cwd=$root; hook_event_name=$event} | ConvertTo-Json -Compress
        $result = $payload | & $exe -NoProfile -ExecutionPolicy Bypass -File $hook | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) { throw "Hook failed: $event" }
        $ctx = [string]$result.hookSpecificOutput.additionalContext
        if ($ctx.Contains($fake) -or $ctx.Contains('restricted-marker')) {
            throw 'Restricted index reached the context.'
        }
        if ($ctx -notmatch 'withheld' -or $ctx -notmatch 'safe-index-marker') {
            throw 'Safe index or withholding notice was missing.'
        }
    }

    [IO.File]::WriteAllText((Join-Path $dir 'project_open_work.md'), 'open-work-only-marker')
    [IO.File]::WriteAllText((Join-Path $dir 'project_archive.md'), "restricted-archive-marker $fake")
    $workingDirectory = Join-Path $root 'nested'
    New-Item -ItemType Directory -Path $workingDirectory | Out-Null
    Push-Location -LiteralPath $workingDirectory
    try {
        $malformedHookInput = '{"cwd":'
        $openWorkResult = $malformedHookInput | & $exe -NoProfile -ExecutionPolicy Bypass -File $hook -Index OpenWork | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or -not $openWorkResult.continue -or $openWorkResult.hookSpecificOutput.hookEventName -ne 'SessionStart') {
            throw 'Explicit open work read returned an unexpected hook result.'
        }
        $openWorkContext = [string]$openWorkResult.hookSpecificOutput.additionalContext
        if ($openWorkContext -notmatch '## project_open_work\.md\s+open-work-only-marker' -or
            $openWorkContext -match '## (project_archive|MEMORY|user_and_feedback)\.md') {
            throw 'Open work read did not select only the requested index from the current Git project.'
        }

        $archiveResult = $malformedHookInput | & $exe -NoProfile -ExecutionPolicy Bypass -File $hook -Index Archive | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or -not $archiveResult.continue -or $archiveResult.hookSpecificOutput.hookEventName -ne 'SessionStart') {
            throw 'Explicit archive read returned an unexpected hook result.'
        }
        $archiveContext = [string]$archiveResult.hookSpecificOutput.additionalContext
        if ($archiveContext -notmatch '## project_archive\.md\s+\[Memory index withheld' -or
            $archiveContext -match '## (project_open_work|MEMORY|user_and_feedback)\.md' -or
            $archiveContext.Contains($fake) -or $archiveContext.Contains('restricted-archive-marker')) {
            throw 'Archive read did not isolate and withhold the restricted index.'
        }
    } finally {
        Pop-Location
    }
} finally {
    if (Test-Path -LiteralPath $root) { [IO.Directory]::Delete($root, $true) }
}
