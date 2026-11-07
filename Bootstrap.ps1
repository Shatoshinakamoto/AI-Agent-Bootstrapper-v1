#requires -Version 5.1
<#
.SYNOPSIS
    Starts the Windows 11 Hermes workstation bootstrapper from Windows PowerShell or PowerShell 7.
.DESCRIPTION
    This compatibility launcher detects PowerShell 7.2 or later, installs the current
    stable PowerShell package with Winget when permitted and necessary, and safely
    relaunches Bootstrap.Core.ps1 with the original parameters.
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

$ErrorActionPreference = 'Stop'
$coreScript = Join-Path $PSScriptRoot 'Bootstrap.Core.ps1'
$minimumPowerShellVersion = [version]'7.2.0'

if (-not (Test-Path -LiteralPath $coreScript -PathType Leaf)) {
    throw "Bootstrap core script is missing: $coreScript"
}

function Get-PowerShellCoreCandidates {
    [CmdletBinding()]
    param()

    $candidates = New-Object System.Collections.Generic.List[string]
    $command = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) {
        $commandPath = if ($command.Path) { $command.Path } elseif ($command.Source) { $command.Source } else { $command.Definition }
        if ($commandPath) { $candidates.Add([string]$commandPath) }
    }

    foreach ($basePath in @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($basePath) {
            $candidates.Add((Join-Path $basePath 'PowerShell\7\pwsh.exe'))
            $candidates.Add((Join-Path $basePath 'PowerShell\7-preview\pwsh.exe'))
        }
    }
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'))
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\pwsh.exe'))
    }
    if ($env:USERPROFILE) { $candidates.Add((Join-Path $env:USERPROFILE '.dotnet\tools\pwsh.exe')) }

    foreach ($registryRoot in @(
        'HKLM:\SOFTWARE\Microsoft\PowerShellCore\InstalledVersions',
        'HKCU:\SOFTWARE\Microsoft\PowerShellCore\InstalledVersions'
    )) {
        foreach ($key in @(Get-ChildItem -LiteralPath $registryRoot -ErrorAction SilentlyContinue)) {
            $record = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            $installProperty = if ($record) { $record.PSObject.Properties['InstallLocation'] } else { $null }
            if ($installProperty -and $installProperty.Value) {
                $candidates.Add((Join-Path ([string]$installProperty.Value) 'pwsh.exe'))
            }
        }
    }

    $seen = @{}
    foreach ($candidate in $candidates) {
        if (-not $candidate) { continue }
        $key = $candidate.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) { $candidate }
    }
}

function Get-CompatiblePowerShellCore {
    [CmdletBinding()]
    param([version]$MinimumVersion = [version]'7.2.0')

    foreach ($candidate in @(Get-PowerShellCoreCandidates)) {
        try {
            $versionText = & $candidate -NoLogo -NoProfile -NonInteractive -Command '[Console]::Out.Write($PSVersionTable.PSVersion.ToString())' 2>$null
            if ($LASTEXITCODE -ne 0 -or -not $versionText) { continue }
            $version = [version]([string]$versionText)
            if ($version -ge $MinimumVersion) {
                return [pscustomobject]@{ Path = $candidate; Version = $version }
            }
        } catch {
            continue
        }
    }
    return $null
}

function Get-WingetCommandPath {
    [CmdletBinding()]
    param()

    $command = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) {
        if ($command.Path) { return $command.Path }
        if ($command.Source) { return $command.Source }
    }
    if ($env:LOCALAPPDATA) {
        $candidate = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) { return $candidate }
    }
    return $null
}

function Install-PowerShellCorePrerequisite {
    [CmdletBinding()]
    param()

    $winget = Get-WingetCommandPath
    if (-not $winget) {
        throw 'PowerShell 7.2+ is required and Winget was not found. Install Microsoft PowerShell 7 from https://aka.ms/powershell, open a new terminal, and rerun Bootstrap.ps1.'
    }

    $hasExistingCandidate = @(Get-PowerShellCoreCandidates).Count -gt 0
    $verbs = if ($hasExistingCandidate) { @('upgrade', 'install') } else { @('install') }
    $lastExitCode = $null
    foreach ($verb in $verbs) {
        Write-Host "PowerShell 7.2+ is required. Running Winget $verb for Microsoft.PowerShell..." -ForegroundColor Cyan
        $arguments = @(
            $verb, '--id', 'Microsoft.PowerShell', '--exact', '--silent',
            '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
        )
        & $winget @arguments
        $lastExitCode = $LASTEXITCODE
        $compatible = Get-CompatiblePowerShellCore -MinimumVersion $minimumPowerShellVersion
        if ($compatible) { return $compatible }
    }
    throw "Winget could not install a usable PowerShell 7.2+ runtime (last exit code: $lastExitCode). Run 'winget install --id Microsoft.PowerShell --exact' manually, then rerun Bootstrap.ps1."
}

