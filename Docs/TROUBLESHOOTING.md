# Troubleshooting

Start with:

- `$AIAgentRoot\Config\SetupSummary.md`
- `$AIAgentRoot\Logs\Bootstrap\bootstrap-*.log`
- `$AIAgentRoot\Logs\Validation\validation-latest.json`
- `$AIAgentRoot\Config\environment.json`
- `$AIAgentRoot\Config\mcp-launch-modes.json`

Do not publish these files without reviewing paths, user/computer names, logs, and tool output.

## Bootstrap will not start

### A `#requires` error appears in Windows PowerShell 5.1

Current releases use a Windows PowerShell 5.1-compatible `Bootstrap.ps1` launcher and keep the PowerShell 7 requirement in `Bootstrap.Core.ps1`. If `Bootstrap.ps1` itself still begins with `#requires -Version 7.2`, update/re-download the repository.

The launcher normally finds or installs PowerShell automatically. To diagnose manually:

```powershell
Get-Content .\Bootstrap.ps1 -First 1
Get-Command pwsh.exe -ErrorAction SilentlyContinue
winget install --id Microsoft.PowerShell --exact
pwsh -NoProfile -File .\Bootstrap.ps1
```

When `-SkipInstall` is supplied, PowerShell 7.2+ must already be installed.

### Execution policy blocks scripts

Use a process-scoped exception after reviewing the source:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Bootstrap.ps1
```

Do not weaken machine policy if it is centrally managed.

### Root is unsafe or invalid

The bootstrapper rejects drive roots, files, unavailable drives, Windows, Program Files, and ProgramData. Use a nested path on an available local drive:

```powershell
.\Bootstrap.ps1 -AIAgentRoot E:\AI-Agent
```

## Winget problems

Verify App Installer and sources:

```powershell
winget --info
winget source list
winget source update
```

If a package is installed through Chocolatey, Scoop, MSI, ZIP, or manually, make sure its executable is on PATH or in a known install location. Reopen PowerShell after installer PATH changes and rerun with `-SkipInstall`.

If organizational policy blocks Winget, install approved equivalents manually, then rerun discovery.

## Version remains old after installation

A different executable may appear earlier on PATH:

```powershell
Get-Command git,node,python,pwsh,uv -All | Format-Table CommandType,Name,Version,Source
$env:Path -split ';'
```

Remove stale aliases only after identifying their owner. Python's Microsoft Store execution aliases can shadow a real interpreter; manage them in Windows “App execution aliases” or call the Python launcher explicitly.

## Docker CLI exists but engine is unavailable

```powershell
docker context ls
docker version
docker info
wsl --status
wsl --list --verbose
```

Launch Docker Desktop and complete first run. Check whether the expected Docker context is active and whether WSL/Hyper-V is enabled by policy. Do not enable privileged settings or insecure daemon TCP endpoints as a shortcut.

## npm MCP install fails

Check versions and proxy/registry policy:

```powershell
node --version
npm --version
npm config get registry
npm config get proxy
```

Current catalog requirements include Node 24+ for Memory MCP. Remove an incomplete managed package folder only after stopping Hermes, then rerun:

```powershell
Remove-Item "$AIAgentRoot\MCP\Packages\npm" -Recurse -Force
.\Bootstrap.ps1 -AIAgentRoot $AIAgentRoot -SkipInstall
```

The generated config may use a pinned `npx` fallback if local install is unavailable. This downloads on first launch and is less predictable; restore the local install for production use.

## uv/Python MCP install fails

```powershell
uv --version
uv python list
uv tool list --show-paths
```

The managed runtimes are explicit rather than “whatever Python is newest”: Windows MCP uses Python 3.14 because its pinned package requires it, while Git and Docker use Python 3.12. If policy blocks uv-managed Python downloads, install approved 3.14 and 3.12 distributions and make them discoverable.

Managed uv state is under:

- `$AIAgentRoot\MCP\Packages\uv-tools`
- `$AIAgentRoot\MCP\bin`

A successful `uv tool install` exit code alone is not sufficient. The bootstrapper now clean-reinstalls without the wheel cache, runs `uv pip check` against each isolated interpreter, verifies every installed wheel file plus the exact package and Python versions, imports the server entrypoint and known startup dependency, smoke-tests the managed console launcher without starting a real MCP session, and records the result in `Config\mcp-installation.json` schema v2.

These Claude/Hermes log signatures mean the managed Python environment is partial or corrupt—not that the client needs `cmd /C`:

| Server | Typical traceback |
|---|---|
| Git | `ModuleNotFoundError: No module named 'click'` |
| Windows | `ModuleNotFoundError: No module named 'anyio'` |
| Docker | `ModuleNotFoundError: No module named 'annotated_types'` |

Safely repair all three environments without changing any client configuration:

1. Fully exit Claude Desktop, Hermes Desktop, and any other client using the generated Python MCP commands. The repair helper never kills client-owned processes.
2. From the updated source checkout, run:

```powershell
& .\Scripts\Repair-PythonMcpTools.ps1 -AIAgentRoot 'D:\AI-Agent'
```

   After the updated bootstrapper has refreshed the managed helpers, the equivalent workspace command is:

```powershell
& "$AIAgentRoot\Scripts\Repair-PythonMcpTools.ps1" -AIAgentRoot $AIAgentRoot
```

3. Confirm all three rows report `success=True` and inspect `$AIAgentRoot\Config\mcp-installation.json`.
4. Restart one client and test Windows, Git, and Docker one at a time. For Hermes-owned initialization, use `hermes mcp test windows`, `hermes mcp test git`, and `hermes mcp test docker`; for Claude Desktop, restart it fully and recheck each `mcp-server-<name>.log`.

The helper uses the existing exact top-level package pins, performs a fresh dependency resolution bounded by the catalog's reviewed upload cutoff, and touches only `MCP\Packages\uv-tools`, `MCP\bin`, and the installation manifest. It does not merge, replace, or edit live Hermes, Claude Desktop, Claude Code, or other client settings. Use `-WhatIf` to review its targets. Do not manually delete managed directories while an MCP process is running.

## Hermes config merge fails

### Multiple config files

Specify the exact target:

```powershell
& "$AIAgentRoot\Hermes\Merge-HermesConfig.ps1" `
  -AIAgentRoot $AIAgentRoot `
  -HermesConfigPath 'C:\Users\me\AppData\Local\hermes\config.yaml' `
  -DryRun
```

