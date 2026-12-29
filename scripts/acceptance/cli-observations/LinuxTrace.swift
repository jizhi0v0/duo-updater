import CryptoKit
import Foundation
import os

/// Public fixture data produced from the exact signed app's archived ELF
/// executables at build time. Neither Mac needs a live remote host.
public struct LinuxTrace: Decodable, Sendable {
    let digest: String
    let capabilities: String
    let legacy: String
    let initial: String
    let absentParent: String
    let absentBin: String
    let inaccessible: String
    let lost: String
    let removedEmpty: String
    let partial: String
    let revision5: String
    let unlisted: String
    let restored: String
    let edited: String
    let unknownChoice: String
    let editedChoice: String
    let knownChoice: String
    let legacy5: String
    let links: String
    let copies: String
    let replaced: String
    let denied: String
    let missing: String
    let script: BindingTrace
    let compiled: BindingTrace
    let changedRoot: String
    let unanchored: String
    let homeChecks: [String]
    let packageChecks: [String: String]

    public enum Scenario: Sendable { case legacy, initial, partial, copies, systemChecks, futureLedger }
    private static let attempts = OSAllocatedUnfairLock(initialState: 0)
    public static var sshAttempts: Int { attempts.withLock { $0 } }

    private struct Replay: Sendable {
        let trace: LinuxTrace
        let catalog: Data
        let scenario: Scenario
        var managed: String?
        var legacy: Bool { scenario == .legacy }
        var updated = false
    }
    @TaskLocal private static var replay: Replay?

