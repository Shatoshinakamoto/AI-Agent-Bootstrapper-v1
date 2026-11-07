# MCP client configuration artifacts

The bootstrapper builds one pinned server set and translates it into reviewable fragments for major Windows 11 developer clients. Every fragment uses the same absolute managed executables or exact-version `npx`/`uvx` fallback selected during bootstrap. No fragment contains API keys, tokens, or `@latest` package references.

These are **merge fragments**, not permission to overwrite an existing client configuration. Back up the destination, merge only the documented top-level server object or TOML tables, restart the client, and inspect every advertised tool before approving a write.

## Generated files and destinations

| Client | Generated artifact | Server object/format | Common Windows destination |
|---|---|---|---|
| Hermes Desktop | `Config\hermes-mcp.yaml` (review) and `hermes-mcp.json` (merge input) | `mcp_servers` YAML | Use `Hermes\Merge-HermesConfig.ps1` |
| Claude Desktop | `Config\claude-mcp.json` | `mcpServers` JSON; local stdio only | `%APPDATA%\Claude\claude_desktop_config.json` |
| Claude Code | `Config\claude-code-mcp.json` | `mcpServers` JSON; stdio and HTTP | `<workspace>\.mcp.json` |
| OpenAI Codex CLI | `Config\codex-mcp.toml` | `[mcp_servers."name"]` TOML tables | `%USERPROFILE%\.codex\config.toml` |
| Visual Studio Code / Copilot | `Config\vscode-mcp.json` | `servers` JSON | `<workspace>\.vscode\mcp.json` |
| Google Gemini CLI | `Config\gemini-mcp.json` | `mcpServers` JSON | `%USERPROFILE%\.gemini\settings.json` or `<workspace>\.gemini\settings.json` |
| GitHub Copilot CLI/coding agent | `Config\copilot-mcp.json` | portable `mcpServers` JSON | `%COPILOT_HOME%\mcp-config.json`, `%USERPROFILE%\.copilot\mcp-config.json`, or `<workspace>\.mcp.json` |
| Cursor | `Config\cursor-mcp.json` | portable `mcpServers` JSON | `%USERPROFILE%\.cursor\mcp.json` or `<workspace>\.cursor\mcp.json` |
| Windsurf | `Config\windsurf-mcp.json` | portable `mcpServers` JSON | `%USERPROFILE%\.codeium\windsurf\mcp_config.json` |

`Config\mcp-client-targets.json` records these destinations, the Claude Desktop remote-connector requirement, and safe Claude Code scope guidance in machine-readable form. Client versions can change schemas or locations; verify against the installed client's documentation before merging. Extension-managed clients without a stable standalone file contract (for example, some Cline or Roo Code releases) should be configured through their UI using the generated portable values rather than by editing extension storage.

## Claude Desktop and Claude Code are different targets

Do not use one Claude fragment for both products.

### Claude Desktop

`Config\claude-mcp.json` follows Anthropic's documented desktop structure:

```json
{
  "mcpServers": {
    "server-name": {
      "command": "C:\\absolute\\path\\to\\executable.exe",
      "args": ["ordered", "arguments"],
      "env": {
        "NAME": "literal value"
      }
    }
  }
}
```

The fragment contains only the six local stdio servers: Windows, Filesystem, Git, Docker, Playwright, and Memory. It intentionally excludes Microsoft Learn. Anthropic's current public guidance says Claude Desktop and Claude.ai ignore remote URL servers placed in `claude_desktop_config.json`; add Microsoft Learn through **Settings → Connectors → Add custom connector** with:

```text
Name: Microsoft Learn
URL:  https://learn.microsoft.com/api/mcp
```

Claude Desktop is a GUI process and does not load a terminal's `.env` file. The generated fragment therefore uses absolute command paths, keeps safe literal values such as `MEMORY_FILE_PATH`, and does not emit unresolved `${NAME}` placeholders. If Docker requires non-default `DOCKER_HOST`, TLS, certificate-path, or context values, add reviewed literal values to Docker's `env` block or define them as persistent user environment variables before starting Desktop. Never place a token in the generated workspace.

Some older third-party Windows instructions recommend changing every npm launch to `cmd /C`. The current official MCP 2026-07-28 Claude Desktop guide uses `"command": "npx"` directly on Windows, without that wrapper. The bootstrapper normally avoids the question entirely by invoking an absolute `node.exe` with the pinned local JavaScript entrypoint. Do not alter the canonical command or prepend a shell unless the installed client's server log identifies that exact spawn problem; if generation selected an `npx` fallback, first repair the managed local package installation and regenerate.

Fully exit Claude Desktop before editing its config, preserve every unrelated top-level setting and existing server, restart it, and test one server at a time. On Windows, inspect `%APPDATA%\Claude\logs\mcp.log` and `mcp-server-<name>.log` for the actual spawn or protocol error.

### Claude Code

`Config\claude-code-mcp.json` is a separate project fragment. It contains all seven servers and uses Claude Code's current schema:

- local entries explicitly set `"type": "stdio"` and preserve the exact canonical `command`, ordered `args`, and supported environment references;
- Microsoft Learn sets `"type": "http"` and `"url"`;
- per-server `timeout` values are emitted in milliseconds, as Claude Code expects;
- the top-level object remains `mcpServers`—not VS Code's `servers` and not Hermes/Codex `mcp_servers`.

