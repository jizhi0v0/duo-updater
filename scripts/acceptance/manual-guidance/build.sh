#!/bin/bash
# Add a separate, service-free acceptance entry point to the exported project.
set -euo pipefail
source scripts/acceptance-xcode.sh
out="$1"
test -n "$DUO_TEAM_ID"
root="$(mktemp -d "$PWD/.manual-guidance.XXXXXXXX")"
cleanup() {
    rm -r -- "$root"
    test ! -e "$root"
}
trap cleanup EXIT

# Use the repository's verified generator, with a private unpack directory.
# A cold cache must fail here without fetching a generator during acceptance.
version="$(awk -F'"' '/^XCODEGEN_VERSION=/ { print $2 }' scripts/pinned-xcodegen.sh)"
archive="$HOME/Library/Caches/duo-updater/xcodegen-$version/xcodegen.zip"
test -s "$archive" || { echo 'Missing the pinned XcodeGen cache' >&2; exit 1; }
generator="$(HOME="$root" DUO_XCODEGEN_TEST_URL="file://$archive" scripts/pinned-xcodegen.sh)"

suite=scripts/acceptance/manual-guidance
# Give the probe a private Core copy so its OS input never changes the checkout.
work="$root/App"
ditto App "$work"
ditto DuoUpdaterCore "$root/DuoUpdaterCore"
ditto CLI "$root/CLI"
ditto "$suite" "$root/$suite"
python3 "$suite/isolate.py" "$work/Sources"
cp "$suite/UUFixture.swift" "$root/DuoUpdaterCore/Sources/DuoUpdaterCore/UUFixture.swift"
cat "$suite/ModelInputs.swift" >> "$work/Sources/AppListModel.swift"
# Exercise internal handoff checks and seed the post-quit state without
# terminating an input method or touching the user's real application.
cat "$suite/InputMethodCore.swift" "$suite/WeTypeCore.swift" "$suite/RestoreCore.swift" "$suite/SogouCore.swift" >> "$root/DuoUpdaterCore/Sources/DuoUpdaterCore/Install/InputMethodTransition.swift"
# Only the exported Core exposes the synthetic CLI fixture to the app.
cat "$suite/ChangelogDeadline.swift" >> "$root/DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogService.swift"
# Small, offline, distinct Developer ID signatures. These private test apps
# never run. The nested archive follows the vendor's packaging convention.
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
printf 'int main(void) { return 1; }\n' | xcrun clang -arch arm64 -mmacosx-version-min=15.0 -x c - -o "$root/inert"
fixture() {
    local folder="$root/$1.app" version="$2" wave="$3" archive="$4"
    local executable="${5:-DoubaoIme}" build="${6:-1}"
    local bundleID="${7:-com.duoupdater.acceptance.ime-fixture}"
    local signingID="$bundleID"
    # The DBX restore guard reads the plist. The inert fixture uses our
    # acceptance signing identifier, distinct from the vendor's.
    if [[ "$bundleID" = com.dbx.app ]]; then signingID=com.duoupdater.acceptance.dbx-fixture; fi
    mkdir -p "$folder/Contents/MacOS"
    cp "$root/inert" "$folder/Contents/MacOS/$executable"
    if [[ "$1" = QianwenOld ]]; then
        mkdir -p "$folder/Contents/Resources"
        printf 'sealed' > "$folder/Contents/Resources/BackupCheck.txt"
    fi
    cat > "$folder/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundleID</string>
<key>CFBundleExecutable</key><string>$executable</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CHANNEL_NAME</key><string>release</string>
<key>QianwenUpdateChannel</key><string>stable</string>
<key>QianwenSubVersion</key><string>release</string>
<key>Wave Build Version Number</key><string>$wave</string>
</dict></plist>
PLIST
    codesign --force --options runtime --timestamp=none --identifier "$signingID" --sign "$identity" "$folder"
    codesign --verify --strict "$folder"
    ditto -c -k --keepParent "$folder" "$archive"
}
mkdir -p "$root/Installer.app/Contents/Resources"
fixture Original 1.0.2 1000207 "$work/Original.zip"
fixture DoubaoIme 1.2.1 1020102 "$root/Installer.app/Contents/Resources/DoubaoIme.zip"
cp "$root/Installer.app/Contents/Resources/DoubaoIme.zip" "$work/DoubaoNew.zip"
fixture Installer 1.2.1 1020102 "$work/Installer.zip"
# The WeType feed points directly at an app ZIP. Its build comes from
# CFBundleVersion, even when an unrelated Wave value disagrees.
fixture WeTypeOld 2.2.3 1 "$work/WeTypeOld.zip" WeType 657
fixture WeType 3.0.4 1 "$work/WeType.zip" WeType 702
fixture DBXBackup 0.6.84 1 "$work/DBXBackup.zip" dbx 0.6.84 com.dbx.app
fixture DBXCurrent 0.6.85 1 "$work/DBXCurrent.zip" dbx 0.6.85 com.dbx.app

