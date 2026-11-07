from __future__ import annotations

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


def test_mcp_catalog_is_pinned_and_complete() -> None:
    catalog = load("Config/mcp-packages.json")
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


def test_generated_config_code_mentions_all_required_servers_and_safety_flags() -> None:
    source = (ROOT / "MCP/Generate-HermesConfig.ps1").read_text(encoding="utf-8")
    for name in ("windows", "filesystem", "git", "docker", "playwright", "microsoft-learn", "memory"):
        assert name in source
    assert "trust = 'untrusted'" in source
    assert "--allow-unrestricted-file-access" not in source
    assert "--no-sandbox" not in source
    assert "--isolated" in source


def test_no_unpinned_runtime_package_invocations_in_generated_config() -> None:
    source = (ROOT / "MCP/Generate-HermesConfig.ps1").read_text(encoding="utf-8")
    assert '"$($Package.package)@$($Package.version)"' in source
    assert '"$($Package.package)==$($Package.version)"' in source
