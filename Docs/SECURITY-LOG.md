# Security Log

Tracks security hardening changes, strict-mode boundary fixes, dependency posture, and verification handoff status for `AI-Agent-Bootstrapper-v1` (governed by `nexus-engine/CLAUDE.md` alongside [`SECURITY.md`](SECURITY.md)).

## 2026-12-23 — Host Syntax Suite, Security Scanners & `Tests/requirements.txt` Remediation
- **Type:** verification / dependency remediation
- **CVE / CWE / advisory:** CVE-2025-71176 / PYSEC-2026-1845 (`pytest < 9.0.3`, MEDIUM — insecure temporary directory handling), CWE-1395, CWE-829
- **Affected:** `Tests/requirements.txt`, `Tests/test_powershell_syntax.py`, `.github/workflows/ci.yml` (documented only), `Docs/SECURITY-LOG.md`, `Docs/CHANGELOG.md`, `Docs/NEXUS-WORKFLOW-INTEGRATION.md`
- **What changed:**
  - Unblocked and verified `Tests/test_powershell_syntax.py` with `tree-sitter-powershell 0.26.4` on Python 3.14 (`1 passed`).
  - Ran host security scanners: `gitleaks 8.30.1` (`--source .` across 22 commits and `--no-git --source Docs/project-memory`), `trivy 0.77.0` (`trivy fs`), `pip-audit 2.10.1`, `semgrep 1.190.0`, and verified 0 `*.sh` shell scripts exist (`shellcheck` N/A).
  - Updated `Tests/requirements.txt` from `pytest==8.4.2` to `pytest==9.2.0` after `trivy fs` and `pip-audit` flagged `CVE-2025-71176` / `PYSEC-2026-1845` (fixed in `>= 9.0.3`, matching the verified host `pytest 9.2.0` runtime), then re-verified `trivy fs` and `pip-audit` report `0` vulnerabilities.
  - Recorded `semgrep` finding (`yaml.github-actions.security.github-actions-mutable-action-tag`, 3 mutable `@v4`/`@v5` tags in `.github/workflows/ci.yml`) for future SHA-pinning hardening.
- **Verification:**
  - `python -m pytest -q Tests/test_powershell_syntax.py` — PASS (`1 passed`)
  - `python -m pytest -q Tests/test_catalogs.py Tests/test_merge_hermes_config.py` — PASS (`23 passed`)
  - `pwsh -NoProfile -File .\Tests\Invoke-PowerShellTests.ps1` — PASS (`PASS=262 FAIL=0`)
  - `powershell.exe -NoProfile -File .\Tests\Invoke-WindowsPowerShellLauncherTest.ps1` — PASS
  - `gitleaks detect --source . --no-banner` — PASS (`22 commits scanned`, `no leaks found`)
  - `gitleaks detect --no-git --source Docs/project-memory --no-banner` — PASS (`no leaks found`)
  - `trivy fs --quiet .` — PASS (`0` vulnerabilities after `pytest==9.2.0` update)
  - `pip-audit -r Tests/requirements.txt` — PASS (`No known vulnerabilities found` after `pytest==9.2.0` update)
  - `semgrep scan --config auto --exclude Docs/project-memory --quiet .` — `0` findings in PowerShell/Python/JSON/Docs; `3` mutable GitHub Actions tag advisories in `.github/workflows/ci.yml` (`actions/checkout@v4`, `actions/setup-python@v5`)
  - `shellcheck` — N/A (`0` `*.sh` scripts in repository)
  - `python -I ..\nexus-engine\scripts\sync_project_memory.py check --dest Docs/project-memory` — PASS (`check: ok (49 files, public)`)

## 2026-12-23 — Strict-Mode Safe Property Access in `Build-McpAccessMap` & Project-Memory Sync
- **Type:** hardening / patch
- **CVE / CWE / advisory:** CWE-755 (Improper Handling of Exceptional Conditions), CWE-276, CWE-200, CWE-359, NIST SP 800-53 AC-6 / SI-17 / SC-28
- **Affected:** `Discovery/Build-AccessMap.ps1`, `Tests/Invoke-PowerShellTests.ps1`, `Docs/project-memory/**`, `.gitattributes`, `Docs/README.md`, `Docs/CHANGELOG.md`, `Docs/SECURITY-LOG.md`, `Docs/NEXUS-WORKFLOW-INTEGRATION.md`, `README.md`
- **What changed:**
  - Added `Get-OptionalPropertyValue` in `Discovery/Build-AccessMap.ps1` so `Build-McpAccessMap` inspects optional keys (`software`, `installLocation`, `kind`, `path`, `product`) safely across `IDictionary` and `PSCustomObject` inputs without raising `PropertyNotFoundStrict` under `Set-StrictMode -Version Latest`, while preserving default-deny (`Approved = $false`) for `Software`, `Configuration`, `ExistingLog`, and `UserData` candidates.
  - Added strict-mode regression assertions in `Tests/Invoke-PowerShellTests.ps1` for `PSObject` software entries with and without `installLocation`.
  - Synced `Docs/project-memory/` (`--privacy public`, preserving `Docs/` casing) and enforced LF endings via `.gitattributes`.
- **Why it is secure now:** Access-map generation no longer crashes on partial discovery metadata while retaining strict mode globally and keeping every sensitive/software root denied unless explicitly opted in. Public project-memory files pass `R01`–`R08` redaction and SHA-256 verification.
- **Verification:**
  - `pwsh -NoProfile -File .\Tests\Invoke-PowerShellTests.ps1` — PASS (`PASS=262 FAIL=0`)
  - `powershell.exe -NoProfile -File .\Tests\Invoke-WindowsPowerShellLauncherTest.ps1` — PASS
  - `python -m pytest -q Tests/test_catalogs.py Tests/test_merge_hermes_config.py` — PASS (`23 passed`)
  - `python -I ..\nexus-engine\scripts\sync_project_memory.py check --dest Docs/project-memory` — PASS (`check: ok (49 files, public)`)

## 2026-12-23 (Earlier) — Optional NEXUS Integration Boundary & Supply-Chain Controls
- **Type:** hardening / documentation
- **CVE / CWE / advisory:** CWE-295, CWE-798, NIST AC-6 / SC-8
- **Affected:** `Docs/NEXUS-WORKFLOW-INTEGRATION.md`, `Config/mcp-packages.json`, `Config/mcp-npm-package-lock.json`, `Scripts/Repair-PythonMcpTools.ps1`
- **What changed:** Documented non-negotiable opt-in boundaries for optional NEXUS integration (user-configured gateway only, TLS/identity verification, Windows Credential Manager secrets, merge-only previews, no `SYSTEM` execution, no replacement of local MCP trust or filesystem root allowlists).
- **Why it is secure now:** Current defaults remain standalone and unmodified until Stages 2–5 are implemented with fail-closed validation and negative security tests.

## Externally Blocked Verification & Handoff Status

1. **Live Windows 11 Workstation Provisioning:**
   - Live Winget package installations, Sysmon driver/service installation, ProcMon scheduled task registration, Docker Desktop WSL/Hyper-V setup, and live Hermes/MCP server execution require a clean/dedicated interactive Windows 11 target VM/machine (`Docs/MANUAL-STEPS.md`).
2. **GitHub Actions Commit-SHA Pinning (Low-Risk CI Hardening Backlog):**
   - `semgrep` flagged mutable action tags (`actions/checkout@v4`, `actions/setup-python@v5`) in `.github/workflows/ci.yml`; pin to verified 40-character commit SHAs in a dedicated CI update.
