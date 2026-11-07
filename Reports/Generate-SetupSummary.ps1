#requires -Version 7.2

Set-StrictMode -Version Latest

function ConvertTo-MarkdownCell {
    param($Value)
    return (([string]$Value) -replace '\|', '\|' -replace "`r?`n", '<br>')
}

function New-SetupSummary {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [Parameter(Mandatory)]$Environment,
        [Parameter(Mandatory)]$AccessMap,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$ValidationResults,
        [object[]]$Projects = @(),
        [object]$InstallResults,
        [switch]$HermesMergeCompleted
    )

    $pass = @($ValidationResults | Where-Object status -eq PASS).Count
    $fail = @($ValidationResults | Where-Object status -eq FAIL).Count
    $warning = @($ValidationResults | Where-Object status -eq WARNING).Count
    $status = if ($fail) { 'INCOMPLETE - remediation required' } elseif ($warning) { 'READY FOR MANUAL REVIEW' } else { 'READY' }
    $softwareRows = foreach ($property in $Environment.software.PSObject.Properties) {
        $item = $property.Value
        if ($item -isnot [psobject] -or -not ($item.PSObject.Properties.Name -contains 'installed')) { continue }
        "| $(ConvertTo-MarkdownCell $property.Name) | $($item.installed) | $(ConvertTo-MarkdownCell $item.version) | $(ConvertTo-MarkdownCell $item.source) | $(ConvertTo-MarkdownCell $item.installLocation) |"
    }
    if ($Environment.software -is [System.Collections.IDictionary]) {
        $softwareRows = foreach ($key in $Environment.software.Keys) {
            $item = $Environment.software[$key]
            "| $(ConvertTo-MarkdownCell $key) | $($item.installed) | $(ConvertTo-MarkdownCell $item.version) | $(ConvertTo-MarkdownCell $item.source) | $(ConvertTo-MarkdownCell $item.installLocation) |"
        }
    }
    $softwareActions = if ($InstallResults -and $InstallResults.software) { @($InstallResults.software) } else { @() }
    $installRows = foreach ($item in $softwareActions) {
        "| $(ConvertTo-MarkdownCell $item.key) | $(ConvertTo-MarkdownCell $item.action) | $($item.success) | $(ConvertTo-MarkdownCell $item.reason) |"
    }
    if (-not $installRows) { $installRows = '| _No software install actions recorded_ |  |  |  |' }
    $logRows = foreach ($item in @($Environment.existingLogs)) {
        "| $(ConvertTo-MarkdownCell $item.product) | $(ConvertTo-MarkdownCell $item.risk) | $(ConvertTo-MarkdownCell $item.path) | $(ConvertTo-MarkdownCell $item.notes) |"
    }
    if (-not $logRows) { $logRows = '| _No pre-existing external logs discovered_ |  |  |  |' }
    $validationRows = foreach ($result in $ValidationResults) {
        "| $($result.status) | $(ConvertTo-MarkdownCell $result.category) | $(ConvertTo-MarkdownCell $result.name) | $(ConvertTo-MarkdownCell $result.details) | $(ConvertTo-MarkdownCell $result.remediation) |"
    }
    $accessRows = foreach ($entry in $AccessMap.entries) {
        "| $(ConvertTo-MarkdownCell $entry.category) | $(ConvertTo-MarkdownCell $entry.risk) | $($entry.approved) | $(ConvertTo-MarkdownCell $entry.path) | $(ConvertTo-MarkdownCell $entry.reason) |"
    }
    $projectRows = foreach ($project in $Projects) {
        "| $(ConvertTo-MarkdownCell $project.name) | $(ConvertTo-MarkdownCell $project.path) | $(ConvertTo-MarkdownCell ($project.types -join ', ')) | $($project.isGitRepository) |"
    }
    if (-not $projectRows) { $projectRows = '| _None approved_ |  |  |  |' }
    $mergeState = if ($HermesMergeCompleted) { 'Completed by this run' } else { 'Not performed automatically; review and run the merge helper' }
    $generated = Get-Date -Format 'yyyy-MM-dd HH:mm:ss K'

    $markdown = @"
# AI-Agent workstation setup summary

