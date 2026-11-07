#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess)]
param([string]$CatalogPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'Config\software-catalog.json'))

Set-StrictMode -Version Latest
$repoRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repoRoot 'Modules\AIAgent.Common.psm1') -Force
. (Join-Path $repoRoot 'Discovery\Discover-Software.ps1')
. (Join-Path $repoRoot 'Install\Install-Software.ps1')
$environment = Get-SoftwareEnvironment -CatalogPath $CatalogPath
Install-MissingSoftware -CatalogPath $CatalogPath -Environment $environment -Include 'Sysinternals' -WhatIf:$WhatIfPreference
