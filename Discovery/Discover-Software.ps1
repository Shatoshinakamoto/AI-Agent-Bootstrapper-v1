#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-InstalledApplicationRecords {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) { return @() }
    $registryRoots = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $records = foreach ($root in $registryRoots) {
        Get-ItemProperty -Path $root -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.PSObject.Properties['DisplayName'].Value } | ForEach-Object {
            $properties = $_.PSObject.Properties
            [pscustomobject]@{
                DisplayName = [string]$properties['DisplayName'].Value
                DisplayVersion = if ($properties['DisplayVersion']) { [string]$properties['DisplayVersion'].Value } else { $null }
                InstallLocation = if ($properties['InstallLocation']) { [string]$properties['InstallLocation'].Value } else { $null }
                DisplayIcon = if ($properties['DisplayIcon']) { [string]$properties['DisplayIcon'].Value } else { $null }
                Publisher = if ($properties['Publisher']) { [string]$properties['Publisher'].Value } else { $null }
                WindowsInstaller = if ($properties['WindowsInstaller']) { [bool]$properties['WindowsInstaller'].Value } else { $false }
                UninstallString = if ($properties['UninstallString']) { [string]$properties['UninstallString'].Value } else { $null }
                InstallSource = if ($properties['InstallSource']) { [string]$properties['InstallSource'].Value } else { $null }
                RegistryPath = if ($properties['PSPath']) { [string]$properties['PSPath'].Value } else { $null }
            }
        }
    }
    return @($records)
}

function Find-ApplicationRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$CatalogEntry,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$RegistryRecords
    )

    foreach ($pattern in @($CatalogEntry.registryPatterns)) {
        $match = $RegistryRecords | Where-Object { $_.DisplayName -like "*$pattern*" } | Select-Object -First 1
        if ($match) { return $match }
    }
    return $null
}

function Get-InstallRootFromCommand {
    [CmdletBinding()]
    param(
        [string]$Path,
        [string]$SoftwareKey
    )

    if (-not $Path -or -not [System.IO.Path]::IsPathRooted($Path)) { return $null }
    $item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $item) { return (Split-Path -Parent $Path) }
    $directory = if ($item.PSIsContainer) { $item.FullName } else { $item.Directory.FullName }

    $marker = switch ($SoftwareKey) {
        'Git' { 'Git' }
        'Docker' { 'Docker' }
        'Node' { 'nodejs' }
        'PowerShell' { 'PowerShell' }
        'Hermes' { 'hermes' }
        default { $null }
    }
    if ($marker) {
        $cursor = Get-Item -LiteralPath $directory -ErrorAction SilentlyContinue
        while ($cursor -and $cursor.Parent) {
            if ($cursor.Name -ieq $marker) { return $cursor.FullName }
            $cursor = $cursor.Parent
        }
    }
    return $directory
}

function Get-ExecutableFileVersion {
    [CmdletBinding()]
    param([string]$Path)

    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction SilentlyContinue)) { return $null }
    try {
        $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path).ProductVersion
        if (-not $version) { $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path).FileVersion }
        return $version
    } catch { return $null }
}

function Get-CommandReportedVersion {
    [CmdletBinding()]
    param(
        [string]$Path,
        [Parameter(Mandatory)][string]$SoftwareKey
    )

    if (-not $Path -or $SoftwareKey -in @('Sysinternals', 'Sysmon')) { return $null }
    $arguments = switch ($SoftwareKey) {
        'Git' { @('--version') }
        'PowerShell' { @('--version') }
        'Python' { @('--version') }
        'PyLauncher' { @('--version') }
        'Node' { @('--version') }
        'Npm' { @('--version') }
        'Npx' { @('--version') }
        'Docker' { @('--version') }
        'Wireshark' { @('--version') }
        'Uv' { @('--version') }
        'Uvx' { @('--version') }
        'Hermes' { @('--version') }
        default { return $null }
    }
    $result = Invoke-LoggedCommand -FilePath $Path -ArgumentList $arguments -IgnoreFailure -Quiet
    if (-not $result.Success) { return $null }
    $text = @($result.Output) -join ' '
    $parsed = ConvertTo-VersionSafe -Value $text
    if ($parsed) { return $parsed.ToString() }
    return $null
}

