#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [ValidateRange(1, 168)][int]$SinceHours = 24,
    [ValidateRange(100, 1000000)][int]$Tail = 10000,
    [switch]$IncludeStopped,
    [switch]$IncludeInspect,
    [switch]$IncludeCompose
)

Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$docker = Get-Command docker -ErrorAction Stop | Select-Object -First 1
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$outDir = Join-Path $root "Logs\Docker\$stamp"
$null = New-Item -ItemType Directory -Path $outDir -Force

& $docker.Source version 2>&1 | Set-Content -LiteralPath (Join-Path $outDir 'docker-version.txt') -Encoding utf8
$infoOutput = @(& $docker.Source info 2>&1 | ForEach-Object { $_.ToString() })
$infoExitCode = $LASTEXITCODE
$infoOutput | Set-Content -LiteralPath (Join-Path $outDir 'docker-info.txt') -Encoding utf8
if ($infoExitCode -ne 0) { throw "Docker engine did not respond (exit $infoExitCode). Diagnostics were written to $outDir." }
& $docker.Source system df 2>&1 | Set-Content -LiteralPath (Join-Path $outDir 'docker-disk-usage.txt') -Encoding utf8
$psArgs = @('ps', '--no-trunc', '--format', '{{json .}}')
if ($IncludeStopped) { $psArgs += '-a' }
$containers = @(& $docker.Source @psArgs 2>$null | ForEach-Object { $_ | ConvertFrom-Json })
$containers | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $outDir 'containers.json') -Encoding utf8

foreach ($container in $containers) {
    $id = $container.ID
    $shortId = if ($id.Length -gt 12) { $id.Substring(0, 12) } else { $id }
    $safeName = "$(($container.Names -replace '[^A-Za-z0-9._-]', '_'))-$shortId"
    & $docker.Source logs --timestamps --since "${SinceHours}h" --tail $Tail $id 2>&1 |
        Set-Content -LiteralPath (Join-Path $outDir "$safeName.log") -Encoding utf8
    if ($IncludeInspect) {
        $raw = & $docker.Source inspect $id 2>$null | ConvertFrom-Json
        foreach ($item in @($raw)) {
            if ($item.Config) { $item.Config.Env = @('[REDACTED: environment omitted by AI-Agent Bootstrapper]') }
        }
        $raw | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $outDir "$safeName-inspect.json") -Encoding utf8
    }
}

if ($IncludeCompose) {
    & $docker.Source compose ls --format json 2>&1 | Set-Content -LiteralPath (Join-Path $outDir 'compose-projects.json') -Encoding utf8
}
Write-Warning 'Container logs can contain application secrets and personal data. Review before sharing.'
Write-Host "Docker diagnostics written to $outDir" -ForegroundColor Green
