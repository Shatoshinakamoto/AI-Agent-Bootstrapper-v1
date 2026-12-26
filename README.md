# AI-Agent Bootstrapper v1

A production-oriented, rerunnable PowerShell bootstrapper for a Windows 11 AI development, debugging, automation, and security workstation, with MCP fragments for Hermes, Claude, Codex, VS Code, Gemini CLI, GitHub Copilot, Cursor, and Windsurf.

The bootstrapper **discovers before it installs**, installs only missing catalog items, rediscovers the real machine state, builds a least-privilege filesystem map, installs pinned MCP runtimes, generates a safe Hermes configuration fragment, and produces PASS/FAIL/WARNING remediation reports. Persistent or high-impact changes—Hermes merge, whole-drive access, Sysmon, continuous ProcMon, transcripts, Docker first run, and browser permissions—remain reviewable opt-ins.

## What it configures

### Workstation software

- Git for Windows
- Docker Desktop
- Node.js LTS, npm, and npx
- Python 3.14
- PowerShell 7
- Astral `uv`/`uvx`
- Wireshark and Npcap detection
- Microsoft Sysinternals Suite (ProcMon and Sysmon binaries)
- Optional Hermes Agent/Desktop installation

Existing software is detected through PATH, uninstall registry records, and known install locations, including discoverable Winget, MSI/EXE, Chocolatey, Scoop, manual, and ZIP-style installations. When Wireshark is missing, interactive setup asks whether to use package-default Npcap choices; the safe default is to defer to the signed interactive installer.

### Hermes MCP stack

| Server | Runtime | Purpose | Default trust |
|---|---|---|---|
| Windows MCP | pinned Python/uv tool | Desktop, processes, PowerShell, registry, Windows filesystem | Untrusted |
| Filesystem MCP | pinned local npm package | Narrow, explicit workspace/project roots | Untrusted |
| Git MCP | pinned Python/uv tool | Repository status, history, diff, and operations | Untrusted |
| Docker MCP | pinned Python/uv tool | Dedicated Docker daemon/container/image access | Untrusted |
| Playwright MCP | pinned local npm package | Isolated browser automation and artifacts | Untrusted |
| Microsoft Learn MCP | official remote HTTPS endpoint | Current Microsoft documentation | Untrusted |
| Memory MCP | pinned local npm package | Persistent non-sensitive debugging knowledge | Untrusted |

Overlapping capabilities are intentional. The generated system prompt tells Hermes to choose the narrowest read-only source first and request approval for writes. Windows, Filesystem, Git, Docker, Playwright, and Memory use Hermes-managed lazy stdio: Hermes executes each generated `command` plus `args`, supervises it on demand, and stops it with the client session. They are not ordinary Windows services and do not need logon startup tasks.

### Multi-client MCP fragments

The same pinned launch definitions are also translated into reviewable fragments for Claude Desktop, Claude Code, OpenAI Codex CLI, Visual Studio Code/GitHub Copilot, Google Gemini CLI, Cursor, and Windsurf. Claude receives separate Desktop and Code artifacts: the Desktop file contains local stdio servers only, while Microsoft Learn is added through Desktop's Connectors UI; the Code project fragment supports both stdio and HTTP. Client-specific transport, timeout, environment, and trust fields are mapped without adding secrets or unpinned packages. These artifacts never overwrite client configuration automatically; see [`Docs/MCP-CLIENT-CONFIGS.md`](Docs/MCP-CLIENT-CONFIGS.md) for destinations and safe merge steps.

## Requirements

- Windows 11
- Windows PowerShell 5.1 or PowerShell 7 can launch `Bootstrap.ps1`; the compatibility launcher installs/locates PowerShell 7.2+ and relaunches automatically
- App Installer/Winget for prerequisite and workstation software installation
- A standard user session; Winget installers may request elevation
- Internet access to the relevant package sources
- Enough free space for Docker Desktop, Node, Python, MCP packages, logs, and optional browser binaries

Do **not** run the entire bootstrapper as SYSTEM. Use an ordinary administrative account and elevate only the explicit Sysmon/scheduled-task helpers when needed.

## Quick start