    public static func withCommand(_ manifest: LinuxCLIManifest, scenario: Scenario,
                                   run: @Sendable (RemoteLinuxClient, URL) async -> Int32) async throws -> Int32 {
        let directory = manifest.directory
        let trace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: directory.appending(path: "fixture-aarch64.json")))
        guard let build = manifest.builds.first(where: { $0.abi == "aarch64" }), build.sha256 == trace.digest
        else { throw RemoteLinuxError.invalidResponse }
        let catalog = try Data(contentsOf: directory.appending(path: "fingerprints-r4.json"))
        let existing = scenario == .futureLedger
        let fixture = Replay(trace: trace, catalog: catalog, scenario: scenario, managed: existing ? nil : build.sha256)
        let client = RemoteLinuxClient(destination: try .init(host: "fixture.invalid"))
        let cache = CLICatalogCache.shared
        if existing {
            guard let root = ProcessInfo.processInfo.environment["DUO_STATE_DIR"], !root.isEmpty,
                  cache.directory.path.hasPrefix(root + "/"), try cache.current().latest == nil
            else { throw RemoteLinuxError.invalidResponse }
            // Publishing history can already have created the empty lock directory.
            let files = FileManager.default
            if files.fileExists(atPath: cache.directory.path) {
                guard try files.contentsOfDirectory(atPath: cache.directory.path).isEmpty
                else { throw RemoteLinuxError.invalidResponse }
            }
            try cache.install(Data(contentsOf: directory.appending(path: "rehearsal-v5.json")))
            let state = cache.directory.appending(path: "state.json")
            var ledger = try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as! [String: Any]
            ledger["version"] = 2
            try JSONSerialization.data(withJSONObject: ledger, options: [.sortedKeys]).write(to: state)
            do {
                _ = try cache.current()
                throw RemoteLinuxError.invalidResponse
            } catch CLICatalogError.unsupported {}
        }
        let status = await $replay.withValue(fixture) { await run(client, directory.appending(path: "manifest.json")) }
        if existing {
            for file in ["state.json", "catalog-5.json"] {
                try FileManager.default.removeItem(at: cache.directory.appending(path: file))
            }
            guard try cache.current().latest == nil else { throw RemoteLinuxError.invalidResponse }
        }
        return status
    }

    /// Only the SSH launch in the exported test target is replaced. Bind the
    /// reply's echo to this query's fresh scan ID. Targeted traces below are
    /// also decoded verbatim, against their exact original requests.
    static func run(
        _ executable: String, _ args: [String], environment: [String: String],
        standardOutput: ChildProcess.OutputPolicy, deadline: ChildProcess.Deadline,
        onCancel: ChildProcess.Cancellation, onOutputChunk: (@Sendable (Data) -> Void)?,
        inputFile: FileHandle?, outputLimits: ChildProcess.OutputLimits
    ) async throws -> ChildProcess.Outcome {
        // Count failed and unexpected launches too, even without a replay.
        attempts.withLock { $0 += 1 }
        let invalid = RemoteLinuxError.invalidResponse
        if let replay = MaintenanceReplay.current, executable == "/usr/bin/ssh" {
            return try await replay.run(args, input: inputFile, output: onOutputChunk)
        }
        if let history = HistoryReplay.current ?? HistoryReplay.connection.withLock({ $0 }), executable == "/usr/bin/ssh" {
            return try await history.run(args, input: inputFile, output: onOutputChunk)
        }
        guard let replay, executable == "/usr/bin/ssh", let command = args.last else { throw invalid }
        var data = Data()
        if args.contains("-vvvG") || args.contains("-G") || args.contains("-O") {
            // No local overrides or live socket.
        } else if let index = args.firstIndex(of: "-E"), args.indices.contains(index + 1) {
            let log = URL(fileURLWithPath: args[index + 1])
            guard args.contains("fixture.invalid"), log.lastPathComponent == "log",
                  log.deletingLastPathComponent().lastPathComponent.hasPrefix("duo-ssh-") else { throw invalid }
            if let digest = replay.managed {
                guard command.contains(digest) else { throw invalid }
                data = Data("Linux aarch64\0Linux aarch64 64 2-183\0Test\0\(digest)  -\n\0\0".utf8)
            } else if command != "true" { throw invalid }
            let info = "debug1: Server host key: fixture SHA256:fixture\ndebug1: Authenticating to fixture as 'test'\n"
            try Data(info.utf8).write(to: log, options: .withoutOverwriting)
        } else if command.contains("capabilities --json") {
            data = Data(replay.trace.capabilities.utf8)
            if replay.legacy {
                var handshake = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                handshake.removeValue(forKey: "fingerprintObservations")
                handshake.removeValue(forKey: "fingerprintBindings")
                data = try JSONSerialization.data(withJSONObject: handshake)
            } else if replay.scenario == .systemChecks {
                // The offline Debian images advertise APT. Add a second schema 2 backend.
                guard var handshake = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      var directory = handshake["directory"] as? [String: Any],
                      var sources = directory["sources"] as? [[String: Any]] else { throw invalid }
                sources.append(["id": "dnf5", "group": "DNF", "operations": ["list": [2], "check": [2]]])
                directory["sources"] = sources
                handshake["directory"] = directory
                data = try JSONSerialization.data(withJSONObject: handshake)
            }
        } else if replay.scenario == .systemChecks {
            guard inputFile == nil, args.contains("-n"), let onOutputChunk,
                  let id = ["apt", "dnf5"].first(where: { id in
                      let check = "exec '/fixture/duo' check --source '\(id)' --json --schema 2"
                      return command == "/bin/sh -c '" + check.replacingOccurrences(of: "'", with: "'\\''") + "'"
                  }), let reply = replay.trace.packageChecks[id] else { throw invalid }
            data = Data(reply.utf8)
            onOutputChunk(data)
        } else {
            let schema = replay.legacy ? 3 : 4
            let digest = SHA256.hash(data: replay.catalog).map { String(format: "%02x", $0) }.joined()
            guard command.contains("list --source"), command.contains("fingerprints"),
                  command.contains("--json --schema \(schema) --index-stdin current " + digest),
                  let input = try inputFile?.readToEnd() else { throw invalid }
            if replay.legacy {
                guard input == replay.catalog, let onOutputChunk else { throw invalid }
                data = Data((replay.updated ? replay.trace.legacy5 : replay.trace.legacy).utf8)
                onOutputChunk(data)
            } else {
                guard let split = input.firstIndex(of: 10), input.dropFirst(split + 1) == replay.catalog,
                      let info = try JSONSerialization.jsonObject(with: input[..<split]) as? [String: Any],
                      let scan = info["scanID"] as? String, LinuxCLIManifest.isSHA256(scan),
                      let salt = info["scopeSalt"] as? String, LinuxCLIManifest.isSHA256(salt),
                      info["objects"] as? [String] == [], info["entries"] as? [String] == [] else { throw invalid }
                let number: Int, wire: String
                switch replay.scenario {
                case .initial: (number, wire) = replay.updated ? (10, replay.trace.revision5) : (1, replay.trace.initial)
                case .partial: (number, wire) = (11, replay.trace.partial)
                case .copies: (number, wire) = (12, replay.trace.copies)
                default: throw invalid
                }
                let echo = String(format: "%064x", number)
                data = Data(wire.replacingOccurrences(of: echo, with: scan).utf8)
            }
        }
        guard data.count <= outputLimits.stdout else { throw invalid }
        return .init(terminationStatus: 0, uncaughtSignal: false, timedOut: false,
                     standardOutput: data, standardError: Data())
    }

    static func verify(_ manifest: LinuxCLIManifest, index: BundledFingerprintIndex, catalog: Data) async throws -> (LinuxPackageSnapshot, LinuxPackageSnapshot) {
        let invalid = RemoteLinuxError.invalidResponse
        var apt: LinuxPackageSnapshot?
        var absent: LinuxPackageSnapshot?
        for abi in ["aarch64", "x86_64"] {
            let resource = manifest.directory.appending(path: "fixture-\(abi).json")
            let trace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: resource))
            let capabilities = try JSONDecoder().decode(LinuxCapabilities.self, from: Data(trace.capabilities.utf8))
            try capabilities.validate()
            guard let build = manifest.builds.first(where: { $0.abi == abi }),
                  build.sha256 == trace.digest, capabilities.build == build.build,
                  capabilities.version == build.version, capabilities.channel == build.channel,
                  capabilities.supportsObservations, capabilities.supportsBindings else { throw invalid }
            try trace.script.check("d", start: 20, index: index, cli: build.identity)
            try trace.compiled.check("e", start: 30, index: index, cli: build.identity)
            let client = RemoteLinuxClient(destination: try .init(host: "fixture.invalid"))
            for legacy in [true, false] {
                let replay = Replay(trace: trace, catalog: catalog, scenario: legacy ? .legacy : .initial)
                let result = try await $replay.withValue(replay) {
                    try await client.query(.list, using: .existing(absolutePath: "/fixture/duo"), sourceID: "fingerprints",
                                           captureWireOutput: true, catalogDirectories: [manifest.directory])
                }
                guard result.schema == (legacy ? 3 : 4), result.packages.count == 1,
                      let tool = result.packages.first, tool.name == "Graff", tool.architecture == abi,
                      tool.installedVersion == "0.302.74.110", tool.candidateVersion == nil,
                      let key = tool.entryID, result.identifications[key]?.product == .graff,
                      let publicDigest = tool.fingerprint?.sha256, let wire = result.wireOutput,
                      String(decoding: wire, as: UTF8.self).contains(publicDigest) == legacy else { throw invalid }
            }

            let checks = Replay(trace: trace, catalog: catalog, scenario: .systemChecks)
            try await $replay.withValue(checks) {
                let selection = RemoteLinuxClient.Selection.existing(absolutePath: "/fixture/duo")
                do {
                    _ = try await client.query(.list, using: selection, sourceID: "fingerprints", catalogDirectories: [])
                    throw invalid
                } catch RemoteLinuxError.invalidFingerprintIndex {}
                for (id, name, version, count) in [("apt", "duo-independent", "1.1-1", 3),
                                                   ("dnf5", "vim-minimal", "2:9.2.1302-3.fc43", 1)] {
                    let result = try await client.query(.check, using: selection, sourceID: id,
                                                        captureWireOutput: true, catalogDirectories: [])
                    guard result.operation == .check, result.sourceID == id, result.schema == 2,
                          result.fingerprints == nil, result.observations == nil, result.summary?.complete == true,
                          result.packages.count == count, result.packages.contains(where: {
                              $0.name == name && $0.candidateVersion == version && $0.fingerprint == nil
                          }), let bytes = result.wireOutput, String(decoding: bytes, as: UTF8.self) == trace.packageChecks[id]
                    else { throw invalid }
                    if id == "apt" && abi == "aarch64" { apt = result }
                }
            }
            let scans = ["capabilities", "legacy", "legacy5"] + ([1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15, 16, 17] + Array(20...23) + Array(30...33) + Array(40...45)).map { "scan-\($0)" }
            guard Set(scans).isSubset(of: trace.homeChecks) else { throw invalid }

            var target = LinuxObservationRequest(scopeSalt: String(repeating: "a", count: 64))
            func parse(_ wire: String, _ number: Int) throws -> LinuxPackageSnapshot {
                target.scanID = String(format: "%064x", number)
                let bytes = Data(wire.utf8)
                let response = try LinuxObservations.snapshot(bytes, request: target, index: index, cli: build.identity,
                    peer: .init(hostKey: "fixture", account: "test"), capture: true)
                guard response.wireOutput == bytes else { throw invalid }
                return response
            }
            func empty(_ wire: String, _ number: Int) throws -> LinuxPackageSnapshot {
                let response = try parse(wire, number)
                guard response.packages.isEmpty, response.fingerprints?.unmatched == 0,
                      response.observationCoverage?.state == .complete, response.observationCoverage?.rootToken == nil,
                      response.observationCoverage?.explanation == nil else { throw invalid }
                return response
            }
            func unavailable(_ wire: String, _ number: Int) throws {
                do {
                    _ = try parse(wire, number)
                    throw invalid
                } catch RemoteLinuxError.observationFailed(let coverage) {
                    guard coverage.reasons == [.rootUnavailable] else { throw invalid }
                }
            }
            _ = try empty(trace.absentParent, 13)
            absent = try empty(trace.absentBin, 14)
            try unavailable(trace.inaccessible, 15)
            let first = try parse(trace.initial, 1)
            let entry = target.entryToken("private-tool")
            guard let initial = first.observations?.rows.first, initial.entryToken == entry,
                  let object = initial.objectToken, let root = first.observationCoverage?.rootToken else { throw invalid }
            // An empty directory may vanish, then reappear with the first tool.
            let store = LocalIdentityStore.shared
            let device = CLIHistoryTarget.remote(UUID())
            let scope = CLIHistoryScope.linux(.init(hostKey: "fixture", account: "test"))
            let seed = try await store.prepare(store.begin(device), scope: scope)
            try await store.commit(seed, batch: .init(root: root, complete: true))
            for (number, wire) in [(17, trace.removedEmpty), (13, trace.absentParent), (14, trace.absentBin),
                                   (1, trace.initial)] {
                let context = try await store.prepare(store.begin(device), scope: scope)
                guard context.request.priorRoot == (number == 17 ? root : nil),
                      context.request.objects.isEmpty, context.request.entries.isEmpty else { throw invalid }
                let echo = String(format: "%064x", number)
                let bytes = Data(wire.replacingOccurrences(of: echo, with: context.request.scanID).utf8)
                let result = try LinuxObservations.snapshot(bytes, request: context.request, index: index,
                    cli: build.identity, peer: .init(hostKey: "fixture", account: "test"), capture: false)
                try await store.commit(context, batch: CLIObservationBatch(snapshot: result, context: context, catalog: index.catalog))
                let history = await store.history(for: device)
                guard history.lastScan == .complete, history.lastSuccess != nil, history.pausedCount == 0,
                      history.items.count == (number == 1 ? 1 : 0) else { throw invalid }
            }
            target.priorRoot = root
            _ = try empty(trace.removedEmpty, 17)
            target.entries = [entry]
            target.objects = [object]
            try unavailable(trace.lost, 16)
            let linked = try parse(trace.links, 2)
            guard linked.packages.count == 2, let rows = linked.observations?.rows,
                  rows.contains(where: { $0.observation == .missing && $0.entryToken == entry }),
                  rows.contains(where: { $0.entryToken == target.entryToken("private-moved") && $0.objectToken == object }),
                  rows.contains(where: { $0.entryToken == target.entryToken("private-copy") && $0.objectToken != object }),
                  rows.filter({ $0.objectToken == object && $0.linkKind == .hardLink }).count == 1,
                  rows.filter({ $0.objectToken == object && $0.linkKind == .symlink }).count == 1 else { throw invalid }
            let replaced = try parse(trace.replaced, 3)
            let denied = try parse(trace.denied, 4)
            let missing = try parse(trace.missing, 5)
            guard let new = replaced.observations?.rows.first(where: { $0.observation == .matched }),
                  new.objectToken != object, new.entryToken == entry,
                  replaced.observations?.rows.contains(where: { $0.objectToken == object && $0.observation == .missing }) == true,
                  denied.observationCoverage?.state == .partial, denied.observationCoverage?.reasons == [.unreadable],
                  denied.observations?.rows.map(\.observation) == [.unreadable],
                  missing.observationCoverage?.state == .complete,
                  missing.observations?.rows.map(\.observation) == [.missing, .missing] else { throw invalid }
            let changed = try parse(trace.changedRoot, 6)
            target.priorRoot = nil
            let unanchored = try parse(trace.unanchored, 7)
            guard changed.observationCoverage?.reasons == [.rootChanged],
                  changed.observationCoverage?.rootToken != root,
                  unanchored.observationCoverage?.reasons == [.unavailable],
                  unanchored.observationCoverage?.rootToken == changed.observationCoverage?.rootToken else { throw invalid }
            for result in [changed, unanchored] {
                guard result.observationCoverage?.state == .partial,
                      result.packages.map(\.name) == ["Graff"], result.observations?.rows.map(\.observation) == [.matched],
                      result.observations?.rows.first?.entryToken == target.entryToken("private-fresh") else { throw invalid }
            }
        }
        print("CASE packaged-linux-observations")
        print("CASE production-client-negotiation")
        print("CASE replaced-root-positive-only")
        print("CASE package-checks-without-inventory")
        print("CASE temporary-home-unchanged")
        print("CASE packaged-script-and-elf-associations")
        guard let apt, let absent else { throw invalid }
        print("CASE packaged-optional-root-and-failures")
        print("CASE optional-folder-history-recheck")
        return (apt, absent)
    }

    static func verifyDownloaded(_ manifest: LinuxCLIManifest) async throws {
        let index = try BundledFingerprintIndex.load(from: [manifest.directory])
        defer { try? index.input.close() }
        guard index.catalogRevision == 5, index.catalogDigest != BundledFingerprintIndex.digest,
              index.releases.count == 231, let catalog = try index.input.readToEnd() else {
            throw RemoteLinuxError.invalidFingerprintIndex
        }
        for abi in ["aarch64", "x86_64"] {
            let resource = manifest.directory.appending(path: "fixture-\(abi).json")
            let trace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: resource))
            let client = RemoteLinuxClient(destination: try .init(host: "fixture.invalid"))
            for legacy in [true, false] {
                let replay = Replay(trace: trace, catalog: catalog, scenario: legacy ? .legacy : .initial, updated: true)
                let result = try await $replay.withValue(replay) {
                    try await client.query(.list, using: .existing(absolutePath: "/fixture/duo"), sourceID: "fingerprints",
                                           catalogDirectories: [manifest.directory])
                }
                guard result.schema == (legacy ? 3 : 4), result.fingerprints?.indexRevision == 5,
                      result.packages.count == 1, let item = result.packages.first, item.name == "Graff",
                      item.architecture == abi, item.installedVersion == "0.302.74.110", item.candidateVersion == nil,
                      let key = item.entryID, result.identifications[key]?.product == .graff
                else { throw RemoteLinuxError.invalidResponse }
            }
        }
        print("CASE updated-catalog-on-both-linux-protocols")
    }
}

