#requires -Version 7.2

Set-StrictMode -Version Latest

function Install-HermesAgent {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [switch]$IncludeDesktop,
        [switch]$AcceptRemoteScript,
        [ValidateSet('stable', 'main')][string]$Channel = 'stable'
    )

    if (-not $IsWindows) { throw 'The native Hermes installer in this bootstrapper is Windows-only.' }
    if (Get-FirstCommand -Name @('hermes.exe', 'hermes.cmd', 'hermes')) {
        Write-BootstrapLog -Level INFO -Message 'Hermes is already available on PATH; installation skipped.'
        return [pscustomobject]@{ success = $true; action = 'Skipped'; reason = 'AlreadyInstalled' }
    }
    if (-not $AcceptRemoteScript) {
        Write-BootstrapLog -Level WARN -Message 'Hermes installation requires executing the official Nous Research installer. Re-run with -AcceptRemoteScripts after reviewing Docs/SECURITY.md.'
        return [pscustomobject]@{ success = $false; action = 'Skipped'; reason = 'RemoteScriptNotApproved' }
    }

    $uri = 'https://hermes-agent.nousresearch.com/install.ps1'
    $cache = Join-Path $AIAgentRoot 'Cache\hermes-install.ps1'
    if ($PSCmdlet.ShouldProcess($uri, "Download and execute the official Hermes installer ($Channel channel)")) {
        Invoke-WebRequest -Uri $uri -OutFile $cache -UseBasicParsing
        $hash = Get-FileSha256 -Path $cache
        Write-BootstrapLog -Level INFO -Message "Downloaded Hermes installer SHA-256: $hash"
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $cache, '-NonInteractive', '-Channel', $Channel)
        if ($IncludeDesktop) { $arguments += '-IncludeDesktop' }
        $pwshCommand = Get-FirstCommand -Name @('pwsh.exe', 'pwsh')
        if (-not $pwshCommand) { throw 'PowerShell 7 is required before installing Hermes.' }
        $result = Invoke-LoggedCommand -FilePath $pwshCommand.Path -ArgumentList $arguments -IgnoreFailure
        Update-ProcessPath
        return [pscustomobject]@{ success = $result.Success; action = 'Install'; reason = if ($result.Success) { 'Installed' } else { 'InstallerFailed' }; installerSha256 = $hash }
    }
    return [pscustomobject]@{ success = $false; action = 'Skipped'; reason = 'WhatIfOrDeclined' }
}
