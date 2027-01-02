import Foundation
import Testing
@testable import DuoUpdaterCore

struct LinuxInventoryCacheTests {
    @Test func automaticListsRunOnceAfterChecks() async throws {
        actor Log {
            var entries: [String] = []
            func append(_ entry: String) { entries.append(entry) }
        }
        let tools = LinuxPackageSource(id: "tools", group: "Tools", operations: ["list": [2]])
        let sources = [LinuxPackageSource.legacy, tools]
        for operations in [[LinuxPackageOperation.check], [.list]] {
            let log = Log()
            try await RemoteLinuxClient.dispatchQueries(sources, operations: operations, run: { query, retry in
                await log.append("\(query.source.id)-\(query.operation.rawValue)-\(retry)")
                return .failure(RemoteLinuxError.invalidResponse)
            }, missingInventory: {
                await log.append("claim")
                return ["tools"]
            }, receive: { source, operation, _ in
                await log.append("received-\(source)-\(operation.rawValue)")
            })
            let actual = await log.entries
            if operations == [.check] {
                #expect(actual == ["apt-check-false", "received-apt-check", "claim",
                                   "tools-list-false", "received-tools-list"])
            } else {
                #expect(actual == ["apt-list-false", "received-apt-list",
                                   "tools-list-false", "received-tools-list"])
            }
        }
    }

    @Test func onlyRestoreVerifiedInventory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        let cache = LinuxInventoryCache(deviceID: id, directory: directory)
        let destination = try RemoteLinuxClient.Destination(host: "example.invalid")
        func security(_ key: String = "examplekey", _ account: String = "exampleuser") throws -> RemoteLinuxClient.Security {
            try .init(diagnostic: """
            debug1: Authenticating to host:22 as '\(account)'
            debug1: Server host key: ssh-ed25519 SHA256:\(key)
            """)
        }
        let verified = try security()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let row = LinuxPackageRow(name: "sample", architecture: "arm64", installedVersion: "1",
                                  held: true, candidateVersion: nil, candidateSources: ["private-repo"])
        func snapshot(_ operation: LinuxPackageOperation) -> LinuxPackageSnapshot {
            .init(sourceID: "apt", peer: verified.peer, operation: operation, schema: 1,
                  cli: .init(version: "1", build: nil, channel: nil), receivedAt: date,
                  packages: operation == .list ? [row] : [], summary: nil, wireOutput: Data("raw-output".utf8))
        }
        func save() throws {
            try cache.save([snapshot(.list), snapshot(.check)], for: destination, security: verified)
        }
        try save()
        let file = directory.appendingPathComponent(id.uuidString)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        let text = try String(contentsOf: file, encoding: .utf8)
        for field in ["example.invalid", "exampleuser", "examplekey", "private-repo", Data("raw-output".utf8).base64EncodedString()] {
            #expect(!text.contains(field))
        }
        let lists = cache.load(for: destination, security: verified, sources: [.legacy])
        let list = try #require(lists.first)
        #expect(lists.count == 1 && list.receivedAt == date && list.operation == .list)
        #expect(list.packages.map(\.name) == ["sample"] && list.packages.first?.held == true)
        #expect(list.wireOutput == nil && list.summary == nil && list.aptPaths == nil)
        #expect(cache.load(for: destination, security: verified, sources: [.unavailable]).isEmpty)
        for peer in [try security("different"), try security("examplekey", "other")] {
            try save()
            #expect(cache.load(for: destination, security: peer, sources: [.legacy]).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
        try save()
        let changed = try RemoteLinuxClient.Destination(host: "example.invalid", port: 2222)
        #expect(cache.load(for: changed, security: verified, sources: [.legacy]).isEmpty)
        try Data("broken".utf8).write(to: file)
        #expect(cache.load(for: destination, security: verified, sources: [.legacy]).isEmpty)
    }
}
