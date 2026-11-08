#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-McpCommandDetails {
    [CmdletBinding()]
    param([AllowNull()]$Result, [ValidateRange(256, 16384)][int]$MaximumLength = 4096)

    if (-not $Result) { return '' }
    $text = @($Result.Output | Where-Object { $null -ne $_ }) -join "`n"
    if ($text.Length -le $MaximumLength) { return $text }
    return "...$($text.Substring($text.Length - $MaximumLength))"
}

function ConvertTo-UvToolEnvironmentName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$PackageName)

    # uv uses the normalized distribution name for its tool environment folder.
    return ([regex]::Replace($PackageName.Trim().ToLowerInvariant(), '[-_.]+', '-'))
}

function Get-UvToolPythonPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ToolDirectory,
        [Parameter(Mandatory)][string]$PackageName
    )

    $environmentName = ConvertTo-UvToolEnvironmentName -PackageName $PackageName
    $environmentPath = Join-Path $ToolDirectory $environmentName
    $candidates = @(
        (Join-Path $environmentPath 'Scripts\python.exe'),
        (Join-Path $environmentPath 'bin\python'),
        (Join-Path $environmentPath 'bin\python3')
    )
    $match = $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ($match) { return [string]$match }
    return $null
}

function Test-UvMcpExecutable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ExecutablePath,
        [Parameter(Mandatory)][string]$ToolDirectory,
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*$')][string]$EntrypointModule,
        [ValidateRange(1000, 60000)][int]$TimeoutMilliseconds = 10000
    )

    # Console entrypoints for MCP servers normally block on stdio, and Docker's
    # real main function can require a running daemon. Inject a temporary module
    # with a no-op main to test the generated launcher and its interpreter without
    # starting a second server or touching an external service. The real package
    # imports are tested separately in the isolated interpreter probe below.
    $probeRoot = Join-Path $ToolDirectory ".bootstrap-executable-probe-$([guid]::NewGuid().ToString('N'))"
    $moduleParts = @($EntrypointModule -split '\.')
    if (-not $moduleParts.Count) {
        return [pscustomobject]@{ Success = $false; ExitCode = -1; Output = @('No console entrypoint module was provided.') }
    }
    $moduleDirectory = $probeRoot
    try {
        $null = New-Item -ItemType Directory -Path $probeRoot -Force
        if ($moduleParts.Count -gt 1) {
            foreach ($part in $moduleParts[0..($moduleParts.Count - 2)]) {
                $moduleDirectory = Join-Path $moduleDirectory $part
                $null = New-Item -ItemType Directory -Path $moduleDirectory -Force
                Set-Content -LiteralPath (Join-Path $moduleDirectory '__init__.py') -Value '' -Encoding utf8
            }
        }
        $modulePath = Join-Path $moduleDirectory "$($moduleParts[-1]).py"
        Set-Content -LiteralPath $modulePath -Value "def main():`n    return 0`n" -Encoding utf8

        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $ExecutablePath
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.Environment['PYTHONPATH'] = $probeRoot
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        try {
            if (-not $process.Start()) {
                return [pscustomobject]@{ Success = $false; ExitCode = -1; Output = @('The managed executable process did not start.') }
            }
            $stdoutTask = $process.StandardOutput.ReadToEndAsync()
            $stderrTask = $process.StandardError.ReadToEndAsync()
            $timedOut = -not $process.WaitForExit($TimeoutMilliseconds)
            if ($timedOut) {
                try { $process.Kill($true) } catch { $process.Kill() }
                $process.WaitForExit()
            } else {
                # The parameterless overload flushes asynchronous stream events.
                $process.WaitForExit()
            }
            $stdout = $stdoutTask.GetAwaiter().GetResult()
            $stderr = $stderrTask.GetAwaiter().GetResult()
            $output = [System.Collections.Generic.List[string]]::new()
            if ($stdout) { $null = $output.Add($stdout.TrimEnd()) }
            if ($stderr) { $null = $output.Add($stderr.TrimEnd()) }
            if ($timedOut) { $null = $output.Add("Managed executable did not finish its no-op probe within $TimeoutMilliseconds ms and was terminated.") }
            $exitCode = if ($timedOut) { -1 } else { $process.ExitCode }
            return [pscustomobject]@{ Success = [bool](-not $timedOut -and $exitCode -eq 0); ExitCode = $exitCode; Output = @($output) }
        } finally {
            $process.Dispose()
        }
    } catch {
        return [pscustomobject]@{ Success = $false; ExitCode = -1; Output = @($_.Exception.Message) }
    } finally {
        Remove-Item -LiteralPath $probeRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-UvMcpTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$UvPath,
        [Parameter(Mandatory)][string]$ToolDirectory,
        [Parameter(Mandatory)][string]$BinDirectory,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Package,
        [scriptblock]$ExecutableProbe
    )

    $environmentName = ConvertTo-UvToolEnvironmentName -PackageName $Package.package
    $environmentPath = Join-Path $ToolDirectory $environmentName
    $executableExtension = if ($IsWindows) { '.exe' } else { '' }
    $executablePath = Join-Path $BinDirectory "$($Package.executable)$executableExtension"
    $pythonPath = Get-UvToolPythonPath -ToolDirectory $ToolDirectory -PackageName $Package.package
    $executablePresent = Test-Path -LiteralPath $executablePath -PathType Leaf
    $pythonPresent = $null -ne $pythonPath

    if (-not $executablePresent -or -not $pythonPresent) {
        $missing = @()
        if (-not $executablePresent) { $missing += "executable '$executablePath'" }
        if (-not $pythonPresent) { $missing += "tool interpreter under '$environmentPath'" }
        return [pscustomobject][ordered]@{
            success = $false
            environmentPath = $environmentPath
            pythonPath = $pythonPath
            executablePath = $executablePath
            dependencyCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because managed tool files are missing.' }
            startupCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because managed tool files are missing.' }
            executableCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because managed tool files are missing.' }
            reason = "Missing $($missing -join ' and ')."
        }
    }

    # Metadata consistency catches absent transitive packages even when the console
    # launcher itself was written successfully (the failure mode seen with click,
    # anyio, and annotated-types in partially populated uv environments).
    $dependencyResult = Invoke-LoggedCommand -FilePath $UvPath -ArgumentList @(
        '--no-config', 'pip', 'check', '--python', $pythonPath
    ) -IgnoreFailure -Quiet

    $startupImports = @($Package.startupImports | Where-Object { $_ })
    $probeScript = @'
