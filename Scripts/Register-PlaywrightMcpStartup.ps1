#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1024, 65535)][int]$Port = 8931,
    [ValidateSet('msedge', 'chrome', 'chromium')][string]$Browser = 'msedge',
    [switch]$Headless = $true,
    [switch]$SharedBrowserContext,
    [switch]$StartNow
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$startScript = Join-Path $root 'Scripts\Start-PlaywrightMcpServer.ps1'
$configDirectory = Join-Path $root 'Config'
$jsonFragment = Join-Path $configDirectory 'playwright-mcp-http.json'
$yamlFragment = Join-Path $configDirectory 'playwright-mcp-http.yaml'
$taskName = 'AI-Agent Playwright MCP'
$pwsh = Get-Command -Name @('pwsh.exe', 'pwsh') -ErrorAction SilentlyContinue | Select-Object -First 1

if (-not $pwsh) { throw 'PowerShell 7 is required to register Playwright MCP startup.' }
if (-not (Test-Path -LiteralPath $startScript -PathType Leaf)) { throw "Missing helper: $startScript" }
$arguments = "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$startScript`" -AIAgentRoot `"$root`" -Port $Port -Browser $Browser"
if ($Headless) { $arguments += ' -Headless' } else { $arguments += ' -Headless:$false' }
if ($SharedBrowserContext) { $arguments += ' -SharedBrowserContext' }
$action = New-ScheduledTaskAction -Execute $pwsh.Source -Argument $arguments
$userId = if ($env:USERDOMAIN) { "$env:USERDOMAIN\$env:USERNAME" } else { $env:USERNAME }
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
$principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([timespan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew

if ($PSCmdlet.ShouldProcess($taskName, "Register current-user Playwright MCP loopback server at logon on port $Port")) {
    $null = New-Item -ItemType Directory -Path $configDirectory -Force
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
        -Description "Pinned Playwright MCP loopback HTTP server for $root. Logs are under Logs\Playwright." -Force | Out-Null

    $fragment = [ordered]@{
        mcp_servers = [ordered]@{
            playwright = [ordered]@{
                url = "http://127.0.0.1:$Port/mcp"
                enabled = $true
                trust = 'untrusted'
                connect_timeout = 30
                timeout = 300
            }
        }
    }
    $fragment | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $jsonFragment -Encoding utf8
    @"
mcp_servers:
  playwright:
    url: 'http://127.0.0.1:$Port/mcp'
    enabled: true
    trust: 'untrusted'
    connect_timeout: 30
    timeout: 300
"@ | Set-Content -LiteralPath $yamlFragment -Encoding utf8

    if ($StartNow) { Start-ScheduledTask -TaskName $taskName }
    Write-Warning 'This task creates a persistent browser-automation endpoint for the current user. It is loopback-only, but any process running as this user may connect to it.'
    Write-Host "Registered '$taskName'. Endpoint: http://127.0.0.1:$Port/mcp" -ForegroundColor Green
    Write-Host "HTTP transport fragment: $jsonFragment" -ForegroundColor Cyan
    Write-Host 'Review it, then switch Hermes transport with:' -ForegroundColor Yellow
    Write-Host "  & `"$root\Hermes\Merge-HermesConfig.ps1`" -AIAgentRoot `"$root`" -FragmentPath `"$jsonFragment`" -DryRun"
    Write-Host "Remove the task with: & `"$root\Scripts\Unregister-PlaywrightMcpStartup.ps1`" -AIAgentRoot `"$root`""
}
