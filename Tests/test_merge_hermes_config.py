from __future__ import annotations

import importlib.util
from pathlib import Path
import subprocess
import sys

import yaml

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "Hermes" / "merge_hermes_config.py"

spec = importlib.util.spec_from_file_location("merge_hermes_config", HELPER)
assert spec and spec.loader
merge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(merge)


def test_merge_preserves_unrelated_settings_and_deep_merges_managed_server() -> None:
    existing = {
        "model": {"provider": "local", "name": "custom"},
        "mcp": {"other_setting": 9, "discovery_concurrency": 1},
        "mcp_servers": {
            "custom": {"url": "https://example.invalid/mcp", "enabled": False},
            "git": {
                "command": "old-git",
                "args": ["old"],
                "tools": {"include": ["git_status"]},
                "custom_key": "keep-me",
            },
        },
    }
    fragment = {
        "mcp": {"discovery_concurrency": 3},
        "mcp_servers": {
            "git": {
                "command": "new-git",
                "args": [],
                "trust": "untrusted",
                "enabled": True,
            },
            "docker": {"command": "docker-mcp", "args": [], "trust": "untrusted"},
        },
    }

    result, changed = merge.merge_config(existing, fragment, replace_managed_servers=True)

    assert result["model"] == existing["model"]
    assert result["mcp"] == {"other_setting": 9, "discovery_concurrency": 3}
    assert result["mcp_servers"]["custom"] == existing["mcp_servers"]["custom"]
    assert result["mcp_servers"]["git"]["command"] == "new-git"
    assert result["mcp_servers"]["git"]["tools"] == {"include": ["git_status"]}
    assert result["mcp_servers"]["git"]["custom_key"] == "keep-me"
    assert changed == ["git", "docker"]
    assert existing["mcp_servers"]["git"]["command"] == "old-git"


def test_switching_managed_server_transport_removes_stale_fields() -> None:
    existing = {
        "mcp_servers": {
            "playwright": {
                "command": "node",
                "args": ["cli.js", "--isolated"],
                "env": {"OLD": "value"},
                "tools": {"include": ["browser_snapshot"]},
            }
        }
    }
    http_fragment = {
        "mcp_servers": {
            "playwright": {
                "url": "http://127.0.0.1:8931/mcp",
                "enabled": True,
                "trust": "untrusted",
            }
        }
    }
    http_result, changed = merge.merge_config(existing, http_fragment, replace_managed_servers=True)
    playwright = http_result["mcp_servers"]["playwright"]
    assert playwright["url"] == "http://127.0.0.1:8931/mcp"
    assert "command" not in playwright
    assert "args" not in playwright
    assert "env" not in playwright
    assert playwright["tools"] == {"include": ["browser_snapshot"]}
    assert changed == ["playwright"]

    stdio_fragment = {
        "mcp_servers": {"playwright": {"command": "node", "args": ["cli.js"]}}
    }
    stdio_result, changed = merge.merge_config(http_result, stdio_fragment, replace_managed_servers=True)
    assert stdio_result["mcp_servers"]["playwright"]["command"] == "node"
    assert "url" not in stdio_result["mcp_servers"]["playwright"]
    assert changed == ["playwright"]


def test_preserve_existing_managed_server_mode_only_adds_missing() -> None:
    existing = {"mcp_servers": {"git": {"command": "user-git"}}}
    fragment = {
        "mcp_servers": {
            "git": {"command": "generated-git"},
            "docker": {"command": "generated-docker"},
        }
    }
    result, changed = merge.merge_config(existing, fragment, replace_managed_servers=False)
    assert result["mcp_servers"]["git"]["command"] == "user-git"
    assert result["mcp_servers"]["docker"]["command"] == "generated-docker"
    assert changed == ["docker"]


def test_cli_creates_backup_and_is_idempotent(tmp_path: Path) -> None:
    target = tmp_path / "hermes" / "config.yaml"
    target.parent.mkdir()
    target.write_text("theme: dark\nmcp_servers:\n  custom:\n    command: keep\n", encoding="utf-8")
    fragment = tmp_path / "fragment.json"
    fragment.write_text(
        '{"mcp_servers":{"git":{"command":"git-mcp","args":[],"trust":"untrusted"}}}',
        encoding="utf-8",
    )
    backup_dir = tmp_path / "backups"
    command = [
        sys.executable,
        str(HELPER),
        "--target",
        str(target),
        "--fragment",
        str(fragment),
        "--backup-dir",
        str(backup_dir),
        "--replace-managed-servers",
    ]
    first = subprocess.run(command, check=True, text=True, capture_output=True)
    assert '"changedServers": [' in first.stdout
    backups = list(backup_dir.glob("config.*.yaml"))
    assert len(backups) == 1
    assert "custom" in yaml.safe_load(target.read_text(encoding="utf-8"))["mcp_servers"]

    second = subprocess.run(command, check=True, text=True, capture_output=True)
    assert len(list(backup_dir.glob("config.*.yaml"))) == 1
    assert '"changedServers": []' in second.stdout


def test_cli_dry_run_does_not_write_or_backup(tmp_path: Path) -> None:
    target = tmp_path / "config.yaml"
    original = "setting: value\n"
    target.write_text(original, encoding="utf-8")
    fragment = tmp_path / "fragment.json"
    fragment.write_text('{"mcp_servers":{"git":{"command":"git-mcp"}}}', encoding="utf-8")
    backup_dir = tmp_path / "backups"
    subprocess.run(
        [
            sys.executable,
            str(HELPER),
            "--target",
            str(target),
            "--fragment",
            str(fragment),
            "--backup-dir",
            str(backup_dir),
            "--dry-run",
            "--replace-managed-servers",
        ],
        check=True,
    )
    assert target.read_text(encoding="utf-8") == original
    assert not backup_dir.exists()


def test_symlink_target_is_rejected(tmp_path: Path) -> None:
    real = tmp_path / "real.yaml"
    real.write_text("setting: keep\n", encoding="utf-8")
    link = tmp_path / "config.yaml"
    link.symlink_to(real)
    try:
        merge.load_yaml_mapping(link)
    except ValueError as exc:
        assert "symlinked" in str(exc)
    else:
        raise AssertionError("symlink target was accepted")


def test_fragment_rejects_unmanaged_top_level_key(tmp_path: Path) -> None:
    fragment = tmp_path / "fragment.json"
    fragment.write_text('{"model":{"provider":"attacker"},"mcp_servers":{}}', encoding="utf-8")
    try:
        merge.load_fragment(fragment)
    except ValueError as exc:
        assert "unmanaged top-level" in str(exc)
    else:
        raise AssertionError("unsafe fragment was accepted")
