[CmdletBinding()]
param([Parameter(Mandatory)][ValidateLength(1,16384)][string]$RequestBase64)

$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Coordination.Common.ps1')
. (Join-Path $PSScriptRoot 'Invoke-AgentCli.ps1')
. (Join-Path $PSScriptRoot 'DispatchMetrics.ps1')
. (Join-Path $PSScriptRoot 'WindowsTerminal.ps1')

Assert-CoordinationStandardWindowsSession
$request=$script:CoordinationEncoding.GetString([Convert]::FromBase64String($RequestBase64)) | ConvertFrom-Json
Assert-CoordinationFields $request @('token','artifactDirectory','root','phase','role','cli','model','effort','parentPid','parentStartedAt','deadline') @() 'Terminal dispatch request'
if ($request.token -cnotmatch '^[0-9a-f]{32}$' -or $request.phase -cnotin @('plan','implement','review','analysis') -or
    -not [IO.Path]::IsPathRooted($request.artifactDirectory) -or -not [IO.Path]::IsPathRooted($request.root)) {
    throw 'Windows Terminal received invalid dispatch metadata.'
}
$artifact=[IO.Path]::GetFullPath($request.artifactDirectory)
$root=[IO.Path]::GetFullPath($request.root)
if ($artifact -notmatch '[\\/]\.agent-coordination[\\/]artifacts[\\/]T-[0-9]{6,12}[\\/][0-9a-f]{32}$') {
    throw 'Windows Terminal received an invalid task artifact directory.'
}
Assert-CoordinationPath $artifact
Assert-CoordinationPath $root
$deadline=if ($request.deadline -is [DateTime]) { $request.deadline.ToUniversalTime() }
else { [DateTime]::Parse($request.deadline,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }
$parentLease=[pscustomobject]@{ pid=$request.parentPid; processStartedAt=$request.parentStartedAt }
if ([DateTime]::UtcNow -ge $deadline -or (Get-CoordinationLeaseState $parentLease) -ne 'active') { exit 2 }

$permit=Join-Path $artifact 'terminal-permit'
$claimed=Join-Path $artifact 'terminal-claimed'
$revoked=Join-Path $artifact 'terminal-revoked'
$inputPath=Join-Path $artifact 'prompt.txt'
foreach ($path in @($permit,$claimed,$revoked,$inputPath)) { Assert-CoordinationPath $path }
if ((Test-Path -LiteralPath $revoked) -or -not (Test-Path -LiteralPath $permit -PathType Leaf) -or (Get-Item -LiteralPath $permit).Length -ne 32 -or
    [IO.File]::ReadAllText($permit) -cne $request.token) { exit 2 }
try { [IO.File]::Move($permit,$claimed) }
catch [IO.IOException] { exit 2 }

$child=Get-Process -Id $PID
Write-CoordinationJson (Join-Path $artifact 'terminal-active.json') ([pscustomobject]@{
    token=$request.token; pid=$PID; processStartedAt=$child.StartTime.ToUniversalTime().ToString('o')
})
$receipt=[pscustomobject]@{
    token=$request.token; exitCode=$null; timedOut=$false; failure=''
    usage=(Get-CoordinationRunUsage 'codex' ''); commandEvidence=(Get-CoordinationCodexCommandEvidence '')
}
try {
    $cli=Assert-CoordinationDesktopCodexPath $request.cli
    $skillRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $policy=[IO.File]::ReadAllText((Join-Path $skillRoot 'model-policy.json')) | ConvertFrom-Json
    if ($request.role -isnot [string] -or -not $policy.runtimes.codex.PSObject.Properties[$request.role]) {
        throw 'Windows Terminal received an unavailable Codex policy role.'
    }
    $model=$policy.runtimes.codex.($request.role)
    if ($model.model -cne $request.model -or $model.effort -cne $request.effort) {
        throw 'The Codex policy changed after Windows Terminal dispatch was authorized.'
    }
    if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf) -or (Get-Item -LiteralPath $inputPath).Length -gt 262144) {
        throw 'Windows Terminal could not read the bounded dispatch prompt.'
    }
    $inputText=[IO.File]::ReadAllText($inputPath)
    $responsePath=Join-Path $artifact 'result.json'
    Assert-CoordinationPath $responsePath
    $schema=Join-Path $skillRoot 'schemas/result.schema.json'
    $invocation=Get-CoordinationCliInvocation -Runtime 'codex' -Phase $request.phase -Model $model -Root $root -ResponsePath $responsePath -SchemaPath $schema -CliPath $cli
    $remaining=[int][Math]::Floor(($deadline-[DateTime]::UtcNow).TotalSeconds)
    if ($remaining -lt 1 -or (Test-Path -LiteralPath $revoked) -or (Get-CoordinationLeaseState $parentLease) -ne 'active') {
        $receipt.timedOut=$remaining -lt 1
        $receipt.failure='Dispatch authorization expired before the Terminal child could start.'
    } else {
        $result=Invoke-CoordinationProcess -Executable $invocation.executable -Arguments @($invocation.arguments) -WorkingDirectory $root -InputText $inputText -TimeoutSeconds $remaining -LogPrefix (Join-Path $artifact 'process') -OmitStdoutLog
        $receipt.exitCode=$result.exitCode
        $receipt.timedOut=$result.timedOut
        $receipt.usage=Get-CoordinationRunUsage 'codex' $result.stdout
        $receipt.commandEvidence=Get-CoordinationCodexCommandEvidence $result.stdout
    }
} catch {
    $receipt.failure='Windows Terminal child could not finish the Codex invocation. Inspect its local process stderr if available.'
}
Write-CoordinationJson (Join-Path $artifact 'terminal-receipt.json') $receipt
if ($receipt.failure -or $receipt.timedOut -or $receipt.exitCode -ne 0) { exit 1 }
exit 0
