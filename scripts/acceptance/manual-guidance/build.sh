#!/bin/bash
# Add a separate, service-free acceptance entry point to the exported project.
set -euo pipefail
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
cat "$suite/ModelInputs.swift" >> "$work/Sources/AppListModel.swift"
# Exercise internal handoff checks and seed the post-quit state without
# terminating an input method or touching the user's real application.
cat "$suite/InputMethodCore.swift" >> "$root/DuoUpdaterCore/Sources/DuoUpdaterCore/Install/InputMethodTransition.swift"
# Only the exported Core exposes the synthetic CLI fixture to the app.
cat "$suite/ChangelogDeadline.swift" >> "$root/DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogService.swift"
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
      - ../scripts/acceptance/manual-guidance/Rows.swift
      - ../scripts/acceptance/manual-guidance/NestedRetry.swift
      - ../scripts/acceptance/manual-guidance/InputMethod.swift
      - path: Resources/Localizable.xcstrings
        buildPhase: resources
      - path: GalleryProduct.txt
        buildPhase: resources
    dependencies:
      - package: DuoUpdaterCore
      - package: Sparkle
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
    GIT_ALLOW_PROTOCOL=file xcodebuild -quiet -project "$project" -scheme "$1" \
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