### Invalid YAML

The helper refuses malformed YAML and does not write a target. Validate/fix the existing file or restore a known-good Hermes backup. Do not replace it blindly with the generated fragment because unrelated provider/profile settings would be lost.

### PyYAML/uv download blocked

The merge helper runs pinned `PyYAML` through uv. If external package access is prohibited, use an approved internal mirror or manually merge the human-readable `Config\hermes-mcp.yaml`. Preserve unrelated keys and create a backup first.

### Restore a backup

Stop Hermes, inspect backup timestamps/hashes, then:

```powershell
Copy-Item "$AIAgentRoot\Backups\Hermes\config.<timestamp>.<hash>.yaml" `
  -Destination '<actual Hermes config path>' `
  -Force
```

## `hermes mcp test` fails

Test one server and inspect full output:

```powershell
hermes mcp test filesystem
Get-Content "$AIAgentRoot\Config\mcp-launch-modes.json"
```

Common causes:

| Server | Common cause | Action |
|---|---|---|
| Windows | Python <3.14, first uv startup, desktop/session policy | Verify managed executable and run in an interactive Windows session |
| Filesystem | Missing root, Node too old, malformed path | Inspect `access-map.json`; reconnect drive; verify Node |
| Git | Repository unavailable or Git missing | Verify path, `.git`, and `git --version` |
| Docker | Desktop/daemon not running | Complete Docker first run and run `docker info` |
| Playwright | Browser missing or user-interface session unavailable | Run `Install-PlaywrightBrowser.ps1`; keep isolated mode |
| Microsoft Learn | Proxy/TLS/network policy | Verify HTTPS access without disabling TLS verification |
| Memory | Node <24 or path permissions | Verify Node and write access to `MCP\Memory` |

