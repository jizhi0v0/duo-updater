import Foundation

/// fx as one of the app's command-line tools: its own scanner, check and updater
/// (`Fx*`), seen through `CLIToolProvider`.
public struct FxProvider: CLIToolProvider {
    public var kind: CLIToolKind { .fx }

    let userPaths: [String]

    public init(userPaths: [String] = []) {
        self.userPaths = userPaths
    }

    /// Copies recognized by signature outside provider paths stay inventory-only.
    public func scan() async -> [CLIToolSighting] {
        await observe().map(Self.sighting)
    }

    /// Observe a provider scan once. History is never consulted by the
    /// updater, by revalidation, or when deciding which executable to run.
    func observe(scanner: FxScanner = FxScanner(), store: LocalIdentityStore = .shared) async -> [FxInstall] {
        await observation(scanner: scanner, store: store).installs
    }

    private func observation(scanner: FxScanner, store: LocalIdentityStore) async -> FxScan {
        var scanner = scanner
        scanner.catalog = store.catalog
        let folders = CLIScanFolders.folders
        let selection = MacCLISelection(folders: folders, files: [scanner.conventionalPath.path] + userPaths)
        guard let ticket = try? await store.begin(.local, folders: folders) else {
            return await scanner.checkedScan(userPaths: userPaths)
        }
        let context = try? await store.prepare(ticket, scope: selection.scope)
        let before = try? await offCooperativePool { try selection.snapshot() }
        let scan = await CLIScanFolders.$configuredFolders.withValue(folders) {
            await scanner.checkedScan(userPaths: userPaths)
        }
        do {
            guard let before, let context, folders == CLIScanFolders.folders else {
                throw LocalIdentityStore.Failure.unavailable
            }
            try Task.checkCancellation()
            let batch = try await offCooperativePool {
                let catalog = try scan.view ?? store.catalog.current()
                let result = before.observations(installs: scan.installs, context: context, catalog: catalog)
                guard try before == selection.snapshot(), try store.catalog.isCurrent(catalog)
                else { throw MacCLIInventory.Failure.unstable }
                return result
            }
            guard folders == CLIScanFolders.folders else { throw LocalIdentityStore.Failure.stale }
            try await store.commit(context, batch: batch)
        } catch {
            await store.finish(ticket)
        }
        return await scan.revalidated()
    }

    /// What a verdict rests on besides the version: the signature, quarantine,
    /// a problem, and which file the path resolves to.
    static func sighting(_ install: FxInstall) -> CLIToolSighting {
        CLIToolSighting(
            kind: .fx, path: install.path, version: install.version,
            state: [install.origin.rawValue, install.signature?.rawValue, install.quarantined ? "quarantined" : nil,
                    install.problem?.rawValue, install.executable]
                .map { $0 ?? "-" }.joined(separator: "|"))
    }

    public func check() async -> CLIToolReport {
        let scan = await observation(scanner: FxScanner(), store: .shared)
        let (settings, processes) = await offCooperativePool {
            (FxSettings.read(), ClaudeCodeActivity.runningProcesses())
        }
        return await Self.report(scan: scan, settings: settings, processes: processes, check: FxCheck())
    }

    static func report(
        scan: FxScan, settings: FxSettings, processes: [ClaudeCodeActivity.Process], check: FxCheck
    ) async -> CLIToolReport {
        var current = await scan.revalidated()
        var statuses: [CLIToolStatus] = []
        for index in current.installs.indices {
            let install = current.installs[index]
            let busy = FxActivity.busy(install, processes: processes)
            statuses.append(await check.status(of: install, settings: settings, busy: busy))
            // Recheck before the next copy can start a channel request.
            if install.version != nil { current = await current.revalidated() }
        }
        // A publication can invalidate an earlier verdict too. Changed
        // rows have no version and therefore need no new lookup.
        for index in statuses.indices {
            guard case .fx(let prior) = statuses[index].detail, prior != current.installs[index] else { continue }
            statuses[index] = await check.status(of: current.installs[index], settings: settings, busy: nil)
        }
        return CLIToolReport(kind: .fx, statuses: statuses, context: .fx(settings), sightings: current.installs.map(sighting))
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        await FxUpdater().update(status, progress: progress)
    }

    /// fx's own `CHANGELOG.md` (`FxChangelog`).
    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        var request = URLRequest(url: FxChangelog.source)
        request.cachePolicy = force ? .reloadIgnoringLocalCacheData : URLRequest.versionFeedCachePolicy
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.updates.countedData(for: request, purpose: .changelog)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CLIToolReleaseNotesError.http(http.statusCode)
        }
        let parsed = await offCooperativePool { FxChangelog.parse(String(decoding: data, as: UTF8.self)) }
        guard let parsed else { throw CLIToolReleaseNotesError.noSections }
        return parsed
    }
}
