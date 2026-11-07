#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$AIAgentRoot,
    [switch]$ChildWindow
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Runtime.Common.ps1')
$root = Get-AIAgentRootFromScript -RequestedRoot $AIAgentRoot
Import-Module (Join-Path $root 'Modules\AIAgent.Common.psm1') -Force

function Read-SetupChoice {
    param([Parameter(Mandatory)][string]$Prompt, [bool]$Default = $false)
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "$Prompt $suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim() -match '^(?i:y|yes)$'
}

if (-not $ChildWindow) {
    if (-not $IsWindows) { throw 'The interactive MCP setup window is supported on Windows only.' }
    $pwsh = Get-Command -Name @('pwsh.exe', 'pwsh') -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $pwsh) { throw 'PowerShell 7 is required for interactive MCP setup.' }
    $oldScript = $env:AI_AGENT_MCP_SETUP_SCRIPT
    $oldRoot = $env:AI_AGENT_MCP_SETUP_ROOT
    $env:AI_AGENT_MCP_SETUP_SCRIPT = $PSCommandPath
    $env:AI_AGENT_MCP_SETUP_ROOT = $root
    $childCommand = @'
try {
    & $env:AI_AGENT_MCP_SETUP_SCRIPT -AIAgentRoot $env:AI_AGENT_MCP_SETUP_ROOT -ChildWindow
    exit $LASTEXITCODE
} catch {
    Write-Error $_
    Read-Host 'Setup failed. Press Enter to close this window'
    exit 1
}
'@
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childCommand))
    try {
        $process = Start-Process -FilePath $pwsh.Source -ArgumentList @(
            '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand
        ) -WindowStyle Normal -PassThru -Wait
        if ($process.ExitCode -ne 0) { throw "Interactive MCP setup exited with code $($process.ExitCode)." }
    } finally {
        if ($null -eq $oldScript) { Remove-Item Env:AI_AGENT_MCP_SETUP_SCRIPT -ErrorAction SilentlyContinue } else { $env:AI_AGENT_MCP_SETUP_SCRIPT = $oldScript }
        if ($null -eq $oldRoot) { Remove-Item Env:AI_AGENT_MCP_SETUP_ROOT -ErrorAction SilentlyContinue } else { $env:AI_AGENT_MCP_SETUP_ROOT = $oldRoot }
    }
    return
}

try { $Host.UI.RawUI.WindowTitle = 'AI-Agent interactive MCP setup' } catch { }
$catalogPath = Join-Path $root 'Config\mcp-packages.json'
$packageManifest = Join-Path $root 'Config\mcp-npm-package.json'
$packageLock = Join-Path $root 'Config\mcp-npm-package-lock.json'
$prefix = Join-Path $root 'MCP\Packages\npm'
if (-not (Test-Path -LiteralPath $catalogPath -PathType Leaf)) { throw "Missing MCP catalog: $catalogPath" }
$catalog = Get-Content -LiteralPath $catalogPath -Raw | ConvertFrom-Json
$npmPackages = @(
    [pscustomobject]@{ name = 'Filesystem'; package = $catalog.packages.filesystem.package; version = $catalog.packages.filesystem.version; bin = 'mcp-server-filesystem' },
    [pscustomobject]@{ name = 'Playwright'; package = $catalog.packages.playwright.package; version = $catalog.packages.playwright.version; bin = 'playwright-mcp' },
    [pscustomobject]@{ name = 'Memory'; package = $catalog.packages.memory.package; version = $catalog.packages.memory.version; bin = 'mcp-server-memory' }
)

Write-Host "`nAI-Agent interactive MCP setup" -ForegroundColor Cyan
Write-Host "Workspace: $root"
Write-Host 'Pinned npm MCP packages:' -ForegroundColor Cyan
foreach ($item in $npmPackages) { Write-Host "  - $($item.name): $($item.package)@$($item.version)" }
Write-Host "`nHermes owns Windows, Filesystem, Git, Docker, Playwright, and Memory as stdio subprocesses." -ForegroundColor Yellow
Write-Host 'Lazy mode defers startup when its schema cache is ready; Hermes still owns each process and stdin/stdout channel, so do not register these MCPs at Windows startup.' -ForegroundColor Yellow

