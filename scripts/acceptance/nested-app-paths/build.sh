#!/bin/bash
set -euo pipefail
out=${1:?output directory required}
: "${DUO_TEAM_ID:?signing team required}"
source_dir="$PWD/scripts/acceptance/nested-app-paths"
build=$(mktemp -d "$PWD/duo-nested-build.XXXXXXXX")
trap 'rm -rf -- "$build"' EXIT
# Leave the exported production package intact. Use its exact dependency pins
# and a local path dependency so the driver only sees public Core entry points.
mkdir "$build/Sources"
cp "$source_dir/main.swift" "$source_dir/PathBoundaryChecks.swift" "$build/Sources/"
cp DuoUpdaterCore/Package.resolved "$build/"
ln -s "$PWD/DuoUpdaterCore" "$build/DuoUpdaterCore"
cat > "$build/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Acceptance",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "DuoUpdaterCore")],
    targets: [.executableTarget(
        name: "Acceptance",
        dependencies: [.product(name: "DuoUpdaterCore", package: "DuoUpdaterCore")],
        path: "Sources"
    )]
)
SWIFT
args=(--jobs 3 --package-path "$build" --configuration release --product Acceptance)
swift build "${args[@]}" --force-resolved-versions
bin=$(swift build "${args[@]}" --show-bin-path)
cp "$bin/Acceptance" "$build/Acceptance"
identity=$(security find-identity -v -p codesigning | awk -v t="($DUO_TEAM_ID)" '
    index($0,t) && /Developer ID Application:/ && !found {print $2; found=1}')
test -n "$identity"
codesign --force --options runtime --timestamp=none --sign "$identity" "$build/Acceptance"
codesign --verify --strict "$build/Acceptance"
bash scripts/verify-signature.sh "$build/Acceptance" "$DUO_TEAM_ID" >/dev/null
mv "$build/Acceptance" "$out/Acceptance"
