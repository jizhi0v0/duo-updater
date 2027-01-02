import Foundation

// Built only in the acceptance copy of Core. Use distinct package IDs, as
// the workbench joins update candidates onto the installed rows by identity.
extension LinuxPackageSnapshot {
    public static func countSecurity(key: String = "fixture") throws -> RemoteLinuxClient.Security {
        try .init(diagnostic: """
        debug1: Authenticating to host:22 as 'fixture'
        debug1: Server host key: ssh-ed25519 SHA256:\(key)
        """)
    }

    public static func countSample(
        operation: LinuxPackageOperation, count: Int, unresolved: Int, receivedAt: Date
    ) -> Self {
        let index = LinuxCheckSummary.Repository.Index(
            description: "Packages", architecture: "arm64", file: "Packages")
        let repository = LinuxCheckSummary.Repository(
            source: "https://example.invalid stable", releaseFile: "Release",
            date: nil, validUntil: nil, expired: false, indexes: [index])
        let summary = LinuxCheckSummary(
            type: "summary", checkedAt: receivedAt.ISO8601Format(), indexCoverage: .complete,
            complete: unresolved == 0,
            unresolvedPackages: (0..<unresolved).map { LinuxPackageID(name: "pkg-\($0)", architecture: "arm64") },
            repositories: [repository], dnf5: nil)
        let packages = (0..<count).map {
            LinuxPackageRow(
                name: "pkg-\($0)", architecture: "arm64", installedVersion: "1.0",
                held: false, candidateVersion: operation == .check ? "1.1" : nil, candidateSources: nil)
        }
        return Self(
            sourceID: "apt", peer: .init(hostKey: "SHA256:fixture", account: "'fixture'"),
            operation: operation, schema: 1, cli: .init(version: "0.5.0", build: nil, channel: nil),
            receivedAt: receivedAt, packages: packages,
            summary: operation == .check ? summary : nil, wireOutput: nil)
    }
}

// Only the terminal read is simulated. Count the operations and refusal policy
// actually requested by the managed-session dispatcher.
extension RemoteLinuxClient {
    public static func countQueries(
        operations: [LinuxPackageOperation], failList: Bool,
        missing: @Sendable () async -> Set<String>,
        receive: @Sendable (String, LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws -> [String] {
        actor Reads {
            var log: [String] = []
            func record(_ operation: LinuxPackageOperation, refusal: Bool) {
                log.append(operation.rawValue + (refusal ? "-retryable" : ""))
            }
        }
        let reads = Reads()
        try await dispatchQueries([.legacy], operations: operations, run: { query, refusal in
            await reads.record(query.operation, refusal: refusal)
            if failList && query.operation == .list { return .failure(RemoteLinuxError.invalidResponse) }
            return .success(.countSample(operation: query.operation, count: query.operation == .list ? 2 : 0,
                                         unresolved: 0, receivedAt: Date()))
        }, missingInventory: missing, receive: receive)
        return await reads.log
    }
}
