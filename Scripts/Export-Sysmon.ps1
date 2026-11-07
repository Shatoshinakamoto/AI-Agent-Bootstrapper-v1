#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1, 168)][int]$Hours = 24,
    [ValidateRange(1, 1000000)][int]$MaxEvents = 50000
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$outDir = Join-Path $root 'Logs\Sysmon'
$null = New-Item -ItemType Directory -Path $outDir -Force
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$csv = Join-Path $outDir "sysmon-$stamp.csv"
$json = Join-Path $outDir "sysmon-$stamp.json"
$filter = @{ LogName = 'Microsoft-Windows-Sysmon/Operational'; StartTime = (Get-Date).AddHours(-$Hours) }
$events = @(Get-WinEvent -FilterHashtable $filter -MaxEvents $MaxEvents -ErrorAction Stop)
$properties = @('TimeCreated', 'Id', 'LevelDisplayName', 'MachineName', 'ProviderName', 'RecordId', 'Message')
$rows = @($events | Select-Object -Property $properties)
$rows | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding utf8
ConvertTo-Json -InputObject @($rows) -Depth 4 | Set-Content -LiteralPath $json -Encoding utf8
Write-Host "Exported $($events.Count) Sysmon events:" -ForegroundColor Green
Write-Host "  $csv`n  $json"
