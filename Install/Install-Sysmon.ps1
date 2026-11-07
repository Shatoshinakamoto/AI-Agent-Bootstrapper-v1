#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$AIAgentRoot,
    [string]$SysmonPath,
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
$helper = Join-Path (Split-Path $PSScriptRoot -Parent) 'Scripts\Install-Sysmon.ps1'
& $helper -AIAgentRoot $AIAgentRoot -SysmonPath $SysmonPath -ConfigPath $ConfigPath -WhatIf:$WhatIfPreference -Confirm:$false
