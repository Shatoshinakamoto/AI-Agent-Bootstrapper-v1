from __future__ import annotations

from datetime import datetime
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def load(relative: str):
    return json.loads((ROOT / relative).read_text(encoding="utf-8"))


def test_software_catalog_has_unique_required_components() -> None:
    catalog = load("Config/software-catalog.json")
    entries = catalog["software"]
    by_key = {entry["key"]: entry for entry in entries}
    assert len(by_key) == len(entries)
    expected = {
        "Git",
        "PowerShell",
        "Python",
        "Node",
        "Npm",
        "Npx",
        "Docker",
        "Wireshark",
        "Npcap",
        "Sysinternals",
        "Uv",
        "Uvx",
        "Hermes",
        "Sysmon",
    }
    assert expected <= set(by_key)
    for key in ("Git", "PowerShell", "Python", "Node", "Docker", "Wireshark", "Sysinternals", "Uv"):
        assert by_key[key]["wingetId"], key
        assert by_key[key]["commands"], key
    assert by_key["Sysinternals"]["wingetFallback"] == {
        "id": "9P7KNL5RWT25",
        "source": "msstore",
    }


def test_mcp_catalog_is_pinned_and_complete() -> None:
    catalog = load("Config/mcp-packages.json")
    assert catalog["schemaVersion"] == 2
    cutoff = datetime.fromisoformat(catalog["pythonResolutionCutoff"].replace("Z", "+00:00"))
    assert cutoff.tzinfo is not None
    packages = catalog["packages"]
    assert {"windows", "filesystem", "git", "docker", "playwright", "learn", "memory", "yaml"} <= set(packages)
    semantic = re.compile(r"^\d+(?:\.\d+){1,3}(?:[-+][A-Za-z0-9.-]+)?$")
    for name, package in packages.items():
        if package["ecosystem"] in {"npm", "pypi"}:
            assert semantic.match(package["version"]), (name, package["version"])
            assert package["version"].lower() not in {"latest", "main", "master", "*"}
            assert package["package"]
        assert package["source"].startswith("https://")
    assert packages["learn"]["url"] == "https://learn.microsoft.com/api/mcp"
    assert packages["filesystem"]["requiresNode"] == ">=24"
    assert packages["memory"]["requiresNode"] == ">=24"
    assert packages["windows"]["requiresPython"] == ">=3.14"
    expected_python = {"windows": "3.14", "git": "3.12", "docker": "3.12"}
    expected_failure_imports = {
        "windows": "anyio",
        "git": "click",
        "docker": "annotated_types",
    }
    for name, python_minor in expected_python.items():
        package = packages[name]
        assert package["toolPython"] == python_minor
        assert package["startupImports"][0]
        assert expected_failure_imports[name] in package["startupImports"]


def test_npm_lock_matches_catalog_and_pins_integrity() -> None:
    catalog = load("Config/mcp-packages.json")["packages"]
    package = load("Config/mcp-npm-package.json")
    lock = load("Config/mcp-npm-package-lock.json")
    expected = {
        catalog[name]["package"]: catalog[name]["version"]
        for name in ("filesystem", "playwright", "memory")
    }
    assert package["dependencies"] == expected
    assert lock["packages"][""]["dependencies"] == expected
    for path, entry in lock["packages"].items():
        if path:
            assert entry.get("version")
            assert entry.get("integrity", "").startswith("sha512-")


def test_windows_powershell_launcher_and_core_are_split() -> None:
    launcher = (ROOT / "Bootstrap.ps1").read_text(encoding="utf-8")
    core = (ROOT / "Bootstrap.Core.ps1").read_text(encoding="utf-8")
    assert launcher.startswith("#requires -Version 5.1")
    assert core.startswith("#requires -Version 7.2")
    assert "Microsoft.PowerShell" in launcher
    assert "Bootstrap.Core.ps1" in launcher
    assert "AI_AGENT_BOOTSTRAP_PARAMETERS" in launcher
    assert "[switch]$OpenInteractiveMcpSetup" in launcher
    assert "[switch]$OpenInteractiveMcpSetup" in core


