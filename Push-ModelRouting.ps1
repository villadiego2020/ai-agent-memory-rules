[CmdletBinding()]
param([switch]$CheckOnly)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
function Invoke-RepoGit {
    & git @args
    if ($LASTEXITCODE -ne 0) { throw "Git failed: $($args[0])" }
}
$expected=@{
    'README.md' = 'ac9fc1dfaaee83cfa6dd302611f9a788fd6407ff'
    'agents/README.md' = 'c42c6c552faeba88283f408c89e135838786d357'
    'codex/AGENTS.md' = '0d0642337207ecd40c5a485978938f83f242aa35'
    'codex/agents/backend-architect.toml' = '3e942a4cca78e71c874e86b96a0e2631b411b4b7'
    'codex/agents/game-architect.toml' = 'bbfd86d826faff28c1bc87af998006f86cabe945'
    'codex/agents/image-creator.toml' = '4660c3559789aebf94a80eedcb4e1ffb79935dd9'
    'codex/agents/network-expert.toml' = 'c4ea2d84d24262465545442341b9d54f2b6b673f'
    'codex/agents/system-planner.toml' = '18e2fdd2b4d4acd4280a4d5f24e77a97253a506d'
    'codex/agents/system-tester.toml' = '320f7bb381f0e44fc45b4cd421bebb7137245c2a'
    'scripts/validate.ps1' = 'e9909d02bab10291ade3b1f82424e20c57a5e74c'
    'skills/agent-coordination/model-policy.json' = '567ad105cf5e4c2ea43caad23324440b44037ffd'
    'skills/agent-coordination/references/commands.md' = '6b594cbd03743df9a272110819eed66ba5153eb1'
    'tests/coordination-runtime.ps1' = '88ffe3c3b6f72a17135db2f1fc0091fb9fa25838'
    'tests/game-agent-contracts.ps1' = 'db74330d5defaeec4f46f54db79f81a64790785e'
}
if ((Invoke-RepoGit branch --show-current) -ne 'master') {throw 'Expected master'}
if ((Invoke-RepoGit remote get-url --push origin) -ne 'https://github.com/villadiego2020/ai-agent-memory-rules.git') {throw 'Unexpected push URL'}
$base='692f9414e8ad7602db37c064fb7b6b2959e12c45'
$head=Invoke-RepoGit rev-parse HEAD
$files=@($expected.Keys | Sort-Object)
foreach ($path in $files) {
    if ((Invoke-RepoGit -c core.safecrlf=false hash-object -- $path) -ne $expected[$path]) {throw "Changed file: $path"}
}
if ($head -ne $base) {
    if ((Invoke-RepoGit rev-parse "HEAD^") -ne $base -or (Compare-Object $files @(Invoke-RepoGit diff --name-only $base HEAD))) {throw 'Unexpected commit history'}
    foreach ($path in $files) {if ((Invoke-RepoGit rev-parse "HEAD:$path") -ne $expected[$path]) {throw "Unexpected commit content: $path"}}
}
if ($CheckOnly) { Write-Host 'Preflight OK'; return }
if ($head -eq $base) {
    if (Invoke-RepoGit diff --cached --name-only) {throw 'Index contains staged changes. Check git status first.'}
    Invoke-RepoGit add -- @files
    Invoke-RepoGit diff --cached --check
    foreach ($path in $files) {if ((Invoke-RepoGit rev-parse ":$path") -ne $expected[$path]) {throw "Unexpected staged content: $path"}}
    Invoke-RepoGit commit -m '[Improve] Route complex Codex work to Astra 6.3 and retain Sol 6.2 for routine code' -- @files
}
Invoke-RepoGit push origin master
$remote=Invoke-RepoGit ls-remote origin refs/heads/master
if (($remote -split '\s+')[0] -ne (Invoke-RepoGit rev-parse HEAD)) {throw 'Remote verification failed'}
Write-Host "Push verified: $remote"
