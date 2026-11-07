#requires -Version 7.2

Set-StrictMode -Version Latest

function Install-NpmMcpPackages {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$PackageCatalog
    )

    $npm = Get-FirstCommand -Name @('npm.cmd', 'npm')
    if (-not $npm) {
        Write-BootstrapLog -Level WARN -Message 'npm was not found; npm MCP packages will use npx fallback entries and download on first connection.'
        return [pscustomobject]@{ success = $false; mode = 'npx-fallback'; path = $null }
    }

    $prefix = Join-Path $AIAgentRoot 'MCP\Packages\npm'
    $packageJson = [ordered]@{
        name = 'ai-agent-mcp-packages'
        private = $true
        version = '1.0.0'
        description = 'Pinned MCP runtime packages managed by AI-Agent Bootstrapper.'
    }
    Save-JsonFile -InputObject $packageJson -Path (Join-Path $prefix 'package.json')
    $specs = @('filesystem', 'playwright', 'memory') | ForEach-Object {
        $item = $PackageCatalog.packages.$_
        "$($item.package)@$($item.version)"
    }

    if (-not $PSCmdlet.ShouldProcess($prefix, "Install pinned npm MCP packages: $($specs -join ', ')")) {
        return [pscustomobject]@{ success = $false; mode = 'WhatIf'; path = $prefix }
    }

    $oldSkip = $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD
    $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = '1'
    try {
        $arguments = @('install', '--prefix', $prefix, '--save-exact', '--no-audit', '--no-fund') + $specs
        $result = Invoke-LoggedCommand -FilePath $npm.Path -ArgumentList $arguments -IgnoreFailure
    } finally {
        if ($null -eq $oldSkip) { Remove-Item Env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD -ErrorAction SilentlyContinue } else { $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = $oldSkip }
    }
    return [pscustomobject]@{ success = $result.Success; mode = 'local'; path = $prefix }
}

function Install-UvMcpPackages {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$PackageCatalog
    )

    $uv = Get-FirstCommand -Name @('uv.exe', 'uv')
    if (-not $uv) {
        Write-BootstrapLog -Level WARN -Message 'uv was not found; Python MCP packages will use uvx fallback entries and download on first connection.'
        return [pscustomobject]@{ success = $false; mode = 'uvx-fallback'; path = $null; packages = @() }
    }

    $toolDirectory = Join-Path $AIAgentRoot 'MCP\Packages\uv-tools'
    $binDirectory = Join-Path $AIAgentRoot 'MCP\bin'
    $null = New-Item -ItemType Directory -Path $toolDirectory -Force
    $null = New-Item -ItemType Directory -Path $binDirectory -Force
    $oldToolDir = $env:UV_TOOL_DIR
    $oldBinDir = $env:UV_TOOL_BIN_DIR
    $env:UV_TOOL_DIR = $toolDirectory
    $env:UV_TOOL_BIN_DIR = $binDirectory
    $installed = [System.Collections.Generic.List[object]]::new()

    try {
        foreach ($name in 'windows', 'git', 'docker') {
            $item = $PackageCatalog.packages.$name
            $spec = "$($item.package)==$($item.version)"
            if (-not $PSCmdlet.ShouldProcess($spec, "Install isolated MCP tool into $toolDirectory")) {
                $installed.Add([pscustomobject]@{ name = $name; success = $false; reason = 'WhatIf' })
                continue
            }
            $arguments = @('tool', 'install', '--force')
            if ($name -eq 'windows') { $arguments += @('--python', '3.14') }
            $arguments += $spec
            $result = Invoke-LoggedCommand -FilePath $uv.Path -ArgumentList $arguments -IgnoreFailure
            $installed.Add([pscustomobject]@{ name = $name; success = $result.Success; package = $spec })
        }
    } finally {
        if ($null -eq $oldToolDir) { Remove-Item Env:UV_TOOL_DIR -ErrorAction SilentlyContinue } else { $env:UV_TOOL_DIR = $oldToolDir }
        if ($null -eq $oldBinDir) { Remove-Item Env:UV_TOOL_BIN_DIR -ErrorAction SilentlyContinue } else { $env:UV_TOOL_BIN_DIR = $oldBinDir }
    }

    return [pscustomobject]@{
        success = @($installed | Where-Object { -not $_.success }).Count -eq 0
        mode = 'local'
        path = $toolDirectory
        binPath = $binDirectory
        packages = @($installed)
    }
}

function Install-McpPackages {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][string]$PackageCatalogPath
    )

    $catalog = Read-JsonFile -Path $PackageCatalogPath
    if (-not $catalog) { throw "MCP package catalog is invalid: $PackageCatalogPath" }
    $npmResult = Install-NpmMcpPackages -AIAgentRoot $AIAgentRoot -PackageCatalog $catalog -WhatIf:$WhatIfPreference
    $uvResult = Install-UvMcpPackages -AIAgentRoot $AIAgentRoot -PackageCatalog $catalog -WhatIf:$WhatIfPreference
    $manifest = [ordered]@{
        schemaVersion = 1
        installedAt = (Get-Date).ToUniversalTime().ToString('o')
        catalogUpdated = $catalog.updated
        npm = $npmResult
        uv = $uvResult
    }
    Save-JsonFile -InputObject $manifest -Path (Join-Path $AIAgentRoot 'Config\mcp-installation.json')
    return $manifest
}
