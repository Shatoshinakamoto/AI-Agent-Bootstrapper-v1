#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-McpConfigValue {
    [CmdletBinding()]
    param(
        [object]$Entry,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Entry) { return $null }
    if ($Entry -is [System.Collections.IDictionary]) { return $Entry[$Name] }
    $property = $Entry.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function ConvertTo-ClientEnvironment {
    [CmdletBinding()]
    param(
        [object]$Environment,
        [ValidateSet('Portable', 'VSCode', 'Gemini', 'ClaudeCode')][string]$Style = 'Portable'
    )

    $result = [ordered]@{}
    if ($null -eq $Environment) { return $result }
    $names = if ($Environment -is [System.Collections.IDictionary]) {
        @($Environment.Keys | ForEach-Object { [string]$_ })
    } else {
        @($Environment.PSObject.Properties.Name)
    }
    foreach ($name in $names) {
        $rawValue = if ($Environment -is [System.Collections.IDictionary]) { $Environment[$name] } else { $Environment.PSObject.Properties[$name].Value }
        $value = [string]$rawValue
        if ($value -match '^\$\{([A-Za-z_][A-Za-z0-9_]*)\}$') {
            $variableName = $Matches[1]
            $value = switch ($Style) {
                'VSCode' { '${env:' + $variableName + '}' }
                'Gemini' { '${' + $variableName + '}' }
                'ClaudeCode' { '${' + $variableName + '}' }
                default { $null }
            }
            # Portable mcpServers clients do not all implement the same expansion
            # syntax. Omit references there and let the child inherit its host env.
            if ($null -eq $value) { continue }
        }
        $result[$name] = $value
    }
    return $result
}

function ConvertTo-JsonClientServerMap {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Servers,
        [ValidateSet('Portable', 'VSCode', 'Gemini', 'ClaudeDesktop', 'ClaudeCode')][string]$Format
    )

    $result = [ordered]@{}
    $environmentStyle = switch ($Format) {
        'VSCode' { 'VSCode' }
        'Gemini' { 'Gemini' }
        'ClaudeCode' { 'ClaudeCode' }
        default { 'Portable' }
    }
    foreach ($name in $Servers.Keys) {
        $source = $Servers[$name]
        $command = Get-McpConfigValue -Entry $source -Name 'command'
        $url = Get-McpConfigValue -Entry $source -Name 'url'
        $entry = [ordered]@{}
        if ($command) {
            if ($Format -in @('VSCode', 'ClaudeCode')) { $entry['type'] = 'stdio' }
            $entry['command'] = [string]$command
            $entry['args'] = @((Get-McpConfigValue -Entry $source -Name 'args') | ForEach-Object { [string]$_ })
            $environment = ConvertTo-ClientEnvironment -Environment (Get-McpConfigValue -Entry $source -Name 'env') -Style $environmentStyle
            if ($environment.Count) { $entry['env'] = $environment }
        } elseif ($url) {
            # Claude Desktop ignores remote servers placed in
            # claude_desktop_config.json. They must be added as connectors.
            if ($Format -eq 'ClaudeDesktop') { continue }
            if ($Format -eq 'Gemini') { $entry['httpUrl'] = [string]$url }
            else {
                $entry['type'] = 'http'
                $entry['url'] = [string]$url
            }
        } else {
            throw "MCP server '$name' has neither command nor URL."
        }

        if ($Format -in @('Gemini', 'ClaudeCode')) {
            $timeoutSeconds = Get-McpConfigValue -Entry $source -Name 'timeout'
            if ($timeoutSeconds) { $entry['timeout'] = [int64]$timeoutSeconds * 1000 }
        }
        if ($Format -eq 'Gemini') { $entry['trust'] = $false }
        $result[[string]$name] = $entry
    }
    return $result
}

function ConvertTo-TomlBasicString {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Value)
    # JSON strings and TOML basic strings share the escaping used here.
    return (ConvertTo-Json -InputObject $Value -Compress)
}

function ConvertTo-TomlStringArray {
    [CmdletBinding()]
    param([AllowEmptyCollection()][string[]]$Value = @())
    $items = @($Value | ForEach-Object { ConvertTo-TomlBasicString -Value $_ })
    return '[' + ($items -join ', ') + ']'
}

