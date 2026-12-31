
// Appended to the exported AppListModel.swift for private-set fixture inputs.
// A real write to results drives the same route invalidation as a rescan.
extension AppListModel {
    @TaskLocal static var qianwenRecheck: UpdateResult?

    func plannedInstallFixture(_ result: UpdateResult) async -> InstallAttemptOutcome {
        supplyGuidanceResult(result, digest: false)
        // A rescan of the same URL refreshes its permissions asynchronously.
        while let refresh = pathFactsRefresh { await refresh.value }
        let claim = InstallClaim(rowRuns.claim(result.id), result: result)
        await rowRuns.enter(result.id, claim.run)
        defer { rowRuns.leave(result.id, claim.run) }
        var applied = false
        var diagnostic: String?
        return await Self.$qianwenRecheck.withValue(result) {
            await performInstall(result, notify: false, deferBookkeeping: true, claim: claim, journal: nil,
                                 applied: &applied, failureDiagnostic: &diagnostic)
        }
    }

    func supplyGuidanceResult(_ result: UpdateResult, digest: Bool, running: Bool = false) {
        runningAppPaths = running ? [UpdatePolicy.runtimeBundlePath(result.app.path)] : []
        prefs.allowsDigestOnlyInstalls = digest
        results = [result]
    }

    // Rollback publishes the restored row before clearing its install stage.
    func supplyRestoredRow(_ result: UpdateResult) {
        installing[result.id] = .installing
        supplyGuidanceResult(result, digest: false, running: true)
        installing[result.id] = nil
    }

    func supplyGuidanceNote(_ note: String?, for result: UpdateResult) {
        installNotes[result.id] = note
    }
}

@MainActor
enum GuidanceLaunchLog {
    static var paths: [URL] = []
}

private struct FailedFeed: UpdateSource {
    let name = "Vendor"
    func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        throw URLError(.secureConnectionFailed)
    }
}

