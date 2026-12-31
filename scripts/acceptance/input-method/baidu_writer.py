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


def replace(source, old, new):
    if source.count(old) != 1:
        raise ValueError("The production writer's isolation boundary has changed")
    return source.replace(old, new)


# Both runners retain the Developer ID anchor, service checks and CDHash pins.
source = path.read_text()
for old, new in [
    ('"738UU3Y57V"', f'"{team}"'),
    ('"com.baidu.inputmethod.BaiduIM"', '"com.duoupdater.acceptance.baidu-ime"'),
    ("protected /Library", r"protected \#(quote(target.deletingLastPathComponent().deletingLastPathComponent().path))"),
    ("protected '/Library/Input Methods'", r"protected \#(quote(target.deletingLastPathComponent().path))"),
]:
    source = replace(source, old, new)

# Compile the production shell twice. The administrator scenario uses the
# original 0:0 checks. Its initial target is created during the same admin
# authorization, so pass the identities measured at setup as two JXA arguments.
requirements = source[source.index("    private static let developer ="):source.index("    static func handles(")]
commands = source[source.index("    var shell: String {"):source.index("    func apply(")]
for old, new in [
    (r'"\#(outer.device):\#(outer.inode):NSFileTypeDirectory"', 'args[2] + ":NSFileTypeDirectory"'),
    (r'"\#(contents.device):\#(contents.inode):NSFileTypeDirectory"', 'args[3] + ":NSFileTypeDirectory"'),
    (r'''}' "$D" \#(quote(target.path))''', r'''}' "$D" \#(quote(target.path)) "$oldApp" "$oldContents"'''),
    # The caller can inspect the root-owned fixture only after verification.
    ('/bin/chmod 711 "$D"', '/bin/chmod 711 "$D" "$sandbox"'),
]:
    commands = replace(commands, old, new)

with (install / "BaiduRootShell.swift").open("x") as output:
    output.write("""import Darwin
import Foundation

struct BaiduRootShell: Sendable {
    let directory: URL
    let target: URL
    let source: URL
    let currentHash: String
    let newHash: String
""" + requirements + commands + "}\n")

# The negative cases and profile recovery still run without a password panel.
source = replace(source, "'0:0:40755'", r"'\#(geteuid()):\#(getegid()):40755'")
source = replace(source, "! -user 0 -o ! -group 0", r"! -user \#(geteuid()) -o ! -group \#(getegid())")
path.write_text(source)
