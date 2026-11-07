#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-AIAgentRootFromScript {
    [CmdletBinding()]
    param([string]$RequestedRoot, [string]$ScriptRoot = $PSScriptRoot)
    if ($RequestedRoot) { return [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($RequestedRoot)) }
    return Split-Path $ScriptRoot -Parent
}

function Find-SysinternalsExecutable {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Name)

    foreach ($candidate in $Name) {
        $command = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) { return $command.Source }
    }
    $roots = @(
        (Join-Path $env:ProgramFiles 'Sysinternals'),
        (Join-Path $env:ProgramFiles 'Sysinternals Suite'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
    foreach ($root in $roots) {
        foreach ($candidate in $Name) {
            $match = Get-ChildItem -LiteralPath $root -Filter $candidate -File -Recurse -Depth 4 -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($match) { return $match.FullName }
        }
    }
    return $null
}

function Assert-Administrator {
    [CmdletBinding()]
    param([string]$Operation = 'This operation')
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "$Operation requires an elevated PowerShell window (Run as administrator)."
    }
}
