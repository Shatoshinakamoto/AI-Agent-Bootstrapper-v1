# Manual post-install steps

The bootstrapper prints a machine-specific checklist in `$AIAgentRoot\Config\SetupSummary.md`. Use that file as the authoritative handoff. The steps below explain the workflow in detail.

## 1. Review generated state

Open these files:

```powershell
notepad $AIAgentRoot\Config\SetupSummary.md
notepad $AIAgentRoot\Config\access-map.json
notepad $AIAgentRoot\Config\hermes-mcp.yaml
notepad $AIAgentRoot\Hermes\system-prompt.txt
```

Confirm:

- every filesystem root is intended,
- no drive/user/config/log root was added accidentally,
- command paths point to expected publishers/installations,
- package versions match your change-control policy,
- no secrets appear in generated files.

## 2. Complete Docker Desktop first run

1. Launch Docker Desktop interactively.
2. Review and accept its terms only if authorized.
3. Choose the approved WSL 2 or Hyper-V backend.
4. Apply organizational proxy, registry, resource, update, telemetry, and sign-in policy.
5. Wait for the engine to report ready.
6. Verify:

```powershell
docker version
docker info
docker run --rm hello-world
```

The final command pulls/runs an external image; omit it if external images are not authorized. Docker MCP should not be tested until `docker info` succeeds.

## 3. Decide Npcap/Wireshark options

If Npcap is missing or its initial choices need review, run the signed Wireshark installer interactively. Decide:

- whether only administrators may capture,
- whether loopback capture is required,
- whether raw 802.11 traffic is required,
- whether WinPcap API compatibility is required,
- driver startup mode and update policy.

Verify with:

```powershell
Get-ChildItem $env:SystemRoot\System32\Npcap
Get-Service npcap -ErrorAction SilentlyContinue
& 'C:\Program Files\Wireshark\tshark.exe' -D
```

`tshark -D` enumerates capture interfaces; it does not start a capture.

## 4. Review and merge Hermes config

First perform a dry run:

```powershell
& "$AIAgentRoot\Hermes\Merge-HermesConfig.ps1" `
  -AIAgentRoot $AIAgentRoot `
  -DryRun
```

If Hermes config is in a nonstandard location:

```powershell
& "$AIAgentRoot\Hermes\Merge-HermesConfig.ps1" `
  -AIAgentRoot $AIAgentRoot `
  -HermesConfigPath 'E:\Hermes\config.yaml' `
  -DryRun
