
// Appended to the exported AppListModel.swift for private-set fixture inputs.
// A real write to results drives the same route invalidation as a rescan.
extension AppListModel {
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

    static func load(_ recipe: ChangelogRecipe, version: String?, feedPage: URL?) async -> Changelog? {
        requests.append(RequestAttribution.appID)
        return nil
    }
}

extension AppListModel {
    func checkChangelogCancellation() async throws {
        let id = "com.microsoft.VSCode"
        let app = InstalledApp(name: "Fixture", bundleID: id, shortVersion: "1.99.0", buildVersion: nil,
                               path: DuoStateDirectory.base.appendingPathComponent("Fixture.app"),
                               isMASApp: false, sparkleFeedURL: nil)
        let result = UpdateResult(app: app, remote: nil, status: .upToDate)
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
