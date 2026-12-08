import Foundation
import Testing
@testable import DuoUpdaterCore

struct LinuxPackageProtocolTests {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LinuxCLI/tests/fixtures/v1", isDirectory: true)
    }

    private let peer = LinuxSSHIdentity(hostKey: "fixture", account: "fixture")
    private let legacy = LinuxCLIIdentity(version: "0.1.0", build: nil, channel: nil)

    private func read(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name))
    }

    @Test func realLegacyInventoryAndUsage() throws {
        let response = LinuxPackageResponse(.list, schema: 1)
        let wire = try read("list.ndjson")
        // Split across JSON keys and multibyte characters as an SSH pipe can.
        for byte in wire { response.receive(Data([byte])) }
        let snapshot = try response.finish(cli: legacy, peer: peer, wireOutput: wire)
        #expect(snapshot.packages.count == 5)
        #expect(snapshot.packages.filter { $0.name == "duo-shared" }.map(\.architecture).sorted() == ["amd64", "i386"])
        #expect(snapshot.packages.filter(\.held).map(\.architecture) == ["amd64"])
        #expect(snapshot.wireOutput == wire)
        let usage = try read("legacy-usage.txt")
        #expect(usage == Data(RemoteLinuxClient.legacyUsage.utf8))
    }

    @Test(arguments: ["updates", "current", "incomplete"])
    func realLegacyCheckResults(_ name: String) throws {
        let response = LinuxPackageResponse(.check, schema: 1)
        response.receive(try read(name + ".ndjson"))
        let snapshot = try response.finish(cli: legacy, peer: peer)
        let summary = try #require(snapshot.summary)
        #expect(summary.complete == (name != "incomplete"))
        #expect(snapshot.packages.count == (name == "updates" ? 3 : 0))
        #expect(summary.indexCoverage == (name == "incomplete" ? .none : .complete))
    }

    @Test func rejectsTruncatedAndWrongResponses() throws {
        let complete = try read("updates.ndjson")
        let missingSummary = complete.split(separator: 10).dropLast().reduce(into: Data()) {
            $0.append($1)
            $0.append(10)
        }
        for input in [Data(complete.dropLast()), missingSummary, complete + Data("{}\n".utf8),
                      try read("list.ndjson")] {
            let response = LinuxPackageResponse(.check, schema: 1)
            response.receive(input)
            #expect(throws: RemoteLinuxError.self) { try response.finish(cli: legacy, peer: peer) }
        }
    }

    @Test func rejectsTrailingCommasBeforeForwarding() throws {
        let response = LinuxPackageResponse(.list, schema: 1)
        let wire = try read("list.ndjson")
        let header = try #require(wire.firstIndex(of: 10))
        var malformed = wire
        malformed.insert(44, at: header - 1)
        response.receive(malformed)
        #expect(throws: RemoteLinuxError.self) { try response.finish(cli: legacy, peer: peer) }
        #expect(LinuxWireJSON.isUTF8WithoutTrailingCommas(Data(#"{"value":",}","list":[1]}"#.utf8)))
        #expect(!LinuxWireJSON.isUTF8WithoutTrailingCommas(Data(#"{"value":",}","list":[1, ]}"#.utf8)))
    }

    @Test func negotiatesOperationsIndependently() throws {
        let wire = try read("capabilities.json")
        let decoder = JSONDecoder()
        let capabilities = try decoder.decode(LinuxCapabilities.self, from: wire)
        #expect(try capabilities.schema(for: .list) == 1)
        #expect(try capabilities.schema(for: .check) == 1)
        var handshake = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        handshake["operations"] = ["list": [2], "check": [1, 2], "future": [7]]
        handshake["futureField"] = ["optional"]
        let noList = try decoder.decode(LinuxCapabilities.self,
                                        from: JSONSerialization.data(withJSONObject: handshake))
        #expect(try noList.schema(for: .check) == 1)
        #expect(throws: RemoteLinuxError.self) { try noList.schema(for: .list) }
    }
}
