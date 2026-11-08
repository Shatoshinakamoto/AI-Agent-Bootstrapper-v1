#requires -Version 7.2

Set-StrictMode -Version Latest

function New-AIAgentWorkspace {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][string]$RepositoryRoot
    )

    $relativeDirectories = @(
        'Config', 'MCP', 'MCP\Packages', 'MCP\bin', 'MCP\Filesystem', 'MCP\Git',
        'MCP\Docker', 'MCP\Windows', 'MCP\Playwright', 'MCP\Memory',
        'Logs', 'Logs\Bootstrap', 'Logs\PowerShell', 'Logs\ProcMon', 'Logs\Sysmon',
        'Logs\Docker', 'Logs\Playwright', 'Logs\Validation', 'Logs\Hermes',
        'Scripts', 'Modules', 'Discovery', 'Validation', 'Reports', 'Docs',
        'Workspace', 'Workspace\CurrentIssues', 'Workspace\KnownFixes',
        'Workspace\Sessions', 'Backups', 'Hermes', 'Cache', 'Templates'
    )

    if ($PSCmdlet.ShouldProcess($AIAgentRoot, 'Create AI-Agent workspace')) {
        foreach ($relative in $relativeDirectories) {
            $path = Join-Path $AIAgentRoot $relative
            if (-not (Test-Path -LiteralPath $path -PathType Container)) {
                $null = New-Item -ItemType Directory -Path $path -Force
            }
        }

        foreach ($sourceDirectory in 'Scripts', 'Modules', 'Discovery', 'Validation', 'Reports', 'Docs', 'Templates', 'Hermes', 'MCP') {
            Copy-DirectoryContent -Source (Join-Path $RepositoryRoot $sourceDirectory) -Destination (Join-Path $AIAgentRoot $sourceDirectory)
        }
        foreach ($configFile in 'mcp-packages.json', 'mcp-npm-package.json', 'mcp-npm-package-lock.json', 'software-catalog.json') {
            Copy-Item -LiteralPath (Join-Path $RepositoryRoot "Config\$configFile") -Destination (Join-Path $AIAgentRoot "Config\$configFile") -Force
        }
    }

    return [ordered]@{
        root = $AIAgentRoot
        config = Join-Path $AIAgentRoot 'Config'
        mcp = Join-Path $AIAgentRoot 'MCP'
        logs = Join-Path $AIAgentRoot 'Logs'
        scripts = Join-Path $AIAgentRoot 'Scripts'
        workspace = Join-Path $AIAgentRoot 'Workspace'
        backups = Join-Path $AIAgentRoot 'Backups'
        hermes = Join-Path $AIAgentRoot 'Hermes'
    }
}
