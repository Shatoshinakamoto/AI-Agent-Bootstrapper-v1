#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [string]$SysmonPath,
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
Assert-Administrator -Operation 'Installing the Sysmon service and driver'
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
if (-not $SysmonPath) { $SysmonPath = Find-SysinternalsExecutable -Name @('Sysmon64.exe', 'Sysmon.exe') }
if (-not $SysmonPath) { throw 'Sysmon was not found. Install Microsoft Sysinternals Suite first.' }
if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'Config\sysmonconfig.xml' }
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { throw "Sysmon config not found: $ConfigPath" }
Write-Warning 'Sysmon is persistent system monitoring. Review the XML, retention, privacy, and performance impact before approving.'
$existingService = Get-Service -Name @('Sysmon', 'Sysmon64') -ErrorAction SilentlyContinue | Select-Object -First 1
$operation = if ($existingService) { 'Update existing Sysmon configuration' } else { 'Install Sysmon service and driver' }
if ($PSCmdlet.ShouldProcess('Sysmon service and driver', "$operation using $ConfigPath")) {
    if ($existingService) { & $SysmonPath -c $ConfigPath } else { & $SysmonPath -accepteula -i $ConfigPath }
    if ($LASTEXITCODE -ne 0) { throw "Sysmon operation failed with exit code $LASTEXITCODE" }
    Write-Host "$operation completed. Events are in Microsoft-Windows-Sysmon/Operational." -ForegroundColor Green
    Write-Host "Export snapshots with $root\Scripts\Export-Sysmon.ps1" -ForegroundColor Cyan
}
