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

# Deterministic network eligibility. Count entries to the changelog loader
# without contacting a vendor. Leave the model's scheduling and cache reads intact.
replace(model, "let mayFetch = NetworkMonitor.shared.path.allowsDiscretionaryTraffic",
        "let mayFetch = true")
replace(model, "await ChangelogService.load(\n", "await PrewarmFixture.load(\n")

# Run the production self-update handoff, including its note registration.
# Replace only the LaunchServices side effect for the synthetic Sparkle offer.
replace(model, "Task { await AppRestarter.launchApp(path, activates: activating) }",
        "GuidanceLaunchLog.paths.append(path)")

# Drive the production preparation and settlement with a local bundle. Stop
# exactly at the installer boundary, before launching a store or a brew process.
source = (sources / model).read_text()
# Keep the user's actual restart preference and eligibility checks. Supply
# observable PIDs without asking LaunchServices to find a real input method.
request = source.index("        let inputMethodRequest = InputMethodHandoff.Request(")
requestBody = source[request:source.index("        defer {", request)]
begin = source.index("        let backupRoute = InstallCoordinator.route(", source.index("    private func performInstall("))
end = source.index("        // Cancelled during the copy", begin)
# Detect even a transient attempt, before either copy can be settled or removed.
preparation = source[begin:end]
stage = "stages.enter(.backingUp)"
if preparation.count(stage) != 2:
    raise ValueError("Expected both backup branches")
preparation = preparation.replace(stage, "try beforeBackup()\n                " + stage)
# The input method fixture injects the backup result, never reading a real
# input method or user dictionary. Leave the production decision and UI intact.
backup = "let backup = await backupCurrent(result, route: backupRoute)"
if preparation.count(backup) != 1:
    raise ValueError("Missing backup observation point")
preparation = preparation.replace(backup, """let backup: InstallCoordinator.BackupOutcome
                if let imeFixture {
                    backup = imeFixture.outcome
                } else {
                    backup = await backupCurrent(result, route: backupRoute)
                }""")
# Record the handoff after process and staging checks, before backup or download.
# This target must never apply an update or claim it installed anything.
anchor = "        let backupRoute = InstallCoordinator.route("
replace(model, anchor, """        if NestedProbe.stopBeforeDownload(result) {
            installing[id] = nil
            return .notInstalled
        }
""" + anchor)

with (sources / model).open("a") as stream:
    stream.write("""
extension AppListModel {
    func prepareHandoffFixture(_ result: UpdateResult, observed preInstallPIDs: [pid_t],
                               nestedRetry: NestedInstallRetry? = nil) -> InputMethodHandoff.Request? {
""" + requestBody + """
        return inputMethodRequest
    }

    func prepareProtectionFixture(_ result: UpdateResult, once backUpOnce: Bool,
                                  imeFixture: (request: InputMethodHandoff.Request,
                                               outcome: InstallCoordinator.BackupOutcome)? = nil,
                                  beforeBackup: () throws -> Void = {},
                                  inspect: (InstallStage?) throws -> Void) async throws -> InstallAttemptOutcome {
        let id = result.id
        let inputMethodRequest = imeFixture?.request
        let stages = InstallStageTracker(.checking)
        let journal: InstallJournal.Recording? = nil
        var applied = false
        installing[id] = .checking
        defer { installing[id] = nil }
""" + preparation + """
        try inspect(installing[id])
        applied = true
        return .installed
    }
}
""")

# Render the real backup controls without starting volume discovery or transfers.
page = "Settings/BackupsSettingsPage.swift"
end_initializer_at(page, "    var body: some View {", "            locationCard.settingsAnchor", "        }")

# Keep the CLI's settings loader and Homebrew preparation in the same process
# as the isolated defaults. Do not invoke the CLI entry point or launch brew.
kit = Path("CLI/Sources/DuoKit")
settings = (kit / "Settings.swift").read_text()
parser = (kit / "ArgParser.swift").read_text()
install = (kit / "Install.swift").read_text()
start = install.index("            if keepBackups, toInstall.remote?.vendorInstallerApp == nil,")
stop = install.index("            // Cancelled during the copy", start)
(sources / "ProtectionCLI.swift").write_text("""
import Foundation
import DuoUpdaterCore
enum ProtectionCLI {
""" + parser[parser.index("public struct UsageError:"):parser.index("public func die(")]
    + settings[settings.index("public struct Settings:"):] + """
    private static func loadPreferences(_ domain: String) async throws -> Settings {
        guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("Missing CLI defaults") }
        return await Settings.load(defaults: defaults, githubTokenOverride: "fixture",
                                           keychain: { _ in nil }, store: { _, _ in })
    }

    @MainActor
    static func prepare(_ toInstall: UpdateResult, domain: String,
                        inspect: (InstallStage?) throws -> Void) async throws -> InstallAttemptOutcome {
        let settings = try await loadPreferences(domain)
        let keepBackups = settings.keepBackups
        let route = InstallCoordinator.route(for: toInstall, requiresInstaller: false)
        let stages = InstallStageTracker(.checking)
        let journal: InstallJournal.Recording? = nil
        let json = true
        var applied = false
""" + install[start:stop] + """
        try inspect(stages.stage)
        applied = true
        return .installed
    }
}
""")

# Only the store child sees a synthetic OS. Keep both gate resolution and
# install policy intact, and intercept only the final LaunchServices call.
host = sources.parents[1] / "DuoUpdaterCore/Sources/DuoUpdaterCore/Support/HostOS.swift"
if not sources.parents[1].name.startswith(".manual-guidance."):
    raise ValueError("Expected a private acceptance export")
replace(host.resolve(), "public static func numericVersion() -> String {", """
    public static func numericVersion() -> String {
        if CommandLine.arguments.dropFirst().first == "store" { return "27.4.1" }
""")
replace("RowActionViews.swift", "if let url { NSWorkspace.shared.open(url) }",
        "if let url { StoreLaunchLog.urls.append(url) }")
replace("Settings/GeneralSettingsPage.swift", "private var routingCard:", "var routingCard:")
# RowStateGallery also builds this file without AppListModel.
with (sources / "RowActionViews.swift").open("a") as stream:
    stream.write("\n@MainActor enum StoreLaunchLog { static var urls: [URL] = [] }\n")

# Use the normal install gate, bundle scanner, UpdateChecker and process list.
# Keep the per-row recheck offline and outside credentials and Toolbox.
replace("WorkbenchWindowView.swift", "private struct DetailHeader:", "struct DetailHeader:")
replace(model, """        let toolbox = await Task.detached(priority: .userInitiated) { Self.toolboxInventory() }.value
        let resolved = await githubTokenForRecheck()
        let githubToken = resolved.token""",
        """        let toolbox = ToolboxInventory(managedPaths: [])
        let resolved = GitHubTokenForRecheck(token: nil, generation: 0)""")
replace(model, "        let sources = await makeSources(token: githubToken)",
        "        let sources: [any UpdateSource] = [NestedFeed()]")
