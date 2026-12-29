import Foundation
import Testing
@testable import DuoUpdaterCore

struct LinuxPackageMaintenanceTests {
    private func target(_ name: String = "example", held: Bool = false) -> LinuxPackageChange? {
        .init(.init(name: name, architecture: "all", installedVersion: "1", held: held,
                    candidateVersion: "2", candidateSources: nil))
    }

    @Test func scopesAndArguments() throws {
        let valid = try #require(target())
        #expect(target(held: true) == nil)
        for request in [LinuxMaintenanceRequest.preview("apt", scope: .upgrade, targets: [valid]),
                        .preview("dnf5", scope: .refresh, targets: [])] {
            let command = try request.command
            #expect(command.hasSuffix("operate \(request.source) \(request.scope.rawValue)"))
            #expect(!command.contains(valid.name))
        }
        for request in [LinuxMaintenanceRequest.preview("apt", scope: .refresh, targets: [valid]),
                        .preview("dnf5", scope: .upgrade, targets: []),
                        .preview("apt", scope: .upgrade, targets: [valid, valid]),
                        .preview("apt", scope: .upgrade, targets: [try #require(target("--other"))]),
                        .history("fingerprints", scope: .refresh),
                        .history("apt\n", scope: .upgrade)] {
            #expect(throws: LinuxMaintenanceError.self) { _ = try request.command }
        }
    }

    @Test func consentAndReceipts() throws {
        let selected = try #require(target())
        let request = LinuxMaintenanceRequest.preview("apt", scope: .upgrade, targets: [selected])
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(selected))
        let id = request.id
        let digest = String(repeating: "a", count: 64)
        let plan: [String: Any] = ["id": id, "digest": digest, "issued": 1, "account": "user",
                                   "source": "apt", "scope": "upgrade", "targets": [row],
                                   "changes": [row], "repositories": ["stable"]]
        func preview(_ plan: [String: Any]) throws -> LinuxMaintenancePlan? {
            try request.decode(JSONSerialization.data(withJSONObject: ["schema": 1, "plan": plan]), account: "user").plan
        }
        let accepted = try #require(try preview(plan))
        let execute = LinuxMaintenanceRequest.execute(accepted)
        for (key, wrong) in ["source": "dnf5", "scope": "refresh", "account": "other", "id": "other",
                             "digest": "wrong", "repositories": ["x\u{202E}y"], "changes": [row, row],
                             "targets": []] as [String: Any] {
            var modified = plan
            modified[key] = wrong
            #expect(throws: RemoteLinuxError.self) { _ = try preview(modified) }
        }
        func receipt(_ plan: [String: Any], finished: Bool) throws -> Data {
            var record: [String: Any] = ["plan": plan, "started": 1, "result": "success"]
            if finished { record["finished"] = 2 }
            return try JSONSerialization.data(withJSONObject: ["schema": 1, "records": [record]])
        }
        let good = try receipt(plan, finished: true)
        #expect(try execute.decode(good, account: "user").records?.first?.plan == accepted)
        #expect(throws: RemoteLinuxError.self) { _ = try execute.decode(receipt(plan, finished: false), account: "user") }
        var other = plan
        other["digest"] = String(repeating: "b", count: 64)
        #expect(throws: RemoteLinuxError.self) { _ = try execute.decode(receipt(other, finished: true), account: "user") }
        let status = LinuxMaintenanceRequest.status("apt", scope: .upgrade, id: UUID().uuidString)
        #expect(throws: RemoteLinuxError.self) { _ = try status.decode(good, account: "user") }
    }

    @Test func onlyAcceptConsistentRemoteReceipts() throws {
        let selected = try #require(target())
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(selected))
        let id = UUID().uuidString.lowercased()
        let request = LinuxMaintenanceRequest.status("apt", scope: .upgrade, id: id)
        let history = LinuxMaintenanceRequest.history("apt", scope: .upgrade, before: 3)
        func record(_ id: String, targets: [Any], sequence: Int) -> [String: Any] {
            let plan: [String: Any] = ["id": id, "digest": String(repeating: "a", count: 64), "issued": 1,
                                       "account": "user", "source": "apt", "scope": "upgrade", "targets": targets,
                                       "changes": [row], "repositories": ["stable"]]
            return ["plan": plan, "started": 1, "result": "pending", "sequence": sequence]
        }
        func data(_ records: [[String: Any]], error: String? = nil) throws -> Data {
            var reply: [String: Any] = ["schema": 1, "records": records]
            reply["error"] = error
            return try JSONSerialization.data(withJSONObject: reply)
        }
        let newest = record(id, targets: [row], sequence: 2)
        let older = record(UUID().uuidString.lowercased(), targets: [row], sequence: 1)
        #expect(try request.decode(data([newest]), account: "user").records?.first?.result == .pending)
        #expect(try history.decode(data([newest, older]), account: "user").records?.count == 2)
        #expect(throws: RemoteLinuxError.self) { _ = try request.decode(data([newest], error: "denied"), account: "user") }
        #expect(throws: RemoteLinuxError.self) {
            _ = try request.decode(data([record(id, targets: [row, row], sequence: 2)]), account: "user")
        }
        for records in [[older, newest], [record(id, targets: [row], sequence: 3)]] {
            #expect(throws: RemoteLinuxError.self) { _ = try history.decode(data(records), account: "user") }
        }
    }
}
