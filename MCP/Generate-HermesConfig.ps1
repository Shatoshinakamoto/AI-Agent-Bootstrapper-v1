#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-EnvironmentSoftwareItem {
    [CmdletBinding()]
    param([object]$Environment, [Parameter(Mandatory)][string]$Name)
    if (-not $Environment) { return $null }
    $software = if ($Environment -is [System.Collections.IDictionary]) { $Environment['software'] } else { $Environment.software }
    if (-not $software) { return $null }
    if ($software -is [System.Collections.IDictionary]) { return $software[$Name] }
    $property = $software.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Test-VerifiedUvMcpTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Package
    )

    $manifestPath = Join-Path $AIAgentRoot 'Config\mcp-installation.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return $false }
    try { $manifest = Read-JsonFile -Path $manifestPath } catch { return $false }
    if (-not $manifest) { return $false }
    $schemaProperty = $manifest.PSObject.Properties['schemaVersion']
    $uvProperty = $manifest.PSObject.Properties['uv']
    if (-not $schemaProperty -or [int]$schemaProperty.Value -lt 2 -or -not $uvProperty -or -not $uvProperty.Value) { return $false }
    $packagesProperty = $uvProperty.Value.PSObject.Properties['packages']
    if (-not $packagesProperty) { return $false }
    $record = @($packagesProperty.Value | Where-Object { $_.name -eq $Name } | Select-Object -First 1)
    if ($record.Count -ne 1) { return $false }
    $successProperty = $record[0].PSObject.Properties['success']
    $packageProperty = $record[0].PSObject.Properties['package']
    $pythonProperty = $record[0].PSObject.Properties['python']
    $verificationProperty = $record[0].PSObject.Properties['verification']
    if (-not $successProperty -or -not $packageProperty -or -not $pythonProperty -or -not $verificationProperty -or -not $verificationProperty.Value) { return $false }
    $verificationSuccessProperty = $verificationProperty.Value.PSObject.Properties['success']
    if (-not $verificationSuccessProperty) { return $false }
    $expectedSpec = "$($Package.package)==$($Package.version)"
    return [bool](
        $successProperty.Value -and
        $packageProperty.Value -eq $expectedSpec -and
        $pythonProperty.Value -eq $Package.toolPython -and
        $verificationSuccessProperty.Value
    )
}

function New-PythonMcpLaunch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$Package,
        [Parameter(Mandatory)][string]$Name,
        [object]$Environment,
        [string[]]$AdditionalArguments = @()
    )

    $extension = if ($IsWindows) { '.exe' } else { '' }
    $localExecutable = Join-Path $AIAgentRoot "MCP\bin\$($Package.executable)$extension"
    $verified = Test-VerifiedUvMcpTool -AIAgentRoot $AIAgentRoot -Name $Name -Package $Package
    if ((Test-Path -LiteralPath $localExecutable -PathType Leaf) -and $verified) {
        return [ordered]@{ command = $localExecutable; args = @($AdditionalArguments); launchMode = 'local-uv-tool' }
    }
    $uvxItem = Get-EnvironmentSoftwareItem -Environment $Environment -Name 'Uvx'
    $uvx = if ($uvxItem -and $uvxItem.commandPath) { $uvxItem.commandPath } else { 'uvx' }
    return [ordered]@{
        command = $uvx
        args = @("$($Package.package)==$($Package.version)") + @($AdditionalArguments)
        launchMode = 'uvx-fallback'
    }
}

function New-NodeMcpLaunch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$Package,
        [object]$Environment,
        [string[]]$AdditionalArguments = @()
    )

    $localEntry = Join-Path (Join-Path $AIAgentRoot 'MCP\Packages\npm\node_modules') ($Package.entrypoint -replace '/', [IO.Path]::DirectorySeparatorChar)
    $nodeItem = Get-EnvironmentSoftwareItem -Environment $Environment -Name 'Node'
    if ((Test-Path -LiteralPath $localEntry -PathType Leaf) -and $nodeItem -and $nodeItem.commandPath) {
        return [ordered]@{ command = $nodeItem.commandPath; args = @($localEntry) + @($AdditionalArguments); launchMode = 'local-npm' }
    }
    $npxItem = Get-EnvironmentSoftwareItem -Environment $Environment -Name 'Npx'
    $npx = if ($npxItem -and $npxItem.commandPath) { $npxItem.commandPath } else { 'npx' }
    return [ordered]@{
        command = $npx
        args = @('-y', "$($Package.package)@$($Package.version)") + @($AdditionalArguments)
        launchMode = 'npx-fallback'
    }
}

