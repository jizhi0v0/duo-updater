import CryptoKit
import Foundation

/// Built only in the acceptance export. Check the embedded binaries, replay
/// responses from the supported Linux targets, then vary hostile wire fields.
public struct ObservationSamples: Sendable {
    public let source: LinuxPackageSource
    public let absent: LinuxPackageSnapshot
    public let complete: LinuxPackageSnapshot
    public let partial: LinuxPackageSnapshot
    public let otherRelease: LinuxPackageSnapshot
    public let aptSource: LinuxPackageSource
    public let apt: LinuxPackageSnapshot
    public let failure: RemoteLinuxError

    private enum Failure: Error { case mismatch(Int) }
    private static func require(_ value: Bool, _ line: Int = #line) throws {
        guard value else { throw Failure.mismatch(line) }
    }

    private static func binaries(_ manifest: LinuxCLIManifest) async throws {
        let abis: [String: (UInt8, UInt8)] = [
            "aarch64": (2, 183), "x86_64": (2, 62), "i686": (1, 3),
            "armv7": (1, 40), "powerpc64le": (2, 21), "riscv64": (2, 243)
        ]
        try require(Set(manifest.builds.map(\.abi)) == Set(abis.keys))
        for build in manifest.builds {
            let archive = manifest.directory.appending(path: build.archive)
            let output = try await ChildProcess.run(
                "/usr/bin/tar", ["-xOzf", archive.path, "duo"],
                deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(11)),
                onCancel: .terminateChild, outputLimits: .init(stdout: build.size, stderr: 16_384))
            let bytes = output.standardOutput
            let (width, machine) = abis[build.abi]!
            try require(output.succeeded && !output.timedOut && bytes.count == build.size && bytes.count > 64)
            try require(bytes.starts(with: [127, 69, 76, 70, width, 1, 1]) && bytes[18] == machine && bytes[19] == 0)
            try require(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == build.sha256)
            func contains(_ value: String) -> Bool { bytes.range(of: Data(value.utf8)) != nil }
            try require(build.version.compare("0.8.1", options: .numeric) != .orderedAscending
                        && contains(build.build) && contains(build.version) && contains("capabilities"))
            let supported = ["aarch64", "x86_64"].contains(build.abi)
            try require(contains("duo-cli-v1") == supported && contains("duo-artifact-v1") == supported)
            if supported { try require(contains("fingerprintObservations") && contains("fingerprintBindings")
                                       && build.channel == "ci") }
        }
        print("CASE verify-embedded-elf-builds")
    }

    public static func run(_ manifest: LinuxCLIManifest) async throws -> Self {
        try await binaries(manifest)
        let build = manifest.builds.first { $0.abi == "aarch64" }!
        func negotiate(_ feature: Bool, channel: String = "ci") throws -> LinuxCapabilities {
            let extra = feature ? #","fingerprintObservations":[4]"# : ""
            let handshake = """
            {"platform":"linux","handshakeVersion":1,"backend":"apt","build":"\(build.build)",
             "channel":"\(channel)","version":"\(build.version)","operations":{"list":[1],"check":[1]},
             "directory":{"version":1,"sources":[{"id":"apt","group":"APT","operations":{"list":[2],"check":[2]}},
             {"id":"fingerprints","group":"CLI","operations":{"list":[3]}}]},"fingerprintIndexStdin":true\(extra)}
            """
            let caps = try JSONDecoder().decode(LinuxCapabilities.self, from: Data(handshake.utf8))
            try caps.validate()
            return caps
        }
        let current = try negotiate(true)
        let legacy = try negotiate(false)
        let stable = try negotiate(true, channel: "stable")
        let source = try current.source("fingerprints")
        let oldSchema = try legacy.source("fingerprints").schema(for: .list, directed: true)
        try require(current.supportsObservations && !legacy.supportsObservations && oldSchema == 3)
        try require(!stable.supportsObservations && !stable.sources.contains(where: \.isFingerprintSource))
        let scheduled = LinuxSourceQuery.plan(current.sources, operations: [.list, .check])
        let manual = LinuxSourceQuery.plan(current.sources, operations: [.list, .check], includeFingerprints: true)
        try require(scheduled.count == 2 && scheduled.allSatisfy { $0.source.id == "apt" })
        try require(manual.filter { $0.source.isFingerprintSource }.map(\.operation) == [.list])
        print("CASE negotiate-v4-or-legacy")

        let request = LinuxObservationRequest()
        let index = try BundledFingerprintIndex.load(from: [manifest.directory], request: request)
        defer { try? index.input.close() }
        let plain = try BundledFingerprintIndex.load(from: [manifest.directory])
        defer { try? plain.input.close() }
        let input = try index.input.readToEnd()!
        let split = input.firstIndex(of: 10)!
        let prefix = try JSONSerialization.jsonObject(with: input[..<split]) as! [String: Any]
        let catalog = try plain.input.readToEnd()!
        try require(input.dropFirst(split + 1) == catalog && prefix["scopeSalt"] as? String == request.scopeSalt
                    && prefix["scanID"] as? String == request.scanID)
        try require(request.scopeSalt != LinuxObservationRequest().scopeSalt && request.objects.isEmpty && request.entries.isEmpty)
        print("CASE private-scoped-input")
        let (apt, absent) = try await LinuxTrace.verify(manifest, index: index, catalog: catalog)

        let release = index.releases.values.first { $0.name == "Graff" && $0.architecture == "aarch64" }!
        let marker = "unrecognized-private-field"
        func token(_ n: Int) -> String { String(format: "%064x", n) }
        let root = token(10)
        func parse(_ rows: [[String: String]], context: LinuxObservationRequest? = nil,
                   reasons: [String] = [], changes: [String: Any] = [:]) throws -> LinuxPackageSnapshot {
            let query = context ?? request
            let coverage: [String: Any] = [
                "scope": "userBin", "state": reasons.isEmpty ? "complete" : "partial", "reasons": reasons, "rootToken": root
            ]
            var header: [String: Any] = [
                "schemaVersion": 4, "platform": "linux", "source": "fingerprints", "command": "list",
                "scanID": query.scanID, "catalogRevision": BundledFingerprintIndex.revision,
                "catalogDigest": BundledFingerprintIndex.digest, "coverage": coverage,
                "rowCount": rows.count, "unmatched": 1, "extra": marker
            ]
            header.merge(changes) { $1 }
            var wire = try JSONSerialization.data(withJSONObject: header) + Data([10])
            for item in rows {
                wire += try JSONSerialization.data(withJSONObject: item) + Data([10])
            }
            return try LinuxObservations.snapshot(wire, request: query, index: index, cli: build.identity,
                                                  peer: .init(hostKey: "fixture", account: "fixture"), capture: true)
        }
        func match(_ object: Int, _ entry: Int, _ kind: String) -> [String: String] {
            ["objectToken": token(object), "entryToken": token(entry), "linkKind": kind,
             "observation": "matched", "artifactID": release.artifactID, "ignored": marker]
        }
        let rows = [match(1, 3, "regular"), match(1, 4, "hardLink"), match(1, 5, "symlink"),
                    match(1, 7, "symlink"), match(2, 6, "regular")]
        let complete = try parse(rows)
        let partial = try parse(rows, reasons: ["hashLimit"])
        let text = String(decoding: complete.wireOutput!, as: UTF8.self)
        try require(complete.packages.count == 2 && complete.identifications.count == 2
                    && complete.fingerprints?.unmatched == 1 && complete.observationCoverage?.state == .complete)
        try require(text.contains(release.artifactID) && !text.contains(release.sha256)
                    && !text.contains(request.scopeSalt) && !text.contains(marker))
        let counts = complete.packages.compactMap { complete.linkCounts(for: $0) }
        try require(counts.map(\.hardLinks).sorted() == [0, 1] && counts.map(\.symlinks).sorted() == [0, 2])
        try require(complete.packages.allSatisfy { $0.candidateVersion == nil } && partial.packages.count == 2)
        print("CASE linked-entities-and-copies")

        var target = request
        target.priorRoot = root
        target.objects = [token(1)]
        target.entries = [token(3)]
        let gone = [["objectToken": token(1), "observation": "missing"], ["entryToken": token(3), "observation": "missing"]]
        let missing = try parse(gone, context: target)
        let moved = try parse([match(1, 8, "regular"), gone[1]], context: target)
        let replaced = try parse([match(2, 3, "regular"), gone[0]], context: target)
        try require(missing.packages.isEmpty && missing.observations?.rows.count == 2)
        try require(moved.packages.first?.entryID == Data(token(1).utf8)
                    && replaced.packages.first?.entryID == Data(token(2).utf8))
        print("CASE complete-targeted-absence")

        func reject(_ test: () throws -> LinuxPackageSnapshot) throws {
            do {
                _ = try test()
                throw Failure.mismatch(#line)
            } catch RemoteLinuxError.invalidResponse {}
        }
        try reject { try parse(gone) }
        try reject { try parse([gone[0]], context: target) }
        try reject { try parse(gone, context: target, reasons: ["unreadable"]) }
        var unanchored = target
        unanchored.priorRoot = nil
        try reject { try parse(gone, context: unanchored) }
        for (scope, observed) in [("userBin", token(11)), ("elsewhere", root)] {
            let coverage: [String: Any] = ["scope": scope, "state": "complete", "reasons": [], "rootToken": observed]
            try reject { try parse(gone, context: target, changes: ["coverage": coverage]) }
        }
        let noRoot: [String: Any] = ["scope": "userBin", "state": "complete", "reasons": []]
        try reject { try parse([], changes: ["coverage": noRoot]) }
        try reject { try parse(rows, changes: ["coverage": noRoot, "unmatched": 0]) }
        try reject { try parse(gone, context: target, changes: ["coverage": noRoot, "unmatched": 0]) }
        try reject { try parse([], context: target, changes: ["coverage": noRoot, "unmatched": 0]) }
        print("CASE require-matching-absence-scope")

        let aliases = Array(rows.prefix(2))
        let full = try parse(aliases, changes: ["unmatched": 4094])
        try require(full.packages.count == 1 && full.observations?.rows.count == 2)
        try reject { try parse(aliases, changes: ["unmatched": 4095]) }
        print("CASE combined-entry-limit")
        try reject { try parse(rows, changes: ["scanID": token(15)]) }
        try reject { try parse(rows, changes: ["catalogDigest": token(15)]) }
        try reject { try parse(rows + [rows[0]]) }
        var bogus = rows[0]
        bogus["artifactID"] = token(15)
        try reject { try parse([bogus]) }
        let failure: RemoteLinuxError
        do {
            _ = try parse([], changes: ["unmatched": 0, "coverage": [
                "scope": "userBin", "state": "failed", "reasons": ["rootUnavailable"]
            ] as [String: Any]])
            throw Failure.mismatch(#line)
        } catch RemoteLinuxError.observationFailed(let reason) {
            try require(reason.reasons == [.rootUnavailable])
            failure = .observationFailed(reason)
        }
        print("CASE reject-untrusted-results")
        guard let other = index.releases.values.filter({ $0.architecture == "aarch64" && $0.name != release.name })
            .min(by: { $0.sha256 < $1.sha256 }) else { throw Failure.mismatch(#line) }
        var otherRow = match(8, 9, "regular")
        otherRow["artifactID"] = other.artifactID
        return Self(source: source, absent: absent, complete: complete, partial: partial, otherRelease: try parse([otherRow]),
                    aptSource: try current.source("apt"), apt: apt, failure: failure)
    }
}
