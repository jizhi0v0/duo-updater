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
cp "$scenario/RecipeProbe.swift" "$stage/CLI/Sources/DuoKit/RecipeProbe.swift"
cp "$scenario/AwesomeMacProbe.swift" "$stage/CLI/Sources/DuoKit/AwesomeMacProbe.swift"
# Embed the actual committed scan records for offline identity comparisons.
python3 - <<'PYTHON' > "$stage/CLI/Sources/DuoKit/RecipeIdentities.swift"
import json
from pathlib import Path
data = json.loads(Path("verify/identities.json").read_text())
data["entries"] = {k: v for k, v in data["entries"].items()
                   if v.get("bundleIdentifier") in {"com.itsytv.app", "com.nickustinov.itsypad", "com.retty.app",
                                                    "app.noda.mac", "run.kuvo.code",
                                                    "app.getmoshi.desktop", "app.getmoshi.desktop.tauri",
                                                    "com.sogou.inputmethod.sogou"}}
print('let recipeIdentityJSON = #' + '"' + json.dumps(data) + '"#')
baseline = json.loads(Path("verify/install-baseline.json").read_text())
baseline["entries"] = {k: v for k, v in baseline["entries"].items() if "app.getmoshi.desktop" in k or "com.sogou.inputmethod.sogou" in k}
print('let inventoryBaselineJSON = #' + '"' + json.dumps(baseline) + '"#')
PYTHON
cat > "$stage/CLI/Sources/duo/main.swift" <<'SWIFT'
import DuoKit
import Foundation

let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
do {
    guard setenv("CFFIXED_USER_HOME", home.path, 1) == 0,
          URL.applicationSupportDirectory.resolvingSymlinksInPath().path ==
            home.resolvingSymlinksInPath().appending(path: "Library/Application Support").path else {
        throw CocoaError(.fileWriteNoPermission)
    }
    try CompositorAcceptanceProbe.run()
    try await RecipeProbe.run()
    try await AwesomeMacProbe.run()
} catch {
    try FileManager.default.removeItem(at: home)
    throw error
}
try FileManager.default.removeItem(at: home)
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
