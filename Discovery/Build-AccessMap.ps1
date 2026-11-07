#requires -Version 7.2

Set-StrictMode -Version Latest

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
        exists = Test-Path -LiteralPath $normalized -PathType Container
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

    if ($IncludeUserFolders) {
        foreach ($folderName in 'MyDocuments', 'UserProfile') {
            $path = if ($folderName -eq 'UserProfile') { Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads' } else { [Environment]::GetFolderPath($folderName) }
            if ($path -and (Test-Path -LiteralPath $path -PathType Container)) {
                $entry = New-AccessMapEntry -Path $path -Category 'UserData' -Risk High -Reason 'Explicitly approved user document/download access.' -Source 'UserOptIn'
                if ($entry) { $entries.Add($entry) }
            }
        }
    }

    if ($IncludeDetectedSoftwareRoots -and $Environment -and $Environment.software) {
        $softwareItems = if ($Environment.software -is [System.Collections.IDictionary]) {
            @($Environment.software.Keys | ForEach-Object { [pscustomobject]@{ Name = $_; Value = $Environment.software[$_] } })
        } else {
            @($Environment.software.PSObject.Properties | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = $_.Value } })
        }
        foreach ($property in $softwareItems) {
            $location = $property.Value.installLocation
            if ($location -and (Test-Path -LiteralPath $location -PathType Container)) {
                $entry = New-AccessMapEntry -Path $location -Category 'Software' -Risk Medium -Reason "Detected install root for $($property.Name). NTFS permissions remain authoritative." -Source 'SoftwareDiscovery'
                if ($entry) { $entries.Add($entry) }
            }
        }
    }

    if ($IncludeSensitiveConfigRoots) {
        foreach ($config in @($ConfigurationLocations)) {
            $directory = if ($config.kind -eq 'Directory') { $config.path } else { Split-Path -Parent $config.path }
            if (-not $directory -or -not (Test-Path -LiteralPath $directory -PathType Container)) { continue }
            $entry = New-AccessMapEntry -Path $directory -Category 'Configuration' -Risk High -Reason "Explicit access to $($config.product) configuration. This location may contain credentials." -Source 'UserOptIn'
            if ($entry) { $entries.Add($entry) }
        }
    }

    if ($IncludeExistingLogRoots) {
        foreach ($log in @($ExistingLogLocations)) {
            $directory = if (Test-Path -LiteralPath $log.path -PathType Container) { $log.path } else { Split-Path -Parent $log.path }
            if (-not $directory) { continue }
            $entry = New-AccessMapEntry -Path $directory -Category 'ExistingLog' -Risk High -Reason "Explicit access to existing $($log.product) logs; logs can contain sensitive values." -Source 'UserOptIn'
            if ($entry) { $entries.Add($entry) }
        }
    }

    $deduped = [ordered]@{}
    foreach ($entry in $entries) {
        $key = $entry.path.TrimEnd('\', '/').ToLowerInvariant()
        if (-not $deduped.Contains($key)) {
            $deduped[$key] = $entry
        } elseif ($entry.risk -eq 'High') {
            $deduped[$key].risk = 'High'
        }
    }

    $approvedRoots = @($deduped.Values | Where-Object { $_.approved -and $_.exists } | Select-Object -ExpandProperty path)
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