extension AppListModel {
    func checkSourceSections() async throws {
        let path = DuoStateDirectory.base.appendingPathComponent("Breeze.app")
        func copy(_ build: String) -> InstalledApp {
            InstalledApp(name: "Sample", bundleID: "example.source", shortVersion: "1", buildVersion: build,
                         path: path, isMASApp: false, sparkleFeedURL: nil)
        }
        let app = copy("10")
        let checker = UpdateChecker(sources: [FailedFeed()])
        let failed = await checker.check(app)
        guard case .error(let message) = failed.status else { throw Failure("Expected a TLS failure") }
        func offer(_ source: String) -> UpdateResult {
            let remote = RemoteVersion(shortVersion: "2", version: nil,
                                       downloadURL: URL(string: "https://example.invalid/sample.dmg"),
                                       sourceName: source)
            return UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "2"))
        }
        func expect(_ group: UpdateSourceGroup, _ expected: UpdateResult) throws {
            let sections = AppListSection.sections(results, standIns: [], grouping: .source, group: sourceGroup(for:))
            try require(sections.count == 1 && sections.first?.kind == .source(group)
                        && sections.first?.rows == [expected], "Wrong section or result: expected \(group)")
        }
        defer {
            pendingSelfUpdate = [:]
            runningAppPaths = []
            releaseRowOrder()
            results = []
        }
        publishCheckRound([failed], baseline: results)
        try expect(.other, failed)
        let vendor = offer("Vendor")
        publishCheckRound([vendor], baseline: results)
        try expect(.vendor, vendor)
        try require(isActionableUpdate(vendor), "Missing initial offer")
        results = mergeScanned([app])
        publishCheckRound([failed], baseline: results)
        try expect(.vendor, failed)
        try require(rowState(for: failed) == .checkFailed(message: message, rateLimited: false)
                    && !isActionableUpdate(failed) && !canAutoInstall(failed) && failed.remote == nil,
                    "An error must leave only a retry, no stale update")
        results = mergeScanned([app])
        replaceRow(failed)
        try expect(.vendor, failed)
        runningAppPaths = [UpdatePolicy.runtimeBundlePath(path)]
        pendingSelfUpdate[app.id] = StagedSelfUpdate(
            version: "2", buildVersion: nil, stagedBundlePath: path, updater: .sparkle)
        guard case .relaunchToApplyStaged = rowState(for: failed) else { throw Failure("Missing Relaunch") }
        try expect(.vendor, failed)
        pinRowOrder()
        let baseline = results
        let github = offer("GitHub")
        replaceRow(github)
        try expect(.vendor, github)
        publishCheckRound([vendor], baseline: baseline)
        releaseRowOrder()
        try expect(.gitHub, github)
        replaceRow(failed)
        try expect(.gitHub, failed)

        pendingSelfUpdate = [:]
        publishCheckRound([vendor], baseline: results)
        results = mergeScanned([copy("11")])
        try require(results.first?.remote?.sourceName == "Vendor", "Expected a carried offer")
        let changed = await checker.check(copy("11"))
        publishCheckRound([changed], baseline: results)
        try expect(.other, changed)
        publishCheckRound([vendor], baseline: results)
        replaceRow(UpdateResult(app: app, remote: nil, status: .unknown))
        replaceRow(failed)
        try expect(.other, failed)
        var current = UpdateResult(app: app, remote: github.remote, status: .upToDate)
        current.homebrewSourceIdentifier = "sample"
        replaceRow(current)
        replaceRow(failed)
        try expect(.homebrew, failed)
        var available = github
        available.homebrewSourceIdentifier = "sample"
        replaceRow(available)
        try expect(.gitHub, available)
        replaceRow(failed)
        try expect(.gitHub, failed)
        results = mergeScanned([])
        results = mergeScanned([app])
        replaceRow(failed)
        try expect(.other, failed)

        replaceRow(vendor)
        let older = RemoteVersion(shortVersion: "1", version: "11", downloadURL: nil, sourceName: "Vendor")
        let confirmed = UpdateResult(app: copy("11"), remote: older, status: .upToDate)
        let decision = PreInstallGate.decision(offered: vendor, confirmed: confirmed)
        try require(decision == .answerRegressed, "Expected a regressed pre-install answer")
        publishPreInstallCheck(confirmed, offered: vendor, decision: decision)
        try require(results.first?.app.buildVersion == "11" && results.first?.remote == vendor.remote,
                    "Pre-install recheck lost the disk read or the original offer")
        replaceRow(changed)
        try expect(.other, changed)

        func storeCopy(_ adamID: Int?) -> InstalledApp {
            InstalledApp(name: "Sample", bundleID: app.bundleID, shortVersion: "1", buildVersion: "10",
                         path: path, isMASApp: true, sparkleFeedURL: nil, appStoreAdamID: adamID)
        }
        let store = UpdateResult(app: storeCopy(nil), remote: nil, status: .appStoreManaged)
        replaceRow(store)
        try expect(.appStore, store)
        results = mergeScanned([storeCopy(123)])
        let lookupError = UpdateResult(app: storeCopy(123), remote: nil, status: failed.status)
        replaceRow(lookupError)
        try expect(.appStore, lookupError)
        replaceRow(failed)
        try expect(.other, failed)
    }
}

extension AppListModel {
    func mixedTargets(_ store: UpdateResult, _ other: UpdateResult) -> [String] {
        supplyGuidanceResult(store, digest: true)
        results = [store, other]
        return installAllTargets().map(\.id)
    }
}

extension AppListModel {
    // Use the rescan's actual carry-forward logic while the next offer is pending.
    func duringGuidanceRefresh(_ app: InstalledApp, inspect: (UpdateResult) async throws -> Void) async throws {
        isRefreshing = true
        defer { isChecking = false; isRefreshing = false }
        results = mergeScanned(results.map(\.app))
        isChecking = true
        guard let carried = results.first(where: { $0.id == app.id }) else { throw Failure("Lost pending row") }
        try await inspect(carried)
    }
}

