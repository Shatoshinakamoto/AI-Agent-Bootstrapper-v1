#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot = (Split-Path $PSScriptRoot -Parent),
    [string[]]$Server = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory'),
    [switch]$FailOnWarning
)

Set-StrictMode -Version Latest
$hermes = Get-Command hermes -ErrorAction SilentlyContinue | Select-Object -First 1
$results = [System.Collections.Generic.List[object]]::new()
$logDirectory = Join-Path $AIAgentRoot 'Logs\Validation'
$null = New-Item -ItemType Directory -Path $logDirectory -Force

if (-not $hermes) {
    Write-Error 'Hermes is not on PATH. Open a new terminal after installation, or merge/test from Hermes Desktop.'
    exit 2
}

$remediationByServer = @{
    windows = 'Verify Python 3.14, the managed windows-mcp executable, and an interactive Windows desktop session.'
    filesystem = 'Inspect Config\access-map.json, verify every root exists, and verify Node.js/npm local MCP installation.'
    git = 'Verify Git, the approved repository path, and the managed mcp-server-git executable.'
    docker = 'Launch Docker Desktop, wait for docker info to succeed, and verify mcp-server-docker.'
    playwright = 'Verify Node.js, install the selected browser runtime, and keep an interactive desktop session available.'
    'microsoft-learn' = 'Verify proxy/TLS access to https://learn.microsoft.com/api/mcp without disabling certificate validation.'
    memory = 'Verify Node.js 24+ and write permission to MCP\Memory.'
}

foreach ($name in $Server) {
    $started = Get-Date
    $output = & $hermes.Source mcp test $name 2>&1 | ForEach-Object { $_.ToString() }
    $code = $LASTEXITCODE
    $status = switch ($code) {
        0 { 'PASS' }
        3 { 'WARNING' }
        default { 'FAIL' }
    }
    $results.Add([pscustomobject]@{
        server = $name
        status = $status
        exitCode = $code
        durationMs = [int]((Get-Date) - $started).TotalMilliseconds
        output = @($output)
        remediation = if ($status -eq 'PASS') { '' } elseif ($remediationByServer.ContainsKey($name)) { $remediationByServer[$name] } else { 'Review the saved Hermes MCP test output and generated command/url.' }
    })
    $color = if ($status -eq 'PASS') { 'Green' } elseif ($status -eq 'WARNING') { 'Yellow' } else { 'Red' }
    Write-Host ("{0,-20} {1}" -f $name, $status) -ForegroundColor $color
    if ($status -ne 'PASS') { Write-Host "  Remediation: $($results[$results.Count - 1].remediation)" -ForegroundColor DarkGray }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$jsonPath = Join-Path $logDirectory "mcp-validation-$stamp.json"
$results | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonPath -Encoding utf8
Write-Host "Detailed output: $jsonPath"

$failures = @($results | Where-Object status -eq 'FAIL').Count
$warnings = @($results | Where-Object status -eq 'WARNING').Count
if ($failures -gt 0 -or ($FailOnWarning -and $warnings -gt 0)) { exit 1 }
exit 0