def test_registry_discovery_guards_optional_values_under_strict_mode() -> None:
    source = (ROOT / "Discovery/Discover-Software.ps1").read_text(encoding="utf-8")
    assert "$_.WindowsInstaller" not in source
    assert "$properties['WindowsInstaller']" in source
    assert "[AllowEmptyCollection()][object[]]$RegistryRecords" in source
    assert "Microsoft.SysinternalsSuite_8wekyb3d8bbwe\\Procmon.exe" in source


def test_configuration_discovery_accepts_an_empty_candidate_list() -> None:
    source = (ROOT / "Discovery/Discover-Configurations.ps1").read_text(encoding="utf-8")
    assert "[AllowEmptyCollection()][System.Collections.Generic.List[object]]$List" in source


def test_winget_upgrade_falls_back_and_busy_installs_retry() -> None:
    source = (ROOT / "Install/Install-Software.ps1").read_text(encoding="utf-8")
    assert "@('upgrade', 'install')" in source
    assert "$noApplicationsFoundExitCode = -1978335212" in source
    assert "$installInProgressExitCode = -1978334974" in source
    assert "Start-Sleep -Seconds 15" in source
    assert "@('--source', $Source)" in source
    assert "$entry.PSObject.Properties['wingetFallback']" in source


def test_powershell_does_not_assign_read_only_automatic_variables() -> None:
    assignment = re.compile(
        r"(?i)(?<![\w:])\$(home|host|pid|pwd|pshome|executioncontext|shellid|psversiontable)"
        r"\s*(?:[+\-*/%]?=(?!=)|\+\+|--)"
    )
    violations: list[str] = []
    for path in sorted((*ROOT.rglob("*.ps1"), *ROOT.rglob("*.psm1"))):
        for line_number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
            if assignment.search(line):
                violations.append(f"{path.relative_to(ROOT)}:{line_number}: {line.strip()}")
    assert not violations, "Assignments to read-only automatic variables:\n" + "\n".join(violations)


def test_generated_config_code_mentions_all_required_servers_and_safety_flags() -> None:
    source = (ROOT / "MCP/Generate-HermesConfig.ps1").read_text(encoding="utf-8")
    for name in ("windows", "filesystem", "git", "docker", "playwright", "microsoft-learn", "memory"):
        assert name in source
    assert "trust = 'untrusted'" in source
    assert source.count("lazy = $true") == 6
    assert "Test-IsSimpleYamlMapping" in source
    assert "-is [pscustomobject]" not in source
    assert "Refusing to write Hermes YAML because a scalar path was serialized" in source
    assert "--allow-unrestricted-file-access" not in source
    assert "--no-sandbox" not in source
    assert "--isolated" in source


def test_multi_client_mcp_artifacts_cover_major_windows_developer_clients() -> None:
    core = (ROOT / "Bootstrap.Core.ps1").read_text(encoding="utf-8")
    source = (ROOT / "MCP/Generate-ClientConfigs.ps1").read_text(encoding="utf-8")
    assert "MCP\\Generate-ClientConfigs.ps1" in core
    for artifact in (
        "claude-mcp.json",
        "claude-code-mcp.json",
        "codex-mcp.toml",
        "vscode-mcp.json",
        "gemini-mcp.json",
        "copilot-mcp.json",
        "cursor-mcp.json",
        "windsurf-mcp.json",
        "mcp-client-targets.json",
    ):
        assert artifact in source
    assert "mcpServers" in source
    assert "mcp_servers" in source
    assert "servers =" in source
    assert "httpUrl" in source
    assert "trust'] = $false" in source
    assert "-Format ClaudeDesktop" in source
    assert "-Format ClaudeCode" in source
    assert "Claude Desktop ignores remote servers" in source
    assert "--scope user" in source
    assert "--scope local" in source
    assert "schemaVersion = 2" in source
    assert "@latest" not in source
    assert "Generated fragments never overwrite an existing client configuration" in source


