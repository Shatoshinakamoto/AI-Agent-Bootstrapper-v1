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

## Implementation sequence & status

| Stage | Description | Status | Notes |
|---|---|---|---|
| **1** | Document endpoint and credential requirements without changing current defaults. | `[x]` Complete | Documented in this file (`Docs/NEXUS-WORKFLOW-INTEGRATION.md`) and linked from `README.md` (`f3d5eb0`, `308609d`); shared contract published in [`../../nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md`](../../nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md). |
| **2** | Add read-only connectivity discovery and schema compatibility checks. | `[ ]` Planned | Not yet implemented; must validate TLS/Ed25519 identity and fail closed before writing any config. |
| **3** | Add an opt-in configuration preview with secret references, not secret values. | `[ ]` Planned | Not yet implemented; generated MCP fragments must stay merge-only and secret-free. |
| **4** | Add explicit apply/rollback with backup and validation. | `[ ]` Planned | Not yet implemented; must reuse atomic replacement + backup pattern (`Merge-HermesConfig.ps1`). |
| **5** | Test denied roots, malformed URLs, expired credentials, certificate mismatch, and prompt-injection-bearing outputs. | `[ ]` Planned | Blocked on Stages 2–4 implementation; negative security tests required before enabling opt-in apply. |

## Externally blocked & environment items

- **Live workstation provisioning:** Live Winget installs, Sysmon driver/service installation, ProcMon scheduled tasks, and Docker Desktop WSL/Hyper-V first-run provisioning require a clean/dedicated interactive Windows 11 target workstation (`Docs/MANUAL-STEPS.md`).

Reference: [NEXUS shared workflow contract (local sibling repo)](../../nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md) · [Upstream GitHub mirror](https://github.com/Shatoshinakamoto/nexus-engine/blob/main/docs/research/cross-project-agent-workflows-and-world-models.md).
