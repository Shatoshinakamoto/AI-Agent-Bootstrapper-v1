from __future__ import annotations

from pathlib import Path

from tree_sitter import Language, Parser
import tree_sitter_powershell

ROOT = Path(__file__).resolve().parents[1]


def syntax_errors(path: Path):
    parser = Parser(Language(tree_sitter_powershell.language()))
    data = path.read_bytes()
    tree = parser.parse(data)
    errors = []
    stack = [tree.root_node]
    while stack:
        node = stack.pop()
        if node.type == "ERROR" or node.is_missing:
            excerpt = data[node.start_byte : node.end_byte][:160].decode("utf-8", errors="replace")
            errors.append((node.type, node.start_point, node.end_point, excerpt))
        stack.extend(node.children)
    return errors


def test_every_powershell_file_parses() -> None:
    paths = sorted((*ROOT.rglob("*.ps1"), *ROOT.rglob("*.psm1")))
    assert paths
    failures = {str(path.relative_to(ROOT)): syntax_errors(path) for path in paths}
    failures = {path: errors for path, errors in failures.items() if errors}
    assert not failures