function ConvertTo-CodexMcpToml {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Servers)

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# Generated MCP fragment for OpenAI Codex CLI.')
    $lines.Add('# Merge these tables into %USERPROFILE%\.codex\config.toml after review.')
    $lines.Add('')
    foreach ($name in $Servers.Keys) {
        $source = $Servers[$name]
        $quotedName = ConvertTo-TomlBasicString -Value ([string]$name)
        $command = Get-McpConfigValue -Entry $source -Name 'command'
        $url = Get-McpConfigValue -Entry $source -Name 'url'
        $lines.Add("[mcp_servers.$quotedName]")
        if ($command) {
            $lines.Add("command = $(ConvertTo-TomlBasicString -Value ([string]$command))")
            $arguments = @((Get-McpConfigValue -Entry $source -Name 'args') | ForEach-Object { [string]$_ })
            $lines.Add("args = $(ConvertTo-TomlStringArray -Value $arguments)")
        } elseif ($url) {
            $lines.Add("url = $(ConvertTo-TomlBasicString -Value ([string]$url))")
        } else {
            throw "MCP server '$name' has neither command nor URL."
        }
        $lines.Add('enabled = true')
        $connectTimeout = Get-McpConfigValue -Entry $source -Name 'connect_timeout'
        $toolTimeout = Get-McpConfigValue -Entry $source -Name 'timeout'
        if ($connectTimeout) { $lines.Add("startup_timeout_sec = $([int]$connectTimeout)") }
        if ($toolTimeout) { $lines.Add("tool_timeout_sec = $([int]$toolTimeout)") }

        $literalEnvironment = [ordered]@{}
        $inheritedVariables = [System.Collections.Generic.List[string]]::new()
        $sourceEnvironment = Get-McpConfigValue -Entry $source -Name 'env'
        if ($sourceEnvironment) {
            $environmentNames = if ($sourceEnvironment -is [System.Collections.IDictionary]) {
                @($sourceEnvironment.Keys | ForEach-Object { [string]$_ })
            } else {
                @($sourceEnvironment.PSObject.Properties.Name)
            }
            foreach ($environmentName in $environmentNames) {
                $rawValue = if ($sourceEnvironment -is [System.Collections.IDictionary]) { $sourceEnvironment[$environmentName] } else { $sourceEnvironment.PSObject.Properties[$environmentName].Value }
                $environmentValue = [string]$rawValue
                if ($environmentValue -match '^\$\{([A-Za-z_][A-Za-z0-9_]*)\}$') {
                    $inheritedVariables.Add($Matches[1])
                } else {
                    $literalEnvironment[$environmentName] = $environmentValue
                }
            }
        }
        if ($inheritedVariables.Count) {
            $lines.Add("env_vars = $(ConvertTo-TomlStringArray -Value @($inheritedVariables))")
        }
        if ($literalEnvironment.Count) {
            $lines.Add('')
            $lines.Add("[mcp_servers.$quotedName.env]")
            foreach ($environmentName in $literalEnvironment.Keys) {
                $quotedEnvironmentName = ConvertTo-TomlBasicString -Value ([string]$environmentName)
                $quotedEnvironmentValue = ConvertTo-TomlBasicString -Value ([string]$literalEnvironment[$environmentName])
                $lines.Add("$quotedEnvironmentName = $quotedEnvironmentValue")
            }
        }
        $lines.Add('')
    }
    return ($lines -join "`n").TrimEnd() + "`n"
}