function ConvertTo-YamlScalar {
    [CmdletBinding()]
    param($Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [byte] -or $Value -is [int16] -or $Value -is [int32] -or $Value -is [int64] -or $Value -is [decimal] -or $Value -is [double] -or $Value -is [single]) { return [string]$Value }
    return "'$( ([string]$Value) -replace "'", "''" )'"
}

function Test-IsSimpleYamlMapping {
    [CmdletBinding()]
    param($Value)

    # PowerShell's broad PSCustomObject type test also matches some adapted scalars
    # (notably provider-derived path strings), which would serialize as `Length` maps.
    if ($null -eq $Value) { return $false }
    if ($Value -is [System.Collections.IDictionary]) { return $true }
    return $Value.GetType().FullName -eq 'System.Management.Automation.PSCustomObject'
}

function ConvertTo-SimpleYaml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$InputObject,
        [int]$Indent = 0
    )

    $prefix = ' ' * $Indent
    $lines = [System.Collections.Generic.List[string]]::new()
    $isDictionary = $InputObject -is [System.Collections.IDictionary]
    $isCustomObject = $null -ne $InputObject -and $InputObject.GetType().FullName -eq 'System.Management.Automation.PSCustomObject'
    $properties = if ($isDictionary) {
        @($InputObject.Keys | ForEach-Object { [pscustomobject]@{ Name = [string]$_; Value = $InputObject[$_] } })
    } elseif ($isCustomObject) {
        @($InputObject.PSObject.Properties | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = $_.Value } })
    } else { @() }

    if ($properties.Count -gt 0) {
        foreach ($property in $properties) {
            $value = $property.Value
            $isMap = Test-IsSimpleYamlMapping -Value $value
            $isList = $value -is [System.Collections.IEnumerable] -and $value -isnot [string] -and -not $isMap
            if ($isMap) {
                $lines.Add("$prefix$($property.Name):")
                foreach ($line in ConvertTo-SimpleYaml -InputObject $value -Indent ($Indent + 2)) { $lines.Add($line) }
            } elseif ($isList) {
                $array = @($value)
                if ($array.Count -eq 0) { $lines.Add("$prefix$($property.Name): []") }
                else {
                    $lines.Add("$prefix$($property.Name):")
                    foreach ($item in $array) {
                        if (Test-IsSimpleYamlMapping -Value $item) {
                            $lines.Add("$(' ' * ($Indent + 2))-")
                            foreach ($line in ConvertTo-SimpleYaml -InputObject $item -Indent ($Indent + 4)) { $lines.Add($line) }
                        } else { $lines.Add("$(' ' * ($Indent + 2))- $(ConvertTo-YamlScalar $item)") }
                    }
                }
            } else { $lines.Add("$prefix$($property.Name): $(ConvertTo-YamlScalar $value)") }
        }
        return @($lines)
    }
    return @("$prefix$(ConvertTo-YamlScalar $InputObject)")
}