```

Inspect `Config\hermes-mcp.yaml`, then omit `-DryRun`. A changed merge creates a backup in `Backups\Hermes`.

If an existing same-name server must remain completely unchanged, add `-PreserveExistingManagedServers`. By default, generated command, version, trust, and timeout values are merged into same-name entries while unrelated keys remain.

Restart Hermes Desktop or type:

```text
/reload-mcp
```

The bootstrapper does not overwrite an existing Hermes identity/system prompt. Review `Hermes\system-prompt.txt`; if you want it applied globally, merge its text manually into `agent.system_prompt` (when no personality is selected), or adapt the workflow portion into a project `AGENTS.md`. Do not replace an existing `SOUL.md` or project instructions blindly.

### Review fragments for other MCP clients

The bootstrapper also writes separate Claude Desktop and Claude Code fragments plus Codex, VS Code, Gemini CLI, GitHub Copilot, Cursor, and Windsurf fragments under `Config`. They are never installed automatically. For Claude, use `claude-mcp.json` only with Desktop and `claude-code-mcp.json` only with Code; add remote Microsoft Learn to Desktop through **Settings → Connectors**, because `claude_desktop_config.json` accepts the local stdio entries but ignores remote URL servers. Follow `Docs\MCP-CLIENT-CONFIGS.md`, back up each existing destination, and merge only its server object or TOML tables. Enable only clients you use—each open client launches a separate copy of every configured stdio server.

## 5. Complete optional interactive MCP setup and test each server

Hermes starts the generated lazy stdio MCP servers on demand. Filesystem, Memory, Windows, Git, Docker, and Playwright should **not** be registered as independent startup processes because Hermes owns their stdin/stdout channels.

To review exact versions and perform visible package/browser setup in a separate PowerShell window:

```powershell
& "$AIAgentRoot\Scripts\Open-InteractiveMcpSetup.ps1" -AIAgentRoot $AIAgentRoot
```

The window keeps two package paths separate:

- `npm ci` verifies/reinstalls the managed integrity-locked package tree.
- exact-version `npx` fallback preparation may prompt before populating the user npm cache; it never uses `@latest`.

The main bootstrap workflow opens this window before config generation. If you run the helper later and change package availability, rerun the bootstrapper with `-SkipInstall` before merging so `command` and `args` are regenerated for the selected mode.

Then test the Hermes-managed servers:

```powershell
& "$AIAgentRoot\Hermes\Test-HermesMCPs.ps1" -AIAgentRoot $AIAgentRoot
```

Or test individually:

```powershell
hermes mcp test windows
hermes mcp test filesystem
hermes mcp test git
hermes mcp test docker
hermes mcp test playwright
hermes mcp test microsoft-learn
hermes mcp test memory
```

A first on-demand fallback launch may take longer while `npx` or `uvx` downloads a pinned package. Prefer fixing local managed installs rather than relying permanently on fallback downloads.

## 6. Run read-only smoke tests

Ask Hermes:

1. “Read `Config\environment.json` and summarize installed versions. Do not modify anything.”
2. “List approved Filesystem MCP roots and prove that an unapproved sibling path is unavailable. Do not write.”
3. “Show Git status and the latest five commits in the approved repository. Do not modify the repository.”
4. “List Docker containers/images. Do not pull, build, start, stop, or delete anything.”
5. “Open a blank isolated browser page and report its title. Do not sign in, grant permissions, download, upload, or submit forms.”
6. “Find current Sysmon install guidance through Microsoft Learn and cite the source.”
7. “List Windows processes read-only. Do not launch, stop, or alter processes.”
8. “Store the non-sensitive fact `bootstrap smoke test completed` in Memory, retrieve it, and remove it if deletion is available.”

Check every approval prompt. A write-looking action that runs with no approval may indicate an overly broad Hermes approval mode or incorrect server annotations.

## 7. Review/install Sysmon

Open the generated policy:

```powershell
notepad $AIAgentRoot\Config\sysmonconfig.xml
```

The starter policy enables selected process/network/DNS events and restricts file-create events to the AI-Agent root. Validate it against your installed Sysmon schema and logging policy. Then, from an elevated PowerShell 7 window:

```powershell
& "$AIAgentRoot\Scripts\Install-Sysmon.ps1" -AIAgentRoot $AIAgentRoot -WhatIf
& "$AIAgentRoot\Scripts\Install-Sysmon.ps1" -AIAgentRoot $AIAgentRoot
Get-WinEvent -LogName 'Microsoft-Windows-Sysmon/Operational' -MaxEvents 5
```

Update after review:

```powershell
& "$AIAgentRoot\Scripts\Update-Sysmon.ps1" -AIAgentRoot $AIAgentRoot
```

Export a bounded snapshot:

```powershell
& "$AIAgentRoot\Scripts\Export-Sysmon.ps1" -AIAgentRoot $AIAgentRoot -Hours 4
```

## 8. Choose a ProcMon mode

Preferred on-demand capture:

```powershell
& "$AIAgentRoot\Scripts\Start-ProcMon.ps1" -AIAgentRoot $AIAgentRoot
# Reproduce the issue
& "$AIAgentRoot\Scripts\Stop-ProcMon.ps1"
```

Continuous at-logon capture is high-volume and requires an elevated terminal:

```powershell
& "$AIAgentRoot\Scripts\Register-ProcMonTask.ps1" -AIAgentRoot $AIAgentRoot -WhatIf
& "$AIAgentRoot\Scripts\Register-ProcMonTask.ps1" -AIAgentRoot $AIAgentRoot
```

Remove it when no longer necessary:

```powershell
& "$AIAgentRoot\Scripts\Unregister-ProcMonTask.ps1"
```

Define and automate a retention policy separately; do not allow `.pml` files to grow indefinitely.

## 9. Choose PowerShell transcript policy

Review [`SECURITY.md`](SECURITY.md), then opt in:

```powershell
& "$AIAgentRoot\Scripts\Enable-PowerShellTranscription.ps1" -AIAgentRoot $AIAgentRoot -WhatIf
& "$AIAgentRoot\Scripts\Enable-PowerShellTranscription.ps1" -AIAgentRoot $AIAgentRoot
```

This backs up and edits the current-user all-hosts PowerShell profile. It applies to new sessions. Disable with:

```powershell
& "$AIAgentRoot\Scripts\Disable-PowerShellTranscription.ps1"
```

## 10. Playwright runtime and permissions

The config uses Microsoft Edge, isolated sessions, URL token redaction, and no requested persistent permissions. Install/verify the selected runtime explicitly:

```powershell
& "$AIAgentRoot\Scripts\Install-PlaywrightBrowser.ps1" -AIAgentRoot $AIAgentRoot -Browser msedge -WhatIf
& "$AIAgentRoot\Scripts\Install-PlaywrightBrowser.ps1" -AIAgentRoot $AIAgentRoot -Browser msedge
```

Do not grant geolocation, clipboard, camera, microphone, notifications, persistent profiles, secrets files, or unrestricted file access unless a specific reviewed workflow requires them.

Hermes launches the pinned Playwright command lazily over stdio and owns its process lifetime. The same is true for Windows, Filesystem, Git, Docker, and Memory. Do not create Windows startup tasks for these servers: a separately started stdio process has no Hermes-owned stdin/stdout channel and is redundant.

If an earlier preview registered a task named `AI-Agent Playwright MCP`, remove that legacy task after stopping any verified process it launched:

```powershell
Unregister-ScheduledTask -TaskName 'AI-Agent Playwright MCP' -Confirm:$false
```

Then merge the normal `Config\hermes-mcp.json` fragment and restart Hermes or run `/reload-mcp`.

## 11. Collect Docker diagnostics when needed

```powershell
& "$AIAgentRoot\Scripts\Collect-DockerLogs.ps1" `
  -AIAgentRoot $AIAgentRoot `
  -SinceHours 4 `
  -IncludeStopped
```

`-IncludeInspect` omits container environment values, but labels, mounts, command lines, and free-form logs may still be sensitive.

## 12. Rerun validation

```powershell
& "$AIAgentRoot\Scripts\Validate-Environment.ps1" -AIAgentRoot $AIAgentRoot
```

Warnings represent manual/runtime conditions; failures represent required missing/outdated components or generated artifacts. Repeat the bootstrapper after remediation—it is designed to be rerun.
