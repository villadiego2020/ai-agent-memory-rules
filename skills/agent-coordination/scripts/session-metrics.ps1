[CmdletBinding()]
param(
    [string]$ProjectPath = (Get-Location).Path,
    [ValidateSet('Both','Codex','Claude')][string]$Runtime = 'Both',
    [string]$DataDirectory = '',
    [string]$PythonPath = '',
    [switch]$NoSave,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
if (-not $PythonPath) {
    $bundled = Join-Path $HOME '.cache/codex-runtimes/codex-primary-runtime/dependencies/python/python.exe'
    if (Test-Path -LiteralPath $bundled -PathType Leaf) {
        $PythonPath = $bundled
    } else {
        $PythonPath = (Get-Command python -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
}
$arguments = @('-I', '-B', (Join-Path $PSScriptRoot 'session_metrics.py'),
    '--project', (Get-Item -LiteralPath $ProjectPath).FullName, '--runtime', $Runtime.ToLowerInvariant())
if (-not $NoSave) {
    if (-not $DataDirectory) {
        $DataDirectory = if (Test-Path -LiteralPath 'D:\AI-Workspace' -PathType Container) {
            'D:\AI-Workspace\Metrics'
        } else {
            Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'ai-agent-memory-rules/metrics'
        }
    }
    $arguments += @('--store', $DataDirectory)
}
if ($Json) { $arguments += '--json' }
& $PythonPath @arguments
if ($LASTEXITCODE -ne 0) { throw "Metrics failed (exit $LASTEXITCODE). Use -PythonPath for a local Python 3.10+ interpreter." }
