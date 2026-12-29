// Appended to RemoteLinuxWorkbench.swift in the exported acceptance build.
import AppKit
import enum DuoKit.ObservationCommand

private extension RemoteLinuxWorkbenchModel {
    func checkHistory(_ device: Device) async {
        await refreshInventory(device)
    }

    func discardResults(_ device: Device) {
        results[device.id] = nil
        rebuildPackages()
    }

    func backgroundCheck(_ device: Device) async {
        refresh(device, operations: [.check], manual: false)
        await tasks[device.id]?.task.value
    }

    func startManualCheck(_ device: Device) {
        refresh(device, operations: [.list, .check], manual: true)
    }

    func waitForSavedCheck(_ device: Device) async {
        await tasks[device.id]?.task.value
    }

    /// Keep the withdrawn copy out of the visible list during publication.
    /// Both hosts also have a successful, independently decoded APT result.
    func prepareFilteredHosts(_ samples: ObservationSamples) {
        devices = [.init(host: "first.invalid", identityPath: nil, backgroundEnabled: false),
                   .init(host: "second.invalid", identityPath: nil, backgroundEnabled: false)]
        for (device, inventory) in zip(devices, [samples.complete, samples.otherRelease]) {
            var state = DeviceState()
            state.prepare([samples.source, samples.aptSource], operations: [.list, .check], includeFingerprints: true)
            state.sources[samples.source.id]?.receive(.list, round: 1, outcome: .success(inventory))
            state.sources[samples.aptSource.id]?.receive(.check, round: 1, outcome: .success(samples.apt))
            state.finish()
            results[device.id] = state
        }
        hostFilter = devices[1].id
    }

    func accept(_ result: Result<LinuxPackageSnapshot, any Error>, source: LinuxPackageSource, round: Int) throws {
        if devices.isEmpty {
            devices = [.init(host: "example.invalid", identityPath: nil, backgroundEnabled: false)]
        }
        guard let device = devices.first else { throw RemoteLinuxError.invalidDestination }
        var state = results[device.id] ?? DeviceState()
        state.prepare([source], operations: [.list, .check], includeFingerprints: true)
        state.sources[source.id]?.receive(.list, round: round, outcome: result)
        state.finish()
        results[device.id] = state
        rebuildPackages()
    }
}

private extension RemoteGroupWarnings {
    func currentReason() -> String? {
        model.states(in: group).first.flatMap { incompleteMessage($0.1) }
    }
}

private struct MaintenanceScreen: View {
    let model: RemoteLinuxWorkbenchModel
    let selected: RemoteLinuxWorkbenchModel.Package
    @State private var collapsed = Set<String>()
    @State private var selection: String?
    @FocusState private var focus: WorkbenchWindowView.SidebarTab?

    var body: some View {
        HStack(spacing: 0) {
            RemoteLinuxSidebar(model: model, packages: model.visiblePackages, searchText: "", collapsed: $collapsed,
                               selection: $selection, focus: $focus, addingHost: .constant(false))
                .frame(width: 310)
            Divider()
            RemoteLinuxDetail(model: model, package: model.visiblePackages.first { $0.id == selected.id },
                              addHost: {}, manageHosts: {})
        }
        .frame(width: 1010, height: 610)
    }
}

private struct ObservationScreen: View {
    let model: RemoteLinuxWorkbenchModel
    let device: RemoteLinuxWorkbenchModel.Device
    let source: LinuxPackageSource
    var showCopies = false

    var body: some View {
        let state = model.results[device.id]
        let snapshot = state?.sources[source.id]?.snapshots[.list]
        let linked = model.visiblePackages.first { (snapshot?.linkCounts(for: $0.row)?.hardLinks ?? 0) > 0 }
        VStack(alignment: .leading, spacing: 10) {
            RemoteQueryStatus(state: state)
            RemoteGroupWarnings(model: model, group: source.group)
            RemoteHostsSettingsPage(model: model).observationStatus(device)
            if showCopies {
                ForEach(model.visiblePackages) { package in
                    RemotePackageSidebarRow(package: package, showsHost: model.multiHostGroups.contains(source.group))
                }
            } else if let linked {
                RemoteLinuxDetail(model: model, package: linked, addHost: {}, manageHosts: {})
            }
            Spacer()
        }
        .padding()
    }
}

/// Provide the OS selection at the modal boundary. Both file URLs go through
/// the shipping form, file checks, history store and rendered rows.
@MainActor
enum ObservationSelection {
    static var next: URL?

    static func selectedURL(in panel: NSOpenPanel) -> URL? {
        defer { next = nil }
        guard panel.canChooseFiles, !panel.canChooseDirectories, !panel.resolvesAliases,
              panel.showsHiddenFiles, !panel.allowsMultipleSelection else { return nil }
        return next
    }
}

@main @MainActor
private enum ObservationAcceptance {
    private enum Failure: Error { case state(Int), rendering(Int) }
    private static func require(_ ok: Bool, _ line: Int = #line) throws {
        guard ok else { throw Failure.state(line) }
    }