import importlib
import importlib.metadata
import json
import sys

distribution, expected_version, expected_python, *modules = sys.argv[1:]
actual_version = importlib.metadata.version(distribution)
if actual_version != expected_version:
    raise RuntimeError(f"{distribution} version is {actual_version}; expected {expected_version}")
actual_python = f"{sys.version_info.major}.{sys.version_info.minor}"
if actual_python != expected_python:
    raise RuntimeError(f"tool Python is {actual_python}; expected {expected_python}")
installed = list(importlib.metadata.distributions())
missing_files = []
for installed_distribution in installed:
    for relative_path in installed_distribution.files or ():
        if not installed_distribution.locate_file(relative_path).exists():
            missing_files.append(f"{installed_distribution.metadata['Name']}:{relative_path}")
            if len(missing_files) >= 20:
                break
    if len(missing_files) >= 20:
        break
if missing_files:
    raise RuntimeError("installed wheel files are missing: " + ", ".join(missing_files))
for module in modules:
    importlib.import_module(module)
print(json.dumps({"distribution": distribution, "version": actual_version, "python": actual_python, "installedDistributions": len(installed), "imports": modules}))
'@
    $startupArguments = @(
        '-I', '-c', $probeScript, $Package.package, $Package.version, $Package.toolPython
    ) + $startupImports
    $startupResult = Invoke-LoggedCommand -FilePath $pythonPath -ArgumentList $startupArguments -IgnoreFailure -Quiet
    $executableResult = if ($startupImports.Count -and $ExecutableProbe) {
        & $ExecutableProbe $executablePath $ToolDirectory $startupImports[0]
    } elseif ($startupImports.Count) {
        Test-UvMcpExecutable -ExecutablePath $executablePath -ToolDirectory $ToolDirectory -EntrypointModule $startupImports[0]
    } else {
        [pscustomobject]@{ Success = $false; ExitCode = -1; Output = @('No startup import is available for the executable probe.') }
    }

    $success = $dependencyResult.Success -and $startupResult.Success -and $executableResult.Success
    $reason = if ($success) {
        'Dependency metadata, installed wheel files, exact package/interpreter versions, startup imports, and managed executable are valid.'
    } elseif (-not $dependencyResult.Success) {
        'uv pip check found a missing or incompatible runtime dependency.'
    } elseif (-not $startupResult.Success) {
        'The isolated startup import probe failed.'
    } else {
        'The managed console executable probe failed.'
    }
    return [pscustomobject][ordered]@{
        success = $success
        environmentPath = $environmentPath
        pythonPath = $pythonPath
        executablePath = $executablePath
        dependencyCheck = [ordered]@{
            success = $dependencyResult.Success
            exitCode = $dependencyResult.ExitCode
            details = Get-McpCommandDetails -Result $dependencyResult
        }
        startupCheck = [ordered]@{
            success = $startupResult.Success
            exitCode = $startupResult.ExitCode
            imports = $startupImports
            details = Get-McpCommandDetails -Result $startupResult
        }
        executableCheck = [ordered]@{
            success = $executableResult.Success
            exitCode = $executableResult.ExitCode
            entrypointModule = if ($startupImports.Count) { $startupImports[0] } else { $null }
            details = Get-McpCommandDetails -Result $executableResult
        }
        reason = $reason
    }
}

