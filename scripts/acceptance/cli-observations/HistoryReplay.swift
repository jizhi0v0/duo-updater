import Foundation
import os

/// A saved-host fixture. Only the SSH subprocess is substituted. The app
/// still chooses its device, asks for a managed list and consumes the result.
public struct HistoryReplay: Sendable {
    public enum State: Sendable, Equatable {
        case found, missing, legacy, offline, rekeyed, removal, choose, bound, edited
        case observationsOnly, unreadableChoice, restored, promoted, anotherKey, migrated, anotherAccount
        case deferredChoice, packageChecks
        case inventory(Inventory)
    }
    public enum Inventory: Sendable {
        case full, moved, addedLauncher, reconciled, copies, partial, replacement, stable
    }
    public enum Reset: Sendable { case connecting(CLIHistoryTarget), responding(CLIHistoryTarget) }
    let state: State
    let reset: Reset?
    let build: LinuxCLIManifest.Build
    let catalog: Data
    let release: String
    let packageChecks: [String: String]
    @TaskLocal static var current: Self?
    struct Traffic: Sendable {
        var inputs = 0
        var requests: [Data] = []
        var connectionLog: URL?
        var diagnostics: Data?
    }
    @TaskLocal static var traffic: OSAllocatedUnfairLock<Traffic>?
    // A button action starts a new UI task outside the driver's task locals.
    // Limit callbacks to the button being exercised in this interval.
    static let connection = OSAllocatedUnfairLock<Self?>(initialState: nil)
    private static let removals = OSAllocatedUnfairLock(initialState: 0)
    public static var removalCount: Int { removals.withLock { $0 } }

    @MainActor public static func withHost(_ state: State, manifest: LinuxCLIManifest, reset: Reset? = nil,
                                           refresh: @MainActor () async throws -> Void) async throws {
        let index = try BundledFingerprintIndex.load(from: [manifest.directory])
        defer { try? index.input.close() }
        guard let build = manifest.builds.first(where: { $0.abi == "aarch64" }),
              // Keep the same release throughout a sequence of saved-host queries.
              let item = index.releases.values.filter({ $0.name == "Graff" && $0.architecture == build.abi })
                  .min(by: { $0.sha256 < $1.sha256 }),
              let catalog = try index.input.readToEnd() else { throw RemoteLinuxError.invalidFingerprintIndex }
        let checks = state == .packageChecks ? try JSONDecoder().decode(LinuxTrace.self,
            from: Data(contentsOf: manifest.directory.appending(path: "fixture-aarch64.json"))).packageChecks : [:]
        let replay = Self(state: state, reset: reset, build: build, catalog: catalog, release: item.artifactID,
                          packageChecks: checks)
        if state == .rekeyed || state == .removal || state == .choose { connection.withLock { $0 = replay } }
        defer { connection.withLock { $0 = nil } }
        try await $current.withValue(replay) { try await refresh() }
    }

