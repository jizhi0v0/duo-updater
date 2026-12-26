import Foundation
import os

/// A saved-host fixture. Only the SSH subprocess is substituted. The app
/// still chooses its device, asks for a managed list and consumes the result.
public struct HistoryReplay: Sendable {
    public enum State: Sendable { case found, missing, legacy, offline, rekeyed, removal }
    public enum Reset: Sendable { case connecting(CLIHistoryTarget), responding(CLIHistoryTarget) }
    let state: State
    let reset: Reset?
    let build: LinuxCLIManifest.Build
    let catalog: Data
    let release: String
    @TaskLocal static var current: Self?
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
              let item = index.releases.values.first(where: { $0.name == "Graff" && $0.architecture == build.abi }),
              let catalog = try index.input.readToEnd() else { throw RemoteLinuxError.invalidFingerprintIndex }
        let replay = Self(state: state, reset: reset, build: build, catalog: catalog, release: item.artifactID)
        if state == .rekeyed || state == .removal { connection.withLock { $0 = replay } }
        defer { connection.withLock { $0 = nil } }
        try await $current.withValue(replay) { try await refresh() }
    }

    func run(_ args: [String], input: FileHandle?, output: (@Sendable (Data) -> Void)?) async throws -> ChildProcess.Outcome {
        let invalid = RemoteLinuxError.invalidResponse
        guard let command = args.last else { throw invalid }
        var data = Data()
        var status: Int32 = 0
        if args.contains("-vvvG") || args.contains("-G") || args.contains("-O") {
            // No configuration or live connection.
        } else if let index = args.firstIndex(of: "-E"), args.indices.contains(index + 1) {
            let log = URL(fileURLWithPath: args[index + 1])
            guard args.contains("example.invalid"), command.contains(build.sha256), log.lastPathComponent == "log",
                  log.deletingLastPathComponent().lastPathComponent.hasPrefix("duo-ssh-") else { throw invalid }
            let key = state == .rekeyed ? "second" : "first"
            let info = "debug1: Server host key: fixture SHA256:\(key)\ndebug1: Authenticating to fixture as 'test'\n"
            try Data(info.utf8).write(to: log, options: .withoutOverwriting)
            if case .connecting(let target) = reset { try await LocalIdentityStore.shared.reset(target) }
            if state == .offline { status = 255 }
            data = Data("Linux aarch64\0Linux aarch64 64 2-183\0Test\0\(build.sha256)  -\n\0\0".utf8)
        } else if state == .removal {
            // Observe an already approved CLI removal without executing it.
            let removal = RemoteLinuxClient.removalCommand(build).replacingOccurrences(of: "'", with: "'\\''")
            guard input == nil, command == "/bin/sh -c '\(removal)'" else { throw invalid }
            Self.removals.withLock { $0 += 1 }
        } else if command.contains("capabilities --json") {
            let observed = state == .legacy || state == .rekeyed ? "" : #","fingerprintObservations":[4]"#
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
                let root = CLIIdentityToken.digest("fixture-root\0" + salt)
                let object = CLIIdentityToken.digest("fixture-object\0" + salt)
                let entry = CLIIdentityToken.digest("fixture-entry\0" + salt)
                if state == .missing {
                    guard request["priorRoot"] as? String == root, request["objects"] as? [String] == [object],
                          request["entries"] as? [String] == [entry] else { throw invalid }
                }
                let rows: [[String: String]] = state == .missing
                    ? [["objectToken": object, "observation": "missing"], ["entryToken": entry, "observation": "missing"]]
                    : [["objectToken": object, "entryToken": entry, "linkKind": "regular", "observation": "matched",
                        "artifactID": release]]
                let header: [String: Any] = ["schemaVersion": 4, "platform": "linux", "source": "fingerprints",
                    "command": "list", "catalogDigest": BundledFingerprintIndex.digest, "catalogRevision": 4,
                    "coverage": ["state": "complete", "scope": "userBin", "rootToken": root, "reasons": []],
                    "rowCount": rows.count, "unmatched": 0, "scanID": scanID]
                data = try JSONSerialization.data(withJSONObject: header) + Data([10])
                for row in rows { data += try JSONSerialization.data(withJSONObject: row) + Data([10]) }
            }
        } else { throw invalid }
        return .init(terminationStatus: status, uncaughtSignal: false, timedOut: false,
                     standardOutput: data, standardError: Data())
    }
}
