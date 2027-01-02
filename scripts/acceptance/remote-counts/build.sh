#!/bin/bash
# The supervisor supplies an archive and a separate, empty output directory.
set -euo pipefail
source scripts/acceptance-xcode.sh
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
scenario=scripts/acceptance/remote-counts
stage=$(mktemp -d "$PWD/.remote-counts.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

# Keep the exported product sources untouched for other scenarios in this run.
for directory in App CLI DuoUpdaterCore; do
    ditto "$directory" "$stage/$directory"
done
app="$stage/App"
sed -i '' '/^@main$/d' "$app/Sources/DuoUpdaterApp.swift"
sed -i '' 's/PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.app$/PRODUCT_BUNDLE_IDENTIFIER: local.duoupdater.acceptance.remote-counts/' "$app/project.yml"
cat "$scenario/Snapshots.swift" "$scenario/InventorySamples.swift" > "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/Snapshots.swift"
cat "$scenario/SessionCases.swift" "$scenario/RefusalCases.swift" >> "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/RemoteLinux/RemoteLinuxClient.swift"
# Exercise private views and the production model using an isolated home.
cat "$scenario/Driver.swift" "$scenario/InventoryCases.swift" "$scenario/RestartCases.swift" >> "$app/Sources/RemoteLinuxWorkbench.swift"

# The pinned helper replaces its extracted binary. Give this build a private
# cache and reuse only the archive, whose digest the helper verifies.
cache=Library/Caches/duo-updater
for zip in "$HOME/$cache"/xcodegen-*/xcodegen.zip; do
    [[ -f "$zip" && ! -L "$zip" ]] || continue
    version=$(basename "$(dirname "$zip")")
    mkdir -p -m 700 "$stage/$cache/$version"
    cp "$zip" "$stage/$cache/$version/"
done
generator=$(HOME="$stage" scripts/pinned-xcodegen.sh)
(cd "$app" && "$generator" generate)
pins="$app/DuoUpdater.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins"
cp "$app/Package.resolved" "$pins/"
acceptance_xcodebuild "$stage" "$stage/dd" -quiet -project "$app/DuoUpdater.xcodeproj" -scheme DuoUpdater \
    -configuration Release -derivedDataPath "$stage/dd" \
    -disableAutomaticPackageResolution -jobs 4 build
ditto "$stage/dd/Build/Products/Release/DuoUpdater.app" "$out/Acceptance.app"
codesign --verify --deep --strict "$out/Acceptance.app"
