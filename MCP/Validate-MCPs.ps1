#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$AIAgentRoot,
    [string[]]$Server = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory'),
    [switch]$FailOnWarning
)

Set-StrictMode -Version Latest
$helper = Join-Path $AIAgentRoot 'Hermes\Test-HermesMCPs.ps1'
if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) { throw "Generated Hermes MCP test helper not found: $helper" }
& $helper -AIAgentRoot $AIAgentRoot -Server $Server -FailOnWarning:$FailOnWarning
