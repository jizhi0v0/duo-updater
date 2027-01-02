
// Appended to RemoteLinuxClient.swift only in the isolated signed probe.
// Intercept the process boundary below withSession and the real mux commands.
public actor InventorySessionFixture {
    private var socket: String?
    private var events: [String] = []
    private var activeLists = 0
    private var maximumLists = 0
    private let build: LinuxCLIManifest.Build

    public init(manifest: LinuxCLIManifest) throws {
        guard let build = manifest.builds.first(where: { $0.abi == "aarch64" }) else {
            throw RemoteLinuxError.invalidManifest
        }
        self.build = build
    }

    public func withSession(_ operation: @MainActor @Sendable () async throws -> Void) async throws {
        try await SSHSession.$process.withValue({ args, stage, stream in
            try await self.launch(args, stage: stage, stream: stream)
        }, operation: operation)
    }

    public func verifiedSequence() -> Bool {
        events == ["connection", "handshake", "check-apt", "list-tools", "list-extra", "connection cleanup"]
            && maximumLists == 1
    }

    private func launch(_ args: [String], stage: String, stream: (@Sendable (Data) -> Void)?) async throws
        -> ChildProcess.Outcome {
        func value(_ option: String) throws -> String {
            guard let i = args.firstIndex(of: option), i + 1 < args.count else { throw RemoteLinuxError.invalidResponse }
            return args[i + 1]
        }
        func result(_ text: String = "", status: Int32 = 0) -> ChildProcess.Outcome {
            .init(terminationStatus: status, uncaughtSignal: false, timedOut: false,
                  standardOutput: Data(text.utf8), standardError: Data())
        }
        if stage == "SSH configuration" { return result() }
        let current = try value("-S")
        if stage == "connection" {
            events.append(stage)
            guard socket == nil, args.contains("-M"), args.contains("session.invalid") else {
                throw RemoteLinuxError.invalidResponse
            }
            socket = current
            let log = """
            debug1: Authenticating to host:22 as 'fixture'
            debug1: Server host key: ssh-ed25519 SHA256:fixture
            """
            try Data(log.utf8).write(to: URL(fileURLWithPath: try value("-E")))
            return result(["Linux aarch64", "Linux aarch64 64 2-183", "Linux", build.sha256 + "  -\n", "", ""]
                .joined(separator: "\0"))
        }
        guard socket == current else { throw RemoteLinuxError.invalidResponse }
        switch stage {
        case "connection cleanup":
            events.append(stage)
            return result()
        case "handshake":
            events.append(stage)
            return result("""
            {"handshakeVersion":1,"platform":"linux","backend":"apt","version":"\(build.version)","build":"\(build.build)",
            "channel":"\(build.channel)","manualOnly":true,"operations":{"check":[1],"list":[1]},
            "directory":{"version":1,"sources":[{"id":"apt","group":"APT","operations":{"list":[2],"check":[2]}},
            {"id":"tools","group":"Tools","operations":{"list":[2]}},{"id":"extra","group":"Extra","operations":{"list":[2]}}]}}
            """)
        case "list", "check":
            guard let command = args.last, let stream, command.contains(" " + stage + " --source "),
                  command.contains("--manual-only"), let source = ["apt", "tools", "extra"].first(where: {
                      command.contains(SSHSession.quote(SSHSession.quote($0)).dropFirst().dropLast())
                  }) else { throw RemoteLinuxError.invalidResponse }
            events.append(stage + "-" + source)
            if stage == "list" {
                activeLists += 1
                maximumLists = max(maximumLists, activeLists)
                defer { activeLists -= 1 }
                if source == "extra" { return result(status: 1) }
                try await Task.sleep(for: .milliseconds(120))
                stream(Data("""
                {"command":"list","platform":"linux","schemaVersion":2,"source":"\(source)","rowCount":1}
                {"entryID":"live","name":"fresh-tool","installedVersion":"2"}

                """.utf8))
            } else {
                stream(Data("""
                {"command":"check","platform":"linux","schemaVersion":2,"source":"apt","rowCount":0}
                {"type":"summary","checkedAt":"2026-12-08T10:00:00Z","indexCoverage":"none","complete":false,"unresolvedPackages":[],"repositories":[]}

                """.utf8))
            }
            return result()
        default: throw RemoteLinuxError.invalidResponse
        }
    }
}

extension LinuxPackageSnapshot {
    public static func seedInventory() throws -> Self {
        let sample = try inventorySample("cached-apt", date: Date(timeIntervalSince1970: 1_700_000_000))
        return Self(sourceID: "apt", peer: sample.peer, operation: .list, schema: 2, cli: sample.cli,
                    receivedAt: sample.receivedAt, packages: sample.packages, summary: nil, wireOutput: nil)
    }
}