1. Clone or download this repository.
2. Open Windows PowerShell 5.1 or PowerShell 7. The launcher will move to PowerShell 7.2+ automatically.
3. Review [`Docs/SECURITY.md`](Docs/SECURITY.md).
4. Run:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Bootstrap.ps1
```

The interactive workflow lets you select:

- `C:\AI-Agent`
- `D:\AI-Agent`
- `E:\AI-Agent`
- a custom non-system path

When started from Windows PowerShell 5.1, `Bootstrap.ps1` searches PATH, standard install folders, and PowerShell registry records for `pwsh`. If no compatible runtime exists, it installs `Microsoft.PowerShell` with Winget and forwards the original parameters to `Bootstrap.Core.ps1`. `-WhatIf` never installs the prerequisite, and `-SkipInstall` requires PowerShell 7.2+ to already exist.

It then shows discovered projects before granting Filesystem MCP access.

### Explicit root and projects

```powershell
.\Bootstrap.ps1 `
  -AIAgentRoot D:\AI-Agent `
  -ProjectRoot D:\src\service, D:\src\web
```

### Repeat without reinstalling workstation software

```powershell
.\Bootstrap.ps1 -AIAgentRoot D:\AI-Agent -SkipInstall
```

### Noninteractive run

Noninteractive mode never approves discovered projects or whole drives implicitly. Discovered software/config/log/user locations are retained in `access-map.json` as denied review candidates unless their explicit opt-in switch is used. Pass approved projects explicitly:

```powershell
.\Bootstrap.ps1 `
  -NonInteractive `
  -AIAgentRoot E:\AI-Agent `
  -ProjectRoot E:\repos\app `
  -SkipProjectScan
```

### Interactive MCP package and browser setup

Before generating the stdio configuration, an interactive run offers to open a **separate visible PowerShell window** so the selected local/fallback paths are reflected in `command` and `args`. The same workflow can be requested explicitly:

```powershell
.\Bootstrap.ps1 -AIAgentRoot D:\AI-Agent -OpenInteractiveMcpSetup
```

That window shows the exact pinned npm MCP versions and separately offers to:

1. reinstall/verify the integrity-locked managed packages with `npm ci`,
2. prepare exact-version `npx` fallbacks while leaving npm's download prompt visible, and
3. install/verify the Playwright browser runtime.

No command uses `@latest`. The `npx` path is an explicit fallback and may populate the user npm cache outside the managed lockfile tree. Hermes reads each stdio server's generated `command` and `args`, owns its stdin/stdout channel, and stops it with the client session. `lazy: true` defers startup when Hermes has a valid schema cache and safely falls back to an eager connection when the cache is absent or stale. No current MCP is registered as a separate Windows startup process.

### Optional Hermes installation and merge

Hermes installation executes the official Nous Research installer downloaded at runtime. It requires two explicit switches. The script records the downloaded SHA-256 but cannot pin a mutable remote installer hash.

```powershell
.\Bootstrap.ps1 `
  -AIAgentRoot D:\AI-Agent `
  -InstallHermes `
  -AcceptRemoteScripts `
  -IncludeHermesDesktop
