# Architecture

## Design goals

The project is organized as a staged pipeline rather than a monolithic installer. Each stage consumes machine observations and emits explicit artifacts that the next stage can review or validate.

```text
Windows PowerShell-compatible launcher
  → locate/install PowerShell 7.2+ and preserve arguments
  → root selection
  → pre-install discovery
  → selective software install
  → PATH refresh and rediscovery
  → project/config/log discovery
  → access-map approval
  → managed workspace
  → pinned MCP installation
  → Hermes and cross-client MCP config generation
  → optional Hermes backup/semantic merge
  → validation and reports
```

## Modules

| Directory | Responsibility |
|---|---|
| `Bootstrap.ps1` | Windows PowerShell 5.1-compatible prerequisite detection and safe relaunch |
| `Bootstrap.Core.ps1` | PowerShell 7.2+ staged orchestration |
| `Config` | Reviewed software and MCP package catalogs |
| `Modules` | Shared path, logging, JSON, process, prompt, and version helpers |
| `Discovery` | Software, config, log, project, and access-map inventory |
| `Install` | Winget component installers and optional Hermes installer |
| `Workspace` | Drive-derived layout, prompt, templates, and Sysmon policy generation |
| `MCP` | Pinned npm/uv package installation and multi-client config generation |
| `Hermes` | Atomic semantic YAML merge and runtime MCP tests |
| `Scripts` | Runtime diagnostic, logging, browser, and validation helpers |
| `Validation` | Structured PASS/FAIL/WARNING checks and remediation |
| `Reports` | Machine-specific `SetupSummary.md` and validation JSON |
| `Templates` | Reviewable diagnostic policy/templates |
| `Tests` | Platform-neutral and native PowerShell tests |

## State boundaries

### Source repository

The repository contains code, catalogs, and templates. It should not contain generated machine state, credentials, captures, installed package trees, or logs.

### Managed workspace

`$AIAgentRoot` contains generated state and local MCP runtimes. Every path is derived at run time. The source repository's runtime helpers and docs are copied into the workspace so validation and troubleshooting do not depend on the clone remaining in place.

### Existing user state

Existing software, repositories, configs, and logs are discovered in place. The bootstrapper does not relocate them. Sensitive config/log roots are inventory entries but are not Filesystem MCP roots unless explicitly opted in.

### Hermes state

Hermes configuration remains owned by Hermes. The bootstrapper generates a JSON merge fragment and a human-readable YAML equivalent. The Python merge helper:

1. Parses the existing YAML safely.
2. Rejects non-mapping roots and unmanaged fragment keys.
3. Preserves unrelated top-level settings.
4. Preserves MCP servers with names not managed by this project.
5. Deep-merges same-name managed servers when replacement is enabled.
6. Creates a timestamp/hash backup.
7. Writes through a same-directory temporary file and atomically replaces the target.

## Idempotency strategy

- Discovery is always the source of truth; installation results are not assumed.
- Catalog versions and package identities are explicit; npm transitives carry lockfile integrity hashes.
- `winget install --exact` is called only for a missing/outdated component.
- The process PATH is rebuilt from machine, user, and current values after installation.
- Directory creation uses `-Force` without removing user content.
- Debug templates do not overwrite an existing non-empty file.
- Generated inventories/config are replaced deterministically.
- MCP package installs target managed local directories.
- Hermes merge creates no new backup when the resulting mapping is unchanged.

## Access model

`access-map.json` distinguishes:

- generated workspace roots (low risk),
- explicitly approved project roots (medium risk),
- additional, config, log, user, software, and whole-drive roots (high risk).

Discovered sensitive software/config/log/user locations remain visible as `approved: false` review candidates. Only existing and approved entries become Filesystem MCP command arguments. Discovery does not equal authorization. In interactive mode, discovered projects are shown for selection; in noninteractive mode, only explicit `-ProjectRoot` values are approved.

The map is not a universal sandbox. Dedicated Windows, Git, Docker, and Playwright servers retain their own capabilities.

## MCP process lifecycle

