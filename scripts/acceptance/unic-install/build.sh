#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
app="${1:?output directory required}/Acceptance.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

# Keep the two upstream packages pinned and private to the signed probe.
# The guest runs offline. Neither upstream executable is launched.
fixture() {
    local build=$1 digest=$2 file="uniclipboard-2.7.0-build.$1-darwin-arm64.app.tar.gz"
    curl --proto '=https' --proto-redir '=https' --max-time 180 --retry 2 -fsSL \
        "https://github.com/UniClipboard/UniClipboard/releases/download/desktop/v2.7.0-build.$build/$file" \
        -o "$contents/Resources/$file"
    printf '%s  %s\n' "$digest" "$contents/Resources/$file" | shasum -a 256 -c -
}
fixture 7 00e306623634b17b7a218b1b7c331396def375efc8694aabb6ab178f02207fdc
fixture 9 e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7

stage=$(mktemp -d "$PWD/.unic-install.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
ditto CLI "$stage/CLI"
ditto DuoUpdaterCore "$stage/DuoUpdaterCore"
cp scripts/acceptance/unic-install/Probe.swift "$stage/CLI/Sources/duo/main.swift"
swift build --package-path "$stage/CLI" -c release --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release --force-resolved-versions --show-bin-path)/duo
cp "$binary" "$contents/MacOS/Acceptance"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.duoupdater.acceptance.unic-install</string>
<key>CFBundleExecutable</key><string>Acceptance</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
scripts/verify-signature.sh "$app" "$DUO_TEAM_ID"
