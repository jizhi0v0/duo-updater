#!/bin/bash
set -euo pipefail
out=$1/Acceptance.app/Contents
suite=scripts/acceptance/release-version
generator=$(scripts/pinned-xcodegen.sh)
(cd App && "$generator" generate)
project=App/DuoUpdater.xcodeproj
pins="$project/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins" "$out/MacOS" "$out/Resources/notes"
cp App/Package.resolved "$pins/Package.resolved"
xcodebuild -quiet -project "$project" -scheme DuoUpdater -configuration Release \
    -derivedDataPath "$PWD/dd" -onlyUsePackageVersionsFromResolvedFile -jobs 2 \
    DEVELOPMENT_TEAM="$DUO_TEAM_ID" COMPILER_INDEX_STORE_ENABLE=NO build
product=dd/Build/Products/Release/DuoUpdater.app
codesign --verify --deep --strict "$product"
cp "$product/Contents/Info.plist" "$out/Resources/Product.plist"
cp "$product/Contents/MacOS/DuoUpdaterHelper" "$out/MacOS/"
cp CHANGELOG.md "$out/Resources/notes/en.md"
cp changelog/*.md "$out/Resources/notes/"
cat > "$out/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.duoupdater.acceptance.version</string>
<key>CFBundleExecutable</key><string>Acceptance</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -O "$suite/main.swift" -o "$out/MacOS/Acceptance"
identity=$(codesign -dvv "$product" 2>&1 | sed -n 's/^Authority=//p' | head -1)
[[ "$identity" == "Developer ID Application: "* ]]
codesign --sign "$identity" --options runtime "$1/Acceptance.app"
