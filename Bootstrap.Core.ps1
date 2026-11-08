#requires -Version 7.2
<#
.SYNOPSIS
    Builds a Windows 11 Hermes development/debugging/security workstation.
.DESCRIPTION
    Performs discovery before installation, installs only missing catalog items,
    rediscovers actual locations, builds a least-privilege MCP access map, installs
    pinned MCP packages, generates multi-client MCP configuration, and writes validation and
    remediation reports. Sensitive persistent changes remain explicit opt-ins.
.EXAMPLE
    .\Bootstrap.ps1
.EXAMPLE
    .\Bootstrap.ps1 -AIAgentRoot D:\AI-Agent -ProjectRoot D:\src\app
.EXAMPLE
    .\Bootstrap.ps1 -NonInteractive -AIAgentRoot E:\AI-Agent -ProjectRoot E:\repos\one -SkipInstall
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Auto', 'C', 'D', 'E', 'Custom')][string]$RootChoice = 'Auto',
    [string]$AIAgentRoot,
    [string[]]$ProjectRoot = @(),
    [string[]]$AdditionalFilesystemRoot = @(),
    [string[]]$WholeDriveRoot = @(),
    [switch]$IncludeUserFolders,
    [switch]$IncludeDetectedSoftwareRoots,
    [switch]$IncludeSensitiveConfigRoots,
    [switch]$IncludeExistingLogRoots,
    [switch]$ApproveHighRiskAccess,
    [switch]$ConstrainGitToPrimaryProject,
    [ValidateRange(1, 8)][int]$ProjectScanDepth = 4,
    [switch]$SkipProjectScan,
    [switch]$SkipInstall,
    [switch]$InstallWiresharkSilently,
    [switch]$SkipMcpInstall,
    [switch]$OpenInteractiveMcpSetup,
    [switch]$InstallHermes,
    [switch]$AcceptRemoteScripts,
    [switch]$IncludeHermesDesktop,
    [switch]$MergeHermesConfig,
    [string]$HermesConfigPath,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepositoryRoot = $PSScriptRoot
Import-Module (Join-Path $RepositoryRoot 'Modules\AIAgent.Common.psm1') -Force

$functionScripts = @(
    'Discovery\Discover-Software.ps1',
    'Discovery\Discover-Configurations.ps1',
    'Discovery\Discover-Logs.ps1',
    'Discovery\Discover-Projects.ps1',
    'Discovery\Build-AccessMap.ps1',
    'Workspace\Create-AIWorkspace.ps1',
    'Workspace\Generate-DebugTemplates.ps1',
    'Workspace\Generate-SystemPrompt.ps1',
    'Workspace\Generate-SysmonConfig.ps1',
    'Install\Install-Software.ps1',
    'Install\Install-Hermes.ps1',
    'MCP\Install-MCPs.ps1',
    'MCP\Generate-ClientConfigs.ps1',
    'MCP\Generate-HermesConfig.ps1',
    'Validation\Invoke-Validation.ps1',
    'Reports\Generate-SetupSummary.ps1'
)
foreach ($relativeScript in $functionScripts) { . (Join-Path $RepositoryRoot $relativeScript) }

function Select-AIAgentRoot {
    [CmdletBinding()]
    param(
        [string]$Requested,
        [string]$Choice,
        [switch]$NonInteractiveMode
    )

    if ($Requested) { return Confirm-SafeAIAgentRoot -Path $Requested }
    if ($Choice -in @('C', 'D', 'E')) { return Confirm-SafeAIAgentRoot -Path "${Choice}:\AI-Agent" }
    if ($Choice -eq 'Custom') {
        if ($NonInteractiveMode) { throw '-RootChoice Custom requires -AIAgentRoot in noninteractive mode.' }
        return Confirm-SafeAIAgentRoot -Path (Read-Host 'Enter the full custom AI-Agent root')
    }
    if ($NonInteractiveMode) {
        $systemDrive = if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }
        return Confirm-SafeAIAgentRoot -Path (Join-Path $systemDrive 'AI-Agent')
    }

    Write-Host "`nChoose the AI-Agent workspace root:" -ForegroundColor Cyan
    Write-Host '  [1] C:\AI-Agent'
    Write-Host '  [2] D:\AI-Agent'
    Write-Host '  [3] E:\AI-Agent'
    Write-Host '  [4] Custom path'
    $selection = Read-Host 'Selection [1]'
    if ([string]::IsNullOrWhiteSpace($selection)) { $selection = '1' }
    $path = switch ($selection) {
        '1' { 'C:\AI-Agent' }
        '2' { 'D:\AI-Agent' }
        '3' { 'E:\AI-Agent' }
        '4' { Read-Host 'Enter the full custom AI-Agent root' }
        default { throw "Invalid root selection: $selection" }
    }
    return Confirm-SafeAIAgentRoot -Path $path
}