    func run(_ args: [String], input: FileHandle?, output: (@Sendable (Data) -> Void)?) async throws -> ChildProcess.Outcome {
        let invalid = RemoteLinuxError.invalidResponse
        guard let command = args.last else { throw invalid }
        if let traffic = Self.traffic {
            guard !args.contains(where: { $0.contains("private-command") }) else { throw invalid }
            if input != nil { traffic.withLock { $0.inputs += 1 } }
            if args.contains("-O"), let log = traffic.withLock({ $0.connectionLog }) {
                let bytes = try Data(contentsOf: log)
                traffic.withLock { $0.diagnostics = bytes }
            }
        }
        var data = Data()
        var status: Int32 = 0
        if args.contains("-vvvG") || args.contains("-G") || args.contains("-O") {
            // No configuration or live connection.
        } else if let index = args.firstIndex(of: "-E"), args.indices.contains(index + 1) {
            let log = URL(fileURLWithPath: args[index + 1])
            guard args.contains("example.invalid"), command.contains(build.sha256), log.lastPathComponent == "log",
                  log.deletingLastPathComponent().lastPathComponent.hasPrefix("duo-ssh-") else { throw invalid }
            let key = [State.rekeyed, .anotherKey, .migrated, .anotherAccount].contains(state) ? "second" : "first"
            let login = state == .anotherAccount ? "other" : "test"
            let info = "debug1: Server host key: fixture SHA256:\(key)\ndebug1: Authenticating to fixture as '\(login)'\n"
            try Data(info.utf8).write(to: log, options: .withoutOverwriting)
            Self.traffic?.withLock { $0.connectionLog = log }
            if case .connecting(let target) = reset { try await LocalIdentityStore.shared.reset(target) }
            if state == .offline { status = 255 }
            data = Data("Linux aarch64\0Linux aarch64 64 2-183\0Test\0\(build.sha256)  -\n\0\0".utf8)
        } else if state == .removal {
            // Observe an already approved CLI removal without executing it.
            let removal = RemoteLinuxClient.removalCommand(build).replacingOccurrences(of: "'", with: "'\\''")
            guard input == nil, command == "/bin/sh -c '\(removal)'" else { throw invalid }
            Self.removals.withLock { $0 += 1 }
        } else if state == .packageChecks, command.contains("capabilities --json") {
            data = Data("""
            {"platform":"linux","handshakeVersion":1,"backend":"apt","version":"\(build.version)",
             "build":"\(build.build)","channel":"\(build.channel)","operations":{"check":[1]},"manualOnly":true,
             "fingerprintIndexStdin":true,"fingerprintObservations":[4],"directory":{"version":1,"sources":[
             {"id":"apt","group":"APT","operations":{"check":[2]}},
             {"id":"dnf5","group":"DNF","operations":{"check":[2]}},
             {"id":"fingerprints","group":"CLI","operations":{"list":[3]}}]}}
            """.utf8)
        } else if state == .packageChecks {
            guard input == nil, let output, command.contains("check --source"), command.contains("--manual-only"),
                  let id = ["apt", "dnf5"].first(where: { command.contains($0) }),
                  let wire = packageChecks[id] else { throw invalid }
            data = Data(wire.utf8)
            output(data)
        } else if command.contains("capabilities --json") {
            let observed = switch state {
            case .legacy, .rekeyed: ""
            case .observationsOnly: #","fingerprintObservations":[4]"#
            default: #","fingerprintObservations":[4],"fingerprintBindings":[1]"#
            }
            data = Data("""
            {"platform":"linux","handshakeVersion":1,"backend":"fingerprints","version":"\(build.version)",
             "build":"\(build.build)","channel":"\(build.channel)","operations":{},"fingerprintIndexStdin":true,
             "directory":{"version":1,"sources":[{"id":"fingerprints","group":"CLI","operations":{"list":[3]}}]}\(observed)}
            """.utf8)
        } else if state != .rekeyed, command.contains("list --source"), let bytes = try input?.readToEnd() {
            if case .responding(let target) = reset { try await LocalIdentityStore.shared.reset(target) }
            if state == .legacy || state == .rekeyed {
                guard command.contains("--schema 3"), bytes == catalog, let output else { throw invalid }
                data = Data("""
                {"schemaVersion":3,"platform":"linux","source":"fingerprints","command":"list","rowCount":0,"indexRevision":4,"indexState":"current","unmatched":0}

                """.utf8)
                output(data)
            } else {
                guard command.contains("--schema 4"), let separator = bytes.firstIndex(of: 10),
                      bytes.dropFirst(separator + 1) == catalog,
                      let request = try JSONSerialization.jsonObject(with: bytes[..<separator]) as? [String: Any],
                      let salt = request["scopeSalt"] as? String, let scanID = request["scanID"] as? String
                else { throw invalid }
                Self.traffic?.withLock { $0.requests.append(Data(bytes[..<separator])) }
                let root = CLIIdentityToken.digest("fixture-root\0" + salt)
                let object = CLIIdentityToken.digest("fixture-object\0" + salt)
                let entry = CLIIdentityToken.digest("fixture-entry\0" + salt)
                if state == .missing {
                    guard request["priorRoot"] as? String == root, request["objects"] as? [String] == [object],
                          request["entries"] as? [String] == [entry] else { throw invalid }
                }
                var rows: [[String: String]] = state == .missing
                    ? [["objectToken": object, "observation": "missing"], ["entryToken": entry, "observation": "missing"]]
                    : [["objectToken": object, "entryToken": entry, "linkKind": "regular", "observation": "matched",
                        "artifactID": release]]
                var reasons: [String] = []
                if case .inventory(let step) = state {
                    rows = try inventory(step, request: request, salt: salt, root: root, object: object)
                    if step == .moved || step == .addedLauncher || step == .partial { reasons = ["unavailable"] }
                }
                if [.choose, .bound, .edited, .unreadableChoice, .migrated].contains(state) {
                    let name = "private-command"
                    let selected = LinuxObservationRequest(scopeSalt: salt).entryToken(name)
                    let instance = CLIIdentityToken.digest("unknown\0" + salt)
                    guard !args.contains(where: { $0.contains(name) }),
                          !String(decoding: bytes[..<separator], as: UTF8.self).contains(name),
                          let bindings = request["bindings"] as? [String: Any],
                          let objects = bindings["objects"] as? [[String: String]],
                          let tracked = request["objects"] as? [String],
                          let entries = request["entries"] as? [String] else { throw invalid }
                    let challenge: [String: String]
                    if state == .choose || state == .unreadableChoice {
                        guard let selection = bindings["selection"] as? [String: String],
                              selection["token"] == selected, entries == [selected], tracked.isEmpty, objects.isEmpty
                        else { throw invalid }
                        challenge = selection
                    } else {
                        guard bindings["selection"] == nil, objects.count == 1, objects[0]["token"] == instance,
                              Set(tracked) == [object, instance], Set(entries) == [entry, selected] else { throw invalid }
                        challenge = objects[0]
                    }
                    guard let key = challenge["salt"], LinuxCLIManifest.isSHA256(key), key != salt else { throw invalid }
                    let contents = CLIIdentityToken.digest(state == .edited ? "script-2" : "script-1")
                    if state == .unreadableChoice {
                        reasons = ["unreadable"]
                        rows.append(["objectToken": instance, "entryToken": selected, "linkKind": "regular",
                                     "observation": "unreadable"])
                    } else {
                        rows.append(["objectToken": instance, "entryToken": selected, "linkKind": "regular",
                                     "observation": "changed",
                                     "contentToken": CLIIdentityToken.digest("duo-bound-v1\0\(key)\0\(contents)")])
                    }
                } else if state == .promoted || state == .restored || state == .deferredChoice {
                    let selected = LinuxObservationRequest(scopeSalt: salt).entryToken("private-command")
                    let instance = CLIIdentityToken.digest("unknown\0" + salt)
                    var file = ["objectToken": instance, "entryToken": selected, "linkKind": "regular",
                                "observation": state == .promoted ? "matched" : "changed"]
                    if state == .promoted { file["artifactID"] = release }
                    rows.append(file)
                    if state == .deferredChoice {
                        // This page requested another object and one of its
                        // old names now points at the associated instance.
                        guard let objects = request["objects"] as? [String], objects.count == 1,
                              objects[0] != instance, let names = request["entries"] as? [String],
                              names.contains(selected) else { throw invalid }
                        rows.append(["objectToken": objects[0], "observation": "missing"])
                        for old in names where old != selected {
                            rows.append(["entryToken": old, "observation": "missing"])
                        }
                    }
                }
                let header: [String: Any] = ["schemaVersion": 4, "platform": "linux", "source": "fingerprints",
                    "command": "list", "catalogDigest": BundledFingerprintIndex.digest, "catalogRevision": 4,
                    "coverage": ["state": reasons.isEmpty ? "complete" : "partial", "scope": "userBin",
                                 "rootToken": root, "reasons": reasons],
                    "rowCount": rows.count, "unmatched": rows.contains {
                        $0["observation"] == "changed" || $0["observation"] == "unreadable"
                    } ? 1 : 0, "scanID": scanID]
                data = try JSONSerialization.data(withJSONObject: header) + Data([10])
                for row in rows { data += try JSONSerialization.data(withJSONObject: row) + Data([10]) }
            }
        } else { throw invalid }
        return .init(terminationStatus: status, uncaughtSignal: false, timedOut: false,
                     standardOutput: data, standardError: Data())
    }