# The App exercises rollback and refusal before download. Only the
# input-method installation suite needs the signed installer disk image.
fixture QianwenOld 1.2.26 1 "$work/QianwenOld.zip" QianwenIME 1.2.26.41
fixture QianwenIME 1.3.10 1 "$work/QianwenNew.zip" QianwenIME 1.3.10.76

# Inert, signed input-method components. Preserve the production code checks
# while keeping the fixture identities distinct from the vendor.
fixture SogouTaskManager 1.0 1 "$root/Task.zip" SogouTaskManager 1 com.duoupdater.acceptance.task
for variant in Before After; do
    version=6.24.1.11676
    if [[ "$variant" = After ]]; then version=6.25.5.12049; fi
    fixture "Input$variant" "$version" 1 "$root/Main$variant.zip" SogouInput "${version##*.}" com.duoupdater.acceptance.input
    bundle="$root/Input$variant.app"
    ditto "$root/SogouTaskManager.app" "$bundle/Contents/SogouTaskManager.app"
    cp "$root/inert" "$bundle/Contents/SogouServices"
    codesign --force --options runtime --timestamp=none --identifier com.duoupdater.acceptance.service --sign "$identity" "$bundle/Contents/SogouServices"
    codesign --force --options runtime --timestamp=none --identifier com.duoupdater.acceptance.input --sign "$identity" "$bundle"
    codesign --verify --strict --deep "$bundle"
    ditto -c -k --keepParent "$bundle" "$work/Input$variant.zip"
done

# Data-only packages. Nothing in these payloads can be executed.
contents="$root/uu/Applications/UUAcceptance.app/Contents"
mkdir -p "$contents"
for fixture in 4.52.0 4.52.1 wrong-bundle no-build; do
    version=4.52.1
    if [[ "$fixture" == 4.52.0 ]]; then version=4.52.0; fi
    cat > "$contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.netease.uuremote</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>646</string>
</dict></plist>
PLIST
    case "$fixture" in
        wrong-bundle) plutil -replace CFBundleIdentifier -string com.example.other "$contents/Info.plist" ;;
        no-build) plutil -remove CFBundleVersion "$contents/Info.plist" ;;
    esac
    pkgbuild --root "$root/uu" --identifier com.duoupdater.acceptance.uu --version "$version" \
        --install-location / "$work/UU-$fixture.pkg"
done

