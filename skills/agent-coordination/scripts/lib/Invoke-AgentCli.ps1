$script:CoordinationScriptEntry=Join-Path $PSScriptRoot 'Invoke-ScriptEntry.ps1'
if (-not ('AgentCoordination.BoundedCapture' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Threading.Tasks;
namespace AgentCoordination {
    public static class BoundedCapture {
        public static async Task<string> ReadAsync(StreamReader reader, int maximumCharacters) {
            var text = new StringBuilder();
            var buffer = new char[4096];
            int count;
            while ((count = await reader.ReadAsync(buffer, 0, buffer.Length)) > 0) {
                if (text.Length + count > maximumCharacters)
                    throw new IOException("Child output exceeded the " + maximumCharacters + "-character stream limit.");
                text.Append(buffer, 0, count);
            }
            return text.ToString();
        }

        public static async Task<string> ReadPrefixAsync(StreamReader reader, int maximumCharacters) {
            var text = new StringBuilder();
            var buffer = new char[4096];
            int count;
            // Read one extra character as a truncation sentinel and still drain the pipe.
            while ((count = await reader.ReadAsync(buffer, 0, buffer.Length)) > 0) {
                int remaining = maximumCharacters + 1 - text.Length;
                if (remaining > 0) text.Append(buffer, 0, Math.Min(count, remaining));
            }
            return text.ToString();
        }
    }
}
'@
}

function ConvertTo-CoordinationArgument {
    param([AllowEmptyString()][string]$Value)
    if ($Value -and $Value -notmatch '[\s"]') { return $Value }
    $builder = [Text.StringBuilder]::new()
    $null = $builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) { $slashes++; continue }
        if ($character -eq [char]34) {
            $null = $builder.Append(([string][char]92) * (2 * $slashes + 1))
            $null = $builder.Append('"')
        } else {
            $null = $builder.Append(([string][char]92) * $slashes)
            $null = $builder.Append($character)
        }
        $slashes = 0
    }
    $null = $builder.Append(([string][char]92) * (2 * $slashes))
    $null = $builder.Append('"')
    return $builder.ToString()
}

function Resolve-NpmShimTarget {
    # npm's PowerShell shim forwards `$args` to a native program; Windows PowerShell 5.1 strips
    # embedded quotes on that hop, so JSON arguments arrive corrupted. Call the target directly.
    param([string]$ShimPath)
    $shim = Get-Item -LiteralPath $ShimPath -ErrorAction SilentlyContinue
    if (-not $shim -or $shim.Length -gt 16384) { return '' }
    $match = [regex]::Match([IO.File]::ReadAllText($shim.FullName), '&\s+"\$basedir[\\/](?<target>[^"$]+?\.exe)"')
    if (-not $match.Success) { return '' }
    try { $target = [IO.Path]::GetFullPath([IO.Path]::Combine($shim.DirectoryName, $match.Groups['target'].Value)) }
    catch [ArgumentException], [NotSupportedException] { return '' }
    if (-not $target.StartsWith($shim.DirectoryName + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return '' }
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { return '' }
    return $target
}

function Find-CodexDesktopCli {
    # The Codex desktop app ships its CLI under a per-build directory that is not on PATH.
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { return '' }
    $binRoot = Join-Path $env:LOCALAPPDATA 'OpenAI/Codex/bin'
    if (-not (Test-Path -LiteralPath $binRoot -PathType Container)) { return '' }
    $newest = Get-ChildItem -LiteralPath $binRoot -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Get-Item -LiteralPath (Join-Path $_.FullName 'codex.exe') -ErrorAction SilentlyContinue } |
        Where-Object { $_ -and -not $_.PSIsContainer } |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
    if ($newest) { return $newest.FullName }
    return ''
}

