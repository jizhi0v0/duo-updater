#!/bin/bash
# The supervisor supplies an archive and a separate, empty output directory.
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
scenario=scripts/acceptance/cli-observations
stage=$(mktemp -d "$PWD/.cli-observations.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

# Keep the exported product sources untouched for other scenarios in this run.
for directory in App CLI DuoUpdaterCore; do
    ditto "$directory" "$stage/$directory"
done
app="$stage/App"
python3 "$scenario/capture.py" "$app/LinuxCLI"
sed -i '' '/^@main$/d' "$app/Sources/DuoUpdaterApp.swift"
sed -i '' 's/PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.app$/PRODUCT_BUNDLE_IDENTIFIER: local.duoupdater.acceptance.cli-observations/' "$app/project.yml"
cp "$scenario/Samples.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/ObservationSamples.swift"
core="$stage/DuoUpdaterCore/Sources/DuoUpdaterCore"
cp "$scenario/LinuxTrace.swift" "$core/LinuxTrace.swift"
python3 - "$core/RemoteLinux/RemoteLinuxClient.swift" <<'PY'
from pathlib import Path
import sys

client = Path(sys.argv[1])
source = client.read_text()
launch = 'ChildProcess.run(\n                "/usr/bin/ssh", args,'
if source.count(launch) != 1:
    raise SystemExit("Expected one SSH launch boundary")
client.write_text(source.replace(launch, launch.replace('ChildProcess', 'LinuxTrace')))
PY
cp "$scenario/Command.swift" "$stage/CLI/Sources/DuoKit/ObservationCommand.swift"
# Link the production command into this acceptance app only.
python3 - "$app/project.yml" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
start = s.index("  DuoUpdater:\n")
deps = s.index("    dependencies:\n", start) + len("    dependencies:\n")
p.write_text(s[:deps] + "      - package: duo\n        product: DuoKit\n" + s[deps:])
PY
cat "$scenario/Driver.swift" >> "$app/Sources/RemoteLinuxWorkbench.swift"
cat >> "$app/Sources/Settings/RemoteHostsSettingsPage.swift" <<'SWIFT'

extension RemoteHostsSettingsPage {
    func observationStatus(_ device: RemoteLinuxWorkbenchModel.Device) -> some View { status(device) }
}
SWIFT

# The pinned helper replaces its extracted binary. Give this build a private
# cache and reuse only the archive, whose digest the helper verifies.
cache=Library/Caches/duo-updater
for zip in "$HOME/$cache"/xcodegen-*/xcodegen.zip; do
    [[ -f "$zip" && ! -L "$zip" ]] || continue
    version=$(basename "$(dirname "$zip")")
    mkdir -p -m 700 "$stage/$cache/$version"
    cp "$zip" "$stage/$cache/$version/"
done
generator=$(HOME="$stage" scripts/pinned-xcodegen.sh)
(cd "$app" && "$generator" generate)
pins="$app/DuoUpdater.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins"
cp "$app/Package.resolved" "$pins/"
xcodebuild -quiet -project "$app/DuoUpdater.xcodeproj" -scheme DuoUpdater \
    -configuration Release -derivedDataPath "$stage/dd" \
    -disableAutomaticPackageResolution -jobs 4 build
ditto "$stage/dd/Build/Products/Release/DuoUpdater.app" "$out/Acceptance.app"
codesign --verify --deep --strict "$out/Acceptance.app"
