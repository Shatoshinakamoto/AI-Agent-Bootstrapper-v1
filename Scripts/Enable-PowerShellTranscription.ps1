#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot,
    [switch]$IncludeInvocationHeader
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$profilePath = $PROFILE.CurrentUserAllHosts
$profileDirectory = Split-Path -Parent $profilePath
$null = New-Item -ItemType Directory -Path $profileDirectory -Force
$begin = '# BEGIN AI-AGENT TRANSCRIPTION'
$end = '# END AI-AGENT TRANSCRIPTION'
$existing = if (Test-Path -LiteralPath $profilePath) { Get-Content -LiteralPath $profilePath -Raw } else { '' }
if ($existing -match [regex]::Escape($begin)) {
    Write-Host "PowerShell transcription hook already exists in $profilePath" -ForegroundColor Green
    return
}
$escapedRoot = $root.Replace("'", "''")
$header = if ($IncludeInvocationHeader) { ' -IncludeInvocationHeader' } else { '' }
$snippet = @"
$begin
try {
    if (-not [string]::IsNullOrWhiteSpace(`$Host.Name) -and `$Host.Name -notmatch 'ServerRemoteHost') {
        `$aiTranscriptDirectory = Join-Path '$escapedRoot' 'Logs\PowerShell'
        `$null = New-Item -ItemType Directory -Path `$aiTranscriptDirectory -Force
        `$aiTranscriptPath = Join-Path `$aiTranscriptDirectory ("PowerShell-{0}-{1}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), `$PID)
        Start-Transcript -Path `$aiTranscriptPath -Append$header -ErrorAction SilentlyContinue | Out-Null
    }
} catch { Write-Verbose "AI-Agent transcript could not start: `$_" }
$end
"@
Write-Warning 'Transcripts may capture commands, output, and secrets. Protect the Logs folder and review retention before enabling.'
if ($PSCmdlet.ShouldProcess($profilePath, 'Back up profile and enable per-session PowerShell transcripts')) {
    if (Test-Path -LiteralPath $profilePath) {
        $backup = "$profilePath.ai-agent-$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
        Copy-Item -LiteralPath $profilePath -Destination $backup
        Write-Host "Profile backup: $backup"
    }
    Add-Content -LiteralPath $profilePath -Value "`n$snippet" -Encoding utf8
    Write-Host "Transcription hook added to $profilePath. It applies to new PowerShell sessions." -ForegroundColor Green
}