function Get-CommonProjectScanRoots {
    [CmdletBinding()]
    param()
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    $documents = [Environment]::GetFolderPath('MyDocuments')
    $candidates = @(
        (Join-Path $userProfilePath 'source'), (Join-Path $userProfilePath 'src'), (Join-Path $userProfilePath 'repos'),
        (Join-Path $userProfilePath 'Projects'), (Join-Path $userProfilePath 'Documents\GitHub'), $documents
    ) + @(Get-DefaultProjectScanRoots)
    return @($candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container -ErrorAction SilentlyContinue) } | Select-Object -Unique)
}

function Get-ApprovedProjectRoots {
    [CmdletBinding()]
    param(
        [object[]]$Projects,
        [string[]]$ExplicitRoots,
        [switch]$NonInteractiveMode
    )
    if ($ExplicitRoots.Count) {
        return @($ExplicitRoots | ForEach-Object { Expand-NormalizedPath $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Container -ErrorAction SilentlyContinue } | Select-Object -Unique)
    }
    if ($NonInteractiveMode -or $Projects.Count -eq 0) { return @() }

    Write-Host "`nDiscovered project candidates. They are not exposed to Filesystem MCP until approved:" -ForegroundColor Cyan
    for ($index = 0; $index -lt $Projects.Count; $index++) {
        Write-Host ("  [{0}] {1} ({2})" -f ($index + 1), $Projects[$index].path, ($Projects[$index].types -join ', '))
    }
    $answer = Read-Host 'Enter comma-separated numbers to approve, A for all, or press Enter for none'
    if ([string]::IsNullOrWhiteSpace($answer)) { return @() }
    if ($answer.Trim() -match '^(?i:a|all)$') { return @($Projects.path | Select-Object -Unique) }
    $approved = [System.Collections.Generic.List[string]]::new()
    foreach ($token in $answer -split ',') {
        $number = 0
        if (-not [int]::TryParse($token.Trim(), [ref]$number) -or $number -lt 1 -or $number -gt $Projects.Count) {
            throw "Invalid project selection: $token"
        }
        $approved.Add($Projects[$number - 1].path)
    }
    return @($approved | Select-Object -Unique)
}

function Approve-WholeDriveRoots {
    [CmdletBinding()]
    param(
        [string[]]$RequestedRoots,
        [switch]$NonInteractiveMode,
        [switch]$Preapproved
    )
    if (-not $RequestedRoots.Count) { return @() }
    $normalized = [System.Collections.Generic.List[string]]::new()
    foreach ($path in $RequestedRoots) {
        $expanded = Expand-NormalizedPath $path
        $root = [IO.Path]::GetPathRoot($expanded)
        if (-not $root -or $expanded.TrimEnd('\', '/') -ne $root.TrimEnd('\', '/')) {
            throw "WholeDriveRoot must be a drive root such as D:\: $path"
        }
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "Drive is unavailable: $root" }
        $normalized.Add($root)
    }
    $message = "Grant Filesystem MCP access to entire drive(s): $($normalized -join ', '). This increases scan cost and accidental edit/data exposure risk."
    $approved = Confirm-BootstrapAction -Message $message -DefaultNo -NonInteractive:$NonInteractiveMode -Force:$Preapproved
    if (-not $approved) { throw 'Whole-drive access was not approved. Remove -WholeDriveRoot or explicitly approve the risk.' }
    return @($normalized | Select-Object -Unique)
}

if (-not $IsWindows -and -not $WhatIfPreference) { throw 'This bootstrapper must run in PowerShell 7.2+ on Windows 11.' }
$AIAgentRoot = Select-AIAgentRoot -Requested $AIAgentRoot -Choice $RootChoice -NonInteractiveMode:$NonInteractive
if ($WhatIfPreference) {
    Write-Host "WHAT IF: AI-Agent root would be $AIAgentRoot" -ForegroundColor Yellow
    Write-Host 'WHAT IF: discovery, selective installation, rediscovery, workspace generation, MCP setup, multi-client config generation, and validation would run.'
    return
}

