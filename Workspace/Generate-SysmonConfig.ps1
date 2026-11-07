#requires -Version 7.2

Set-StrictMode -Version Latest

function New-SysmonConfiguration {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][string]$RepositoryRoot
    )

    $template = Join-Path $RepositoryRoot 'Templates\Sysmon\sysmonconfig.xml'
    $destination = Join-Path $AIAgentRoot 'Config\sysmonconfig.xml'
    if (-not (Test-Path -LiteralPath $template -PathType Leaf)) { throw "Sysmon template not found: $template" }
    $escapedRoot = [Security.SecurityElement]::Escape($AIAgentRoot.TrimEnd('\') + '\')
    $content = (Get-Content -LiteralPath $template -Raw).Replace('{{AI_AGENT_ROOT}}', $escapedRoot)
    if ($PSCmdlet.ShouldProcess($destination, 'Generate machine-specific Sysmon starter policy')) {
        Set-Content -LiteralPath $destination -Value $content -Encoding utf8
    }
    return $destination
}
