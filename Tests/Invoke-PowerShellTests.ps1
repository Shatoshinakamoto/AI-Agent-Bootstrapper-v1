#requires -Version 7.2
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
    else { $script:failures.Add($Message); Write-Host "FAIL: $Message" -ForegroundColor Red }
}

# Use Microsoft's parser in addition to the platform-neutral tree-sitter CI test.
$powerShellPatterns = @('*.ps1', '*.psm1')
foreach ($file in @(Get-ChildItem -LiteralPath $root -Include $powerShellPatterns -File -Recurse)) {
    $tokens = $null
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    Assert-True ($errors.Count -eq 0) "PowerShell parser accepts $($file.FullName.Substring($root.Length + 1))"
    foreach ($error in $errors) { Write-Host "  $($error.Message) at $($error.Extent.StartLineNumber):$($error.Extent.StartColumnNumber)" }
}

Import-Module (Join-Path $root 'Modules\AIAgent.Common.psm1') -Force
. (Join-Path $root 'Discovery\Build-AccessMap.ps1')
. (Join-Path $root 'Discovery\Discover-Configurations.ps1')
. (Join-Path $root 'Discovery\Discover-Projects.ps1')
. (Join-Path $root 'Discovery\Discover-Software.ps1')
. (Join-Path $root 'MCP\Generate-HermesConfig.ps1')
. (Join-Path $root 'Workspace\Generate-SysmonConfig.ps1')

$temp = Join-Path ([IO.Path]::GetTempPath()) "ai-agent-tests-$([guid]::NewGuid().ToString('N'))"
$agent = Join-Path $temp 'AI-Agent'
$project = Join-Path $temp 'project'
$externalConfigDirectory = Join-Path $temp 'external-config'
$externalLogDirectory = Join-Path $temp 'external-logs'
$null = New-Item -ItemType Directory -Path $agent, $project, (Join-Path $project '.git'), $externalConfigDirectory, $externalLogDirectory -Force
Set-Content -LiteralPath (Join-Path $project 'package.json') -Value '{"name":"test-project"}' -Encoding utf8

