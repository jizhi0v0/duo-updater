#!/bin/bash
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
suite=scripts/acceptance/cli-identity
stage=$(mktemp -d "$PWD/.cli-identity.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
for package in DuoUpdaterCore CLI; do
    mkdir "$stage/$package"
    cp "$package/Package.swift" "$package/Package.resolved" "$stage/$package/"
    ditto "$package/Sources" "$stage/$package/Sources"
    ditto "$package/Tests" "$stage/$package/Tests"
done

# A real Mach-O with fx's public identifier, but no vendor signature. Never run it.
printf 'int main(void) { return 94; }\n' | xcrun clang -x c - -o "$stage/control"
codesign --force --sign - --identifier com.vercel.fx "$stage/control"
core="$stage/DuoUpdaterCore/Sources/DuoUpdaterCore"
cp "$suite/Probe.swift" "$core/CLIIdentityProbe.swift"
# Carry the unchanged pinned index and control in the same signed probe on both machines.
python3 - "$stage/control" <<'PYTHON' > "$core/CLIIdentitySamples.swift"
import base64
import sys
from pathlib import Path

for name, file in [("identityCatalog", "App/LinuxCLI/fingerprints-r4.json"), ("identityControl", sys.argv[1])]:
    print('let ' + name + ' = "' + base64.b64encode(Path(file).read_bytes()).decode("ascii") + '"')
PYTHON
cat > "$stage/CLI/Sources/duo/main.swift" <<'SWIFT'
import DuoKit
try await runCLIIdentityProbe()
SWIFT
cat > "$stage/CLI/Sources/DuoKit/IdentityProbe.swift" <<'SWIFT'
import DuoUpdaterCore
public func runCLIIdentityProbe() async throws {
    try await CLIIdentityProbe.run()
}
SWIFT
swift build --package-path "$stage/CLI" -c release -j 4 --force-resolved-versions --product duo
binary=$(swift build --package-path "$stage/CLI" -c release --force-resolved-versions --show-bin-path)/duo
identity=$(security find-identity -v -p codesigning | awk -v team="($DUO_TEAM_ID)" '$0 ~ /Developer ID Application/ && index($0, team) { print $2; exit }')
test -n "$identity"
cp "$binary" "$out/Acceptance"
codesign --force --options runtime --timestamp=none --identifier com.duoupdater.acceptance.cli-identity \
    --sign "$identity" "$out/Acceptance"
scripts/verify-signature.sh "$out/Acceptance" "$DUO_TEAM_ID"
