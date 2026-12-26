"""Remove open main-repository pointers from a sweep after tracker cutover."""
import json
from pathlib import Path
import sys


def detach(path):
    doc = json.loads(path.read_text(encoding="utf-8"))
    if doc["schemaVersion"] != 1:
        raise ValueError("unknown baseline schema")
    changed = False
    for entry in doc["entries"].values():
        if "issueNumber" in entry and not entry.get("closedAt"):
            del entry["issueNumber"]
            changed = True
    if changed:
        # Keep Swift JSONEncoder formatting and preserve closed issue history.
        text = json.dumps(doc, ensure_ascii=False, indent=2, separators=(",", " : ")).replace("/", r"\/")
        temp = path.with_suffix(".detached.tmp")
        temp.write_text(text, encoding="utf-8")
        temp.replace(path)


if __name__ == "__main__":
    detach(Path(sys.argv[1]))