extension AppListModel {
    func selectNestedFixture(_ result: UpdateResult) {
        // Never sweep /Applications or the system Input Methods directory.
        didRecoverSwaps = true
        supplyGuidanceResult(result, digest: true)
    }
}

@MainActor
private enum PrewarmFixture {
    static var requests: [String?] = []
    static var held: HeldChangelog?

    static func load(_ recipe: ChangelogRecipe, version: String?, feedPage: URL?) async -> Changelog? {
        requests.append(RequestAttribution.appID)
        guard let held else { return nil }
        return await held.cache.load(for: held.url) {
            held.started.yield(())
            await held.release.wait()
            return Task.isCancelled ? nil : held.notes
        }
    }
}

extension AppListModel {
    private func changelogFixture() -> UpdateResult {
        let id = "com.microsoft.VSCode"
        let app = InstalledApp(name: "Fixture", bundleID: id, shortVersion: "1.99.0", buildVersion: nil,
                               path: DuoStateDirectory.base.appendingPathComponent("Fixture.app"),
                               isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: nil, status: .upToDate)
    }

    func checkChangelogCancellation() async throws {
        let result = changelogFixture()
        let app = result.app
        let id = app.bundleID
        guard let key = changelogKey(for: result) else { throw Failure("Missing changelog recipe") }
        let gate = Self.prewarmNetworkGate
        let slots = await gate.availablePermits
        try require(slots == 4, "Unexpected initial prewarm capacity")
        for _ in 0..<slots { await gate.wait() }
        prewarmChangelogs(for: [result])
        guard let old = changelogTasks[key] else {
            for _ in 0..<slots { await gate.signal() }
            throw Failure("No prewarm started")
        }
        while await gate.parkedWaiters == 0 {
            guard changelogTasks[key] != nil else {
                for _ in 0..<slots { await gate.signal() }
                throw Failure("Prewarm did not reach the queue")
            }
            await Task.yield()
        }
        invalidateChangelog(forBundleID: id)
        for _ in 0..<slots { await gate.signal() }
        await old.value
        try require(PrewarmFixture.requests.isEmpty && changelogState[key] == nil,
                    "Cancelled work started a load or republished state")
        prewarmChangelogs(for: [result])
        guard let retry = changelogTasks[key] else { throw Failure("Missing retry") }
        await retry.value
        try require(PrewarmFixture.requests == [app.id], "Lost or misattributed retry")
        guard case .failed = changelogState[key] else { throw Failure("Retry left the row loading") }
        try require(await gate.availablePermits == slots, "Prewarm leaked a permit")
        invalidateChangelog(forBundleID: id)
    }
}

// Isolate cancellation of the model task from the separate, intentional
// eviction of matching entries in ChangelogCache.shared on a bundle update.
private struct HeldChangelog: Sendable {
    let cache = ChangelogCache()
    let url = URL(string: "fixture://changelog/started")!
    let notes = Changelog(entries: [.init(version: "1.99.0", date: nil, items: ["Shared notes"])])
    let started: AsyncStream<Void>.Continuation
    let release = AsyncSemaphore(value: 0)
}

private extension ChangelogCache {
    func readWhileHeld(_ url: URL, joined: AsyncStream<Void>.Continuation) async -> Changelog? {
        // This actor cannot run the notification until load suspends on
        // the in-flight task. A second fetch can never supply the notes.
        Task { self.announceJoin(joined) }
        return await load(for: url) { nil }
    }

    func announceJoin(_ joined: AsyncStream<Void>.Continuation) {
        joined.finish()
    }
}

