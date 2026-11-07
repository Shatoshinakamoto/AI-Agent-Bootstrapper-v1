#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$AIAgentRoot = (Split-Path $PSScriptRoot -Parent),
    [string]$HermesConfigPath,
    [string]$FragmentPath,
    [switch]$PreserveExistingManagedServers,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$fragment = if ($FragmentPath) {
    [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($FragmentPath))
} else {
    Join-Path $AIAgentRoot 'Config\hermes-mcp.json'
}
$helper = Join-Path $PSScriptRoot 'merge_hermes_config.py'
$packageCatalog = Get-Content -LiteralPath (Join-Path $AIAgentRoot 'Config\mcp-packages.json') -Raw | ConvertFrom-Json
$pyYamlVersion = $packageCatalog.packages.yaml.version

if (-not (Test-Path -LiteralPath $fragment -PathType Leaf)) { throw "Generated MCP fragment not found: $fragment" }
if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) { throw "Merge helper not found: $helper" }

function Resolve-HermesTarget {
    param([string]$Requested)
    if ($Requested) { return [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($Requested)) }
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($env:HERMES_HOME) { $candidates.Add((Join-Path $env:HERMES_HOME 'config.yaml')) }
    if ($env:LOCALAPPDATA) { $candidates.Add((Join-Path $env:LOCALAPPDATA 'hermes\config.yaml')) }
    $candidates.Add((Join-Path $userProfilePath '.hermes\config.yaml'))
    $existing = @($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -Unique)
    if ($existing.Count -eq 1) { return $existing[0] }
    if ($existing.Count -gt 1) { throw "Multiple Hermes configs found. Re-run with -HermesConfigPath: $($existing -join ', ')" }
    if ($env:HERMES_HOME) { return Join-Path $env:HERMES_HOME 'config.yaml' }
    if ($env:LOCALAPPDATA) { return Join-Path $env:LOCALAPPDATA 'hermes\config.yaml' }
    return Join-Path $userProfilePath '.hermes\config.yaml'
}

$target = Resolve-HermesTarget -Requested $HermesConfigPath
Write-Warning "A changed merge backs up the complete Hermes config under $AIAgentRoot\Backups\Hermes. Existing config may contain secrets; verify that directory's NTFS ACL before proceeding."
$uv = Get-Command uv -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $uv) { throw 'uv is required for the safe YAML merge helper. Install Astral uv or merge Config\hermes-mcp.yaml manually.' }

$arguments = @(
    'run', '--quiet', '--no-project', '--with', "PyYAML==$pyYamlVersion", 'python', $helper,
    '--target', $target, '--fragment', $fragment, '--backup-dir', (Join-Path $AIAgentRoot 'Backups\Hermes')
)
if (-not $PreserveExistingManagedServers) { $arguments += '--replace-managed-servers' }
if ($DryRun -or $WhatIfPreference) { $arguments += '--dry-run' }

if ($PSCmdlet.ShouldProcess($target, 'Back up and merge generated MCP entries into Hermes config')) {
    & $uv.Source @arguments
    if ($LASTEXITCODE -ne 0) { throw "Hermes config merge failed with exit code $LASTEXITCODE" }
    Write-Host "Hermes MCP configuration merged into $target" -ForegroundColor Green
    Write-Host 'Restart Hermes Desktop or run /reload-mcp in an active session.' -ForegroundColor Cyan
} elseif ($WhatIfPreference) {
    & $uv.Source @arguments
    if ($LASTEXITCODE -ne 0) { throw "Hermes config dry-run failed with exit code $LASTEXITCODE" }
}
