import Foundation

// Built only in the acceptance copy of Core. Use distinct package IDs, as
// the workbench joins update candidates onto the installed rows by identity.
extension LinuxPackageSnapshot {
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
            sourceID: "apt", peer: .init(hostKey: "fixture", account: "fixture"),
            operation: operation, schema: 1, cli: .init(version: "0.5.0", build: nil, channel: nil),
            receivedAt: receivedAt, packages: packages,
            summary: operation == .check ? summary : nil, wireOutput: nil)
    }
}