def test_interactive_mcp_setup_keeps_hermes_as_process_lifecycle_owner() -> None:
    core = (ROOT / "Bootstrap.Core.ps1").read_text(encoding="utf-8")
    interactive = (ROOT / "Scripts/Open-InteractiveMcpSetup.ps1").read_text(encoding="utf-8")
    validation = (ROOT / "Validation/Invoke-Validation.ps1").read_text(encoding="utf-8")
    assert core.index("$interactiveMcpSetupScript =") < core.index("Stage 6 of 9")
    assert "Start-Process" in interactive and "-EncodedCommand" in interactive
    assert "'--package' $spec '--call'" in interactive
    assert "@latest" not in interactive
    assert "Hermes still owns each process and stdin/stdout channel" in interactive
    assert "Register-ScheduledTask" not in interactive
    assert "playwright-mcp-http" not in interactive
    for name in (
        "Start-PlaywrightMcpServer.ps1",
        "Stop-PlaywrightMcpServer.ps1",
        "Register-PlaywrightMcpStartup.ps1",
        "Unregister-PlaywrightMcpStartup.ps1",
    ):
        assert not (ROOT / "Scripts" / name).exists()
    assert "Legacy Playwright startup task" in validation
    assert "Hermes now owns the stdio server lifecycle" in validation
    assert "Playwright HTTP binding" not in validation


def test_no_unpinned_runtime_package_invocations_in_generated_config() -> None:
    source = (ROOT / "MCP/Generate-HermesConfig.ps1").read_text(encoding="utf-8")
    assert '"$($Package.package)@$($Package.version)"' in source
    assert '"$($Package.package)==$($Package.version)"' in source


def test_python_mcp_install_is_clean_reinstalled_and_verified() -> None:
    source = (ROOT / "MCP/Install-MCPs.ps1").read_text(encoding="utf-8")
    for option in ("'--reinstall'", "'--refresh'", "'--no-cache'", "'--exclude-newer'", "'--python'"):
        assert option in source
    assert "$PackageCatalog.PSObject.Properties['pythonResolutionCutoff']" in source
    assert "'--no-config', 'pip', 'check', '--python'" in source
    assert "importlib.metadata.version" in source
    assert "installed_distribution.locate_file" in source
    assert "importlib.import_module" in source
    assert "Test-UvMcpExecutable" in source
    assert "$startInfo.Environment['PYTHONPATH'] = $probeRoot" in source
    assert "$process.WaitForExit($TimeoutMilliseconds)" in source
    assert "$process.Kill($true)" in source
    assert "$Package.toolPython" in source
    assert "schemaVersion = 2" in source
    # Repair the environment as a whole; do not paper over only the three
    # imports from one observed traceback with ad-hoc uv --with arguments.
    assert "'--with'" not in source


def test_failed_python_mcp_verification_cannot_publish_a_local_shim() -> None:
    source = (ROOT / "MCP/Generate-HermesConfig.ps1").read_text(encoding="utf-8")
    validation = (ROOT / "Validation/Invoke-Validation.ps1").read_text(encoding="utf-8")
    assert "Test-VerifiedUvMcpTool" in source
    assert "$record[0].verification" not in source  # guarded property access is required under strict mode
    assert "$verificationSuccessProperty.Value" in source
    assert "mcp-installation.json" in source
    assert "$verifiedUvPackages.Count -eq 3" in validation
    assert "Repair-PythonMcpTools.ps1" in validation


def test_python_mcp_repair_preserves_client_ownership_and_configuration() -> None:
    repair = (ROOT / "Scripts/Repair-PythonMcpTools.ps1").read_text(encoding="utf-8")
    workspace = (ROOT / "Workspace/Create-AIWorkspace.ps1").read_text(encoding="utf-8")
    assert "Install-UvMcpPackages" in repair
    assert "Stop-Process" not in repair
    assert "never stops client-owned processes" in repair
    assert "Client configuration files will not be read, merged, or overwritten" in repair
    assert "claude_desktop_config.json" not in repair
    assert "Merge-HermesConfig" not in repair
    assert "'Templates', 'Hermes', 'MCP'" in workspace


def test_known_partial_uv_environment_signatures_have_documented_repair() -> None:
    troubleshooting = (ROOT / "Docs/TROUBLESHOOTING.md").read_text(encoding="utf-8")
    for module in ("click", "anyio", "annotated_types"):
        assert f"No module named '{module}'" in troubleshooting
    assert "Repair-PythonMcpTools.ps1" in troubleshooting
    assert "not that the client needs `cmd /C`" in troubleshooting
