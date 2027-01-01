#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
app="${1:?output directory required}/Acceptance.app"
suite=scripts/acceptance/input-method
root=$(mktemp -d "$PWD/.input-method.XXXXXXXX")
trap 'rm -r -- "$root"' EXIT
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"

# Work on the export's private copy only. Use the CLI package to link Core
# and the signed probe, without building the GUI or its row gallery.
ditto DuoUpdaterCore "$root/DuoUpdaterCore"
ditto CLI "$root/CLI"
core="$root/DuoUpdaterCore/Sources/DuoUpdaterCore/Install"
export BAIDU_FIXTURE_TEAM="$DUO_TEAM_ID"
python3 "$suite/isolate.py" "$core" "${2:-}"
python3 "$suite/baidu_writer.py" "$core"
flags=()
if [[ "${2:-}" == baidu-exchange ]]; then
    cp scripts/acceptance/baidu-exchange/BaiduPrivileged.swift "$core/"
    flags=(-Xswiftc -DBAIDU_EXCHANGE)
fi
cp "$suite/BaiduOffer.swift" "$suite/BaiduAcquisition.swift" "$suite/BaiduWriter.swift" "$suite/BaiduRestore.swift" "$core/"
cp "$suite/InputMethodCore.swift" "$core/QianwenAcceptance.swift"
cp "$suite/BaiduCore.swift" "$core/BaiduAcceptance.swift"
cp "$suite/BaiduCLI.swift" "$root/CLI/Sources/DuoKit/"
cp "$suite/Probe.swift" "$root/CLI/Sources/duo/main.swift"
swift build --package-path "$root/CLI" -c release -j 4 --force-resolved-versions --product duo ${flags[@]+"${flags[@]}"}
bin=$(swift build --package-path "$root/CLI" -c release --force-resolved-versions --show-bin-path)
cp "$bin/duo" "$app/Contents/MacOS/Acceptance"

identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
printf 'int main(void) { return 1; }\n' | xcrun clang -arch arm64 -mmacosx-version-min=15.0 -x c - -o "$root/inert"
fixture() {
    local folder="$root/$1.app" executable="$2" version="$3" build="$4"
    local identifier="${5:-com.duoupdater.acceptance.ime-fixture}" signer="${6:-$identity}"
    mkdir -p "$folder/Contents/MacOS"
    if [[ "$executable" == BaiduIM ]]; then
        cp "$root/inert" "$folder/Contents/baiduService"
        codesign --force --options runtime --timestamp=none --sign "$identity" \
            --identifier com.duoupdater.acceptance.baidu-service "$folder/Contents/baiduService"
    fi
    cp "$root/inert" "$folder/Contents/MacOS/$executable"
    cat > "$folder/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleExecutable</key><string>$executable</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>QianwenUpdateChannel</key><string>stable</string>
<key>QianwenSubVersion</key><string>release</string>
</dict></plist>
PLIST
    codesign --force --options runtime --timestamp=none --sign "$signer" "$folder"
    codesign --verify --strict "$folder"
    ditto -c -k --keepParent "$folder" "$resources/$1.zip"
}
baidu=com.duoupdater.acceptance.baidu-ime
installer=com.duoupdater.acceptance.baidu-installer
fixture BaiduPrior BaiduIM 5.7 5.7.0.16 "$baidu"
fixture BaiduOld BaiduIM 6.0 6.0.3.66 "$baidu"
fixture BaiduNew BaiduIM 6.2 6.2.1.9 "$baidu"
fixture WrongShort BaiduIM 6.3 6.2.1.9 "$baidu"
fixture WrongBuild BaiduIM 6.2 6.2.1.23 "$baidu"
fixture WrongInner BaiduIM 6.2 6.2.1.9 com.duoupdater.acceptance.other
fixture OtherSigner BaiduIM 6.2 6.2.1.9 "$baidu" -
envelope() {
    local name="$1" payload="$2" identifier="$3"
    local stub="$root/BaiduIMInstaller.app"
    mkdir -p "$stub/Contents/Resources"
    ditto "$root/$payload.app" "$stub/Contents/Resources/BaiduIM.app"
    fixture BaiduIMInstaller BaiduIMInstaller 6.2 6.2.1.9 "$identifier" "${4:-$identity}"
    mv "$resources/BaiduIMInstaller.zip" "$resources/$name.zip"
    mv "$stub" "$root/$name-stub.app"
}
envelope Website BaiduNew "$installer"
envelope WrongOuter BaiduNew com.duoupdater.acceptance.other
envelope ForeignOuter BaiduNew "$installer" -
for payload in WrongInner OtherSigner WrongShort WrongBuild; do
    envelope "Roll$payload" "$payload" "$installer"
done
# A signed link to an existing sibling payload must be rejected.
stub="$root/BaiduIMInstaller.app"
mkdir -p "$stub/Contents/Resources"
ditto "$root/BaiduNew.app" "$stub/Contents/Resources/Sibling.app"
ln -s Sibling.app "$stub/Contents/Resources/BaiduIM.app"
fixture BaiduIMInstaller BaiduIMInstaller 6.2 6.2.1.9 "$installer"
mv "$resources/BaiduIMInstaller.zip" "$resources/LinkedPayload.zip"
mv "$stub" "$root/linked.app"

if [[ "${2:-}" == baidu-exchange ]]; then
    source scripts/acceptance/baidu-exchange/publisher.sh
    source scripts/acceptance/baidu-exchange/registered.sh
fi
fixture QianwenOld QianwenIME 1.2.26 1.2.26.41
fixture QianwenIME QianwenIME 1.3.10 1.3.10.76
mkdir -p "$root/QianwenInstaller.app/Contents/Resources" "$root/image"
cp "$resources/QianwenIME.zip" "$root/QianwenInstaller.app/Contents/Resources/"
# Both envelopes contain the very same signed stub and nested archive.
fixture QianwenInstaller QianwenInstaller 1.3.10 1.3.10.76
mv "$root/QianwenInstaller.app" "$root/image/"
hdiutil create -quiet -srcfolder "$root/image" -format UDZO -volname IMEFixture "$root/QianwenInstaller.dmg"
# hdiutil may attach FinderInfo, which codesign refuses inside an app.
cp -X "$root/QianwenInstaller.dmg" "$resources/QianwenInstaller.dmg"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.duoupdater.acceptance.input-method</string>
<key>CFBundleExecutable</key><string>Acceptance</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
scripts/verify-signature.sh "$app" "$DUO_TEAM_ID"