function Get-KnownExecutableCandidates {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SoftwareKey)

    if (-not $IsWindows) { return @() }
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    $localPrograms = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs' } else { $null }
    $candidates = switch ($SoftwareKey) {
        'Git' { @((Join-Path $env:ProgramFiles 'Git\cmd\git.exe'), (Join-Path $env:ProgramFiles 'Git\bin\git.exe')) }
        'Docker' { @((Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe')) }
        'Node' { @((Join-Path $env:ProgramFiles 'nodejs\node.exe')) }
        'Npm' { @((Join-Path $env:ProgramFiles 'nodejs\npm.cmd')) }
        'Npx' { @((Join-Path $env:ProgramFiles 'nodejs\npx.cmd')) }
        'Python' { @(
            (Join-Path $env:ProgramFiles 'Python314\python.exe'),
            (Join-Path $localPrograms 'Python\Python314\python.exe')
        ) }
        'PyLauncher' { @((Join-Path $env:SystemRoot 'py.exe'), (Join-Path $env:WINDIR 'py.exe')) }
        'PowerShell' { @((Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe')) }
        'Uv' { @((Join-Path $userProfilePath '.local\bin\uv.exe'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\uv.exe')) }
        'Uvx' { @((Join-Path $userProfilePath '.local\bin\uvx.exe'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\uvx.exe')) }
        'Wireshark' { @((Join-Path $env:ProgramFiles 'Wireshark\Wireshark.exe')) }
        'Npcap' { @((Join-Path $env:SystemRoot 'System32\Npcap\NpcapHelper.exe'), (Join-Path $env:SystemRoot 'System32\Npcap\NPFInstall.exe')) }
        'Sysinternals' { @(
            (Join-Path $env:ProgramFiles 'Sysinternals Suite\Procmon64.exe'),
            (Join-Path $env:ProgramFiles 'Sysinternals\Procmon64.exe'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Procmon64.exe'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Procmon.exe'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Microsoft.SysinternalsSuite_8wekyb3d8bbwe\Procmon.exe')
        ) }
        'Hermes' { @((Join-Path $env:LOCALAPPDATA 'hermes\bin\hermes.exe'), (Join-Path $env:LOCALAPPDATA 'hermes\hermes.exe'), (Join-Path $userProfilePath '.local\bin\hermes.exe')) }
        default { @() }
    }
    return @($candidates | Where-Object { $_ })
}

function Find-KnownExecutable {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SoftwareKey)

    foreach ($candidate in Get-KnownExecutableCandidates -SoftwareKey $SoftwareKey) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) { return $candidate }
    }
    if ($IsWindows -and $env:LOCALAPPDATA -and $SoftwareKey -in @('Python', 'Sysinternals')) {
        $pattern = if ($SoftwareKey -eq 'Python') { 'python.exe' } else { 'Procmon64.exe' }
        $wingetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $wingetRoot -PathType Container -ErrorAction SilentlyContinue) {
            $found = Get-ChildItem -LiteralPath $wingetRoot -Filter $pattern -File -Recurse -Depth 5 -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { return $found.FullName }
        }
    }
    return $null
}

function Get-DetectedInstallSource {
    [CmdletBinding()]
    param([string]$CommandPath, [object]$RegistryRecord)

    $evidenceParts = @($CommandPath)
    if ($RegistryRecord) { $evidenceParts += @($RegistryRecord.InstallLocation, $RegistryRecord.UninstallString, $RegistryRecord.InstallSource) }
    $evidence = $evidenceParts -join ';'
    if ($evidence -match '(?i)\\scoop\\') { return 'Scoop' }
    if ($evidence -match '(?i)chocolatey|\\choco(?:latey)?\\') { return 'Chocolatey' }
    if ($evidence -match '(?i)\\Microsoft\\WinGet\\') { return 'Winget' }
    if ($RegistryRecord -and $RegistryRecord.WindowsInstaller) { return 'MSI' }
    if ($RegistryRecord) { return 'Registry (MSI/EXE)' }
    if ($CommandPath) { return 'PATH/known location (manual or ZIP)' }
    return 'NotFound'
}

function Get-SoftwareEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CatalogPath,
        [string]$AIAgentRoot
    )

    $catalog = Read-JsonFile -Path $CatalogPath
    if (-not $catalog) { throw "Software catalog not found or invalid: $CatalogPath" }
    $registry = @(Get-InstalledApplicationRecords)
    $software = [ordered]@{}

    foreach ($entry in @($catalog.software)) {
        $command = Get-FirstCommand -Name @($entry.commands)
        if ($entry.key -eq 'Python' -and $command -and $command.Path -match '(?i)\\Microsoft\\WindowsApps\\python(?:3)?\.exe$') {
            Write-BootstrapLog -Level WARN -Message "Ignoring Microsoft Store Python execution alias: $($command.Path)"
            $command = Get-FirstCommand -Name @('py.exe', 'py')
        }
        $knownPath = if ($command) { $null } else { Find-KnownExecutable -SoftwareKey $entry.key }
        if (-not $command -and $knownPath) {
            $command = [pscustomobject]@{
                Name = [IO.Path]::GetFileName($knownPath)
                Path = $knownPath
                CommandType = 'KnownLocation'
                Version = $null
            }
        }
        $record = Find-ApplicationRecord -CatalogEntry $entry -RegistryRecords $registry
        $commandPath = if ($command) { $command.Path } else { $null }
        $installLocation = if ($record -and $record.InstallLocation -and (Test-Path -LiteralPath $record.InstallLocation -ErrorAction SilentlyContinue)) {
            $record.InstallLocation
        } elseif ($commandPath) {
            Get-InstallRootFromCommand -Path $commandPath -SoftwareKey $entry.key
        } elseif ($record -and $record.DisplayIcon) {
            Split-Path -Parent ($record.DisplayIcon -replace ',\d+$', '').Trim('"')
        } else { $null }

        $reportedVersion = if ($commandPath) { Get-CommandReportedVersion -Path $commandPath -SoftwareKey $entry.key } else { $null }
        $version = if ($reportedVersion) { $reportedVersion } elseif ($record -and $record.DisplayVersion) { $record.DisplayVersion } elseif ($command) { $command.Version } else { $null }
        if (-not $version -and $commandPath) { $version = Get-ExecutableFileVersion -Path $commandPath }
        $meetsMinimum = $null
        if ($entry.minimumVersion -and $version) {
            $actualVersion = ConvertTo-VersionSafe -Value $version
            $minimumVersion = ConvertTo-VersionSafe -Value $entry.minimumVersion
            if ($actualVersion -and $minimumVersion) { $meetsMinimum = $actualVersion -ge $minimumVersion }
        }

        $source = Get-DetectedInstallSource -CommandPath $commandPath -RegistryRecord $record
        $software[$entry.key] = [ordered]@{
            displayName = $entry.displayName
            installed = [bool]($command -or $record)
            executableFound = [bool]$commandPath
            command = if ($command) { $command.Name } else { $null }
            commandPath = $commandPath
            installLocation = $installLocation
            version = $version
            minimumVersion = $entry.minimumVersion
            meetsMinimumVersion = $meetsMinimum
            detection = if ($command -and $command.CommandType -eq 'KnownLocation') { 'KnownLocation' } elseif ($command) { 'PATH' } elseif ($record) { 'Registry' } else { 'NotFound' }
            source = $source
            registryDisplayName = if ($record) { $record.DisplayName } else { $null }
            wingetId = $entry.wingetId
            required = [bool]$entry.required
            restartLikely = [bool]$entry.restartLikely
        }
    }

    $os = if ($IsWindows) {
        $windows = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        [ordered]@{
            caption = if ($windows) { $windows.Caption } else { [System.Runtime.InteropServices.RuntimeInformation]::OSDescription }
            version = if ($windows) { $windows.Version } else { [Environment]::OSVersion.VersionString }
            buildNumber = if ($windows) { $windows.BuildNumber } else { [Environment]::OSVersion.Version.Build }
            architecture = $env:PROCESSOR_ARCHITECTURE
        }
    } else {
        [ordered]@{
            caption = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
            version = [Environment]::OSVersion.VersionString
            buildNumber = $null
            architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
        }
    }

    return [ordered]@{
        schemaVersion = 1
        discoveredAt = (Get-Date).ToUniversalTime().ToString('o')
        computerName = [Environment]::MachineName
        userName = [Environment]::UserName
        aiAgentRoot = $AIAgentRoot
        os = $os
        powershell = [ordered]@{
            edition = $PSVersionTable.PSEdition
            version = $PSVersionTable.PSVersion.ToString()
            processArchitecture = [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
            elevated = Test-IsAdministrator
        }
        software = $software
    }
}