extension AppListModel {
    func checkStartedChangelog() async throws {
        let result = changelogFixture()
        guard let key = changelogKey(for: result) else { throw Failure("Missing changelog recipe") }
        let (started, announce) = AsyncStream<Void>.makeStream()
        let held = HeldChangelog(started: announce)
        PrewarmFixture.held = held
        let previous = PrewarmFixture.requests
        defer {
            PrewarmFixture.held = nil
            PrewarmFixture.requests = previous
        }
        let gate = Self.prewarmNetworkGate
        prewarmChangelogs(for: [result])
        guard let old = changelogTasks[key] else { throw Failure("No prewarm to invalidate") }
        Task { await old.value; announce.finish() }
        var events = started.makeAsyncIterator()
        guard await events.next() != nil else { throw Failure("Prewarm skipped the held load") }
        let (joined, notify) = AsyncStream<Void>.makeStream()
        let reader = Task { await held.cache.readWhileHeld(held.url, joined: notify) }
        for await _ in joined {}
        invalidateChangelog(forBundleID: result.app.bundleID)
        let remaining = await gate.availablePermits
        await held.release.signal()
        let notes = await reader.value
        await old.value
        try require(old.isCancelled && remaining == 3, "Started prewarm was not cancelled while holding a permit")
        try require(notes == held.notes && PrewarmFixture.requests == previous + [result.app.id],
                    "Reader lost the shared load or prewarm ran more than once")
        try require(changelogState[key] == nil && changelogTasks[key] == nil && !changelogRevalidated.contains(key),
                    "Invalidated prewarm published stale notes")
        try require(await gate.availablePermits == 4, "Started prewarm leaked a permit")
    }
}

extension AppListModel {
    func supplyFilterRows(_ rows: [UpdateResult], refreshing: Bool, answered: Bool = false) {
        results = rows
        answeredThisLaunch = answered
        isRefreshing = refreshing
    }

    func finishFilterRound(_ rows: [UpdateResult]) {
        recordCheckOutcomes(rows)
        supplyFilterRows(rows, refreshing: false, answered: true)
    }

    // Keep the two sides of the automatic retry delay separate so the
    // fixture can change the results before the pending IDs are used.
    func scheduledFilterRetryTargets() -> Set<String> {
        CheckFailureRules.automaticRetryTargets(
            afterRound: results, intent: .scheduled, streaks: consecutiveCheckFailures)
    }

    func runScheduledFilterRetry(_ targets: Set<String>) async {
        await retryFailedChecks(only: targets)
    }

    func pauseFilterGitHubRequests() {
        let until = Date().addingTimeInterval(600)
        gitHubPause = [.anonymous: until, .token: until]
    }

    func supplyUpdatedMarks(_ ids: Set<String>) {
        justUpdated = ids
    }

    func supplyIgnoreRows(_ rows: [UpdateResult]) {
        results = rows
        justUpdated = Set(rows.map { $0.id })
        rollbackBackups = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, BackupStore.earlierBackup(for: $0.app)) })
        backupSides = rollbackBackups.mapValues { $0.versionSide }
    }
}

@MainActor
enum IgnoreActionProbe {
    static var targets: [String] = []
    static var showMenu = false
}

extension AppListModel {
    func refreshRestoreErrors() { pruneSettledInstallErrors() }
}

@MainActor enum RestoreNotifications {
    static var messages: [(id: String, body: String)] = []
}

