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
. (Join-Path $root 'MCP\Install-MCPs.ps1')
. (Join-Path $root 'MCP\Generate-ClientConfigs.ps1')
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

    $softwareInstallDir = Join-Path $temp 'software-install-root'
    $null = New-Item -ItemType Directory -Path $softwareInstallDir -Force
    $psObjectEnvironment = [pscustomobject]@{
        software = [pscustomobject]@{
            Node = [pscustomobject]@{ commandPath = 'node.exe'; installed = $true }
            ToolWithRoot = [pscustomobject]@{ commandPath = 'tool.exe'; installed = $true; installLocation = $softwareInstallDir }
        }
    }
    $psObjectAccess = Build-McpAccessMap -AIAgentRoot $agent -Environment $psObjectEnvironment
    $softwareEntry = $psObjectAccess.entries | Where-Object category -eq 'Software' | Select-Object -First 1
    Assert-True ($null -ne $softwareEntry -and -not $softwareEntry.approved) 'PSObject software entries without or with installLocation work under strict mode and stay denied by default'
    Assert-True (-not ($psObjectAccess.filesystemRoots -contains $softwareInstallDir)) 'Denied detected software root is not passed to Filesystem MCP'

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

    # Exercise the integrity gate without installing packages. The command mock
    # models the two independent checks: uv dependency metadata and isolated
    # startup imports through the tool's own interpreter.
    $probeToolDirectory = Join-Path $agent 'probe\uv-tools'
    $probeBinDirectory = Join-Path $agent 'probe\bin'
    $probeEnvironment = Join-Path $probeToolDirectory (ConvertTo-UvToolEnvironmentName -PackageName $mcpCatalog.packages.git.package)
    $probePython = if ($IsWindows) { Join-Path $probeEnvironment 'Scripts\python.exe' } else { Join-Path $probeEnvironment 'bin\python' }
    $probeExecutable = Join-Path $probeBinDirectory "$($mcpCatalog.packages.git.executable)$executableExtension"
    $null = New-Item -ItemType Directory -Path (Split-Path $probePython -Parent), $probeBinDirectory -Force
    $null = New-Item -ItemType File -Path $probePython, $probeExecutable -Force
    $script:mockDependencySuccess = $false
    $script:mockStartupSuccess = $true
    $script:mockExecutableSuccess = $true
    function script:Invoke-LoggedCommand {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)][string]$FilePath,
            [string[]]$ArgumentList = @(),
            [string]$WorkingDirectory,
            [int[]]$AllowedExitCode = @(0),
            [switch]$IgnoreFailure,
            [switch]$Quiet
        )
        $isDependencyCheck = $ArgumentList -contains 'pip'
        $success = if ($isDependencyCheck) { $script:mockDependencySuccess } else { $script:mockStartupSuccess }
        $mockOutput = if ($success) { 'ok' } else { 'simulated failure' }
        [pscustomobject]@{ Success = $success; ExitCode = if ($success) { 0 } else { 1 }; Output = @($mockOutput) }
    }
    $mockExecutableProbe = {
        param([string]$ExecutablePath, [string]$ToolDirectory, [string]$EntrypointModule)
        $success = $script:mockExecutableSuccess
        $mockOutput = if ($success) { 'ok' } else { 'simulated executable failure' }
        [pscustomobject]@{ Success = $success; ExitCode = if ($success) { 0 } else { 1 }; Output = @($mockOutput) }
    }
    try {
        $missingDependencyProbe = Test-UvMcpTool -UvPath 'uv' -ToolDirectory $probeToolDirectory -BinDirectory $probeBinDirectory -Name git -Package $mcpCatalog.packages.git -ExecutableProbe $mockExecutableProbe
        Assert-True (-not $missingDependencyProbe.success -and -not $missingDependencyProbe.dependencyCheck.success) 'Python MCP verification rejects a missing transitive dependency'

        $script:mockDependencySuccess = $true
        $script:mockStartupSuccess = $false
        $failedStartupProbe = Test-UvMcpTool -UvPath 'uv' -ToolDirectory $probeToolDirectory -BinDirectory $probeBinDirectory -Name git -Package $mcpCatalog.packages.git -ExecutableProbe $mockExecutableProbe
        Assert-True (-not $failedStartupProbe.success -and -not $failedStartupProbe.startupCheck.success) 'Python MCP verification rejects a failed isolated startup import'

        $script:mockStartupSuccess = $true
        $script:mockExecutableSuccess = $false
        $failedExecutableProbe = Test-UvMcpTool -UvPath 'uv' -ToolDirectory $probeToolDirectory -BinDirectory $probeBinDirectory -Name git -Package $mcpCatalog.packages.git -ExecutableProbe $mockExecutableProbe
        Assert-True (-not $failedExecutableProbe.success -and -not $failedExecutableProbe.executableCheck.success) 'Python MCP verification rejects a failed managed executable smoke test'

        $script:mockExecutableSuccess = $true
        $healthyProbe = Test-UvMcpTool -UvPath 'uv' -ToolDirectory $probeToolDirectory -BinDirectory $probeBinDirectory -Name git -Package $mcpCatalog.packages.git -ExecutableProbe $mockExecutableProbe
        Assert-True ($healthyProbe.success) 'Python MCP verification accepts only when dependency and startup checks pass'
    } finally {
        Remove-Item Function:\Invoke-LoggedCommand -ErrorAction SilentlyContinue
        Import-Module (Join-Path $root 'Modules\AIAgent.Common.psm1') -Force
    }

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

    $installationManifestPath = Join-Path $agent 'Config\mcp-installation.json'
    $gitSpec = "$($mcpCatalog.packages.git.package)==$($mcpCatalog.packages.git.version)"
    Save-JsonFile -Path $installationManifestPath -InputObject ([ordered]@{
        schemaVersion = 2
        uv = [ordered]@{ packages = @([ordered]@{ name = 'git'; package = $gitSpec; python = $mcpCatalog.packages.git.toolPython; success = $false; verification = [ordered]@{ success = $false } }) }
    })
    $rejectedGitLaunch = New-PythonMcpLaunch -AIAgentRoot $agent -Package $mcpCatalog.packages.git -Name git -Environment $environment
    Assert-True ($rejectedGitLaunch.launchMode -eq 'uvx-fallback') 'Config generation rejects an executable whose schema-v2 integrity verification failed'
    Save-JsonFile -Path $installationManifestPath -InputObject ([ordered]@{
        schemaVersion = 2
        uv = [ordered]@{ packages = @([ordered]@{ name = 'git'; package = $gitSpec; python = $mcpCatalog.packages.git.toolPython; success = $true; verification = [ordered]@{ success = $true } }) }
    })
    $verifiedGitLaunch = New-PythonMcpLaunch -AIAgentRoot $agent -Package $mcpCatalog.packages.git -Name git -Environment $environment
    $expectedGitExecutable = Join-Path $agent "MCP\bin\$($mcpCatalog.packages.git.executable)$executableExtension"
    Assert-True ($verifiedGitLaunch.launchMode -eq 'local-uv-tool' -and $verifiedGitLaunch.command -ceq $expectedGitExecutable) 'Config generation preserves the canonical executable after schema-v2 integrity verification passes'
    $healthyPythonRecords = @('windows', 'git', 'docker') | ForEach-Object {
        $package = $mcpCatalog.packages.$_
        [ordered]@{
            name = $_
            package = "$($package.package)==$($package.version)"
            python = $package.toolPython
            success = $true
            verification = [ordered]@{ success = $true }
        }
    }
    Save-JsonFile -Path $installationManifestPath -InputObject ([ordered]@{
        schemaVersion = 2
        uv = [ordered]@{ packages = $healthyPythonRecords }
    })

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

    $jsonClientSpecs = @(
        [pscustomobject]@{ name = 'Claude Code'; file = 'claude-code-mcp.json'; root = 'mcpServers'; remote = 'url' },
        [pscustomobject]@{ name = 'GitHub Copilot'; file = 'copilot-mcp.json'; root = 'mcpServers'; remote = 'url' },
        [pscustomobject]@{ name = 'Cursor'; file = 'cursor-mcp.json'; root = 'mcpServers'; remote = 'url' },
        [pscustomobject]@{ name = 'Windsurf'; file = 'windsurf-mcp.json'; root = 'mcpServers'; remote = 'url' },
        [pscustomobject]@{ name = 'VS Code'; file = 'vscode-mcp.json'; root = 'servers'; remote = 'url' },
        [pscustomobject]@{ name = 'Gemini CLI'; file = 'gemini-mcp.json'; root = 'mcpServers'; remote = 'httpUrl' }
    )
    foreach ($spec in $jsonClientSpecs) {
        $clientPath = Join-Path $agent "Config\$($spec.file)"
        Assert-True (Test-Path -LiteralPath $clientPath -PathType Leaf) "$($spec.name) MCP fragment is generated"
        $clientConfig = Read-JsonFile -Path $clientPath
        $clientServers = $clientConfig.PSObject.Properties[$spec.root].Value
        foreach ($name in 'windows', 'filesystem', 'git', 'docker', 'playwright', 'memory') {
            $expectedServer = $config.mcp_servers.$name
            $actualServer = $clientServers.PSObject.Properties[$name].Value
            Assert-True ($actualServer.command -ceq $expectedServer.command) "$($spec.name) preserves the exact $name command"
            $expectedArgs = ConvertTo-Json -InputObject @($expectedServer.args) -Compress
            $actualArgs = ConvertTo-Json -InputObject @($actualServer.args) -Compress
            Assert-True ($actualArgs -ceq $expectedArgs) "$($spec.name) preserves the ordered $name arguments"
        }
        $remoteServer = $clientServers.PSObject.Properties['microsoft-learn'].Value
        Assert-True ($remoteServer.PSObject.Properties[$spec.remote].Value -eq $config.mcp_servers.'microsoft-learn'.url) "$($spec.name) maps the Microsoft Learn HTTP endpoint"
    }

    $claudeDesktopPath = Join-Path $agent 'Config\claude-mcp.json'
    Assert-True (Test-Path -LiteralPath $claudeDesktopPath -PathType Leaf) 'Claude Desktop MCP fragment is generated'
    $claudeDesktopConfig = Read-JsonFile -Path $claudeDesktopPath
    foreach ($name in 'windows', 'filesystem', 'git', 'docker', 'playwright', 'memory') {
        $expectedServer = $config.mcp_servers.$name
        $actualServer = $claudeDesktopConfig.mcpServers.PSObject.Properties[$name].Value
        Assert-True ($actualServer.command -ceq $expectedServer.command) "Claude Desktop preserves the exact $name command"
        $expectedArgs = ConvertTo-Json -InputObject @($expectedServer.args) -Compress
        $actualArgs = ConvertTo-Json -InputObject @($actualServer.args) -Compress
        Assert-True ($actualArgs -ceq $expectedArgs) "Claude Desktop preserves the ordered $name arguments"
    }
    Assert-True ($null -eq $claudeDesktopConfig.mcpServers.PSObject.Properties['microsoft-learn']) 'Claude Desktop fragment excludes remote HTTP servers that its config file ignores'

    $claudeCodeConfig = Read-JsonFile -Path (Join-Path $agent 'Config\claude-code-mcp.json')
    Assert-True ($claudeCodeConfig.mcpServers.playwright.type -eq 'stdio') 'Claude Code fragment explicitly identifies local servers as stdio'
    Assert-True ($claudeCodeConfig.mcpServers.playwright.timeout -eq 300000) 'Claude Code fragment converts tool timeout seconds to milliseconds'
    Assert-True ($claudeCodeConfig.mcpServers.'microsoft-learn'.type -eq 'http') 'Claude Code fragment identifies Microsoft Learn as HTTP'
    Assert-True ($claudeCodeConfig.mcpServers.'microsoft-learn'.timeout -eq 120000) 'Claude Code fragment maps remote tool timeout in milliseconds'

    $vscodeConfig = Read-JsonFile -Path (Join-Path $agent 'Config\vscode-mcp.json')
    Assert-True ($vscodeConfig.servers.playwright.type -eq 'stdio') 'VS Code fragment identifies local servers as stdio'
    Assert-True ($vscodeConfig.servers.'microsoft-learn'.type -eq 'http') 'VS Code fragment identifies Microsoft Learn as HTTP'
    $geminiConfig = Read-JsonFile -Path (Join-Path $agent 'Config\gemini-mcp.json')
    Assert-True ($geminiConfig.mcpServers.playwright.trust -eq $false) 'Gemini fragment keeps tool confirmation enabled'
    Assert-True ($geminiConfig.mcpServers.playwright.timeout -eq 300000) 'Gemini fragment converts tool timeout seconds to milliseconds'

    $codexPath = Join-Path $agent 'Config\codex-mcp.toml'
    Assert-True (Test-Path -LiteralPath $codexPath -PathType Leaf) 'Codex MCP TOML fragment is generated'
    $codexLaunches = @{}
    $currentCodexServer = $null
    foreach ($line in (Get-Content -LiteralPath $codexPath)) {
        if ($line -match '^\[mcp_servers\."([A-Za-z0-9_-]+)"\]$') {
            $currentCodexServer = $Matches[1]
            $codexLaunches[$currentCodexServer] = [ordered]@{ command = $null; args = @(); url = $null }
            continue
        }
        if ($line -match '^\[') { $currentCodexServer = $null; continue }
        if (-not $currentCodexServer) { continue }
        if ($line -match '^command = (".*")$') {
            $codexLaunches[$currentCodexServer].command = ConvertFrom-Json -InputObject $Matches[1]
        } elseif ($line -match '^args = (\[.*\])$') {
            $codexLaunches[$currentCodexServer].args = @(ConvertFrom-Json -InputObject $Matches[1])
        } elseif ($line -match '^url = (".*")$') {
            $codexLaunches[$currentCodexServer].url = ConvertFrom-Json -InputObject $Matches[1]
        }
    }
    foreach ($name in 'windows', 'filesystem', 'git', 'docker', 'playwright', 'memory') {
        $expectedServer = $config.mcp_servers.$name
        Assert-True ($codexLaunches[$name].command -ceq $expectedServer.command) "Codex preserves the exact $name command"
        $expectedArgs = ConvertTo-Json -InputObject @($expectedServer.args) -Compress
        $actualArgs = ConvertTo-Json -InputObject @($codexLaunches[$name].args) -Compress
        Assert-True ($actualArgs -ceq $expectedArgs) "Codex preserves the ordered $name arguments"
    }
    Assert-True ($codexLaunches['microsoft-learn'].url -eq $config.mcp_servers.'microsoft-learn'.url) 'Codex maps the Microsoft Learn HTTP endpoint'
    $clientTargetPath = Join-Path $agent 'Config\mcp-client-targets.json'
    Assert-True (Test-Path -LiteralPath $clientTargetPath -PathType Leaf) 'MCP client target manifest is generated'
    $clientTargets = Read-JsonFile -Path $clientTargetPath
    Assert-True ($clientTargets.schemaVersion -eq 2) 'MCP client target manifest records the split Claude contract'
    Assert-True ($clientTargets.clients.claudeDesktop.remoteHttp.servers[0].url -eq $config.mcp_servers.'microsoft-learn'.url) 'Claude Desktop target records Microsoft Learn as a manual remote connector'
    Assert-True ($clientTargets.clients.claudeCode.artifact -eq 'Config\claude-code-mcp.json') 'Claude Code target points to its dedicated project fragment'
    Assert-True (@($clientTargets.clients.claudeCode.scopeGuidance | Where-Object scope -eq 'user').Count -eq 1) 'Claude Code target records safe CLI guidance for user scope'
    Assert-True (@($clientTargets.clients.claudeCode.scopeGuidance | Where-Object scope -eq 'local').Count -eq 1) 'Claude Code target records safe CLI guidance for local scope'

    $environmentProbeServers = [ordered]@{
        docker = [ordered]@{
            command = 'docker.exe'
            args = @()
            env = [ordered]@{ DOCKER_HOST = '${DOCKER_HOST}' }
            connect_timeout = 10
            timeout = 20
        }
    }
    $codexEnvironmentProbe = ConvertTo-CodexMcpToml -Servers $environmentProbeServers
    Assert-True ($codexEnvironmentProbe -match 'env_vars = \["DOCKER_HOST"\]') 'Codex inherits configured Docker environment variables without embedding values'
    $vscodeEnvironmentProbe = ConvertTo-JsonClientServerMap -Servers $environmentProbeServers -Format VSCode
    Assert-True ($vscodeEnvironmentProbe.docker.env.DOCKER_HOST -eq '${env:DOCKER_HOST}') 'VS Code receives its supported environment reference syntax'
    $geminiEnvironmentProbe = ConvertTo-JsonClientServerMap -Servers $environmentProbeServers -Format Gemini
    Assert-True ($geminiEnvironmentProbe.docker.env.DOCKER_HOST -eq '${DOCKER_HOST}') 'Gemini receives its supported environment reference syntax'
    $claudeCodeEnvironmentProbe = ConvertTo-JsonClientServerMap -Servers $environmentProbeServers -Format ClaudeCode
    Assert-True ($claudeCodeEnvironmentProbe.docker.env.DOCKER_HOST -eq '${DOCKER_HOST}') 'Claude Code receives its supported environment reference syntax'
    $claudeDesktopEnvironmentProbe = ConvertTo-JsonClientServerMap -Servers $environmentProbeServers -Format ClaudeDesktop
    $claudeDesktopDockerEnvironment = Get-McpConfigValue -Entry (Get-McpConfigValue -Entry $claudeDesktopEnvironmentProbe -Name 'docker') -Name 'env'
    Assert-True ($null -eq $claudeDesktopDockerEnvironment) 'Claude Desktop fragment does not emit unresolved environment placeholders'
    $portableEnvironmentProbe = ConvertTo-JsonClientServerMap -Servers $environmentProbeServers -Format Portable
    $portableDockerEnvironment = Get-McpConfigValue -Entry (Get-McpConfigValue -Entry $portableEnvironmentProbe -Name 'docker') -Name 'env'
    Assert-True ($null -eq $portableDockerEnvironment) 'Portable fragments rely on inherited environment instead of non-portable expansion syntax'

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