    static func main() {
        // Accessibility actions can stop the run loop used by async main.
        // Keep AppKit in charge until the last sheet has actually closed.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run()
                exit(EXIT_SUCCESS)
            } catch {
                if let failure = error as? Failure { print("Observation check failed: \(failure)") }
                exit(EXIT_FAILURE)
            }
        }
        app.run()
        exit(EXIT_FAILURE)
    }

    private static func run() async throws {
        try require(Bundle.main.bundleIdentifier == "local.duoupdater.acceptance.cli-observations")
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
            try await exercise(in: root)
        } catch {
            try FileManager.default.removeItem(at: root)
            throw error
        }
        try FileManager.default.removeItem(at: root)
        try require(!FileManager.default.fileExists(atPath: root.path))
    }

    private static func exercise(in root: URL) async throws {
        try require(setenv("DUO_STATE_DIR", root.path, 1) == 0)
        let model = RemoteLinuxWorkbenchModel()
        try require(model.devices.isEmpty)
        let previous = UserDefaults.standard.data(forKey: "remoteLinuxDevices")
        defer { UserDefaults.standard.set(previous, forKey: "remoteLinuxDevices") }
        let samples = try await ObservationSamples.run(model.manifest.get())
        try await ObservationCommand.verify(model.manifest.get())
        try await HistorySamples.verify(root: root, manifest: model.manifest.get())
        try await AssociationSamples.verify(root: root, manifest: model.manifest.get())
        try display(model, samples: samples)
        try await exerciseSupersession(model)
        try await exerciseManagedEntries(model)
        try await exerciseHistory(model)
        try await exerciseEditedHost(model, samples: samples)
        try await exerciseReadOnlyRemoval(model, samples: samples, root: root)
        try await exerciseCatalog(root: root, manifest: model.manifest.get(), samples: samples)
        UserDefaults.standard.removeObject(forKey: "remoteLinuxDevices")
        try await maintenance()
    }

    private static func maintenance() async throws {
        for source in ["apt", "dnf5"] {
            let model = RemoteLinuxWorkbenchModel()
            let replay = try MaintenanceReplay(model.manifest.get(), source: source)
            try await MaintenanceReplay.withHost(replay) {
                let host = RemoteLinuxWorkbenchModel.Device(host: "maintenance.invalid", identityPath: nil, backgroundEnabled: false)
                try model.store(host)
                await model.waitForSavedCheck(host)
                let other = RemoteLinuxWorkbenchModel.Device(host: "other.maintenance.invalid", identityPath: nil, backgroundEnabled: false)
                try model.store(other)
                await model.waitForSavedCheck(other)
                let original = await replay.actions
                let managedReads = await replay.cachedReads
                try require(managedReads.count == 4 && managedReads.allSatisfy { $0 == (source == "apt") })
                let otherConnections = await replay.otherConnections
                try require(original.isEmpty && model.hostFilter == nil && model.scopedPackages.count == 8 && otherConnections > 0)
                guard let selected = model.scopedPackages.first(where: { $0.device == host && $0.row.name == "duo-replace" }),
                      let change = LinuxPackageChange(selected.row) else { throw Failure.state(#line) }
                let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1010, height: 610),
                                      styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.contentView = NSHostingView(rootView: MaintenanceScreen(model: model, selected: selected))
                window.center()
                window.makeKeyAndOrderFront(nil)
                try await expectUI(["duo-replace"], press: String(localized: "Package maintenance"))
                try await expectUI([host.host, "SHA256:maintenance", String(localized: "Preview")])
                guard let operation = model.maintenance else { throw Failure.state(#line) }
                try require(operation.device == host && operation.source == source && operation.scope == .upgrade &&
                            operation.selection == [change] && operation.targets(model) == [change])
                operation.scope = .refresh
                try await expectUI([host.host, String(localized: "Preview")], press: String(localized: "Preview"),
                                   untilGone: String(localized: "Preview"))
                try await expectUI([String(localized: "Confirm and run")])
                guard let plan = operation.plan, let repo = plan.repositories.first else { throw Failure.state(#line) }
                try require(plan.targets.isEmpty && plan.changes.isEmpty && plan.account == "observer")
                try await expectUI([repo, "SHA256:maintenance", String(localized: "Confirm and run")])
                try await expectUI([repo], press: String(localized: "Back"), untilGone: String(localized: "Confirm and run"))
                let cancelled = await replay.actions
                try require(cancelled == ["preview"])
                for mode in [MaintenanceReplay.Session.rekeyed, .anotherAccount, .legacy] {
                    await operation.run(.preview, model: model)
                    let previewed = await replay.actions
                    try require(operation.plan != nil && previewed.last == "preview")
                    await replay.simulate(mode)
                    await operation.run(.confirm, model: model)
                    let refused = await replay.actions
                    let failure: LinuxMaintenanceError = mode == .legacy ? .unsupported : .changed
                    try require(operation.pending == nil && operation.result == nil && refused == previewed &&
                                operation.error == PackageMaintenance.describe(failure))
                    await replay.simulate(.verified)
                }
                try await verifyRefresh(model, operation, replay)
                await operation.run(.preview, model: model)
                guard let refresh = operation.plan else { throw Failure.state(#line) }
                await replay.loseResponse()
                await operation.run(.confirm, model: model)
                try require(operation.pending == refresh.id && operation.result == nil && operation.error != nil)
                await operation.run(.verify, model: model)
                let verified = await replay.actions
                try require(verified.suffix(2) == ["execute", "status"] && operation.pending == nil &&
                            operation.result?.plan == refresh && operation.result?.result == .success)
                let afterRefresh = await replay.otherConnections
                try require(afterRefresh == otherConnections)
                operation.scope = .upgrade
                for (name, outcome) in [("duo-replace", LinuxMaintenanceRecord.Result.success), ("duo-broken", .partial)] {
                    guard let item = operation.candidates(model).first(where: { $0.name == name })
                    else { throw Failure.state(#line) }
                    operation.selection = [item]
                    await operation.run(.preview, model: model)
                    guard let single = operation.plan, single.targets == [item] else { throw Failure.state(#line) }
                    if outcome == .success {
                        try require(single.changes.contains { $0.name == "duo-obsolete" && $0.target.isEmpty })
                        try await expectUI(["duo-obsolete:" + item.arch, String(localized: "Remove"),
                                            String(localized: "Confirm and run")])
                    }
                    await operation.run(.confirm, model: model)
                    try require(operation.pending == nil && operation.result?.plan == single && operation.result?.result == outcome)
                    if outcome == .partial {
                        try await expectUI([String(localized: "Operation failed or partially completed")],
                                           excluding: [String(localized: "Operation completed")])
                    }
                    operation.back()
                }
                operation.selection = Set(operation.candidates(model))
                try require(operation.selection.count == 2)
                await operation.run(.preview, model: model)
                guard let batch = operation.plan, batch.changes.count == 3 else { throw Failure.state(#line) }
                try await expectUI(["duo-shared:" + batch.targets[0].arch, String(localized: "Confirm and run")])
                let count = await replay.actions.count
                // A manual refresh waits behind connection inspection. Try
                // the confirmation while the host's query is outstanding.
                try require(model.beginInspection(host))
                model.startManualCheck(host)
                try require(model.isRunning(host))
                try await expectUI([String(localized: "Wait for the host check or reopen this window.")])
                await operation.run(.confirm, model: model)
                model.endInspection(host)
                await model.waitForSavedCheck(host)
                let blocked = await replay.actions.count
                try require(blocked == count && operation.plan == batch && operation.targets(model) == batch.targets)
                await replay.disconnect()
                try await expectUI(["duo-shared:" + batch.targets[0].arch], press: String(localized: "Confirm and run"),
                                   untilGone: String(localized: "Confirm and run"))
                try await expectUI([batch.id, String(localized: "Pending verification")])
                try require(operation.pending == batch.id && operation.result == nil)
                let afterUpgrades = await replay.otherConnections
                try require(afterUpgrades == otherConnections)
                try await expectUI([batch.id], press: String(localized: "Close"), untilGone: batch.id)
                window.orderOut(nil)
                let reopened = RemoteLinuxWorkbenchModel()
                guard let saved = reopened.devices.first(where: { $0.id == host.id }) else { throw Failure.state(#line) }
                // Reconnect with a different identity file, but the same
                // authenticated host and account. Keep the pending reference.
                let edited = RemoteLinuxWorkbenchModel.Device(id: saved.id, host: saved.host,
                                                              identityPath: "/fixture/replacement", backgroundEnabled: false)
                try reopened.store(edited)
                await reopened.waitForSavedCheck(edited)
                guard let rotated = reopened.devices.first(where: { $0.id == host.id }),
                      rotated.historyRoute != saved.historyRoute else { throw Failure.state(#line) }
                reopened.openMaintenance(rotated, source: source, package: reopened.scopedPackages.first)
                guard let next = reopened.maintenance else { throw Failure.state(#line) }
                next.scope = .upgrade
                try require(next.pending == batch.id)
                window.contentView = NSHostingView(rootView: PackageMaintenanceSheet(model: reopened, operation: next))
                window.makeKeyAndOrderFront(nil)
                let readsBeforePending = await replay.reads
                try await expectUI([batch.id], press: String(localized: "Verify result"))
                try await expectUI([batch.id, String(localized: "Pending verification"), String(localized: "Confirmed plan")],
                                   excluding: [String(localized: "Confirm and run"), String(localized: "Operation completed")])
                let pendingReads = await replay.reads
                try require(next.pending == batch.id && next.result?.result == .pending && readsBeforePending == pendingReads)
                try await expectUI([batch.id], press: String(localized: "Verify result"),
                                   untilGone: String(localized: "Pending verification"))
                try await expectUI([String(localized: "Operation completed"), batch.id])
                let actions = await replay.actions
                try require(actions.suffix(3) == ["execute", "status", "status"] && next.pending == nil &&
                            next.result?.plan == batch && reopened.scopedPackages.isEmpty)
                next.back()
                await next.run(.history, model: reopened)
                try require(next.history?.first?.id == batch.id && next.history?.first?.result == .success)
                try await verifyFreshProfile(source, replay, batch, window)
            }
        }
        print("CASE package-maintenance-preflight")
        print("CASE package-maintenance-queued-inventory")
        print("CASE package-maintenance-cache-bypass")
        print("CASE package-maintenance-credential-edit")
        print("CASE package-maintenance-fresh-profile")
        print("CASE package-maintenance-held-only")
        print("CASE package-maintenance-detail")
        print("CASE package-maintenance-preview")
        print("CASE package-maintenance-unknown-exit")
        print("CASE package-maintenance-all-hosts")
        print("CASE package-maintenance-pending")
        print("CASE package-maintenance-refusal")
        print("CASE package-maintenance-refresh")
        print("CASE package-maintenance-recheck")
        print("CASE package-maintenance-during-refresh")
        print("CASE package-maintenance-single")
        print("CASE package-maintenance-partial")
        print("CASE package-maintenance-batch")
        print("CASE package-maintenance-recovery")
    }

    private static func verifyRefresh(_ model: RemoteLinuxWorkbenchModel, _ operation: PackageMaintenance,
                                      _ replay: MaintenanceReplay) async throws {
        let host = operation.device
        let source = operation.source
        await operation.run(.preview, model: model)
        guard let unsubmitted = operation.plan else { throw Failure.state(#line) }
        let actionsBeforeFailure = await replay.actions
        await replay.simulate(.offline)
        await operation.run(.confirm, model: model)
        await replay.simulate(.verified)
        let actionsAfterFailure = await replay.actions
        try require(operation.pending == nil && operation.plan == nil && operation.error != nil &&
                    actionsBeforeFailure == actionsAfterFailure)
        operation.back()
        try require(operation.pending == nil)
        try await expectUI([String(localized: "Preview")], excluding: [unsubmitted.id])

        // Hold the actual SSH preview while requesting a full inventory.
        // The request must run when inspection ends, even if the source did
        // not require a follow-up query of its own.
        let firstReads = await replay.reads
        await replay.holdNextPreview()
        let preview = Task { await operation.run(.preview, model: model) }
        let deadline = Date().addingTimeInterval(10)
        while !(await replay.previewPaused) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let paused = await replay.previewPaused
        guard paused && operation.busy else {
            await replay.resumePreview()
            throw Failure.state(#line)
        }
        let release = Task { @MainActor in await replay.resumePreview() }
        await model.checkHistory(host)
        await release.value
        await preview.value
        let reads = await replay.reads
        let cached = await replay.cachedReads
        try require(reads.count == firstReads.count + 2 && Set(reads.suffix(2)) == ["list", "check"] &&
                    cached.suffix(2).allSatisfy { $0 == (source == "apt") } && operation.plan != nil)

        guard let before = model.results[host.id]?.sources[source]?.snapshots[.check] else { throw Failure.state(#line) }
        let candidates = before.packages.compactMap(LinuxPackageChange.init)
        try require(candidates.count == 4)
        await replay.failCheck(true)
        await operation.run(.confirm, model: model)
        let failure = RemoteLinuxError.invalidResponse.localizedDescription
        guard let after = model.results[host.id]?.sources[source]?.snapshots[.check] else { throw Failure.state(#line) }
        try require(operation.result?.result == .success && operation.recheck == failure)
        try require(after.receivedAt == before.receivedAt && after.packages.compactMap(LinuxPackageChange.init) == candidates)
        try await expectUI([String(localized: "Operation completed"), String(localized: "Package check"), failure],
                           excluding: [String(localized: "Check complete")])
        await replay.failCheck(false)
        operation.back()
        await operation.run(.preview, model: model)
        await operation.run(.confirm, model: model)
        let rechecks = await replay.reads
        let cacheFlags = await replay.cachedReads
        try require(rechecks.suffix(4) == ["list", "check", "list", "check"] && !cacheFlags.suffix(4).contains(true))
        try require(operation.result?.result == .success && operation.recheck?.isEmpty == (source == "dnf5"))
        let expected = source == "apt" ? String(localized: "No package indexes available") : String(localized: "Check complete")
        try await expectUI([String(localized: "Operation completed"), String(localized: "Package check"), expected],
                           excluding: [failure])
        operation.back()
    }

    private static func verifyFreshProfile(_ source: String, _ replay: MaintenanceReplay,
                                           _ batch: LinuxMaintenancePlan, _ window: NSWindow) async throws {
        // Start with no configured devices or pending references. Only the
        // host can supply the original ID to the new profile.
        UserDefaults.standard.removeObject(forKey: "remoteLinuxDevices")
        defer { UserDefaults.standard.removeObject(forKey: "remoteLinuxDevices") }
        let fresh = RemoteLinuxWorkbenchModel()
        try require(fresh.devices.isEmpty)
        let device = RemoteLinuxWorkbenchModel.Device(host: "maintenance.invalid", identityPath: nil, backgroundEnabled: false)
        try fresh.store(device)
        await fresh.waitForSavedCheck(device)
        fresh.openMaintenance(device, source: source)
        guard let query = fresh.maintenance else { throw Failure.state(#line) }
        query.scope = .upgrade
        try require(query.pending == nil && query.plan == nil && query.history == nil)
        window.contentView = NSHostingView(rootView: PackageMaintenanceSheet(model: fresh, operation: query))
        let actions = await replay.actions
        try await expectUI([String(localized: "Operation history")], press: String(localized: "Operation history"))
        try await expectUI([String(localized: "Operation completed"), String(localized: "Back")])
        let requests = await replay.actions
        try require(requests == actions + ["history"] && query.history?.first?.plan == batch)
        if source == "apt" {
            query.back()
            await replay.withHeldPackages()
            await fresh.checkHistory(device)
            try require(!fresh.scopedPackages.isEmpty && fresh.scopedPackages.allSatisfy(\.held))
            try require(query.candidates(fresh).isEmpty && query.targets(fresh) == nil)
            try await expectUI([String(localized: "No eligible updates")],
                               excluding: [String(localized: "Update results unavailable")])
        }
    }

    private static func exerciseCatalog(root: URL, manifest: LinuxCLIManifest, samples: ObservationSamples) async throws {
        let domain = "local.duoupdater.acceptance.catalog." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else { throw Failure.state(#line) }
        defer { defaults.removePersistentDomain(forName: domain) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 650, height: 650), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let label = String(localized: "Automatically download the latest CLI fingerprint catalog")
        let unavailable = String(localized: "Downloads are unavailable in this build. Offline identification still works.")
        let privacy = String(localized: "Downloads the complete signed catalog for Mac and Linux. The server sees your IP address, but no files, names or scan results. Turning this off keeps verified data on this Mac.")
        @discardableResult func show(_ prefs: Preferences) -> AppListModel {
            let model = AppListModel(prefs: prefs)
            window.contentView = NSHostingView(rootView: GeneralSettingsPage(prefs: prefs, model: model)
                .defaultAppStorage(defaults).frame(width: 650, height: 650))
            window.center()
            window.makeKeyAndOrderFront(nil)
            return model
        }
        func toggle(enabled: Bool, checked: Bool) throws -> AXUIElement {
            var active: CFTypeRef?
            var value: CFTypeRef?
            guard let box = control(kAXCheckBoxRole, title: label),
                  AXUIElementCopyAttributeValue(box, kAXEnabledAttribute as CFString, &active) == .success,
                  active as? Bool == enabled,
                  AXUIElementCopyAttributeValue(box, kAXValueAttribute as CFString, &value) == .success,
                  (value as? NSNumber)?.boolValue == checked else { throw Failure.rendering(#line) }
            return box
        }
        let disabled = Preferences(defaults: defaults)
        try require(!disabled.automaticCLICatalog && !disabled.catalogUpdates.available)
        let hits = SettingsSearch.settings(matching: label, prefs: disabled)
        try require(hits.contains { $0.anchor == .cliCatalog && $0.anchor.section == .general && $0.title == label })
        show(disabled)
        try await expectUI([label, unavailable], excluding: [privacy])
        _ = try toggle(enabled: false, checked: false)
        try require(!CatalogSamples.installed && CatalogSamples.transfers == 0)
        print("CASE offline-settings-and-search")

        let updates = try CatalogSamples.adapter(manifest)
        let prefs = Preferences(defaults: defaults, catalogUpdates: updates)
        show(prefs)
        try await expectUI([label, privacy], excluding: [unavailable])
        try require(!prefs.automaticCLICatalog && CatalogSamples.transfers == 0)
        let enable = try toggle(enabled: true, checked: false)
        try require(AXUIElementPerformAction(enable, kAXPressAction as CFString) == .success)
        for _ in 0..<100 {
            if CatalogSamples.installed { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try require(prefs.automaticCLICatalog && CatalogSamples.transfers == 1 && CatalogSamples.installed)
        // New process, same preference and verified cache, no recent attempt.
        let nextLaunch = try CatalogSamples.adapter(manifest)
        let reopened = Preferences(defaults: defaults, catalogUpdates: nextLaunch)
        try require(reopened.automaticCLICatalog)
        let apps = show(reopened)
        try await expectUI([label, privacy])
        try require(CatalogSamples.transfers == 1)
        await apps.appsLane.handle(.manual)
        await nextLaunch.settleCatalogTransfer()
        try require(apps.observationRefreshes == 1 && CatalogSamples.transfers == 2)
        await apps.appsLane.handle(.manual)
        await nextLaunch.settleCatalogTransfer()
        try require(apps.observationRefreshes == 2 && CatalogSamples.transfers == 2)
        let disable = try toggle(enabled: true, checked: true)
        try require(AXUIElementPerformAction(disable, kAXPressAction as CFString) == .success)
        try await expectUI([privacy])
        _ = try toggle(enabled: true, checked: false)
        let optedOut = try CatalogSamples.adapter(manifest)
        let saved = Preferences(defaults: defaults, catalogUpdates: optedOut)
        try require(!reopened.automaticCLICatalog && !saved.automaticCLICatalog)
        try require(CatalogSamples.installed && CatalogSamples.transfers == 2)
        print("CASE opt-in-reopen-and-disable")
        let disabledApps = AppListModel(prefs: saved)
        await disabledApps.appsLane.handle(.manual)
        await optedOut.settleCatalogTransfer()
        try require(disabledApps.observationRefreshes == 1 && CatalogSamples.transfers == 2 && CatalogSamples.installed)
        print("CASE ordinary-app-refresh-respects-catalog-preference")
        guard let digest = samples.complete.packages.first?.fingerprint?.sha256 else { throw Failure.state(#line) }
        let (withdrawal, conflict, revoked) = try await CatalogSamples.verify(root: root, manifest: manifest,
                                                                            updates: nextLaunch, withdrawing: digest)
        let disagreement = String(localized: "Product identities disagree.")
        let untrusted = String(localized: "The earlier fingerprint can’t be verified.")
        window.contentView = NSHostingView(rootView: CLIHistoryView.observationRow(conflict).frame(width: 560))
        // CLIHistoryRow combines its children into one accessibility label on
        // some systems. Check the full wording even when it shares a label.
        try rendered(window, containing: [disagreement],
                     excluding: [untrusted, "1.2.3", "0.0.12", String(localized: "Contents or signature changed")])
        print("CASE conflict-blocks-provider-and-reread")
        window.contentView = NSHostingView(rootView: CLIHistoryView.observationRow(revoked).frame(width: 560))
        try rendered(window, containing: [untrusted, "Codex"],
                     excluding: [disagreement, "1.2.3", String(localized: "Contents or signature changed")])
        print("CASE exact-match-precedence-and-withdrawal")
        let model = RemoteLinuxWorkbenchModel(catalogUpdates: withdrawal)
        try model.accept(.success(samples.complete), source: samples.source, round: 1)
        guard let device = model.devices.first else { throw Failure.state(#line) }
        window.contentView = NSHostingView(rootView: ObservationScreen(model: model, device: device, source: samples.source))
        let warning = String(localized: "A release fingerprint was withdrawn. Refresh to check again.")
        try rendered(window, including: ["Graff"], excluding: [warning])
        try require(model.visiblePackages.count == 2)
        let filtered = RemoteLinuxWorkbenchModel(catalogUpdates: withdrawal)
        filtered.prepareFilteredHosts(samples)
        let hidden = filtered.devices[0]
        let other = filtered.devices[1]
        guard let kept = samples.otherRelease.packages.first?.fingerprint?.sha256, kept != digest,
              let aptBytes = samples.apt.wireOutput else { throw Failure.state(#line) }
        try require(filtered.scopedDevices == [other] && filtered.visiblePackages.compactMap { $0.row.fingerprint?.sha256 } == [kept])
        try require(filtered.results[hidden.id]?.sources[samples.source.id]?.snapshots[.list]?.packages.count == 2)
        let launches = LinuxTrace.sshAttempts
        try require(launches > 0)
        await withdrawal.refreshIfDue(enabled: true)?.value
        try require(withdrawal.revokedFingerprints == [digest])
        try require(model.visiblePackages.isEmpty && !model.isRunning(device))
        try rendered(window, including: [warning], excluding: ["Graff"])
        try require(LinuxTrace.sshAttempts == launches)
        // Inspect storage before changing the filter can rebuild the list.
        let cleared = filtered.results[hidden.id]?.sources[samples.source.id]
        try require(cleared?.snapshots[.list] == nil && cleared?.errors[.list] == warning)
        try require(filtered.results[other.id]?.sources[samples.source.id]?.snapshots[.list]?.packages.first?.fingerprint?.sha256 == kept)
        for host in [hidden, other] {
            let apt = filtered.results[host.id]?.sources[samples.aptSource.id]
            try require(apt?.snapshots[.check]?.wireOutput == aptBytes && apt?.errors[.check] == nil)
        }
        filtered.hostFilter = nil
        try require(filtered.visiblePackages.compactMap { $0.row.fingerprint?.sha256 } == [kept])
        print("CASE withdrawal-preserves-unaffected-host-and-apt")
        // The SSH reply can be decoded just before publication and reach
        // the main actor only after the new catalog has taken effect.
        try model.accept(.success(samples.complete), source: samples.source, round: 2)
        let result = model.results[device.id]?.sources[samples.source.id]
        try require(model.visiblePackages.isEmpty && result?.snapshots[.list] == nil && result?.errors[.list] == warning)
        try rendered(window, including: [warning], excluding: ["Graff"])
        print("CASE withdrawn-live-and-delayed-inventory")
        try await Task.sleep(for: .milliseconds(300))
        try require(!model.isRunning(device) && !filtered.isRunning(hidden) && !filtered.isRunning(other)
                    && LinuxTrace.sshAttempts == launches)
        print("CASE withdrawal-makes-no-ssh-attempt")
    }

    private static func display(_ model: RemoteLinuxWorkbenchModel, samples: ObservationSamples) throws {
        let source = samples.source
        try model.accept(.success(samples.complete), source: source, round: 1)
        let device = model.devices[0]
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 550), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "CLI observations"
        window.contentView = NSHostingView(rootView: ObservationScreen(model: model, device: device, source: source,
                                                                      showCopies: true))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let rows = model.visiblePackages.map(\.row)
        guard rows.count == 2,
              let linked = rows.first(where: { samples.complete.linkCounts(for: $0)?.hardLinks == 1 }),
              let copy = rows.first(where: { samples.complete.linkCounts(for: $0)?.hardLinks == 0 }),
              linked.entryID != copy.entryID, linked.fingerprint != nil, linked.fingerprint == copy.fingerprint
        else { throw Failure.state(#line) }
        try rendered(window, including: ["Graff", "aarch64 #1", "aarch64 #2"])
        // Filter each ordinal independently. The linked object and its plain
        // copy must keep their own visible labels when the other row goes away.
        for (label, row, other) in [("#1", linked, "#2"), ("#2", copy, "#1")] {
            model.searchText = label
            try require(model.visiblePackages.map(\.row.id) == [row.id])
            try rendered(window, including: ["Graff", "aarch64 " + label], excluding: ["aarch64 " + other])
        }
        model.searchText = ""
        try rendered(window, including: ["aarch64 #1", "aarch64 #2"])
        print("CASE workbench-independent-copy-labels")

        window.contentView = NSHostingView(rootView: ObservationScreen(model: model, device: device, source: source))
        let hard = String(localized: "Additional hard links")
        let links = String(localized: "Symbolic links")
        let warning = String(localized: "Check Incomplete")
        let attention = String(localized: "Hosts needing attention: \(1)")
        let limit = String(localized: "The CLI scan reached its file or size limit.")
        let unavailable = String(localized: "The CLI folder is unavailable.")
        let summary = RemoteGroupWarnings(model: model, group: source.group)
        try require(model.visiblePackages.count == 2 && summary.currentReason() == nil)
        try rendered(window, including: [hard, links, 1.formatted(), 2.formatted(), "Graff"],
                     excluding: [limit, warning, attention], rows: [hard: 1.formatted(), links: 2.formatted()])
        print("CASE links-in-details")

        try model.accept(.success(samples.partial), source: source, round: 2)
        try require(model.visiblePackages.count == 2 && summary.currentReason() == limit)
        try rendered(window, including: [hard, links, limit, warning, attention],
                     rows: [hard: 1.formatted(), links: 2.formatted()])
        try model.accept(.success(samples.complete), source: source, round: 3)
        try rendered(window, including: [hard, links], excluding: [limit, warning, attention])
        print("CASE partial-host-warning")

        try model.accept(.failure(samples.failure), source: source, round: 4)
        try require(model.visiblePackages.isEmpty && model.scopedPackages.isEmpty
                    && model.results[device.id]?.sources[source.id]?.snapshots[.list] == nil)
        try rendered(window, including: [unavailable], excluding: [hard, links, limit, "Graff"])
        print("CASE failed-refresh-clears-inventory")

        try model.accept(.success(samples.absent), source: source, round: 5)
        try require(model.visiblePackages.isEmpty && model.results[device.id]?.failed == false
                    && summary.currentReason() == nil)
        let counts = String(localized: "\(0) matched · \(0) unmatched")
        try rendered(window, containing: [counts], excluding: [unavailable, warning, attention, "Graff"])
        print("CASE optional-folder-clears-host-warning")
    }

    private static func exerciseSupersession(_ model: RemoteLinuxWorkbenchModel) async throws {
        let device = model.devices[0]
        let target = device.historyTarget
        let resets: [(HistoryReplay.State, HistoryReplay.Reset)] = [
            (.found, .connecting(target)), (.found, .responding(target)), (.legacy, .responding(target))
        ]
        for (state, reset) in resets {
            try await HistoryReplay.withHost(.found, manifest: model.manifest.get()) {
                await model.checkHistory(device)
            }
            try require(model.visiblePackages.count == 1)
            try await HistoryReplay.withHost(state, manifest: model.manifest.get(), reset: reset) {
                await model.checkHistory(device)
            }
            let history = await LocalIdentityStore.shared.history(for: target)
            try require(history.items.isEmpty && history.lastScan == nil && !history.readOnly)
            let result = model.results[device.id]?.sources["fingerprints"]
            try require(model.visiblePackages.isEmpty && result?.snapshots[.list] == nil
                        && result?.errors[.list] != nil)
        }
        print("CASE superseded-inventory-not-presented")

        for inventory in [false, true] {
            defer { model.discardResults(device) }
            try await HistoryReplay.withHost(.found, manifest: model.manifest.get()) {
                await model.checkHistory(device)
            }
            try require(model.visiblePackages.count == 1)
            try await HistoryReplay.withHost(.packageChecks, manifest: model.manifest.get(), reset: .connecting(target)) {
                if inventory { await model.checkHistory(device) }
                else { await model.backgroundCheck(device) }
            }
            let history = await LocalIdentityStore.shared.history(for: target)
            try require(history.items.isEmpty && history.lastScan == nil)
            for (id, name) in [("apt", "duo-independent"), ("dnf5", "vim-minimal")] {
                let packages = model.results[device.id]?.sources[id]
                try require(packages?.snapshots[.check]?.packages.first?.name == name
                            && packages?.errors.isEmpty == true)
            }
            if inventory {
                let result = model.results[device.id]?.sources["fingerprints"]
                try require(result?.snapshots[.list] == nil && result?.errors[.list] != nil)
            }
        }
        print("CASE reset-preserves-package-checks")
    }

    private static func exerciseManagedEntries(_ model: RemoteLinuxWorkbenchModel) async throws {
        let device = model.devices[0]
        let target = device.historyTarget
        let store = LocalIdentityStore.shared
        func scan(_ step: HistoryReplay.Inventory, visible: Int, coverage: CLIHistory.Scan) async throws -> CLIHistory {
            try await HistoryReplay.withHost(.inventory(step), manifest: model.manifest.get()) {
                await model.checkHistory(device)
            }
            // Read back the saved device document independently of the live list.
            let saved = await store.history(for: target)
            guard let snapshot = model.results[device.id]?.sources["fingerprints"]?.snapshots[.list],
                  let report = snapshot.observationCoverage else { throw Failure.state(#line) }
            try require(report.state == (coverage == .partial ? .partial : .complete)
                        && report.reasons == (coverage == .partial ? [.unavailable] : []))
            try require(saved.lastScan == coverage && !saved.readOnly && model.visiblePackages.count == visible)
            let confirmed = saved.items.filter(\.confirmed)
            let links = snapshot.packages.compactMap { snapshot.linkCounts(for: $0) }
            try require(confirmed.count == visible && saved.items.allSatisfy { $0.product == .graff }
                        && links.count == visible
                        && links.map(\.hardLinks).sorted() == confirmed.map(\.hardLinks).sorted()
                        && links.map(\.symlinks).sorted() == confirmed.map(\.launchers).sorted())
            return saved
        }
        try await store.reset(target)
        let full = try await scan(.full, visible: 1, coverage: .complete)
        guard let first = full.items.first else { throw Failure.state(#line) }
        try require(full.items.count == 1 && first.entries == 4096 && first.launchers == 4095)
        let moved = try await scan(.moved, visible: 1, coverage: .partial)
        try require(moved.items.first?.id == first.id && moved.items.first?.entries == 1)
        let added = try await scan(.addedLauncher, visible: 1, coverage: .partial)
        try require(added.items.first?.id == first.id && added.items.first?.entries == 2
                    && added.items.first?.launchers == 1 && added.items.first?.missingSince == nil)
        let reconciled = try await scan(.reconciled, visible: 1, coverage: .complete)
        try require(reconciled.items.first?.id == first.id && reconciled.items.first?.entries == 1)
        // This call must send exactly the two deferred tokens and the new location.
        let linked = try await scan(.copies, visible: 2, coverage: .complete)
        guard let original = linked.items.first(where: { $0.id == first.id }),
              let copy = linked.items.first(where: { $0.id != first.id }) else { throw Failure.state(#line) }
        try require(linked.items.count == 2 && original.entries == 3 && original.launchers == 1
                    && original.hardLinks == 1 && original.change == .links && copy.entries == 1
                    && first.version != nil && original.version == first.version && copy.version == first.version)
        print("CASE bounded-managed-recheck-pages")

        let partial = try await scan(.partial, visible: 1, coverage: .partial)
        guard let current = partial.items.first(where: \.confirmed),
              let unseen = partial.items.first(where: { $0.id == copy.id }) else { throw Failure.state(#line) }
        try require(partial.items.count == 2 && current.id == first.id && current.entries == 2
                    && current.hardLinks == 1 && current.launchers == 0 && !unseen.confirmed
                    && unseen.lastSeen == copy.lastSeen && partial.items.allSatisfy { $0.missingSince == nil })
        let replaced = try await scan(.replacement, visible: 1, coverage: .complete)
        guard let winner = replaced.items.first(where: \.confirmed),
              let since = replaced.items.first(where: { $0.id == first.id })?.missingSince else { throw Failure.state(#line) }
        try require(replaced.items.count == 2 && winner.id == copy.id && winner.change == .replaced
                    && winner.entries == 1 && winner.missingSince == nil)
        let stable = try await scan(.stable, visible: 1, coverage: .complete)
        try require(stable.items.count == 2 && stable.items.first { $0.confirmed }?.id == copy.id
                    && stable.items.first { $0.confirmed }?.change == .replaced
                    && stable.items.first { $0.id == first.id }?.missingSince == since)
        try await store.reset(target)
        print("CASE managed-linked-copies-and-replacement")
    }

    private static func exerciseHistory(_ model: RemoteLinuxWorkbenchModel) async throws {
        let device = model.devices[0]
        let target = CLIHistoryTarget.remote(device.id)
        let store = LocalIdentityStore.shared
        func refresh(_ state: HistoryReplay.State) async throws -> CLIHistory {
            try await HistoryReplay.withHost(state, manifest: model.manifest.get()) {
                await model.checkHistory(device)
            }
            return await store.history(for: target)
        }
        let found = try await refresh(.found)
        guard let first = found.items.first, first.confirmed, first.product == .graff else { throw Failure.state(#line) }
        try require(model.visiblePackages.count == 1 && found.lastScan == .complete)
        let legacy = try await refresh(.legacy)
        try require(model.visiblePackages.isEmpty && legacy.lastScan == .legacy && legacy.items.first?.id == first.id
                    && legacy.items.first?.missingSince == nil && legacy.items.first?.confirmed == false)
        _ = try await refresh(.found)
        try require(model.visiblePackages.count == 1)
        let offline = try await refresh(.offline)
        try require(model.visiblePackages.isEmpty && offline.lastScan == .failed && offline.items.first?.id == first.id
                    && offline.items.first?.confirmed == false && offline.items.first?.missingSince == nil)
        print("CASE managed-history-on-legacy-and-failure")

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 570, height: 490), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        func present() {
            window.contentView = NSHostingView(rootView: CLIHistoryView(
                target: target, title: device.title, security: model.results[device.id]?.cli?.security))
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        defer { window.close() }
        present()
        try await expectUI([String(localized: "Check Incomplete"), "Graff", String(first.id.uuidString.prefix(8))])
        let missing = try await refresh(.missing)
        try require(model.visiblePackages.isEmpty && missing.items.first?.life == .missing)
        guard let since = missing.items.first?.missingSince else { throw Failure.state(#line) }
        try await expectUI([String(localized: "Not seen since \(since.formatted(date: .abbreviated, time: .shortened))")],
                           excluding: [String(localized: "Check Incomplete")])
        let restored = try await refresh(.found)
        guard let replacement = restored.items.first(where: \.confirmed) else { throw Failure.state(#line) }
        try require(replacement.id != first.id && model.visiblePackages.count == 1)
        try await expectUI([String(localized: "Earlier copy"), String(replacement.id.uuidString.prefix(8))])
        print("CASE history-during-refresh-and-reinstall")

        window.contentView = NSHostingView(rootView: RemoteHostForm(model: model, device: device))
        let open = String(localized: "CLI History…")
        let associate = String(localized: "Associate File…")
        let select = String(localized: "Choose a product")
        let confirm = String(localized: "Associate")
        try await expectUI([String(localized: "Edit Host")], press: open)
        try await expectUI(["Graff"], press: associate)
        try await expectUI([select, String(localized: "Enter one file name in ~/.local/bin on this host. The name won’t be saved.")])
        try await fillName("/private-command/")
        try await chooseProduct()
        let error = String(localized: "Enter a file name without a folder path.")
        try await expectUI(["Codex"], press: confirm)
        try await expectUI([error, "/private-command/"])
        try await fillName("private-command")
        let bound = String(localized: "User association · Version unknown")
        let remove = String(localized: "Remove Association")
        try await HistoryReplay.withHost(.choose, manifest: model.manifest.get()) {
            try await expectUI(["Codex", "private-command"], excluding: [error], press: confirm)
            try await expectUI([bound, remove], excluding: ["private-command"])
        }
        let selected = try await refresh(.bound)
        guard let manual = selected.items.first(where: { $0.association == .codex }) else { throw Failure.state(#line) }
        try require(selected.associationCount == 1 && manual.version == nil && !manual.associationPaused && !manual.confirmed)
        try require(model.visiblePackages.count == 1 && model.visiblePackages.first?.row.name == "Graff")
        try await expectUI([String(manual.id.uuidString.prefix(8)), bound, "Graff"])
        print("CASE choose-remote-file-without-authority")
        let edited = try await refresh(.edited)
        try require(edited.items.first { $0.id == manual.id }?.associationPaused == true)
        let paused = String(localized: "Association paused. Select the file again to confirm.")
        try await expectUI([paused], excluding: [bound], press: String(localized: "Remove All Associations…"))
        let noticeAll = String(localized: "Remove all associations?")
        try await expectUI([noticeAll], press: String(localized: "Cancel"), untilGone: noticeAll)
        try await expectUI([paused], press: remove)
        try await expectUI(["Graff"], excluding: [paused, remove, "Codex"], press: String(localized: "Done"), untilGone: associate)
        let automatic = await store.history(for: target)
        try require(automatic.associationCount == 0 && automatic.items.count == 2 && model.visiblePackages.count == 1)
        print("CASE remove-paused-association")
        try await HistoryReplay.withHost(.rekeyed, manifest: model.manifest.get()) {
            try await expectUI([open], press: String(localized: "Test Connection"))
            for _ in 0..<100 {
                if model.results[device.id]?.cli?.security?.fingerprint == "SHA256:second" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            try require(model.results[device.id]?.cli?.security?.fingerprint == "SHA256:second")
        }
        let rotated = await store.history(for: target)
        try require(rotated.items.isEmpty && rotated.pausedCount == 2 && rotated.migration != nil)
        try require(model.visiblePackages.isEmpty)
        try await expectUI([String(localized: "Edit Host")], press: open)
        let empty = String(localized: "No observations yet")
        try await expectUI([empty], excluding: ["Graff"], press: String(localized: "Move History…"))
        try await expectUI(["SHA256:second"], press: String(localized: "Move History"), untilGone: "SHA256:second")
        try await expectUI(["Graff", String(replacement.id.uuidString.prefix(8))], excluding: [empty])
        let moved = await store.history(for: target)
        try require(moved.pausedCount == 0 && moved.items.count == 2 && !moved.items.contains(where: \.confirmed))
        print("CASE verified-key-migration")

        let reset = String(localized: "Reset History…")
        try await expectUI(["Graff"], press: reset)
        let confirmation = String(localized: "Reset CLI history?")
        try await expectUI([confirmation], press: String(localized: "Cancel"), untilGone: confirmation)
        try await expectUI(["Graff"], excluding: [confirmation], press: reset)
        let kept = await store.history(for: target)
        try require(kept.items.count == 2)
        try await expectUI([confirmation], press: String(localized: "Reset History"), untilGone: confirmation)
        try await expectUI([empty], excluding: ["Graff"])
        let cleared = await store.history(for: target)
        try require(cleared.items.isEmpty && cleared.pausedCount == 0 && cleared.lastSuccess == nil)
        let latest = try await refresh(.found)
        try require(latest.items.count == 1)
        try await expectUI(["Graff"], press: String(localized: "Done"), untilGone: reset)
        try await expectUI([open], excluding: [reset], press: String(localized: "Remove Host…"))
        let notice = String(localized: "The saved connection and its CLI history will be removed from this Mac.")
        try await expectUI([notice], press: String(localized: "Remove Host"), untilGone: notice)
        for _ in 0..<100 {
            if model.devices.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let forgotten = await store.history(for: target)
        try require(model.devices.isEmpty && model.visiblePackages.isEmpty && forgotten.items.isEmpty && forgotten.pausedCount == 0)
        print("CASE reset-cancel-confirm-and-forget")

        let domain = "local.duoupdater.acceptance.folders." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else { throw Failure.state(#line) }
        defer { defaults.removePersistentDomain(forName: domain) }
        let prefs = Preferences(defaults: defaults)
        window.contentView = NSHostingView(rootView: FoldersSettingsPage(prefs: prefs, model: AppListModel(prefs: prefs))
            .frame(width: 640, height: 640))
        try await expectUI([String(localized: "Add Folder…")], press: open)
        try await expectUI([empty, String(localized: "This Mac"), reset], excluding: [device.title, "Graff"])
        try await expectUI([empty], press: associate)
        let local = String(localized: "Choose an executable directly inside a scan folder.")
        try await expectUI([local, String(localized: "Choose File…"), select], excluding: ["~/.local/bin"],
                           press: String(localized: "Cancel"), untilGone: local)
        try require(await store.history(for: .local).items.isEmpty)
        try await expectUI([empty], press: String(localized: "Done"), untilGone: reset)
        try await expectUI([open], excluding: [reset])
        print("CASE folders-opens-local-history")
        try await exercisePickedFile()
    }

    private static func exercisePickedFile() async throws {
        let root = DuoStateDirectory.base
        let folder = root.appending(path: "chosen-bin", directoryHint: .isDirectory)
        let inside = folder.appending(path: "inside-command")
        let outside = root.appending(path: "outside-command")
        let bytes = Data("#!/bin/sh\ntouch \"$DUO_STATE_DIR/unexpected-execution\"\n".utf8)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for url in [inside, outside] {
            try bytes.write(to: url, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        // This bundle has its own defaults domain. Registration never writes the grant.
        UserDefaults.standard.register(defaults: ["CustomScanPaths": [folder.path]])
        try require(UserDefaults.standard.stringArray(forKey: "CustomScanPaths") == [folder.path])
        let store = LocalIdentityStore.shared
        let open = String(localized: "CLI History…")
        let empty = String(localized: "No observations yet")
        let associate = String(localized: "Associate File…")
        let local = String(localized: "Choose an executable directly inside a scan folder.")
        let picker = String(localized: "Choose File…")
        let confirm = String(localized: "Associate")
        let refused = String(localized: "Couldn’t verify this executable in the scan folder.")
        let bound = String(localized: "User association · Version unknown")
        let remove = String(localized: "Remove Association")
        let done = String(localized: "Done")

        try await expectUI([open], press: open)
        try await expectUI([empty, String(localized: "This Mac")], press: associate)
        ObservationSelection.next = outside
        try await expectUI([local, String(localized: "Choose a product")], press: picker)
        try await expectUI([outside.lastPathComponent])
        try await chooseProduct()
        try await expectUI([outside.lastPathComponent, "Codex"], press: confirm)
        try await expectUI([refused, outside.lastPathComponent, "Codex"])
        try require(await store.history(for: .local).items.isEmpty)
        ObservationSelection.next = inside
        try await expectUI([refused], press: picker)
        try await expectUI([inside.lastPathComponent, "Codex"], excluding: [refused, outside.lastPathComponent],
                           press: confirm, untilGone: local)
        let names = [inside.lastPathComponent, outside.lastPathComponent]
        try await expectUI([bound, remove, "Codex"], excluding: names)
        let saved = await store.history(for: .local)
        guard let item = saved.items.first else { throw Failure.state(#line) }
        try require(saved.items.count == 1 && saved.associationCount == 1 && item.association == .codex &&
                    item.associationID != nil && !item.associationPaused && !item.confirmed && item.version == nil)
        let file = root.appending(path: "com.duoupdater.app/CLIIdentity/mac-\(getuid()).json")
        let document = try String(contentsOf: file, encoding: .utf8)
        try require(!names.contains(where: { document.contains($0) }) && !document.contains(folder.path))
        print("CASE local-picker-scope-and-submission")

        let marker = String(item.id.uuidString.prefix(8))
        try await expectUI([marker, bound], press: String(localized: "Refresh"))
        try await expectUI([marker, bound], press: done, untilGone: associate)
        try await expectUI([open], press: open)
        try await expectUI([marker, bound, "Codex"], excluding: names,
                           press: String(localized: "Remove All Associations…"))
        let notice = String(localized: "Remove all associations?")
        try await expectUI([notice], press: String(localized: "Remove All Associations"), untilGone: notice)
        try await expectUI([empty], excluding: [bound, "Codex", remove], press: done, untilGone: associate)
        let final = await store.history(for: .local)
        try require(final.items.isEmpty && final.associationCount == 0)
        try require(!fm.fileExists(atPath: root.appending(path: "unexpected-execution").path))
        for url in [inside, outside] {
            let attributes = try fm.attributesOfItem(atPath: url.path)
            try require(try Data(contentsOf: url) == bytes && (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        }
        print("CASE reopen-and-remove-all-local-associations")
    }

    private static func exerciseEditedHost(_ model: RemoteLinuxWorkbenchModel, samples: ObservationSamples) async throws {
        try require(model.devices.isEmpty)
        try model.accept(.success(samples.complete), source: samples.source, round: 1)
        var draft = model.devices[0]
        try await HistoryReplay.withHost(.found, manifest: model.manifest.get()) {
            await model.checkHistory(draft)
        }
        let store = LocalIdentityStore.shared
        let before = await store.history(for: draft.historyTarget)
        guard let id = before.items.first?.id else { throw Failure.state(#line) }
        draft.name = "Fixture"
        try model.store(draft)
        try require(model.devices[0].historyTarget == draft.historyTarget && model.visiblePackages.count == 1)
        draft.port = 2222
        try await HistoryReplay.withHost(.offline, manifest: model.manifest.get()) {
            try model.store(draft)
            await model.waitForSavedCheck(draft)
        }
        let edited = model.devices[0]
        try require(edited.historyTarget != draft.historyTarget && model.visiblePackages.isEmpty)
        let reloaded = RemoteLinuxWorkbenchModel()
        try require(reloaded.devices == [edited])
        let hidden = await store.history(for: edited.historyTarget)
        try require(hidden.items.isEmpty && hidden.lastSuccess == nil && hidden.pausedCount == 1)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 570, height: 490), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RemoteHostForm(model: reloaded, device: edited))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let open = String(localized: "CLI History…")
        try await expectUI([open], press: open)
        let empty = String(localized: "No observations yet")
        try await expectUI([empty], excluding: ["Graff", String(id.uuidString.prefix(8))])
        try await HistoryReplay.withHost(.found, manifest: model.manifest.get()) {
            await model.checkHistory(edited)
        }
        try await expectUI(["Graff", String(id.uuidString.prefix(8))], excluding: [empty],
                           press: String(localized: "Done"), untilGone: String(localized: "Reset History…"))
        try await model.remove(edited)
        try require(model.devices.isEmpty)
        print("CASE saved-route-requires-authentication")
    }

    private static func exerciseReadOnlyRemoval(_ model: RemoteLinuxWorkbenchModel, samples: ObservationSamples,
                                                root: URL) async throws {
        let open = String(localized: "Remove Host…")
        let remove = String(localized: "Remove Host")
        let notice = String(localized: "The saved connection and its CLI history will be removed from this Mac.")
        let toggle = String(localized: "Also remove the verified Duo CLI from this host")
        let retained = String(localized: "CLI history couldn’t be cleared. You can remove just the saved connection and keep the history on this Mac.")
        let removed = String(localized: "The verified Duo CLI was removed from this host.")
        let disconnect = String(localized: "Remove Connection Only")
        for uninstall in [false, true] {
            try require(model.devices.isEmpty)
            try model.accept(.success(samples.complete), source: samples.source, round: 1)
            let device = model.devices[0]
            try model.store(device)
            try await HistoryReplay.withHost(.found, manifest: model.manifest.get()) {
                await model.checkHistory(device)
            }
            try require(model.visiblePackages.count == 1 && RemoteLinuxWorkbenchModel().devices == [device])
            let file = try HistorySamples.damageFixture(root: root, device: device.id)
            let history = await LocalIdentityStore.shared.history(for: .remote(device.id))
            try require(history.readOnly)
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 570, height: 490), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: RemoteHostForm(model: model, device: device))
            window.center()
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            try await expectUI([open], press: open)
            if uninstall { try await expectUI([notice], press: toggle, role: kAXCheckBoxRole) }
            try await HistoryReplay.withHost(.removal, manifest: model.manifest.get()) {
                try await expectUI([notice], press: remove, untilGone: notice)
                try await expectUI([retained, disconnect] + (uninstall ? [removed] : []),
                                   excluding: [toggle] + (uninstall ? [] : [removed]))
                try require(model.devices == [device] && RemoteLinuxWorkbenchModel().devices == [device])
                try require((model.results[device.id]?.cli?.verifiedBuild == nil) == uninstall)
                try require(HistoryReplay.removalCount == (uninstall ? 1 : 0))
                try await expectUI([retained], press: disconnect, untilGone: retained)
            }
            try require(HistoryReplay.removalCount == (uninstall ? 1 : 0))
            try require(model.devices.isEmpty && model.visiblePackages.isEmpty && RemoteLinuxWorkbenchModel().devices.isEmpty)
            try require(try Data(contentsOf: file) == Data("{".utf8))
        }
        print("CASE preserve-read-only-history-on-host-removal")
    }

    private static func fillName(_ name: String) async throws {
        guard let field = control(kAXTextFieldRole, title: String(localized: "File name")),
              AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success,
              AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, name as CFString) == .success
        else { throw Failure.rendering(#line) }
    }

    /// Scope all events to this process. A menu can enter a nested app
    /// run loop, so resolve its item independently of the picker press.
    private static func chooseProduct() async throws {
        let title = String(localized: "Choose a product")
        guard let popup = control(kAXPopUpButtonRole, title: title) else { throw Failure.rendering(#line) }
        let pick = Task.detached {
            for _ in 0..<80 {
                if let item = control(kAXMenuItemRole, title: "Codex") {
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        let result = AXUIElementPerformAction(popup, kAXPressAction as CFString)
        try require(try await pick.value)
        try require(result == .success || result == .cannotComplete)
    }

    nonisolated private static func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }

    // On macOS 27.3 an AX child can lead back to the application. Visit each
    // element once per sample, preserving the order used for menu selection.
    nonisolated private static func appElements(skippingMenuBar: Bool = false) -> AnyIterator<AXUIElement> {
        var pending = [AXUIElementCreateApplication(getpid())]
        var seen = Set<AXUIElement>()
        return AnyIterator {
            while let node = pending.popLast() {
                guard seen.insert(node).inserted else { continue }
                if skippingMenuBar, attribute(node, kAXRoleAttribute) as? String == kAXMenuBarRole { continue }
                if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                    pending.append(contentsOf: children.reversed())
                }
                return node
            }
            return nil
        }
    }

    nonisolated private static func control(_ role: String, title: String) -> AXUIElement? {
        appElements(skippingMenuBar: true).first { element in
            attribute(element, kAXRoleAttribute) as? String == role &&
                [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute]
                    .contains { attribute(element, $0) as? String == title }
        }
    }

    private static func expectUI(_ expected: [String], excluding forbidden: [String] = [],
                                 press button: String? = nil, role: String = kAXButtonRole, untilGone marker: String? = nil,
                                 line: Int = #line) async throws {
        var values = [String]()
        var target: AXUIElement?
        func collect(_ node: AXUIElement) {
            let text = [kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute].compactMap {
                attribute(node, $0) as? String
            }
            values.append(contentsOf: text)
            if let button, text.contains(button), attribute(node, kAXRoleAttribute) as? String == role,
               attribute(node, kAXEnabledAttribute) as? Bool == true { target = node }
        }
        let end = Date().addingTimeInterval(10)
        var closing: String?
        repeat {
            try await Task.sleep(for: .milliseconds(100))
            values.removeAll()
            target = nil
            for node in appElements() { collect(node) }
            func contains(_ value: String) -> Bool { values.contains { $0.contains(value) } }
            if let closing {
                if !contains(closing) { return }
                continue
            }
            guard expected.allSatisfy({ contains($0) }), !forbidden.contains(where: { contains($0) }) else { continue }
            if button == nil { return }
            guard let target else { continue }
            if let marker, !contains(marker) { throw Failure.rendering(line) }
            let status = AXUIElementPerformAction(target, kAXPressAction as CFString)
            // A dismissed control can disappear before AX returns. Never
            // replay a click. Observe both dismissal and the next UI state.
            if let marker, [.success, .invalidUIElement, .cannotComplete, .attributeUnsupported].contains(status) {
                closing = marker
            } else if status == .success {
                return
            } else { throw Failure.rendering(line) }
        } while Date() < end
        print("Missing expected labels: " + expected.filter { key in !values.contains(where: { $0.contains(key) }) }.joined(separator: ", "))
        throw Failure.rendering(line)
    }

    private static func rendered(_ window: NSWindow, including expected: Set<String> = [],
                                 containing phrases: Set<String> = [],
                                 excluding forbidden: Set<String> = [], rows: [String: String] = [:],
                                 line: Int = #line) throws {
        var values = Set<String>()
        var positions: [String: [CGFloat]] = [:]
        func collect(_ node: AXUIElement) {
            for key in [kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute] {
                guard let value = attribute(node, key) as? String else { continue }
                values.insert(value)
                guard rows[value] != nil || rows.values.contains(value),
                      let raw = attribute(node, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { continue }
                var point = CGPoint.zero
                if AXValueGetValue(raw as! AXValue, .cgPoint, &point) {
                    positions[value, default: []].append(point.y)
                }
            }
        }
        let end = Date().addingTimeInterval(10)
        var seen = false
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.displayIfNeeded()
            values.removeAll()
            positions.removeAll()
            for node in appElements() { collect(node) }
            let aligned = rows.allSatisfy { label, count in
                positions[label, default: []].contains { y in
                    positions[count, default: []].contains { abs($0 - y) < 4 }
                }
            }
            func contains(_ phrase: String) -> Bool { values.contains { $0.contains(phrase) } }
            let matches = aligned && values.isSuperset(of: expected)
                && phrases.allSatisfy(contains) && !forbidden.contains(where: contains)
            if matches && seen { return }
            seen = matches
        } while Date() < end
        throw Failure.rendering(line)
    }
}
