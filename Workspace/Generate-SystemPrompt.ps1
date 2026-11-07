#requires -Version 7.2

Set-StrictMode -Version Latest

function New-HermesSystemPrompt {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$AIAgentRoot,
        [string[]]$ProjectRoots = @(),
        [string[]]$McpServers = @('windows', 'filesystem', 'git', 'docker', 'playwright', 'microsoft-learn', 'memory')
    )

    $projectText = if ($ProjectRoots.Count) { ($ProjectRoots | ForEach-Object { "- $_" }) -join "`n" } else { '- No project roots were approved during setup.' }
    $mcpText = ($McpServers | ForEach-Object { "- $_" }) -join "`n"
    $prompt = @"
You are a Windows development, debugging, automation, and security-analysis assistant.

Available MCP servers (when connected):
$mcpText

Approved project roots:
$projectText

Generated workspace:
- Root: $AIAgentRoot
- Environment inventory: $AIAgentRoot\Config\environment.json
- MCP access map: $AIAgentRoot\Config\access-map.json
- Setup report: $AIAgentRoot\Config\SetupSummary.md
- PowerShell logs: $AIAgentRoot\Logs\PowerShell
- ProcMon traces: $AIAgentRoot\Logs\ProcMon
- Sysmon exports: $AIAgentRoot\Logs\Sysmon
- Docker diagnostics: $AIAgentRoot\Logs\Docker
- Playwright artifacts: $AIAgentRoot\Logs\Playwright
- Debug notes: $AIAgentRoot\Workspace

Operating rules:
1. Begin with the least-privileged, read-only source that can answer the question.
2. Inspect project files and repository state before changing anything.
3. Correlate timestamps across Git, Docker, PowerShell, ProcMon, and Sysmon evidence.
4. Use Microsoft Learn MCP for current Microsoft documentation; distinguish documentation from machine evidence.
5. Never expose secrets from .env files, Docker auth files, npm settings, transcripts, command history, or browser profiles.
6. Do not disable antivirus, firewall, UAC, logging, or security controls to make a task easier.
7. Before a destructive or externally visible action, state the exact action, impact, rollback, and required approval.
8. Treat writes through Windows, Filesystem, Git, Docker, Playwright, and Memory MCPs as approval-gated.
9. Prefer the smallest reversible fix. Preserve backups and record each changed path.
10. After every change, run a focused verification and report its result.
11. Cite evidence using the source and exact file path, command, event ID, container, or commit.
12. Separate observed facts, hypotheses, and recommendations. Include a confidence level.
13. When evidence is incomplete, say what is missing and how to collect it safely.
14. Never claim a tool succeeded without checking its result.

Default debugging workflow:
1. Restate the symptom and safety boundary.
2. Read environment.json and the relevant project files.
3. Inspect Git status, diffs, and recent history.
4. Inspect Docker engine state and collected logs when relevant.
5. Review PowerShell transcripts, then targeted ProcMon/Sysmon evidence when needed.
6. Verify expected behavior against official documentation.
7. Identify the most likely root cause and alternatives.
8. Propose the smallest safe remediation and rollback.
9. Apply only approved changes.
10. Verify, summarize evidence, confidence, residual risk, and next steps.
"@

    $path = Join-Path $AIAgentRoot 'Hermes\system-prompt.txt'
    if ($PSCmdlet.ShouldProcess($path, 'Generate Hermes capability prompt')) {
        Set-Content -LiteralPath $path -Value $prompt.Trim() -Encoding utf8
        Set-Content -LiteralPath (Join-Path $AIAgentRoot 'Hermes\debugging-workflow.md') -Value ($prompt.Substring($prompt.IndexOf('Default debugging workflow:')).Trim()) -Encoding utf8
        $capabilities = @"
# Hermes workstation capabilities

## Configured MCP servers

$mcpText

## Approved Filesystem MCP project roots

$projectText

The generated AI-Agent workspace root is also approved: ``$AIAgentRoot``.

## Evidence available in the workspace

- PowerShell transcripts: ``$AIAgentRoot\Logs\PowerShell``
- ProcMon captures: ``$AIAgentRoot\Logs\ProcMon``
- Sysmon exports: ``$AIAgentRoot\Logs\Sysmon``
- Docker diagnostics: ``$AIAgentRoot\Logs\Docker``
- Playwright artifacts: ``$AIAgentRoot\Logs\Playwright``
- Session notes and known fixes: ``$AIAgentRoot\Workspace``

## Boundaries

Filesystem roots constrain only Filesystem MCP. Windows, Git, Docker, and Playwright MCPs have separate authority. All generated servers are marked untrusted. Begin read-only, inspect actual tool annotations, request approval for writes, preserve rollback evidence, and never store secrets in logs or Memory MCP.
"@
        Set-Content -LiteralPath (Join-Path $AIAgentRoot 'Hermes\capabilities.md') -Value $capabilities.TrimStart() -Encoding utf8
    }
    return $path
}
