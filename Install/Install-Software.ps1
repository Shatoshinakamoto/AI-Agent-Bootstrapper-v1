#requires -Version 7.2

Set-StrictMode -Version Latest

function Install-WingetPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$DisplayName,
        [switch]$Upgrade
    )

    $winget = Get-FirstCommand -Name @('winget.exe', 'winget')
    if (-not $winget) { throw "winget is required to install $DisplayName but was not found. Install App Installer from Microsoft Store." }
    $verb = if ($Upgrade) { 'upgrade' } else { 'install' }
    if (-not $PSCmdlet.ShouldProcess($DisplayName, "$verb with winget package $Id")) { return $false }

    $arguments = @(
        $verb, '--id', $Id, '--exact', '--silent',
        '--accept-package-agreements', '--accept-source-agreements',
        '--disable-interactivity'
    )
    $result = Invoke-LoggedCommand -FilePath $winget.Path -ArgumentList $arguments -AllowedExitCode @(0, -1978335189) -IgnoreFailure
    if (-not $result.Success) {
        Write-BootstrapLog -Level WARN -Message "winget could not install $DisplayName ($Id). Exit code: $($result.ExitCode). Review the bootstrap log."
        return $false
    }
    Update-ProcessPath
    Write-BootstrapLog -Level SUCCESS -Message "$DisplayName installation completed or was already satisfied."
    return $true
}

function Install-MissingSoftware {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$CatalogPath,
        [Parameter(Mandatory)]$Environment,
        [string[]]$Include = @('Git', 'PowerShell', 'Python', 'Node', 'Docker', 'Wireshark', 'Sysinternals', 'Uv')
    )

    if (-not $IsWindows) { throw 'Software installation is supported only on Windows.' }
    $catalog = Read-JsonFile -Path $CatalogPath
    $results = [System.Collections.Generic.List[object]]::new()

    foreach ($key in $Include) {
        $entry = $catalog.software | Where-Object key -eq $key | Select-Object -First 1
        if (-not $entry) { continue }
        $softwareState = if ($Environment -is [System.Collections.IDictionary]) { $Environment['software'] } else { $Environment.software }
        $state = if ($softwareState -is [System.Collections.IDictionary]) { $softwareState[$key] } else {
            $property = $softwareState.PSObject.Properties[$key]
            if ($property) { $property.Value } else { $null }
        }
        if ($state -and $state.installed -and $state.executableFound -and $state.meetsMinimumVersion -ne $false) {
            Write-BootstrapLog -Level INFO -Message "$($entry.displayName) already detected at $($state.installLocation)."
            $results.Add([pscustomobject]@{ key = $key; action = 'Skipped'; success = $true; reason = 'AlreadyInstalled' })
            continue
        }
        if (-not $entry.wingetId) {
            Write-BootstrapLog -Level WARN -Message "$($entry.displayName) is missing but has no standalone winget package in the catalog."
            $results.Add([pscustomobject]@{ key = $key; action = 'Skipped'; success = $false; reason = 'NoInstaller' })
            continue
        }

        $upgrade = [bool]($state -and $state.installed)
        $success = Install-WingetPackage -Id $entry.wingetId -DisplayName $entry.displayName -Upgrade:$upgrade -WhatIf:$WhatIfPreference
        $action = if ($upgrade) { 'UpgradeOrRepair' } else { 'Install' }
        $results.Add([pscustomobject]@{ key = $key; action = $action; success = [bool]$success; reason = if ($success) { 'Completed' } else { 'FailedOrDeclined' } })
    }
    return @($results)
}
