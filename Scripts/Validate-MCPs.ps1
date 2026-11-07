#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [string[]]$Server = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory'),
    [switch]$FailOnWarning
)

Set-StrictMode -Version Latest
if (-not $AIAgentRoot) { $AIAgentRoot = Split-Path $PSScriptRoot -Parent }
$tester = Join-Path $AIAgentRoot 'Hermes\Test-HermesMCPs.ps1'
if (-not (Test-Path -LiteralPath $tester -PathType Leaf)) { throw "Hermes MCP test helper not found: $tester" }
& $tester -AIAgentRoot $AIAgentRoot -Server $Server -FailOnWarning:$FailOnWarning
exit $LASTEXITCODE
