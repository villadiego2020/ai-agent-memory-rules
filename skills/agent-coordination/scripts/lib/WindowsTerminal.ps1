function Get-CoordinationCodexCommandEvidence {
    param([string]$OutputText)
    $finding=[pscustomobject]@{ provisioningFailed=$false; successfulCommandCount=$null }
    $reader=[IO.StringReader]::new([string]$OutputText)
    try {
        while ($null -ne ($line=$reader.ReadLine())) {
            if (-not ($line.Contains('"item.completed"') -or $line.Contains('"turn.completed"')) -or
                -not $line.TrimStart().StartsWith('{',[StringComparison]::Ordinal)) { continue }
            try { $event=$line | ConvertFrom-Json -ErrorAction Stop } catch { continue }
            $type=Get-CoordinationTelemetryMember $event 'type'
            if ($type -isnot [string]) { continue }
            if ($type -ceq 'turn.completed' -and $null -eq $finding.successfulCommandCount) { $finding.successfulCommandCount=0 }
            if ($type -cne 'item.completed') { continue }
            $item=Get-CoordinationTelemetryMember $event 'item'
            $itemType=Get-CoordinationTelemetryMember $item 'type'
            if ($itemType -isnot [string] -or $itemType -cne 'command_execution') { continue }
            if ($null -eq $finding.successfulCommandCount) { $finding.successfulCommandCount=0 }
            $status=Get-CoordinationTelemetryMember $item 'status'
            $exitCode=Get-CoordinationTelemetryMember $item 'exit_code'
            $hasExitCode=$exitCode -is [int] -or $exitCode -is [long]
            if ($status -is [string] -and $status -ceq 'completed' -and $hasExitCode -and $exitCode -eq 0) {
                $finding.successfulCommandCount++
            }
            $failed=$status -is [string] -and $status -ceq 'failed' -and $hasExitCode -and $exitCode -eq -1
            $output=Get-CoordinationTelemetryMember $item 'aggregated_output'
            if ($failed -and $output -is [string] -and $output.Trim() -ceq 'Failed to create unified exec process: app runtime provisioning service is unavailable; refusing helper fallback') {
                $finding.provisioningFailed=$true
            }
        }
    } finally { $reader.Dispose() }
    return $finding
}

function Assert-CoordinationStandardWindowsSession {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw '-WindowsTerminal is available only on Windows.' }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal=[Security.Principal.WindowsPrincipal]::new($identity)
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $identity.IsSystem) {
            throw '-WindowsTerminal requires a standard-user Windows session. Elevated launch is refused.'
        }
    } finally { $identity.Dispose() }
}

function Assert-CoordinationDesktopCodexPath {
    param([string]$Path)
    $programFiles=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
    $packages=(Join-Path $programFiles 'WindowsApps').TrimEnd('\') + '\'
    $absolute=[IO.Path]::GetFullPath($Path)
    if (-not $absolute.StartsWith($packages,[StringComparison]::OrdinalIgnoreCase) -or
        $absolute.Substring($packages.Length) -notmatch '^OpenAI\.Codex_[0-9.]+_(?:x64|arm64)__2p2nqsd0c76g0\\app\\resources\\codex\.exe$' -or
        -not (Test-Path -LiteralPath $absolute -PathType Leaf)) {
        throw '-WindowsTerminal requires the installed OpenAI Codex desktop package CLI. Use the standard Codex desktop CLI on PATH.'
    }
    return $absolute
}

function Get-CoordinationWindowsTerminal {
    Assert-CoordinationStandardWindowsSession
    $profilePath=[Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    $terminal=Join-Path $profilePath 'AppData/Local/Microsoft/WindowsApps/wt.exe'
    $system=[Environment]::GetFolderPath([Environment+SpecialFolder]::System)
    $powerShell=Join-Path $system 'WindowsPowerShell/v1.0/powershell.exe'
    $entry=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'Invoke-TerminalEntry.ps1'))
    Assert-CoordinationPath $entry
    foreach ($path in @($terminal,$powerShell,$entry,$system)) {
        if ($path -match '[;"\r\n]' -or -not (Test-Path -LiteralPath $path)) { throw '-WindowsTerminal could not resolve its fixed Windows Terminal, PowerShell or entry path.' }
    }
    $command=Get-Command 'codex.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw 'The installed Codex desktop CLI was not found on PATH.' }
    $cli=Assert-CoordinationDesktopCodexPath $command.Source
    return [pscustomobject]@{ terminal=$terminal; system=$system; powerShell=$powerShell; entry=$entry; cli=$cli }
}

