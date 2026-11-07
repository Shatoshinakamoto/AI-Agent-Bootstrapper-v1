#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$AIAgentRoot,
    [string]$ProcMonPath,
    [string]$OutputPath,
    [string]$FilterFile,
    [ValidateRange(1, 365)][int]$RetentionDays = 7
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
if (-not $ProcMonPath) { $ProcMonPath = Find-SysinternalsExecutable -Name @('Procmon64.exe', 'Procmon.exe') }
if (-not $ProcMonPath) { throw 'ProcMon was not found. Install Microsoft Sysinternals Suite, then rerun this script.' }
if (Get-Process -Name @('Procmon', 'Procmon64') -ErrorAction SilentlyContinue) { throw 'ProcMon is already running. Stop the existing capture before starting another.' }
if (-not $OutputPath) { $OutputPath = Join-Path $root ("Logs\ProcMon\procmon-{0}.pml" -f (Get-Date -Format 'yyyyMMdd-HHmmss')) }
$outputDirectory = Split-Path -Parent $OutputPath
$null = New-Item -ItemType Directory -Path $outputDirectory -Force
$retentionCutoff = (Get-Date).ToUniversalTime().AddDays(-$RetentionDays)
Get-ChildItem -LiteralPath $outputDirectory -Filter '*.pml' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTimeUtc -lt $retentionCutoff } |
    Remove-Item -Force -ErrorAction SilentlyContinue
$procMonArguments = @('/AcceptEula', '/Quiet', '/Minimized', '/BackingFile', $OutputPath)
if ($FilterFile) {
    if (-not (Test-Path -LiteralPath $FilterFile -PathType Leaf)) { throw "ProcMon filter not found: $FilterFile" }
    $procMonArguments += @('/LoadConfig', $FilterFile)
}
if ($PSCmdlet.ShouldProcess($OutputPath, 'Start ProcMon capture')) {
    & $ProcMonPath @procMonArguments
    if ($LASTEXITCODE -notin @(0, $null)) { throw "ProcMon exited with code $LASTEXITCODE" }
    Write-Host "ProcMon is capturing to $OutputPath" -ForegroundColor Green
    Write-Host "Stop with: $root\Scripts\Stop-ProcMon.ps1" -ForegroundColor Cyan
}
