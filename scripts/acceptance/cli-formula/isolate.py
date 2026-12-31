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
        code = code.replace("CLIToolRows.checkedRows()", "CLIToolRows.checkedRows([FixtureProvider()])")
        code = code.replace("CLIToolRows.scannedRows()", "CLIToolRows.scannedRows([FixtureProvider()])")
    else:
        code = code.replace("let providers = CLITools.providers()", "let providers: [any CLIToolProvider] = [FixtureProvider()]")
    path.write_text(code)

# The parent runs assertions. Children keep the shipping argument parser,
# signal handling, dispatch and exit statuses, without host preferences.
main = root / "CLI/Sources/duo/main.swift"
startup = "Settings.configureBackupStore()\nSettings.configureGitHubSignIn()"
assert main.read_text().count(startup) == 1
main.write_text(main.read_text().replace(startup, """
if CommandLine.arguments.count == 1 {
    precondition(usage.contains("brew/aliyun-cli") && usage.contains("planned and `applied` false"))
    try await FormulaProbe.run()
    exit(0)
}
"""))
