#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1, 30)][int]$RetentionDays = 7
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
Assert-Administrator -Operation 'Registering the ProcMon at-logon task'
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$startScript = Join-Path $root 'Scripts\Start-ProcMon.ps1'
if (-not (Test-Path -LiteralPath $startScript)) { throw "Missing helper: $startScript" }
$taskName = 'AI-Agent ProcMon Capture'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$startScript`" -AIAgentRoot `"$root`" -RetentionDays $RetentionDays"
$action = New-ScheduledTaskAction -Execute $pwsh -Argument $arguments
$userId = if ($env:USERDOMAIN) { "$env:USERDOMAIN\$env:USERNAME" } else { $env:USERNAME }
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
$principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([timespan]::Zero)
if ($PSCmdlet.ShouldProcess($taskName, 'Register current-user elevated at-logon ProcMon capture task')) {
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description "Captures ProcMon traces for AI-Agent. Retention guidance: $RetentionDays days." -Force | Out-Null
    Write-Warning 'Continuous ProcMon traces can grow quickly and contain sensitive file/registry paths. Monitor Logs\ProcMon and delete expired captures.'
    Write-Host "Registered scheduled task '$taskName'." -ForegroundColor Green
}
