#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess)]
param([string]$ProcMonPath)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
if (-not $ProcMonPath) { $ProcMonPath = Find-SysinternalsExecutable -Name @('Procmon64.exe', 'Procmon.exe') }
if (-not $ProcMonPath) { throw 'ProcMon was not found.' }
if ($PSCmdlet.ShouldProcess('ProcMon', 'Terminate active capture cleanly')) {
    & $ProcMonPath /Terminate
    if ($LASTEXITCODE -notin @(0, $null)) { throw "ProcMon termination returned code $LASTEXITCODE" }
    Write-Host 'ProcMon capture stopped.' -ForegroundColor Green
}