**Status:** $status
**Generated:** $generated
**AI-Agent root:** ``$AIAgentRoot``
**Validation:** PASS $pass / FAIL $fail / WARNING $warning
**Hermes merge:** $mergeState

## What was configured

- A drive-agnostic workspace under ``$AIAgentRoot``.
- Machine inventory and discovered software/configuration/log locations.
- Pinned Windows, Filesystem, Git, Docker, Playwright, Microsoft Learn, and Memory MCP launch definitions.
- Client-specific MCP fragments for Hermes, Claude, Codex, VS Code, Gemini CLI, GitHub Copilot, Cursor, and Windsurf.
- Narrow filesystem access rooted at the workspace and explicitly approved projects.
- Debugging templates and helper scripts for PowerShell, ProcMon, Sysmon, Docker, Playwright, Hermes, and validation.
- Generated Hermes capability prompt at ``$AIAgentRoot\Hermes\system-prompt.txt``.

## Software inventory

| Component | Installed | Version | Discovery source | Location |
|---|---:|---|---|---|
$($softwareRows -join "`n")

## Installation actions from this run

| Component | Action | Success | Reason |
|---|---|---:|---|
$($installRows -join "`n")

## Generated MCP servers

| Server | Primary capability | Trust policy |
|---|---|---|
| windows | Windows desktop/process/PowerShell/registry | untrusted |
| filesystem | Approved workspace and project roots | untrusted |
| git | Dedicated repository operations | untrusted |
| docker | Dedicated Docker daemon operations | untrusted |
| playwright | Isolated browser automation | untrusted |
| microsoft-learn | Official remote documentation search | untrusted |
| memory | Persistent non-sensitive knowledge | untrusted |

## Filesystem access decisions

Denied discovery candidates remain listed for review; only existing rows with ``Approved = True`` contribute to the minimized Filesystem MCP root list.

| Category | Risk | Approved | Path | Reason |
|---|---|---:|---|---|
$($accessRows -join "`n")

> These roots constrain only the Filesystem MCP. Windows, Git, Docker, and Playwright MCPs have separate capabilities. NTFS permissions remain authoritative.

## Approved/discovered projects

| Name | Path | Types | Git repository |
|---|---|---|---:|
$($projectRows -join "`n")

## Discovered pre-existing logs

These paths are inventory only unless their access-map entry is explicitly approved.

| Product | Risk | Path | Notes |
|---|---|---|---|
$($logRows -join "`n")

## Validation results

| Status | Category | Check | Details | Remediation |
|---|---|---|---|---|
$($validationRows -join "`n")

## Required manual review

1. **Hermes merge:** inspect ``Config\hermes-mcp.yaml`` and run ``Hermes\Merge-HermesConfig.ps1 -AIAgentRoot '$AIAgentRoot'`` from PowerShell 7. It creates a timestamped backup. Restart Hermes Desktop or use ``/reload-mcp``.
2. **Other MCP clients:** review ``Docs\MCP-CLIENT-CONFIGS.md`` and ``Config\mcp-client-targets.json``. Claude Desktop and Claude Code have separate fragments; add Microsoft Learn to Desktop through its Connectors UI, not its JSON file. Back up each existing Claude, Codex, VS Code, Gemini, Copilot, Cursor, or Windsurf config and merge only the fragment for clients you use; never overwrite a full config.
3. **Capability prompt:** review ``Hermes\system-prompt.txt``. If desired, merge its text manually into Hermes ``agent.system_prompt`` or adapt it to a project ``AGENTS.md``; do not overwrite existing ``SOUL.md``/instructions.
4. **MCP setup/tests:** Hermes lazily starts and supervises the configured stdio servers. For visible locked npm, exact-version npx fallback, and browser setup, run ``Scripts\Open-InteractiveMcpSetup.ps1 -AIAgentRoot '$AIAgentRoot'``. If package availability changes, rerun the bootstrapper with ``-SkipInstall`` before merging so command paths are regenerated. Then run ``Hermes\Test-HermesMCPs.ps1 -AIAgentRoot '$AIAgentRoot'`` and review every advertised tool.
5. **Docker Desktop:** launch it, accept only terms you approve, choose WSL/Hyper-V settings, and wait for ``docker info`` to succeed. Docker MCP controls the Docker daemon; containers are not security sandboxes.
6. **Npcap/Wireshark:** use the interactive Wireshark installer if Npcap is absent. Decide whether non-admin packet capture, raw 802.11 traffic, and WinPcap compatibility are appropriate for your policy.
7. **Sysmon:** review ``Config\sysmonconfig.xml``. Install only from an elevated terminal with ``Scripts\Install-Sysmon.ps1``. Monitor event volume and retention.
8. **PowerShell transcripts:** review privacy/retention risk, then opt in with ``Scripts\Enable-PowerShellTranscription.ps1``. Commands and output may contain secrets.
9. **ProcMon:** use on demand with ``Scripts\Start-ProcMon.ps1`` and ``Stop-ProcMon.ps1``. Continuous capture is opt-in and can be large/sensitive.
10. **Playwright:** keep isolated client-owned stdio. Install/verify the browser with ``Scripts\Install-PlaywrightBrowser.ps1``; do not register a redundant Windows startup process.
11. **Filesystem scope:** do not add entire drives, ``.ssh``, browser profiles, credential stores, or broad user folders without explicit review.

