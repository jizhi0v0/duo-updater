import CryptoKit
import Foundation
import Testing
@testable import DuoUpdaterCore

private final class PublicFileStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "catalog.invalid", request.httpMethod == "GET",
              request.httpBody == nil, request.value(forHTTPHeaderField: "Cookie") == nil,
              request.value(forHTTPHeaderField: "Authorization") == nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let size = url.lastPathComponent == "oversize" ? CLICatalogEnvelope.limit + 1 : 2
        let status = url.lastPathComponent == "partial" ? 206 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Length": String(size)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct CLICatalogDeliveryTests {
    private actor Requests {
        var received: [URLRequest] = []
        func save(_ request: URLRequest) { received.append(request) }
    }

    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }
    private var catalog: URL { repo.appending(path: "App/LinuxCLI") }
    private var signedFile: URL { repo.appending(path: "scripts/acceptance/cli-observations/Fixtures/rehearsal-v5.json") }
    private let directory = DuoStateDirectory.testProcessScratchRoot.appending(path: UUID().uuidString)
    private let endpoint = URL(string: "https://catalog.invalid/public/complete.json")!

    @Test func staticFileTransport() async throws {
        func download(_ name: String) async throws -> Data {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [PublicFileStub.self]
            let request = try CLICatalogDistribution.request(endpoint.deletingLastPathComponent().appending(path: name))
            return try await CLICatalogDistribution.download(request, using: config)
        }
        #expect(try await download("complete.json") == Data("{}".utf8))
        await #expect(throws: Error.self) { try await download("oversize") }
        await #expect(throws: Error.self) { try await download("partial") }
    }

    @Test func rehearsalVerifiesTheFullPublicRelease() throws {
        let cache = CLICatalogCache(directory: directory, publicKey: CLICatalogDistribution.publicKey)
        let bundled = try BundledFingerprintIndex.load(from: [catalog], cache: cache)
        defer { try? bundled.input.close() }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        try cache.install(Data(contentsOf: signedFile))
        let current = try cache.current()
        #expect(current.records.count == 232 && current.revision == 5)
        let local = try #require(current.records.first { $0.platform == .macOS })
        #expect(local.product == .fx && local.architecture == "arm64" && local.version == "0.0.12")
        let index = try BundledFingerprintIndex.load(from: [catalog], cache: cache)
        defer { try? index.input.close() }
        let body = try #require(try index.input.readToEnd())
        #expect(index.releases == bundled.releases)
        #expect(index.catalogRevision == 5 && index.catalogDigest != BundledFingerprintIndex.digest)
        #expect(index.catalogDigest == SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())
        #expect(body.last == 10 && !String(decoding: body, as: UTF8.self).contains(local.sha256))
    }

    @Test func revocationsApplyToBundledFallbackAndOutstandingQueries() throws {
        let source = CLICatalogTests()
        let cache = source.cache
        let pinned = try BundledFingerprintIndex.load(from: [catalog], cache: cache)
        defer { try? pinned.input.close() }
        let digest = try #require(pinned.releases.keys.sorted().first)
        let request = LinuxObservationRequest()
        let peer = LinuxSSHIdentity(hostKey: "fixture", account: "test")
        let manifest = try LinuxCLIManifest(contentsOf: catalog.appending(path: "manifest.json"))
        let cli = try #require(manifest.builds.first).identity
        func wire(_ index: BundledFingerprintIndex) throws -> Data {
            let header: [String: Any] = ["schemaVersion": 4, "scanID": request.scanID,
                "platform": "linux", "source": "fingerprints", "command": "list", "unmatched": 0, "rowCount": 0,
                "catalogRevision": index.catalogRevision, "catalogDigest": index.catalogDigest,
                "coverage": ["state": "complete", "scope": "userBin", "reasons": [], "rootToken": source.b]]
            return try JSONSerialization.data(withJSONObject: header) + Data([10])
        }
        func decode(_ data: Data, using index: BundledFingerprintIndex) throws -> LinuxPackageSnapshot {
            try LinuxObservations.snapshot(data, request: request, index: index, cli: cli, peer: peer, capture: false)
        }
        let oldWire = try wire(pinned)
        #expect(try decode(oldWire, using: pinned).schema == 4)
        try cache.install(source.signed(5, revoked: [digest]))
        #expect(throws: RemoteLinuxError.self) { try decode(oldWire, using: pinned) }
        let current = try BundledFingerprintIndex.load(from: [catalog], cache: cache)
        defer { try? current.input.close() }
        #expect(try decode(wire(current), using: current).fingerprints?.indexRevision == 5)
        #expect(throws: RemoteLinuxError.self) { try decode(oldWire, using: current) }
        try Data().write(to: cache.directory.appending(path: "catalog-5.json"))
        let filtered = try BundledFingerprintIndex.load(from: [catalog], cache: cache)
        defer { try? filtered.input.close() }
        #expect(filtered.releases[digest] == nil && filtered.releases.count == pinned.releases.count - 1)
        #expect(filtered.catalogRevision == 4 && filtered.catalogDigest != pinned.catalogDigest)
        #expect(throws: RemoteLinuxError.self) { try decode(oldWire, using: filtered) }
        #expect(try decode(wire(filtered), using: filtered).schema == 4)
    }

    @Test @MainActor func noConnectionUntilOptInAndIdenticalPublicRequest() async throws {
        let requests = Requests()
        let data = try Data(contentsOf: signedFile)
        let start = Date(timeIntervalSince1970: 100_000)
        #expect(!CLICatalogUpdates.shared.available)
        #expect(CLICatalogUpdates.shared.refreshIfDue(enabled: true) == nil)
        for product in [CLIProduct.fx, .codex] {
            let home = directory.appending(path: product.id)
            let cache = CLICatalogCache(directory: home.appending(path: "public"), publicKey: CLICatalogDistribution.publicKey)
            let store = LocalIdentityStore(directory: home.appending(path: "history"), catalog: cache)
            let folder = home.appending(path: "bin")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "private-\(product.id)")
            try Data("#!/bin/sh\n# \(product.id)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
                try await store.associate(CLIFileSelection(file), with: product, scanner: FxScanner(home: home))
            }
            #expect(await store.history(for: .local).items.first?.association == product)
            let updater = CLICatalogUpdates(endpoint: endpoint, cache: cache) { request in
                await requests.save(request)
                return data
            }
            #expect(updater.refreshIfDue(enabled: false) == nil)
            let task = try #require(updater.refreshIfDue(enabled: true, now: start))
            await task.value
            #expect(try cache.current().revision == 5)
            #expect(updater.refreshIfDue(enabled: true, now: start.addingTimeInterval(3600)) == nil)
        }
        let received = await requests.received
        try #require(received.count == 2)
        #expect(received[0].allHTTPHeaderFields == received[1].allHTTPHeaderFields)
        for request in received {
            #expect(request.url == endpoint && request.httpMethod == "GET")
            #expect(request.httpBody == nil && request.httpBodyStream == nil && !request.httpShouldHandleCookies)
            #expect(Set((request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }) == ["accept", "user-agent", "accept-encoding"])
        }
        for url in ["http://catalog.invalid/a", "https://catalog.invalid/#user", "https://catalog.invalid/?cpu=one"] {
            #expect(throws: CLICatalogError.self) { try CLICatalogDistribution.request(URL(string: url)!) }
        }
    }

    @Test @MainActor func offlineAndDisablingDuringFetch() async throws {
        let source = CLICatalogTests()
        let cache = source.cache
        let newer = try source.signed(6)
        try cache.install(source.signed(5))
        let offline = CLICatalogUpdates(endpoint: endpoint, cache: cache) { _ in throw URLError(.notConnectedToInternet) }
        await offline.refreshIfDue(enabled: true)?.value
        #expect(try cache.current().revision == 5)
        let (suspended, sender) = AsyncStream.makeStream(of: Void.self)
        let (replies, channel) = AsyncStream.makeStream(of: Data.self)
        let pending = CLICatalogUpdates(endpoint: endpoint, cache: cache) { _ in
            sender.yield()
            for await body in replies { return body }
            return newer
        }
        let work = try #require(pending.refreshIfDue(enabled: true))
        for await _ in suspended { break }
        pending.refreshIfDue(enabled: false)
        channel.yield(newer)
        channel.finish()
        sender.finish()
        await work.value
        #expect(try cache.current().revision == 5)
    }
}