The generated local entries use Hermes-managed stdio with `lazy: true`. Hermes executes each server's pinned `command` and exact `args`, owns its stdin/stdout JSON-RPC channel, and supervises Filesystem, Memory, Windows, Git, Docker, and Playwright on demand. Per the [Hermes MCP configuration reference](https://hermes-agent.nousresearch.com/docs/reference/mcp-config-reference), lazy mode uses the on-disk schema cache and falls back to a normal eager connection when that cache is missing or stale. Launching any of these servers independently or at Windows logon leaves it without the Hermes-owned transport and creates a redundant process.

`Scripts\Open-InteractiveMcpSetup.ps1` is an explicit operator workflow that opens a separate visible PowerShell window. The managed path remains `npm ci` against the integrity lock; exact-version `npx` preparation is separately warned because it may populate the user cache outside that lock. Playwright browser installation is visible and explicit, but process startup remains client-owned.

Python MCP tools use explicit interpreter minors (Windows 3.14; Git and Docker 3.12). Installation performs a no-cache clean reinstall with a reviewed transitive-dependency upload cutoff, followed by `uv pip check`, installed-wheel file checks, isolated entrypoint imports, and a no-op console-launcher smoke test that does not start a second MCP session. Schema-v2 `mcp-installation.json` stores per-tool evidence; generation accepts an existing managed executable only when that evidence matches the current exact package pin. A failed or legacy verification therefore produces an exact-version `uvx` review fragment instead of silently publishing a known-broken local shim. `Scripts\Repair-PythonMcpTools.ps1` updates only managed uv state and the installation manifest; it never assumes ownership of client subprocesses or settings.

The canonical server set is translated into separate fragments for Hermes, Claude Desktop, Claude Code, Codex, VS Code, Gemini CLI, GitHub Copilot, Cursor, and Windsurf. Claude Desktop receives only local stdio entries because its settings file ignores remote URL servers; Microsoft Learn is recorded as a manual Desktop connector. Each client owns only the subprocesses it launches. Fragments are generated centrally but never merged into non-Hermes client settings automatically, because those files can contain unrelated settings or credentials.

## Data artifacts

| Artifact | Consumer |
|---|---|
| `environment.before.json` | Installation comparison/audit |
| `environment.json` | Hermes prompt, operator, validation, diagnostics |
| `projects.json` | Operator and access approval workflow |
| `access-map.json` | Filesystem MCP generation and security review |
| `mcp-installation.json` | Validation and fallback diagnosis |
| `mcp-launch-modes.json` | Local package vs on-demand fallback diagnosis |
| `hermes-mcp.json` | Safe Hermes semantic merge input |
| `hermes-mcp.yaml` | Human-reviewable Hermes YAML equivalent |
| `claude-mcp.json` | Claude Desktop local-stdio `mcpServers` fragment |
| `claude-code-mcp.json` | Claude Code stdio/HTTP `mcpServers` project fragment |
| `codex-mcp.toml` | Codex CLI `mcp_servers` TOML fragment |
| `vscode-mcp.json` | VS Code `servers` fragment |
| `gemini-mcp.json` | Gemini CLI `mcpServers` fragment |
| `copilot-mcp.json`, `cursor-mcp.json`, `windsurf-mcp.json` | Portable client-specific `mcpServers` fragments |
| `mcp-client-targets.json` | Artifact formats and common Windows destinations |
| `validation-latest.json` | Automation and remediation |
| `SetupSummary.md` | Operator handoff |

## Expandability

To add software:

1. Add a catalog entry with command aliases, Winget ID, version policy, and registry patterns.
2. Add known-location candidates only when needed.
3. Add the key to installation/validation policy.
4. Add a thin `Install-<Name>.ps1` wrapper if standalone use is valuable.
5. Add catalog tests.

To add an MCP server:

1. Pin its package and source in `mcp-packages.json`.
2. Install it in the appropriate isolated runtime.
3. Generate a Hermes entry with explicit trust, timeouts, environment, and narrow arguments.
4. Add it to runtime validation, system prompt, report, docs, and tests.
5. Document authority that is not constrained by Filesystem MCP roots.