## Suggested Hermes smoke tests

After the merge, run these commands in PowerShell:

``````powershell
hermes mcp test windows
hermes mcp test filesystem
hermes mcp test git
hermes mcp test docker
hermes mcp test playwright
hermes mcp test microsoft-learn
hermes mcp test memory
``````

Then ask Hermes to perform read-only tasks first:

1. “List the approved filesystem roots and read ``Config\environment.json``; do not modify files.”
2. “Show Git status and the latest five commits for an approved repository; do not write.”
3. “List Docker containers and images; do not start, stop, pull, build, or remove anything.”
4. “Open a blank isolated browser page and report the title; do not sign in or submit forms.”
5. “Use Microsoft Learn to find the current Sysmon installation documentation and cite it.”
6. “Store and retrieve a non-sensitive test fact in Memory MCP, then delete it if the server exposes deletion.”
7. “Inspect Windows processes read-only; do not terminate or launch anything.”

## Key files

- ``Config\environment.json`` — discovered machine state
- ``Config\projects.json`` — project and manifest inventory
- ``Config\access-map.json`` — approved roots and risk decisions
- ``Config\hermes-mcp.yaml`` — human-reviewable Hermes MCP config
- ``Config\hermes-mcp.json`` — Hermes merge fragment
- ``Config\claude-mcp.json`` / ``Config\claude-code-mcp.json`` — separate Claude Desktop and Claude Code fragments
- ``Config\codex-mcp.toml`` — Codex fragment
- ``Config\vscode-mcp.json`` / ``Config\gemini-mcp.json`` — VS Code and Gemini CLI fragments
- ``Config\copilot-mcp.json`` / ``Config\cursor-mcp.json`` / ``Config\windsurf-mcp.json`` — portable client fragments
- ``Config\mcp-client-targets.json`` — formats and common Windows destinations
- ``Hermes\system-prompt.txt`` — generated capability and safety prompt
- ``Logs\Bootstrap`` — setup logs
- ``Logs\Validation`` — validation reports
- ``Workspace`` — environment notes, current issues, known fixes, sessions

See ``Docs\MCP-CLIENT-CONFIGS.md``, ``Docs\MANUAL-STEPS.md``, ``Docs\SECURITY.md``, and ``Docs\TROUBLESHOOTING.md`` in the project for more detail.
"@

    $path = Join-Path $AIAgentRoot 'Config\SetupSummary.md'
    if ($PSCmdlet.ShouldProcess($path, 'Generate setup summary')) {
        Set-Content -LiteralPath $path -Value $markdown.TrimStart() -Encoding utf8
        Save-JsonFile -InputObject ([ordered]@{
            generatedAt = (Get-Date).ToUniversalTime().ToString('o')
            status = $status
            counts = [ordered]@{ pass = $pass; fail = $fail; warning = $warning }
            results = $ValidationResults
        }) -Path (Join-Path $AIAgentRoot 'Logs\Validation\validation-latest.json') -Depth 20
    }
    return $path
}
