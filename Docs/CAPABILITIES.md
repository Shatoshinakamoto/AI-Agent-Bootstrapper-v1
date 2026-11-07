# Capability and debugging guide

## Why servers overlap

The stack deliberately provides several views of the same workstation. Correlation is more useful than forcing every task through one broad server.

| Question | Preferred source | Corroborating source |
|---|---|---|
| What files/config changed? | Git or Filesystem MCP | ProcMon/Sysmon evidence |
| Why did a process fail? | Windows MCP (read-only inspection) | PowerShell transcript, Sysmon |
| Why is a container unhealthy? | Docker MCP | Collected Docker logs, project config |
| Is behavior documented/supported? | Microsoft Learn MCP | Machine version inventory |
| Is a web workflow broken? | Playwright MCP | App/container logs, Git diff |
| What did we learn previously? | Workspace notes or Memory MCP | Re-verify against current evidence |

Use the narrowest source first. Overlap is for corroboration, not permission escalation.

## Capability boundaries

### Windows MCP

Useful for Windows-specific process, registry, shell, desktop, and system inspection. It is the broadest local MCP and should begin read-only. Ask before:

- running PowerShell or executables,
- changing registry values,
- starting/stopping processes or services,
- desktop input/click/type operations,
- writing/deleting files.

### Filesystem MCP

Use for deterministic file reads, directory listings, searches, and approved edits. Its roots are generated from `access-map.json`. Prefer it over Windows MCP for project files because its path boundary is explicit.

### Git MCP

Use for repository status, diff, history, branches, and carefully approved changes. Always inspect status/diff before and after any write. Never discard, reset, clean, force-push, rewrite history, or change remotes without explicit authorization and rollback planning.

### Docker MCP

Use for daemon/container/image/network/volume state. Listing and log reads should precede mutation. Starting an image or mounting a path can execute code with significant host impact.

### Playwright MCP

Use for reproducible UI/browser evidence. The generated configuration uses an isolated browser and records automatic artifacts under `Logs\Playwright`. Avoid authentication and external form submission during initial testing.

### Microsoft Learn MCP

Use for current Microsoft product documentation and supported procedures. Documentation is not proof of machine state; correlate it with detected versions/config.

### Memory MCP

Use for non-sensitive, durable facts such as a verified fix, affected version, or test result. Do not use it as an evidence archive or secret store.

## Standard debugging workflow

1. **Define the symptom.** Include exact time window, expected/actual result, affected project/container/process, and reproduction.
2. **Declare the safety boundary.** State which writes, restarts, network calls, or external actions are not authorized.
3. **Load machine context.** Read `environment.json`, `projects.json`, and `access-map.json`.
4. **Preserve repository evidence.** Record Git status/diff before changing files.
5. **Collect the narrowest evidence.** Application/container logs first; targeted ProcMon/Sysmon only when needed.
6. **Normalize time.** Record timezone/UTC and correlate timestamps across sources.
7. **Separate facts and hypotheses.** Cite file paths, commands, event IDs, container IDs, or commits.
8. **Verify documentation.** Match guidance to the actual installed version.
9. **Propose the smallest reversible fix.** Include impact, rollback, and a focused test.
10. **Obtain approval.** Do not bundle unrelated writes into one approval.
11. **Apply and verify.** Check command results, Git diff, service/container state, and user-visible behavior.
12. **Document.** Store non-sensitive evidence/decision references in `Workspace\Sessions`; promote only verified fixes to `KnownFixes`.

## Evidence quality

Prefer evidence in this order:

1. Reproducible command/test result
2. Structured application or service event
3. Git diff/config actually loaded by the process
4. Timestamp-correlated system trace
5. Official version-matched documentation
6. Human recollection or model inference

Report confidence as high/medium/low and say what evidence could falsify the conclusion.

## Suggested prompts

### Read-only environment assessment

> Read the environment, project, and access-map JSON files. Summarize versions, approved roots, missing requirements, and validation warnings. Do not run commands or modify anything. Separate observations from recommendations.

### Repository diagnosis

> In the approved repository, inspect Git status, diff, relevant manifests, and the last five commits. Identify likely causes of the reported failure. Do not checkout, stage, commit, reset, clean, or edit. Cite exact files and commits.

### Container diagnosis

> List Docker engine/version, containers, health, and recent logs for the named service. Do not pull, build, start, stop, restart, exec, remove, prune, or alter networks/volumes. Correlate log timestamps with the reported failure.

### Change proposal

> Propose the smallest reversible change. Before making it, list exact files/commands, expected impact, rollback, and verification. Wait for explicit approval. After approval, make only that change and show the resulting diff/test output.

### Browser reproduction

> In an isolated browser context, reproduce the local test case without signing in, submitting external forms, uploading files, granting permissions, or downloading. Capture the minimal screenshot/console/network evidence and cite artifact paths.

### Microsoft documentation verification

> Use Microsoft Learn to find guidance for the detected Windows/product version. Cite it, explain whether it applies to this machine, and do not change the machine.

## Report template

A strong final diagnosis contains:

```text
Symptom and scope
Observed facts (with evidence)
Timeline
Most likely root cause and confidence
Alternative hypotheses
Change made or proposed
Rollback
Verification result
Residual risk
Next steps
```

## Actions requiring explicit approval

- any file write/delete/move outside generated log/report output,
- Git stage/commit/checkout/merge/rebase/reset/clean/push or remote changes,
- Docker start/stop/restart/exec/build/pull/remove/prune/mount/network/volume changes,
- process/service/registry/task changes,
- PowerShell execution beyond an agreed read-only command,
- browser sign-in, upload, download, permission, purchase, message, or form submission,
- whole-drive or sensitive-directory access,
- enabling persistent logs/monitoring,
- storing durable Memory MCP facts.