function ConvertTo-PortableBoundParameterJson {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$BoundParameters)

    $portable = [ordered]@{}
    foreach ($name in $BoundParameters.Keys) {
        $value = $BoundParameters[$name]
        if ($value -is [System.Management.Automation.SwitchParameter]) {
            $portable[$name] = [bool]$value
        } elseif ($value -is [System.Array]) {
            $portable[$name] = @($value)
        } else {
            $portable[$name] = $value
        }
    }
    return ConvertTo-Json -InputObject $portable -Compress -Depth 10
}

function Invoke-BootstrapInChildPowerShell {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PowerShellPath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$BoundParameters,
        [Parameter(Mandatory)][ref]$ExitCode
    )

    $parameterJson = ConvertTo-PortableBoundParameterJson -BoundParameters $BoundParameters
    $encodedParameters = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($parameterJson))
    $oldCore = $env:AI_AGENT_BOOTSTRAP_CORE
    $oldParameters = $env:AI_AGENT_BOOTSTRAP_PARAMETERS
    $env:AI_AGENT_BOOTSTRAP_CORE = $coreScript
    $env:AI_AGENT_BOOTSTRAP_PARAMETERS = $encodedParameters

    $childCommand = @'
$ErrorActionPreference = 'Stop'
try {
    $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:AI_AGENT_BOOTSTRAP_PARAMETERS))
    $parameterObject = ConvertFrom-Json -InputObject $json
    $forward = @{}
    foreach ($property in $parameterObject.PSObject.Properties) { $forward[$property.Name] = $property.Value }
    & $env:AI_AGENT_BOOTSTRAP_CORE @forward
    if (-not $?) { exit 1 }
} catch {
    Write-Error $_
    exit 1
}
'@
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childCommand))
    try {
        & $PowerShellPath -NoLogo -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedCommand
        $ExitCode.Value = $LASTEXITCODE
    } finally {
        if ($null -eq $oldCore) { Remove-Item Env:AI_AGENT_BOOTSTRAP_CORE -ErrorAction SilentlyContinue } else { $env:AI_AGENT_BOOTSTRAP_CORE = $oldCore }
        if ($null -eq $oldParameters) { Remove-Item Env:AI_AGENT_BOOTSTRAP_PARAMETERS -ErrorAction SilentlyContinue } else { $env:AI_AGENT_BOOTSTRAP_PARAMETERS = $oldParameters }
    }
}

if ($PSVersionTable.PSVersion -ge $minimumPowerShellVersion -and $PSVersionTable.PSEdition -eq 'Core') {
    & $coreScript @PSBoundParameters
    if (-not $?) { exit 1 }
    return
}

$compatiblePowerShell = Get-CompatiblePowerShellCore -MinimumVersion $minimumPowerShellVersion
if (-not $compatiblePowerShell) {
    if ($SkipInstall) {
        throw 'PowerShell 7.2+ is required, but -SkipInstall was specified. Install it with: winget install --id Microsoft.PowerShell --exact'
    }
    if ($WhatIfPreference) {
        Write-Host 'WHAT IF: PowerShell 7.2+ would be installed with Winget, then the bootstrapper would relaunch in pwsh.' -ForegroundColor Yellow
        return
    }
    if (-not $PSCmdlet.ShouldProcess('Microsoft.PowerShell', 'Install PowerShell 7.2+ with Winget and relaunch the bootstrapper')) { return }
    $compatiblePowerShell = Install-PowerShellCorePrerequisite
}

Write-Host "Relaunching in PowerShell $($compatiblePowerShell.Version) at $($compatiblePowerShell.Path)..." -ForegroundColor Cyan
$childExitCode = 1
Invoke-BootstrapInChildPowerShell -PowerShellPath $compatiblePowerShell.Path -BoundParameters $PSBoundParameters -ExitCode ([ref]$childExitCode)
exit $childExitCode
