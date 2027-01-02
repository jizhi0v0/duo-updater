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
# Let a single preview hold the return animation early enough to re-enter
# even when a VM delivers the first display tick late. Keep the display link,
# production interpolation, layout and event handling intact.
replace("AppFilterTags.swift", "private var start: CFTimeInterval = 0",
        "var probeElapsedLimit: CFTimeInterval?\n    private var start: CFTimeInterval = 0")
replace("AppFilterTags.swift", "CACurrentMediaTime() - start",
        "min(CACurrentMediaTime() - start, probeElapsedLimit ?? .infinity)")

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
with (sources / "CLIToolsModel.swift").open("a") as file:
    file.write("""
extension CLIToolsModel {
    func supplyToolGroup() {
        let path = DuoStateDirectory.base.appendingPathComponent("fx").path
        sightings = [CLIToolSighting(kind: .fx, path: path, version: "1")]
        statuses = [CLIToolStatus(kind: .fx, path: path, installedVersion: "1", latestVersion: "2",
                                  channel: nil, state: .updateAvailable, oneClick: nil, withheld: nil,
                                  note: nil, detail: .fx(FxInstall(path: path, version: "1")))]
        checked = true
    }
}
""")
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
# Replay both production recovery branches, recording the notification
# body instead of delivering a system notification.
cancel = source[source.index("        defer {", request):source.index("        if defersToSelfUpdater(result)", request)]
success = source[source.index("                if let name = outcome.appNotRestored {", request):
                 source.index("                recordEffectiveHost(result, finalHost: outcome.finalHost)", request)]
notify = "UpdateNotifier.agentsNotRestarted(app: result.app.name, body: note, rowID: id)"
if cancel.count(notify) != 1 or success.count(notify) != 1:
    raise ValueError("Missing input method recovery notification")
cancel = cancel.replace(notify, "capture(note)")
success = success.replace(notify, "capture(note)")
begin = source.index("        let backupRoute = InstallCoordinator.route(", source.index("    private func performInstall("))
end = source.index("        // Cancelled during the copy", begin)
# Detect even a transient attempt, before either copy can be settled or removed.
preparation = source[begin:end]
stage = "stages.enter(.backingUp)"
if preparation.count(stage) != 2:
    raise ValueError("Expected both backup branches")
preparation = preparation.replace(stage, "try beforeBackup()\n                " + stage)
# Inject only the copy result. Let backupCurrent publish its real warning
# before the install decision clears it. No transfers from a synthetic copy.
replace(model, "route: InstallCoordinator.Route, transferNow: Bool = true",
        """route: InstallCoordinator.Route, transferNow: Bool = true,
        fixtureOutcome: InstallCoordinator.BackupOutcome? = nil""")
replace(model, "let outcome = await InstallCoordinator.backUp(result.app, route: route)",
        """let outcome: InstallCoordinator.BackupOutcome
        if let fixtureOutcome {
            outcome = fixtureOutcome
        } else {
            outcome = await InstallCoordinator.backUp(result.app, route: route)
        }""")
backup = "let backup = await backupCurrent(result, route: backupRoute)"
if preparation.count(backup) != 1:
    raise ValueError("Missing backup observation point")