function Set-AtomicUtf8Text {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content
    )

    $fullPath = [IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $fullPath
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $temporary = Join-Path $parent ('.{0}.{1}.tmp' -f ([IO.Path]::GetFileName($fullPath)), [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($temporary, $Content, [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temporary, $fullPath, $true)
    } finally {
        if (Test-Path -LiteralPath $temporary -PathType Leaf) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
    }
}

function New-McpClientConfigArtifacts {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Servers
    )

    $configDirectory = Join-Path $AIAgentRoot 'Config'
    $portable = [ordered]@{ mcpServers = (ConvertTo-JsonClientServerMap -Servers $Servers -Format Portable) }
    $claudeDesktop = [ordered]@{ mcpServers = (ConvertTo-JsonClientServerMap -Servers $Servers -Format ClaudeDesktop) }
    $claudeCode = [ordered]@{ mcpServers = (ConvertTo-JsonClientServerMap -Servers $Servers -Format ClaudeCode) }
    $vscode = [ordered]@{ servers = (ConvertTo-JsonClientServerMap -Servers $Servers -Format VSCode) }
    $gemini = [ordered]@{ mcpServers = (ConvertTo-JsonClientServerMap -Servers $Servers -Format Gemini) }
    $paths = [ordered]@{
        claude = Join-Path $configDirectory 'claude-mcp.json'
        claudeCode = Join-Path $configDirectory 'claude-code-mcp.json'
        codex = Join-Path $configDirectory 'codex-mcp.toml'
        vscode = Join-Path $configDirectory 'vscode-mcp.json'
        gemini = Join-Path $configDirectory 'gemini-mcp.json'
        copilot = Join-Path $configDirectory 'copilot-mcp.json'
        cursor = Join-Path $configDirectory 'cursor-mcp.json'
        windsurf = Join-Path $configDirectory 'windsurf-mcp.json'
        targets = Join-Path $configDirectory 'mcp-client-targets.json'
    }

    Save-JsonFile -InputObject $claudeDesktop -Path $paths.claude -Depth 30
    Save-JsonFile -InputObject $claudeCode -Path $paths.claudeCode -Depth 30
    Save-JsonFile -InputObject $portable -Path $paths.copilot -Depth 30
    Save-JsonFile -InputObject $portable -Path $paths.cursor -Depth 30
    Save-JsonFile -InputObject $portable -Path $paths.windsurf -Depth 30
    Save-JsonFile -InputObject $vscode -Path $paths.vscode -Depth 30
    Save-JsonFile -InputObject $gemini -Path $paths.gemini -Depth 30
    Set-AtomicUtf8Text -Path $paths.codex -Content (ConvertTo-CodexMcpToml -Servers $Servers)

    $targetManifest = [ordered]@{
        schemaVersion = 2
        policy = 'Generated fragments never overwrite an existing client configuration; merge only after review.'
        clients = [ordered]@{
            claudeDesktop = [ordered]@{
                artifact = 'Config\claude-mcp.json'
                format = 'mcpServers JSON; local stdio servers only'
                targets = @('%APPDATA%\Claude\claude_desktop_config.json')
                products = @('Claude Desktop')
                remoteHttp = [ordered]@{
                    policy = 'Do not place remote URL servers in claude_desktop_config.json; Claude Desktop ignores them.'
                    destination = 'Settings > Connectors > Add custom connector'
                    servers = @([ordered]@{
                        name = 'microsoft-learn'
                        url = [string](Get-McpConfigValue -Entry $Servers['microsoft-learn'] -Name 'url')
                    })
                }
            }
            claudeCode = [ordered]@{
                artifact = 'Config\claude-code-mcp.json'
                format = 'mcpServers JSON with explicit stdio/http transports and millisecond tool timeouts'
                targets = @('<workspace>\.mcp.json')
                products = @('Claude Code')
                scopeGuidance = @(
                    [ordered]@{
                        scope = 'project'
                        storage = '<workspace>\.mcp.json'
                        method = 'Merge the reviewed mcpServers object and approve it in Claude Code.'
                    },
                    [ordered]@{
                        scope = 'user'
                        storage = '%USERPROFILE%\.claude.json'
                        method = 'Use claude mcp add or add-json --scope user for each reviewed server; never replace the full file.'
                    },
                    [ordered]@{
                        scope = 'local'
                        storage = '%USERPROFILE%\.claude.json (project-specific entry)'
                        method = 'Use claude mcp add or add-json --scope local for each reviewed server; never replace the full file.'
                    }
                )
            }
            codex = [ordered]@{
                artifact = 'Config\codex-mcp.toml'
                format = 'mcp_servers TOML tables'
                targets = @('%USERPROFILE%\.codex\config.toml')
                products = @('OpenAI Codex CLI')
            }
            vscode = [ordered]@{
                artifact = 'Config\vscode-mcp.json'
                format = 'servers JSON'
                targets = @('<workspace>\.vscode\mcp.json')
                products = @('Visual Studio Code', 'GitHub Copilot in VS Code')
            }
            gemini = [ordered]@{
                artifact = 'Config\gemini-mcp.json'
                format = 'mcpServers JSON'
                targets = @('%USERPROFILE%\.gemini\settings.json', '<workspace>\.gemini\settings.json')
                products = @('Google Gemini CLI')
            }
            copilot = [ordered]@{
                artifact = 'Config\copilot-mcp.json'
                format = 'portable mcpServers JSON'
                targets = @('%COPILOT_HOME%\mcp-config.json', '%USERPROFILE%\.copilot\mcp-config.json', '<workspace>\.mcp.json')
                products = @('GitHub Copilot CLI', 'GitHub Copilot coding agent')
            }
            cursor = [ordered]@{
                artifact = 'Config\cursor-mcp.json'
                format = 'portable mcpServers JSON'
                targets = @('%USERPROFILE%\.cursor\mcp.json', '<workspace>\.cursor\mcp.json')
                products = @('Cursor')
            }
            windsurf = [ordered]@{
                artifact = 'Config\windsurf-mcp.json'
                format = 'portable mcpServers JSON'
                targets = @('%USERPROFILE%\.codeium\windsurf\mcp_config.json')
                products = @('Windsurf')
            }
        }
    }
    Save-JsonFile -InputObject $targetManifest -Path $paths.targets -Depth 30
    return $paths
}
