#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param([string]$CatalogPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'Config\software-catalog.json'))

Set-StrictMode -Version Latest
$repoRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repoRoot 'Modules\AIAgent.Common.psm1') -Force
. (Join-Path $repoRoot 'Discovery\Discover-Software.ps1')
. (Join-Path $repoRoot 'Install\Install-Software.ps1')
Write-Warning 'The Winget Wireshark package uses package-default Npcap choices. Use the signed interactive installer instead if capture permissions/options require review.'
if ($PSCmdlet.ShouldProcess('Wireshark and package-default Npcap options', 'Install or upgrade through Winget')) {
    $environment = Get-SoftwareEnvironment -CatalogPath $CatalogPath
    Install-MissingSoftware -CatalogPath $CatalogPath -Environment $environment -Include 'Wireshark' -Confirm:$false
}