function Resolve-CoordinationExecutable {
    param([string]$Executable, [string[]]$Arguments)
    $command = Get-Command $Executable -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command -and $Executable -eq 'codex') {
        $desktopCli = Find-CodexDesktopCli
        if ($desktopCli) { return [pscustomobject]@{ path = $desktopCli; arguments = @($Arguments) } }
    }
    if (-not $command) { throw "Executable not found: $Executable. Install it or configure an explicit path; no fallback model or runtime was selected." }
    $path = $command.Source
    if ([IO.Path]::GetExtension($path) -ieq '.ps1') {
        $shimTarget = Resolve-NpmShimTarget $path
        if ($shimTarget) { return [pscustomobject]@{ path = $shimTarget; arguments = @($Arguments) } }
        $json=ConvertTo-Json -InputObject @($Arguments) -Compress
        $encoded=[Convert]::ToBase64String($script:CoordinationEncoding.GetBytes($json))
        return [pscustomobject]@{ path = (Get-Process -Id $PID).Path; arguments = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$script:CoordinationScriptEntry,'-ScriptPath',$path,'-ArgumentsBase64',$encoded) }
    }
    if ([IO.Path]::GetExtension($path) -in @('.cmd','.bat')) { throw "Command-shell wrappers are not supported: $path. Use a native executable or the PowerShell .ps1 wrapper." }
    return [pscustomobject]@{ path = $path; arguments = @($Arguments) }
}

function Stop-CoordinationChild {
    param([Diagnostics.Process]$Process)
    if ($Process.HasExited) { return }
    if ($PSVersionTable.PSVersion.Major -ge 7) { $Process.Kill($true) }
    elseif ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        $killer = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32/taskkill.exe') -ArgumentList @('/PID',[string]$Process.Id,'/T','/F') -WindowStyle Hidden -Wait -PassThru
        if ($killer.ExitCode -ne 0 -and -not $Process.HasExited) { throw "Could not stop timed-out process $($Process.Id). Inspect this task-started process manually." }
    } else { $Process.Kill() }
    $null = $Process.WaitForExit(5000)
}

function Invoke-CoordinationProcess {
    param([string]$Executable, [string[]]$Arguments, [string]$WorkingDirectory, [AllowEmptyString()][string]$InputText = '', [int]$TimeoutSeconds = 600, [string]$LogPrefix, [ValidateRange(1,134217728)][int]$MaximumOutputCharacters = 4194304, [switch]$RetainStdoutPrefix, [switch]$OmitStdoutLog)
    $invocation = Resolve-CoordinationExecutable $Executable $Arguments
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $invocation.path
    if ($PSVersionTable.PSVersion.Major -ge 7) { foreach ($argument in $invocation.arguments) { $start.ArgumentList.Add($argument) } }
    else { $start.Arguments = (@($invocation.arguments | ForEach-Object { ConvertTo-CoordinationArgument $_ }) -join ' ') }
    $start.WorkingDirectory = $WorkingDirectory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = $script:CoordinationEncoding
    $start.StandardErrorEncoding = $script:CoordinationEncoding
    if ($start.PSObject.Properties['StandardInputEncoding']) { $start.StandardInputEncoding = $script:CoordinationEncoding }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $timedOut = $false
    $started = $false
    try {
        # .NET Framework initializes the redirected writer using the console input encoding.
        # Its auto-flush can send a BOM at launch, even when stdin is written as raw bytes.
        $consoleInputEncoding = $null
        if (-not $start.PSObject.Properties['StandardInputEncoding']) {
            $inheritedEncoding = [Console]::InputEncoding
            if ($inheritedEncoding.GetPreamble().Length -gt 0) {
                $consoleInputEncoding = $inheritedEncoding
            }
        }
        try {
            if ($consoleInputEncoding) { [Console]::InputEncoding = $script:CoordinationEncoding }
            $started = $process.Start()
        } finally {
            if ($consoleInputEncoding) { [Console]::InputEncoding = $consoleInputEncoding }
        }
        if (-not $started) { throw "Could not start $Executable." }
        $stdoutTask = if ($RetainStdoutPrefix) { [AgentCoordination.BoundedCapture]::ReadPrefixAsync($process.StandardOutput, $MaximumOutputCharacters) }
        else { [AgentCoordination.BoundedCapture]::ReadAsync($process.StandardOutput, $MaximumOutputCharacters) }
        $stderrTask = [AgentCoordination.BoundedCapture]::ReadAsync($process.StandardError, $MaximumOutputCharacters)
        if ($InputText) {
            $inputBytes = $script:CoordinationEncoding.GetBytes($InputText)
            $writeTask = $process.StandardInput.BaseStream.WriteAsync($inputBytes, 0, $inputBytes.Length)
            if (-not $writeTask.Wait($TimeoutSeconds * 1000)) { $timedOut = $true; Stop-CoordinationChild $process }
        }
        $process.StandardInput.Close()
        while (-not $timedOut -and -not $process.WaitForExit(100)) {
            if ($stdoutTask.IsFaulted -or $stderrTask.IsFaulted) { Stop-CoordinationChild $process; throw "Agent/check output exceeded the bounded capture limit of $MaximumOutputCharacters characters. Narrow its output and rerun." }
            if ($watch.ElapsedMilliseconds -ge $TimeoutSeconds * 1000) { $timedOut = $true; Stop-CoordinationChild $process }
        }
        if (-not $stdoutTask.Wait(5000) -or -not $stderrTask.Wait(5000)) { throw 'Child output streams did not close after exit. Inspect task-started child processes.' }
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        if ($LogPrefix) {
            if (-not $OmitStdoutLog) { [IO.File]::WriteAllText("$LogPrefix.stdout.log", $stdout, $script:CoordinationEncoding) }
            [IO.File]::WriteAllText("$LogPrefix.stderr.log", $stderr, $script:CoordinationEncoding)
        }
        [pscustomobject]@{ exitCode = $process.ExitCode; timedOut = $timedOut; durationMs = $watch.ElapsedMilliseconds; stdout = $stdout; stderr = $stderr; executable = $invocation.path; arguments = @($invocation.arguments); workingDirectory = $WorkingDirectory }
    } finally {
        if ($started -and -not $process.HasExited) { Stop-CoordinationChild $process }
        $process.Dispose()
    }
}

