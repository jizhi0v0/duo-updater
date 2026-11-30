import Foundation

/// bub as one of the app's command-line tools: its own scanner, check and
/// updater (`Bub*`), seen through `CLIToolProvider`.
public struct BubProvider: CLIToolProvider {
    public var kind: CLIToolKind { .bub }

    public init() {}

    public func scan() async -> [CLIToolSighting] {
        await scanInstalls().map(\.sighting)
    }

    private func scanInstalls() async -> [(install: BubInstall, uv: String?, sighting: CLIToolSighting)] {
        await offCooperativePool {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return BubScanner().scan().map { install in
                let uv = install.method == .installer ? BubCheck.uv(for: install, home: home) : nil
                let sighting = CLIToolSighting(
                    kind: .bub, path: install.path, version: install.version,
                    state: [install.method.rawValue, install.problem?.rawValue, install.directSource?.rawValue,
                            install.project?.rawValue, uv].map { $0 ?? "-" }.joined(separator: "|"))
                return (install, uv, sighting)
            }
        }
    }

    public func check() async -> CLIToolReport {
        let found = await scanInstalls()
        let processes = found.isEmpty ? [] : await offCooperativePool { ClaudeCodeActivity.runningProcesses() }
        let uvPaths = Dictionary(found.compactMap { item in item.uv.map { (item.install.path, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        let check = BubCheck(latest: { try await BubRelease().latestVersion() }, uv: { uvPaths[$0.path] })
        let statuses = await check.statuses(of: found.map(\.install)) { BubActivity.busy($0, processes: processes) }
        return CLIToolReport(kind: .bub, statuses: statuses, context: .bub, sightings: found.map(\.sighting))
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        await BubUpdater().update(status, progress: progress)
    }

    /// bub's GitHub Releases (`BubChangelog`).
    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await BubChangelog.fetch(force: force)
    }
}