try {
    Assert-True (Test-SafeAIAgentRoot -Path $agent) 'Temporary nested AI-Agent root is accepted'
    Assert-True (-not (Test-SafeAIAgentRoot -Path ([IO.Path]::GetPathRoot($agent)))) 'Drive root is rejected'

    $jsonPath = Join-Path $agent 'atomic.json'
    Save-JsonFile -InputObject ([ordered]@{ value = 42 }) -Path $jsonPath
    $readBack = Read-JsonFile -Path $jsonPath
    Assert-True ($readBack.value -eq 42) 'Atomic JSON round trip works'

    $emptyConfigurationList = [System.Collections.Generic.List[object]]::new()
    Add-ConfigurationCandidate -List $emptyConfigurationList -Product 'Test' -Path $project -Risk Low
    Assert-True ($emptyConfigurationList.Count -eq 1) 'Configuration discovery accepts an initially empty candidate list'
    $missingApplication = Find-ApplicationRecord -CatalogEntry ([pscustomobject]@{ registryPatterns = @('not-present') }) -RegistryRecords @()
    Assert-True ($null -eq $missingApplication) 'Software discovery accepts an empty uninstall registry result'

    if ($IsWindows) {
        function script:Get-ItemProperty {
            [CmdletBinding()]
            param([string]$Path)
            [pscustomobject]@{
                DisplayName = 'Sparse uninstall record'
                PSPath = "Registry::$Path"
            }
        }
        try {
            $sparseRecords = @(Get-InstalledApplicationRecords)
        } finally {
            Remove-Item Function:\Get-ItemProperty -ErrorAction SilentlyContinue
        }
        Assert-True ($sparseRecords.Count -eq 3) 'Sparse uninstall records are read without optional registry values'
        Assert-True (@($sparseRecords | Where-Object { $_.WindowsInstaller -eq $false -and $null -eq $_.DisplayVersion }).Count -eq 3) 'Missing uninstall values receive safe defaults under strict mode'

        $knownHermesCandidates = @(Get-KnownExecutableCandidates -SoftwareKey 'Hermes')
        Assert-True ($knownHermesCandidates.Count -gt 0) 'Known executable discovery reads the user profile without overwriting HOME'
        $defaultProjectRoots = @(Get-DefaultProjectScanRoots)
        Assert-True ($defaultProjectRoots -is [array]) 'Default project discovery reads the user profile without overwriting HOME'
    }

    $projects = @(Get-ProjectInventory -ProjectRoot @($project) -ScanRoot @() -MaxDepth 2)
    Assert-True ($projects.Count -eq 1) 'Explicit project discovery returns one project'
    Assert-True ($projects[0].isGitRepository) 'Project discovery recognizes Git repository'
    Assert-True ($projects[0].types -contains 'Node.js') 'Project discovery recognizes Node.js manifest'

    $environment = [ordered]@{
        software = [ordered]@{
            Node = [ordered]@{ commandPath = 'node.exe'; installed = $true }
            Npx = [ordered]@{ commandPath = 'npx.cmd'; installed = $true }
            Uvx = [ordered]@{ commandPath = 'uvx.exe'; installed = $true }
        }
    }
    $access = Build-McpAccessMap -AIAgentRoot $agent -ProjectRoots @($project) -Environment $environment
    Assert-True ($access.filesystemRoots -contains $agent) 'Access map includes AI-Agent workspace'
    Assert-True ($access.filesystemRoots -contains $project) 'Access map includes approved project'
    Assert-True (-not @($access.filesystemRoots | Where-Object { $_ -match '^[A-Za-z]:[\\/]?$' }).Count) 'Access map excludes whole drives by default'

    $configCandidate = [pscustomobject]@{ product = 'Example'; path = (Join-Path $externalConfigDirectory 'settings.json'); kind = 'File' }
    $logCandidate = [pscustomobject]@{ product = 'Example'; path = (Join-Path $externalLogDirectory 'example.log') }
    Set-Content -LiteralPath $configCandidate.path -Value '{}' -Encoding utf8
    Set-Content -LiteralPath $logCandidate.path -Value 'test' -Encoding utf8
    $candidateMap = Build-McpAccessMap -AIAgentRoot $agent -Environment $environment -ConfigurationLocations @($configCandidate) -ExistingLogLocations @($logCandidate)
    $configEntry = $candidateMap.entries | Where-Object category -eq 'Configuration' | Select-Object -First 1
    $logEntry = $candidateMap.entries | Where-Object category -eq 'ExistingLog' | Select-Object -First 1
    Assert-True ($configEntry -and -not $configEntry.approved) 'Discovered sensitive configuration is recorded but denied by default'
    Assert-True ($logEntry -and -not $logEntry.approved) 'Discovered existing log is recorded but denied by default'
    Assert-True (-not ($candidateMap.filesystemRoots -contains $externalConfigDirectory)) 'Denied configuration root is not passed to Filesystem MCP'
    Assert-True (-not ($candidateMap.filesystemRoots -contains $externalLogDirectory)) 'Denied log root is not passed to Filesystem MCP'

    # Create representative managed entrypoints so YAML coverage exercises the same
    # provider-derived absolute paths used by an installed Windows workstation.
    $mcpCatalogPath = Join-Path $root 'Config\mcp-packages.json'
    $mcpCatalog = Read-JsonFile -Path $mcpCatalogPath
    $executableExtension = if ($IsWindows) { '.exe' } else { '' }
    $nodeCommandPath = Join-Path $agent "Runtime\node$executableExtension"
    $null = New-Item -ItemType Directory -Path (Split-Path $nodeCommandPath -Parent) -Force
    $null = New-Item -ItemType File -Path $nodeCommandPath -Force
    $environment.software.Node.commandPath = $nodeCommandPath
    foreach ($name in 'windows', 'git', 'docker') {
        $executablePath = Join-Path $agent "MCP\bin\$($mcpCatalog.packages.$name.executable)$executableExtension"
        $null = New-Item -ItemType Directory -Path (Split-Path $executablePath -Parent) -Force
        $null = New-Item -ItemType File -Path $executablePath -Force
    }
    foreach ($name in 'filesystem', 'playwright', 'memory') {
        $entrypoint = $mcpCatalog.packages.$name.entrypoint -replace '/', [IO.Path]::DirectorySeparatorChar
        $entrypointPath = Join-Path (Join-Path $agent 'MCP\Packages\npm\node_modules') $entrypoint
        $null = New-Item -ItemType Directory -Path (Split-Path $entrypointPath -Parent) -Force
        $null = New-Item -ItemType File -Path $entrypointPath -Force
    }

    $generated = New-HermesMcpConfig -AIAgentRoot $agent -PackageCatalogPath $mcpCatalogPath -AccessMap $access -Environment $environment -ProjectRoots @($project)
    Assert-True (Test-Path -LiteralPath $generated.jsonPath) 'Hermes JSON merge fragment is generated'
    Assert-True (Test-Path -LiteralPath $generated.yamlPath) 'Hermes review YAML is generated'
    $config = Read-JsonFile -Path $generated.jsonPath
    $launchModes = Read-JsonFile -Path (Join-Path $agent 'Config\mcp-launch-modes.json')
    foreach ($name in 'windows', 'git', 'docker') {
        Assert-True ($launchModes.$name -eq 'local-uv-tool') "$name test launch uses a managed local executable path"
    }
    foreach ($name in 'filesystem', 'playwright', 'memory') {
        Assert-True ($launchModes.$name -eq 'local-npm') "$name test launch uses a managed local npm entrypoint path"
    }
    $serverNames = @($config.mcp_servers.PSObject.Properties.Name)
    foreach ($name in 'windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory') {
        Assert-True ($serverNames -contains $name) "Generated config includes $name MCP"
        Assert-True ($config.mcp_servers.$name.trust -eq 'untrusted') "$name MCP is untrusted by default"
    }
    Assert-True ($config.mcp_servers.filesystem.args -contains $agent) 'Filesystem MCP receives workspace root'
    Assert-True ($config.mcp_servers.filesystem.args -contains $project) 'Filesystem MCP receives approved project root'
    Assert-True ($config.mcp_servers.playwright.args -contains '--isolated') 'Playwright uses isolated browser context'
    Assert-True (-not ($config.mcp_servers.playwright.args -contains '--allow-unrestricted-file-access')) 'Playwright unrestricted file access is disabled'

    $yamlText = Get-Content -LiteralPath $generated.yamlPath -Raw
    Assert-True ($yamlText -notmatch '(?m)^\s+Length\s*:') 'Hermes YAML never serializes a path string as a Length mapping'
    $yamlLaunches = @{}
    $insideMcpServers = $false
    $currentServer = $null
    $currentProperty = $null
    foreach ($line in ($yamlText -split "`r?`n")) {
        if ($line -eq 'mcp_servers:') {
            $insideMcpServers = $true
            continue
        }
        if (-not $insideMcpServers) { continue }
        if ($line -match '^  ([A-Za-z0-9_-]+):$') {
            $currentServer = $Matches[1]
            $currentProperty = $null
            $yamlLaunches[$currentServer] = [ordered]@{ command = $null; args = @() }
            continue
        }
        if (-not $currentServer) { continue }
        if ($line -match '^    command: (.+)$') {
            $scalar = $Matches[1].Trim()
            if ($scalar.Length -ge 2 -and $scalar[0] -eq "'" -and $scalar[$scalar.Length - 1] -eq "'") {
                $scalar = $scalar.Substring(1, $scalar.Length - 2) -replace "''", "'"
            }
            $yamlLaunches[$currentServer].command = $scalar
            $currentProperty = 'command'
            continue
        }
        if ($line -eq '    args:') {
            $currentProperty = 'args'
            continue
        }
        if ($currentProperty -eq 'args' -and $line -match '^      - (.+)$') {
            $scalar = $Matches[1].Trim()
            if ($scalar.Length -ge 2 -and $scalar[0] -eq "'" -and $scalar[$scalar.Length - 1] -eq "'") {
                $scalar = $scalar.Substring(1, $scalar.Length - 2) -replace "''", "'"
            }
            $yamlLaunches[$currentServer].args += $scalar
            continue
        }
        if ($line -match '^    [A-Za-z0-9_-]+:') { $currentProperty = $null }
    }
    foreach ($name in 'windows', 'filesystem', 'git', 'docker', 'playwright', 'memory') {
        $jsonServer = $config.mcp_servers.$name
        Assert-True ($yamlLaunches.ContainsKey($name)) "Hermes YAML includes the $name stdio MCP"
        Assert-True ($yamlLaunches[$name].command -ceq [string]$jsonServer.command) "Hermes YAML preserves the exact $name command from JSON"
        $jsonArgs = ConvertTo-Json -InputObject @($jsonServer.args) -Compress
        $yamlArgs = ConvertTo-Json -InputObject @($yamlLaunches[$name].args) -Compress
        Assert-True ($yamlArgs -ceq $jsonArgs) "Hermes YAML preserves the ordered $name arguments from JSON"
        Assert-True ($jsonServer.lazy -eq $true) "$name stdio MCP is lazy and Hermes-managed"
    }
    Assert-True ($null -eq $config.mcp_servers.'microsoft-learn'.PSObject.Properties['lazy']) 'Remote Microsoft Learn MCP is not given a stdio lazy flag'

    $sysmon = New-SysmonConfiguration -AIAgentRoot $agent -RepositoryRoot $root
    $sysmonText = Get-Content -LiteralPath $sysmon -Raw
    Assert-True (-not $sysmonText.Contains('{{AI_AGENT_ROOT}}')) 'Sysmon root placeholder is replaced'
    Assert-True ($sysmonText.Contains($agent)) 'Sysmon policy targets selected AI-Agent root'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`nPowerShell tests: PASS=$passes FAIL=$($failures.Count)"
if ($failures.Count) {
    $failures | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
    exit 1
}
exit 0
