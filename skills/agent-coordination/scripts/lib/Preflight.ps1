function Get-CoordinationPreflight {
    param($Invocation, [string]$Runtime, $Model, [string]$Role, [string]$Workload,
          [string[]]$RequiredTool, [int]$TimeoutSeconds)

    $missing = @()
    if ($RequiredTool.Count -gt 32) { throw 'Specify at most 32 required tools.' }
    foreach ($tool in $RequiredTool) {
        if ($tool -notmatch '^[a-zA-Z0-9_][a-zA-Z0-9_.+-]{0,127}$') { throw 'Required tools must be literal command names.' }
        if (-not (Get-Command $tool -CommandType Application,ExternalScript -ErrorAction SilentlyContinue)) { $missing += $tool }
    }
    $version = ''
    $auth = 'unknown'
    $available = $false
    $issues = @()
    $probe = @{
        Executable = $Invocation.executable
        WorkingDirectory = $Invocation.workingDirectory
        TimeoutSeconds = [Math]::Min(10, $TimeoutSeconds)
        MaximumOutputCharacters = 65536
    }
    # Only return a numeric version and normalized status. CLI diagnostics may contain account data.
    try {
        $info = Invoke-CoordinationProcess @probe -Arguments @('--version')
        if ($info.exitCode -eq 0 -and -not $info.timedOut -and $info.stdout -match '\b\d+\.\d+(?:\.\d+){0,2}\b') {
            $version = $Matches[0]
            $available = $true
            $arguments = if ($Runtime -eq 'codex') { @('login','status') } else { @('auth','status','--json') }
            $status = Invoke-CoordinationProcess @probe -Arguments $arguments
            if (-not $status.timedOut) {
                if ($Runtime -eq 'codex') {
                    $text = $status.stdout + "`n" + $status.stderr
                    if ($status.exitCode -eq 0 -and $text -match '(?im)^\s*Logged in\b') { $auth = 'authenticated' }
                    elseif ($text -match '(?im)^\s*Not logged in\b') { $auth = 'missing' }
                } else {
                    $login = $status.stdout | ConvertFrom-Json
                    if ($login.loggedIn -is [bool]) {
                        if (-not $login.loggedIn) { $auth = 'missing' }
                        elseif ($status.exitCode -eq 0) { $auth = 'authenticated' }
                    }
                }
            }
        }
    } catch {
        $issues += 'CLI probe failed. Check the executable, permissions and local sign-in status.'
    }
    if (-not $available) { $issues += 'CLI unavailable or version not recognized.' }
    if ($auth -ne 'authenticated') { $issues += "Check $Runtime sign-in before dispatch." }
    if ($missing.Count) { $issues += 'Required executables missing.' }
    [pscustomobject]@{
        ready = ($issues.Count -eq 0)
        runtime = $Runtime
        role = $Role
        model = $Model.model
        effort = $Model.effort
        modelAccess = 'unverified'
        workload = $Workload
        desktopTools = 'unverified'
        cliAvailable = $available
        version = $version
        auth = $auth
        missingTools = $missing
        issues = $issues
    }
}
