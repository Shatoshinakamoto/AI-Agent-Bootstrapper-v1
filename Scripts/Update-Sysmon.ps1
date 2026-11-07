#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [string]$SysmonPath,
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
Assert-Administrator -Operation 'Updating Sysmon configuration'
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
if (-not $SysmonPath) { $SysmonPath = Find-SysinternalsExecutable -Name @('Sysmon64.exe', 'Sysmon.exe') }
if (-not $SysmonPath) { throw 'Sysmon was not found.' }
if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'Config\sysmonconfig.xml' }
if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { throw "Sysmon config not found: $ConfigPath" }
if ($PSCmdlet.ShouldProcess('Sysmon', "Apply configuration $ConfigPath")) {
    & $SysmonPath -c $ConfigPath
    if ($LASTEXITCODE -ne 0) { throw "Sysmon update failed with exit code $LASTEXITCODE" }
    Write-Host 'Sysmon configuration updated.' -ForegroundColor Green
}
