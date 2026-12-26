#requires -Version 7.2

<#
.SYNOPSIS
Builds the least-privilege Filesystem MCP access map for an AI-Agent workstation.
.DESCRIPTION
Evaluates the AI-Agent root, explicitly approved project roots, and discovered software/config/log/user
candidates, producing a deduplicated access map with default-deny gates for sensitive directories.
Security: Enforces least privilege (NIST SP 800-53 AC-6, CWE-276) and prevents path/strict-mode
failures on partial discovery objects (CWE-755 / NIST SI-17).
#>

Set-StrictMode -Version Latest

function Get-OptionalPropertyValue {
    <#
    .SYNOPSIS
    Safely reads an optional key or property from a dictionary or PSObject under StrictMode.
    .DESCRIPTION
    Supports both IDictionary instances (such as OrderedDictionary fixtures or parsed hashtables)
    and PSObject/PSCustomObject records without throwing PropertyNotFoundStrict when optional
    metadata fields (e.g. installLocation, kind) are absent.
    .PARAMETER InputObject
    The dictionary or object to inspect. May be $null.
    .PARAMETER Name
    The property or dictionary key name to look up.
    .OUTPUTS
    System.Object. Returns the property value, or $null when InputObject or the key is absent.
    .NOTES
    Security: Prevents unhandled strict-mode exceptions from aborting least-privilege access-map
    generation when optional discovery metadata is omitted (CWE-755, NIST SI-17).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $null
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function New-AccessMapEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Reason,
        [ValidateSet('Low', 'Medium', 'High')][string]$Risk = 'Medium',
        [bool]$Approved = $true,
        [string]$Source = 'Bootstrapper'
    )

    try { $normalized = Expand-NormalizedPath $Path } catch { return $null }
    return [pscustomobject]@{
        path = $normalized
        category = $Category
        reason = $Reason
        risk = $Risk
        approved = $Approved
        exists = Test-Path -LiteralPath $normalized -PathType Container -ErrorAction SilentlyContinue
        source = $Source
    }
}

