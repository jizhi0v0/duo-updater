"""Disable app services in the exported copy, keeping model decisions and row bodies intact."""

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
replace("Settings/AutomaticUpdatesSettingsPage.swift", "private struct AutomaticUpdateAppRow:",
        "struct AutomaticUpdateAppRow:")
replace("Settings/DiagnosticsSettingsPage.swift", "private struct FailureRow:", "struct FailureRow:")
replace("MenuContentView.swift", "private struct AppRow:", "struct AppRow:")
replace("WorkbenchWindowView.swift", "private struct WorkbenchRollbackRow:", "struct WorkbenchRollbackRow:")
replace("WorkbenchWindowView.swift", "private struct DetailHeader:", "struct DetailHeader:")
replace("AutomaticUpdateEventsPane.swift", "private struct ActivityRow:", "struct ActivityRow:")
# Mount the same explanation content without opening an interactive popover.
with (source / "Settings/AutomaticUpdateExplanationView.swift").open("a") as explanation:
    explanation.write("""
extension ManualAutomaticUpdateExplanationButton {
    var acceptanceContent: some View { content }
}
""")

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
