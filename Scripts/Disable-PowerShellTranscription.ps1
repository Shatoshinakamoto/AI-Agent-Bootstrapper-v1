#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param()

Set-StrictMode -Version Latest
$profilePath = $PROFILE.CurrentUserAllHosts
if (-not (Test-Path -LiteralPath $profilePath)) { Write-Host 'PowerShell profile does not exist; nothing to remove.'; return }
$content = Get-Content -LiteralPath $profilePath -Raw
$pattern = '(?ms)^# BEGIN AI-AGENT TRANSCRIPTION\r?\n.*?^# END AI-AGENT TRANSCRIPTION\r?\n?'
if ($content -notmatch $pattern) { Write-Host 'AI-Agent transcription hook is not present.'; return }
if ($PSCmdlet.ShouldProcess($profilePath, 'Remove AI-Agent transcription hook')) {
    $backup = "$profilePath.ai-agent-$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
    Copy-Item -LiteralPath $profilePath -Destination $backup
    $updated = [regex]::Replace($content, $pattern, '')
    Set-Content -LiteralPath $profilePath -Value $updated -Encoding utf8
    Write-Host "Transcription hook removed. Backup: $backup" -ForegroundColor Green
}
