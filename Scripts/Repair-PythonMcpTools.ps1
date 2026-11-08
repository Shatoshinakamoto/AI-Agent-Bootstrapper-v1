#requires -Version 7.2
<#
.SYNOPSIS
    Clean-reinstalls and verifies the three managed Python MCP tools.
.DESCRIPTION
    Repairs only the uv tool environments and their managed executable shims.
    It does not merge or overwrite any Hermes, Claude, or other client config.
    Fully exit MCP clients before running so Windows does not retain files from
    an environment while uv replaces it.
.EXAMPLE
    .\Scripts\Repair-PythonMcpTools.ps1 -AIAgentRoot D:\AI-Agent
#>
[CmdletBinding(SupportsShouldProcess)]
param([string]$AIAgentRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$sourceRoot = Split-Path $PSScriptRoot -Parent
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
$common = Join-Path $sourceRoot 'Modules\AIAgent.Common.psm1'
$installer = Join-Path $sourceRoot 'MCP\Install-MCPs.ps1'
$catalogPath = Join-Path $sourceRoot 'Config\mcp-packages.json'
foreach ($required in $common, $installer, $catalogPath) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required repair component is missing: $required. Rerun the updated bootstrapper to refresh managed helpers."
    }
}
if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "AI-Agent root does not exist: $root" }

Import-Module $common -Force
. $installer
$catalog = Read-JsonFile -Path $catalogPath
if (-not $catalog) { throw "MCP package catalog is invalid: $catalogPath" }

Write-Warning 'Fully exit Claude Desktop, Hermes Desktop, and other clients using these MCP tools before repair. This helper never stops client-owned processes automatically.'
Write-Host "Repair target: $root" -ForegroundColor Cyan
Write-Host 'Client configuration files will not be read, merged, or overwritten.' -ForegroundColor DarkGray

$uvResult = Install-UvMcpPackages -AIAgentRoot $root -PackageCatalog $catalog -WhatIf:$WhatIfPreference
$manifestPath = Join-Path $root 'Config\mcp-installation.json'
$existingManifest = Read-JsonFile -Path $manifestPath
$npmState = if ($existingManifest -and $existingManifest.PSObject.Properties['npm']) {
    $existingManifest.npm
} else {
    [ordered]@{ success = $false; mode = 'unknown'; path = $null }
}
$manifest = [ordered]@{
    schemaVersion = 2
    installedAt = (Get-Date).ToUniversalTime().ToString('o')
    catalogUpdated = $catalog.updated
    npm = $npmState
    uv = $uvResult
}
if (-not $WhatIfPreference -and $PSCmdlet.ShouldProcess($manifestPath, 'Record verified Python MCP repair result')) {
    Save-JsonFile -InputObject $manifest -Path $manifestPath -Depth 40
}

$uvResult.packages | Select-Object -Property @('name', 'package', 'python', 'success', 'reason') | Format-Table -AutoSize
if ($WhatIfPreference) {
    Write-Host 'WhatIf completed; no tool environment or manifest was changed.' -ForegroundColor Yellow
    return
}
if (-not $uvResult.success) {
    $failed = @($uvResult.packages | Where-Object { -not $_.success } | ForEach-Object { "$($_.name): $($_.reason)" })
    if (-not $failed.Count) { $failed = @("uv: installation mode is $($uvResult.mode)") }
    throw "One or more Python MCP tools remain unhealthy after clean reinstall. $($failed -join '; ') Review $manifestPath and the command output above."
}

Write-Host 'Python MCP tools were clean-reinstalled and passed dependency, wheel-file, startup-import, and executable checks.' -ForegroundColor Green
Write-Host 'Restart the desired client and test Windows, Git, and Docker one at a time.'
