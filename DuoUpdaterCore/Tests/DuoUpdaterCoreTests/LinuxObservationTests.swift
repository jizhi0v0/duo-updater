import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct LinuxObservationTests {
    private let object = String(repeating: "1", count: 64)
    private let root = String(repeating: "2", count: 64)
    private let entry = String(repeating: "3", count: 64)
    private let other = String(repeating: "4", count: 64)
    private let request = LinuxObservationRequest()

    private func catalog(_ request: LinuxObservationRequest? = nil) throws -> BundledFingerprintIndex {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try .load(from: [base.appending(path: "App/LinuxCLI")], request: request)
    }

    private func response(_ index: BundledFingerprintIndex, _ rows: [[String: Any]],
                          context: LinuxObservationRequest? = nil, edits: [String: Any] = [:],
                          terminate: Bool = true) throws -> LinuxPackageSnapshot {
        let input = context ?? request
        var header: [String: Any] = ["schemaVersion": 4, "command": "list", "source": "fingerprints",
            "platform": "linux", "catalogDigest": index.catalogDigest, "catalogRevision": index.catalogRevision,
            "scanID": input.scanID, "rowCount": rows.count, "unmatched": 0,
            "coverage": ["scope": "userBin", "state": "complete", "reasons": [], "rootToken": root]]
        header.merge(edits) { $1 }
        var data = Data()
        for line in [header] + rows {
            data += try JSONSerialization.data(withJSONObject: line) + Data([10])
        }
        if !terminate { data.removeLast() }
        return try LinuxObservations.snapshot(data, request: input, index: index,
            cli: .init(version: "0.7.0", build: nil, channel: nil),
            peer: .init(hostKey: "test", account: "test"), capture: true)
    }

    @Test func signedCatalogChangesBeforeLinuxHistoryPublication() async throws {
        let releases = CLICatalogTests()
        let store = LocalIdentityStore(directory: releases.root.appending(path: "history"), catalog: releases.cache)
        let target = CLIHistoryTarget.remote(UUID())
        let scope = CLIHistoryScope.linux(.init(hostKey: "test", account: "test"))
        try releases.cache.install(releases.signed(5))
        let context = try await store.prepare(store.begin(target), scope: scope)
        let index = try BundledFingerprintIndex.load(from: [], request: context.request, cache: releases.cache)
        defer { try? index.input.close() }
        let artifact = releases.records[1]
        let row = ["objectToken": object, "entryToken": entry, "linkKind": "regular",
                   "observation": "matched", "artifactID": artifact.linuxRelease.artifactID]
        let result = try response(index, [row], context: context.request)
        let batch = try CLIObservationBatch(snapshot: result, context: context, catalog: index.catalog)
        try releases.cache.install(releases.signed(6, releases.records.filter { $0 != artifact }, revoked: [artifact.sha256]))
        do {
            try await store.commit(context, batch: batch)
            Issue.record("The old Linux response was written after the catalog changed")
        } catch LocalIdentityStore.Failure.stale {}
        await store.finish(context.ticket)
        let failed = await store.history(for: target)
        #expect(failed.items.isEmpty && failed.lastScan == .failed && failed.lastSuccess == nil)
    }

    @Test func aLinuxFileIsOnlyChangedIfThePriorFingerprintWasChecked() async throws {
        let releases = CLICatalogTests()
        let store = LocalIdentityStore(directory: releases.root.appending(path: "history"), catalog: releases.cache)
        let target = CLIHistoryTarget.remote(UUID())
        let scope = CLIHistoryScope.linux(.init(hostKey: "test", account: "test"))
        let artifact = releases.records[1]
        func scan(matched: Bool) async throws -> CLIHistory.Item {
            let context = try await store.prepare(store.begin(target), scope: scope)
            let index = try BundledFingerprintIndex.load(from: [], request: context.request, cache: releases.cache)
            defer { try? index.input.close() }
            var row = ["objectToken": object, "entryToken": entry, "linkKind": "regular",
                       "observation": matched ? "matched" : "changed"]
            if matched { row["artifactID"] = artifact.linuxRelease.artifactID }
            let result = try response(index, [row], context: context.request, edits: ["unmatched": matched ? 0 : 1])
            let batch = try CLIObservationBatch(snapshot: result, context: context, catalog: index.catalog)
            try await store.commit(context, batch: batch)
            return try #require(await store.history(for: target).items.first)
        }
        // A damaged r6 recovers r5. That older catalog has no record
        // of this release, and the signed ledger did not withdraw it.
        try releases.cache.install(releases.signed(5, releases.records.filter { $0 != artifact }))
        let latest = try releases.signed(6)
        try releases.cache.install(latest)
        let original = try await scan(matched: true)
        #expect(original.confirmed && original.version == artifact.version)
        try Data().write(to: releases.root.appending(path: "catalog-6.json"))
        #expect(try releases.cache.current().revision == 5)
        for _ in 0..<2 {
            let hidden = try await scan(matched: false)
            #expect(hidden.id == original.id && !hidden.confirmed && hidden.version == nil)
            #expect(hidden.issue == .untrusted && hidden.change != .content)
        }
        try releases.cache.install(latest)
        let restored = try await scan(matched: true)
        #expect(restored.id == original.id && restored.confirmed && restored.version == original.version)
        #expect(restored.issue == nil && restored.change != .content)
        // If the bytes changed during fallback, the very first check
        // with the repaired catalog can already establish the edit.
        try Data().write(to: releases.root.appending(path: "catalog-6.json"))
        let hidden = try await scan(matched: false)
        #expect(hidden.issue == .untrusted && hidden.change != .content)
        try releases.cache.install(latest)
        let edited = try await scan(matched: false)
        #expect(edited.id == original.id && !edited.confirmed && edited.change == .content && edited.issue == nil)
    }

    @Test func scopedInputAndPublicArtifacts() throws {
        let index = try catalog(request)
        defer { try? index.input.close() }
        let raw = try #require(try index.input.readToEnd())
        let newline = try #require(raw.firstIndex(of: 10))
        let body = try #require(try JSONSerialization.jsonObject(with: raw[..<newline]) as? [String: Any])
        #expect(body["scopeSalt"] as? String == request.scopeSalt)
        #expect(body["scanID"] as? String == request.scanID)
        #expect(request.scopeSalt != LinuxObservationRequest().scopeSalt)
        let plain = try catalog()
        defer { try? plain.input.close() }
        #expect(try plain.input.readToEnd() == raw.dropFirst(newline + 1))
        let all = index.releases.values.enumerated().map { i, release -> [String: Any] in
            ["objectToken": String(format: "%064x", i), "entryToken": String(format: "%064x", 500 + i),
             "artifactID": release.artifactID, "observation": "matched", "linkKind": "regular"]
        }
        let snapshot = try response(index, all)
        #expect(snapshot.schema == 4 && snapshot.identifications.count == 231)
        #expect(Set(snapshot.packages.compactMap(\.fingerprint?.sha256)) == Set(index.releases.keys))
        #expect(snapshot.packages.allSatisfy { $0.candidateVersion == nil })
    }

    @Test func selectionStaysOnTheMacAndProofCannotBeCaptured() throws {
        for text in ["", ".", "..", "./tool", "folder/tool", "/tool", "x\n", "x\0y",
                     String(repeating: "é", count: 128)] {
            #expect(throws: CLIAssociationError.self) { try request.selecting(text, salt: other) }
        }
        let name = "Private tool; $example"
        let picking = try request.selecting(name, salt: other)
        let index = try catalog(picking)
        defer { try? index.input.close() }
        let bytes = try #require(try index.input.readToEnd())
        let fields = String(decoding: bytes.prefix { $0 != 10 }, as: UTF8.self)
        let chosen = request.entryToken(name)
        #expect(!fields.contains(name) && fields.contains(chosen) && fields.contains(other))
        #expect(picking.objects.isEmpty && picking.entries == [chosen])
        let row = ["objectToken": object, "entryToken": chosen, "observation": "changed", "linkKind": "regular"]
        let proven = row.merging(["contentToken": entry]) { $1 }
        let reply = try response(index, [proven], context: picking, edits: ["unmatched": 1])
        #expect(reply.wireOutput == nil && reply.packages.isEmpty && reply.identifications.isEmpty)
        #expect(reply.observations?.rows.first?.contentToken == entry)
        var plain = picking
        plain.bindings = nil
        for (input, wrong) in [(plain, proven), (picking, row),
                               (picking, row.merging(["contentToken": "short"]) { $1 })] {
            #expect(throws: RemoteLinuxError.self) {
                try response(index, [wrong], context: input, edits: ["unmatched": 1])
            }
        }
        var later = plain
        later.objects = [object]
        later.bindings = .init(objects: [.init(token: object, salt: other)])
        let hard = proven.merging(["entryToken": root, "linkKind": "hardLink"]) { $1 }
        _ = try response(index, [proven, hard], context: later, edits: ["unmatched": 1])
        let conflicting = hard.merging(["contentToken": root]) { $1 }
        #expect(throws: RemoteLinuxError.self) {
            try response(index, [proven, conflicting], context: later, edits: ["unmatched": 1])
        }
    }

    @Test func oneEntityManyEntriesAndIndependentCopies() throws {
        let index = try catalog()
        defer { try? index.input.close() }
        let artifact = try #require(index.releases.values.first)
        let rows: [[String: Any]] = ["symlink", "hardLink", "regular", "regular"].enumerated().map { i, kind in
            ["objectToken": i == 3 ? other : object, "entryToken": request.entryToken("private-\(i)"),
             "observation": "matched", "linkKind": kind, "artifactID": artifact.artifactID,
             "path": "private-file", "sha256": artifact.sha256]
        }
        let snapshot = try response(index, rows, edits: ["unmatched": 1, "unknown": "private-field"])
        #expect(snapshot.observations?.rows.count == 4)
        #expect(snapshot.packages.count == 2 && snapshot.identifications.count == 2)
        let original = try #require(snapshot.packages.first(where: { $0.entryID == Data(object.utf8) }))
        #expect(snapshot.linkCounts(for: original)?.hardLinks == 1)
        #expect(snapshot.linkCounts(for: original)?.symlinks == 1)
        #expect(Set(snapshot.packages.compactMap(\.fingerprintCopyLabel)) == ["#1", "#2"])
        let wire = String(decoding: try #require(snapshot.wireOutput), as: UTF8.self)
        #expect(!wire.contains("private") && !wire.contains(request.scopeSalt) && !wire.contains(artifact.sha256))
        #expect(wire.contains(artifact.artifactID))
        for bad in [Array(rows.prefix(2)), [rows[0], rows[0], rows[2]],
                    [rows[2], rows[0].merging(["linkKind": "regular"]) { $1 }],
                    [rows[2].merging(["artifactID": other]) { $1 }],
                    [rows[2], rows[0].merging(["artifactID": other]) { $1 }]] {
            #expect(throws: RemoteLinuxError.self) { try response(index, bad) }
        }
    }

    @Test func liveEntriesAndUnreportedExecutablesShareOneLimit() throws {
        let index = try catalog()
        defer { try? index.input.close() }
        let artifact = try #require(index.releases.values.first)
        let direct = ["objectToken": object, "entryToken": entry, "observation": "matched",
                      "linkKind": "regular", "artifactID": artifact.artifactID]
        let alias = direct.merging(["entryToken": other, "linkKind": "hardLink"]) { $1 }
        let full = try response(index, [direct, alias], edits: ["unmatched": 4094])
        #expect(full.packages.count == 1)
        #expect(throws: RemoteLinuxError.self) {
            try response(index, [direct, alias], edits: ["unmatched": 4095])
        }

        var target = request
        target.entries = [entry]
        var tracked = ["objectToken": object, "entryToken": entry, "observation": "changed", "linkKind": "regular"]
        let included = try response(index, [tracked], context: target, edits: ["unmatched": 4096])
        #expect(included.observationCoverage?.state == .complete)
        for kind in ["hardLink", "symlink"] {
            tracked["linkKind"] = kind
            let visible = try response(index, [tracked], context: target, edits: ["unmatched": 4095])
            #expect(visible.packages.isEmpty)
            #expect(throws: RemoteLinuxError.self) {
                try response(index, [tracked], context: target, edits: ["unmatched": 4096])
            }
        }
    }

    @Test func completenessRequiresTargetedProofForBothObjectAndEntries() throws {
        let index = try catalog()
        defer { try? index.input.close() }
        var target = request
        target.objects = [object]
        target.entries = [entry]
        target.priorRoot = root
        let absent = ["objectToken": object, "observation": "missing"]
        let gone = ["entryToken": entry, "observation": "missing"]
        let missing = try response(index, [absent, gone], context: target)
        #expect(missing.observationCoverage?.state == .complete)
        #expect(missing.packages.isEmpty && missing.observations?.rows.count == 2)
        let changed = ["objectToken": object, "entryToken": entry, "observation": "changed", "linkKind": "regular"]
        let unknown = try response(index, [changed], context: target, edits: ["unmatched": 1])
        #expect(unknown.packages.isEmpty)
        for rows in [[absent], [gone], [absent, gone, gone], [absent, changed], [changed, gone]] {
            #expect(throws: RemoteLinuxError.self) {
                try response(index, rows, context: target, edits: ["unmatched": 1])
            }
        }
        #expect(throws: RemoteLinuxError.self) { try response(index, [absent, gone]) }
        #expect(throws: RemoteLinuxError.self) { try response(index, [changed], edits: ["unmatched": 1]) }
        let partial: [String: Any] = ["coverage": ["scope": "userBin", "state": "partial",
                                                   "reasons": ["outOfScope"], "rootToken": root]]
        let link = ["entryToken": entry, "observation": "outOfScope"]
        let limited = try response(index, [link], context: target, edits: partial)
        #expect(limited.observationCoverage?.state == .partial)
        #expect(throws: RemoteLinuxError.self) { try response(index, [absent, gone], context: target, edits: partial) }
        #expect(throws: RemoteLinuxError.self) { try response(index, [link], context: target) }
        target.priorRoot = other
        #expect(throws: RemoteLinuxError.self) { try response(index, [absent, gone], context: target) }
        target.priorRoot = nil
        #expect(throws: RemoteLinuxError.self) { try response(index, [absent, gone], context: target) }
        let present = try response(index, [changed], context: target, edits: ["unmatched": 1])
        #expect(present.observationCoverage?.state == .complete)
    }

    @Test func rootlessCoverageOnlyDescribesAnUntargetedEmptyInventory() throws {
        let index = try catalog()
        defer { try? index.input.close() }
        let empty: [String: Any] = ["coverage": ["scope": "userBin", "state": "complete", "reasons": []]]
        let result = try response(index, [], edits: empty)
        #expect(result.packages.isEmpty && result.observationCoverage?.state == .complete)
        #expect(result.observationCoverage?.rootToken == nil)
        var prior = request
        prior.priorRoot = root
        _ = try response(index, [], context: prior, edits: empty)
        prior.objects = [object]
        #expect(throws: RemoteLinuxError.self) { try response(index, [], context: prior, edits: empty) }
        prior.objects = []
        prior.entries = [entry]
        #expect(throws: RemoteLinuxError.self) { try response(index, [], context: prior, edits: empty) }
        let row = ["objectToken": object, "entryToken": entry, "linkKind": "regular",
                   "observation": "matched", "artifactID": try #require(index.releases.values.first).artifactID]
        #expect(throws: RemoteLinuxError.self) { try response(index, [row], edits: empty) }
        #expect(throws: RemoteLinuxError.self) {
            try response(index, [], edits: empty.merging(["unmatched": 1]) { _, new in new })
        }
    }

    @Test func rejectsStaleMislabeledOrTruncatedObservations() throws {
        let index = try catalog()
        defer { try? index.input.close() }
        let bad: [[String: Any]] = [
            ["scanID": other], ["rowCount": 1], ["catalogRevision": 3], ["catalogDigest": object],
            ["source": "apt"], ["schemaVersion": 3], ["command": "check"], ["unmatched": 4097],
            ["coverage": ["scope": "userBin", "state": "partial", "reasons": [], "rootToken": root]],
            ["coverage": ["scope": "elsewhere", "state": "complete", "reasons": [], "rootToken": root]],
            ["coverage": ["scope": "userBin", "state": "complete", "reasons": ["unstable"], "rootToken": root]]
        ]
        for edits in bad {
            #expect(throws: RemoteLinuxError.self) { try response(index, [], edits: edits) }
        }
        #expect(throws: RemoteLinuxError.self) { try response(index, [], terminate: false) }
        do {
            _ = try response(index, [], edits: ["coverage": ["scope": "userBin", "state": "failed",
                                                             "reasons": ["rootUnavailable"]]])
            Issue.record("An unavailable root must clear the current result")
        } catch RemoteLinuxError.observationFailed(let coverage) {
            #expect(coverage.reasons == [.rootUnavailable])
        }
    }
}
