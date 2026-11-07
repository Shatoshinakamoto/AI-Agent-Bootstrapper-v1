#requires -Version 7.2

Set-StrictMode -Version Latest

function Install-WingetPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$DisplayName,
        [string]$Source,
        [switch]$Upgrade
    )

    $winget = Get-FirstCommand -Name @('winget.exe', 'winget')
    if (-not $winget) { throw "winget is required to install $DisplayName but was not found. Install App Installer from Microsoft Store." }
    $verbs = if ($Upgrade) { @('upgrade', 'install') } else { @('install') }
    $operation = if ($Upgrade) { 'upgrade, falling back to install when the existing package is not managed by Winget' } else { 'install' }
    if (-not $PSCmdlet.ShouldProcess($DisplayName, "$operation with Winget package $Id")) { return $false }

    $installInProgressExitCode = -1978334974 # 0x8A150102
    $noApplicationsFoundExitCode = -1978335212 # 0x8A150014
    $lastResult = $null
    foreach ($verb in $verbs) {
        $arguments = @(
            $verb, '--id', $Id, '--exact', '--silent',
            '--accept-package-agreements', '--accept-source-agreements',
            '--disable-interactivity'
        )
        if ($Source) { $arguments += @('--source', $Source) }
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $lastResult = Invoke-LoggedCommand -FilePath $winget.Path -ArgumentList $arguments -AllowedExitCode @(0, -1978335189) -IgnoreFailure
            if ($lastResult.Success) { break }
            if ($lastResult.ExitCode -eq $installInProgressExitCode -and $attempt -lt 3) {
                Write-BootstrapLog -Level WARN -Message "Another installer is active while processing $DisplayName. Retrying in 15 seconds (attempt $($attempt + 1) of 3)."
                Start-Sleep -Seconds 15
                continue
            }
            break
        }
        if ($lastResult.Success) {
            Update-ProcessPath
            Write-BootstrapLog -Level SUCCESS -Message "$DisplayName installation completed or was already satisfied."
            return $true
        }
        if ($verb -eq 'upgrade' -and $lastResult.ExitCode -eq $noApplicationsFoundExitCode) {
            Write-BootstrapLog -Level WARN -Message "Winget does not recognize the detected $DisplayName installation. Falling back to a package install."
            continue
        }
        break
    }

    $exitCode = if ($lastResult) { $lastResult.ExitCode } else { 'unknown' }
    Write-BootstrapLog -Level WARN -Message "Winget could not install $DisplayName ($Id). Exit code: $exitCode. Review the bootstrap log."
    return $false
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
        $usedFallback = $false
        $fallbackProperty = $entry.PSObject.Properties['wingetFallback']
        if (-not $success -and $fallbackProperty -and $fallbackProperty.Value) {
            $fallback = $fallbackProperty.Value
            if ($fallback.id -and $fallback.source) {
                $usedFallback = $true
                Write-BootstrapLog -Level WARN -Message "Trying the signed $($fallback.source) fallback for $($entry.displayName): $($fallback.id)."
                $success = Install-WingetPackage -Id $fallback.id -Source $fallback.source -DisplayName $entry.displayName -WhatIf:$WhatIfPreference
            }
        }
        $action = if ($usedFallback) { 'FallbackInstall' } elseif ($upgrade) { 'UpgradeOrRepair' } else { 'Install' }
        $results.Add([pscustomobject]@{ key = $key; action = $action; success = [bool]$success; reason = if ($success) { 'Completed' } else { 'FailedOrDeclined' } })
    }
    return @($results)
}
