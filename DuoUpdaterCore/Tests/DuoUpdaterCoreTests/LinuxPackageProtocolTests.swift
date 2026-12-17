import CryptoKit
import Foundation
import Testing
@testable import DuoUpdaterCore

struct LinuxPackageProtocolTests {
    @Test func sshSecurityAndPreference() throws {
        let apple = """
        debug1: Reading configuration data /etc/ssh/crypto.conf
        debug3: kex names ok: [ecdh-sha2-nistp256]
        """
        #expect(RemoteLinuxClient.usesSystemPromotion(apple))
        #expect(!RemoteLinuxClient.usesSystemPromotion("debug3: kex names ok: [ecdh-sha2-nistp256]\n" + apple))
        let stock = ["mlkem768x25519-sha256", "curve25519-sha256", "ecdh-sha2-nistp256"]
        #expect(RemoteLinuxClient.preferredKex(effective: [stock[2], stock[0], stock[1]], stock: stock)
                == ["-o", "KexAlgorithms=" + stock.joined(separator: ",")])
        #expect(RemoteLinuxClient.preferredKex(effective: [stock[2], stock[0]], stock: stock).isEmpty)
        let log = """
        debug1: Authenticating to host:22 as 'user'
        debug1: kex: algorithm: sntrup761x25519-sha512@openssh.com
        debug1: kex: host key algorithm: ssh-ed25519
        debug1: Server host key: ssh-ed25519 SHA256:example
        Authenticated to host ([127.0.0.1]:22) using "publickey".
        """
        let security = try RemoteLinuxClient.Security(diagnostic: log)
        #expect(security.hybrid)
        #expect(security.authentication == "publickey")
        #expect(security.hostKeyType == "ssh-ed25519")
        let classic = log.replacingOccurrences(of: "sntrup761x25519-sha512@openssh.com", with: "ecdh-sha2-nistp256")
        #expect(try !RemoteLinuxClient.Security(diagnostic: classic).hybrid)
    }

    @Test func removeOnlyVerifiedCLI() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let build = LinuxCLIManifest.Build(abi: "amd64", version: "1", channel: "test", build: "fixture",
                                           size: 3, sha256: digest, archive: "fixture")
        let directory = root.appendingPathComponent(".local/share/duo/builds/" + digest)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func remove(race: String = "") async throws -> Bool {
            let environment = ["HOME": root.path, "PATH": "/bin:/usr/bin:/sbin"]
            let fixture = """
            sha256sum() { /usr/bin/shasum -a 256; }
            mv() {
                if [ "$1" = -nT ]; then command mv -n "$3" "$4"; return; fi
                \(race)
                command mv "$@"
            }
            """
            let arguments = ["-c", fixture + "\n" + RemoteLinuxClient.removalCommand(build)]
            let task = try await ChildProcess.run("/bin/sh", arguments, environment: environment,
                                                  onCancel: .terminateChild)
            return task.succeeded
        }
        let cli = directory.appendingPathComponent("duo")
        let other = directory.appendingPathComponent("unrelated")
        try Data("abc".utf8).write(to: other)
        try fm.createSymbolicLink(at: cli, withDestinationURL: other)
        #expect(try await !remove())
        #expect(try fm.destinationOfSymbolicLink(atPath: cli.path) == other.path)
        try fm.removeItem(at: cli)
        try Data("modified".utf8).write(to: cli)
        #expect(try await !remove())
        #expect(try Data(contentsOf: cli) == Data("modified".utf8))
        try Data("abc".utf8).write(to: cli)
        let moved = root.appendingPathComponent("other")
        try fm.moveItem(at: directory, to: moved)
        try fm.createSymbolicLink(at: directory, withDestinationURL: moved)
        #expect(try await !remove())
        try fm.removeItem(at: directory)
        try fm.moveItem(at: moved, to: directory)
        #expect(try await !remove(race: "printf replacement > new && command mv new duo"))
        #expect(try Data(contentsOf: cli) == Data("replacement".utf8))
        try Data("abc".utf8).write(to: cli)
        #expect(try await remove())
        #expect(!fm.fileExists(atPath: cli.path))
        #expect(try Data(contentsOf: other) == Data("abc".utf8))
    }

    @Test func remoteHostPort() throws {
        typealias Destination = RemoteLinuxClient.Destination
        #expect(try Destination(host: "alias").port == nil)
        #expect(throws: RemoteLinuxError.self) { try Destination(host: "ssh://user:password@host") }
        #expect(throws: RemoteLinuxError.self) { try Destination(host: "user:password@host") }
        #expect(try Destination(host: "ssh://user@[::1]:22").port == nil)
        #expect(try Destination(host: "user@host", port: 2222).port == 2222)
        #expect(throws: RemoteLinuxError.self) { try Destination(host: "alias", port: 0) }
        #expect(throws: RemoteLinuxError.self) { try Destination(host: "-v", port: 22) }
    }

    @Test func uploadRejectsRedirectedAndReplacedTargets() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let build = LinuxCLIManifest.Build(abi: "amd64", version: "1", channel: "test", build: "fixture",
                                           size: 3, sha256: digest, archive: "fixture")
        let directory = root.appendingPathComponent(".local/share/duo/builds/" + digest)
        let cli = directory.appendingPathComponent("duo")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func run(_ script: String, race: String = ":") async throws -> (Bool, String) {
            let environment = ["HOME": root.path, "PATH": "/bin:/usr/bin:/sbin"]
            let arguments = ["-c", """
                stat() {
                    case "$2" in
                        %u) command stat -f %u . ;;
                        %a) command stat -f %Lp . ;;
                        *) command stat -f '%d:%i:%p' "$4" ;;
                    esac
                }
                sha256sum() { /usr/bin/shasum -a 256; }
                ln() { command ln "$3" "$4"; }
                mv() {
                    if [ "$1" = -nT ]; then command mv -n "$3" "$4"; return; fi
                    \(race)
                    command mv "$@"
                }
                printf abc | (
                \(script)
                )
                """]
            let task = try await ChildProcess.run("/bin/sh", arguments, environment: environment,
                                                  onCancel: .terminateChild)
            return (task.succeeded, String(decoding: task.standardOutput, as: UTF8.self))
        }
        let install = RemoteLinuxClient.uploadCommand(build, replacing: nil)
        #expect(try await run(install).0)
        #expect(try await run(install).0) // A concurrent sync published the same digest.
        #expect(try Data(contentsOf: cli) == Data("abc".utf8))
        try Data("broken".utf8).write(to: cli)
        let identity = try await run(RemoteLinuxClient.fileIdentity + "\nfile_identity '\(cli.path)'").1
        let repair = RemoteLinuxClient.uploadCommand(build, replacing: String(identity.prefix(64)))
        let other = root.appendingPathComponent("other")
        try fm.moveItem(at: directory, to: other)
        try fm.createSymbolicLink(at: directory, withDestinationURL: other)
        #expect(try await !run(repair).0)
        #expect(try Data(contentsOf: cli) == Data("broken".utf8))
        try fm.removeItem(at: directory)
        try fm.moveItem(at: other, to: directory)
        #expect(try await !run(repair, race: "printf changed > new && command mv new duo").0)
        #expect(try Data(contentsOf: cli) == Data("changed".utf8))
        let updated = try await run(RemoteLinuxClient.fileIdentity + "\nfile_identity '\(cli.path)'").1
        #expect(try await run(RemoteLinuxClient.uploadCommand(build, replacing: String(updated.prefix(64)))).0)
        #expect(try Data(contentsOf: cli) == Data("abc".utf8))
    }

    @Test func managedPreflight() async throws {
        typealias Probe = RemoteLinuxClient.Preflight
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("manifest.json")
        let digest = String(repeating: "a", count: 64)
        try """
            {"manifestVersion":1,"builds":[{"abi":"i686","version":"1","build":"fixture","channel":"test",
            "size":1,"sha256":"\(digest)","archive":"duo-linux-i686.tar.gz"},
            {"abi":"armv7","version":"1","build":"fixture","channel":"test",
            "size":1,"sha256":"\(String(repeating: "b", count: 64))","archive":"duo-linux-armv7.tar.gz"}]}
            """.write(to: url, atomically: true, encoding: .utf8)
        let manifest = try LinuxCLIManifest(contentsOf: url)
        func output(bits: Int, paths: Bool, overrides: String = "") async throws -> Data {
            let script = """
                uname() { echo 'Linux x86_64'; }
                getconf() { echo \(bits); }
                od() { echo 127 69 76 70 1 1 1 0 0 0 0 0 0 0 0 0 3 0 3 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0; }
                stat() { echo 'No such file or directory'; return 1; }
                command() { echo /usr/bin/apt; }
                timeout() { echo "STATUS='/var/lib/dpkg/status'"; echo "LISTS='/var/lib/apt/lists/'"; }
                \(overrides)\n                \(Probe.command(manifest, includePaths: paths))
                """
            let environment = ["HOME": root.path, "PATH": "/bin:/usr/bin"]
            let arguments = ["-c", script]
            let task = try await ChildProcess.run("/bin/sh", arguments, environment: environment,
                                                  onCancel: .terminateChild)
            #expect(task.succeeded)
            return task.standardOutput
        }
        let data = try await output(bits: 32, paths: true)
        let probe = try Probe(data, manifest: manifest)
        #expect(try probe.selectedBuild().abi == "i686")
        #expect(probe.verification == "missing\n")
        #expect(probe.paths?.binary == "/usr/bin/apt")
        // Debian armhf /bin/sh on a 64-bit kernel, then the same ELF marked soft-float.
        func arm(_ flags: Int) async throws -> Probe {
            try await Probe(output(bits: 32, paths: false, overrides: """
                uname() { echo 'Linux aarch64'; }
                od() { echo 127 69 76 70 1 1 1 0 0 0 0 0 0 0 0 0 3 0 40 0 1 0 0 0 241 33 0 0 52 0 0 0 164 2 2 0 0 \(flags) 0 5; }
                """), manifest: manifest)
        }
        let hardFloat = try await arm(4)
        #expect(try hardFloat.selectedBuild().abi == "armv7")
        let softFloat = try await arm(2)
        #expect(throws: RemoteLinuxError.self) { try softFloat.selectedBuild() }
        let unsupported = try await Probe(output(bits: 64, paths: false), manifest: manifest)
        #expect(unsupported.paths == nil)
        #expect(throws: RemoteLinuxError.self) { try unsupported.selectedBuild() }
        for override in ["getconf() { echo 32; return 1; }", "od() { echo 127 69 76 70; }", "od() { return 1; }"] {
            let failed = try await Probe(output(bits: 32, paths: false, overrides: override), manifest: manifest)
            #expect(throws: RemoteLinuxError.self) { try failed.selectedBuild() }
        }
        let broken = try await Probe(output(bits: 32, paths: true, overrides: """
            stat() { return 1; }
            timeout() { return 124; }
            """), manifest: manifest)
        #expect(broken.system.hasSuffix("x86_64"))
        #expect(broken.paths == nil)
        #expect(broken.verification == "failed\n")
        #expect(throws: RemoteLinuxError.self) {
            try RemoteLinuxClient.validateVerification(broken.verification, build: broken.selectedBuild(), peer: peer)
        }
        #expect(throws: RemoteLinuxError.self) { try Probe(data.dropLast(), manifest: manifest) }
    }

    @Test func managedCLIVerification() throws {
        let digest = String(repeating: "a", count: 64)
        let build = LinuxCLIManifest.Build(abi: "amd64", version: "1", channel: "test", build: "fixture",
                                           size: 1, sha256: digest, archive: "fixture")
        func verify(_ output: String) throws {
            try RemoteLinuxClient.validateVerification(output, build: build, peer: peer)
        }
        try verify("\(digest)  -\n")
        var requests: [LinuxCLISyncRequest] = []
        for (value, damaged, other) in [
            ("missing", false, false), ("other", false, true), ("repair " + String(repeating: "c", count: 64) + "  -", true, false),
            ("repair " + String(repeating: "b", count: 64) + "  -", true, false)
        ] {
            do {
                try verify(value + "\n")
                Issue.record("Accepted unverified CLI: \(value)")
            } catch RemoteLinuxError.syncRequired(let request) {
                requests.append(request)
                #expect(request.damaged == damaged)
                #expect(request.otherBuildPresent == other)
                #expect(request.build.sha256 == digest)
            }
        }
        #expect(!requests[2].permits(requests[3]))
        let install = try #require(requests.first)
        #expect(install.permits(install))
        for request in requests.dropFirst() {
            #expect(!install.permits(request))
        }
        do {
            try verify("inaccessible\n")
            Issue.record("Permission failure accepted")
        } catch RemoteLinuxError.remotePermission {}
        do {
            try verify("other\nextra\n")
            Issue.record("Unexpected output accepted")
        } catch RemoteLinuxError.invalidResponse {}
    }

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

    @Test func remoteAPTPaths() throws {
        let output = "/opt/bin/apt\nSTATUS='/data with spaces/dpkg/status'\nLISTS='/srv/apt'\\''s/lists/'\n"
        let paths = try #require(LinuxAPTPaths(Data(output.utf8)))
        #expect(paths.binary == "/opt/bin/apt")
        #expect(paths.status == "/data with spaces/dpkg/status")
        #expect(paths.lists == "/srv/apt's/lists/")
        for bad in ["banner\n" + output, output + "extra", String(output.dropFirst()),
                    output.replacingOccurrences(of: "/srv", with: "relative"),
                    output.replacingOccurrences(of: "/data", with: "/data\u{202e}")] {
            #expect(LinuxAPTPaths(Data(bad.utf8)) == nil)
        }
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

    @Test func rejectsInvalidPackageIdentifiersAndEmptyCompleteResults() throws {
        let list = LinuxPackageResponse(.list, schema: 1)
        list.receive(Data("""
            {"command":"list","platform":"linux","schemaVersion":1}
            {"name":"pkg","architecture":"a\u{0301}","installedVersion":"1","held":false}

            """.utf8))
        #expect(throws: RemoteLinuxError.self) { try list.finish(cli: legacy, peer: peer) }
        let check = LinuxPackageResponse(.check, schema: 1)
        check.receive(Data("""
            {"command":"check","platform":"linux","schemaVersion":1}
            {"type":"summary","checkedAt":"2026-12-08T10:00:00Z","indexCoverage":"complete","complete":true,"unresolvedPackages":[],"repositories":[]}

            """.utf8))
        #expect(throws: RemoteLinuxError.self) { try check.finish(cli: legacy, peer: peer) }
    }

    @Test func rejectsContradictoryExpiry() throws {
        let check = LinuxPackageResponse(.check, schema: 1)
        let wire = String(decoding: try read("current.ndjson"), as: UTF8.self)
            .replacingOccurrences(of: "2026-12-15T10:00:00Z", with: "2026-12-08T10:00:00Z")
        check.receive(Data(wire.utf8))
        #expect(throws: RemoteLinuxError.self) { try check.finish(cli: legacy, peer: peer) }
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
        #expect(capabilities.manualOnly == true)
        handshake.removeValue(forKey: "manualOnly")
        handshake["operations"] = ["list": [2], "check": [1, 2], "future": [7]]
        handshake["futureField"] = ["optional"]
        let noList = try decoder.decode(LinuxCapabilities.self,
                                        from: JSONSerialization.data(withJSONObject: handshake))
        #expect(noList.manualOnly == nil)
        #expect(try noList.schema(for: .check) == 1)
        #expect(throws: RemoteLinuxError.self) { try noList.schema(for: .list) }
    }

    @Test func directedResponsesRequireSourceCountAndCompletion() throws {
        let caps = try JSONDecoder().decode(LinuxCapabilities.self, from: read("../v2/capabilities.json"))
        try caps.validate()
        #expect(caps.directed)
        #expect(try caps.schema(for: .check) == 1)
        let apt = try #require(caps.sources.first)
        #expect(try apt.schema(for: .list, directed: true) == 2)
        for name in ["list", "updates", "current", "incomplete"] {
            let operation: LinuxPackageOperation = name == "list" ? .list : .check
            let data = try read("../v2/\(name).ndjson")
            let response = LinuxPackageResponse(operation, schema: 2)
            response.receive(data)
            let snapshot = try response.finish(cli: legacy, peer: peer)
            #expect(snapshot.sourceID == "apt")
            #expect(snapshot.summary?.complete == (operation == .list ? nil : name != "incomplete"))
            let truncated = LinuxPackageResponse(operation, schema: 2)
            let end = try #require(data.dropLast().lastIndex(of: 10))
            truncated.receive(data.prefix(through: end))
            #expect(throws: RemoteLinuxError.self) { try truncated.finish(cli: legacy, peer: peer) }
            let wrong = LinuxPackageResponse(operation, schema: 2, sourceID: "other")
            wrong.receive(data)
            #expect(throws: RemoteLinuxError.self) { try wrong.finish(cli: legacy, peer: peer) }
        }
    }

    @Test func malformedDirectoryNeverFallsBack() throws {
        let old = try read("capabilities.json")
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(LinuxCapabilities.self, from: old)
        #expect(!legacy.directed)
        var handshake = try #require(JSONSerialization.jsonObject(with: old) as? [String: Any])
        let apt: [String: Any] = ["id": "apt", "group": "APT", "operations": ["list": [2]]]
        let unknown: [String: Any] = ["id": "future", "group": "Tools", "operations": ["history": [2]]]
        handshake["directory"] = ["version": 1, "sources": [apt, unknown]]
        let mixed = try decoder.decode(LinuxCapabilities.self, from: JSONSerialization.data(withJSONObject: handshake))
        try mixed.validate()
        #expect(mixed.sources.map(\.id) == ["apt"])
        var invalid = apt
        invalid["id"] = "apt;echo"
        let directories: [Any] = [NSNull(), ["version": 1, "sources": []], ["version": 2, "sources": [apt]],
                                  ["version": 1, "sources": [apt, apt]], ["version": 1, "sources": [invalid]]]
        for directory in directories {
            handshake["directory"] = directory
            let data = try JSONSerialization.data(withJSONObject: handshake)
            #expect(throws: (any Error).self) { try decoder.decode(LinuxCapabilities.self, from: data).validate() }
        }
    }

    @Test func noPackageManagerStillIdentifiesTheCLI() throws {
        var handshake = try #require(JSONSerialization.jsonObject(with: read("capabilities.json")) as? [String: Any])
        handshake["backend"] = "none"
        handshake["operations"] = [String: [Int]]()
        handshake["directory"] = ["version": 1, "sources": []]
        let value = try JSONDecoder().decode(LinuxCapabilities.self, from: JSONSerialization.data(withJSONObject: handshake))
        try value.validate()
        #expect(value.sources.isEmpty)
        #expect(LinuxSourceQuery.plan(value.sources, operations: [.list, .check]).isEmpty)
        handshake.removeValue(forKey: "directory")
        let malformed = try JSONSerialization.data(withJSONObject: handshake)
        #expect(throws: RemoteLinuxError.self) { try JSONDecoder().decode(LinuxCapabilities.self, from: malformed).validate() }
    }

    @Test func independentSourceOperations() throws {
        let apt = LinuxPackageSource(id: "apt", group: "APT", operations: ["list": [2], "check": [2]])
        let inventory = LinuxPackageSource(id: "tools", group: "Tools", operations: ["list": [2]])
        let future = LinuxPackageSource(id: "next", group: "Tools", operations: ["check": [3]])
        let sources = [apt, inventory, future]
        let background = LinuxSourceQuery.plan(sources, operations: [.check])
        #expect(background.map(\.source.id) == ["apt", "next"])
        #expect(background.allSatisfy { $0.operation == .check })
        #expect(throws: RemoteLinuxError.self) { try future.schema(for: .check, directed: true) }
        #expect(try apt.schema(for: .check, directed: true) == 2)
        #expect(LinuxSourceQuery.plan(sources, operations: [.list, .check]).map(\.source.id) == ["apt", "apt", "tools", "next"])
        let response = LinuxPackageResponse(.list, schema: 2, sourceID: "tools")
        response.receive(Data("""
            {"command":"list","platform":"linux","schemaVersion":2,"rowCount":2,"source":"tools"}
            {"entryID":"é","name":"duo-independent","installedVersion":"1"}
            {"entryID":"e\u{301}","name":"duo-independent","installedVersion":"2"}

            """.utf8))
        let snapshot = try response.finish(cli: legacy, peer: peer)
        #expect(Set(snapshot.packages.map(\.itemKey)).count == 2)
        #expect(Set(snapshot.packages.map(\.id)).count == 2)
    }

    @Test func responseMustMatchTheSelectedReleaseCatalog() throws {
        let wire = String(decoding: try read("../v3/fingerprints.ndjson"), as: UTF8.self)
        let snapshot = try fingerprintList(wire)
        let release = try #require(snapshot.packages.first?.fingerprint)
        let catalog = [release.sha256: release]
        let selection = FingerprintPreview(slot: .current, revision: 2, digest: "", input: .nullDevice)
        try selection.verify(snapshot, releases: catalog)
        let forged = wire.replacingOccurrences(of: #""indexState":"current""#, with: #""indexState":"current","offline":true"#)
        #expect(try fingerprintList(forged).fingerprints?.offline == false)
        for (old, new) in [("example/tool", "other/tool"), ("1.2.3", "1.2.4"), ("Example CLI", "Other CLI"),
                           ("x86_64", "aarch64"), ("71}", "72}"), ("7bdb5f8e", "8bdb5f8e"),
                           ("current", "previous"), (#""indexRevision":2"#, #""indexRevision":3"#)] {
            let other = try fingerprintList(wire.replacingOccurrences(of: old, with: new))
            #expect(throws: RemoteLinuxError.self) { try selection.verify(other, releases: catalog) }
        }
    }

    @Test func verifiedIndexRefreshAndFallback() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let release = FingerprintTrust.Entry(arch: "x86_64", name: "Example", publisher: "example/cli",
                                             sha256: String(repeating: "a", count: 64), size: 128, version: "1")
        let old = try FingerprintTrust.canonical(FingerprintTrust.Index(schema: 1, revision: 3, entries: [release])) + Data([10])
        let new = try FingerprintTrust.canonical(FingerprintTrust.Index(schema: 1, revision: 4, entries: [release])) + Data([10])
        let first = FingerprintTrust.hash(old)
        let second = FingerprintTrust.hash(new)
        let bootstrap = FingerprintRepository.Bootstrap(root: "fixture", revision: 3, pin: "fixture", current: first, count: 1)
        let files = try FingerprintFiles(directory.path)
        func activate(_ revision: Int, _ current: String, _ previous: String) throws {
            let state = try JSONSerialization.data(withJSONObject: ["revision": revision, "pin": "fixture", "current": current,
                                                                     "previous": previous])
            try files.store(state, as: "state.json")
        }
        try files.store(old, as: first)
        try activate(3, first, second)
        let prior = try FingerprintPreview.load(directory.path, bootstrap: bootstrap)
        try files.store(new, as: second)
        try activate(4, second, first)
        let latest = try FingerprintPreview.load(directory.path, bootstrap: bootstrap)
        try files.store(old, as: second)
        #expect(try latest.input.readToEnd() == new)
        #expect(try prior.input.readToEnd() == old)
        let fallback = try FingerprintPreview.load(directory.path, bootstrap: bootstrap)
        #expect(fallback.slot == .previous && fallback.revision == 3)
        try FileManager.default.removeItem(at: directory.appendingPathComponent(first))
        #expect(throws: RemoteLinuxError.self) { try FingerprintPreview.load(directory.path, bootstrap: bootstrap) }
    }

    @Test func fingerprintSourceIsInventoryOnly() throws {
        let list = LinuxPackageSource(id: "fingerprints", group: "CLI", operations: ["list": [3], "check": [3]])
        let sources = [LinuxPackageSource.legacy, list]
        #expect(try list.schema(for: .list, directed: true) == 3)
        #expect(throws: RemoteLinuxError.self) { try list.schema(for: .check, directed: true) }
        #expect(throws: RemoteLinuxError.self) { try list.schema(for: .list, directed: false) }
        #expect(LinuxSourceQuery.plan(sources, operations: [.check]).map(\.source.id) == ["apt"])
        #expect(LinuxSourceQuery.plan(sources, operations: [.list, .check]).map(\.source.id) == ["apt", "apt"])
        let manual = LinuxSourceQuery.plan(sources, operations: [.list, .check], includeFingerprints: true)
        #expect(manual.map(\.source.id) == ["apt", "apt", "fingerprints"])
        let unsupported = LinuxPackageSource(id: "fingerprints", group: "CLI", operations: ["list": [2]])
        #expect(throws: RemoteLinuxError.self) { try unsupported.schema(for: .list, directed: true) }
        let shared = String(decoding: try read("../v2/capabilities.json"), as: UTF8.self)
        let decoder = JSONDecoder()
        let fixture = try decoder.decode(LinuxCapabilities.self, from: Data(shared.utf8))
        #expect(fixture.fingerprintIndexStdin == true)
        #expect(fixture.sources.map(\.id) == ["apt"])
        for channel in ["ci", "development"] {
            let wire = shared.replacingOccurrences(of: #""channel":"fixture""#, with: #""channel":"\#(channel)""#)
            let caps = try decoder.decode(LinuxCapabilities.self, from: Data(wire.utf8))
            try caps.validate()
            #expect(caps.sources.map(\.id) == ["apt", "fingerprints"])
            #expect(caps.indexFlag == "--index-stdin")
            #expect(try caps.source(nil).id == "apt")
            #expect(try caps.source("fingerprints").isFingerprintSource)
            for invalid in [wire.replacingOccurrences(of: "fingerprintIndexStdin", with: "ignored"),
                            wire.replacingOccurrences(of: #""list":[3]"#, with: #""list":[3],"check":[3]"#),
                            wire.replacingOccurrences(of: #""list":[3]"#, with: #""list":[2]"#)] {
                let other = try decoder.decode(LinuxCapabilities.self, from: Data(invalid.utf8))
                try other.validate()
                #expect(other.sources.map(\.id) == ["apt"])
            }
        }
        for backend in ["none", "fingerprints"] {
            let only = Data("""
                {"handshakeVersion":1,"platform":"linux","backend":"\(backend)","version":"fixture",
                 "build":"fixture","channel":"ci","operations":{},"fingerprintIndexStdin":true,
                 "directory":{"version":1,"sources":[{"id":"fingerprints","group":"CLI","operations":{"list":[3]}}]}}
                """.utf8)
            let caps = try decoder.decode(LinuxCapabilities.self, from: only)
            try caps.validate()
            #expect(throws: RemoteLinuxError.self) { try caps.source(nil) }
            #expect(try caps.source("fingerprints").isFingerprintSource)
            let extra = String(decoding: only, as: UTF8.self).replacingOccurrences(
                of: #""sources":["#, with: #""sources":[{"id":"future","group":"CLI","operations":{"unknown":[1]}},"#)
            let extended = try decoder.decode(LinuxCapabilities.self, from: Data(extra.utf8))
            try extended.validate()
            #expect(extended.sources.map(\.id) == ["fingerprints"])
            if backend == "none" {
                let future = String(decoding: only, as: UTF8.self).replacingOccurrences(of: #""list":[3]"#, with: #""list":[4]"#)
                let empty = try decoder.decode(LinuxCapabilities.self, from: Data(future.utf8))
                try empty.validate()
                #expect(empty.sources.isEmpty)
                #expect(throws: RemoteLinuxError.self) { try empty.source("fingerprints") }
            }
        }
    }

    @Test func inventoryWireDoesNotRelayUnknownRemoteFields() throws {
        let clean = try read("../v3/fingerprints.ndjson")
        let wire = String(decoding: clean, as: UTF8.self)
            .replacingOccurrences(of: "{", with: #"{"privatePath":"sensitive","#)
        let response = LinuxPackageResponse(.list, schema: 3, sourceID: "fingerprints")
        response.receive(Data(wire.utf8))
        let snapshot = try response.finish(cli: legacy, peer: peer, wireOutput: Data(wire.utf8))
        #expect(snapshot.wireOutput == clean)
    }

    private func fingerprintList(_ text: String) throws -> LinuxPackageSnapshot {
        let response = LinuxPackageResponse(.list, schema: 3, sourceID: "fingerprints")
        for byte in text.utf8 { response.receive(Data([byte])) }
        return try response.finish(cli: legacy, peer: peer)
    }

    @Test func releaseMatchAndFallbackCarryNoUpdateOrInstaller() throws {
        let wire = String(decoding: try read("../v3/fingerprints.ndjson"), as: UTF8.self)
        let value = try fingerprintList(wire)
        #expect(value.sourceID == "fingerprints")
        #expect(value.fingerprints?.indexState == .current)
        #expect(value.fingerprints?.indexRevision == 2)
        #expect(value.fingerprints?.unmatched == 2)
        #expect(value.summary == nil)
        let row = try #require(value.packages.first)
        #expect(row.name == "Example CLI")
        #expect(row.architecture == "x86_64")
        #expect(row.installedVersion == "1.2.3")
        #expect(row.candidateVersion == nil && row.candidateSources == nil && !row.held)
        #expect(row.fingerprint?.publisher == "example/tool")
        #expect(row.fingerprintCopyLabel == nil)
        #expect(row.fingerprint?.installation == "unknown")
        #expect(row.fingerprint?.size == 71)
        #expect(row.fingerprint?.sha256 == "7bdb5f8e70b3dfe9b936f054bffd67b5cb8865259f0869f1bfe299d1cbc8665d")
        let previous = wire.replacingOccurrences(of: "current", with: "previous")
        #expect(try fingerprintList(previous).fingerprints?.indexState == .previous)
        let unavailable = """
            {"command":"list","indexRevision":null,"indexState":"unavailable","platform":"linux",
            "rowCount":0,"schemaVersion":3,"source":"fingerprints","unmatched":3}
            """.replacingOccurrences(of: "\n", with: "") + "\n"
        let unknown = try fingerprintList(unavailable)
        #expect(unknown.packages.isEmpty && unknown.fingerprints?.unmatched == 3)
        #expect(unknown.fingerprints?.indexState == .unavailable)
    }

    @Test func rejectsInconsistentFingerprintEvidence() throws {
        let wire = String(decoding: try read("../v3/fingerprints.ndjson"), as: UTF8.self)
        let legacyResponse = LinuxPackageResponse(.list, schema: 1, sourceID: "fingerprints")
        legacyResponse.receive(Data("{\"schemaVersion\":1,\"platform\":\"linux\",\"command\":\"list\"}\n".utf8))
        #expect(throws: RemoteLinuxError.self) { try legacyResponse.finish(cli: legacy, peer: peer) }
        for (from, to) in [
            ("unknown", "manual"), ("example/tool", "user@private.invalid"),
            ("example/tool", "example/\u{202e}tool"), ("x86_64", "amd64"),
            ("current", "unavailable"), ("current", "unverified"),
            (#""indexRevision":2"#, #""indexRevision":null"#),
            (#""unmatched":2"#, #""unmatched":-1"#),
            (#""rowCount":1"#, #""rowCount":0"#),
            (#""size":71"#, #""size":71,"candidateVersion":"9""#),
            ("7bdb5f", "7bdb5"), ("fingerprints", "dnf5"), ("schemaVersion\":3", "schemaVersion\":2")
        ] {
            let changed = wire.replacingOccurrences(of: from, with: to)
            #expect(changed != wire)
            #expect(throws: RemoteLinuxError.self) { try fingerprintList(changed) }
        }
        let parts = wire.components(separatedBy: "\n")
        let two = parts[0].replacingOccurrences(of: #""rowCount":1"#, with: #""rowCount":2"#) + "\n" + parts[1] + "\n"
        let copy = parts[1].replacingOccurrences(of: String(repeating: "a", count: 64), with: String(repeating: "a", count: 63) + "b")
        let copies = try fingerprintList(two + copy + "\n").packages
        #expect(Set(copies.map(\.itemKey)).count == 2)
        #expect(Set(copies.compactMap(\.fingerprintCopyLabel)) == ["#1", "#2"])
        #expect(throws: RemoteLinuxError.self) { try fingerprintList(two) }
        #expect(throws: RemoteLinuxError.self) { try fingerprintList(two + parts[1] + "\n") }
        #expect(throws: RemoteLinuxError.self) {
            try fingerprintList(two + copy.replacingOccurrences(of: "1.2.3", with: "1.2.4") + "\n")
        }
    }

    @Test func incompleteDNF5CheckExplainsMissingResults() throws {
        let wire = try read("../v2/dnf5-incomplete.ndjson")
        let response = LinuxPackageResponse(.check, schema: 2, sourceID: "dnf5")
        response.receive(wire)
        let snapshot = try response.finish(cli: legacy, peer: peer)
        #expect(snapshot.summary?.complete == false)
        #expect(snapshot.summary?.dnf5?.staleRepositories == ["droplet-agent"])
        #expect(snapshot.summary?.dnf5?.unmatchedPackages == ["tool"])

        let contradictory = LinuxPackageResponse(.check, schema: 2, sourceID: "dnf5")
        contradictory.receive(Data(String(decoding: wire, as: UTF8.self).replacingOccurrences(of: "false", with: "true").utf8))
        #expect(throws: RemoteLinuxError.self) { try contradictory.finish(cli: legacy, peer: peer) }
    }

    @Test func fedoraDNF5Response() throws {
        let wire = try read("../v2/dnf5.ndjson")
        let response = LinuxPackageResponse(.check, schema: 2, sourceID: "dnf5")
        response.receive(wire)
        let snapshot = try response.finish(cli: legacy, peer: peer)
        #expect(snapshot.summary?.complete == true)
        let row = try #require(snapshot.packages.first)
        #expect(row.architecture == "x86_64")
        #expect(row.installedVersion == "2:9.2.1202-1.fc43")
        #expect(row.candidateVersion == "2:9.2.1302-3.fc43")
        let mismatched = LinuxPackageResponse(.check, schema: 2, sourceID: "dnf5")
        let broken = String(decoding: wire, as: UTF8.self).replacingOccurrences(of: "|x86_64|", with: "|i686|")
        mismatched.receive(Data(broken.utf8))
        #expect(throws: RemoteLinuxError.self) { try mismatched.finish(cli: legacy, peer: peer) }
    }
}
