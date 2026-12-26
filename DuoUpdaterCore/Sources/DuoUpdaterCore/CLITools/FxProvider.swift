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
        var scanner = scanner
        scanner.catalog = store.catalog
        let folders = CLIScanFolders.folders
        let selection = MacCLISelection(folders: folders, files: [scanner.conventionalPath.path] + userPaths)
        guard let ticket = try? await store.begin(.local, folders: folders) else {
            return await scanner.scan(userPaths: userPaths)
        }
        let context = try? await store.prepare(ticket, scope: selection.scope)
        let before = try? await offCooperativePool { try selection.snapshot() }
        let installs = await CLIScanFolders.$configuredFolders.withValue(folders) {
            await scanner.scan(userPaths: userPaths)
        }
        do {
            guard let before, let context, folders == CLIScanFolders.folders else {
                throw LocalIdentityStore.Failure.unavailable
            }
            try Task.checkCancellation()
            let batch = try await offCooperativePool {
                let catalog = try store.catalog.current()
                let result = before.observations(installs: installs, context: context, catalog: catalog)
                guard try before == selection.snapshot(), try store.catalog.isCurrent(catalog)
                else { throw MacCLIInventory.Failure.unstable }
                return result
            }
            guard folders == CLIScanFolders.folders else { throw LocalIdentityStore.Failure.stale }
            try await store.commit(context, batch: batch)
        } catch {
            await store.finish(ticket)
        }
        return installs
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
        let installs = await observe()
        let (settings, processes) = await offCooperativePool {
            (FxSettings.read(), ClaudeCodeActivity.runningProcesses())
        }
        return await Self.report(installs: installs, settings: settings, processes: processes, check: FxCheck())
    }

    static func report(
        installs: [FxInstall], settings: FxSettings, processes: [ClaudeCodeActivity.Process], check: FxCheck
    ) async -> CLIToolReport {
        var statuses: [CLIToolStatus] = []
        for install in installs {
            let busy = FxActivity.busy(install, processes: processes)
            statuses.append(await check.status(of: install, settings: settings, busy: busy))
        }
        return CLIToolReport(kind: .fx, statuses: statuses, context: .fx(settings), sightings: installs.map(sighting))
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
