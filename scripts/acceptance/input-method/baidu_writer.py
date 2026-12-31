"""Bind the privileged writer in the private acceptance export to the fixture."""

import os
from pathlib import Path
import re
import sys

install = Path(sys.argv[1]).resolve()
path = install / "BaiduBundleExchange.swift"
if (not install.parents[3].name.startswith(".input-method.")
        or path.is_symlink()
        or install.relative_to(install.parents[3]).as_posix() != "DuoUpdaterCore/Sources/DuoUpdaterCore/Install"):
    raise ValueError("Expected a private input-method acceptance export")

team = os.environ["BAIDU_FIXTURE_TEAM"]
if not re.fullmatch("[A-Z0-9]{10}", team):
    raise ValueError("Expected the signing team of the inert fixtures")

# Keep the Developer ID anchor, strict verification, service check, CDHash
# pins, permission masks, copy, locking and exchange exactly as shipped.
source = path.read_text()
for old, new in [
    ('"738UU3Y57V"', f'"{team}"'),
    ('"com.baidu.inputmethod.BaiduIM"', '"com.duoupdater.acceptance.baidu-ime"'),
    ("'0:0:40755'", r"'\#(geteuid()):\#(getegid()):40755'"),
    ("! -user 0 -o ! -group 0", r"! -user \#(geteuid()) -o ! -group \#(getegid())"),
    ("protected /Library", r"protected \#(quote(target.deletingLastPathComponent().deletingLastPathComponent().path))"),
    ("protected '/Library/Input Methods'", r"protected \#(quote(target.deletingLastPathComponent().path))"),
]:
    if source.count(old) != 1:
        raise ValueError("The production writer's isolation boundary has changed")
    source = source.replace(old, new)
path.write_text(source)