After changing config, restart Hermes Desktop or run `/reload-mcp`.

## Claude Desktop reports that MCP servers failed to start

Use `Config\claude-mcp.json` only for Claude Desktop. It contains six local stdio entries under `mcpServers`. It deliberately does **not** contain Microsoft Learn: Anthropic's current guidance says Desktop ignores remote URL entries in `claude_desktop_config.json`. Add `https://learn.microsoft.com/api/mcp` through **Settings → Connectors → Add custom connector** instead.

1. Fully exit Claude Desktop.
2. Validate `%APPDATA%\Claude\claude_desktop_config.json` as JSON and preserve unrelated settings.
3. Confirm every generated absolute `command` path and Node script path in `args` still exists.
4. Temporarily merge and test one server at a time to identify the failing process.
5. Restart Desktop after each config edit and inspect its MCP logs/status.

On Windows, collect the actual per-server reason rather than guessing from the UI summary:

```powershell
$claudeLogRoot = Join-Path $env:APPDATA 'Claude\logs'
Get-ChildItem -LiteralPath $claudeLogRoot -Filter 'mcp*.log' -ErrorAction SilentlyContinue |
    ForEach-Object { "`n=== $($_.Name) ==="; Get-Content -LiteralPath $_.FullName -Tail 100 }
```

Claude Desktop does not load a terminal's `.env`. Safe literal values are included in generated `env` blocks, but unresolved `${NAME}` references are omitted. If Docker uses a non-default host, TLS path, or context, add reviewed literal values to Docker's Desktop entry or define persistent user environment variables before launching Desktop. If a log specifically reports an unresolved `${APPDATA}` path, add the fully expanded, non-secret `APPDATA` value to that server's `env` object and restart Desktop. Do not copy credentials into the generated fragment.

Current official MCP documentation runs `npx` directly in the Windows Desktop configuration; it does not require a blanket `cmd /C` wrapper. The normal managed artifact is even narrower—absolute `node.exe` plus a pinned local script. Preserve that canonical launch and diagnose a fallback from its log before introducing a shell wrapper. If the log reaches an absolute managed `.exe` and then reports missing `click`, `anyio`, or `annotated_types`, use the verified Python repair procedure above; changing the Claude command cannot restore packages inside that executable's isolated environment.

Hermes uses lazy startup and longer canonical connection windows, while Claude Desktop can start several entries together. A server working in Hermes therefore proves its command and arguments but does not prove Desktop has the same environment or enough startup time.

## Claude Code does not load the project MCPs

Use `Config\claude-code-mcp.json`, not the Desktop fragment. Merge its `mcpServers` object into `<workspace>\.mcp.json`, accept Claude Code's project-server approval prompt, then run:

```powershell
claude mcp list
claude doctor
```

The Code fragment explicitly uses `type: "stdio"` for local entries, `type: "http"` plus `url` for Microsoft Learn, `${NAME}` environment references, and millisecond tool timeouts. For a slow Windows startup, launch Claude Code with a larger host startup window:

```powershell
$env:MCP_TIMEOUT = '180000'
claude --debug=mcp
```

Do not rename `mcpServers` to VS Code's `servers` or Hermes/Codex `mcp_servers`. Do not copy Hermes-only `lazy` or `trust` fields into Claude.

## Codex, VS Code, Gemini, Copilot, Cursor, or Windsurf does not load MCPs

The generated files are fragments and are not copied into client settings automatically. Check `Config\mcp-client-targets.json` and `Docs\MCP-CLIENT-CONFIGS.md`, then confirm that you merged the correct top-level object:

- Gemini, Copilot, Cursor, and Windsurf use the generated `mcpServers` object.
- VS Code uses the generated `servers` object in `.vscode\mcp.json`.
- Codex uses the generated `[mcp_servers."name"]` TOML tables.

Confirm the generated absolute executable and entrypoint paths still exist, then use the client's MCP list/status command. If package availability changed, rerun the bootstrapper so all fragments are regenerated from one launch definition.

## Filesystem server cannot see a project

Discovery does not grant access automatically. Confirm the root in:

```powershell
Get-Content "$AIAgentRoot\Config\access-map.json" -Raw | ConvertFrom-Json
```

Rerun with explicit approval:

```powershell
.\Bootstrap.ps1 -AIAgentRoot $AIAgentRoot -ProjectRoot D:\src\project -SkipInstall
```

Then merge config and reload MCP. Do not solve a narrow missing path by granting the entire drive.

## Playwright cannot read/upload a file

The server intentionally does not use `--allow-unrestricted-file-access`. Put test fixtures inside an approved workspace/project root and launch Hermes from the intended workspace context. Keep uploads non-sensitive. Avoid persistent profile or secrets-file options.

## A legacy Playwright startup task is detected

Current generated config uses Hermes-owned lazy stdio and does not need a startup task or network listener. If validation finds the task created by an earlier preview, inspect it, stop only the verified process it launched, and remove the task:

```powershell
Get-ScheduledTask -TaskName 'AI-Agent Playwright MCP' -ErrorAction SilentlyContinue | Format-List *
Unregister-ScheduledTask -TaskName 'AI-Agent Playwright MCP' -Confirm:$false
```

Merge the normal `Config\hermes-mcp.json` fragment, restart Hermes (or run `/reload-mcp`), and test `hermes mcp test playwright`. Do not replace stdio with a persistent listener merely to make startup independent of Hermes.

## ProcMon not found or the Sysinternals ZIP hash does not match

The community Winget package downloads a Microsoft-hosted ZIP whose contents can change before its manifest hash is refreshed. The bootstrapper never bypasses a hash mismatch; it falls back to Microsoft's signed Store package (`9P7KNL5RWT25`). Sysinternals may then be exposed through Windows app-execution aliases instead of a traditional install directory. Confirm:

```powershell
Get-Command Procmon64.exe,Procmon.exe -ErrorAction SilentlyContinue
Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WindowsApps" -Filter 'Procmon*.exe' -Recurse -Depth 2
Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter Procmon64.exe -Recurse -Depth 5
```

If both sources failed, retry the signed Store package without overriding any security checks:

```powershell
winget install --id 9P7KNL5RWT25 --source msstore --exact --accept-package-agreements --accept-source-agreements
```

Then open a new terminal and rerun validation.

## Sysmon install/update fails

Run from elevated PowerShell 7 and verify the binary/policy:

```powershell
Get-Command Sysmon64.exe,Sysmon.exe -ErrorAction SilentlyContinue
[xml](Get-Content "$AIAgentRoot\Config\sysmonconfig.xml" -Raw) | Out-Null
Get-Service Sysmon,Sysmon64 -ErrorAction SilentlyContinue
```

A schema-version error means the policy and installed Sysmon version differ. Use `sysmon64.exe -s` to inspect the supported schema and update the reviewed XML. Do not uninstall a monitored service without authorization.

## PowerShell transcript hook causes host issues

Disable and inspect the profile backup:

```powershell
& "$AIAgentRoot\Scripts\Disable-PowerShellTranscription.ps1"
$PROFILE.CurrentUserAllHosts
```

The hook intentionally skips remoting server hosts and suppresses transcript startup errors, but specialized hosts may impose their own profile policy.

## Project scan is slow

Use explicit roots and disable common-folder scanning:

```powershell
.\Bootstrap.ps1 `
  -AIAgentRoot D:\AI-Agent `
  -ProjectRoot D:\src\project `
  -SkipProjectScan
```

The scanner bounds depth, skips reparse points and heavy directories, and does not scan whole drives by default.

## Rerun/clean recovery

Prefer rerunning over deleting the workspace. If managed MCP package state is corrupt:

1. Stop Hermes/Desktop.
2. Back up `Config`, `Hermes`, `Workspace`, and any needed logs.
3. Remove only the affected managed package subdirectory.
4. Rerun with the same `$AIAgentRoot` and explicit project roots.
5. Review/merge and retest.

Never delete existing source repositories, external config directories, or logs based only on discovery output.
