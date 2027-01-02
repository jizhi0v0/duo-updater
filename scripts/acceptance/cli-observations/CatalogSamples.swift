import CryptoKit
import Darwin
import Foundation
import os

/// The protocol captures just the public GET in the isolated acceptance
/// process. No live endpoint, installation metadata or request log is used.
private final class CatalogFile: URLProtocol, @unchecked Sendable {
    struct Fixture {
        var file = Data()
        var requests: [URLRequest] = []
    }
    static let fixture = OSAllocatedUnfairLock(initialState: Fixture())
    static let url = URL(string: "https://catalog.invalid/public/complete.json")!

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let bytes = Self.fixture.withLock { state in
            state.requests.append(request)
            return state.file
        }
        guard let url = request.url, url == Self.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Length": String(bytes.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor public enum CatalogSamples {
    private enum Failure: Error { case unexpected(Int) }
    private static func require(_ ok: Bool, _ line: Int = #line) throws {
        guard ok else { throw Failure.unexpected(line) }
    }

    public static func adapter(_ manifest: LinuxCLIManifest) throws -> CLICatalogUpdates {
        let publicFile = try Data(contentsOf: manifest.directory.appending(path: "rehearsal-v5.json"))
        CatalogFile.fixture.withLock { $0.file = publicFile }
        return CLICatalogUpdates(endpoint: CatalogFile.url, cache: .shared) { request in
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [CatalogFile.self]
            return try await CLICatalogDistribution.download(request, using: config)
        }
    }

    public static var transfers: Int { CatalogFile.fixture.withLock { $0.requests.count } }
    public static var installed: Bool { (try? CLICatalogCache.shared.current().revision) == 5 }

