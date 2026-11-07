# Security guide

## Threat model

This workstation intentionally gives an AI agent access to development and diagnostic tooling. The primary risks are:

- accidental or prompt-injected file modification,
- disclosure of source code, credentials, personal data, logs, or browser state,
- host impact through Docker daemon control,
- process/registry/PowerShell impact through Windows MCP,
- repository mutation through Git MCP,
- external side effects through browser automation,
- persistence and high-volume sensitive evidence from transcripts, ProcMon, Sysmon, packet capture, and Memory MCP,
- dependency/package compromise.

The bootstrapper uses narrow defaults, pinned packages, explicit approval switches, backups, and validation. It does not make these tools safe for untrusted autonomous operation.

## Non-negotiable boundaries

1. Do not store API keys, passwords, private keys, recovery codes, cookies, or bearer tokens in the AI-Agent workspace.
2. Do not expose `.ssh`, password-manager stores, browser profiles, cloud credential directories, Docker auth config, or an entire user profile to Filesystem MCP.
3. Do not use Hermes YOLO mode or `approvals.mode: off` for this toolset.
4. Do not disable Defender, firewall, UAC, endpoint monitoring, TLS verification, or browser sandboxing to fix connectivity.
5. Do not treat a Docker container as a security sandbox from Docker MCP.
6. Review every persistent logging policy and retention period.
7. Keep generated config and package catalogs under source control; keep generated machine state and logs out of Git.

## MCP authority

### Filesystem MCP

The server receives only the roots in `access-map.json`. It can still read, create, modify, move, and delete files allowed by NTFS inside those roots. A root is a capability boundary, not a read-only mount.

Whole-drive access is disabled by default. `-WholeDriveRoot` triggers a high-risk confirmation. Noninteractive use additionally requires `-ApproveHighRiskAccess`.

### Windows MCP

Windows MCP overlaps Filesystem MCP and can expose desktop automation, processes, PowerShell, registry, and Windows filesystem capabilities. Filesystem roots do **not** constrain it. The generated Hermes entry is `trust: untrusted`, disables anonymized telemetry, and uses the balanced control policy, but operators must inspect the actual advertised tools and approvals.

### Git MCP

Git MCP can mutate repositories depending on its tool surface. Use `-ConstrainGitToPrimaryProject` when exactly one approved repository should be bound at server launch. Without that option, the server can accept repository paths per call, subject to process/NTFS access.

### Docker MCP

Docker daemon access can mount host paths, expose secrets from containers, alter networks, start privileged workloads, and remove data. Treat it as host-adjacent administrative capability. Never grant a model permission to pull/run an unreviewed image or mount sensitive host directories.

### Playwright MCP

The generated configuration uses an isolated in-memory browser profile, does not grant persistent browser permissions, does not disable the sandbox, and does not enable unrestricted file access. It redacts common URL token parameter names in tool output. This is defense in depth, not a guarantee: web pages and screenshots can still contain secrets or personal data.

Do not point it at a daily-use browser profile. Add allowed origins only after reviewing redirect and third-party request behavior; origin lists are not complete security boundaries.

The generated Hermes transport uses stdio with `lazy: true`, which limits the server lifetime to the Hermes session. Every supported client fragment likewise lets that client own the Playwright process and its stdin/stdout channel. Do not register a separate logon process or expose browser automation through a persistent network listener. Never disable the browser sandbox, grant unrestricted file access, or enable shared browser context without a reviewed requirement.

### Microsoft Learn MCP

The official anonymous Microsoft Learn endpoint is remote. Queries and metadata leave the workstation. Its generated entry is untrusted and has no credentials. Do not send proprietary source, logs, or customer data in documentation queries.

### Memory MCP

Memory persists to `MCP\Memory\memory.jsonl`. Store only non-sensitive facts. Memory can outlive a chat and influence future reasoning. Review and delete stale or untrusted entries.

### Multiple MCP clients

Claude, Codex, VS Code, Gemini CLI, Copilot, Cursor, Windsurf, and Hermes each enforce different trust and approval models. A setting such as Hermes `trust: untrusted` does not transfer to another client. The generated fragments use only supported conservative fields—such as Gemini `trust: false`—and otherwise rely on the destination client's prompts. Review those prompts and never assume identical policy.

Claude Desktop and Claude Code also have different configuration surfaces. Desktop receives local stdio servers through `claude_desktop_config.json`, while remote Microsoft Learn access must be added and approved separately through Desktop's Connectors UI. Claude Code's project `.mcp.json` supports both transports and requires project-server approval. Do not move a remote URL or environment placeholder between these surfaces without reviewing the destination client's behavior.

