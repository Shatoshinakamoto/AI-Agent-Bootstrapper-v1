#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [switch]$FailOnWarning
)

Set-StrictMode -Version Latest
$repoOrWorkspaceRoot = Split-Path $PSScriptRoot -Parent
if (-not $AIAgentRoot) { $AIAgentRoot = $repoOrWorkspaceRoot }
$common = Join-Path $repoOrWorkspaceRoot 'Modules\AIAgent.Common.psm1'
$validationScript = Join-Path $repoOrWorkspaceRoot 'Validation\Invoke-Validation.ps1'
$discoveryScript = Join-Path $repoOrWorkspaceRoot 'Discovery\Discover-Software.ps1'
$configurationDiscoveryScript = Join-Path $repoOrWorkspaceRoot 'Discovery\Discover-Configurations.ps1'
$logDiscoveryScript = Join-Path $repoOrWorkspaceRoot 'Discovery\Discover-Logs.ps1'
$catalog = Join-Path $AIAgentRoot 'Config\software-catalog.json'

if (-not (Test-Path -LiteralPath $common)) {
    throw 'Run this helper from the source repository, or use the validation result generated during bootstrap. Runtime validation modules were not copied.'
}
Import-Module $common -Force
. $validationScript
. $discoveryScript
. $configurationDiscoveryScript
. $logDiscoveryScript
$environment = Get-SoftwareEnvironment -CatalogPath $catalog -AIAgentRoot $AIAgentRoot
$configurations = @(Get-ConfigurationLocations)
$environment['configurations'] = $configurations
$environment['existingLogs'] = @(Get-ExistingLogLocations -ConfigurationLocations $configurations)
$results = Invoke-AIAgentValidation -AIAgentRoot $AIAgentRoot -Environment $environment
Show-ValidationResults -Results $results
$results | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $AIAgentRoot 'Logs\Validation\validation-latest.json') -Encoding utf8
$fail = @($results | Where-Object status -eq FAIL).Count
$warning = @($results | Where-Object status -eq WARNING).Count
if ($fail -or ($FailOnWarning -and $warning)) { exit 1 }
exit 0
