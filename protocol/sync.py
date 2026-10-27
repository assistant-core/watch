"""Copy the watch contract from the server repo.

The server's docs/voice/watch.md is the source of truth. This copies it to
CONTRACT.md and writes each ``<!-- example: name -->`` block to
fixtures/<name>.json, for client tests to parse.

    python3 protocol/sync.py ../assistant-platform
    python3 protocol/sync.py ../assistant-platform --check   # CI: fail if stale
"""

import json
import re
import subprocess
import sys
from pathlib import Path

EXAMPLE = re.compile(r"<!-- example: (\w+) -->\s*```json\n(.*?)\n```", re.S)
HERE = Path(__file__).parent
FIXTURES = HERE / "fixtures"
CONTRACT = HERE / "CONTRACT.md"


def _expected(doc: str) -> dict[Path, str]:
    """Every synced file and its content, CONTRACT.md without its header."""
    files = {CONTRACT: doc.replace("](protocol.md)", "](#)")}
    for name, body in EXAMPLE.findall(doc):
        files[FIXTURES / f"{name}.json"] = json.dumps(json.loads(body), indent=2) + "\n"
    return files


def _source(root: Path) -> str:
    commit = subprocess.run(
        ["git", "-C", str(root), "rev-parse", "--short", "HEAD"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    dirty = subprocess.run(
        ["git", "-C", str(root), "status", "--porcelain", "assistant-server/docs/voice/watch.md"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    return f"{commit}{' + uncommitted changes' if dirty else ''}"


def check(expected: dict[Path, str]) -> int:
    actual = {path: path.read_text() for path in FIXTURES.glob("*.json")}
    # The header names the source commit; only the body has to match.
    actual[CONTRACT] = CONTRACT.read_text().split("\n\n", 1)[1] if CONTRACT.exists() else ""
    stale = sorted(
        str(path.relative_to(HERE))
        for path in expected.keys() | actual.keys()
        if expected.get(path) != actual.get(path)
    )
    if stale:
        print("protocol/ is out of date with the server contract:", ", ".join(stale))
        print("Run: python3 protocol/sync.py ../assistant-platform")
        return 1
    print("protocol/ matches the server contract")
    return 0


def sync(root: Path, expected: dict[Path, str]) -> None:
    source = _source(root)
    header = (
        f"<!-- Copied from assistant-platform assistant-server/docs/voice/watch.md "
        f"@ {source} by protocol/sync.py. Edit the server copy, then sync. -->\n\n"
    )
    for old in FIXTURES.glob("*.json"):
        old.unlink()
    for path, content in expected.items():
        path.write_text(header + content if path == CONTRACT else content)
    print(f"synced {len(expected) - 1} fixtures from {source}")


def main(argv: list[str]) -> int:
    args = [arg for arg in argv if arg != "--check"]
    root = Path(args[0] if args else "../assistant-platform")
    expected = _expected((root / "assistant-server/docs/voice/watch.md").read_text())
    if "--check" in argv:
        return check(expected)
    sync(root, expected)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
