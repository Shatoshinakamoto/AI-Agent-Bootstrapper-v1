#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$AIAgentRoot,
    [ValidateSet('msedge', 'chrome', 'chromium')][string]$Browser = 'msedge'
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$mcpCli = Join-Path $root 'MCP\Packages\npm\node_modules\@playwright\mcp\cli.js'
$playwrightCli = Join-Path $root 'MCP\Packages\npm\node_modules\playwright\cli.js'
$node = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $node -or -not (Test-Path -LiteralPath $mcpCli) -or -not (Test-Path -LiteralPath $playwrightCli)) { throw 'Local Playwright MCP package is unavailable. Re-run the bootstrapper with MCP installation enabled.' }
Write-Warning 'Browser automation can access logged-in web sessions. The generated MCP config uses isolated sessions; review permissions before use.'
if ($PSCmdlet.ShouldProcess($Browser, 'Download or verify Playwright browser runtime')) {
    & $node.Source $playwrightCli install $Browser
    if ($LASTEXITCODE -ne 0) { throw "Playwright could not install or verify browser '$Browser'." }
    & $node.Source $mcpCli --browser $Browser --help | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Playwright MCP launch validation failed.' }
    Write-Host "Playwright MCP can launch browser '$Browser'. No persistent browser profile was granted." -ForegroundColor Green
}
