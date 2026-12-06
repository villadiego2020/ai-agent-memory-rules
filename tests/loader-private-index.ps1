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
} finally {
    if (Test-Path -LiteralPath $root) { [IO.Directory]::Delete($root, $true) }
}
