#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-ExistingLogLocations {
    [CmdletBinding()]
    param([object[]]$ConfigurationLocations = @())

    $candidates = [System.Collections.Generic.List[object]]::new()
    function Add-LogPath {
        param([string]$Product, [string]$Path, [string]$Risk = 'Medium', [string]$Notes = '')
        if (-not $Path) { return }
        try { $normalized = Expand-NormalizedPath -Path $Path } catch { return }
        if (Test-Path -LiteralPath $normalized -ErrorAction SilentlyContinue) {
            $candidates.Add([pscustomobject]@{ product = $Product; path = $normalized; risk = $Risk; notes = $Notes })
        }
    }

    if ($env:LOCALAPPDATA) {
        Add-LogPath 'Docker' (Join-Path $env:LOCALAPPDATA 'Docker\log') 'High' 'Docker logs may contain command lines, mounted paths, and application output.'
        Add-LogPath 'Docker Desktop' (Join-Path $env:LOCALAPPDATA 'Docker Desktop\log') 'High'
    }
    if ($env:APPDATA) { Add-LogPath 'Docker' (Join-Path $env:APPDATA 'Docker\log') 'High' }
    if ($env:ProgramData) {
        Add-LogPath 'Docker Desktop' (Join-Path $env:ProgramData 'DockerDesktop\service.txt') 'High' 'Docker Desktop service diagnostics.'
    }

    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    $documents = [Environment]::GetFolderPath('MyDocuments')
    foreach ($path in @((Join-Path $documents 'Wireshark'), (Join-Path $documents 'Captures'), (Join-Path $userProfilePath 'Captures'))) {
        Add-LogPath 'Wireshark captures' $path 'High' 'Packet captures may contain credentials, payloads, and personal data.'
    }
    foreach ($path in @((Join-Path $documents 'ProcMon'), (Join-Path $userProfilePath 'ProcMon'))) {
        Add-LogPath 'ProcMon' $path 'High' 'ProcMon traces contain file, registry, process, and network metadata.'
    }
    if ($IsWindows -and $env:SystemRoot) {
        Add-LogPath 'Sysmon event log' (Join-Path $env:SystemRoot 'System32\winevt\Logs\Microsoft-Windows-Sysmon%4Operational.evtx') 'High' 'Access may require elevation; prefer bounded event export.'
    }

    foreach ($config in @($ConfigurationLocations | Where-Object product -eq 'Hermes')) {
        $base = Split-Path -Parent $config.path
        Add-LogPath 'Hermes' (Join-Path $base 'logs') 'High' 'Hermes logs may include prompts, tool output, and endpoint details.'
    }

    $historyOption = if (Get-Command Get-PSReadLineOption -ErrorAction SilentlyContinue) { Get-PSReadLineOption -ErrorAction SilentlyContinue } else { $null }
    $history = if ($historyOption) { $historyOption.HistorySavePath } else { $null }
    if ($history) { Add-LogPath 'PowerShell History' $history 'High' 'Command history can contain secrets.' }
    if ($IsWindows) {
        foreach ($policyPath in 'HKCU:\Software\Policies\Microsoft\Windows\PowerShell\Transcription', 'HKLM:\Software\Policies\Microsoft\Windows\PowerShell\Transcription') {
            $policy = Get-ItemProperty -LiteralPath $policyPath -ErrorAction SilentlyContinue
            $outputProperty = if ($policy) { $policy.PSObject.Properties['OutputDirectory'] } else { $null }
            if ($outputProperty -and $outputProperty.Value) { Add-LogPath 'PowerShell Transcripts' $outputProperty.Value 'High' 'Transcripts may contain commands, output, and secrets.' }
        }
    }

    $deduped = [ordered]@{}
    foreach ($item in $candidates) { $deduped[$item.path.ToLowerInvariant()] = $item }
    return @($deduped.Values)
}