function Build-McpAccessMap {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [string[]]$ProjectRoots = @(),
        [object]$Environment,
        [object[]]$ConfigurationLocations = @(),
        [object[]]$ExistingLogLocations = @(),
        [string[]]$AdditionalRoots = @(),
        [string[]]$WholeDriveRoots = @(),
        [switch]$IncludeUserFolders,
        [switch]$IncludeDetectedSoftwareRoots,
        [switch]$IncludeSensitiveConfigRoots,
        [switch]$IncludeExistingLogRoots
    )

    $entries = [System.Collections.Generic.List[object]]::new()
    $rootEntry = New-AccessMapEntry -Path $AIAgentRoot -Category 'Workspace' -Risk Low -Reason 'Generated AI-Agent workspace, logs, scripts, configs, and debugging notes.'
    if ($rootEntry) { $entries.Add($rootEntry) }

    foreach ($project in @($ProjectRoots | Where-Object { $_ })) {
        $entry = New-AccessMapEntry -Path $project -Category 'Project' -Risk Medium -Reason 'Explicitly approved development project root.' -Source 'ProjectApproval'
        if ($entry) { $entries.Add($entry) }
    }

    foreach ($additional in @($AdditionalRoots | Where-Object { $_ })) {
        $entry = New-AccessMapEntry -Path $additional -Category 'Additional' -Risk High -Reason 'Additional filesystem root explicitly supplied by the operator.' -Source 'UserOptIn'
        if ($entry) { $entries.Add($entry) }
    }

    foreach ($drive in @($WholeDriveRoots | Where-Object { $_ })) {
        $entry = New-AccessMapEntry -Path $drive -Category 'WholeDrive' -Risk High -Reason 'Entire drive access explicitly approved after a high-risk warning.' -Source 'HighRiskApproval'
        if ($entry) { $entries.Add($entry) }
    }

    foreach ($folderName in 'MyDocuments', 'UserProfile') {
        $path = if ($folderName -eq 'UserProfile') { Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads' } else { [Environment]::GetFolderPath($folderName) }
        if ($path -and (Test-Path -LiteralPath $path -PathType Container -ErrorAction SilentlyContinue)) {
            $reason = if ($IncludeUserFolders) { 'Explicitly approved user document/download access.' } else { 'Discovered user folder; denied by default because it may contain personal or sensitive data.' }
            $source = if ($IncludeUserFolders) { 'UserOptIn' } else { 'DiscoveryCandidate' }
            $entry = New-AccessMapEntry -Path $path -Category 'UserData' -Risk High -Reason $reason -Approved ([bool]$IncludeUserFolders) -Source $source
            if ($entry) { $entries.Add($entry) }
        }
    }

    # SECURITY: Read optional discovery fields via Get-OptionalPropertyValue so missing keys on
    # dictionaries or PSCustomObjects never trigger StrictMode exceptions, while keeping
    # Software, Configuration, and ExistingLog roots denied unless explicitly opted in (AC-6).
    $discoveredSoftware = Get-OptionalPropertyValue -InputObject $Environment -Name 'software'
    if ($discoveredSoftware) {
        $softwareItems = if ($discoveredSoftware -is [System.Collections.IDictionary]) {
            @($discoveredSoftware.Keys | ForEach-Object { [pscustomobject]@{ Name = $_; Value = $discoveredSoftware[$_] } })
        } else {
            @($discoveredSoftware.PSObject.Properties | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = $_.Value } })
        }
        foreach ($property in $softwareItems) {
            $location = Get-OptionalPropertyValue -InputObject $property.Value -Name 'installLocation'
            if ($location -and (Test-Path -LiteralPath $location -PathType Container -ErrorAction SilentlyContinue)) {
                $reason = if ($IncludeDetectedSoftwareRoots) { "Explicit access to detected $($property.Name) install root. NTFS permissions remain authoritative." } else { "Detected install root for $($property.Name); denied by default because MCPs usually do not need to edit installed software." }
                $entry = New-AccessMapEntry -Path $location -Category 'Software' -Risk Medium -Reason $reason -Approved ([bool]$IncludeDetectedSoftwareRoots) -Source 'SoftwareDiscovery'
                if ($entry) { $entries.Add($entry) }
            }
        }
    }

    foreach ($config in @($ConfigurationLocations)) {
        $configPath = Get-OptionalPropertyValue -InputObject $config -Name 'path'
        if (-not $configPath) { continue }
        $configKind = Get-OptionalPropertyValue -InputObject $config -Name 'kind'
        $configProduct = Get-OptionalPropertyValue -InputObject $config -Name 'product'
        $directory = if ($configKind -eq 'Directory') { $configPath } else { Split-Path -Parent $configPath }
        if (-not $directory -or -not (Test-Path -LiteralPath $directory -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $productLabel = if ($configProduct) { $configProduct } else { 'Unknown' }
        $reason = if ($IncludeSensitiveConfigRoots) { "Explicit access to $productLabel configuration. This location may contain credentials." } else { "Discovered $productLabel configuration root; denied by default because it may contain credentials." }
        $source = if ($IncludeSensitiveConfigRoots) { 'UserOptIn' } else { 'ConfigurationDiscovery' }
        $entry = New-AccessMapEntry -Path $directory -Category 'Configuration' -Risk High -Reason $reason -Approved ([bool]$IncludeSensitiveConfigRoots) -Source $source
        if ($entry) { $entries.Add($entry) }
    }

    foreach ($log in @($ExistingLogLocations)) {
        $logPath = Get-OptionalPropertyValue -InputObject $log -Name 'path'
        if (-not $logPath) { continue }
        $logProduct = Get-OptionalPropertyValue -InputObject $log -Name 'product'
        $directory = if (Test-Path -LiteralPath $logPath -PathType Container -ErrorAction SilentlyContinue) { $logPath } else { Split-Path -Parent $logPath }
        if (-not $directory -or -not (Test-Path -LiteralPath $directory -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $productLabel = if ($logProduct) { $logProduct } else { 'Unknown' }
        $reason = if ($IncludeExistingLogRoots) { "Explicit access to existing $productLabel logs; logs can contain sensitive values." } else { "Discovered existing $productLabel log root; denied by default because logs can contain sensitive values." }
        $source = if ($IncludeExistingLogRoots) { 'UserOptIn' } else { 'LogDiscovery' }
        $entry = New-AccessMapEntry -Path $directory -Category 'ExistingLog' -Risk High -Reason $reason -Approved ([bool]$IncludeExistingLogRoots) -Source $source
        if ($entry) { $entries.Add($entry) }
    }

    $deduped = [ordered]@{}
    foreach ($entry in $entries) {
        $key = $entry.path.TrimEnd('\', '/').ToLowerInvariant()
        if (-not $deduped.Contains($key)) {
            $deduped[$key] = $entry
        } else {
            if ($entry.risk -eq 'High') { $deduped[$key].risk = 'High' }
            if ($entry.approved) { $deduped[$key].approved = $true }
            if (-not $deduped[$key].reason.Contains($entry.reason)) { $deduped[$key].reason = "$($deduped[$key].reason) $($entry.reason)" }
        }
    }

    $approvedRoots = [System.Collections.Generic.List[string]]::new()
    $approvedCandidates = @($deduped.Values | Where-Object { $_.approved -and $_.exists } | Select-Object -ExpandProperty path -Unique | Sort-Object Length)
    foreach ($candidate in $approvedCandidates) {
        $candidateBase = $candidate.TrimEnd('\', '/')
        $covered = @($approvedRoots | Where-Object {
            $parentBase = $_.TrimEnd('\', '/')
            $candidateBase -eq $parentBase -or $candidateBase.StartsWith("$parentBase\", [StringComparison]::OrdinalIgnoreCase) -or $candidateBase.StartsWith("$parentBase/", [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0
        if (-not $covered) { $approvedRoots.Add($candidate) }
    }
    return [ordered]@{
        schemaVersion = 1
        generatedAt = (Get-Date).ToUniversalTime().ToString('o')
        policy = [ordered]@{
            leastPrivilegeDefault = $true
            wholeDriveRootsAllowed = @($WholeDriveRoots | Where-Object { $_ }).Count -gt 0
            sensitiveConfigRootsOptIn = [bool]$IncludeSensitiveConfigRoots
            detectedSoftwareRootsOptIn = [bool]$IncludeDetectedSoftwareRoots
            userFoldersOptIn = [bool]$IncludeUserFolders
            existingLogsOptIn = [bool]$IncludeExistingLogRoots
        }
        filesystemRoots = $approvedRoots
        entries = @($deduped.Values)
        warnings = @(
            'Filesystem MCP roots are capability boundaries, not sandboxes. The server can modify any file allowed by NTFS within an approved root.',
            'Docker, Git, Windows, and Playwright MCPs have their own authority and are not constrained by the Filesystem MCP root list.',
            'Do not add entire drives, credential stores, .ssh, browser profiles, or secret-bearing config directories unless you understand the exposure.'
        )
    }
}