Each active client launches its own stdio subprocesses. Loading every fragment simultaneously duplicates process, filesystem, Docker, browser, and memory capabilities; enable only clients that are actively needed. Multiple Memory subprocesses also target the same `MCP\Memory\memory.jsonl`, so avoid concurrent writers. Generated fragments contain no credentials and never overwrite destination files automatically.

## Package supply chain

- npm/PyPI package identities and exact versions are pinned in `Config/mcp-packages.json`.
- npm top-level and transitive versions/integrity hashes are locked in `Config/mcp-npm-package-lock.json`; installation uses `npm ci --ignore-scripts` in a local managed prefix and disables audit/fund network noise.
- uv tools use managed tool/bin directories.
- On-demand `npx`/`uvx` is a fallback only when local installation is skipped or fails; it can fetch code on first server connection. The visible interactive setup uses exact `package@version` specs and never `@latest`, but npx cache preparation remains outside the managed transitive lock and therefore requires separate confirmation.
- Winget IDs are exact but Winget sources and publisher signatures remain external trust dependencies.
- The optional Hermes installer is a mutable remote PowerShell script. It is never run without both `-InstallHermes` and `-AcceptRemoteScripts`. The downloaded file's SHA-256 is logged, but no immutable hash is pinned.

For a high-assurance environment, mirror packages internally, validate publisher signatures and hashes, disable on-demand fallback, and review catalog changes through pull requests.

## Hermes config safety

The merge helper uses `yaml.safe_load`/`safe_dump`; it does not instantiate arbitrary YAML objects. It rejects:

- symlink targets,
- non-mapping YAML roots,
- non-object JSON fragments,
- fragment top-level keys other than `mcp` and `mcp_servers`,
- MCP entries without `command` or `url`.

It backs up before a changed write and uses same-directory atomic replacement. PyYAML does not preserve comments or presentation style. Settings and unknown mapping keys are preserved, but review the generated diff and backup path.

Recommended flow:

```powershell
D:\AI-Agent\Hermes\Merge-HermesConfig.ps1 -AIAgentRoot D:\AI-Agent -DryRun
# inspect Config\hermes-mcp.yaml and the dry-run output
D:\AI-Agent\Hermes\Merge-HermesConfig.ps1 -AIAgentRoot D:\AI-Agent
```

## Sensitive discovery

`environment.json` records paths, versions, user/computer names, and installation state. It does not intentionally read secret values. Configuration discovery records exact paths but does not parse `.env`, Docker auth, npm tokens, or credential contents.

The following access-map switches are high risk:

- `-IncludeSensitiveConfigRoots`
- `-IncludeExistingLogRoots`
- `-IncludeUserFolders`
- `-IncludeDetectedSoftwareRoots`
- `-AdditionalFilesystemRoot`
- `-WholeDriveRoot`

A directory can contain sensitive descendants not visible during setup. Review the final `access-map.json` every time these switches are used.

## Logging and evidence

### PowerShell transcripts

Transcripts can capture commands, command output, paths, prompts, and secrets. Enabling the helper is opt-in and creates a profile backup. Restrict directory ACLs, define retention, and disable it when no longer needed.

### ProcMon

ProcMon records file, registry, process, and network metadata. Traces can become very large and reveal sensitive paths. On-demand capture is preferred. The scheduled task helper requires explicit elevation and should have a short retention process.

### Sysmon

Sysmon installs a persistent driver/service and writes to the Windows event log. The included XML is a starter policy, not a universal production policy. Review event volume, schema compatibility, exclusions, privacy, forwarding, and retention with the system owner before installation.

### Docker logs

Container logs often include application secrets. The collection helper omits inspect environment values, but free-form logs are not redacted.

### Packet capture

Npcap/Wireshark can capture credentials, tokens, personal data, and other users' traffic. Decide explicitly whether non-admin capture, raw 802.11 support, loopback capture, and WinPcap compatibility are permitted. Follow organizational consent and retention policies.

## File permissions

The bootstrapper relies on existing NTFS permissions and does not silently rewrite ACLs. For shared systems:

1. Place `$AIAgentRoot` in a user-owned directory.
2. Verify inherited ACLs with `Get-Acl`.
3. Remove broad write access that is not needed.
4. Encrypt sensitive evidence at rest where policy requires it.
5. Never share raw logs/captures before review and redaction.

## Incident/rollback steps

1. Stop Hermes and MCP subprocesses.
2. Disable or remove the ProcMon scheduled task.
3. Stop transcripts in open sessions and remove the profile hook.
4. Stop/disable Sysmon only under an approved incident procedure; preserve evidence first.
5. Restore the latest Hermes backup from `Backups\Hermes`.
6. Remove unapproved roots from `access-map.json`, regenerate config, and merge again.
7. Rotate any credential that may have appeared in logs, prompts, browser state, or memory.
8. Preserve hashes and timestamps for evidence before cleanup.
