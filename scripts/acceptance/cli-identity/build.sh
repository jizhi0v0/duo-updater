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
cp "$suite/Wire.swift" "$core/CLIIdentityWire.swift"
python3 - "$core/RemoteLinux/RemoteLinuxClient.swift" <<'PYTHON'
import sys
from pathlib import Path

client = Path(sys.argv[1])
source = client.read_text()
launch = 'ChildProcess.run(\n                "/usr/bin/ssh", args,'
if source.count(launch) != 1:
    raise SystemExit("Expected one SSH launch boundary")
client.write_text(source.replace(launch, launch.replace('ChildProcess', 'CLIIdentityWire')))
PYTHON

# Carry the genuine, pinned vendor archive as inert data. Use the same
# pre-fetched archive for offline runs. No installed tools are copied.
app="$out/Acceptance.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
archive="$app/Contents/Resources/fx.tar.gz"
if [[ -n "${DUO_FX_ACCEPTANCE_ARCHIVE:-}" ]]; then
    cat "$DUO_FX_ACCEPTANCE_ARCHIVE" > "$archive"
else
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 90 --max-filesize 15728640 \
        https://releases.fx.sh/v0.0.12/fx-macos-aarch64.tar.gz -o "$archive"
fi
test "$(shasum -a 256 "$archive" | awk '{print $1}')" = c59dae590fd1244af5f02d3bfaf86a83f9d738e1f3dfb8d0bfab7ff15fb8ce20
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Acceptance</string>
<key>CFBundleIdentifier</key><string>com.duoupdater.acceptance.cli-identity</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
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
cp "$binary" "$app/Contents/MacOS/Acceptance"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
scripts/verify-signature.sh "$app" "$DUO_TEAM_ID"