$workspace = New-AIAgentWorkspace -AIAgentRoot $AIAgentRoot -RepositoryRoot $RepositoryRoot
$logPath = Join-Path $AIAgentRoot ("Logs\Bootstrap\bootstrap-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Start-BootstrapLogging -Path $logPath
$failure = $null
$validationResults = @()
$summaryPath = $null

try {
    Write-BootstrapLog -Level INFO -Message "AI-Agent Bootstrapper started. Root=$AIAgentRoot; source=$RepositoryRoot"
    if (-not $IsWindows) { throw 'This bootstrapper must run in PowerShell 7.2+ on Windows 11.' }

    Write-StageHeader -Name 'Stage 1 of 9 - Discover current software before installation'
    $catalogPath = Join-Path $RepositoryRoot 'Config\software-catalog.json'
    $mcpCatalogPath = Join-Path $RepositoryRoot 'Config\mcp-packages.json'
    $initialEnvironment = Get-SoftwareEnvironment -CatalogPath $catalogPath -AIAgentRoot $AIAgentRoot
    Save-JsonFile -InputObject $initialEnvironment -Path (Join-Path $AIAgentRoot 'Config\environment.before.json') -Depth 30

    Write-StageHeader -Name 'Stage 2 of 9 - Install missing workstation software'
    $softwareInstallResults = @()
    if ($SkipInstall) {
        Write-BootstrapLog -Level WARN -Message 'Software installation skipped by operator.'
    } else {
        $installKeys = [System.Collections.Generic.List[string]]::new()
        @('Git', 'PowerShell', 'Python', 'Node', 'Docker', 'Sysinternals', 'Uv') | ForEach-Object { $installKeys.Add($_) }
        $wiresharkState = if ($initialEnvironment.software -is [System.Collections.IDictionary]) { $initialEnvironment.software['Wireshark'] } else { $initialEnvironment.software.Wireshark }
        if (-not ($wiresharkState -and $wiresharkState.executableFound -and $wiresharkState.meetsMinimumVersion -ne $false)) {
            $packetCaptureApproved = $InstallWiresharkSilently
            if (-not $NonInteractive -and -not $packetCaptureApproved) {
                $packetCaptureApproved = Read-YesNo -Prompt 'Install Wireshark silently with its package-default Npcap choices? Choose No to review/install Npcap interactively later.' -Default:$false
            }
            if ($packetCaptureApproved) { $installKeys.Add('Wireshark') }
            else { Write-BootstrapLog -Level WARN -Message 'Wireshark/Npcap installation deferred for interactive review.' }
        }
        $softwareInstallResults = Install-MissingSoftware -CatalogPath $catalogPath -Environment $initialEnvironment -Include @($installKeys)
    }
    if ($InstallHermes) {
        $hermesInstallResult = Install-HermesAgent -AIAgentRoot $AIAgentRoot -IncludeDesktop:$IncludeHermesDesktop -AcceptRemoteScript:$AcceptRemoteScripts -Confirm:$false
    } else {
        $hermesInstallResult = [pscustomobject]@{ success = $false; action = 'Skipped'; reason = 'NotRequested' }
    }
    Update-ProcessPath

    Write-StageHeader -Name 'Stage 3 of 9 - Rediscover actual software, configurations, logs, and projects'
    $environment = Get-SoftwareEnvironment -CatalogPath $catalogPath -AIAgentRoot $AIAgentRoot
    $configurations = @(Get-ConfigurationLocations -HermesConfigPath $HermesConfigPath)
    $existingLogs = @(Get-ExistingLogLocations -ConfigurationLocations $configurations)
    $scanRoots = if ($SkipProjectScan) { @() } else { @(Get-CommonProjectScanRoots) }
    $projects = @(Get-ProjectInventory -ProjectRoot $ProjectRoot -ScanRoot $scanRoots -MaxDepth $ProjectScanDepth)
    $environment['configurations'] = $configurations
    $environment['existingLogs'] = $existingLogs
    $environment['projectCount'] = $projects.Count
    Save-JsonFile -InputObject $environment -Path (Join-Path $AIAgentRoot 'Config\environment.json') -Depth 30
    Save-JsonFile -InputObject ([ordered]@{ generatedAt = (Get-Date).ToUniversalTime().ToString('o'); projects = $projects }) -Path (Join-Path $AIAgentRoot 'Config\projects.json') -Depth 30
    Save-JsonFile -InputObject ([ordered]@{ generatedAt = (Get-Date).ToUniversalTime().ToString('o'); roots = @($projects | Select-Object -ExpandProperty path) }) -Path (Join-Path $AIAgentRoot 'Config\project-roots.json') -Depth 10

    Write-StageHeader -Name 'Stage 4 of 9 - Build least-privilege access map and workspace knowledge'
    $approvedProjects = @(Get-ApprovedProjectRoots -Projects $projects -ExplicitRoots $ProjectRoot -NonInteractiveMode:$NonInteractive)
    $approvedDrives = @(Approve-WholeDriveRoots -RequestedRoots $WholeDriveRoot -NonInteractiveMode:$NonInteractive -Preapproved:$ApproveHighRiskAccess)
    $accessMap = Build-McpAccessMap -AIAgentRoot $AIAgentRoot -ProjectRoots $approvedProjects `
        -Environment $environment -ConfigurationLocations $configurations -ExistingLogLocations $existingLogs `
        -AdditionalRoots $AdditionalFilesystemRoot -WholeDriveRoots $approvedDrives `
        -IncludeUserFolders:$IncludeUserFolders -IncludeDetectedSoftwareRoots:$IncludeDetectedSoftwareRoots `
        -IncludeSensitiveConfigRoots:$IncludeSensitiveConfigRoots -IncludeExistingLogRoots:$IncludeExistingLogRoots
    Save-JsonFile -InputObject $accessMap -Path (Join-Path $AIAgentRoot 'Config\access-map.json') -Depth 30
    New-DebugWorkspaceTemplates -AIAgentRoot $AIAgentRoot
    $systemPromptPath = New-HermesSystemPrompt -AIAgentRoot $AIAgentRoot -ProjectRoots $approvedProjects
    $sysmonConfigPath = New-SysmonConfiguration -AIAgentRoot $AIAgentRoot -RepositoryRoot $RepositoryRoot

    Write-StageHeader -Name 'Stage 5 of 9 - Install pinned MCP runtimes'
    if ($SkipMcpInstall) {
        Write-BootstrapLog -Level WARN -Message 'MCP package installation skipped; preserving any previous verified installation manifest. Generated launch definitions may use exact-version npx/uvx fallbacks when no verified local install exists.'
        $mcpInstallationPath = Join-Path $AIAgentRoot 'Config\mcp-installation.json'
        $mcpInstallResult = Read-JsonFile -Path $mcpInstallationPath
        if (-not $mcpInstallResult) {
            $mcpInstallResult = [ordered]@{ schemaVersion = 2; skipped = $true; installedAt = (Get-Date).ToUniversalTime().ToString('o'); npm = [ordered]@{ success = $false; mode = 'skipped' }; uv = [ordered]@{ success = $false; mode = 'skipped'; packages = @() } }
            Save-JsonFile -InputObject $mcpInstallResult -Path $mcpInstallationPath
        }
    } else {
        $mcpInstallResult = Install-McpPackages -AIAgentRoot $AIAgentRoot -PackageCatalogPath $mcpCatalogPath
    }

    # Run visible package choices before generation so command/args reflect the
    # managed local entrypoints or exact-version fallback mode the operator chose.
    $launchInteractiveMcpSetup = [bool]$OpenInteractiveMcpSetup
    if (-not $launchInteractiveMcpSetup -and -not $NonInteractive) {
        $launchInteractiveMcpSetup = Read-YesNo -Prompt 'Open a separate PowerShell window for locked npm, exact-version npx fallback, and Playwright browser setup?' -Default:$false
    }
    if ($launchInteractiveMcpSetup) {
        $interactiveMcpSetupScript = Join-Path $AIAgentRoot 'Scripts\Open-InteractiveMcpSetup.ps1'
        try {
            & $interactiveMcpSetupScript -AIAgentRoot $AIAgentRoot
            $updatedMcpInstallResult = Read-JsonFile -Path (Join-Path $AIAgentRoot 'Config\mcp-installation.json')
            if ($updatedMcpInstallResult) { $mcpInstallResult = $updatedMcpInstallResult }
            Write-BootstrapLog -Level INFO -Message 'Interactive MCP setup window completed before multi-client config generation.'
        } catch {
            Write-BootstrapLog -Level WARN -Message "Interactive MCP setup did not complete: $($_.Exception.Message)"
        }
    }

    Write-StageHeader -Name 'Stage 6 of 9 - Generate Hermes and cross-client MCP configurations'
    $hermesConfig = New-HermesMcpConfig -AIAgentRoot $AIAgentRoot -PackageCatalogPath $mcpCatalogPath `
        -AccessMap $accessMap -Environment $environment -ProjectRoots $approvedProjects `
        -ConstrainGitToPrimaryProject:$ConstrainGitToPrimaryProject

    Write-StageHeader -Name 'Stage 7 of 9 - Optional reviewed Hermes merge'
    $mergeCompleted = $false
    if ($MergeHermesConfig) {
        $mergeScript = Join-Path $AIAgentRoot 'Hermes\Merge-HermesConfig.ps1'
        $mergeArguments = @{ AIAgentRoot = $AIAgentRoot; Confirm = $false }
        if ($HermesConfigPath) { $mergeArguments['HermesConfigPath'] = $HermesConfigPath }
        & $mergeScript @mergeArguments
        $mergeCompleted = $true
    } else {
        Write-BootstrapLog -Level WARN -Message "Hermes merge was not requested. Review $($hermesConfig.yamlPath), then run $AIAgentRoot\Hermes\Merge-HermesConfig.ps1."
    }

    Write-StageHeader -Name 'Stage 8 of 9 - Validate and produce remediation guidance'
    $configurations = @(Get-ConfigurationLocations -HermesConfigPath $HermesConfigPath)
    $environment['configurations'] = $configurations
    Save-JsonFile -InputObject $environment -Path (Join-Path $AIAgentRoot 'Config\environment.json') -Depth 30
    $validationResults = @(Invoke-AIAgentValidation -AIAgentRoot $AIAgentRoot -Environment $environment)
    Show-ValidationResults -Results $validationResults

    Write-StageHeader -Name 'Stage 9 of 9 - Generate setup summary'
    $summaryPath = New-SetupSummary -AIAgentRoot $AIAgentRoot -Environment $environment -AccessMap $accessMap `
        -ValidationResults $validationResults -Projects $projects -InstallResults ([ordered]@{
            software = $softwareInstallResults; hermes = $hermesInstallResult; mcp = $mcpInstallResult
        }) -HermesMergeCompleted:$mergeCompleted

    Write-BootstrapLog -Level SUCCESS -Message "Bootstrap workflow completed. Summary: $summaryPath"
} catch {
    $failure = $_
    Write-BootstrapLog -Level ERROR -Message $_.Exception.Message
    Write-BootstrapLog -Level ERROR -Message "At $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)"
} finally {
    Stop-BootstrapLogging
}

Write-Host "`nAI-Agent bootstrap result" -ForegroundColor Cyan
Write-Host "  Root:    $AIAgentRoot"
Write-Host "  Log:     $logPath"
if ($summaryPath) { Write-Host "  Summary: $summaryPath" }
if ($failure) {
    Write-Host "  Status:  FAILED - $($failure.Exception.Message)" -ForegroundColor Red
    exit 1
}
$failCount = @($validationResults | Where-Object status -eq FAIL).Count
if ($failCount) {
    Write-Host "  Status:  INCOMPLETE ($failCount validation failure(s)); follow SetupSummary.md remediation." -ForegroundColor Red
    exit 1
}
Write-Host '  Status:  READY FOR MANUAL REVIEW' -ForegroundColor Green
Write-Host "`nManual steps remaining:" -ForegroundColor Yellow
Write-Host '  1. Open Config\SetupSummary.md and review access-map.json and hermes-mcp.yaml.'
Write-Host '  2. Review Docs\MCP-CLIENT-CONFIGS.md before merging any Claude, Codex, VS Code, Gemini, Copilot, Cursor, or Windsurf fragment.'
Write-Host '  3. Launch Docker Desktop and complete its first-run WSL/Hyper-V choices.'
Write-Host '  4. Review/install Npcap interactively if packet capture was deferred.'
Write-Host '  5. Dry-run, then run Hermes\Merge-HermesConfig.ps1; restart Hermes or use /reload-mcp.'
Write-Host '  6. Use Scripts\Open-InteractiveMcpSetup.ps1 for visible npm/npx/browser setup when needed.'
Write-Host '  7. Run Hermes\Test-HermesMCPs.ps1 and begin with the documented read-only tests.'
Write-Host '  8. Review Config\sysmonconfig.xml before elevated Sysmon installation.'
Write-Host '  9. Opt into transcripts or ProcMon scheduling only after security/privacy review.'
Write-Host "Full instructions: $AIAgentRoot\Docs\MANUAL-STEPS.md" -ForegroundColor Cyan
exit 0
