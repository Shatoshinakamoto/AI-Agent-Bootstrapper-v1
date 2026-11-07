#!/usr/bin/env python3
"""Atomically merge a generated AI-Agent MCP fragment into Hermes config.yaml.

The generated fragment is JSON so the bootstrapper never needs to parse YAML.
This helper uses PyYAML only for the user's existing Hermes configuration.
"""

from __future__ import annotations

import argparse
import copy
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
from typing import Any

import yaml

MANAGED_TOP_LEVEL_KEYS = ("mcp", "mcp_servers")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", required=True, type=Path)
    parser.add_argument("--fragment", required=True, type=Path)
    parser.add_argument("--backup-dir", required=True, type=Path)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--replace-managed-servers",
        action="store_true",
        help="Merge generated values into same-name servers. Other servers and unrelated keys remain untouched.",
    )
    return parser.parse_args()


def load_yaml_mapping(path: Path) -> dict[str, Any]:
    if path.is_symlink():
        raise ValueError(f"refusing to replace symlinked config: {path}")
    if not path.exists():
        return {}
    text = path.read_text(encoding="utf-8-sig")
    if not text.strip():
        return {}
    value = yaml.safe_load(text)
    if value is None:
        return {}
    if not isinstance(value, dict):
        raise ValueError("Hermes config root must be a YAML mapping")
    return value


def load_fragment(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8-sig"))
    if not isinstance(value, dict):
        raise ValueError("generated fragment root must be an object")
    unknown = sorted(set(value) - set(MANAGED_TOP_LEVEL_KEYS))
    if unknown:
        raise ValueError(f"fragment contains unmanaged top-level keys: {', '.join(unknown)}")
    if "mcp" in value and not isinstance(value["mcp"], dict):
        raise ValueError("fragment mcp must be an object")
    servers = value.get("mcp_servers", {})
    if not isinstance(servers, dict):
        raise ValueError("fragment mcp_servers must be an object")
    for name, entry in servers.items():
        if not isinstance(name, str) or not name:
            raise ValueError("every MCP server must have a non-empty string name")
        if not isinstance(entry, dict) or not (entry.get("command") or entry.get("url")):
            raise ValueError(f"MCP server {name!r} must define command or url")
        if entry.get("command") is not None and not isinstance(entry["command"], str):
            raise ValueError(f"MCP server {name!r} command must be a string")
        if entry.get("url") is not None and not isinstance(entry["url"], str):
            raise ValueError(f"MCP server {name!r} url must be a string")
        if "args" in entry and not isinstance(entry["args"], list):
            raise ValueError(f"MCP server {name!r} args must be a list")
        if "env" in entry and not isinstance(entry["env"], dict):
            raise ValueError(f"MCP server {name!r} env must be an object")
    return value


def deep_merge(base: dict[str, Any], overlay: dict[str, Any]) -> dict[str, Any]:
    result = copy.deepcopy(base)
    for key, value in overlay.items():
        if isinstance(value, dict) and isinstance(result.get(key), dict):
            result[key] = deep_merge(result[key], value)
        else:
            result[key] = copy.deepcopy(value)
    return result


def merge_config(
    existing: dict[str, Any], fragment: dict[str, Any], replace_managed_servers: bool
) -> tuple[dict[str, Any], list[str]]:
    merged = copy.deepcopy(existing)
    changed_servers: list[str] = []

    if "mcp" in fragment:
        current_mcp = merged.get("mcp") if isinstance(merged.get("mcp"), dict) else {}
        merged["mcp"] = deep_merge(current_mcp, fragment["mcp"])

    current_servers = merged.get("mcp_servers")
    if current_servers is None:
        current_servers = {}
    if not isinstance(current_servers, dict):
        raise ValueError("existing mcp_servers must be a YAML mapping")
    current_servers = copy.deepcopy(current_servers)

    for name, entry in fragment.get("mcp_servers", {}).items():
        if name in current_servers and not replace_managed_servers:
            continue
        if name in current_servers and isinstance(current_servers[name], dict):
            candidate = deep_merge(current_servers[name], entry)
        else:
            candidate = copy.deepcopy(entry)
        # Command/stdio and URL/HTTP are mutually exclusive transports. Preserve
        # unrelated user keys, but remove stale transport fields when switching.
        if entry.get("url"):
            for key in ("command", "args", "env"):
                candidate.pop(key, None)
        elif entry.get("command"):
            candidate.pop("url", None)
        if current_servers.get(name) != candidate:
            changed_servers.append(name)
        current_servers[name] = candidate
    merged["mcp_servers"] = current_servers
    return merged, changed_servers


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def backup_file(target: Path, backup_dir: Path) -> Path | None:
    if not target.exists():
        return None
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    backup = backup_dir / f"config.{stamp}.{sha256(target)[:12]}.yaml"
    counter = 1
    while backup.exists():
        backup = backup_dir / f"config.{stamp}.{sha256(target)[:12]}.{counter}.yaml"
        counter += 1
    shutil.copy2(target, backup)
    return backup


def atomic_dump(target: Path, value: dict[str, Any]) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    rendered = yaml.safe_dump(
        value,
        sort_keys=False,
        allow_unicode=True,
        default_flow_style=False,
        width=120,
    )
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{target.name}.", suffix=".tmp", dir=target.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(rendered)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def main() -> int:
    args = parse_args()
    try:
        existing = load_yaml_mapping(args.target)
        fragment = load_fragment(args.fragment)
        merged, changed = merge_config(
            existing, fragment, replace_managed_servers=args.replace_managed_servers
        )
        skipped = sorted(
            set(fragment.get("mcp_servers", {}))
            - set(changed)
            - (set(fragment.get("mcp_servers", {})) - set(existing.get("mcp_servers", {})))
        )
        result: dict[str, Any] = {
            "target": str(args.target),
            "changedServers": changed,
            "skippedExistingServers": skipped if not args.replace_managed_servers else [],
            "dryRun": args.dry_run,
            "backup": None,
        }
        if not args.dry_run and merged != existing:
            backup = backup_file(args.target, args.backup_dir)
            atomic_dump(args.target, merged)
            result["backup"] = str(backup) if backup else None
        print(json.dumps(result, indent=2))
        return 0
    except Exception as exc:  # keep CLI output actionable and free of tracebacks by default
        print(json.dumps({"error": str(exc), "target": str(args.target)}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
