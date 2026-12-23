# NEXUS Workflow Integration Notes

**Status:** optional workstation integration proposal; this bootstrapper remains independently useful and does not require NEXUS Engine.

The AI-Agent Bootstrapper can eventually provision a developer workstation that uses NEXUS as a workflow/model backend. This should be an opt-in adapter, not an automatic change to every configured AI client.

## Proposed setup experience

- Discover a user-configured NEXUS gateway endpoint; never assume a hosted URL or port.
- Validate TLS, server identity, and compatibility before writing configuration.
- Store credentials in the Windows credential manager or another OS secret store; do not write keys into generated MCP fragments, logs, or repository files.
- Generate a reviewable client configuration fragment only after explicit selection.
- Scope filesystem/MCP roots to user-approved project directories; do not expand to whole drives.
- Display which data leaves the workstation, which model/provider receives it, and whether the route is local or remote.
- Keep all generated client configuration merge-only and reviewable; never overwrite existing settings automatically.

## Security requirements

- Do not run the bootstrapper as SYSTEM.
- Preserve least-privilege defaults and explicit opt-ins.
- NEXUS workflow authorization does not replace local MCP server trust, filesystem root controls, or per-tool approval.
- Never silently enable unattended agent execution.
- Treat remote agent outputs as untrusted and retain local review before applying changes.
- Fail closed on certificate, identity, policy, or schema mismatch.

## Implementation sequence

1. Document endpoint and credential requirements without changing current defaults.
2. Add read-only connectivity discovery and schema compatibility checks.
3. Add an opt-in configuration preview with secret references, not secret values.
4. Add explicit apply/rollback with backup and validation.
5. Test denied roots, malformed URLs, expired credentials, certificate mismatch, and prompt-injection-bearing outputs.

Reference: [NEXUS shared workflow contract](https://github.com/Shatoshinakamoto/nexus-engine/blob/main/docs/research/cross-project-agent-workflows-and-world-models.md).