function Install-NpmMcpPackages {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$PackageCatalog
    )

    $npm = Get-FirstCommand -Name @('npm.cmd', 'npm')
    $node = Get-FirstCommand -Name @('node.exe', 'node')
    if (-not $npm -or -not $node) {
        Write-BootstrapLog -Level WARN -Message 'Node.js/npm was not found; npm MCP packages will use npx fallback entries and may still be unavailable.'
        return [pscustomobject]@{ success = $false; mode = 'npx-fallback'; path = $null }
    }
    $nodeVersionResult = Invoke-LoggedCommand -FilePath $node.Path -ArgumentList @('--version') -IgnoreFailure -Quiet
    $nodeVersion = ConvertTo-VersionSafe -Value (@($nodeVersionResult.Output) -join ' ')
    if (-not $nodeVersion -or $nodeVersion.Major -lt 24) {
        Write-BootstrapLog -Level WARN -Message "Node.js 24+ is required by the pinned Filesystem and Memory MCP packages; detected '$nodeVersion'."
        return [pscustomobject]@{ success = $false; mode = 'node-version-unsupported'; path = $null }
    }

    $prefix = Join-Path $AIAgentRoot 'MCP\Packages\npm'
    $managedPackage = Join-Path $AIAgentRoot 'Config\mcp-npm-package.json'
    $managedLock = Join-Path $AIAgentRoot 'Config\mcp-npm-package-lock.json'
    if (-not (Test-Path -LiteralPath $managedPackage -PathType Leaf) -or -not (Test-Path -LiteralPath $managedLock -PathType Leaf)) {
        Write-BootstrapLog -Level WARN -Message 'The integrity-pinned npm package manifest/lock is missing; refusing an unlocked MCP install.'
        return [pscustomobject]@{ success = $false; mode = 'lock-missing'; path = $prefix }
    }
    $packageDefinition = Read-JsonFile -Path $managedPackage
    if (-not $packageDefinition -or -not $packageDefinition.dependencies) { throw 'Managed npm package manifest is invalid.' }
    $specs = @('filesystem', 'playwright', 'memory') | ForEach-Object {
        $item = $PackageCatalog.packages.$_
        $dependencyProperty = $packageDefinition.dependencies.PSObject.Properties[$item.package]
        if (-not $dependencyProperty) { throw "npm lock manifest is missing $($item.package)." }
        $lockedVersion = $dependencyProperty.Value
        if ($lockedVersion -ne $item.version) { throw "npm lock manifest mismatch for $($item.package): catalog=$($item.version), manifest=$lockedVersion" }
        "$($item.package)@$($item.version)"
    }

    if (-not $PSCmdlet.ShouldProcess($prefix, "Install integrity-locked npm MCP packages: $($specs -join ', ')")) {
        return [pscustomobject]@{ success = $false; mode = 'WhatIf'; path = $prefix }
    }
    $null = New-Item -ItemType Directory -Path $prefix -Force
    Copy-Item -LiteralPath $managedPackage -Destination (Join-Path $prefix 'package.json') -Force
    Copy-Item -LiteralPath $managedLock -Destination (Join-Path $prefix 'package-lock.json') -Force

    $oldSkip = $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD
    $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = '1'
    try {
        $arguments = @('ci', '--prefix', $prefix, '--ignore-scripts', '--no-audit', '--no-fund')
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
        Write-BootstrapLog -Level WARN -Message 'uv was not found; Python MCP packages will use exact-version uvx fallback entries and download on first connection.'
        return [pscustomobject]@{ success = $false; mode = 'uvx-fallback'; path = $null; packages = @() }
    }
    $uvVersionResult = Invoke-LoggedCommand -FilePath $uv.Path -ArgumentList @('--version') -IgnoreFailure -Quiet
    $uvVersion = ConvertTo-VersionSafe -Value (@($uvVersionResult.Output) -join ' ')
    if (-not $uvVersion -or $uvVersion -lt [version]'0.9.0') {
        Write-BootstrapLog -Level WARN -Message "uv 0.9.0+ is required for deterministic Python MCP repair and verification; detected '$uvVersion'."
        return [pscustomobject]@{ success = $false; mode = 'uv-version-unsupported'; path = $null; version = [string]$uvVersion; packages = @() }
    }
    $cutoffProperty = $PackageCatalog.PSObject.Properties['pythonResolutionCutoff']
    $parsedCutoff = [DateTimeOffset]::MinValue
    if (-not $cutoffProperty -or -not [DateTimeOffset]::TryParse([string]$cutoffProperty.Value, [ref]$parsedCutoff)) {
        Write-BootstrapLog -Level WARN -Message 'The MCP catalog is missing a valid Python dependency resolution cutoff; refusing a time-variable uv install.'
        return [pscustomobject]@{ success = $false; mode = 'catalog-invalid'; path = $null; version = [string]$uvVersion; packages = @() }
    }
    $resolutionCutoff = [string]$cutoffProperty.Value

    $toolDirectory = Join-Path $AIAgentRoot 'MCP\Packages\uv-tools'
    $binDirectory = Join-Path $AIAgentRoot 'MCP\bin'
    $oldToolDir = $env:UV_TOOL_DIR
    $oldBinDir = $env:UV_TOOL_BIN_DIR
    $env:UV_TOOL_DIR = $toolDirectory
    $env:UV_TOOL_BIN_DIR = $binDirectory
    $installed = [System.Collections.Generic.List[object]]::new()

    try {
        foreach ($name in 'windows', 'git', 'docker') {
            $item = $PackageCatalog.packages.$name
            $spec = "$($item.package)==$($item.version)"
            if (-not $PSCmdlet.ShouldProcess($spec, "Clean-reinstall and verify isolated MCP tool in $toolDirectory with Python $($item.toolPython)")) {
                $installed.Add([pscustomobject][ordered]@{
                    name = $name; package = $spec; python = $item.toolPython; success = $false; reason = 'WhatIf'
                })
                continue
            }
            $null = New-Item -ItemType Directory -Path $toolDirectory -Force
            $null = New-Item -ItemType Directory -Path $binDirectory -Force

            # --reinstall repairs a partially populated existing environment;
            # --no-cache avoids reusing a damaged wheel cache; --no-config keeps
            # unrelated project/user uv files from changing this managed install;
            # --exclude-newer prevents transitive dependency drift after catalog review.
            $arguments = @(
                '--no-config', 'tool', 'install', '--force', '--reinstall', '--refresh', '--no-cache',
                '--exclude-newer', $resolutionCutoff, '--python', $item.toolPython, $spec
            )
            $installResult = Invoke-LoggedCommand -FilePath $uv.Path -ArgumentList $arguments -IgnoreFailure
            $verification = if ($installResult.Success) {
                Test-UvMcpTool -UvPath $uv.Path -ToolDirectory $toolDirectory -BinDirectory $binDirectory -Name $name -Package $item
            } else {
                [pscustomobject][ordered]@{
                    success = $false
                    environmentPath = Join-Path $toolDirectory (ConvertTo-UvToolEnvironmentName -PackageName $item.package)
                    pythonPath = $null
                    executablePath = Join-Path $binDirectory "$($item.executable)$(if ($IsWindows) { '.exe' } else { '' })"
                    dependencyCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because uv tool install failed.' }
                    startupCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because uv tool install failed.' }
                    executableCheck = [ordered]@{ success = $false; exitCode = $null; details = 'Not run because uv tool install failed.' }
                    reason = 'uv tool install failed.'
                }
            }
            $packageSuccess = $installResult.Success -and $verification.success
            if (-not $packageSuccess) {
                Write-BootstrapLog -Level WARN -Message "Python MCP tool '$name' is not healthy after clean reinstall: $($verification.reason)"
            }
            $installed.Add([pscustomobject][ordered]@{
                name = $name
                package = $spec
                python = $item.toolPython
                success = $packageSuccess
                install = [ordered]@{
                    success = $installResult.Success
                    exitCode = $installResult.ExitCode
                    details = Get-McpCommandDetails -Result $installResult
                }
                verification = $verification
                reason = if ($packageSuccess) { 'Clean reinstall and verification succeeded.' } else { $verification.reason }
            })
        }
    } finally {
        if ($null -eq $oldToolDir) { Remove-Item Env:UV_TOOL_DIR -ErrorAction SilentlyContinue } else { $env:UV_TOOL_DIR = $oldToolDir }
        if ($null -eq $oldBinDir) { Remove-Item Env:UV_TOOL_BIN_DIR -ErrorAction SilentlyContinue } else { $env:UV_TOOL_BIN_DIR = $oldBinDir }
    }

    return [pscustomobject][ordered]@{
        success = @($installed | Where-Object { -not $_.success }).Count -eq 0
        mode = 'local-verified'
        path = $toolDirectory
        binPath = $binDirectory
        uvVersion = [string]$uvVersion
        resolutionCutoff = $resolutionCutoff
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
        schemaVersion = 2
        installedAt = (Get-Date).ToUniversalTime().ToString('o')
        catalogUpdated = $catalog.updated
        npm = $npmResult
        uv = $uvResult
    }
    Save-JsonFile -InputObject $manifest -Path (Join-Path $AIAgentRoot 'Config\mcp-installation.json') -Depth 40
    return $manifest
}
