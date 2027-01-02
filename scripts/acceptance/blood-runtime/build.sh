#!/bin/bash
# Build the production app sources with a separate, isolated entry point.
set -euo pipefail
source scripts/acceptance-xcode.sh
out=${1:?output directory required}
: "${DUO_TEAM_ID:?signing team required}"
testdir=scripts/acceptance/blood-runtime
stage=$(mktemp -d "$PWD/.bloodprobe.XXXXXXXX")
cleanup() {
    rm -r -- "$stage"
    test ! -e "$stage"
}
trap cleanup EXIT
version=$(awk -F'"' '/^XCODEGEN_VERSION=/ {print $2}' scripts/pinned-xcodegen.sh)
archive="$HOME/Library/Caches/duo-updater/xcodegen-$version/xcodegen.zip"
test -s "$archive" || { echo 'Need the pinned XcodeGen archive' >&2; exit 1; }
generator=$(HOME="$stage" DUO_XCODEGEN_TEST_URL="file://$archive" scripts/pinned-xcodegen.sh)
ditto App/Sources "$stage/Sources"
ditto App/Shared "$stage/Shared"
sed -i '' '/^@main$/d' "$stage/Sources/DuoUpdaterApp.swift"
python3 "$testdir/isolate.py" "$stage/Sources"
cat "$testdir/DesktopLiveProbe.swift" >> "$stage/Sources/AppListModel.swift"
cp "$testdir/Acceptance.swift" "$testdir/DesktopProbe.swift" "$testdir/DesktopArchiveProbe.swift" "$stage/Sources/"
ditto DuoUpdaterCore "$stage/DuoUpdaterCore"
cp "$testdir/ProviderProbe.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/"
mkdir "$stage/Fixtures"
for kind in old new native partial nsh; do
    clang -O2 -arch arm64 -mmacosx-version-min=15.0 -D"FIXTURE_$kind" \
        -Wl,-needed_framework,AppKit "$testdir/Fixture.c" -o "$stage/blood"
    /usr/bin/tar -czf "$stage/Fixtures/$kind.tgz" -C "$stage" blood
done

mkdir "$stage/desktop"
desktop="$testdir/DesktopFixture.c"
compiler=(clang -O2 -arch arm64 -mmacosx-version-min=15.0)
for item in "Electron Framework" "Browser Framework" "Chromium Embedded Framework" "Renamed"; do
    "${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="41.4.1"' \
        -install_name "@rpath/$item.framework/$item" "$desktop" -o "$stage/desktop/$item.dylib"
done
"${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="42.10.2"' \
    -install_name "@rpath/Electron Framework.framework/Electron Framework" "$desktop" -o "$stage/desktop/Replacement.dylib"
"${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="43.2.1"' \
    -install_name "@rpath/Electron Framework.framework/Versions/A/Electron Framework" "$desktop" -o "$stage/desktop/Versioned.dylib"
"${compiler[@]}" -dynamiclib -DUNRELATED -install_name @rpath/libUnrelated.dylib "$desktop" -o "$stage/desktop/libUnrelated.dylib"
launcher=("${compiler[@]}" -Wl,-needed_framework,AppKit "$desktop")
standard=-Wl,-rpath,@executable_path/../Frameworks
for entry in ElectronMain ChromeMain Other; do
    engine="Electron Framework"
    if [[ "$entry" == ChromeMain ]]; then engine="Browser Framework"; fi
    "${launcher[@]}" "$standard" "-DENTRY=$entry" "$stage/desktop/$engine.dylib" -o "$stage/desktop/$entry"
done
"${launcher[@]}" -DENTRY=ElectronMain -Wl,-rpath,@loader_path/../PrivateFrameworks "$standard" \
    "$stage/desktop/Electron Framework.dylib" -o "$stage/desktop/Private"
"${launcher[@]}" -DENTRY=ElectronMain "$standard" "$stage/desktop/Versioned.dylib" -o "$stage/desktop/Versioned"
# Link both libraries, but bind ElectronMain to the unrelated one.
"${launcher[@]}" -DENTRY=ElectronMain "$standard" "$stage/desktop/libUnrelated.dylib" \
    "-Wl,-needed_library,$stage/desktop/Electron Framework.dylib" -o "$stage/desktop/WrongOrdinal"
for mode in GoHost DYNAMIC ChromeReference CefReference ChromeLoader CefLoader CefWrong CefSplit; do
    "${launcher[@]}" "-D$mode" -o "$stage/desktop/$mode"
done
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -install_name @rpath/Renamed.framework/Renamed \
    "$desktop" -o "$stage/desktop/Notes.dylib"
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_IMPORT -install_name @rpath/Renamed.framework/Renamed \
    -Wl,-rpath,@loader_path/.. "$desktop" "$stage/desktop/libUnrelated.dylib" -o "$stage/desktop/NotesImport.dylib"
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY -install_name @rpath/Renamed.framework/Renamed \
    "$desktop" -o "$stage/desktop/NotesEntry.dylib"