if (Read-SetupChoice -Prompt 'Reinstall/verify the integrity-locked managed npm MCP packages with npm ci?' -Default $false) {
    $npm = Get-Command -Name @('npm.cmd', 'npm') -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npm) { throw 'npm was not found.' }
    if (-not (Test-Path -LiteralPath $packageManifest -PathType Leaf) -or -not (Test-Path -LiteralPath $packageLock -PathType Leaf)) {
        throw 'The managed npm package manifest or integrity lock is missing.'
    }
    $null = New-Item -ItemType Directory -Path $prefix -Force
    Copy-Item -LiteralPath $packageManifest -Destination (Join-Path $prefix 'package.json') -Force
    Copy-Item -LiteralPath $packageLock -Destination (Join-Path $prefix 'package-lock.json') -Force
    $oldSkip = $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD
    $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = '1'
    try {
        & $npm.Source ci --prefix $prefix --ignore-scripts --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) { throw "npm ci failed with exit code $LASTEXITCODE." }
    } finally {
        if ($null -eq $oldSkip) { Remove-Item Env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD -ErrorAction SilentlyContinue } else { $env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = $oldSkip }
    }
    $installationManifestPath = Join-Path $root 'Config\mcp-installation.json'
    $installationManifest = Read-JsonFile -Path $installationManifestPath
    if ($installationManifest) {
        $npmState = [ordered]@{ success = $true; mode = 'local-interactive'; path = $prefix }
        if ($installationManifest -is [System.Collections.IDictionary]) {
            $installationManifest['installedAt'] = (Get-Date).ToUniversalTime().ToString('o')
            $installationManifest['npm'] = $npmState
        } else {
            $installationManifest.installedAt = (Get-Date).ToUniversalTime().ToString('o')
            $installationManifest.npm = $npmState
        }
        Save-JsonFile -InputObject $installationManifest -Path $installationManifestPath -Depth 30
    }
    Write-Host 'Integrity-locked npm MCP packages are ready.' -ForegroundColor Green
}

if (Read-SetupChoice -Prompt 'Prepare/test exact-version npx fallbacks in this visible window?' -Default $false) {
    Write-Warning 'npx fallback preparation may download into the user npm cache outside the managed lockfile tree. Exact package versions are still pinned; answer npm prompts only if you approve the download.'
    $npx = Get-Command -Name @('npx.cmd', 'npx') -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npx) { throw 'npx was not found.' }
    $workingDirectory = if (Test-Path -LiteralPath $prefix -PathType Container) { $prefix } else { $root }
    Push-Location -LiteralPath $workingDirectory
    try {
        foreach ($item in $npmPackages) {
            $spec = "$($item.package)@$($item.version)"
            Write-Host "`nPreparing npx fallback: $spec" -ForegroundColor Cyan
            & $npx.Source '--package' $spec '--call' "where.exe $($item.bin)"
            if ($LASTEXITCODE -ne 0) { throw "npx fallback preparation failed for $spec with exit code $LASTEXITCODE." }
        }
    } finally { Pop-Location }
    Write-Host 'Exact-version npx fallbacks resolved successfully. Hermes will execute them only when its managed local command is unavailable.' -ForegroundColor Green
}

if (Read-SetupChoice -Prompt 'Install or verify the Playwright browser runtime interactively?' -Default $false) {
    & (Join-Path $root 'Scripts\Install-PlaywrightBrowser.ps1') -AIAgentRoot $root -Browser msedge -Confirm:$false
    if (-not $?) { throw 'Playwright browser setup failed.' }
}

Write-Host "`nInteractive MCP setup finished." -ForegroundColor Green
Write-Host 'Regenerate the MCP client fragments after these choices so every command/args pair selects the resulting local or fallback mode.'
Write-Host 'Hermes remains responsible for starting and stopping all configured stdio MCP servers.'
Read-Host 'Press Enter to close this window'
exit 0
