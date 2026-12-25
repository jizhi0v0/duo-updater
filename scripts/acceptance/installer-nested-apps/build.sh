#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
suite=scripts/acceptance/installer-nested-apps
stage=$(mktemp -d "$PWD/.installer-nested-apps.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
for package in DuoUpdaterCore CLI; do
    mkdir "$stage/$package"
    cp "$package/Package.swift" "$package/Package.resolved" "$stage/$package/"
    ditto "$package/Sources" "$stage/$package/Sources"
    ditto "$package/Tests" "$stage/$package/Tests"
done
cp "$suite/Probe.swift" "$stage/CLI/Sources/DuoKit/NestedAppReportProbe.swift"
cat > "$stage/CLI/Sources/duo/main.swift" <<'SWIFT'
import DuoKit
try await NestedAppReportProbe.run()
SWIFT

swift build --package-path "$stage/CLI" -c release -j 4 --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release -j 4 --force-resolved-versions --show-bin-path)/duo
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
cp "$binary" "$out/Acceptance"
codesign --force --options runtime --timestamp=none --identifier com.duoupdater.acceptance.installer-nested-apps \
    --sign "$identity" "$out/Acceptance"
scripts/verify-signature.sh "$out/Acceptance" "$DUO_TEAM_ID"