    // Inspect the actual JSON delivered to SSH, including the entry tokens
    // from previous replies. A response is available only for that request.
    private func inventory(_ step: Inventory, request: [String: Any], salt: String, root: String,
                           object: String) throws -> [[String: String]] {
        let invalid = RemoteLinuxError.invalidResponse
        guard let entries = request["entries"] as? [String], let objects = request["objects"] as? [String],
              entries.count <= 4096, objects.count <= 4096 else { throw invalid }
        func expect(_ expectedObjects: Set<String>, _ expectedEntries: Set<String>) throws {
            guard objects.count == expectedObjects.count, Set(objects) == expectedObjects,
                  entries.count == expectedEntries.count, Set(entries) == expectedEntries,
                  (request["priorRoot"] as? String) == (expectedObjects.isEmpty ? nil : root)
            else { throw invalid }
        }
        func token(_ name: String) -> String { CLIIdentityToken.digest("inventory\0\(salt)\0\(name)") }
        func match(_ id: String, _ entry: String, _ kind: String = "regular") -> [String: String] {
            ["objectToken": id, "entryToken": entry, "linkKind": kind, "observation": "matched", "artifactID": release]
        }
        func gone(_ entry: String) -> [String: String] { ["entryToken": entry, "observation": "missing"] }
        let moved = token("moved"), added = token("added"), current = token("current")
        let hard = token("hard"), link = token("link"), next = token("next")
        let copy = token("independent"), other = token("other")
        func originalPage() -> [String] { (0..<4096).map { token("old-\($0)") } }
        switch step {
        case .full, .moved, .addedLauncher:
            let page = originalPage()
            if step == .full {
                try expect([], [])
                return [match(object, page[0])] + page.dropFirst().map { match(object, $0, "symlink") }
            }
            try expect([object], Set(page))
            let dangling = ["entryToken": page[1], "observation": "unavailable"]
            if step == .moved { return [match(object, moved), dangling] }
            // Move again. Even after excluding both current positives,
            // the first move and all 4,096 original entries need a recheck.
            return [match(object, current), match(object, added, "symlink"), dangling]
        case .reconciled, .copies:
            let pending = Set(originalPage() + [moved])
            guard pending.count == 4097, let deferred = pending.max() else { throw invalid }
            if step == .reconciled {
                // The sorted page must leave exactly the largest token for later.
                try expect([object], pending.subtracting([deferred]))
                return [match(object, current)] + entries.map(gone)
            }
            try expect([object], [deferred, added, current])
            return [match(object, current), match(object, hard, "hardLink"), match(object, link, "symlink"),
                    match(copy, other), gone(deferred), gone(added)]
        case .partial:
            try expect([object, copy], [current, hard, link, other])
            // The launcher no longer resolves. The copy omitted by this
            // partial listing cannot start its absence timer.
            return [match(object, next), match(object, hard, "hardLink"),
                    ["entryToken": link, "observation": "unavailable"]]
        case .replacement, .stable:
            var earlier = [current, hard, link]
            if step == .replacement { earlier.append(other) }
            try expect([object, copy], Set(earlier + [next]))
            return [match(copy, next), ["objectToken": object, "observation": "missing"]] + earlier.map(gone)
        }
    }
}