function Read-CoordinationTerminalReceipt {
    param([string]$Path, [string]$Token, [switch]$Active)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    Assert-CoordinationPath $Path
    if ((Get-Item -LiteralPath $Path).Length -gt 16384) { throw 'Windows Terminal receipt exceeds the 16 KiB bound.' }
    $receipt=[IO.File]::ReadAllText($Path) | ConvertFrom-Json
    if ($receipt.token -cne $Token) { throw 'Windows Terminal receipt does not match this dispatch.' }
    if ($Active) {
        Assert-CoordinationFields $receipt @('token','pid','processStartedAt') @() 'Windows Terminal active receipt'
    } else {
        Assert-CoordinationFields $receipt @('token','exitCode','timedOut','failure','usage','commandEvidence') @() 'Windows Terminal result receipt'
        Assert-CoordinationFields $receipt.commandEvidence @('provisioningFailed','successfulCommandCount') @() 'Windows Terminal command evidence'
        Assert-CoordinationFields $receipt.usage @('inputTokens','outputTokens','cacheReadTokens','cacheWriteTokens','costUsd','observedModel','source') @() 'Windows Terminal usage'
        if (($null -ne $receipt.exitCode -and $receipt.exitCode -isnot [int] -and $receipt.exitCode -isnot [long]) -or
            $receipt.timedOut -isnot [bool] -or $receipt.failure -isnot [string] -or
            $receipt.commandEvidence.provisioningFailed -isnot [bool] -or
            ($null -eq $receipt.exitCode -and -not $receipt.timedOut -and -not $receipt.failure)) {
            throw 'Windows Terminal result receipt has an invalid process status.'
        }
    }
    return $receipt
}

function Invoke-CoordinationWindowsTerminal {
    param($Transport, [string]$ArtifactDirectory, [string]$Root, [string]$Phase, [string]$Role, $Model, [int]$TimeoutSeconds)
    $permit=Join-Path $ArtifactDirectory 'terminal-permit'
    $claimed=Join-Path $ArtifactDirectory 'terminal-claimed'
    $revoked=Join-Path $ArtifactDirectory 'terminal-revoked'
    $activePath=Join-Path $ArtifactDirectory 'terminal-active.json'
    $receiptPath=Join-Path $ArtifactDirectory 'terminal-receipt.json'
    $token=[Guid]::NewGuid().ToString('N')
    $parent=Get-Process -Id $PID
    $deadline=[DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $request=[pscustomobject]@{
        token=$token; artifactDirectory=$ArtifactDirectory; root=$Root; phase=$Phase; role=$Role; cli=$Transport.cli
        model=$Model.model; effort=$Model.effort
        parentPid=$PID; parentStartedAt=$parent.StartTime.ToUniversalTime().ToString('o'); deadline=$deadline.ToString('o')
    }
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $json=$request | ConvertTo-Json -Depth 4 -Compress
    $encoded=[Convert]::ToBase64String($script:CoordinationEncoding.GetBytes($json))
    $arguments=@('-w','new','new-tab','--reloadEnvironment','-d',$Transport.system,
        $Transport.powerShell,'-NoProfile','-ExecutionPolicy','Bypass','-File',$Transport.entry,'-RequestBase64',$encoded)
    $argumentText=(@($arguments | ForEach-Object { ConvertTo-CoordinationArgument $_ }) -join ' ')
    $permitStream=[IO.File]::Open($permit,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $bytes=$script:CoordinationEncoding.GetBytes($token)
        $permitStream.Write($bytes,0,$bytes.Length)
    } finally { $permitStream.Dispose() }
    $transportError=''
    try {
        $launcher=Start-Process -FilePath $Transport.terminal -ArgumentList $argumentText -WorkingDirectory $Transport.system -PassThru
        try {
            do {
                $receipt=Read-CoordinationTerminalReceipt $receiptPath $token
                if ($receipt) {
                    if ($watch.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                        $receipt.timedOut=$true
                        $receipt.failure='Windows Terminal dispatch exceeded its time budget.'
                    }
                    return $receipt
                }
                if ($launcher.HasExited -and $launcher.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $claimed)) {
                    throw "Windows Terminal launcher exited with code $($launcher.ExitCode)."
                }
                Start-Sleep -Milliseconds 100
            } while ($watch.Elapsed.TotalSeconds -lt $TimeoutSeconds)
        } finally { $launcher.Dispose() }
    } catch {
        $transportError=$_.Exception.Message
    } finally {
        # Atomically revoke an unused permit. A delayed Terminal pane cannot claim it.
        try { [IO.File]::Move($permit,$revoked) }
        catch [IO.FileNotFoundException] {}
        catch [IO.IOException] {
            # If a helper is opening the permit while we revoke it, publish an
            # independent marker that it checks again before starting Codex.
            if (-not (Test-Path -LiteralPath $revoked)) { [IO.File]::WriteAllText($revoked,'', $script:CoordinationEncoding) }
        }
    }
    $timedOut=-not $transportError
    $failure=if ($transportError) { $transportError } else { 'Windows Terminal dispatch exceeded its time budget.' }
    if (Test-Path -LiteralPath $claimed -PathType Leaf) {
        # Already-started Codex uses the same deadline. Let its bounded cleanup finish.
        $cleanup=[Diagnostics.Stopwatch]::StartNew()
        do {
            $receipt=$null
            try { $receipt=Read-CoordinationTerminalReceipt $receiptPath $token } catch { break }
            if ($receipt) {
                $receipt.timedOut=$receipt.timedOut -or $timedOut
                $receipt.failure=$failure
                return $receipt
            }
            Start-Sleep -Milliseconds 100
        } while ($cleanup.Elapsed.TotalSeconds -lt 10)
    }
    $active=$null
    if (Test-Path -LiteralPath $claimed -PathType Leaf) {
        $active=Read-CoordinationTerminalReceipt $activePath $token -Active
    }
    return [pscustomobject]@{
        exitCode=$null; timedOut=$timedOut; usage=(Get-CoordinationRunUsage 'codex' '')
        commandEvidence=(Get-CoordinationCodexCommandEvidence ''); failure=$failure
        active=$active
    }
}
