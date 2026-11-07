#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1024, 65535)][int]$Port = 8931
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$mcpCli = Join-Path $root 'MCP\Packages\npm\node_modules\@playwright\mcp\cli.js'
$statePath = Join-Path $root 'MCP\Playwright\playwright-http-state.json'
$processes = [System.Collections.Generic.List[object]]::new()

if (Test-Path -LiteralPath $statePath -PathType Leaf) {
    try {
        $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        $pidProperty = $state.PSObject.Properties['processId']
        if ($pidProperty -and $pidProperty.Value) {
            $candidate = Get-CimInstance Win32_Process -Filter "ProcessId = $([int]$pidProperty.Value)" -ErrorAction SilentlyContinue
            if ($candidate -and $candidate.CommandLine -and $candidate.CommandLine.IndexOf($mcpCli, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $processes.Add($candidate) }
        }
    } catch { Write-Warning "Could not read Playwright MCP state: $($_.Exception.Message)" }
}

if ($processes.Count -eq 0) {
    foreach ($candidate in @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue)) {
        if ($candidate.CommandLine -and $candidate.CommandLine.IndexOf($mcpCli, [StringComparison]::OrdinalIgnoreCase) -ge 0 -and $candidate.CommandLine -match "(?i)--port(?:=|\s+)$Port(?:\s|$)") {
            $processes.Add($candidate)
        }
    }
}

if ($processes.Count -eq 0) {
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
    Write-Host "No managed Playwright MCP process is running on port $Port."
    return
}

foreach ($process in $processes) {
    if ($PSCmdlet.ShouldProcess("PID $($process.ProcessId)", 'Stop managed Playwright MCP server')) {
        Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
        Write-Host "Stopped Playwright MCP PID $($process.ProcessId)." -ForegroundColor Green
    }
}
Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