"${launcher[@]}" -DNOTES_LOADER -DLOOKUP_ELECTRON -o "$stage/desktop/NotesElectron"
"${launcher[@]}" -DNOTES_LOADER -o "$stage/desktop/Notes"
"${launcher[@]}" -DNOTES_PATH -o "$stage/desktop/NotesPath"
# These Intel-only fixtures are scanned on disk. They do not require Rosetta.
intel=(clang -O2 -arch x86_64 -mmacosx-version-min=15.0 "$desktop")
"${intel[@]}" -Wl,-needed_framework,AppKit -DNOTES_LOADER -o "$stage/desktop/IntelNotes"
"${intel[@]}" -Wl,-needed_framework,AppKit -DNOTES_LOADER -DLOOKUP_ELECTRON -o "$stage/desktop/IntelElectron"
"${intel[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY -install_name @rpath/Renamed.framework/Renamed \
    -o "$stage/desktop/IntelNotes.dylib"
"${compiler[@]}" -dynamiclib -DPARTIAL_CEF -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/PartialCef.dylib"
"${launcher[@]}" -DDYNAMIC -DCOMPUTED -o "$stage/desktop/Computed"
"${launcher[@]}" -DChromeLoader -DDUAL_LOOKUP -o "$stage/desktop/DualLookup"
"${launcher[@]}" -DChromeLoader -DDUAL_LOOKUP -DLINKED_CHROME "$standard" \
    "$stage/desktop/Browser Framework.dylib" -o "$stage/desktop/LinkedChrome"
"${launcher[@]}" -DChromeLoader -DNOISY -o "$stage/desktop/NoisyChrome"
"${launcher[@]}" -DDYNAMIC -DNOISY -o "$stage/desktop/NoisyElectron"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -o "$stage/desktop/PrivateCef"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -DPREFIXED_ROOT -o "$stage/desktop/PrefixedCef"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -DPREFIXED_ROOT -DUNUSED_ROOT -o "$stage/desktop/UnusedCef"
"${launcher[@]}" -DCefLoader -DCHROME_FALLBACK -o "$stage/desktop/ChromeFallback"
"${launcher[@]}" -DCefLoader -DCEF_NOTES -o "$stage/desktop/CefNotes"
"${compiler[@]}" -dynamiclib -DCHROME_ONLY \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/ChromeOnly.dylib"
"${launcher[@]}" -DCefSplit -DAMBIGUOUS_CEF -o "$stage/desktop/AmbiguousCef"
"${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="41.4.1"' '-DCHROME_VERSION="153.0.8000.10"' \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/PrivateCef.dylib"
/usr/bin/tar -czf "$stage/Fixtures/desktop.tgz" -C "$stage/desktop" .

cat > "$stage/project.yml" <<'YAML'
name: Acceptance
options:
  deploymentTarget:
    macOS: "15.0"
packages:
  DuoUpdaterCore:
    path: DuoUpdaterCore
YAML
# Use the same version of Sparkle as the app.
sed -n '/^  Sparkle:$/,/^    exactVersion:/p' App/project.yml >> "$stage/project.yml"
cat >> "$stage/project.yml" <<'YAML'
targets:
  Acceptance:
    type: application
    platform: macOS
    sources:
      - Sources
      - Shared
      - path: Fixtures
        type: folder
        buildPhase: resources
      - path: ../App/Resources/Localizable.xcstrings
        buildPhase: resources
    dependencies:
      - package: DuoUpdaterCore
      - package: Sparkle
    settings:
      ARCHS: arm64
      SWIFT_VERSION: "6.0"
      PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.acceptance.blood-runtime
      GENERATE_INFOPLIST_FILE: YES
      INFOPLIST_KEY_LSUIElement: YES
      CODE_SIGN_STYLE: Manual
      CODE_SIGN_IDENTITY: Developer ID Application
      CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO
      ENABLE_HARDENED_RUNTIME: YES
      OTHER_CODE_SIGN_FLAGS: "--timestamp=none"
YAML
(cd "$stage" && "$generator" generate)
project="$stage/Acceptance.xcodeproj"
pins="$project/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins"
cp App/Package.resolved "$pins/Package.resolved"
GIT_ALLOW_PROTOCOL=file acceptance_xcodebuild "$stage" "$stage/dd" -quiet -project "$project" -scheme Acceptance \
    -configuration Release -derivedDataPath "$stage/dd" -scmProvider system -skipPackageUpdates \
    -disableAutomaticPackageResolution -jobs 2 DEVELOPMENT_TEAM="$DUO_TEAM_ID" \
    COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -j2 -num-threads 2' build
app="$stage/dd/Build/Products/Release/Acceptance.app"
codesign --verify --strict --deep "$app"
identity=$(codesign -dv --verbose=4 "$app" 2>&1)
grep -Fqx "TeamIdentifier=$DUO_TEAM_ID" <<<"$identity"
grep -q '^Authority=Developer ID Application: ' <<<"$identity"
ditto "$app" "$out/Acceptance.app"
