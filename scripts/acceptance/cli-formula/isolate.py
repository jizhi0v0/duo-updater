"""Redirect only the host inputs and unrelated app work in the private export."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
kit = root / "CLI/Sources/DuoKit"
brew = root / "DuoUpdaterCore/Sources/DuoUpdaterCore/Install/HomebrewInstaller.swift"
old = 'let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]'
assert brew.read_text().count(old) == 1
brew.write_text(brew.read_text().replace(old, 'let candidates = [FileManager.default.currentDirectoryPath + "/bin/brew"]'))
for name in ("Check", "Install"):
    path = kit / (name + ".swift")
    code = path.read_text()
    start = code.index("        let settings = await Settings.load(")
    end = code.index("        let scanned = await Inventory.scanIfFinished(settings)", start)
    code = code[:start] + """
        let settings = await Settings.load(defaults: UserDefaults(suiteName: UUID().uuidString)!,
            githubTokenOverride: "fixture", keychain: { _ in nil }, store: { _, _ in })
        let scanned: [InstalledApp]? = []
""" + code[code.index("\n", end):]
    if name == "Check":
        code = code.replace("CLIToolRows.checkedRows()", "CLIToolRows.checkedRows([])")
        code = code.replace("CLIToolRows.scannedRows()", "CLIToolRows.scannedRows([])")
    else:
        code = code.replace("let providers = CLITools.providers()", "let providers: [any CLIToolProvider] = []")
    path.write_text(code)
