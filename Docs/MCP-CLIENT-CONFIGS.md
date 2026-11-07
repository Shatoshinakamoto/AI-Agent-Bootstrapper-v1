# MCP client configuration artifacts

The bootstrapper builds one pinned server set and translates it into reviewable fragments for major Windows 11 developer clients. Every fragment uses the same absolute managed executables or exact-version `npx`/`uvx` fallback selected during bootstrap. No fragment contains API keys, tokens, or `@latest` package references.

These are **merge fragments**, not permission to overwrite an existing client configuration. Back up the destination, merge only the documented top-level server object or TOML tables, restart the client, and inspect every advertised tool before approving a write.

## Generated files and destinations

| Client | Generated artifact | Server object/format | Common Windows destination |
|---|---|---|---|
| Hermes Desktop | `Config\hermes-mcp.yaml` (review) and `hermes-mcp.json` (merge input) | `mcp_servers` YAML | Use `Hermes\Merge-HermesConfig.ps1` |
| Claude Desktop | `Config\claude-mcp.json` | `mcpServers` JSON | `%APPDATA%\Claude\claude_desktop_config.json` |
| Claude Code | `Config\claude-mcp.json` | `mcpServers` JSON | `<workspace>\.mcp.json` |
| OpenAI Codex CLI | `Config\codex-mcp.toml` | `[mcp_servers."name"]` TOML tables | `%USERPROFILE%\.codex\config.toml` |
| Visual Studio Code / Copilot | `Config\vscode-mcp.json` | `servers` JSON | `<workspace>\.vscode\mcp.json` |
| Google Gemini CLI | `Config\gemini-mcp.json` | `mcpServers` JSON | `%USERPROFILE%\.gemini\settings.json` or `<workspace>\.gemini\settings.json` |
| GitHub Copilot CLI/coding agent | `Config\copilot-mcp.json` | portable `mcpServers` JSON | `%COPILOT_HOME%\mcp-config.json`, `%USERPROFILE%\.copilot\mcp-config.json`, or `<workspace>\.mcp.json` |
| Cursor | `Config\cursor-mcp.json` | portable `mcpServers` JSON | `%USERPROFILE%\.cursor\mcp.json` or `<workspace>\.cursor\mcp.json` |
| Windsurf | `Config\windsurf-mcp.json` | portable `mcpServers` JSON | `%USERPROFILE%\.codeium\windsurf\mcp_config.json` |

`Config\mcp-client-targets.json` records these destinations in machine-readable form. Client versions can change schemas or locations; verify against the installed client's documentation before merging. Extension-managed clients without a stable standalone file contract (for example, some Cline or Roo Code releases) should be configured through their UI using the generated portable values rather than by editing extension storage.

## Transport translation

- Windows, Filesystem, Git, Docker, Playwright, and Memory remain stdio servers. The active client executes `command` plus `args` and owns that subprocess's stdin/stdout channel.
- Microsoft Learn remains a remote HTTP server. Its endpoint is translated to each client's HTTP field (`url` or Gemini's `httpUrl`).
- Hermes receives its supported `lazy`, trust, and timeout fields.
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

For Gemini CLI, use `/mcp list`; for VS Code, run **MCP: List Servers**. Claude Code exposes `claude mcp list`. Cursor and Windsurf provide MCP status in their settings interfaces.

## References

- [Hermes MCP configuration reference](https://hermes-agent.nousresearch.com/docs/reference/mcp-config-reference)
- [Claude Code MCP documentation](https://code.claude.com/docs/en/mcp)
- [OpenAI Codex MCP documentation](https://developers.openai.com/codex/mcp)
- [VS Code MCP configuration reference](https://code.visualstudio.com/docs/agents/reference/mcp-configuration)
- [Gemini CLI MCP server documentation](https://github.com/google-gemini/gemini-cli/blob/main/docs/tools/mcp-server.md)