extension AppListModel {
    func checkDBXRestart() throws {
        func copy(_ build: String?) -> InstalledApp {
            InstalledApp(name: "DBX", bundleID: "com.dbx.app", shortVersion: "0.6.85", buildVersion: "0.6.85",
                         vendorBuildVersion: build, path: DuoStateDirectory.base.appending(path: "DBX.app"),
                         isMASApp: false, sparkleFeedURL: nil)
        }
        let before = copy("0.6.85-beta.20261223.1")
        let after = copy("0.6.85-beta.20261224.1")
        let updated = UpdateResult(app: after, remote: nil, status: .upToDate)
        let pid = ProcessInfo.processInfo.processIdentifier
        trackSameBuildRestart(from: before, updated: updated, survivingPIDs: [], deferBookkeeping: false)
        try require(!needsRestart.contains(updated.id), "Closed DBX was marked for relaunch")
        trackSameBuildRestart(from: after, updated: updated, survivingPIDs: [pid], deferBookkeeping: false)
        try require(!needsRestart.contains(updated.id), "Unchanged DBX was marked for relaunch")
        trackSameBuildRestart(from: before, updated: updated, survivingPIDs: [pid], deferBookkeeping: false)
        try require(needsRestart.contains(updated.id) && sameBuildRunningVersions[updated.id]?[pid] == before.vendorBuildVersion,
                    "Surviving DBX process lost its earlier daily build")
        let unreadable = UpdateResult(app: copy(nil), remote: nil, status: .unknown)
        let stale = sameBuildRestartState(unreadable, runningPIDs: [pid])
        try require(stale.needsRestart && stale.survivors[pid] == before.vendorBuildVersion,
                    "Temporary read failure lost a running DBX process")
        sameBuildRunningVersions[updated.id] = stale.survivors
        try require(sameBuildRestartState(updated, runningPIDs: [pid]).needsRestart,
                    "Recovered DBX scan lost the relaunch action")
        let stopped = sameBuildRestartState(unreadable, runningPIDs: [])
        try require(stopped.survivors.isEmpty && !stopped.needsRestart, "Exited DBX process was retained")
    }
}

extension AppListModel {
    @TaskLocal static var uuSource: VendorProbeSource?

    func checkUUInstall() async throws {
        let path = DuoStateDirectory.base.appendingPathComponent("UUAcceptance.app", isDirectory: true)
        let plist = path.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.netease.uuremote", "CFBundleName": "UUAcceptance",
                    "CFBundleShortVersionString": "4.52.0", "CFBundleVersion": "644"]
        let original = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try original.write(to: plist)
        let toolbox = ToolboxInventory(managedPaths: [])
        let store = TestFlightInventory(macRows: [], accessible: false)
        guard let app = AppScanner(toolbox: toolbox, testflight: store).scan(bundlesAt: [path]).first
        else { throw Failure("Missing UU fixture") }
        let offered = await UpdateChecker(sources: [UUFixture.source("4.52.1")]).check(app)
        try require(UUFixture.selected(offered), "Initial UU offer")
        let fresh = UUFixture.source("4.52.0")
        let checker = UpdateChecker(sources: [fresh])
        guard let cli = await ProtectionCLI.recheckOne(offered, testflight: store, toolbox: toolbox, checker: checker)
        else { throw Failure("CLI lost UU copy") }
        try require(UUFixture.selected(cli) && PreInstallGate.decision(offered: offered, confirmed: cli) == .proceed,
                    "CLI recheck lost the selected package")
        supplyGuidanceResult(offered, digest: false)
        while let refresh = pathFactsRefresh { await refresh.value }
        NestedProbe.handoffs = []
        defer { NestedProbe.handoffs = [] }
        let claim = InstallClaim(rowRuns.claim(offered.id), result: offered)
        await rowRuns.enter(offered.id, claim.run)
        defer { rowRuns.leave(offered.id, claim.run) }
        var applied = false
        var diagnostic: String?
        _ = await Self.$uuSource.withValue(fresh) {
            await performInstall(offered, notify: false, deferBookkeeping: true, claim: claim, journal: nil,
                                 applied: &applied, failureDiagnostic: &diagnostic)
        }
        try require(!applied && NestedProbe.handoffs.count == 1 && UUFixture.selected(NestedProbe.handoffs[0])
                    && results.first(where: { $0.id == offered.id }).map(UUFixture.selected) == true,
                    "App row or install handoff lost the selected package")
        try require(try Data(contentsOf: plist) == original, "Recheck changed installed copy")
    }
}

extension AppListModel {
    func scanSogouDuringHandoff(_ app: InstalledApp) async {
        let (rows, owned) = await InstallTable.scan({ installTable }) { mergeScanned([app]) }
        results = InstallOwnership.applying(rows, keeping: owned, from: results)
    }
}