/// Recheck unmodified selection and subsequent challenges from both
/// packaged probes. The driver must not expose binding replies as raw JSON.
struct BindingTrace: Decodable, Sendable {
    let selected: String
    let renamed: String
    let changed: String
    let replaced: String

    func check(_ marker: String, start: Int, index: BundledFingerprintIndex, cli: LinuxCLIIdentity) throws {
        let invalid = RemoteLinuxError.invalidResponse
        let salt = String(repeating: marker, count: 64)
        let scope = String(repeating: "a", count: 64)
        var request = try LinuxObservationRequest(scopeSalt: scope).selecting("private-unknown", salt: salt)
        func read(_ wire: String, _ number: Int) throws -> LinuxObservations {
            request.scanID = String(format: "%064x", number)
            let result = try LinuxObservations.snapshot(Data(wire.utf8), request: request, index: index, cli: cli,
                peer: .init(hostKey: "fixture", account: "test"), capture: true)
            guard let observations = result.observations, result.packages.isEmpty, result.identifications.isEmpty,
                  result.wireOutput == nil, observations.coverage.state == .complete else { throw invalid }
            return observations
        }
        let first = try read(selected, start + 0)
        guard first.rows.count == 1, let row = first.rows.first, let object = row.objectToken,
              let proof = row.contentToken, row.entryToken == request.entries.first else { throw invalid }
        request.priorRoot = first.coverage.rootToken
        request.objects = [object]
        request.bindings = .init(objects: [.init(token: object, salt: salt)])
        let moved = try read(renamed, start + 1)
        let same = moved.rows.filter { $0.objectToken == object }
        guard same.count == 2, same.allSatisfy({ $0.contentToken == proof }),
              same.contains(where: { $0.linkKind == .symlink }),
              same.contains(where: { $0.entryToken == request.entryToken("private-new") }),
              let copy = moved.rows.first(where: { $0.entryToken == row.entryToken }),
              copy.objectToken != nil, copy.objectToken != object, copy.contentToken == nil else { throw invalid }
        let edited = try read(changed, start + 2)
        guard let new = edited.rows.first(where: { $0.objectToken == object })?.contentToken, new != proof
        else { throw invalid }
        let replacement = try read(replaced, start + 3)
        guard replacement.rows.count == 2, replacement.rows.allSatisfy({ $0.observation == .missing }),
              replacement.rows.contains(where: { $0.objectToken == object }) else { throw invalid }
    }
}
