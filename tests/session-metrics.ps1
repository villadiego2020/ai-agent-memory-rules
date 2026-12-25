[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$command = Join-Path $PSScriptRoot '../skills/agent-coordination/scripts/session-metrics.ps1'
$base = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$root = Join-Path $base ('m-' + [guid]::NewGuid().ToString('N').Substring(0,16))
$project = Join-Path $root 'private-project'
$store = Join-Path $root 'reports'
$originalCodex = $env:CODEX_HOME
$originalClaude = $env:CLAUDE_CONFIG_DIR
function Assert-Metric($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}
function Write-Events($File, $Records) {
    [IO.Directory]::CreateDirectory((Split-Path $File -Parent)) | Out-Null
    $lines = @($Records | ForEach-Object { ConvertTo-Json $_ -Depth 10 -Compress })
    [IO.File]::WriteAllLines($File, [string[]]$lines, [Text.UTF8Encoding]::new($false))
}
function Read-Report {
    $raw = & $command -ProjectPath $project -DataDirectory $store -Json
    Assert-Metric ($raw -notmatch 'never-copy|private-project|private-request') 'Private content escaped into report'
    return $raw | ConvertFrom-Json
}
function New-UsageEvent($Total, $Delta) {
    return @{type='event_msg';payload=@{type='token_count';info=@{
        total_token_usage=@{input_tokens=$Total;output_tokens=$Total;cached_input_tokens=0}
        last_token_usage=@{input_tokens=$Delta;output_tokens=$Delta;cached_input_tokens=0}
    }}}
}
function New-AssistantEvent($Id, $Count) {
    return @{type='assistant';cwd=$project;sessionId='example';requestId=$Id;message=@{
        model='claude-sonnet';content='never-copy';usage=@{input_tokens=$Count; output_tokens=7;cache_read_input_tokens=9}
    }}
}
try {
    $env:CODEX_HOME = Join-Path $root 'codex'
    $env:CLAUDE_CONFIG_DIR = Join-Path $root 'claude'
    $folder = Join-Path $env:CODEX_HOME 'sessions/2026/01/01'
    $repo = Join-Path $env:CLAUDE_CONFIG_DIR ('projects/' + ($project -replace '[^a-zA-Z0-9]', '-'))
    Write-Events (Join-Path $project '.agent-coordination/tasks/T-000001.json') @(
        @{kind='feature';risk='medium';review=@{verdict='fail'};qa=@{passed=$false};goal='never-copy'}
    )
    $meta = @{type='session_meta';payload=@{cwd=$project;id='root'}}
    $child = @{type='session_meta';payload=@{cwd=(Join-Path $project 'src');id='child';parent_thread_id='root'}}
    $parentPath = Join-Path $folder 'rollout-root.jsonl'
    $childPath = Join-Path $folder 'rollout-child.jsonl'
    Write-Events $parentPath @($meta,(New-UsageEvent 7 7),(New-UsageEvent 7 7),(New-UsageEvent 12 5))
    Write-Events $childPath @($child,(New-UsageEvent 3 3))
    Write-Events (Join-Path $folder 'rollout-auto.jsonl') @(
        @{type='session_meta';payload=@{cwd=$project;id='auto';parent_thread_id='root';source=@{subagent=@{other='guardian'}}}},
        (New-UsageEvent 20 20)
    )
    $request = New-AssistantEvent 'private-request' 100
    $extra = New-AssistantEvent 'child-request' 10
    $extra.agentId = 'nested'
    $extra.cwd = Join-Path $project 'src'
    $claudePath = Join-Path $repo 'example.jsonl'
    Write-Events $claudePath @($request,$request)
    Write-Events (Join-Path $repo 'example/subagents/agent-nested.jsonl') @($extra)
    $before = (Get-FileHash $parentPath).Hash
    & $command -ProjectPath $project -NoSave -DataDirectory $store | Out-Null
    Assert-Metric (-not (Test-Path $store)) 'NoSave wrote a cache'
    $first = Read-Report
    Write-Verbose ($first | ConvertTo-Json -Depth 8)
    $cx = $first.usage[0].sessions[0]
    $cl = $first.usage[1].sessions[0]
    Assert-Metric ($cx.inputTokens -eq 15 -and $cx.agentCount -eq 2 -and $cx.childInputTokens -eq 3) 'Cumulative usage, system agent or nested cwd counted incorrectly'
    Assert-Metric ($cl.inputTokens -eq 110 -and $cl.outputTokens -eq 14 -and $cl.cacheReadTokens -eq 18 -and $null -eq $cl.cacheWriteTokens) 'Claude deduplication or unknown cache metric failed'
    Assert-Metric ($first.board[0].review -eq 'fail' -and $first.board[0].qaPassed -eq $false -and -not $cx.PSObject.Properties['qaPassed']) 'Unrelated QA attributed to usage'
    Assert-Metric (-not (Get-ChildItem $store -File | Select-String 'never-copy|private-project|private-request')) 'Cache leaked raw data'
    $again = Read-Report
    Assert-Metric ($again.usage[0].reused -eq 1 -and $again.usage[1].reused -eq 1) 'Unchanged files were not reused'
    Write-Events $childPath @($child,(New-UsageEvent 10 10))
    Write-Events $claudePath @($request,(New-AssistantEvent 'private-request' 99))
    $changed = Read-Report
    Assert-Metric ($changed.usage[0].sessions[0].inputTokens -eq 22 -and $changed.usage[1].issues.ungradedTrees -eq 1) 'Child change or conflicting request not handled'
    $child.payload.cwd = $root
    Write-Events $childPath @($child,(New-UsageEvent 10 10))
    $outside = Read-Report
    Assert-Metric ($outside.usage[0].issues.incompleteTree -eq 1 -and $outside.usage[0].sessions.Count -eq 0) 'Outside child silently became single-agent'
    $child.payload.cwd = $project
    Write-Events $childPath @($child,(New-UsageEvent 2 2),(New-UsageEvent 8 1))
    Assert-Metric ((Read-Report).usage[0].issues.ungradedTrees -eq 1) 'Unexplained cumulative jump counted as exclusive usage'
    Write-Events (Join-Path $folder 'rollout-duplicate.jsonl') @($child,(New-UsageEvent 3 3))
    Assert-Metric ((Read-Report).usage[0].issues.incompleteTree -eq 1) 'Duplicate thread ID was silently accepted'
    $single = @{type='session_meta';payload=@{cwd=$project;id='single'}}
    Write-Events (Join-Path $folder 'rollout-single.jsonl') @($single,(New-UsageEvent 6 6))
    $direct = (Read-Report).usage[0].sessions[0]
    Assert-Metric ($direct.agentCount -eq 1 -and $direct.inputTokens -eq 6 -and $direct.childInputTokens -eq 0) 'Direct session missing'
    Assert-Metric ((Get-FileHash $parentPath).Hash -eq $before) 'Source log changed'
    Write-Host 'Session metrics isolation, deduplication, privacy and reuse passed.'
} finally {
    $env:CODEX_HOME = $originalCodex
    $env:CLAUDE_CONFIG_DIR = $originalClaude
    if ([IO.Path]::GetDirectoryName($root) -eq $base.TrimEnd('\','/') -and (Test-Path -LiteralPath $root)) {
        [IO.Directory]::Delete($root, $true)
    }
}
