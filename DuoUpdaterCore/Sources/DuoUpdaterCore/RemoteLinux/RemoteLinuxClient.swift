import CryptoKit
import Foundation

public enum RemoteLinuxError: LocalizedError {
    case invalidDestination
    case invalidExecutablePath
    case invalidManifest
    case unsupportedABI
    case syncRequired(LinuxCLISyncRequest)
    case syncVerificationFailed
    case syncTargetChanged
    case hostKey
    case authentication
    case remotePermission
    case commandFailed(stage: String, status: Int32)
    case timedOut(stage: String)
    case incompatibleHandshake
    case unsupportedSchema(LinuxPackageOperation, [Int])
    case invalidResponse
    case outputLimit
    case invalidArchive

    public var errorDescription: String? {
        switch self {
        case .invalidDestination: String(localized: "Enter an SSH alias or a destination such as user@host.")
        case .invalidExecutablePath: String(localized: "Enter the absolute path to the Linux CLI.")
        case .invalidManifest: String(localized: "The Linux CLI manifest is invalid.")
        case .unsupportedABI: String(localized: "This client has no Linux CLI for the device’s user-space ABI.")
        case .syncRequired(let request):
            request.damaged ? String(localized: "The remote Linux CLI failed verification.")
                    : String(localized: "The Linux CLI is missing from this device.")
        case .syncVerificationFailed: String(localized: "The synchronized Linux CLI could not be verified or executed.")
        case .syncTargetChanged: String(localized: "The SSH device or selected build changed. Refresh before confirming sync again.")
        case .hostKey: String(localized: "SSH could not verify the host key. Verify the device in Terminal before retrying.")
        case .authentication: String(localized: "SSH authentication failed. Check the SSH account and key.")
        case .remotePermission: String(localized: "The SSH account cannot read the managed Linux CLI path.")
        case .commandFailed(let stage, let status):
            String(localized: "SSH failed during \(stage) (exit \(status)).")
        case .timedOut(let stage): String(localized: "SSH timed out during \(stage).")
        case .incompatibleHandshake: String(localized: "The remote Linux CLI is incompatible with this client or its manifest.")
        case .unsupportedSchema(let operation, let offered):
            String(localized: "No common \(operation.rawValue) schema. This client supports 1. The remote supports [\(offered.map(String.init).joined(separator: ", "))].")
        case .invalidResponse: String(localized: "The remote Linux CLI returned an invalid or incomplete response.")
        case .outputLimit: String(localized: "The remote command exceeded its output limit.")
        case .invalidArchive: String(localized: "The bundled Linux archive failed verification.")
        }
    }
}

public struct LinuxCLISyncRequest: Sendable {
    public let build: LinuxCLIManifest.Build
    public let damaged: Bool
    fileprivate let peer: LinuxSSHIdentity
}

public struct RemoteLinuxClient: Sendable {
    public struct Destination: Sendable {
        public let host: String
        public let identityFile: URL?