preparation = preparation.replace(backup, """let backup = await backupCurrent(
                    result, route: backupRoute, transferNow: imeFixture == nil, fixtureOutcome: imeFixture?.outcome)
                afterBackup(installNotes[id])""")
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

    func publishRecoveryFixture(_ result: UpdateResult, request inputMethodRequest: InputMethodHandoff.Request?,
                                outcome: InstallCoordinator.Outcome, capture: (String) -> Void) {
        let id = result.id
        let applied = outcome.applied
        var needsManualRecovery = false
""" + cancel + """
        guard applied else { return }
""" + success + """
        _ = needsManualRecovery
    }

    func prepareProtectionFixture(_ result: UpdateResult, once backUpOnce: Bool,
                                  imeFixture: (request: InputMethodHandoff.Request,
                                               outcome: InstallCoordinator.BackupOutcome)? = nil,
                                  beforeBackup: () throws -> Void = {},
                                  afterBackup: (String?) -> Void = { _ in },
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
start = install.index("            var incompleteInputMethodBackup = false")
stop = install.index("            // Cancelled during the copy", start)
# Exercise the same section of Install.apply up to the coordinator call.
# Only the backup result and console/JSON sinks are synthetic.
end = install.index("            do {\n                let installOutcome = try await InstallJournal.recording(journal) {\n                    try await coordinator.perform(", stop)
attempt = install[start:end]
copy = "await InstallCoordinator.backUp(toInstall.app, route: route)"
if attempt.count(copy) != 1:
    raise ValueError("Missing CLI copy boundary")
attempt = attempt.replace(copy, "fixtureBackup()")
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

    enum Result { case cancelled, failed }
    struct Tally {
        var results: [Result] = []
        mutating func record(_ result: Result) { results.append(result) }
    }

    @MainActor
    static func checkCLI(_ toInstall: UpdateResult, domain: String,
                         backup: InstallCoordinator.BackupOutcome, expectBackup: Bool, proceed: Bool) async throws {
        let settings = try await loadPreferences(domain)
        let keepBackups = settings.keepBackups
        let route = InstallCoordinator.route(for: toInstall, requiresInstaller: false)
        let name = toInstall.app.name
        let stages = InstallStageTracker(.checking)
        let journal: InstallJournal.Recording? = nil
        let json = true
        var tally = Tally()
        var emitted: [Result] = []
        var copied = false
        var reachedInstall = false
        func fixtureBackup() -> InstallCoordinator.BackupOutcome { copied = true; return backup }
        func emitSkipped(name: String, route: InstallCoordinator.Route, reason: String, outcome: Result, json: Bool) {
            if json && reason.contains("fully backed up") { emitted.append(outcome) }
        }
        func emitCancelled(_ app: InstalledApp, route: InstallCoordinator.Route, at: InstallStage, json: Bool) {
            emitted.append(.cancelled)
        }
        for _ in 0..<1 {
            let applied = false
""" + attempt + """
            reachedInstall = true
        }
        let expected: [Result] = proceed ? [] : [.failed]
        try require(copied == expectBackup && reachedInstall == proceed
                    && tally.results == expected && emitted == expected, "Wrong CLI backup decision or failure row")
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

# Take the CLI decision itself, with the isolated Settings loader above.
# No console entry point, inventory scan, approval prompt or install.
classification = install[install.index("    enum Decision {"):
                         install.index("    // MARK: - Re-checking before an install actually starts")]
with (sources / "ProtectionCLI.swift").open("a") as stream:
    stream.write("""
extension ProtectionCLI {
""" + classification + install[install.index("    static func recheckOne("):install.index("    /// The machine state `classify`")] + """
    static func checkSogou(_ row: UpdateResult, domain: String) async throws {
        var settings = try await loadPreferences(domain)
        settings.updateSettings.vendorInstallPolicy = .alwaysOverwrite
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        guard case .refuse(let reason, nil) = classify(row, settings: settings, environment: env),
              reason.contains("official Sogou Input for Mac installer") else {
            throw Failure("CLI did not refuse the cached Sogou offer with manual guidance")
        }
    }
}
""")

# Capture only the terminal output of backups verify. The private Core
# binds the history store before calling this check.
backups = (kit / "Backups.swift").read_text()
verify = backups[backups.index("        let outcomes = await BackupStore.verify(deep: deep)"):
                 backups.index("        if json {", backups.index("    static func verify(deep:"))]
text = backups[backups.index("    static func detail(_ result: BackupStore.VerifyOutcome.Result)"):
               backups.index("    // MARK: - Probe")]
with (sources / "ProtectionCLI.swift").open("a") as stream:
    stream.write("""
extension ProtectionCLI {
    static func checkHistory() async -> Bool {
        let deep = false
        var lines: [String] = []
""" + verify + """
        emitVerifyText(outcomes, bundleOnly: bundleOnly) { lines.append($0) }
        return outcomes.count == 1 && bundleOnly == [outcomes[0].key]
            && lines.first?.contains("Renamed") == true && lines.first?.contains("[bundle only]") == true
            && lines.last?.contains("does not guarantee that a backup can be restored") == true
    }
""" + text.replace("bundleOnly: Set<String> = []", "bundleOnly: Set<String>, print: (String) -> Void") + """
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
replace("Settings/GeneralSettingsPage.swift", "private var scheduleCard:", "var scheduleCard:")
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
        "        let sources: [any UpdateSource] = Self.uuSource.map { [$0] } ?? [NestedFeed()]")

# Keep perform, swap, preExchangeCheck, Request.quit/restore and the actual
# signature verifier. Feed only OS observations, a local zip and a private
# filesystem destination. Never substitute the vendor's ID in a signed file.
install = (host.parent.parent / "Install").resolve()
transition = install / "InputMethodTransition.swift"
policy = install / "InputMethodHandoff.swift"
vendor = install / "VendorInstaller.swift"
replace(transition, "private let original: NSRunningApplication?", "private let original: ProbeApplication?")
replace(transition, "NSRunningApplication(processIdentifier: observed[0])",
        "ProbeApplication(observed[0], app: result.app)")
replace(transition, "OpenConfirmationHold.isHeld([original])",
        """OpenConfirmationHold.isHeld([original], read: { @Sendable _ in
                    .init(finishedLaunching: true, windows: 0, quarantinePending: false)
                }, settle: { @Sendable in })""")
replace(transition, "NestedAppGuard.liveProcesses(includeUninspectable: true)", "ProbeOS.snapshot()")
replace(transition, "AppRestarter.runningInstances(of: app)", "ProbeOS.instances(of: app)")
replace(transition, "await AppRestarter.launchApp(app.path, activates: false)",
        "ProbeOS.launch(app.path, activates: false)")
for path in ["result.app.path", "app.path"]:
    replace(transition, f"verifyCodeSignatureCapturingCdhash(appAt: {path})",
            f"verifyCodeSignatureCapturingCdhash(appAt: ProbeOS.signatureRead({path}))")
replace(policy, "SignatureVerifier.infoPlist(of: app.path)", "ProbeOS.info(of: app.path)")
replace(policy, "SignatureVerifier.infoPlist(of: root)", "ProbeOS.info(of: root)")
# Project only the inert backup's identity. Check its real signature and sealed resources.
replace(policy, "SignatureVerifier.infoPlist(of: staged)", "ProbeOS.info(of: staged)")
replace(policy, "SignatureVerifier.teamIdentifier(at: staged)", "ProbeOS.team(at: staged)")
# Map only the designated fixture installation. Alternate restore targets
# must still reach the production system-path comparison unchanged.
replace(policy, "return path.path == location && NestedAppGuard.resolvedPath(location) == location",
        """let candidate = path.path == ProbeOS.installed.path ? ProbeOS.logicalPath : path.path
        return candidate == location && NestedAppGuard.resolvedPath(location) == location""")
# Only redirect the filesystem query. Path facts still use the logical
# input-method path for rotation and for the administrator-required set.
replace(install / "InPlaceSwap.swift", """        if usesContentsRotation(target: target) {
            return !fm.isWritableFile(atPath: target.path)
        }""", """        if usesContentsRotation(target: target) {
            return !fm.isWritableFile(atPath: ProbeOS.permissionPath(target))
        }""")
replace(install / "AutomaticInstall.swift", "NestedAppGuard.liveProcesses(includeUninspectable: true, diagnostic: capture)",
        "ProbeOS.snapshot()")
replace(install / "InstallCoordinator.swift", "NestedAppGuard.liveProcesses(includeUninspectable: handoff || stoppedOnly)",
        "(result.app.path.path == ProbeOS.logicalPath ? ProbeOS.snapshot() : NestedAppGuard.liveProcesses(includeUninspectable: handoff || stoppedOnly))")
live_check = "await recheckMany([result], installOffer: result).first"
replace(model, "let confirmed = " + live_check, """let confirmed: UpdateResult?
        if let input = Self.qianwenRecheck { confirmed = input } else { confirmed = """ + live_check + " }")
# Observe the production decision and published row before querying a helper.
anchor = "        if requiresInstaller(result), result.remote?.vendorInstallerApp == nil {"
replace(model, anchor, """        if Self.uuSource != nil {
            NestedProbe.handoffs.append(result)
            installing[id] = nil
            return .notInstalled
        }
""" + anchor)

# Supply HTTP responses and an inert installer only in this exported target.
# Keep the release parser, fallback loop, payload gates and fingerprint checks.
replace(install.parent / "Sources/VendorProbeSource.swift",
        "return URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)",
        "config.protocolClasses = [UUFixture.self]\n        return URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)")
replace(install / "PackageInstaller.swift", "let downloader = Downloader(destinationDir: workDir) { fraction in",
        "let downloader = Downloader(destinationDir: workDir, configuration: UUFixture.downloadConfig) { fraction in")
replace(install / "InstallCoordinator.swift", "UURemotePackageCache().preferredPackage(",
        "UURemotePackageCache(cache: UUFixture.cache).preferredPackage(")
replace(install / "InstallCoordinator.swift", "private let packages = PackageInstaller()",
        "private let packages = UUFixture.installer()")
replace(model, """            && NetworkMonitor.shared.hasObservedPath
            && NetworkMonitor.shared.path.allowsDiscretionaryTraffic && !Task.isCancelled""",
        """            && !Task.isCancelled""")
replace(policy, "SignatureVerifier.teamIdentifier(at: app.path)", "ProbeOS.team(at: app.path)")
replace(vendor, "InputMethodHandoff.checkPayload(SignatureVerifier.infoPlist(of: newApp)",
        "InputMethodHandoff.checkPayload(ProbeOS.info(of: newApp)")
replace(vendor, "        // Bytes this app's OWN updater has already fetched for exactly this release.",
        """        if result.app.path.path == ProbeOS.logicalPath {
            return try ProbeOS.download(downloadURL)
        }
        // Bytes this app's OWN updater has already fetched for exactly this release.""")
replace(vendor, "let installed = result.app.path", "let installed = ProbeOS.physical(result.app.path)")
replace(vendor, "installedApp: result.app.path,\n            trust: trust",
        "installedApp: ProbeOS.physical(result.app.path),\n            trust: trust")
replace(vendor, "let installedApp = result.app.path, finalTrust = trust",
        "let installedApp = ProbeOS.physical(result.app.path), finalTrust = trust")
replace(vendor, "let target = result.app.path", "let target = try ProbeOS.destination(result.app.path)")
replace(install / "DiskSpaceGuard.swift", "let path = app.path", "let path = ProbeOS.physical(app.path)")
replace(install / "NestedAppGuard.swift", "launchAgents: launchAgents(inBundle: path)",
        "launchAgents: launchAgents(inBundle: ProbeOS.physical(URL(fileURLWithPath: path)).path)")

# Expose list outputs with initial view state, keeping production filtering intact.
menu = "MenuContentView.swift"
source = (sources / menu).read_text()
# The layout probe mounts the whole popover. Keep its real controls and
# scroll views, without launching a scan or requesting permissions.
start = source.index("            NSApp.activate(ignoringOtherApps: true)")
end = source.index("            model.offerFullDiskAccessIfNeeded()", start)
replace(menu, source[start:end] + "            model.offerFullDiskAccessIfNeeded()",
        "            FilterScrollProbe.reveal = showFailedRows")
replace(menu, "            guard let id = target else { return }", """
            guard let id = target else { return }
            FilterScrollProbe.requests.append(id)""")
# Record real row construction, including prefetched rows that AX omits.
replace(menu, "        let note = installError == nil ? secondaryNote : nil", """
        let _ = FilterScrollProbe.builtRows?.insert(result.id)
        let note = installError == nil ? secondaryNote : nil""")
# Inspect the real picker after its first commit, before fitting the list.
feedback = "            pickerSelection = filters\n            CATransaction.flush()"
replace("DuoUpdaterApp.swift", feedback, feedback + "\n            FilterScrollProbe.pickerDidFlush?()")
selection = "        menu?.fitSelection(filters)\n        appFilters = filters"
replace("AppFilters.swift", selection, selection + "\n        FilterScrollProbe.didSelect?()")
# Observe the chosen app without opening another window.
opening = """    private func openInWorkbench() {
        model.requestedWorkbenchAppID = result.id"""
replace(menu, opening, opening + "\n        if FilterScrollProbe.builtRows != nil { return }")
# Preserve target selection and stop at the network boundary.
replace(model, """        let updated = await recheckMany(targets)
        for result in updated { replaceRow(result) }
        // A no-op, by rule:""", r"""        if FilterScrollProbe.retried != nil {
            FilterScrollProbe.retried = targets.map(\.id)
            if FilterScrollProbe.holdRetry {
                await withCheckedContinuation { FilterScrollProbe.resumeRetry = $0 }
            }
            return
        }
        let updated = await recheckMany(targets)
        for result in updated { replaceRow(result) }
        // A no-op, by rule:""")
with (sources / "AppFilters.swift").open("a") as stream:
    stream.write("""
extension AppFilterButton {
    var optionsForTest: some View { AppFilterOptions(model: model, candidates: candidates) }
}
""")
with (sources / "MenuContentView.swift").open("a") as stream:
    stream.write("""
@MainActor enum FilterScrollProbe {
    static var builtRows: Set<String>?
    static var pickerDidFlush: (() -> Void)?
    static var didSelect: (() -> Void)?
    static var retried: [String]?
    static var holdRetry = false
    static var resumeRetry: CheckedContinuation<Void, Never>?
    static var requests: [String] = []
    static var reveal: (() -> Void)?
}

extension MenuContentView {
    var filterControls: some View { searchControls }
    var filterIDs: [String] { visible.apps.map { $0.id } }
    var candidateIDs: [String] { filterMatches.apps.map { $0.id } }
    var headerForTest: some View { header }
    var failureDetailsForTest: some View { failureDetails }
    var toolControls: some View {
        var view = self
        view._toolsPageOpen = State(initialValue: true)
        return view.searchControls
    }

    func observedApps(all: Bool, query: String = "") -> [String] {
        var view = self
        view._showAll = State(initialValue: all)
        let original = model.appSearchText
        defer { model.appSearchText = original }
        model.appSearchText = query
        return view.visible.apps.map { $0.id }
    }
}
""")
# Mount the window's sidebar with its own selection and focus state, without
# starting a real refresh or loading release notes in the detail pane.
replace("WorkbenchWindowView.swift", "    var body: some View {\n        let lists = sidebarLists", """
    var body: some View {
        sidebar(sidebarLists, remotePackages: [])
            .onChange(of: selection) { SidebarProbe.selection = selection }
    }

    private var fullWindow: some View {
        let lists = sidebarLists""")
with (sources / "WorkbenchWindowView.swift").open("a") as stream:
    stream.write("""
@MainActor enum SidebarProbe { static var selection: String? }

extension WorkbenchWindowView {
    var filterControls: some View { searchControls(sidebarLists) }
    var filterIDs: [String] { selectableIDs(.apps, sidebarLists) }
    var candidateIDs: [String] { sidebarLists.filterCandidates.map { $0.id } }
    func openRequestedApp() { applyRequestedApp() }

    func observedApps(query: String = "") -> [String] {
        let original = model.appSearchText
        defer { model.appSearchText = original }
        model.appSearchText = query
        return sidebarLists.filteredApps.map { $0.id }
    }

    var observedRollbacks: Set<String> {
        Set(sidebarLists.rollbackable.map { $0.id })
    }

    func observedDetail(_ id: String) -> String? {
        var view = self
        view._detailSelection = State(initialValue: id)
        return view.selected?.id
    }
}
""")
# Use the CLI preference writer without its inventory scan or console output.
visibility = (kit / "Visibility.swift").read_text()
(sources / "VisibilityCLI.swift").write_text(
    visibility[:visibility.index("    public static func run(")]
    + visibility[visibility.index("    enum Outcome"):visibility.index("    // MARK: - Output")]
    + "}\n"
)

# Mount each row's real menu contents in the probe window. This keeps the
# production view builders and closures but avoids system-wide menu tracking.
replace("MenuContentView.swift", "private func makeRowMenu()", "func makeRowMenu()")
replace("MenuContentView.swift", "private var rowMenu: some View", "var rowMenu: some View")
replace("WorkbenchWindowView.swift", "private struct WorkbenchAppRow:", "struct WorkbenchAppRow:")
replace("WorkbenchWindowView.swift", "        .contextMenu {", "        .observedMenu {")
with (sources / "WorkbenchWindowView.swift").open("a") as stream:
    stream.write("""
private extension View {
    @ViewBuilder
    func observedMenu<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if IgnoreActionProbe.showMenu { VStack { content() } }
        else { self.contextMenu(menuItems: content) }
    }
}
""")
replace(prefs, "private func reloadVisibilityLists()", "func reloadVisibilityLists()")

# Construct only the backup index metadata. No real backup or restore is run.
with (install / "BackupStore.swift").open("a") as stream:
    stream.write("""
extension BackupStore {
    public static func earlierBackup(for app: InstalledApp) -> Backup {
        Backup(key: app.id, version: "0.9", buildVersion: "0", bundlePath: app.path,
               store: outboxStore, savedAt: Date(), fromPackageInstall: false,
               fromAppStore: false, omittedFiles: [], manifest: nil)
    }
}
""")

# Wait for AX delivery even when the production action correctly declines.
replace(model, "    func ignoreAndHide(_ result: UpdateResult) {", """
    func ignoreAndHide(_ result: UpdateResult) {
        defer { IgnoreActionProbe.targets.append(result.id) }
""")

# Project the test certificate and bundle identity just as for forward updates.
# The store, staging, exchange, cancellation and data handling are production code.
restore = install / "InputMethodRestore.swift"
replace(restore, "SignatureVerifier.infoPlist(of: staged)", "ProbeOS.info(of: staged)")
replace(restore, "SignatureVerifier.infoPlist(of: target)", "ProbeOS.info(of: target)")
replace(restore, "SignatureVerifier.infoPlist(of: app.path)", "ProbeOS.info(of: app.path)")
# Only the staged backup has the projected vendor team. Requestless repair
# must see the real signer of an executable arriving inside the live copy.
replace(restore, "SignatureVerifier.teamIdentifier(at: staged)", "ProbeOS.team(at: staged)")
replace(restore, "installed.path.path == target.path", "ProbeOS.physical(installed.path).path == target.path")
replace(install / "InPlaceSwap.swift", "private static func sweepInterruptedSwaps(in directory:",
        "static func sweepInterruptedSwaps(in directory:")
replace(restore, "NestedAppGuard.liveProcesses(includeUninspectable: true)", "ProbeOS.snapshot(at: app.path)")
replace(model, "restoring: result, observed: AppRestarter.runningInstances(of: result.app).map(\\.processIdentifier)",
        "restoring: result, observed: InputMethodHandoff.restoreInstances(result.app)")

# Keep the full rollback call and outcome handling. Redirect only the filesystem
# target, scan input and OS notifications for the synthetic input method.
replace(install / "BackupStore.swift", """    ) async throws -> RestoreOutcome {
        let stored = purpose""", """    ) async throws -> RestoreOutcome {
        let target = try ProbeOS.destination(target)
        let stored = purpose""")
source = (sources / model).read_text()
begin = source.index("    func rollback(_ result: UpdateResult,")
end = source.index("    // MARK: - Batch update", begin)
body = source[begin:end]
isolated = body.replace("await recheck(result)", "await recheck(result, scanned: InputMethodHandoff.restoreReadback(result))")
isolated = isolated.replace(notify, "RestoreNotifications.messages.append((id, note))")
isolated = isolated.replace("UpdateNotifier.readyToRestart(app: updated.app.name, version: restored, appID: updated.app.bundleID)",
                            'RestoreNotifications.messages.append((id, "restart"))')
replace(model, body, isolated)

data_backup = install / "InputMethodDataBackup.swift"
replace(data_backup, "NestedAppGuard.liveProcesses(includeUninspectable: true)", "ProbeOS.snapshot(at: app)")
replace(install / "BackupStore.swift", 'bundleID: SignatureVerifier.infoPlist(of: staged)["CFBundleIdentifier"] as? String)',
        'bundleID: ProbeOS.info(of: staged)["CFBundleIdentifier"] as? String)')

# Supply OS observations only. Run the actual eligibility, readiness, broadcast,
# download, deadline and service-turnover decisions in SogouNativeUpdate.
sg = install / "SogouNativeUpdate.swift"
replace(sg, 'let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/SogouInput.app")',
        'let local = SogouLab.folder.appendingPathComponent("duplicate.app")')
replace(sg, 'CLIToolProcesses.realpath(file.path)', 'SogouLab.resolve(file.path)')
replace(sg, 'SignatureVerifier.infoPlist(of: bundle)', 'SogouLab.plist')
replace(sg, 'SignatureVerifier.infoPlist(of: Self.bundle)', 'SogouLab.plist')
replace(sg, 'SecRequirementCreateWithString(rule as CFString', 'SecRequirementCreateWithString(SogouLab.rule(rule) as CFString')
replace(sg, 'SecStaticCodeCreateWithPath(url as CFURL', 'SecStaticCodeCreateWithPath(SogouLab.physical(url) as CFURL')
replace(sg, 'NestedAppGuard.liveProcesses()', 'SogouLab.processes')
replace(sg, 'CLIToolProcesses.mappedFile(of: pid, path: path)', 'SogouLab.mapped(pid)')
replace(sg, 'CLIToolProcesses.fileID(path)', 'SogouLab.fileID')
replace(sg, '_ = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)',
        'SogouLab.launch(bundle, activates: configuration.activates)')
replace(sg, 'DistributedNotificationCenter.default().postNotificationName(', 'SogouLab.postNotificationName(')
replace(sg, 'FileManager.default.homeDirectoryForCurrentUser\n            .appendingPathComponent("Library/Application Support/Sogou/InputMethod")',
        'SogouLab.folder')
replace(sg, 'CLIToolProcesses.fileID(Self.bundle.path + "/Contents" + target)',
        'SogouLab.staging(Self.bundle.path + "/Contents" + target)')
replace(sg, 'FileManager.default.contentsOfDirectory(atPath: folder.path)',
        'SogouLab.downloadNames(atPath: folder.path)')
# Interpose every signal, including any nonzero request. The isolated export
# must never terminate a real app through AppKit or Apple events either.
import re
src = (sources / sg).read_text()
if re.search(r"\b(?:terminate|forceTerminate|NSAppleScript|NSAppleEventDescriptor|Process)\b", src):
    raise ValueError("Unexpected process-control path in native handoff")
replace(sg, src, re.sub(r"\b(?:Darwin\.)?kill\s*\(", "SogouLab.signal(", src))
replace(sg, 'private static func bytes(', 'static func bytes(')
replace(sg, 'let deadline = ContinuousClock.now + .seconds(600)', 'let deadline = SogouLab.origin + .seconds(600)')
replace(sg, 'while ContinuousClock.now < deadline', 'while SogouLab.now < deadline')
replace(sg, 'return ContinuousClock.now < deadline', 'return SogouLab.now < deadline')
replace(sg, 'try await Task.sleep(for: .milliseconds(350))', 'try await Task.sleep(for: .milliseconds(40))')
replace(sg, 'try await Task.sleep(for: .milliseconds(250))', 'try await Task.sleep(for: .milliseconds(25))')
replace(sg, 'let session = URLSession(configuration: .ephemeral)',
        'if let length = SogouLab.head(request) { return length }\n        let session = URLSession(configuration: .ephemeral)')
# Leave refreshRow, recheck and publication intact. Only supply the checker
# response for this probe instead of reading the host inventory or network.
replace(model, '        let ids = Set(targets.map(\\.id))\n        guard !ids.isEmpty else { return [] }',
        '        if let answer = SogouLab.checked(targets) { return answer }\n'
        '        let ids = Set(targets.map(\\.id))\n        guard !ids.isEmpty else { return [] }')