function New-HermesMcpConfig {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][string]$PackageCatalogPath,
        [Parameter(Mandatory)]$AccessMap,
        [object]$Environment,
        [string[]]$ProjectRoots = @(),
        [switch]$ConstrainGitToPrimaryProject
    )

    $catalog = Read-JsonFile -Path $PackageCatalogPath
    if (-not $catalog) { throw "MCP catalog could not be read: $PackageCatalogPath" }
    $roots = @($AccessMap.filesystemRoots | Where-Object { $_ } | Select-Object -Unique)
    if ($roots.Count -eq 0) { $roots = @($AIAgentRoot) }

    $windowsLaunch = New-PythonMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.windows -Name 'windows' -Environment $Environment -AdditionalArguments @('serve')
    $gitArgs = @()
    if ($ConstrainGitToPrimaryProject -and $ProjectRoots.Count -eq 1) { $gitArgs = @('--repository', $ProjectRoots[0]) }
    $gitLaunch = New-PythonMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.git -Name 'git' -Environment $Environment -AdditionalArguments $gitArgs
    $dockerLaunch = New-PythonMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.docker -Name 'docker' -Environment $Environment
    $filesystemLaunch = New-NodeMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.filesystem -Environment $Environment -AdditionalArguments $roots
    $playwrightLaunch = New-NodeMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.playwright -Environment $Environment -AdditionalArguments @(
        '--browser', 'msedge', '--isolated', '--output-dir', (Join-Path $AIAgentRoot 'Logs\Playwright'),
        '--file-paths', 'absolute', '--redact-url-params', 'access_token,token,code,key,sig'
    )
    $memoryLaunch = New-NodeMcpLaunch -AIAgentRoot $AIAgentRoot -Package $catalog.packages.memory -Environment $Environment

    $servers = [ordered]@{
        windows = [ordered]@{
            command = $windowsLaunch.command
            args = @($windowsLaunch.args)
            env = [ordered]@{ ANONYMIZED_TELEMETRY = 'false'; WINDOWS_MCP_CONTROL_POLICY = 'balanced' }
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 180
            timeout = 300
        }
        filesystem = [ordered]@{
            command = $filesystemLaunch.command
            args = @($filesystemLaunch.args)
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 120
            timeout = 180
        }
        git = [ordered]@{
            command = $gitLaunch.command
            args = @($gitLaunch.args)
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 120
            timeout = 180
        }
        docker = [ordered]@{
            command = $dockerLaunch.command
            args = @($dockerLaunch.args)
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 120
            timeout = 300
        }
        playwright = [ordered]@{
            command = $playwrightLaunch.command
            args = @($playwrightLaunch.args)
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 180
            timeout = 300
        }
        'microsoft-learn' = [ordered]@{
            url = $catalog.packages.learn.url
            enabled = $true
            trust = 'untrusted'
            connect_timeout = 60
            timeout = 120
            tools = [ordered]@{ prompts = $false; resources = $false }
        }
        memory = [ordered]@{
            command = $memoryLaunch.command
            args = @($memoryLaunch.args)
            env = [ordered]@{ MEMORY_FILE_PATH = (Join-Path $AIAgentRoot 'MCP\Memory\memory.jsonl') }
            enabled = $true
            lazy = $true
            trust = 'untrusted'
            connect_timeout = 120
            timeout = 180
            tools = [ordered]@{ prompts = $false; resources = $true }
        }
    }
    $dockerEnvironment = [ordered]@{}
    foreach ($variableName in 'DOCKER_HOST', 'DOCKER_TLS_VERIFY', 'DOCKER_CERT_PATH', 'DOCKER_CONTEXT') {
        if ([Environment]::GetEnvironmentVariable($variableName)) { $dockerEnvironment[$variableName] = "`${$variableName}" }
    }
    if ($dockerEnvironment.Count) { $servers['docker']['env'] = $dockerEnvironment }

    $config = [ordered]@{
        mcp = [ordered]@{ discovery_concurrency = 3 }
        mcp_servers = $servers
    }
    $jsonPath = Join-Path $AIAgentRoot 'Config\hermes-mcp.json'
    $yamlPath = Join-Path $AIAgentRoot 'Config\hermes-mcp.yaml'
    $clientConfigPaths = $null
    if ($PSCmdlet.ShouldProcess((Join-Path $AIAgentRoot 'Config'), 'Generate pinned multi-client MCP configuration artifacts')) {
        $yaml = (ConvertTo-SimpleYaml -InputObject $config) -join "`n"
        if ($yaml -match '(?m)^\s+Length\s*:') {
            throw 'Refusing to write Hermes YAML because a scalar path was serialized as a Length mapping.'
        }
        Save-JsonFile -InputObject $config -Path $jsonPath -Depth 30
        Set-Content -LiteralPath $yamlPath -Value "$yaml`n" -Encoding utf8
        $launchModes = [ordered]@{
            windows = $windowsLaunch.launchMode; filesystem = $filesystemLaunch.launchMode
            git = $gitLaunch.launchMode; docker = $dockerLaunch.launchMode
            playwright = $playwrightLaunch.launchMode; memory = $memoryLaunch.launchMode
            'microsoft-learn' = 'remote-http'
        }
        Save-JsonFile -InputObject $launchModes -Path (Join-Path $AIAgentRoot 'Config\mcp-launch-modes.json')
        $clientConfigPaths = New-McpClientConfigArtifacts -AIAgentRoot $AIAgentRoot -Servers $servers
    }
    return [pscustomobject]@{
        config = $config
        yamlPath = $yamlPath
        jsonPath = $jsonPath
        clientConfigs = $clientConfigPaths
        servers = @($servers.Keys)
    }
}
