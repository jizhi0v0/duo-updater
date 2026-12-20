#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
scenario=scripts/acceptance/compositor-updates
stage=$(mktemp -d "$PWD/.compositor-updates.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

for directory in DuoUpdaterCore CLI; do
    ditto "$directory" "$stage/$directory"
    rm -rf "$stage/$directory/.build"
done

cp "$scenario/CoreProbe.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/CompositorCoreProbe.swift"
cp "$scenario/Probe.swift" "$stage/CLI/Sources/DuoKit/CompositorAcceptanceProbe.swift"
cat > "$stage/CLI/Sources/duo/main.swift" <<'SWIFT'
import DuoKit

try CompositorAcceptanceProbe.run()
SWIFT

swift build --package-path "$stage/CLI" -c release --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release --force-resolved-versions --show-bin-path)/duo
test -x "$binary"

identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity" || { echo "No Developer ID Application signing identity for team $DUO_TEAM_ID" >&2; exit 1; }

cp "$binary" "$out/Acceptance"
chmod 755 "$out/Acceptance"
codesign --force --options runtime --timestamp \
    --identifier com.duoupdater.acceptance.compositor-updates \
    --sign "$identity" "$out/Acceptance"
codesign --verify --deep --strict "$out/Acceptance"
scripts/verify-signature.sh "$out/Acceptance" "$DUO_TEAM_ID"
