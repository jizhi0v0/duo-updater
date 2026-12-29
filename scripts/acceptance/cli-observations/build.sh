#!/bin/bash
# The supervisor supplies an archive and a separate, empty output directory.
set -euo pipefail
: "${DUO_TEAM_ID:?Developer ID signing team required}"
out=${1:?output directory required}
scenario=scripts/acceptance/cli-observations
stage=$(mktemp -d "$PWD/.cli-observations.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

# Run both backend checks offline. Stream only fixture code with neutral
# ownership and keep Docker's per-user proxy settings out of the containers.
endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}')
[[ "$endpoint" == unix:///* ]] || { echo "A local Docker socket is required" >&2; exit 1; }
mkdir "$stage/docker-config"
check_backend() {
    local platform=$1 image=$2 flag=$3 test=$4
    shift 4
    COPYFILE_DISABLE=1 tar -c --format ustar --uid 0 --gid 0 --uname root --gname root \
        -C LinuxCLI "tests/$test" "$@" |
        docker --config "$stage/docker-config" --host "$endpoint" run --rm -i --pull=never \
            --platform "$platform" --network none --hostname localhost \
            -e "$flag=1" -e DEBIAN_FRONTEND=noninteractive "$image" \
            /bin/sh -ec 'tar -xf - -C /; exec /usr/bin/python3 -I "/tests/$1" check' sh "$test"
}
check_backend linux/amd64 duo-e-ssh-fixture:local DUO_APT_FIXTURE apt_admin_integration.py admin/apt_backend.py
check_backend linux/arm64 duo-dnf-build:45 DUO_DNF_FIXTURE dnf_admin_integration.py admin/dnf5_backend.py admin/operate

# Keep the exported product sources untouched for other scenarios in this run.
for directory in App CLI DuoUpdaterCore; do
    ditto "$directory" "$stage/$directory"
done
app="$stage/App"
python3 "$scenario/maintenance.py" "$app/LinuxCLI"
python3 "$scenario/capture.py" "$app/LinuxCLI"
cp "$scenario/Fixtures/rehearsal-v5.json" "$app/LinuxCLI/"
# Build an unknown executable on the build Mac. Transfer only inert bytes
# with the signed fixture. No compiler is needed in the guest.
xcrun clang -arch arm64 -mmacosx-version-min=15 -x c -o "$app/LinuxCLI/local-fixture.bin" - <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(void) {
    const char *root = getenv("DUO_STATE_DIR");
    if (root && chdir(root) == 0) {
        FILE *file = fopen("unexpected-execution", "w");
        if (file) fclose(file);
    }
    return 91;
}
C
# An ad hoc signature can claim the same identifier as the vendor.
codesign --force --sign - --identifier com.vercel.fx "$app/LinuxCLI/local-fixture.bin"
chmod 0644 "$app/LinuxCLI/local-fixture.bin"
# Embed inert signed vendor bytes so both hosts exercise the default scanner.
archive="$app/LinuxCLI/fx.tar.gz"
if [[ -n "${DUO_FX_ACCEPTANCE_ARCHIVE:-}" ]]; then
    cat "$DUO_FX_ACCEPTANCE_ARCHIVE" > "$archive"
else
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 90 --max-filesize 15728640 \
        https://releases.fx.sh/v0.0.12/fx-macos-aarch64.tar.gz -o "$archive"
fi
test "$(shasum -a 256 "$archive" | awk '{print $1}')" = c59dae590fd1244af5f02d3bfaf86a83f9d738e1f3dfb8d0bfab7ff15fb8ce20
python3 "$scenario/isolate.py" "$app/Sources"
python3 - "$app/Sources/Settings/GeneralSettingsPage.swift" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
probe = "await GitHubToken.resolve(explicit: explicit) != nil"
if s.count(probe) != 1:
    raise SystemExit("Expected one token availability probe")
p.write_text(s.replace(probe, "explicit != nil"))
PY
sed -i '' 's/PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.app$/PRODUCT_BUNDLE_IDENTIFIER: local.duoupdater.acceptance.cli-observations/' "$app/project.yml"
cp "$scenario/Samples.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/ObservationSamples.swift"
core="$stage/DuoUpdaterCore/Sources/DuoUpdaterCore"
cp "$scenario/MaintenanceReplay.swift" "$scenario/LinuxTrace.swift" "$scenario/CatalogSamples.swift" "$core/"
cp "$scenario/HistorySamples.swift" "$scenario/HistoryReplay.swift" "$scenario/AssociationSamples.swift" "$core/"
cp "$scenario/AssociationReplay.swift" "$core/"
cat >> "$core/CLIIdentity/CLICatalogDistribution.swift" <<'SWIFT'

extension CLICatalogUpdates {
    // Observe only work already scheduled by the application refresh.
    public func settleCatalogTransfer() async { await inFlight?.value }
}
SWIFT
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
s = s[:deps] + ("      - package: duo\n        product: DuoKit\n"
                "      - target: duo-cli\n        embed: false\n") + s[deps:]
# Run the signed command's actual help in both environments. Copy it
# alongside the helper before the isolated app receives its final seal.
embed = '          cp "$BUILT_PRODUCTS_DIR/DuoUpdaterHelper" "$APP/Contents/MacOS/DuoUpdaterHelper"'
if s.count(embed) != 1:
    raise SystemExit("Expected the helper embedding step")
p.write_text(s.replace(embed, embed + '\n          cp "$BUILT_PRODUCTS_DIR/duo-cli" "$APP/Contents/MacOS/duo-cli"'))
PY
cat "$scenario/Driver.swift" >> "$app/Sources/RemoteLinuxWorkbench.swift"
cat >> "$app/Sources/Settings/CLIHistoryView.swift" <<'SWIFT'

extension CLIHistoryView {
    static func observationRow(_ item: CLIHistory.Item) -> some View { CLIHistoryRow(item: item) }
}
SWIFT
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
