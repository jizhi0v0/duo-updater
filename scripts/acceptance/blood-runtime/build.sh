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
cp "$testdir/Acceptance.swift" "$stage/Sources/"
ditto DuoUpdaterCore "$stage/DuoUpdaterCore"
cp "$testdir/ProviderProbe.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/"
mkdir "$stage/Fixtures"
for kind in old new native nativeWeb partial nsh nsgo fyne gio moduleOnly cross both mygoLoop collision rust painter gpuiOnly seam pathOnly wrongImpl conflict docOnly custom wry \
    fyneOnly gioOnly nsgoEntry fyneEntry gioEntry corePair plainPair noLoop owned dual v1 v3 v3Both noKit tauriOnly backendOnly nshWeb nshLocal wgpu unsupported \
    mixed oldData badAddress badLength badColumn badLine duplicate standaloneNSH noAssertion \
    foreignRecords eguiDecoy tauriDocs tauriLinks tauriAssigned gpuiLinks fakeBackend fakeCore \
    nshDocs standaloneDocs fakePlatform fakeNSHCore noTauriVersion vendored vendoredPair vendoredForeign unownedVersion \
    alias noWebKitMixed webKitMixed v3Logger twoMajors tauriMixed vendoredDocs \
    v2Direct v2DirectBoth tauriSplit tauriTwoPairs tauriNewPair tauriOldPair tauriBeforeNSH tauriBeforePartialNSH; do
    case "$kind" in
        old|new|native|nativeWeb|partial) fixture=Fixture.c ;;
        *) fixture=RuntimeFixture.c ;;
    esac
    extra=()
    case "$kind" in nshWeb|custom|corePair|plainPair|wry|tauriOnly|backendOnly|noTauriVersion|tauriDocs|tauriLinks|tauriAssigned|gpuiLinks|fakeBackend|fakeCore|vendored|vendoredPair|vendoredForeign|unownedVersion|webKitMixed|tauriMixed|vendoredDocs|tauriSplit|tauriTwoPairs|tauriNewPair|tauriOldPair|tauriBeforeNSH|tauriBeforePartialNSH) extra=(-Wl,-needed_framework,WebKit) ;; esac
    case "$kind" in
        nativeWeb) extra=(-DFIXTURE_native -Wl,-needed_framework,SwiftUI -Wl,-needed_framework,WebKit) ;;
        oldData) extra=(-Wl,-no_data_const -Wl,-no_fixup_chains) ;;
        rust|painter) extra=(-Wl,-no_fixup_chains) ;;
        seam|mixed) extra=(-Wl,-fixup_chains) ;;
    esac
    clang -O2 -arch arm64 -mmacosx-version-min=15.0 -D"FIXTURE_$kind" \
        -Wl,-needed_framework,AppKit ${extra[@]+"${extra[@]}"} "$testdir/$fixture" -o "$stage/blood"
    /usr/bin/tar -czf "$stage/Fixtures/$kind.tgz" -C "$stage" blood
done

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
      - path: ../App/Resources/RuntimeDetails.xcstrings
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
