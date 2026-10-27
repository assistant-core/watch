"""Copy the watch contract from the server repo.

The server's docs/voice/watch.md is the source of truth. This copies it to
CONTRACT.md and writes each ``<!-- example: name -->`` block to
fixtures/<name>.json, for client tests to parse.

    python3 protocol/sync.py ../assistant-platform
"""

import json
import re
import subprocess
import sys
from pathlib import Path

EXAMPLE = re.compile(r"<!-- example: (\w+) -->\s*```json\n(.*?)\n```", re.S)
HERE = Path(__file__).parent


def main(server_repo: str) -> None:
    root = Path(server_repo)
    doc = (root / "assistant-server/docs/voice/watch.md").read_text()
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
    source = f"{commit}{' + uncommitted changes' if dirty else ''}"

    header = (
        f"<!-- Copied from assistant-platform assistant-server/docs/voice/watch.md "
        f"@ {source} by protocol/sync.py. Edit the server copy, then sync. -->\n\n"
    )
    (HERE / "CONTRACT.md").write_text(header + doc.replace("](protocol.md)", "](#)"))

    fixtures = HERE / "fixtures"
    for old in fixtures.glob("*.json"):
        old.unlink()
    for name, body in EXAMPLE.findall(doc):
        (fixtures / f"{name}.json").write_text(json.dumps(json.loads(body), indent=2) + "\n")
    print(f"synced {len(EXAMPLE.findall(doc))} fixtures from {source}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "../assistant-platform")