```

The generated MCP config is **not merged by default**. Review `D:\AI-Agent\Config\hermes-mcp.yaml`, then either run:

```powershell
D:\AI-Agent\Hermes\Merge-HermesConfig.ps1 -AIAgentRoot D:\AI-Agent
```

or opt into the merge during setup:

```powershell
.\Bootstrap.ps1 -AIAgentRoot D:\AI-Agent -MergeHermesConfig
```

The semantic merge validates YAML, creates a timestamped backup, preserves unrelated top-level settings, preserves non-managed MCP servers, deep-merges same-name managed servers, and atomically replaces the target file. Use `-PreserveExistingManagedServers` if same-name entries must remain entirely untouched. The merge intentionally does not overwrite Hermes identity or `agent.system_prompt`; review the generated `Hermes\system-prompt.txt` and apply it manually or adapt it to a project `AGENTS.md`.

## Stages

1. Select and validate the AI-Agent root.
2. Discover software **before** installation and write `environment.before.json`.
3. Install only missing/outdated catalog items with Winget.
4. Refresh PATH and rediscover actual executables, install roots, configuration, logs, and projects.
5. Build an approved filesystem access map from the selected workspace and explicit project/access decisions.
6. Install pinned npm packages and clean-reinstall each pinned uv MCP tool with an explicit Python minor version, then verify dependency metadata, installed files, isolated startup imports, and the managed console launcher.
7. Generate Hermes plus cross-client MCP fragments and a capability/system prompt.
8. Optionally back up and merge Hermes configuration.
9. Validate the result and produce `SetupSummary.md` with remediation and manual steps.

All generated paths derive from `$AIAgentRoot`; the project does not assume that software, repositories, configurations, or logs live on the same drive.

## Important switches

| Switch | Effect |
|---|---|
| `-AIAgentRoot <path>` | Selects a safe custom root directly |
| `-RootChoice C|D|E|Custom` | Selects one of the supported root choices |
| `-ProjectRoot <paths>` | Explicit project discovery and Filesystem MCP approval |
| `-AdditionalFilesystemRoot <paths>` | Adds reviewed non-project roots; classified high risk |
| `-WholeDriveRoot D:\` | Requests an entire drive; prompts with a high-risk warning |
| `-ApproveHighRiskAccess` | Allows explicit whole-drive roots in noninteractive automation |
| `-IncludeUserFolders` | Adds Documents and Downloads; high risk |
| `-IncludeDetectedSoftwareRoots` | Adds discovered install roots; opt-in |
| `-IncludeSensitiveConfigRoots` | Adds config directories that may contain tokens; high risk |
| `-IncludeExistingLogRoots` | Adds existing log directories; high risk |
| `-ConstrainGitToPrimaryProject` | Adds `--repository` when exactly one project is approved |
| `-SkipInstall` | Discovery/generation only; no Winget installs |
| `-InstallWiresharkSilently` | Explicitly accepts the Winget package's default Npcap choices |
| `-SkipMcpInstall` | Skips MCP package changes; preserves a prior verified local manifest or generates exact-version `npx`/`uvx` fallbacks |
| `-OpenInteractiveMcpSetup` | Opens a separate visible PowerShell window for locked npm setup, exact-version npx fallback preparation, and browser setup |
| `-InstallHermes -AcceptRemoteScripts` | Runs the official remote Hermes installer |
| `-MergeHermesConfig` | Runs the reviewed backup/semantic merge stage |
| `-WhatIf` | Prints the root and high-level plan without changing the machine |

Run `Get-Help .\Bootstrap.ps1 -Detailed` for parameter metadata.

## Generated workspace

```text
AI-Agent\
├── Backups\Hermes\
├── Config\
│   ├── access-map.json
│   ├── claude-mcp.json
│   ├── claude-code-mcp.json
│   ├── codex-mcp.toml
│   ├── copilot-mcp.json
│   ├── cursor-mcp.json
│   ├── environment.before.json
│   ├── environment.json
│   ├── gemini-mcp.json
│   ├── hermes-mcp.json
│   ├── hermes-mcp.yaml
│   ├── mcp-client-targets.json
│   ├── mcp-installation.json
│   ├── mcp-launch-modes.json
│   ├── project-roots.json
│   ├── projects.json
│   ├── vscode-mcp.json
│   ├── windsurf-mcp.json
│   ├── SetupSummary.md
│   └── sysmonconfig.xml
├── Hermes\
│   ├── Merge-HermesConfig.ps1
│   ├── Test-HermesMCPs.ps1
│   └── system-prompt.txt
├── Logs\
│   ├── Bootstrap\
│   ├── Docker\
│   ├── Playwright\
│   ├── PowerShell\
│   ├── ProcMon\
│   ├── Sysmon\
│   └── Validation\
├── MCP\
│   ├── Packages\npm\
│   ├── Packages\uv-tools\
│   ├── bin\
│   └── Memory\
├── Scripts\
└── Workspace\
    ├── CurrentIssues\
    ├── KnownFixes\
    └── Sessions\