After merging it into the workspace `.mcp.json`, approve the project-scoped servers when Claude Code prompts. Then run:

```powershell
claude mcp list
claude doctor
```

Claude Code supports three scopes:

| Scope | Storage/visibility | Safe setup method |
|---|---|---|
| `project` | `<workspace>\.mcp.json`; shareable with the project | Merge the reviewed generated `mcpServers` object. |
| `user` | `%USERPROFILE%\.claude.json`; available across projects | Import each reviewed entry with `claude mcp add` or `add-json --scope user`. |
| `local` | Project-specific private data in `%USERPROFILE%\.claude.json` | Import each reviewed entry with `claude mcp add` or `add-json --scope local` (the CLI default). |

Do not replace `.claude.json` with the generated fragment; it contains other Claude state and settings. For example, to review and import only the Filesystem entry at user scope:

```powershell
$fragment = Get-Content "$AIAgentRoot\Config\claude-code-mcp.json" -Raw | ConvertFrom-Json
$serverJson = $fragment.mcpServers.filesystem | ConvertTo-Json -Depth 30 -Compress
claude mcp add-json --scope user filesystem $serverJson
```

Repeat deliberately for only the servers that should have that scope.

Claude Code's `timeout` field controls tool-call duration, not process startup. If a managed Windows server needs more than Claude Code's default startup window, launch Claude Code from a session with a reviewed startup limit:

```powershell
$env:MCP_TIMEOUT = '180000'
claude
```

For temporary diagnosis, add `--debug=mcp` or use a debug file. Do not add `cmd /c` wrappers merely because a command path ends in `.cmd`; current Claude Code releases support native Windows MCP spawning, and the normal managed artifacts use absolute `.exe`/Node entrypoint paths whenever local installation succeeded.

## Transport translation

- Windows, Filesystem, Git, Docker, Playwright, and Memory remain stdio servers. The active client executes `command` plus `args` and owns that subprocess's stdin/stdout channel.
- Microsoft Learn remains a remote HTTP server, except that Claude Desktop receives it through the Connectors UI rather than `claude_desktop_config.json`.
- Hermes receives its supported `lazy`, trust, and timeout fields.
- Claude Code receives explicit transport types, millisecond tool timeouts, and `${NAME}` environment references.
- Codex receives `startup_timeout_sec`, `tool_timeout_sec`, and `env_vars` for explicitly inherited Docker variables.
- VS Code receives `type: "stdio"`/`"http"` and `${env:NAME}` references.
- Gemini receives millisecond timeouts and `trust: false`, preserving tool confirmations.
- Portable `mcpServers` fragments intentionally omit non-portable trust, timeout, and environment-expansion extensions.

## Safe merge workflow

1. Close or stop the destination client's MCP sessions.
2. Back up its existing configuration, especially if it contains credentials.
3. Merge only the generated server entries. Preserve unrelated settings and user-defined servers.
4. Never copy a fragment over an existing full config file.
5. Restart the client and test one server at a time, beginning with read-only operations.
6. Keep only the clients you actively use enabled. Each client starts its own copy of a stdio server; enabling the same stack in several open clients duplicates processes and capabilities. Multiple Memory server processes also share `MCP\Memory\memory.jsonl`, so avoid concurrent writers.

Example backup for Claude Desktop:

```powershell
$target = Join-Path $env:APPDATA 'Claude\claude_desktop_config.json'
if (Test-Path -LiteralPath $target) {
    Copy-Item -LiteralPath $target -Destination "$target.backup-$(Get-Date -Format yyyyMMdd-HHmmss)"
}
```

For Codex, merge the generated TOML tables rather than replacing the full file. Confirm what Codex loaded with:

```powershell
codex mcp list
```

For Gemini CLI, use `/mcp list`; for VS Code, run **MCP: List Servers**. Cursor and Windsurf provide MCP status in their settings interfaces.

## References

- [Official MCP 2026-07-28 guide: connect Claude Desktop to local servers](https://modelcontextprotocol.io/docs/2026-07-28/develop/connect-local-servers)
- [Anthropic Claude Code MCP documentation](https://code.claude.com/docs/en/mcp)
- [Anthropic remote HTTP scaffold: Desktop/Claude.ai connector requirement](https://github.com/anthropics/claude-plugins-official/blob/main/plugins/mcp-server-dev/skills/build-mcp-server/references/remote-http-scaffold.md)
- [Anthropic quickstart: documented Desktop stdio structure and environment behavior](https://github.com/anthropics/claude-quickstarts/blob/main/managed-agents/mcp-server-typescript/skill.md)
- [Hermes MCP configuration reference](https://hermes-agent.nousresearch.com/docs/reference/mcp-config-reference)
- [OpenAI Codex MCP documentation](https://developers.openai.com/codex/mcp)
- [VS Code MCP configuration reference](https://code.visualstudio.com/docs/agents/reference/mcp-configuration)
- [Gemini CLI MCP server documentation](https://github.com/google-gemini/gemini-cli/blob/main/docs/tools/mcp-server.md)