function Get-CoordinationCliInvocation {
    param([ValidateSet('codex','claude')][string]$Runtime, [string]$Phase, $Model, [string]$Root, [string]$ResponsePath, [string]$SchemaPath, [string]$CliPath = '')
    $executable = if ($CliPath) { $CliPath } else { $Runtime }
    $writable = $Phase -eq 'implement'
    if ($Runtime -eq 'codex') {
        $mode = if ($writable) { 'workspace-write' } else { 'read-only' }
        $arguments = @('--ask-for-approval','never','exec','--json','--cd',$Root,'--sandbox',$mode,'--model',[string]$Model.model,'--config',('model_reasoning_effort="' + $Model.effort + '"'),'--ephemeral','--output-schema',$SchemaPath,'--output-last-message',$ResponsePath,'-')
    } else {
        $mode = if ($writable) { 'acceptEdits' } else { 'dontAsk' }
        $tools = if ($writable) { 'Read,Edit,Write,Grep,Glob,Bash' } else { 'Read,Grep,Glob' }
        $schemaDocument = [IO.File]::ReadAllText($SchemaPath) | ConvertFrom-Json
        # Claude rejects the canonical draft URI; the result shape uses portable schema keywords.
        $schemaDocument.PSObject.Properties.Remove('$schema')
        $schema = $schemaDocument | ConvertTo-Json -Depth 20 -Compress
        $arguments = @('--print','--model',[string]$Model.model,'--permission-mode',$mode,'--permission-prompts','none','--tools',$tools,'--strict-mcp-config','--mcp-config','{"mcpServers":{}}','--output-format','json','--json-schema',$schema,'--no-session-persistence')
        if ($Model.effort) { $arguments += @('--effort',[string]$Model.effort) }
    }
    return [pscustomobject]@{ executable = $executable; arguments = @($arguments); workingDirectory = $Root }
}
