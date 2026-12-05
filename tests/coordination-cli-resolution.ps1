[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$temp = Join-Path ([IO.Path]::GetTempPath()) "coordination-cli-resolution-$([guid]::NewGuid().ToString('N'))"
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Coordination.Common.ps1')
. (Join-Path $repo 'skills/agent-coordination/scripts/lib/Invoke-AgentCli.ps1')

function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "Assertion failed: $Message" } }

$originalPath = $env:PATH
$originalLocalAppData = $env:LOCALAPPDATA
try {
    $npmRoot = Join-Path $temp 'npm root'
    $targetDirectory = Join-Path $npmRoot 'node_modules/@scope/tool/bin'
    New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
    $nativeTarget = Join-Path $targetDirectory 'tool.exe'
    $jsonArgument = '{"mcpServers":{}}'
    $arguments = @('--mcp-config', $jsonArgument, 'two words', 'tail\')

    $canCompile = $PSVersionTable.PSEdition -eq 'Desktop'
    if ($canCompile) {
        Add-Type -OutputType ConsoleApplication -OutputAssembly $nativeTarget -TypeDefinition @'
public static class EchoArguments {
    public static void Main(string[] args) {
        System.Console.Out.Write(string.Join("\n", args));
    }
}
'@
    } else {
        [IO.File]::WriteAllText($nativeTarget, 'placeholder')
    }

    $shim = Join-Path $npmRoot 'tool.ps1'
    $shimSource = @'
#!/usr/bin/env pwsh
$basedir=Split-Path $MyInvocation.MyCommand.Definition -Parent
if ($MyInvocation.ExpectingInput) {
  $input | & "$basedir/node_modules/@scope/tool/bin/tool.exe"   $args
} else {
  & "$basedir/node_modules/@scope/tool/bin/tool.exe"   $args
}
exit $LASTEXITCODE
'@
    [IO.File]::WriteAllText($shim, $shimSource)

    $resolved = Resolve-CoordinationExecutable $shim $arguments
    Assert-True ($resolved.path -eq [IO.Path]::GetFullPath($nativeTarget)) 'An npm PowerShell shim resolves to its native target.'
    Assert-True ((@($resolved.arguments) -join '|') -eq ($arguments -join '|')) 'Shim resolution keeps the literal argument list.'

    if ($canCompile) {
        $result = Invoke-CoordinationProcess -Executable $shim -Arguments $arguments -WorkingDirectory $temp -TimeoutSeconds 30
        Assert-True ($result.exitCode -eq 0) 'The native target ran.'
        Assert-True ($result.stdout -eq ($arguments -join "`n")) "Arguments with quotes, spaces and trailing backslashes arrive unchanged; got: $($result.stdout)"
    }

    $plainScript = Join-Path $temp 'plain stub.ps1'
    [IO.File]::WriteAllText($plainScript, 'Write-Output ok')
    $plain = Resolve-CoordinationExecutable $plainScript @('x')
    Assert-True ($plain.path -eq (Get-Process -Id $PID).Path) 'A non-shim PowerShell script keeps the script-entry route.'

    $missingTargetShim = Join-Path $npmRoot 'missing.ps1'
    [IO.File]::WriteAllText($missingTargetShim, '& "$basedir/node_modules/@scope/missing/bin/missing.exe" $args')
    $missing = Resolve-CoordinationExecutable $missingTargetShim @('x')
    Assert-True ($missing.path -eq (Get-Process -Id $PID).Path) 'A shim whose target is missing falls back to the script-entry route.'

    $escapingShim = Join-Path $npmRoot 'escaping.ps1'
    [IO.File]::WriteAllText($escapingShim, '& "$basedir/../outside.exe" $args')
    [IO.File]::WriteAllText((Join-Path $temp 'outside.exe'), 'placeholder')
    $escaping = Resolve-CoordinationExecutable $escapingShim @('x')
    Assert-True ($escaping.path -eq (Get-Process -Id $PID).Path) 'A shim target outside the shim directory is not followed.'

    foreach ($malformedTarget in @('C:/Windows/System32/whoami.exe', 'bad|name.exe', 'bad<name>.exe', 'wild*.exe')) {
        $malformedShim = Join-Path $npmRoot 'malformed.ps1'
        [IO.File]::WriteAllText($malformedShim, "& `"`$basedir/$malformedTarget`" `$args")
        $malformed = Resolve-CoordinationExecutable $malformedShim @('x')
        Assert-True ($malformed.path -eq (Get-Process -Id $PID).Path) "A malformed shim target falls back instead of failing: $malformedTarget"
    }

    $fakeLocalAppData = Join-Path $temp 'local app data'
    $olderBuild = Join-Path $fakeLocalAppData 'OpenAI/Codex/bin/older'
    $newerBuild = Join-Path $fakeLocalAppData 'OpenAI/Codex/bin/newer'
    New-Item -ItemType Directory -Path $olderBuild, $newerBuild -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $olderBuild 'codex.exe'), 'old')
    [IO.File]::WriteAllText((Join-Path $newerBuild 'codex.exe'), 'new')
    (Get-Item -LiteralPath (Join-Path $olderBuild 'codex.exe')).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-2)
    (Get-Item -LiteralPath (Join-Path $newerBuild 'codex.exe')).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-1)
    $env:LOCALAPPDATA = $fakeLocalAppData
    $env:PATH = Join-Path $env:SystemRoot 'System32'
    $codex = Resolve-CoordinationExecutable 'codex' @('exec')
    Assert-True ($codex.path -eq [IO.Path]::GetFullPath((Join-Path $newerBuild 'codex.exe'))) 'Codex falls back to the newest desktop-app CLI when it is not on PATH.'

    $claudeDiverted = $false
    try { Resolve-CoordinationExecutable 'claude' @('--print') | Out-Null; $claudeDiverted = $true } catch { }
    Assert-True (-not $claudeDiverted) 'A missing claude is never diverted to the Codex desktop CLI.'

    $pathCodexDirectory = Join-Path $temp 'path codex'
    New-Item -ItemType Directory -Path $pathCodexDirectory -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32/where.exe') -Destination (Join-Path $pathCodexDirectory 'codex.exe')
    $env:PATH = "$pathCodexDirectory;$(Join-Path $env:SystemRoot 'System32')"
    $pathCodex = Resolve-CoordinationExecutable 'codex' @('exec')
    Assert-True ($pathCodex.path -eq [IO.Path]::GetFullPath((Join-Path $pathCodexDirectory 'codex.exe'))) 'A codex on PATH takes precedence over the desktop-app CLI.'
    $env:PATH = Join-Path $env:SystemRoot 'System32'

    Remove-Item -LiteralPath (Join-Path $olderBuild 'codex.exe'), (Join-Path $newerBuild 'codex.exe') -Force
    $codexMissing = $false
    try { Resolve-CoordinationExecutable 'codex' @('exec') | Out-Null } catch { $codexMissing = $_.Exception.Message -like 'Executable not found: codex*' }
    Assert-True $codexMissing 'Codex still reports a clear error when no CLI exists.'

    Write-Host 'Coordination CLI resolution checks passed.'
} finally {
    $env:PATH = $originalPath
    $env:LOCALAPPDATA = $originalLocalAppData
    if (Test-Path -LiteralPath $temp) {
        $resolvedTemporary = [IO.Path]::GetFullPath($temp)
        if (-not $resolvedTemporary.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe cleanup path.' }
        Get-ChildItem -LiteralPath $resolvedTemporary -Recurse -Force | Sort-Object { $_.FullName.Length } -Descending | Remove-Item -Force
        Remove-Item -LiteralPath $resolvedTemporary -Force
    }
}
