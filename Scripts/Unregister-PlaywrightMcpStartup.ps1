#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1024, 65535)][int]$Port = 8931,
    [switch]$RemoveHttpFragment
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$taskName = 'AI-Agent Playwright MCP'
$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue

if ($PSCmdlet.ShouldProcess($taskName, 'Stop Playwright MCP, unregister its at-logon task, and retain stdio as the recommended default')) {
    if ($task) {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        Write-Host "Removed scheduled task '$taskName'." -ForegroundColor Green
    } else {
        Write-Host "Scheduled task '$taskName' is not registered."
    }

    $stopScript = Join-Path $root 'Scripts\Stop-PlaywrightMcpServer.ps1'
    if (Test-Path -LiteralPath $stopScript -PathType Leaf) {
        & $stopScript -AIAgentRoot $root -Port $Port -Confirm:$false
    }
    if ($RemoveHttpFragment) {
        Remove-Item -LiteralPath (Join-Path $root 'Config\playwright-mcp-http.json') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $root 'Config\playwright-mcp-http.yaml') -Force -ErrorAction SilentlyContinue
    }

    $defaultFragment = Join-Path $root 'Config\hermes-mcp.json'
    Write-Warning 'If Hermes was switched to HTTP transport, restore its client-managed stdio entry using the default generated fragment.'
    Write-Host "  & `"$root\Hermes\Merge-HermesConfig.ps1`" -AIAgentRoot `"$root`" -FragmentPath `"$defaultFragment`" -DryRun"
}
