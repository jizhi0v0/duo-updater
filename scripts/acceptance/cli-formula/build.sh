#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
suite=scripts/acceptance/cli-formula
stage=$(mktemp -d "$PWD/.cli-formula.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
for package in DuoUpdaterCore CLI; do
    mkdir "$stage/$package"
    cp "$package/Package.swift" "$package/Package.resolved" "$stage/$package/"
    ditto "$package/Sources" "$stage/$package/Sources"
    ditto "$package/Tests" "$stage/$package/Tests"
done
python3 "$suite/isolate.py" "$stage"
cp "$suite/Probe.swift" "$stage/CLI/Sources/DuoKit/FormulaProbe.swift"
python3 - "$stage/CLI/Sources/duo/main.swift" <<'PYTHON'
from pathlib import Path
import sys
main = Path(sys.argv[1])
source = main.read_text()
main.write_text(source[:source.index('\n"""', source.index('let usage = """')) + 4] + """
precondition(usage.contains("brew/aliyun-cli") && usage.contains("planned and `applied` false"))
try await FormulaProbe.run()
""")
PYTHON

swift build --package-path "$stage/CLI" -c release -j 4 --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release -j 4 --force-resolved-versions --show-bin-path)/duo
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
cp "$binary" "$out/Acceptance"
codesign --force --options runtime --timestamp=none --identifier com.duoupdater.acceptance.cli-formula \
    --sign "$identity" "$out/Acceptance"
scripts/verify-signature.sh "$out/Acceptance" "$DUO_TEAM_ID"
