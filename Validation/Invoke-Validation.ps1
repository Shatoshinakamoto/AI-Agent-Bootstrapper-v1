#requires -Version 7.2

Set-StrictMode -Version Latest

function New-ValidationResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'WARNING')][string]$Status,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Details,
        [string]$Remediation = ''
    )
    [pscustomobject]@{ status = $Status; category = $Category; name = $Name; details = $Details; remediation = $Remediation }
}

function Get-SoftwareFromEnvironment {
    param($Environment, [string]$Key)
    if (-not $Environment) { return $null }
    $software = if ($Environment -is [System.Collections.IDictionary]) { $Environment['software'] } else { $Environment.software }
    if (-not $software) { return $null }
    if ($software -is [System.Collections.IDictionary]) { return $software[$Key] }
    $property = $software.PSObject.Properties[$Key]
    if ($property) { return $property.Value }
    return $null
}

function Get-SoftwareRemediation {
    param([Parameter(Mandatory)][string]$Key)
    switch ($Key) {
        'Npm' { return 'Repair or reinstall Node.js LTS, open a new PowerShell session, and verify npm --version.' }
        'Npx' { return 'Repair or reinstall Node.js LTS, open a new PowerShell session, and verify npx --version.' }
        'Uvx' { return 'Repair or reinstall Astral uv and verify uvx --version.' }
        'Sysinternals' { return 'Run Install\Install-Sysinternals.ps1 or install the signed Microsoft Sysinternals Suite manually.' }
        default { return "Run Install\Install-$Key.ps1 or upgrade the component manually, then rerun validation." }
    }
}