cp App/Package.resolved "$work/AppPins.json"
touch "$work/GalleryProduct.txt"
cat >> "$work/project.yml" <<'YAML'

  Acceptance:
    type: application
    platform: macOS
    sources:
      - Sources
      - Shared
      - ../scripts/acceptance/manual-guidance/Acceptance.swift
      - ../scripts/acceptance/manual-guidance/Rambox.swift
      - ../scripts/acceptance/manual-guidance/WindowRefresh.swift
      - ../scripts/acceptance/manual-guidance/Rows.swift
      - ../scripts/acceptance/manual-guidance/NestedRetry.swift
      - ../scripts/acceptance/manual-guidance/InputMethod.swift
      - ../scripts/acceptance/manual-guidance/WeType.swift
      - path: Resources/Assets.xcassets
        buildPhase: resources
      - path: Resources/Localizable.xcstrings
        buildPhase: resources
      - ../scripts/acceptance/manual-guidance/Qianwen.swift
      - path: UU-no-build.pkg
        buildPhase: resources
      - path: UU-wrong-bundle.pkg
        buildPhase: resources
      - path: UU-4.52.0.pkg
        buildPhase: resources
      - path: UU-4.52.1.pkg
        buildPhase: resources
      - path: InputBefore.zip
        buildPhase: resources
      - path: InputAfter.zip
        buildPhase: resources
      - path: QianwenOld.zip
        buildPhase: resources
      - path: QianwenNew.zip
        buildPhase: resources
      - path: DBXBackup.zip
        buildPhase: resources
      - path: DBXCurrent.zip
        buildPhase: resources
      - path: WeTypeOld.zip
        buildPhase: resources
      - path: WeType.zip
        buildPhase: resources
      - path: DoubaoNew.zip
        buildPhase: resources
      - path: Original.zip
        buildPhase: resources
      - path: Installer.zip
        buildPhase: resources
      - path: AppPins.json
        buildPhase: resources
      - path: GalleryProduct.txt
        buildPhase: resources
    dependencies:
      - package: DuoUpdaterCore
      - package: Sparkle
    postBuildScripts:
      - name: Embed the resolved Sparkle delta tool
        script: |
          set -eu
          dd="${BUILD_DIR%/Build/Products}"
          tool="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/BinaryDelta"
          source="$(find "$dd/SourcePackages/artifacts" -type f -name BinaryDelta -perm +111 | head -1)"
          lipo -thin arm64 "$source" -output "$tool"
          codesign --force --options runtime --timestamp=none --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$tool"
    settings:
      base:
        SWIFT_VERSION: "6.0"
        PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.acceptance.manual-guidance
        GENERATE_INFOPLIST_FILE: YES
        INFOPLIST_KEY_LSUIElement: YES
        CODE_SIGN_STYLE: Manual
        CODE_SIGN_IDENTITY: "Developer ID Application"
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO
        ENABLE_HARDENED_RUNTIME: YES
        OTHER_CODE_SIGN_FLAGS: "--timestamp=none"
YAML
(cd "$work" && "$generator" generate)
project="$work/DuoUpdater.xcodeproj"
pins="$project/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins"
cp App/Package.resolved "$pins/Package.resolved"
build_release() {
    GIT_ALLOW_PROTOCOL=file acceptance_xcodebuild "$root" "$work/dd" -quiet -project "$project" -scheme "$1" \
        -configuration Release -derivedDataPath "$work/dd" -scmProvider system \
        -skipPackageUpdates -disableAutomaticPackageResolution -jobs 2 \
        DEVELOPMENT_TEAM="$DUO_TEAM_ID" COMPILER_INDEX_STORE_ENABLE=NO \
        'OTHER_SWIFT_FLAGS=$(inherited) -j2 -num-threads 2' build
}

# Check the actual developer target as declared by the app. Preserve its
# diagnostic and let the other assertions run even on a broken gallery.
products="$work/dd/Build/Products/Release"
if build_release RowStateGallery && test -x "$products/RowStateGallery"; then
    /usr/bin/file -b "$products/RowStateGallery" > "$work/GalleryProduct.txt"
else
    echo 'RowStateGallery failed to link' > "$work/GalleryProduct.txt"
fi
build_release Acceptance
app="$products/Acceptance.app"
codesign --verify --strict --deep "$app"
signature="$(codesign -dv --verbose=4 "$app" 2>&1)"
grep -Fqx "TeamIdentifier=$DUO_TEAM_ID" <<<"$signature"
grep -q '^Authority=Developer ID Application: ' <<<"$signature"
ditto "$app" "$out/Acceptance.app"
