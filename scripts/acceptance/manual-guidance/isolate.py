"""Disconnect startup services in the exported App. Keep the observed methods intact."""

from pathlib import Path
import sys

sources = Path(sys.argv[1])


def replace(name, old, new):
    path = sources / name
    source = path.read_text()
    if source.count(old) != 1:
        raise ValueError("Expected a single isolation point in " + name)
    path.write_text(source.replace(old, new))


def end_initializer_at(name, signature, start, replacement):
    source = (sources / name).read_text()
    first = source.index(start, source.index(signature))
    replace(name, source[first:source.index("\n    }", first)], replacement)


replace("DuoUpdaterApp.swift", "@main\n", "")
# Allow this target to host the real rows on their own.
replace("MenuContentView.swift", "private struct AppRow:", "struct AppRow:")
replace("Settings/AutomaticUpdatesSettingsPage.swift",
        "private struct AutomaticUpdateAppRow:", "struct AutomaticUpdateAppRow:")

# An empty defaults domain alone would still read the login Keychain.
prefs = "Preferences.swift"
for key, source in [
    ("githubToken", "Self.loadGitHubToken(defaults: defaults)"),
    ("alcoveLicenseKey", 'Keychain.string(account: Self.alcoveLicenseKeyKeychainAccount) ?? ""'),
    ("alcoveInstanceID", 'Keychain.string(account: Self.alcoveInstanceIDKeychainAccount) ?? ""'),
]:
    replace(prefs, f"self.{key} = {source}", f'self.{key} = ""')
end_initializer_at(prefs, "    init(defaults: UserDefaults", "        observeExternalWrites()", "")

# Keep Preferences and the normal model storage, with no background monitors,
# initial scan, permission checks, or privileged service connection.
model = "AppListModel.swift"
signature = "    init(prefs: Preferences = .shared) {"
end_initializer_at(model, signature, signature, signature + "\n        self.prefs = prefs")
replace(model, "private(set) var accessibilityTrusted = AppStoreAXInstaller.isTrusted",
        "private(set) var accessibilityTrusted = false")
replace(model, "let brewInstalled = BrewFormulaService.isAvailable", "let brewInstalled = false")
replace(model, "let cliTools = CLIToolsModel()", "let cliTools = CLIToolsModel(providers: [])")
for permission in ["appManagementStatus", "fullDiskAccessStatus"]:
    replace(model, f"private(set) var {permission} = TCCPreflight.{permission}()",
            f"private(set) var {permission} = TCCAuthStatus.unknown")
replace(model, "let helperClient = PrivilegedHelperClient()",
        "let helperClient = PrivilegedHelperClient(readStatus: { .notRegistered }, probe: { _ in false })")

# Run the production self-update handoff, including its note registration.
# Replace only the LaunchServices side effect for the synthetic Sparkle offer.
replace(model, "Task { await AppRestarter.launchApp(path, activates: activating) }",
        "GuidanceLaunchLog.paths.append(path)")