function Invoke-AIAgentValidation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$Environment,
        [string[]]$RequiredSoftware = @('Git', 'Docker', 'Node', 'Npm', 'Npx', 'Python', 'PowerShell', 'Uv', 'Uvx', 'Sysinternals'),
        [string[]]$OptionalSoftware = @('Wireshark'),
        [string[]]$McpServers = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory')
    )

    $results = [System.Collections.Generic.List[object]]::new()
    if ($IsWindows) {
        $results.Add((New-ValidationResult PASS Platform 'Windows platform' 'Running on Windows.'))
        $buildNumber = 0
        $buildText = if ($Environment -is [System.Collections.IDictionary]) { $Environment['os']['buildNumber'] } else { $Environment.os.buildNumber }
        $null = [int]::TryParse([string]$buildText, [ref]$buildNumber)
        $caption = if ($Environment -is [System.Collections.IDictionary]) { $Environment['os']['caption'] } else { $Environment.os.caption }
        if ($buildNumber -ge 22000 -and $caption -match 'Windows 11') { $results.Add((New-ValidationResult PASS Platform 'Windows 11 build' "$caption, build $buildNumber.")) }
        else { $results.Add((New-ValidationResult FAIL Platform 'Windows 11 build' "Detected '$caption', build '$buildText'." 'Run on a supported Windows 11 workstation (build 22000 or later).')) }
    }
    else { $results.Add((New-ValidationResult FAIL Platform 'Windows platform' "Current platform is $([Environment]::OSVersion.Platform)." 'Run the bootstrapper in PowerShell 7 on Windows 11.')) }

    if (Test-Path -LiteralPath $AIAgentRoot -PathType Container) {
        $results.Add((New-ValidationResult PASS Workspace 'AI-Agent root' $AIAgentRoot))
    } else { $results.Add((New-ValidationResult FAIL Workspace 'AI-Agent root' "Missing: $AIAgentRoot" 'Re-run Bootstrap.ps1 and verify drive permissions.')) }

    foreach ($key in $RequiredSoftware) {
        $item = Get-SoftwareFromEnvironment -Environment $Environment -Key $key
        if ($item -and $item.installed -and $item.executableFound -and $item.minimumVersion -and -not $item.version) {
            $results.Add((New-ValidationResult WARNING Software $key "Executable found at $($item.commandPath), but its version could not be verified against $($item.minimumVersion)." 'Run the component version command manually and confirm it meets policy.'))
        } elseif ($item -and $item.installed -and $item.executableFound -and $item.meetsMinimumVersion -ne $false) {
            $results.Add((New-ValidationResult PASS Software $key "$($item.version) at $($item.installLocation); source=$($item.source)"))
        } elseif ($item -and $item.installed -and -not $item.executableFound) {
            $results.Add((New-ValidationResult FAIL Software $key 'An installation record was found, but no usable executable was discovered.' "$(Get-SoftwareRemediation $key) Ensure its trusted executable directory is on PATH."))
        } elseif ($item -and $item.installed) {
            $results.Add((New-ValidationResult FAIL Software $key "Detected version $($item.version), below required $($item.minimumVersion)." (Get-SoftwareRemediation $key)))
        } else {
            $results.Add((New-ValidationResult FAIL Software $key 'Not detected after installation stage.' (Get-SoftwareRemediation $key)))
        }
    }

    foreach ($key in $OptionalSoftware) {
        $item = Get-SoftwareFromEnvironment -Environment $Environment -Key $key
        if ($item -and $item.executableFound -and $item.meetsMinimumVersion -ne $false) {
            $results.Add((New-ValidationResult PASS Software $key "$($item.version) at $($item.installLocation); source=$($item.source)"))
        } else {
            $details = if ($item -and $item.installed) { 'Installed record exists, but the executable/version is not usable.' } else { 'Not detected; automatic installation was deferred for Npcap choice review.' }
            $results.Add((New-ValidationResult WARNING Software $key $details 'Run the signed Wireshark installer interactively and select approved Npcap options, then rerun validation.'))
        }
    }

    $requiredFiles = [ordered]@{
        'Environment inventory' = 'Config\environment.json'
        'Project inventory' = 'Config\projects.json'
        'Project root list' = 'Config\project-roots.json'
        'Access map' = 'Config\access-map.json'
        'Hermes MCP YAML' = 'Config\hermes-mcp.yaml'
        'Hermes MCP merge fragment' = 'Config\hermes-mcp.json'
        'Claude Desktop MCP fragment' = 'Config\claude-mcp.json'
        'Claude Code MCP fragment' = 'Config\claude-code-mcp.json'
        'Codex MCP fragment' = 'Config\codex-mcp.toml'
        'VS Code MCP fragment' = 'Config\vscode-mcp.json'
        'Gemini MCP fragment' = 'Config\gemini-mcp.json'
        'GitHub Copilot MCP fragment' = 'Config\copilot-mcp.json'
        'Cursor MCP fragment' = 'Config\cursor-mcp.json'
        'Windsurf MCP fragment' = 'Config\windsurf-mcp.json'
        'MCP client target manifest' = 'Config\mcp-client-targets.json'
        'MCP launch modes' = 'Config\mcp-launch-modes.json'
        'npm MCP package manifest' = 'Config\mcp-npm-package.json'
        'npm MCP integrity lock' = 'Config\mcp-npm-package-lock.json'
        'Python MCP repair helper' = 'Scripts\Repair-PythonMcpTools.ps1'
        'Capability prompt' = 'Hermes\system-prompt.txt'
        'Capability reference' = 'Hermes\capabilities.md'
        'Sysmon policy' = 'Config\sysmonconfig.xml'
    }
    foreach ($name in $requiredFiles.Keys) {
        $path = Join-Path $AIAgentRoot $requiredFiles[$name]
        if (Test-Path -LiteralPath $path -PathType Leaf) { $results.Add((New-ValidationResult PASS Configuration $name $path)) }
        else { $results.Add((New-ValidationResult FAIL Configuration $name "Missing: $path" 'Re-run the bootstrapper; generated configuration is safe to recreate.')) }
    }

    $claudeDesktopPath = Join-Path $AIAgentRoot 'Config\claude-mcp.json'
    if (Test-Path -LiteralPath $claudeDesktopPath -PathType Leaf) {
        try {
            $claudeDesktop = Get-Content -LiteralPath $claudeDesktopPath -Raw | ConvertFrom-Json -Depth 30
            $desktopServerNames = @($claudeDesktop.mcpServers.PSObject.Properties.Name)
            $expectedLocalNames = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'memory')
            $missingLocalNames = @($expectedLocalNames | Where-Object { $desktopServerNames -notcontains $_ })
            if ($missingLocalNames.Count -eq 0 -and $desktopServerNames -notcontains 'microsoft-learn') {
                $results.Add((New-ValidationResult PASS Configuration 'Claude Desktop transport contract' 'Six local stdio servers are present; remote Microsoft Learn is correctly excluded for connector setup.'))
            } else {
                $results.Add((New-ValidationResult FAIL Configuration 'Claude Desktop transport contract' "Missing local: $($missingLocalNames -join ', '); remote entry present: $($desktopServerNames -contains 'microsoft-learn')." 'Regenerate the Claude artifacts and add Microsoft Learn through Desktop Settings > Connectors.'))
            }
        } catch { $results.Add((New-ValidationResult FAIL Configuration 'Claude Desktop fragment JSON' $_.Exception.Message 'Regenerate Config\claude-mcp.json.')) }
    }

    $claudeCodePath = Join-Path $AIAgentRoot 'Config\claude-code-mcp.json'
    if (Test-Path -LiteralPath $claudeCodePath -PathType Leaf) {
        try {
            $claudeCode = Get-Content -LiteralPath $claudeCodePath -Raw | ConvertFrom-Json -Depth 30
            $invalidLocalTransports = @(@('windows', 'filesystem', 'git', 'docker', 'playwright', 'memory') | Where-Object { $claudeCode.mcpServers.$_.type -ne 'stdio' })
            $learn = $claudeCode.mcpServers.'microsoft-learn'
            if ($invalidLocalTransports.Count -eq 0 -and $learn.type -eq 'http' -and $learn.url -eq 'https://learn.microsoft.com/api/mcp') {
                $results.Add((New-ValidationResult PASS Configuration 'Claude Code transport contract' 'Local entries are explicit stdio and Microsoft Learn is explicit HTTP.'))
            } else {
                $results.Add((New-ValidationResult FAIL Configuration 'Claude Code transport contract' "Invalid local transports: $($invalidLocalTransports -join ', '); Microsoft Learn type/url: $($learn.type) / $($learn.url)." 'Regenerate Config\claude-code-mcp.json before merging it into .mcp.json.'))
            }
        } catch { $results.Add((New-ValidationResult FAIL Configuration 'Claude Code fragment JSON' $_.Exception.Message 'Regenerate Config\claude-code-mcp.json.')) }
    }

    $accessPath = Join-Path $AIAgentRoot 'Config\access-map.json'
    if (Test-Path -LiteralPath $accessPath) {
        try {
            $access = Get-Content -LiteralPath $accessPath -Raw | ConvertFrom-Json -Depth 30
            $driveRoots = @($access.filesystemRoots | Where-Object { $_ -match '^[A-Za-z]:[\\/]?$' })
            if ($driveRoots.Count) {
                $results.Add((New-ValidationResult WARNING Security 'Filesystem scope' "Whole-drive roots are present: $($driveRoots -join ', ')" 'Remove drive roots unless explicitly required; approve only narrow project/log roots.'))
            } else { $results.Add((New-ValidationResult PASS Security 'Filesystem scope' "$(@($access.filesystemRoots).Count) narrow root(s); no whole-drive root.")) }
            foreach ($root in @($access.filesystemRoots)) {
                if (-not (Test-Path -LiteralPath $root -PathType Container)) {
                    $results.Add((New-ValidationResult WARNING Configuration 'Filesystem root exists' "Approved root is currently unavailable: $root" 'Reconnect the drive or remove the stale root and regenerate Hermes MCP config.'))
                }
            }
        } catch { $results.Add((New-ValidationResult FAIL Configuration 'Access map JSON' $_.Exception.Message 'Delete the malformed generated file and rerun bootstrap.')) }
    }

    $manifestPath = Join-Path $AIAgentRoot 'Config\mcp-installation.json'
    if (Test-Path -LiteralPath $manifestPath) {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -Depth 20
        if ($manifest.npm.success) { $results.Add((New-ValidationResult PASS MCP 'npm MCP packages' "Pinned packages installed at $($manifest.npm.path).")) }
        else { $results.Add((New-ValidationResult WARNING MCP 'npm MCP packages' "Local install unavailable; mode=$($manifest.npm.mode)." 'Verify Node/npm and network access. Fallback may download on first MCP start.')) }
        $manifestSchema = $manifest.PSObject.Properties['schemaVersion']
        $uvPackages = if ($manifest.uv.PSObject.Properties['packages']) { @($manifest.uv.packages) } else { @() }
        $verifiedUvPackages = @($uvPackages | Where-Object {
            $_.success -and $_.PSObject.Properties['verification'] -and $_.verification.success
        })
        if ($manifest.uv.success -and $manifestSchema -and [int]$manifestSchema.Value -ge 2 -and $verifiedUvPackages.Count -eq 3) {
            $pythonSummary = @($verifiedUvPackages | ForEach-Object { "$($_.name)=Python $($_.python)" }) -join ', '
            $results.Add((New-ValidationResult PASS MCP 'Python MCP packages' "Pinned uv tools passed dependency, installed-file, startup-import, and executable verification at $($manifest.uv.path); $pythonSummary."))
        } else {
            $failedSummary = @($uvPackages | Where-Object { -not $_.success } | ForEach-Object {
                $packageReason = if ($_.PSObject.Properties['reason']) { $_.reason } else { 'verification did not succeed' }
                "$($_.name): $packageReason"
            }) -join '; '
            if (-not $failedSummary) { $failedSummary = 'installation manifest is absent, legacy, or lacks per-tool verification' }
            $repair = "Fully exit MCP clients, then run: & '$AIAgentRoot\Scripts\Repair-PythonMcpTools.ps1' -AIAgentRoot '$AIAgentRoot'"
            $results.Add((New-ValidationResult WARNING MCP 'Python MCP packages' "Managed Python tools are not fully verified (mode=$($manifest.uv.mode)): $failedSummary." $repair))
        }
    } else { $results.Add((New-ValidationResult WARNING MCP 'Package installation manifest' 'Missing; MCP package installation was skipped or interrupted.' 'Re-run without -SkipMcpInstall.')) }

    $hermes = Get-FirstCommand -Name @('hermes.exe', 'hermes.cmd', 'hermes')
    if ($hermes) { $results.Add((New-ValidationResult PASS Hermes 'Hermes CLI' $hermes.Path)) }
    else { $results.Add((New-ValidationResult WARNING Hermes 'Hermes CLI' 'Hermes was not detected on PATH.' 'Install Hermes manually or rerun with -InstallHermes -AcceptRemoteScripts after reviewing security guidance.')) }

    $hermesConfigs = @($Environment.configurations | Where-Object product -eq 'Hermes' | Where-Object { Test-Path -LiteralPath $_.path -PathType Leaf })
    if ($hermesConfigs.Count) { $results.Add((New-ValidationResult PASS Hermes 'Existing Hermes config' ($hermesConfigs.path -join ', '))) }
    else { $results.Add((New-ValidationResult WARNING Hermes 'Merged Hermes config' 'No installed Hermes config was detected or merge has not run.' "Review and run $AIAgentRoot\Hermes\Merge-HermesConfig.ps1, then /reload-mcp.")) }

    $docker = Get-FirstCommand -Name @('docker.exe', 'docker')
    if ($docker) {
        $dockerRunning = $false
        $oldPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'SilentlyContinue'
            & $docker.Path info --format '{{.ServerVersion}}' *> $null
            $dockerRunning = $LASTEXITCODE -eq 0
        } finally { $ErrorActionPreference = $oldPreference }
        if ($dockerRunning) { $results.Add((New-ValidationResult PASS Runtime 'Docker engine' 'Docker engine responded.')) }
        else { $results.Add((New-ValidationResult WARNING Runtime 'Docker engine' 'Docker CLI exists but the engine did not respond.' 'Launch Docker Desktop, complete its first-run/WSL setup, then run validation again.')) }
    }

    if ($IsWindows) {
        $sysmon = Get-Service -Name @('Sysmon', 'Sysmon64') -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($sysmon -and $sysmon.Status -eq 'Running') { $results.Add((New-ValidationResult PASS Logging 'Sysmon service' "$($sysmon.Name) is running.")) }
        else { $results.Add((New-ValidationResult WARNING Logging 'Sysmon service' 'Sysmon is not installed or running.' "Review Config\sysmonconfig.xml, then run elevated: $AIAgentRoot\Scripts\Install-Sysmon.ps1")) }
        $npcap = Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\Npcap')
        if ($npcap) { $results.Add((New-ValidationResult PASS Software 'Npcap' 'Npcap driver directory detected.')) }
        else { $results.Add((New-ValidationResult WARNING Software 'Npcap' 'Npcap was not detected.' 'Use the Wireshark installer to select Npcap options appropriate for your security policy.')) }

        $legacyPlaywrightTask = Get-ScheduledTask -TaskName 'AI-Agent Playwright MCP' -ErrorAction SilentlyContinue
        if ($legacyPlaywrightTask) {
            $results.Add((New-ValidationResult WARNING Security 'Legacy Playwright startup task' 'A redundant Playwright MCP at-logon task from an earlier preview is still registered. Hermes now owns the stdio server lifecycle.' "Stop its process if running, then remove it with: Unregister-ScheduledTask -TaskName 'AI-Agent Playwright MCP' -Confirm:`$false"))
        }
    }

    foreach ($server in $McpServers) {
        $results.Add((New-ValidationResult WARNING MCP "Hermes runtime test: $server" 'Not executed during noninteractive validation.' "After merge, run: hermes mcp test $server"))
    }
    return @($results)
}

function Show-ValidationResults {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Results)
    foreach ($result in $Results) {
        $color = switch ($result.status) {
            'PASS' { 'Green' }
            'FAIL' { 'Red' }
            default { 'Yellow' }
        }
        Write-Host ("[{0,-7}] {1,-16} {2}: {3}" -f $result.status, $result.category, $result.name, $result.details) -ForegroundColor $color
        if ($result.status -ne 'PASS' -and $result.remediation) { Write-Host "          Remediation: $($result.remediation)" -ForegroundColor DarkGray }
    }
    $pass = @($Results | Where-Object status -eq PASS).Count
    $fail = @($Results | Where-Object status -eq FAIL).Count
    $warning = @($Results | Where-Object status -eq WARNING).Count
    Write-Host "`nValidation totals: PASS=$pass FAIL=$fail WARNING=$warning" -ForegroundColor $(if ($fail) { 'Red' } elseif ($warning) { 'Yellow' } else { 'Green' })
}