        public init(host: String, identityFile: URL? = nil) throws {
            // Use the token as one OpenSSH destination, never as part of a command.
            let endpoint = host.hasPrefix("ssh://") ? host.dropFirst(6) : host[...]
            guard !endpoint.isEmpty, !endpoint.hasPrefix("-"),
                  endpoint.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                      || (97...122).contains($0) || "-_.:@[]".utf8.contains($0) }) else {
                throw RemoteLinuxError.invalidDestination
            }
            self.host = host
            self.identityFile = identityFile
        }
    }

    public enum Selection: Sendable {
        case existing(absolutePath: String)
        case managed(LinuxCLIManifest)
    }

    private let destination: Destination

    public init(destination: Destination) {
        self.destination = destination
    }

    public func query(
        _ operation: LinuxPackageOperation, using selection: Selection, captureWireOutput: Bool = false
    ) async throws -> LinuxPackageSnapshot {
        if case .existing(let path) = selection,
           !path.hasPrefix("/") || !path.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }) {
            throw RemoteLinuxError.invalidExecutablePath
        }
        return try await withSession { session in
            let executable: String
            let expected: LinuxCLIManifest.Build?
            switch selection {
            case .existing(let path):
                executable = SSHSession.quote(path)
                expected = nil
            case .managed(let manifest):
                let build = try await verifiedBuild(manifest, on: session)
                executable = build.managedExecutable
                expected = build
            }
            let identity = try await identify(executable, expected: expected, on: session)
            return try await read(operation, executable: executable, identity: identity,
                                  managed: expected != nil, captureWireOutput: captureWireOutput, on: session)
        }
    }

    private func read(
        _ operation: LinuxPackageOperation, executable: String, identity: Negotiation,
        managed: Bool = false, captureWireOutput: Bool = false, reportChannelRefusal: Bool = false,
        on session: SSHSession
    ) async throws -> LinuxPackageSnapshot {
        let schema = try identity.capabilities?.schema(for: operation) ?? 1
        let response = LinuxPackageResponse(operation, schema: schema)
        let selector = identity.capabilities == nil ? "" : " --schema \(schema)"
        let cache = managed && identity.capabilities?.queryCache == true ? " --cache" : ""
        let result = try await session.run(
            "exec \(executable) \(operation.rawValue) --json\(selector)\(cache)",
            stage: operation.rawValue, output: captureWireOutput ? .capture : .discard,
            stdoutLimit: LinuxPackageResponse.maximumBytes, onOutput: { response.receive($0) })
        if reportChannelRefusal, SSHSession.ChannelRefused.matches(result) {
            throw SSHSession.ChannelRefused()
        }
        try session.requireSuccess(result, stage: operation.rawValue)
        return try response.finish(cli: identity.cli, peer: session.peer, wireOutput: captureWireOutput ? result.standardOutput : nil)
    }

    /// Publishes remote bytes after the user has selected Sync for this host and build.
    public func sync(_ manifest: LinuxCLIManifest) async throws -> LinuxCLIManifest.Build {
        try await withSession { session in
            let (build, identity) = try await synchronize(manifest, on: session, approval: nil)
            if identity.capabilities == nil {
                _ = try await read(.list, executable: build.managedExecutable, identity: identity, on: session)
            }
            return build
        }
    }

    public func queryManaged(
        _ operations: [LinuxPackageOperation], manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest?,
        receive: @escaping @Sendable (LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws {
        try await withSession { session in
            let build: LinuxCLIManifest.Build
            let identity: Negotiation
            if let approval {
                (build, identity) = try await synchronize(manifest, on: session, approval: approval)
            } else {
                build = try await verifiedBuild(manifest, on: session)
                identity = try await identify(build.managedExecutable, expected: build, on: session)
            }
            @Sendable func run(
                _ operation: LinuxPackageOperation, reportChannelRefusal: Bool
            ) async -> Result<LinuxPackageSnapshot, any Error> {
                do {
                    let snapshot = try await read(operation, executable: build.managedExecutable,
                                                  identity: identity, managed: true,
                                                  reportChannelRefusal: reportChannelRefusal, on: session)
                    return .success(snapshot)
                } catch {
                    return .failure(error)
                }
            }

            let refused = await withTaskGroup(of: (LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>).self) { group in
                for operation in operations {
                    group.addTask { (operation, await run(operation, reportChannelRefusal: operations.count > 1)) }
                }
                var refused: [LinuxPackageOperation] = []
                for await (operation, outcome) in group {
                    if case .failure(let error) = outcome, error is SSHSession.ChannelRefused {
                        refused.append(operation)
                    } else {
                        await receive(operation, outcome)
                    }
                }
                return refused
            }
            // MaxSessions=1 refuses a channel before starting its command. The
            // server may still be processing the first channel's close when its
            // mux client exits, so give that exchange time on the same connection.
            let delays: [Duration] = [.milliseconds(150), .milliseconds(350), .seconds(1)]
            for operation in refused {
                for (index, delay) in delays.enumerated() {
                    try await Task.sleep(for: delay)
                    let outcome = await run(operation, reportChannelRefusal: index < delays.count - 1)
                    if case .failure(let error) = outcome, error is SSHSession.ChannelRefused { continue }
                    await receive(operation, outcome)
                    break
                }
            }
            try Task.checkCancellation()
        }
    }

    private func verifiedBuild(_ manifest: LinuxCLIManifest, on session: SSHSession) async throws -> LinuxCLIManifest.Build {
        let build = try await selectedBuild(manifest, on: session)
        try await verifyRemote(build, on: session)
        return build
    }

    private func synchronize(
        _ manifest: LinuxCLIManifest, on session: SSHSession, approval: LinuxCLISyncRequest?
    ) async throws -> (LinuxCLIManifest.Build, Negotiation) {
        let build = try await selectedBuild(manifest, on: session)
        if let approval, approval.peer != session.peer || approval.build.sha256 != build.sha256 {
            throw RemoteLinuxError.syncTargetChanged
        }
        do {
            try await verifyRemote(build, on: session)
        } catch RemoteLinuxError.syncRequired {
            try await upload(build, from: manifest.directory, on: session)
            do {
                try await verifyRemote(build, on: session)
            } catch RemoteLinuxError.syncRequired {
                throw RemoteLinuxError.syncVerificationFailed
            }
        }
        let identity = try await identify(build.managedExecutable, expected: build, on: session)
        return (build, identity)
    }

    private func selectedBuild(_ manifest: LinuxCLIManifest, on session: SSHSession) async throws -> LinuxCLIManifest.Build {
        // dpkg reports the configured native userspace architecture even when
        // uname reports a 64-bit kernel for a 32-bit userspace.
        let result = try await session.run(
            "uname -sm && getconf LONG_BIT && dpkg --print-architecture", stage: "ABI detection")
        try session.requireSuccess(result, stage: "ABI detection")
        let fields = String(decoding: result.standardOutput, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        let abi: String
        switch fields {
        case ["Linux", "x86_64", "64", "amd64"]: abi = "x86_64"
        case ["Linux", "aarch64", "64", "arm64"]: abi = "aarch64"
        case ["Linux", "i686", "32", "i386"], ["Linux", "x86_64", "32", "i386"]: abi = "i686"
        case ["Linux", "armv7l", "32", "armhf"], ["Linux", "armv8l", "32", "armhf"],
             ["Linux", "aarch64", "32", "armhf"]: abi = "armv7"
        case ["Linux", "ppc64le", "64", "ppc64el"]: abi = "powerpc64le"
        case ["Linux", "riscv64", "64", "riscv64"]: abi = "riscv64"
        default: throw RemoteLinuxError.unsupportedABI
        }
        guard let build = manifest.builds.first(where: { $0.abi == abi }) else {
            throw RemoteLinuxError.unsupportedABI
        }
        return build
    }

    private func verifyRemote(_ build: LinuxCLIManifest.Build, on session: SSHSession) async throws {
        let path = build.managedExecutable
        let result = try await session.run("""
            if info=$(LC_ALL=C stat -Lc '%F' -- \(path) 2>&1); then
                if [ ! -r \(path) ]; then printf 'inaccessible\\n'
                elif [ "$info" != 'regular file' ] || [ ! -x \(path) ]; then printf 'damaged\\n'
                else sha256sum < \(path); fi
            else
                case "$info" in
                    *'No such file or directory') printf 'missing\\n' ;;
                    *'Permission denied') printf 'inaccessible\\n' ;;
                    *) exit 1 ;;
                esac
            fi
            """, stage: "CLI verification")
        try session.requireSuccess(result, stage: "CLI verification")
        let value = String(decoding: result.standardOutput, as: UTF8.self)
        if value == "inaccessible\n" { throw RemoteLinuxError.remotePermission }
        if value == "missing\n" { throw RemoteLinuxError.syncRequired(.init(build: build, damaged: false, peer: session.peer)) }
        if value == "damaged\n" { throw RemoteLinuxError.syncRequired(.init(build: build, damaged: true, peer: session.peer)) }
        guard value.count == 68, value.hasSuffix("  -\n"),
              LinuxCLIManifest.isSHA256(String(value.prefix(64))) else {
            throw RemoteLinuxError.invalidResponse
        }
        if value != "\(build.sha256)  -\n" { throw RemoteLinuxError.syncRequired(.init(build: build, damaged: true, peer: session.peer)) }
    }

    private struct Negotiation {
        let cli: LinuxCLIIdentity
        let capabilities: LinuxCapabilities?
    }

    static let legacyUsage = """
        Usage: duo <list|check> [--json]

          list   List installed deb packages.
          check  Show newer candidates from the local APT indexes.

          --json  Write newline-delimited JSON.

        """

    private func identify(_ executable: String, expected: LinuxCLIManifest.Build?, on session: SSHSession) async throws -> Negotiation {
        let result = try await session.run("exec \(executable) capabilities --json", stage: "handshake")
        if !result.timedOut, !result.uncaughtSignal, result.terminationStatus == 2,
           result.standardOutput.isEmpty,
           result.standardError.suffix(Self.legacyUsage.utf8.count) == Data(Self.legacyUsage.utf8) {
            let version = try await session.run("exec \(executable) --version", stage: "version")
            try session.requireSuccess(version, stage: "version")
            guard version.standardOutput == Data("duo 0.1.0\n".utf8),
                  expected == nil || expected?.version == "0.1.0" else {
                throw RemoteLinuxError.incompatibleHandshake
            }
            return Negotiation(
                cli: expected?.identity ?? LinuxCLIIdentity(version: "0.1.0", build: nil, channel: nil),
                capabilities: nil)
        }
        try session.requireSuccess(result, stage: "handshake")
        guard LinuxWireJSON.isUTF8WithoutTrailingCommas(result.standardOutput),
              let capabilities = try? JSONDecoder().decode(LinuxCapabilities.self, from: result.standardOutput) else {
            throw RemoteLinuxError.invalidResponse
        }
        if let expected {
            guard capabilities.version == expected.version, capabilities.build == expected.build,
                  capabilities.channel == expected.channel else {
                throw RemoteLinuxError.incompatibleHandshake
            }
        }
        try capabilities.validate()
        return Negotiation(
            cli: LinuxCLIIdentity(version: capabilities.version, build: capabilities.build, channel: capabilities.channel),
            capabilities: capabilities)
    }

    private func upload(_ build: LinuxCLIManifest.Build, from directory: URL, on session: SSHSession) async throws {
        let archive = directory.appendingPathComponent(build.archive)
        let extracted = try await ChildProcess.run(
            "/usr/bin/tar", ["-xOzf", archive.path, "duo"],
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(11)),
            onCancel: .terminateChild, outputLimits: .init(stdout: build.size, stderr: 16_384))
        guard extracted.succeeded, !extracted.timedOut,
              extracted.standardOutput.count == build.size,
              SHA256.hash(data: extracted.standardOutput).map({ String(format: "%02x", $0) }).joined() == build.sha256 else {
            throw RemoteLinuxError.invalidArchive
        }

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("duo")
        try extracted.standardOutput.write(to: file)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let result = try await session.run("""
            set -eu
            umask 077
            mkdir -p -- \(build.managedDirectory)
            tmp=$(mktemp -- \(build.managedDirectory)/.upload.XXXXXXXX)
            trap 'rm -f -- "$tmp"' EXIT
            trap 'exit 1' HUP INT TERM
            cat > "$tmp"
            test "$(sha256sum < "$tmp")" = '\(build.sha256)  -'
            chmod 700 "$tmp"
            if [ -x \(build.managedExecutable) ] &&
               [ "$(sha256sum < \(build.managedExecutable))" = '\(build.sha256)  -' ]; then
                exit 0
            fi
            mv -fT -- "$tmp" \(build.managedExecutable)
            """, stage: "CLI sync", input: input)
        try session.requireSuccess(result, stage: "CLI sync")
    }

    private func withSession<T: Sendable>(_ body: (SSHSession) async throws -> T) async throws -> T {
        // The mux socket lives in an account-private directory. This short path
        // also stays within sockaddr_un.sun_path on macOS.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("duo-ssh-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let socket = directory.appendingPathComponent("s").path
        let log = directory.appendingPathComponent("log")
        let arguments = [
            "-T", "-n", "-v", "-E", log.path, "-M", "-S", socket,
            "-o", "ControlPersist=15", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
            "-o", "UpdateHostKeys=no", "-o", "FingerprintHash=sha256", "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no",
            "-o", "ForwardX11=no", "-o", "PermitLocalCommand=no", "-o", "ConnectTimeout=10",
            "-o", "EscapeChar=none", "-o", "RemoteCommand=none",
        ] + (destination.identityFile.map { ["-o", "IdentitiesOnly=yes", "-i", $0.path] } ?? [])
        do {
            let result = try await SSHSession.launch(arguments + ["--", destination.host, "true"],
                                                     stage: "connection", timeout: 15)
            let handle = try FileHandle(forReadingFrom: log)
            let logBytes = try handle.read(upToCount: 65_537) ?? Data()
            try handle.close()
            guard logBytes.count <= 65_536 else { throw RemoteLinuxError.outputLimit }
            let diagnostic = String(decoding: logBytes, as: UTF8.self)
            try SSHSession.requireSuccess(result, stage: "connection", diagnostic: diagnostic)
            let peer = try LinuxSSHIdentity(diagnostic: diagnostic)
            let value = try await body(SSHSession(socket: socket, peer: peer))
            await SSHSession.close(socket)
            try? FileManager.default.removeItem(at: directory)
            return value
        } catch {
            await SSHSession.close(socket)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

private extension LinuxSSHIdentity {
    init(diagnostic: String) throws {
        let lines = diagnostic.split(whereSeparator: \.isNewline)
        let key = lines.first { $0.hasPrefix("debug1: Server host key: ")
            || $0.hasPrefix("debug1: Server host certificate: ") }
        let user = lines.first { $0.hasPrefix("debug1: Authenticating to ") }
        guard let key, let fingerprint = key.split(separator: " ").first(where: { $0.hasPrefix("SHA256:") }),
              let user, let account = user.components(separatedBy: " as ").last,
              account.hasPrefix("'"), account.hasSuffix("'") else {
            throw RemoteLinuxError.invalidResponse
        }
        self.init(hostKey: String(fingerprint), account: account)
    }
}

private struct SSHSession: Sendable {
    struct ChannelRefused: Error {
        static func matches(_ result: ChildProcess.Outcome) -> Bool {
            result.terminationStatus == 255
                && String(decoding: result.standardError, as: UTF8.self).hasPrefix(
                    "mux_client_request_session: session request failed: Session open refused by peer"
                )
        }
    }

    let socket: String
    let peer: LinuxSSHIdentity

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A mux client must fail closed if the socket is gone. Its dummy
    /// destination and inert proxy ensure this invocation cannot dial a host.
    private static func mux(_ socket: String) -> [String] {
        ["-F", "/dev/null", "-S", socket, "-o", "ControlMaster=no",
         "-o", "ProxyCommand=/usr/bin/false", "-o", "BatchMode=yes", "-T"]
    }

    static func close(_ socket: String) async {
        _ = try? await launch(mux(socket) + ["-O", "exit", "--", "duo-mux"],
                              stage: "connection cleanup", timeout: 2, onCancel: .runToCompletion)
    }

    func run(
        _ command: String, stage: String, input: FileHandle? = nil,
        output: ChildProcess.OutputPolicy = .capture, stdoutLimit: Int = 65_536,
        onOutput: (@Sendable (Data) -> Void)? = nil
    ) async throws -> ChildProcess.Outcome {
        var args = Self.mux(socket)
        if input == nil { args.append("-n") }
        args += ["--", "duo-mux", "/bin/sh -c " + Self.quote(command)]
        return try await Self.launch(args, stage: stage, timeout: 60, input: input, output: output,
                                     stdoutLimit: stdoutLimit, onOutput: onOutput)
    }

    static func launch(
        _ args: [String], stage: String, timeout: Int, input: FileHandle? = nil,
        output: ChildProcess.OutputPolicy = .capture, stdoutLimit: Int = 65_536,
        onOutput: (@Sendable (Data) -> Void)? = nil,
        onCancel: ChildProcess.Cancellation = .terminateChild
    ) async throws -> ChildProcess.Outcome {
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        do {
            return try await ChildProcess.run(
                "/usr/bin/ssh", args, environment: environment, standardOutput: output,
                deadline: .init(terminateAfter: .seconds(timeout), killAfter: .seconds(timeout + 2)),
                onCancel: onCancel, onOutputChunk: onOutput, inputFile: input,
                outputLimits: .init(stdout: stdoutLimit, stderr: 16_384))
        } catch is ChildProcess.OutputLimitExceeded {
            throw RemoteLinuxError.outputLimit
        }
    }

    func requireSuccess(_ result: ChildProcess.Outcome, stage: String) throws {
        try Self.requireSuccess(result, stage: stage, diagnostic: String(decoding: result.standardError, as: UTF8.self))
    }

    static func requireSuccess(_ result: ChildProcess.Outcome, stage: String, diagnostic: String) throws {
        if result.timedOut { throw RemoteLinuxError.timedOut(stage: stage) }
        guard result.succeeded else {
            if result.terminationStatus == 255 {
                if diagnostic.contains("Host key verification failed")
                    || diagnostic.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
                    throw RemoteLinuxError.hostKey
                }
                if diagnostic.split(whereSeparator: \.isNewline).contains(where: { $0.contains(": Permission denied (") }) {
                    throw RemoteLinuxError.authentication
                }
            }
            // SSH diagnostics can contain credentials or private file paths.
            throw RemoteLinuxError.commandFailed(stage: stage, status: result.terminationStatus)
        }
    }
}
