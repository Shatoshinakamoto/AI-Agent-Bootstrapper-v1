#requires -Version 7.2

Set-StrictMode -Version Latest

function Add-ConfigurationCandidate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$List,
        [Parameter(Mandatory)][string]$Product,
        [Parameter(Mandatory)][string]$Path,
        [ValidateSet('Low', 'Medium', 'High')][string]$Risk = 'Medium',
        [string]$Notes = ''
    )

    if (-not $Path) { return }
    try { $normalized = Expand-NormalizedPath -Path $Path } catch { return }
    if (-not (Test-Path -LiteralPath $normalized -ErrorAction SilentlyContinue)) { return }
    $List.Add([pscustomobject]@{
        product = $Product
        path = $normalized
        kind = if (Test-Path -LiteralPath $normalized -PathType Container -ErrorAction SilentlyContinue) { 'Directory' } else { 'File' }
        risk = $Risk
        notes = $Notes
    })
}

function Get-ConfigurationLocations {
    [CmdletBinding()]
    param([string]$HermesConfigPath)

    $items = [System.Collections.Generic.List[object]]::new()
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    $documents = [Environment]::GetFolderPath('MyDocuments')

    Add-ConfigurationCandidate -List $items -Product 'Git' -Path (Join-Path $userProfilePath '.gitconfig') -Risk Medium -Notes 'May contain identity, URL rewrites, and credential-helper settings.'
    Add-ConfigurationCandidate -List $items -Product 'Git' -Path (Join-Path $userProfilePath '.config\git') -Risk Medium
    if ($IsWindows -and $env:ProgramFiles) { Add-ConfigurationCandidate -List $items -Product 'Git' -Path (Join-Path $env:ProgramFiles 'Git\etc\gitconfig') -Risk Medium -Notes 'System Git configuration.' }
    Add-ConfigurationCandidate -List $items -Product 'Docker' -Path (Join-Path $userProfilePath '.docker') -Risk High -Notes 'May contain registry authentication metadata. Never expose by default.'
    if ($env:APPDATA) {
        Add-ConfigurationCandidate -List $items -Product 'Docker Desktop' -Path (Join-Path $env:APPDATA 'Docker\settings-store.json') -Risk High -Notes 'Docker Desktop settings can expose host paths and daemon policy.'
        Add-ConfigurationCandidate -List $items -Product 'Docker Desktop' -Path (Join-Path $env:APPDATA 'Docker\settings.json') -Risk High
    }
    Add-ConfigurationCandidate -List $items -Product 'npm' -Path (Join-Path $userProfilePath '.npmrc') -Risk High -Notes 'May contain registry access tokens.'
    Add-ConfigurationCandidate -List $items -Product 'PowerShell' -Path (Join-Path $documents 'PowerShell') -Risk Medium
    Add-ConfigurationCandidate -List $items -Product 'Windows PowerShell' -Path (Join-Path $documents 'WindowsPowerShell') -Risk Medium

    $hermesCandidates = [System.Collections.Generic.List[string]]::new()
    if ($HermesConfigPath) { $hermesCandidates.Add($HermesConfigPath) }
    if ($env:HERMES_HOME) { $hermesCandidates.Add((Join-Path $env:HERMES_HOME 'config.yaml')) }
    if ($env:LOCALAPPDATA) { $hermesCandidates.Add((Join-Path $env:LOCALAPPDATA 'hermes\config.yaml')) }
    $hermesCandidates.Add((Join-Path $userProfilePath '.hermes\config.yaml'))
    foreach ($candidate in $hermesCandidates) {
        Add-ConfigurationCandidate -List $items -Product 'Hermes' -Path $candidate -Risk High -Notes 'The adjacent .env can contain model-provider secrets; only the exact YAML is discovered.'
    }

    $deduped = [ordered]@{}
    foreach ($item in $items) { $deduped[$item.path.ToLowerInvariant()] = $item }
    return @($deduped.Values)
}

function Find-HermesConfigPath {
    [CmdletBinding()]
    param(
        [string]$RequestedPath,
        [object[]]$ConfigurationLocations = @()
    )

    if ($RequestedPath) {
        try { return Expand-NormalizedPath -Path $RequestedPath } catch { throw "Invalid Hermes config path: $RequestedPath" }
    }
    $found = @($ConfigurationLocations | Where-Object { $_.product -eq 'Hermes' -and $_.kind -eq 'File' } | Select-Object -ExpandProperty path -Unique)
    if ($found.Count -eq 1) { return $found[0] }
    if ($found.Count -gt 1) { return $null }

    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    if ($env:HERMES_HOME) { return Join-Path $env:HERMES_HOME 'config.yaml' }
    if ($IsWindows -and $env:LOCALAPPDATA) { return Join-Path $env:LOCALAPPDATA 'hermes\config.yaml' }
    return Join-Path $userProfilePath '.hermes\config.yaml'
}
