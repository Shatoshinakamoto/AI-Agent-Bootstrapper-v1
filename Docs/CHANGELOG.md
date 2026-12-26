# Changelog

All notable changes to `AI-Agent-Bootstrapper-v1` are documented in [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format.

## [Unreleased] — 2026-12-23

### Fixed
- **Test dependency vulnerability (`Tests/requirements.txt`):**
  - Updated `pytest` pin from `8.4.2` to `9.2.0` to resolve `CVE-2025-71176` / `PYSEC-2026-1845` (MEDIUM, fixed in `>= 9.0.3`) flagged by `trivy fs` and `pip-audit`, matching the verified host test runtime.
- **Strict-mode software discovery in `Discovery/Build-AccessMap.ps1`:**
  - Added `Get-OptionalPropertyValue` with PowerShell comment-based help and `SECURITY:` documentation to read optional fields (`software`, `installLocation`, `kind`, `path`, `product`) safely across both `IDictionary` and `PSCustomObject` records under `Set-StrictMode -Version Latest`, resolving the `Tests/Invoke-PowerShellTests.ps1:95` `Build-McpAccessMap` failure.
  - Added regression assertions in `Tests/Invoke-PowerShellTests.ps1` verifying `PSObject` software entries with and without `installLocation` pass strict mode and remain denied by default.

### Added
- **Documentation & Project Memory (`Docs/`):**
  - Added [`Docs/README.md`](README.md), `Docs/CHANGELOG.md`, and [`Docs/SECURITY-LOG.md`](SECURITY-LOG.md).
  - Synced [`Docs/project-memory/`](project-memory/README.md) (`--privacy public`, 49 files verified against `manifest.json`) while preserving git-tracked `Docs/` casing, and enforced LF line endings in `.gitattributes`.
  - Verified `Tests/test_powershell_syntax.py` (`tree-sitter-powershell 0.26.4`, `1 passed`) alongside `gitleaks 8.30.1`, `trivy 0.77.0`, `pip-audit 2.10.1`, and `semgrep 1.190.0` host security scans in [`Docs/SECURITY-LOG.md`](SECURITY-LOG.md).
  - Updated [`Docs/NEXUS-WORKFLOW-INTEGRATION.md`](NEXUS-WORKFLOW-INTEGRATION.md) and [`../README.md`](../README.md) with local sibling links to `nexus-engine/docs/research/cross-project-agent-workflows-and-world-models.md`, explicit Stages 1–5 status, and remaining live-provisioning blockers.

## Earlier Recent Commits

- **`308609d`, `f3d5eb0`:** Documented optional NEXUS workstation integration proposal in `Docs/NEXUS-WORKFLOW-INTEGRATION.md` and linked it in `README.md`.
- **`a4647ed` (`PR #7`):** Added managed Python MCP tool repair (`Scripts/Repair-PythonMcpTools.ps1`) and schema-v2 integrity verification checks (`Test-UvMcpTool`, `New-PythonMcpLaunch`).
- **`6e77032`, `c022440` (`PR #6`):** Split Claude Desktop (`claude-mcp.json`) vs. Claude Code (`claude-code-mcp.json`) MCP fragments, documented scopes, and added Windows diagnostics.
- **`35c3554`, `1e09b19`, `40a9313`, `b3e6229` (`PR #5`):** Added interactive MCP setup window, Playwright startup failsafe, Hermes YAML fix, and multi-client MCP fragment generation (`Config/mcp-client-targets.json`).