    public static func verify(
        root: URL, manifest: LinuxCLIManifest, updates: CLICatalogUpdates, withdrawing digest: String
    ) async throws -> (withdrawal: CLICatalogUpdates, conflict: CLIHistory.Item, untrusted: CLIHistory.Item) {
        let cache = CLICatalogCache.shared
        try require(cache.directory.path.hasPrefix(root.path + "/"))
        let fresh = CLICatalogCache(directory: root.appending(path: "new-catalog"), publicKey: cache.publicKey)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<16 {
                group.addTask { try fresh.withCurrent(.bundled) {} }
            }
            for try await accepted in group { try require(accepted) }
        }
        let directory = fresh.directory.path
        let attributes = try FileManager.default.attributesOfItem(atPath: directory)
        try require(attributes[.posixPermissions] as? Int == 0o700)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory)
        do {
            _ = try fresh.withCurrent(.bundled) { throw Failure.unexpected(#line) }
            throw Failure.unexpected(#line)
        } catch CLICatalogError.storage {}
        print("CASE concurrent-first-history-publication")
        try require(updates.refreshIfDue(enabled: false) == nil && transfers == 2)
        let first = try cache.current()
        try require(first.revision == 5 && first.records.count == 232)
        try await LinuxTrace.verifyDownloaded(manifest)
        let file = CatalogFile.fixture.withLock { $0.file }
        let signed = try CLICatalogEnvelope.verified(file, key: CLICatalogDistribution.publicKey)
        try require(signed.artifacts == first.records)
        let persisted = try Data(contentsOf: cache.directory.appending(path: "catalog-5.json"))
        try require(persisted == file)
        let release = try await mac(root: root, manifest: manifest)
        let issues = try await evidence(in: root.appending(path: "evidence"), manifest: manifest,
                                        release: release, records: signed.artifacts)
        try require(!FileManager.default.fileExists(atPath: root.appending(path: "unexpected-execution").path))
        try require(transfers == 2)
        await updates.refreshIfDue(enabled: true)?.value
        await updates.refreshIfDue(enabled: true)?.value
        let requests = CatalogFile.fixture.withLock { $0.requests }
        try require(requests.count == 3 && requests.dropFirst().allSatisfy {
            $0.allHTTPHeaderFields == requests[0].allHTTPHeaderFields
        })
        for request in requests {
            try require(request.url == CatalogFile.url && request.httpMethod == "GET")
            try require(request.httpBody == nil && request.httpBodyStream == nil && !request.httpShouldHandleCookies)
            let fields = Set((request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
            try require(fields.isSubset(of: ["user-agent", "accept", "accept-encoding", "accept-language", "connection", "host"]))
            try require(request.value(forHTTPHeaderField: "User-Agent") == "DuoUpdater-CLICatalog")
        }
        print("CASE one-public-request-across-inventories")

        var altered = signed
        altered.receipt.signature[0] ^= 1
        let corrupted = try CLICatalogManifest.encode(altered)
        for bad in [corrupted, Data(file.dropLast())] {
            let update = CLICatalogUpdates(endpoint: CatalogFile.url, cache: cache) { _ in bad }
            await update.refreshIfDue(enabled: true)?.value
            try require(try cache.current().records == first.records)
            try require(try Data(contentsOf: cache.directory.appending(path: "catalog-5.json")) == file)
        }
        let offline = CLICatalogUpdates(endpoint: CatalogFile.url, cache: cache) { _ in
            throw URLError(.notConnectedToInternet)
        }
        await offline.refreshIfDue(enabled: true)?.value
        try require(try cache.current().records == first.records)
        try require(transfers == 3)
        print("CASE reject-bad-signature-and-offline-fallback")
        try await linuxHistory(root.appending(path: "linux-history"), manifest: manifest, releases: signed.artifacts)
        let withdrawal = try await recovery(root.appending(path: "recovery"), manifest: manifest, releases: signed.artifacts,
                                            revoked: digest)
        return (withdrawal, issues.0, issues.1)
    }

    private static func mac(root: URL, manifest: LinuxCLIManifest) async throws -> URL {
        let archive = manifest.directory.appending(path: "fx.tar.gz")
        let candidate = try await ChildProcess.run("/usr/bin/tar", ["-xOzf", archive.path, "fx"],
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(11)), onCancel: .terminateChild,
            outputLimits: .init(stdout: 10 << 20, stderr: 16_384))
        try require(candidate.succeeded && !candidate.timedOut)
        let home = root.appending(path: "catalog-mac")
        let directory = home.appending(path: "bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appending(path: "private-unknown")
        try candidate.standardOutput.write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let before = LocalCLIFile(path.path)
        let scanner = FxScanner(home: home, readVersion: { _ in fatalError("Unexpected execution") })
        let installs = await CLIScanFolders.$configuredFolders.withValue([directory.path]) {
            await FxProvider().observe(scanner: scanner)
        }
        let history = await LocalIdentityStore.shared.history(for: .local)
        guard let item = history.items.first, let install = installs.first else { throw Failure.unexpected(#line) }
        try require(history.items.count == 1 && item.confirmed && item.product == .fx && item.version == "0.0.12")
        try require(installs.count == 1 && install.version == nil && install.origin == .identified)
        let status = await FxCheck(latest: { _ in fatalError("Catalog granted a lookup") })
            .status(of: install, settings: .init(), busy: nil)
        try require(status.manualCommand == nil && status.oneClick == nil && status.latestVersion == nil)
        try require(before == LocalCLIFile(path.path) && Data(contentsOf: path) == candidate.standardOutput)
        print("CASE signed-mac-release-without-provider-authority")
        return path
    }

    /// Install a different catalog between hashing the file and saving
    /// the decision. Neither an outdated match nor a miss may alter a choice.
    private static func localSelection(home: URL, file: URL, publicKey: Data, incoming: Data, outgoing: Data) async throws {
        let cache = CLICatalogCache(directory: home.appending(path: "choice-catalog"), publicKey: publicKey)
        let store = LocalIdentityStore(directory: home.appending(path: "choice-history"), catalog: cache)
        let scanner = FxScanner(home: home, readVersion: { _ in fatalError("Selected file ran") })
        let choice = try CLIFileSelection(file)
        try await store.associate(choice, with: .obg, scanner: scanner)
        guard let first = await store.history(for: .local).items.first, let id = first.associationID
        else { throw Failure.unexpected(#line) }
        for (revision, data) in [(UInt32(5), incoming), (6, outgoing)] {
            let switching = FxScanner(home: home, checkSignature: { url in
                do { try cache.install(data) } catch { fatalError("Fixture publication failed") }
                return FxScanner.verifyVercelSignature(url)
            }, readVersion: { _ in fatalError("Selected file ran") })
            do {
                try await store.associate(choice, with: .amp, scanner: switching)
                throw Failure.unexpected(#line)
            } catch CLIAssociationError.changed {}
            try require(try cache.current().revision == revision)
            let history = await store.history(for: .local)
            guard let saved = history.items.first, history.items.count == 1 else { throw Failure.unexpected(#line) }
            try require(saved.id == first.id && saved.associationID == id && !saved.associationPaused && saved.association == .obg)
        }
        try await store.associate(choice, with: .amp, scanner: scanner)
        let fresh = await store.history(for: .local).items.first
        try require(fresh?.id == first.id && fresh?.association == .amp && fresh?.associationID != id)
        try require(LocalCLIFile(file.path) == choice.stamp)
        print("CASE mac-association-requires-current-catalog")
    }

    /// A one-use test issuer contradicts the native signer of a real fx copy.
    /// The other file is the locally compiled fixture with no trusted signer.
    private static func evidence(in home: URL, manifest: LinuxCLIManifest, release: URL, records: [CLIArtifact])
        async throws -> (CLIHistory.Item, CLIHistory.Item) {
        let key = Curve25519.Signing.PrivateKey()
        let cache = CLICatalogCache(directory: home.appending(path: "catalog"), publicKey: key.publicKey.rawRepresentation)
        let store = LocalIdentityStore(directory: home.appending(path: "history"), catalog: cache)
        var probe = FxScanner(home: home, readVersion: { _ in fatalError("Conflicting release was run") })
        probe.catalog = cache
        let scanner = probe
        let folder = home.appending(path: "bin", directoryHint: .isDirectory)
        let chosen = folder.appending(path: "chosen")
        let provider = scanner.conventionalPath
        let renamed = folder.appending(path: "renamed")
        let linked = folder.appending(path: "linked")
        let fm = FileManager.default
        for (source, path) in [(manifest.directory.appending(path: "local-fixture.bin"), chosen),
                               (release, provider), (release, renamed)] {
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: path)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        }
        try fm.linkItem(at: provider, to: linked)
        let files = [chosen, provider, renamed, linked]
        let stamps = files.map { LocalCLIFile($0.path) }
        return try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            guard let original = scanner.locate(userPaths: []).installs.first, original.signature == .vercel,
                  original.problem == nil && !original.quarantined,
                  let link = scanner.userInstall(at: linked.path), let another = scanner.userInstall(at: renamed.path)
            else { throw Failure.unexpected(#line) }
            try await store.associate(CLIFileSelection(chosen), with: .obg, scanner: scanner)
            try require(await store.history(for: .local).associationCount == 1)
            func record(_ path: URL) throws -> CLIArtifact {
                let data = try Data(contentsOf: path)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                return CLIArtifact(product: .codex, platform: .macOS, architecture: "arm64", version: "1.2.3",
                                   sha256: digest, size: data.count, publisher: "example/tool")
            }
            let exact = try record(chosen)
            let other = try record(provider)
            let linux = records.filter { $0.platform == .linux }
            let publication = try signed(key, 5, linux + [exact, other])
            try await localSelection(home: home, file: chosen, publicKey: cache.publicKey,
                                     incoming: publication, outgoing: signed(key, 6, linux + [other]))
            // Switch the catalog during a legitimate version read. Never
            // execute the fixture. The second copy must not reach the reader.
            var switching = FxScanner(home: home, readVersion: { url in
                guard url.path == original.executable else { fatalError("Second copy reached the reader") }
                do { try cache.install(publication) } catch { fatalError("Fixture publication failed") }
                return "0.0.12"
            })
            switching.catalog = cache
            let switched = await switching.scan(userPaths: [renamed.path])
            try require(switched.count == 2 && switched.allSatisfy { $0.problem == .identityConflict && $0.version == nil })
            let clickCache = CLICatalogCache(directory: home.appending(path: "click"), publicKey: cache.publicKey)
            var clicking = FxScanner(home: home, readVersion: { _ in
                do { try clickCache.install(publication) } catch { fatalError("Fixture publication failed") }
                return "0.0.12"
            })
            clicking.catalog = clickCache
            try require(await clicking.reread(original) == nil)
            try require(try clickCache.current().revision == 5)
            print("CASE catalog-change-during-version-read")

            let channel = CLICatalogCache(directory: home.appending(path: "channel"), publicKey: cache.publicKey)
            let historyStore = LocalIdentityStore(directory: home.appending(path: "channel-history"), catalog: channel)
            let verified = FxScanner(home: home, readVersion: { _ in "0.0.12" })
            let source = FxProvider(userPaths: [renamed.path])
            let before = await source.observe(scanner: verified, store: historyStore)
            try require(before.map(\.version) == ["0.0.12", "0.0.12"])
            let prior = await historyStore.history(for: .local)
            let ids = Set(prior.items.filter { $0.product == .fx && $0.confirmed && $0.version == "0.0.12" }.map(\.id))
            try require(ids.count == 2)
            let lookup = FxCheck(latest: { _ in
                guard try channel.current().revision == 4 else { fatalError("Lookup after publication") }
                try channel.install(publication)
                return .stable(version: "1.0.0")
            })
            let report = await source.check(scanner: verified, store: historyStore, check: lookup) { (.init(), []) }
            try require(try channel.current().revision == 5)
            try require(report.statuses.count == 2 && report.statuses.allSatisfy {
                $0.installedVersion == nil && $0.latestVersion == nil && $0.oneClick == nil && $0.manualCommand == nil
            })
            try require(report.sightings.count == 2 && report.sightings.allSatisfy { $0.version == nil })
            print("CASE catalog-change-during-channel-check")
            let recorded = await historyStore.history(for: .local)
            let blocked = recorded.items.filter { ids.contains($0.id) }
            try require(recorded.lastScan == .complete && blocked.count == 2 && blocked.allSatisfy {
                !$0.confirmed && $0.issue == .conflict && $0.version == nil && $0.change != .content
            })
            guard let publishedConflict = blocked.first else { throw Failure.unexpected(#line) }
            let clean = try signed(key, 6, linux + [exact], revoked: [other.sha256])
            try channel.install(clean)
            _ = await source.observe(scanner: verified, store: historyStore)
            let recovered = await historyStore.history(for: .local).items.filter { ids.contains($0.id) }
            try require(recovered.count == 2 && recovered.allSatisfy {
                $0.confirmed && $0.issue == nil && $0.version == "0.0.12" && $0.change != .content
            })
            print("CASE catalog-conflict-history-and-recovery")

            for blocked in [true, false] {
                let start = try signed(key, 5, linux + [blocked ? other : exact])
                for replaced in [true, false] {
                    try await laterCopy(home: home.appending(path: "later-\(blocked)-\(replaced)"),
                                        release: provider, publicKey: cache.publicKey, publication: start,
                                        clean: clean, blocked: blocked, replaced: replaced)
                }
            }
            print("CASE catalog-change-keeps-later-copy-blocked")

            let bounded = FxScan([original, link, another], catalog: cache, limit: Int64(other.size))
            try require(bounded.installs.map(\.problem) == [.identityConflict, .identityConflict, .identityUnavailable])
            let boundedReport = await FxProvider.report(scan: bounded, settings: .init(), processes: [],
                check: FxCheck(latest: { _ in fatalError("Unchecked file queried the channel") }))
            try require(boundedReport.statuses.allSatisfy { $0.latestVersion == nil && $0.oneClick == nil && $0.manualCommand == nil })
            try require(CLIToolWording.reason(.unsupportedInstaller, of: boundedReport.statuses[2])
                        == String(localized: "Couldn’t verify this copy"))
            print("CASE shared-hard-link-check-and-read-limit")
            let installs = await FxProvider().observe(scanner: scanner, store: store)
            let history = await store.history(for: .local)
            guard let hit = history.items.first(where: { $0.confirmed && $0.product == .codex }),
                  let conflict = history.items.first(where: { $0.issue == .conflict }),
                  let disputed = installs.first(where: { $0.path == original.path }),
                  let passive = installs.first(where: { $0.path == renamed.path }) else { throw Failure.unexpected(#line) }
            try require(passive.origin == .identified && passive.problem == .identityConflict)
            let display = await FxCheck(latest: { _ in fatalError("Renamed file queried the channel") })
                .status(of: passive, settings: .init(), busy: nil)
            try require(display.withheld == .unsupportedInstaller && display.oneClick == nil && display.manualCommand == nil)
            try require(CLIToolWording.reason(.unsupportedInstaller, of: display) == String(localized: "Product identities disagree."))
            print("CASE renamed-signature-conflict")
            try require(history.associationCount == 0 && hit.version == exact.version)
            do {
                try await store.associate(CLIFileSelection(chosen), with: .obg, scanner: scanner)
                throw Failure.unexpected(#line)
            } catch CLIAssociationError.alreadyIdentified {}
            try require(!conflict.confirmed && conflict.version == nil && disputed.problem == .identityConflict)
            try require(await scanner.reread(original) == nil)
            let result = await FxCheck(latest: { _ in fatalError("Conflicting release triggered a lookup") })
                .status(of: disputed, settings: .init(), busy: nil)
            try require(result.oneClick == nil && result.manualCommand == nil && result.latestVersion == nil)
            try cache.install(signed(key, 6, linux + [other], revoked: [exact.sha256]))
            let reopened = LocalIdentityStore(directory: store.directory, catalog: cache)
            guard let withdrawn = await reopened.history(for: .local).items.first(where: { $0.id == hit.id })
            else { throw Failure.unexpected(#line) }
            try require(withdrawn.issue == .untrusted && withdrawn.version == nil && !withdrawn.confirmed)
            for _ in 0..<2 { _ = await FxProvider().observe(scanner: scanner, store: reopened) }
            guard let checked = await reopened.history(for: .local).items.first(where: { $0.id == hit.id })
            else { throw Failure.unexpected(#line) }
            try require(checked.issue == .untrusted && checked.version == nil && !checked.confirmed)
            try require(checked.change != .content && checked.life == .observed)
            try require(files.map { LocalCLIFile($0.path) } == stamps)
            return (publishedConflict, checked)
        }
    }

    /// Only the inert leading control has an injected signature.
    /// The later copy and its quarantined replacement both have real fx seals.
    private static func laterCopy(home: URL, release: URL, publicKey: Data,
                                  publication: Data, clean: Data, blocked: Bool, replaced: Bool) async throws {
        let fm = FileManager.default
        let cache = CLICatalogCache(directory: home.appending(path: "catalog"), publicKey: publicKey)
        try cache.install(publication)
        let earlier = home.resolvingSymlinksInPath().appending(path: "first")
        try Data("inert version reader control".utf8).write(to: earlier)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: earlier.path)
        let later = home.resolvingSymlinksInPath().appending(path: "later")
        let replacement = home.appending(path: "replacement")
        for path in [later, replacement] { try fm.copyItem(at: release, to: path) }
        let attribute = Data("0081;00000000;Fixture;".utf8)
        try require(attribute.withUnsafeBytes {
            setxattr(replacement.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
        } == 0)
        let reads = OSAllocatedUnfairLock(initialState: [URL]())
        var probe = FxScanner(home: home, checkSignature: { url in
            url == earlier ? .vercel : FxScanner.verifyVercelSignature(url)
        }, readVersion: { url in
            reads.withLock { $0.append(url) }
            if url == earlier {
                guard !replaced || rename(replacement.path, later.path) == 0 else { return nil }
                do { try cache.install(clean) } catch { return nil }
            }
            return "0.0.12"
        })
        probe.catalog = cache
        let scanner = probe
        try await CLIScanFolders.$configuredFolders.withValue([]) {
            let paths = [earlier.path, later.path]
            let initial = scanner.locate(userPaths: paths).installs
            try require(initial.count == 2 && initial[1].problem == (blocked ? .identityConflict : nil)
                        && !initial[1].quarantined && initial[1].signature == .vercel)
            let found = await scanner.scan(userPaths: paths)
            try require(try cache.current().revision == 6 && found.count == 2 && found[0].version == "0.0.12")
            let withheld = blocked || replaced
            try require(found[1].version == (withheld ? nil : "0.0.12"))
            try require(found[1].problem == (withheld ? .identityUnavailable : nil))
            var expected = withheld ? [earlier] : [earlier, later]
            try require(reads.withLock { $0 } == expected)

            let fresh = await scanner.scan(userPaths: [later.path])
            try require(fresh.count == 1 && fresh[0].signature == .vercel && fresh[0].quarantined == replaced)
            try require(fresh[0].version == (replaced ? nil : "0.0.12"))
            if !replaced { expected.append(later) }
            try require(reads.withLock { $0 } == expected)
        }
    }

    private static func signed(_ key: Curve25519.Signing.PrivateKey, _ number: UInt32, _ entries: [CLIArtifact],
                               revoked: [String] = [], reader: Int = 1) throws -> Data {
        let header = CLICatalogManifest(schema: 1, revision: number, minimumReader: reader,
            digest: try CLICatalogManifest.digest(entries), revoked: revoked)
        let receipt = CLICatalogReceipt(manifest: header, signature: try key.signature(for: header.signingBytes()))
        return try CLICatalogManifest.encode(CLICatalogEnvelope(receipt: receipt, artifacts: entries))
    }

    /// Only the scan ID and the selected entry token are adapted to the
    /// saved Mac profile. The packaged probes supplied the observations,
    /// root, object, binding proof and index echoes for the same real file.
    private static func linuxHistory(_ root: URL, manifest: LinuxCLIManifest, releases: [CLIArtifact]) async throws {
        for abi in ["aarch64", "x86_64"] {
            let resource = manifest.directory.appending(path: "fixture-\(abi).json")
            let trace = try JSONDecoder().decode(LinuxTrace.self, from: Data(contentsOf: resource))
            guard let build = manifest.builds.first(where: { $0.abi == abi }), build.sha256 == trace.digest,
                  let release = releases.first(where: { $0.platform == .linux && $0.architecture == abi &&
                      $0.product == .graff && $0.version == "0.302.74.110" }) else { throw Failure.unexpected(#line) }
            let key = Curve25519.Signing.PrivateKey()
            let folder = root.appending(path: abi)
            let cache = CLICatalogCache(directory: folder.appending(path: "catalog"), publicKey: key.publicKey.rawRepresentation)
            let store = LocalIdentityStore(directory: folder.appending(path: "history"), catalog: cache)
            let peer = LinuxSSHIdentity(hostKey: "fixture", account: "fixture")
            let target = CLIHistoryTarget.remote(UUID()), binding = CLIHistoryTarget.remote(UUID())
            func start(_ profile: CLIHistoryTarget, purpose: CLIHistoryTicket.Purpose = .inventory) async throws -> CLIHistoryContext {
                let ticket = try await store.begin(profile, purpose: purpose)
                return try await store.prepare(ticket, scope: .linux(peer))
            }
            func read(_ wire: String, _ number: Int, _ request: LinuxObservationRequest) throws
                -> (LinuxPackageSnapshot, BundledFingerprintIndex.Catalog) {
                let index = try BundledFingerprintIndex.load(from: [manifest.directory], request: request, cache: cache)
                defer { try? index.input.close() }
                let echo = String(format: "%064x", number)
                var response = wire.replacingOccurrences(of: echo, with: request.scanID)
                if request.bindings != nil, let entry = request.entries.first {
                    let source = LinuxObservationRequest(scopeSalt: String(repeating: "a", count: 64))
                    response = response.replacingOccurrences(of: source.entryToken("private-tool"), with: entry)
                }
                let snapshot = try LinuxObservations.snapshot(Data(response.utf8), request: request, index: index,
                                                              cli: build.identity, peer: peer, capture: false)
                return (snapshot, index.catalog)
            }
            func batch(_ wire: String, _ number: Int, _ context: CLIHistoryContext) throws -> CLIObservationBatch {
                let (snapshot, catalog) = try read(wire, number, context.request)
                return try CLIObservationBatch(snapshot: snapshot, context: context, catalog: catalog)
            }
            func scan(_ target: CLIHistoryTarget, _ wire: String, _ number: Int) async throws -> CLIHistory.Item {
                let context = try await start(target)
                try await store.commit(context, batch: batch(wire, number, context))
                let history = await store.history(for: target)
                guard history.lastScan == .complete, history.items.count == 1, let item = history.items.first
                else { throw Failure.unexpected(#line) }
                return item
            }
            func select(_ target: CLIHistoryTarget, _ wire: String, _ number: Int, product: CLIProduct = .fx,
                        beforeSaving replacement: Data? = nil) async throws {
                let context = try await start(target, purpose: .selection)
                let choice = try context.request.selecting("private-tool", salt: String(repeating: "d", count: 64))
                let (snapshot, catalog) = try read(wire, number, choice)
                if let replacement { try cache.install(replacement) }
                do {
                    try await store.associate(context, choice: choice, product: product, snapshot: snapshot, catalog: catalog)
                    try require(replacement == nil)
                } catch LocalIdentityStore.Failure.stale {
                    try require(replacement != nil)
                    await store.finish(context.ticket)
                }
            }
            try cache.install(signed(key, 5, releases))
            let first = try await scan(target, trace.revision5, 10)
            try require(first.confirmed && first.product == .graff && first.version == release.version)
            let pending = try await start(target)
            let delayed = try batch(trace.revision5, 10, pending)
            try cache.install(signed(key, 6, releases.filter { $0 != release }))
            do {
                try await store.commit(pending, batch: delayed)
                throw Failure.unexpected(#line)
            } catch LocalIdentityStore.Failure.stale { await store.finish(pending.ticket) }
            let failed = await store.history(for: target)
            try require(failed.lastScan == .failed && failed.items.first?.lastSeen == first.lastSeen)
            let newer = try signed(key, 7, releases)
            try cache.install(newer)
            try Data().write(to: cache.directory.appending(path: "catalog-7.json"))
            try require(try cache.current().revision == 6 && cache.revocations().isEmpty)
            for _ in 0..<2 {
                let missing = try await scan(target, trace.unlisted, 40)
                try require(missing.id == first.id && !missing.confirmed && missing.version == nil)
                try require(missing.issue == .untrusted && missing.change != .content && missing.life == .observed)
            }
            try await select(binding, trace.unknownChoice, 41)
            guard let choice = await store.history(for: binding).items.first?.associationID else { throw Failure.unexpected(#line) }
            // Bind the real file once with the release bytes, once with
            // an in-place edit. The next lookup returns the same release.
            var selections: [(CLIHistoryTarget, UUID, Bool)] = []
            for (wire, number, edited) in [(trace.unknownChoice, 41, false), (trace.editedChoice, 45, true)] {
                let profile = CLIHistoryTarget.remote(UUID())
                try await select(profile, wire, number, product: .graff)
                guard let item = await store.history(for: profile).items.first, item.association == .graff,
                      !item.associationPaused, !item.confirmed else { throw Failure.unexpected(#line) }
                selections.append((profile, item.id, edited))
            }
            // Repair the same receipt between inspection and saving a
            // replacement association. Neither this nor a stale rejection
            // after the following revision may alter the original choice.
            try await select(binding, trace.unknownChoice, 41, beforeSaving: newer)
            for (profile, id, edited) in selections {
                let promoted = try await scan(profile, trace.restored, 42)
                try require(promoted.id == id && promoted.confirmed && promoted.product == .graff)
                try require(promoted.version == release.version && promoted.change == (edited ? .content : nil))
                try require(await store.history(for: profile).associationCount == 0)
            }
            let restored = try await scan(target, trace.restored, 42)
            try require(restored.id == first.id && restored.confirmed && restored.version == first.version)
            try require(restored.issue == nil && restored.change != .content)
            let edited = try await scan(target, trace.edited, 44)
            try require(edited.id == first.id && !edited.confirmed && edited.issue == nil && edited.change == .content)
            try await select(binding, trace.knownChoice, 43, beforeSaving: signed(key, 8, releases))
            let retained = await store.history(for: binding)
            try require(retained.associationCount == 1 && retained.items.first?.associationID == choice)
            try require(retained.items.first?.association == .fx && retained.items.first?.associationPaused == false)
        }
        print("CASE linux-history-stays-on-reviewed-catalog")
        print("CASE linux-catalog-fallback-and-real-edit")
        print("CASE linux-selection-requires-current-catalog")
        print("CASE linux-promotion-verifies-bound-bytes")
    }

    private static func recovery(_ directory: URL, manifest: LinuxCLIManifest, releases: [CLIArtifact],
                                 revoked: String) async throws -> CLICatalogUpdates {
        // A separate ephemeral issuer exercises transitions without giving
        // the production reader a signing key or an alternate trust root.
        let key = Curve25519.Signing.PrivateKey()
        let cache = CLICatalogCache(directory: directory, publicKey: key.publicKey.rawRepresentation)
        guard let withdrawn = releases.first(where: { $0.platform == .linux && $0.sha256 == revoked }) else {
            throw Failure.unexpected(#line)
        }
        func make(_ number: UInt32, revoke: Bool, reader: Int = 1, records: [CLIArtifact]? = nil) throws -> Data {
            let entries = (records ?? releases).filter { !revoke || $0.sha256 != revoked }
            return try signed(key, number, entries, revoked: revoke ? [revoked] : [], reader: reader)
        }
        func reject(_ bytes: Data) throws {
            do { try cache.install(bytes) } catch { return }
            throw Failure.unexpected(#line)
        }
        let old = try make(5, revoke: false)
        let next = try make(6, revoke: true)
        let bundled = try cache.current()
        try require(try bundled.latest == nil && cache.isCurrent(bundled))
        try require(!FileManager.default.fileExists(atPath: directory.path))
        var excluded = false
        let accepted = try cache.withCurrent(bundled) {
            // A second opener tries the installer's lock during the final
            // history write, even on a Mac that had no catalog directory.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw Failure.unexpected(#line) }
            defer { close(fd) }
            excluded = flock(fd, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK
        }
        try require(accepted && excluded)
        try require(try cache.current().latest == nil)
        try cache.install(old)
        let initial = try cache.current()
        try require(initial.revision == 5 && initial.records == releases)
        let stale = try cache.withCurrent(bundled) { throw Failure.unexpected(#line) }
        try require(!stale)
        print("CASE first-catalog-install-and-history-publication")
        // Use a genuinely newer candidate so the revision check cannot
        // conceal a missing signature, digest or metadata check.
        let candidate = try JSONDecoder().decode(CLICatalogEnvelope.self, from: next)
        var corrupted = candidate
        corrupted.receipt.signature[0] ^= 1
        try reject(CLICatalogManifest.encode(corrupted))
        let reordered = CLICatalogEnvelope(receipt: candidate.receipt, artifacts: candidate.artifacts.reversed())
        try reject(CLICatalogManifest.encode(reordered))
        for platform in [CLIArtifact.Platform.linux, .macOS] {
            let onePlatform = candidate.artifacts.filter { $0.platform == platform }
            try require(!onePlatform.isEmpty)
            try reject(make(6, revoke: true, records: onePlatform))
            try require(try cache.isCurrent(initial) && cache.current().records == releases)
            var records = candidate.artifacts
            guard let index = records.lastIndex(where: { $0.platform == platform }) else { throw Failure.unexpected(#line) }
            let item = records[index]
            records[index] = CLIArtifact(product: item.product, platform: platform, architecture: item.architecture,
                                         version: "invalid", sha256: item.sha256, size: item.size, publisher: item.publisher)
            try reject(make(6, revoke: true, records: records))
        }
        try require(try cache.isCurrent(initial) && cache.current().records == releases)
        try require(try Data(contentsOf: directory.appending(path: "catalog-5.json")) == old)
        try require(!FileManager.default.fileExists(atPath: directory.appending(path: "catalog-6.json").path))
        print("CASE reject-invalid-newer-catalog")
        print("CASE reject-signed-single-platform-catalogs")
        // Simulate an interruption after writing the new file and before
        // committing the signed receipt. A reopened reader sees only r5.
        let body = directory.appending(path: "catalog-6.json")
        try next.write(to: body)
        let reopened = CLICatalogCache(directory: directory, publicKey: key.publicKey.rawRepresentation)
        try require(try reopened.current().revision == 5)
        // The remote observation carries no local content token. Losing
        // this match after withdrawal cannot establish a file edit.
        let store = LocalIdentityStore(directory: directory.appending(path: "history"), catalog: reopened)
        let target = CLIHistoryTarget.remote(UUID())
        let scope = CLIHistoryScope.linux(.init(hostKey: "fixture", account: "fixture"))
        let object = CLIIdentityToken.random()
        let entry = CLIIdentityToken.random()
        let root = CLIIdentityToken.random()
        func observe(_ identity: CLIIdentification?) async throws -> CLIHistory.Item {
            var batch = CLIObservationBatch(root: root, complete: true)
            batch.entities[object] = .init(entries: [entry: .regular], identity: identity)
            batch.checkedEntries = [entry]
            try await store.commit(store.prepare(store.begin(target), scope: scope), batch: batch)
            guard let item = await store.history(for: target).items.first else { throw Failure.unexpected(#line) }
            return item
        }
        let prior = try await observe(.exact(withdrawn))
        try require(prior.confirmed && prior.version == withdrawn.version)
        try reopened.install(next)
        try require(try !cache.isCurrent(initial))
        for _ in 0..<2 {
            let current = try await observe(nil)
            try require(current.id == prior.id && !current.confirmed && current.version == nil && current.life == .observed)
            try require(current.issue == .untrusted && current.change != .content)
        }
        print("CASE prior-linux-fingerprint-stays-withdrawn")
        try reject(old)
        try reject(make(7, revoke: false))
        try reject(make(7, revoke: true, reader: 2))
        try require(try cache.current().revision == 6)
        try Data().write(to: body)
        let recovery = try cache.current()
        try require(recovery.revision == 5 && !recovery.records.contains { $0.sha256 == revoked })
        try require(try cache.isCurrent(recovery))
        try Data().write(to: directory.appending(path: "catalog-5.json"))
        let filtered = try BundledFingerprintIndex.load(from: [manifest.directory], cache: cache)
        defer { try? filtered.input.close() }
        try require(filtered.catalogRevision == 4 && filtered.releases.count == 230 && filtered.releases[revoked] == nil)
        try reject(old)
        try require(try cache.current().revoked == [revoked])
        print("CASE rollback-revocation-and-interrupted-publication")

        // Repair the same signed revision while a local history write is
        // pending. The receipt is identical, the effective catalog is not.
        let fallback = try cache.current()
        try require(try !cache.isCurrent(recovery) && cache.isCurrent(fallback))
        let local = LocalIdentityStore(directory: directory.appending(path: "pending"), catalog: cache)
        try await CLIScanFolders.$configuredFolders.withValue([]) {
            let selection = MacCLISelection(folders: [], files: [])
            let pending = try await local.begin(.local)
            let context = try await local.prepare(pending, scope: selection.scope)
            let batch = try selection.snapshot().observations(installs: [], context: context, catalog: fallback)
            try cache.install(next)
            let repaired = try cache.current()
            try require(repaired.latest == fallback.latest && repaired.revision == 6 && fallback.revision == 4)
            try require(try !cache.isCurrent(fallback) && cache.isCurrent(repaired))
            do {
                try await local.commit(context, batch: batch, catalogView: fallback)
                throw Failure.unexpected(#line)
            } catch LocalIdentityStore.Failure.stale {
                await local.finish(pending)
            }
            try require(await local.history(for: .local).lastScan == .failed)
            let fresh = try await local.begin(.local)
            let retry = try await local.prepare(fresh, scope: selection.scope)
            let newBatch = try selection.snapshot().observations(installs: [], context: retry, catalog: repaired)
            try await local.commit(retry, batch: newBatch, catalogView: repaired)
            try require(await local.history(for: .local).lastScan == .complete)
        }
        print("CASE repaired-catalog-rejects-stale-history")
        let live = CLICatalogCache(directory: directory.appending(path: "workbench"), publicKey: cache.publicKey)
        try live.install(old)
        return CLICatalogUpdates(endpoint: CatalogFile.url, cache: live) { _ in next }
    }
}
