"""Isolate the settings preview from live services, Keychain, TCC and personal SSH aliases."""

from pathlib import Path
import sys

source = Path(sys.argv[1])


def replace(path, old, new):
    target = source / path
    text = target.read_text()
    if text.count(old) != 1:
        raise ValueError("Expected one isolation point in " + path)
    target.write_text(text.replace(old, new))


replace("DuoUpdaterApp.swift", "@main\n", "")
replace("Settings/RemoteHostsSettingsPage.swift", "aliases = Self.configAliases()", "aliases = []")

# A fresh defaults domain alone would still read Keychain and start services.
for entry in ("githubToken = Self.loadGitHubToken(defaults: defaults)",
              'alcoveLicenseKey = Keychain.string(account: Self.alcoveLicenseKeyKeychainAccount) ?? ""',
              'alcoveInstanceID = Keychain.string(account: Self.alcoveInstanceIDKeychainAccount) ?? ""'):
    replace("Preferences.swift", "self." + entry, "self." + entry.split(" = ")[0] + ' = ""')
prefs = (source / "Preferences.swift").read_text()
start = prefs.index("        observeExternalWrites()", prefs.index("    init(defaults: UserDefaults"))
replace("Preferences.swift", prefs[start:prefs.index("\n    }", start)], "")

model = "AppListModel.swift"
text = (source / model).read_text()
start = text.index("    init(prefs: Preferences = .shared) {")
replace(model, text[start:text.index("\n    }", start)], "    init(prefs: Preferences = .shared) {\n        self.prefs = prefs")
replace(model, "private(set) var accessibilityTrusted = AppStoreAXInstaller.isTrusted",
        "private(set) var accessibilityTrusted = false")
replace(model, "let brewInstalled = BrewFormulaService.isAvailable", "let brewInstalled = false")
replace(model, "let cliTools = CLIToolsModel()", "let cliTools = CLIToolsModel(providers: [])")
for permission in ("appManagementStatus", "fullDiskAccessStatus"):
    replace(model, f"private(set) var {permission} = TCCPreflight.{permission}()",
            f"private(set) var {permission} = TCCAuthStatus.unknown")
replace(model, "let helperClient = PrivilegedHelperClient()",
        "let helperClient = PrivilegedHelperClient(readStatus: { .notRegistered }, probe: { _ in false })")

# Keep the ordinary refresh trigger, lane, coalescing and catalog scheduling.
# Stop at the first unrelated application scan. Count entries independently
# of whether a catalog task ran, so a skipped refresh cannot prove opt-out.
replace(model, "TCCPreflight.admitsOtherAppsData(fullDiskAccess: TCCPreflight.fullDiskAccessStatus())",
        "TCCPreflight.admitsOtherAppsData(fullDiskAccess: .unknown)")
refresh = "    private func performRefresh(intent: RefreshIntent) async {"
replace(model, refresh, "    @ObservationIgnored var observationRefreshes = 0\n" + refresh)
text = (source / model).read_text()
start = text.index("        let detection = prefs.testFlightDetection", text.index(refresh))
replace(model, text[start:text.index("\n    }", start)], "        observationRefreshes += 1")

# This probe cannot operate the system file picker in a different process.
# Supply only the modal result. Keep the panel configuration, the actual
# Choose File action, validation, save and withdrawal in the tested path.
replace("Settings/CLIFileAssociationForm.swift",
        "guard panel.runModal() == .OK, let url = panel.url else { return }",
        "guard let url = ObservationSelection.selectedURL(in: panel) else { return }")

# Use the isolated bundle's volatile grant and no personal scan locations.
# Preserve explicit task-local roots used by the history and provider cases.
core = "../../DuoUpdaterCore/Sources/DuoUpdaterCore/CLITools/"
replace(core + "CLIScanFolders.swift", 'let appID = "com.duoupdater.app"',
        'let appID = "local.duoupdater.acceptance.cli-observations"')
replace(core + "CLIScanFolders.swift", r"return AppScanner.defaultLocations.map(\.path) + custom", "return custom")
replace(core + "FxInstall.swift", "home: URL = FileManager.default.homeDirectoryForCurrentUser,",
        "home: URL = DuoStateDirectory.base,")
