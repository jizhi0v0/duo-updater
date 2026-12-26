import Foundation

/// The exported test target replaces just the OpenSSH subprocess. Drive the
/// real query, handshake, stdin handoff, streaming decoder and return value.
enum CLIIdentityWire {
    @TaskLocal static var reply: Data?

    static func run(
        _ executable: String, _ args: [String], environment: [String: String],
        standardOutput: ChildProcess.OutputPolicy, deadline: ChildProcess.Deadline,
        onCancel: ChildProcess.Cancellation, onOutputChunk: (@Sendable (Data) -> Void)?,
        inputFile: FileHandle?, outputLimits: ChildProcess.OutputLimits
    ) async throws -> ChildProcess.Outcome {
        guard let reply, executable == "/usr/bin/ssh", let command = args.last else {
            throw RemoteLinuxError.invalidResponse
        }
        var data = Data()
        if args.contains("-vvvG") || args.contains("-G") || args.contains("-O") {
            // No local overrides and nothing to tear down.
        } else if let index = args.firstIndex(of: "-E"), args.indices.contains(index + 1) {
            let log = URL(fileURLWithPath: args[index + 1])
            guard command == "true", args.contains("fixture.invalid"), log.lastPathComponent == "log",
                  log.deletingLastPathComponent().lastPathComponent.hasPrefix("duo-ssh-")
            else { throw RemoteLinuxError.invalidResponse }
            let evidence = "debug1: Server host key: fixture SHA256:fixture\ndebug1: Authenticating to fixture as 'test'\n"
            try Data(evidence.utf8).write(to: log, options: .withoutOverwriting)
        } else if command.contains("capabilities --json") {
            data = Data("""
            {"platform":"linux","handshakeVersion":1,"backend":"fingerprints","version":"0.6.0",
             "build":"fixture","channel":"ci","operations":{},"fingerprintIndexStdin":true,
             "directory":{"version":1,"sources":[{"id":"fingerprints","group":"CLI","operations":{"list":[3]}}]}}
            """.utf8)
        } else {
            guard command.contains("list --source"), command.contains("fingerprints"),
                  command.contains("--json --schema 3 --index-stdin current " + BundledFingerprintIndex.digest),
                  let inputFile, let onOutputChunk, try inputFile.readToEnd() == Data(base64Encoded: identityCatalog),
                  reply.count <= outputLimits.stdout else { throw RemoteLinuxError.invalidResponse }
            for start in stride(from: 0, to: reply.count, by: 8191) {
                onOutputChunk(reply.subdata(in: start..<min(reply.count, start + 8191)))
            }
            data = reply
        }
        return .init(terminationStatus: 0, uncaughtSignal: false, timedOut: false,
                     standardOutput: data, standardError: Data())
    }
}
