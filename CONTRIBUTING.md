# Contributing

## Principles

Changes must preserve these invariants:

- discover before install and rediscover afterward,
- derive generated paths from `$AIAgentRoot`,
- default to narrow access and explicit high-risk opt-ins,
- never write credentials into generated config,
- pin executable package dependencies,
- preserve existing Hermes settings through backup and semantic merge,
- make disruptive/persistent changes reviewable,
- produce actionable PASS/FAIL/WARNING remediation,
- remain rerunnable.

## Development

Use PowerShell 7.2+ on Windows for native testing and Python 3.12+ for platform-neutral tests.

```bash
python -m venv .venv
. .venv/bin/activate
pip install -r Tests/requirements.txt
pytest -q Tests
```

```powershell
.\Tests\Invoke-PowerShellTests.ps1
powershell.exe -NoProfile -File .\Tests\Invoke-WindowsPowerShellLauncherTest.ps1
.\Bootstrap.ps1 -WhatIf -AIAgentRoot C:\AI-Agent-Test
```

Do not test installation/monitoring helpers on a production workstation without authorization and rollback planning.

## Catalog updates

For every software/MCP version change:

1. Verify the exact package identity with its authoritative registry/upstream.
2. Review release notes and runtime requirements.
3. Pin an exact version; do not use `latest`, branches, or unbounded ranges.
4. Update minimum Node/Python/software requirements if necessary.
5. Test launch arguments and executable/entrypoint paths.
6. Update tests and docs.
7. Explain security-relevant changes in the pull request.

## Pull requests

Include:

- problem and scope,
- safety impact and new authority (if any),
- idempotency behavior,
- rollback,
- tests run and platform,
- screenshots/log excerpts only after redaction.

Never commit generated workspaces, MCP package trees, transcripts, captures, logs, environment inventories, user paths, or credentials.
