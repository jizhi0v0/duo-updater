# Compile from a second, pristine export. The inert fixture's signer,
# location, process and elevated shell substitutions must never reach it.
registered="$root/registered"
mkdir -p "$registered" "$app/Contents/Helpers"
ditto DuoUpdaterCore "$registered/DuoUpdaterCore"
ditto CLI "$registered/CLI"
install="$registered/DuoUpdaterCore/Sources/DuoUpdaterCore/Install"
cp "$suite/BaiduOffer.swift" scripts/acceptance/baidu-exchange/Registered.swift "$install/"
cp "$suite/BaiduCLI.swift" "$registered/CLI/Sources/DuoKit/"
cp -X "$vendor" "$resources/Official.zip"
python3 - "$install" "$registered/CLI/Sources/DuoKit/Install.swift" <<'PY'
from pathlib import Path
import sys
def inject(file, anchor, observation):
    text = file.read_text()
    if text.count(anchor) != 1:
        raise ValueError("Registered probe observation point changed")
    file.write_text(text.replace(anchor, anchor + "\n" + observation))
root = Path(sys.argv[1])
inject(root / "Downloader.swift", "    func download(_ url: URL, headers: [String: String] = [:]) async throws -> URL {",
       "        if let copy = try Registered.download(url, into: destinationDir) { return copy }")
inject(root / "BaiduBundleExchange.swift", "            func commit() throws -> Bool {",
       "                try Registered.observe(target, staged: staged)")
inject(Path(sys.argv[2]), "        testflight: TestFlightInventory, toolbox: ToolboxInventory, checker: UpdateChecker\n    ) async -> UpdateResult? {",
       "        if Registered.isFixture(result) { return result }")
PY
cat > "$registered/CLI/Sources/duo/main.swift" <<'SWIFT'
import DuoUpdaterCore
import DuoKit
try await Registered.run(cli: BaiduCLI.apply)
SWIFT
swift build --package-path "$registered/CLI" -c release -j 4 --force-resolved-versions --product duo
officialBin=$(swift build --package-path "$registered/CLI" -c release --force-resolved-versions --show-bin-path)
cp "$officialBin/duo" "$app/Contents/Helpers/Registered"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app/Contents/Helpers/Registered"
