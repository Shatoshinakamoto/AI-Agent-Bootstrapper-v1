#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1024, 65535)][int]$Port = 8931,
    [ValidateSet('msedge', 'chrome', 'chromium')][string]$Browser = 'msedge',
    [switch]$Headless = $true,
    [switch]$SharedBrowserContext
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$node = Get-Command -Name @('node.exe', 'node') -ErrorAction SilentlyContinue | Select-Object -First 1
$mcpCli = Join-Path $root 'MCP\Packages\npm\node_modules\@playwright\mcp\cli.js'
$runtimeDirectory = Join-Path $root 'MCP\Playwright'
$logDirectory = Join-Path $root 'Logs\Playwright'
$statePath = Join-Path $runtimeDirectory 'playwright-http-state.json'

if (-not $node) { throw 'Node.js is required to start Playwright MCP.' }
if (-not (Test-Path -LiteralPath $mcpCli -PathType Leaf)) {
    throw "Pinned Playwright MCP is missing: $mcpCli. Rerun bootstrap MCP installation first."
}
$null = New-Item -ItemType Directory -Path $runtimeDirectory, $logDirectory -Force

if (Test-Path -LiteralPath $statePath -PathType Leaf) {
    try {
        $priorState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        $pidProperty = $priorState.PSObject.Properties['processId']
        if ($pidProperty -and $pidProperty.Value) {
            $priorProcess = Get-CimInstance Win32_Process -Filter "ProcessId = $([int]$pidProperty.Value)" -ErrorAction SilentlyContinue
            if ($priorProcess -and $priorProcess.CommandLine -and $priorProcess.CommandLine.IndexOf($mcpCli, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Write-Host "Playwright MCP is already running as PID $($pidProperty.Value) at http://127.0.0.1:$Port/mcp" -ForegroundColor Green
                return
            }
        }
    } catch {
        Write-Warning "Ignoring stale Playwright MCP state: $($_.Exception.Message)"
    }
    Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
}

$getTcpConnection = Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue
if ($getTcpConnection) {
    $listener = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) { throw "TCP port $Port is already in use by PID $($listener.OwningProcess)." }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stdoutPath = Join-Path $logDirectory "playwright-mcp-$stamp.stdout.log"
$stderrPath = Join-Path $logDirectory "playwright-mcp-$stamp.stderr.log"
$outputDirectory = Join-Path $logDirectory 'Artifacts'
$null = New-Item -ItemType Directory -Path $outputDirectory -Force
$arguments = @(
    $mcpCli,
    '--browser', $Browser,
    '--host', '127.0.0.1',
    '--allowed-hosts', '127.0.0.1,localhost',
    '--port', [string]$Port,
    '--isolated',
    '--output-dir', $outputDirectory,
    '--file-paths', 'absolute',
    '--redact-url-params', 'access_token,token,code,key,sig'
)
if ($Headless) { $arguments += '--headless' }
if ($SharedBrowserContext) {
    Write-Warning 'Shared browser context lets every connected local MCP client reuse one browser context. Do not use it with untrusted clients.'
    $arguments += '--shared-browser-context'
}
$nativeArguments = @($arguments | ForEach-Object {
    $value = [string]$_
    if ($value -match '[\s"]') { '"' + ($value -replace '"', '\"') + '"' } else { $value }
})

Write-Host "Starting pinned Playwright MCP on http://127.0.0.1:$Port/mcp" -ForegroundColor Cyan
$process = Start-Process -FilePath $node.Source -ArgumentList $nativeArguments -NoNewWindow -PassThru `
    -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
$state = [ordered]@{
    schemaVersion = 1
    processId = $process.Id
    startedAt = (Get-Date).ToUniversalTime().ToString('o')
    endpoint = "http://127.0.0.1:$Port/mcp"
    browser = $Browser
    headless = [bool]$Headless
    sharedBrowserContext = [bool]$SharedBrowserContext
    command = $node.Source
    cli = $mcpCli
    stdoutLog = $stdoutPath
    stderrLog = $stderrPath
}
$state | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $statePath -Encoding utf8
Write-Host "Playwright MCP PID $($process.Id). Logs: $stdoutPath and $stderrPath" -ForegroundColor Green

$exitCode = 1
try {
    Wait-Process -Id $process.Id
    $process.Refresh()
    $exitCode = $process.ExitCode
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        try {
            $currentState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            if ($currentState.processId -eq $process.Id) { Remove-Item -LiteralPath $statePath -Force }
        } catch { Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue }
    }
}
exit $exitCode
