#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
stage=$(mktemp -d "$PWD/.mixxx-changelog.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
ditto CLI "$stage/CLI"
ditto DuoUpdaterCore "$stage/DuoUpdaterCore"
cp scripts/acceptance/mixxx-changelog/Probe.swift "$stage/CLI/Sources/duo/main.swift"

swift build --package-path "$stage/CLI" -j 4 -c release --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release --force-resolved-versions --show-bin-path)/duo
cp "$binary" "$out/Acceptance"
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
codesign --force --options runtime --timestamp=none \
    --identifier com.duoupdater.acceptance.mixxx-changelog \
    --sign "$identity" "$out/Acceptance"
scripts/verify-signature.sh "$out/Acceptance" "$DUO_TEAM_ID"