```

## After setup

Read the generated `Config\SetupSummary.md`. At minimum:

1. Review and merge Hermes MCP configuration.
2. Review `Docs\MCP-CLIENT-CONFIGS.md`; merge only the fragments for other clients you actually use.
3. Restart Hermes Desktop or run `/reload-mcp`.
4. Run `Hermes\Test-HermesMCPs.ps1` or `hermes mcp test <name>` for every server; use `Scripts\Open-InteractiveMcpSetup.ps1` only when visible npm/npx/browser setup is needed.
5. Launch Docker Desktop and finish its first-run WSL/Hyper-V choices.
6. Review Npcap capture choices.
7. Review `Config\sysmonconfig.xml` before installing Sysmon.
8. Decide whether PowerShell transcripts or continuous ProcMon capture are acceptable.
9. Keep Playwright isolated and do not grant browser-profile access without a specific need.

Detailed instructions are in [`Docs/MANUAL-STEPS.md`](Docs/MANUAL-STEPS.md).

## Idempotency and self-healing

- Software installation is preceded and followed by discovery.
- Existing acceptable versions are skipped.
- Generated JSON is written through a temporary file and replaced.
- Workspace creation and templates are safe to rerun; user-authored non-empty debug templates are not overwritten.
- MCP packages are version-pinned; npm transitive dependencies are integrity-locked with `npm ci`, while Python tools are clean-reinstalled without cache reuse, bounded by a reviewed dependency-upload cutoff, and must pass dependency, wheel-file, startup-import, and launcher checks.
- Hermes is backed up before changes and semantically merged rather than blindly overwritten.
- Stale/missing roots and packages appear as validation warnings/failures with remediation.

Rerunning can update generated managed MCP fields to the versions/policies in the catalogs. Existing same-name server keys not present in the generated entry are preserved.

## Security model

This project reduces accidental exposure; it is **not a sandbox**.

- Filesystem MCP roots do not constrain Windows MCP, Git MCP, Docker MCP, or Playwright MCP.
- Docker access is effectively daemon-level access and may imply host-level impact.
- Windows MCP can expose powerful desktop, process, registry, and PowerShell actions.
- MCP `trust: untrusted` depends on server annotations and Hermes approval mode. Do not use YOLO/approval-off modes for untrusted tasks.
- Logs, transcripts, config files, Docker metadata, packet captures, browser data, and command history may contain secrets or personal data.
- Generated config does not grant whole-drive access by default.
- The bootstrapper never requests API keys and does not write secrets into Hermes configuration.

Read [`Docs/SECURITY.md`](Docs/SECURITY.md) before broadening access.

## Helpers

| Script | Purpose |
|---|---|
| `Scripts\Start-ProcMon.ps1` / `Stop-ProcMon.ps1` | Start/stop an on-demand backing-file capture |
| `Scripts\Register-ProcMonTask.ps1` | Explicit elevated opt-in for at-logon capture |
| `Scripts\Install-Sysmon.ps1` / `Update-Sysmon.ps1` | Explicit elevated Sysmon policy actions |
| `Scripts\Export-Sysmon.ps1` | Export a bounded event window to CSV/JSON |
| `Scripts\Collect-DockerLogs.ps1` | Collect version, info, container logs, and redacted inspect data |
| `Scripts\Enable-PowerShellTranscription.ps1` | Back up the profile and add an opt-in transcript hook |
| `Scripts\Install-PlaywrightBrowser.ps1` | Explicit browser runtime installation/verification |
| `Scripts\Repair-PythonMcpTools.ps1` | Clean-reinstall and verify managed Windows, Git, and Docker Python MCP environments without editing client config |
| `Scripts\Validate-Environment.ps1` | Rerun environment validation |
| `Hermes\Merge-HermesConfig.ps1` | Dry-run-capable backup and semantic merge |
| `Hermes\Test-HermesMCPs.ps1` | Test all generated servers and save detailed output |

## Development and tests

Platform-neutral tests:

```bash
python -m venv .venv
. .venv/bin/activate
pip install -r Tests/requirements.txt
pytest -q Tests
```

Windows PowerShell tests:

```powershell
.\Tests\Invoke-PowerShellTests.ps1
powershell.exe -NoProfile -File .\Tests\Invoke-WindowsPowerShellLauncherTest.ps1
```

CI parses every PowerShell file with both tree-sitter and Microsoft's PowerShell parser, exercises config/access generation on Windows, validates catalogs, and tests Hermes merge preservation, backup, dry-run, and idempotency.

## Documentation

- [`Docs/README.md`](Docs/README.md) (documentation index)
- [`Docs/CHANGELOG.md`](Docs/CHANGELOG.md)
- [`Docs/SECURITY-LOG.md`](Docs/SECURITY-LOG.md)
- [`Docs/ARCHITECTURE.md`](Docs/ARCHITECTURE.md)
- [`Docs/SECURITY.md`](Docs/SECURITY.md)
- [`Docs/MANUAL-STEPS.md`](Docs/MANUAL-STEPS.md)
- [`Docs/MCP-CLIENT-CONFIGS.md`](Docs/MCP-CLIENT-CONFIGS.md)
- [`Docs/TROUBLESHOOTING.md`](Docs/TROUBLESHOOTING.md)
- [`Docs/CAPABILITIES.md`](Docs/CAPABILITIES.md)
- [`Docs/NEXUS-WORKFLOW-INTEGRATION.md`](Docs/NEXUS-WORKFLOW-INTEGRATION.md)
- [`Docs/project-memory/README.md`](Docs/project-memory/README.md)
- [`CONTRIBUTING.md`](CONTRIBUTING.md)

## License

No license has been declared yet. The repository owner should add an appropriate license before redistribution.


## Optional NEXUS workflow integration

The bootstrapper remains independently useful. The optional NEXUS workstation integration proposal is documented in [`Docs/NEXUS-WORKFLOW-INTEGRATION.md`](Docs/NEXUS-WORKFLOW-INTEGRATION.md) (referencing the shared contract in [`../nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md`](../nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md)); it does not change default client configuration or enable unattended execution.
