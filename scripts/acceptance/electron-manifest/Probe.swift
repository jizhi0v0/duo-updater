import DuoUpdaterCore
import Foundation

enum Failure: Error {
    case state, missingVersion, stable, nightly, flow, unexpectedInstaller
}

// The actual Electron source requests its manifest with a random cache key.
// Route by directory and file, so a switch to a sibling feed also fails.
final class Feed: URLProtocol, @unchecked Sendable {
    static let fixtures = [
        "/stable/latest-mac.yml": """
            version: 0.14.1
            files:
              - "url": Capy-0.14.1-x64.zip
                "sha512": X64==
                "size": 181787909
              - "url": Capy-0.14.1-arm64.zip
                "sha512": ARM==
                "size": 174915290
              - "url": Capy-0.14.1-arm64.dmg
                "sha512": DMG==
                "size": 176246074
            path: Capy-0.14.1-x64.zip
            sha512: X64==
            """,
        "/nightly/latest-mac.yml": """
            version: 0.12.1-nightly.20261214.435
            files:
              - url: Capy Nightly-0.12.1-nightly.20261214.435-arm64.zip
                sha512: NIGHTLY==
                size: 173329071
            """,
        "/missing/latest-mac.yml": """
            version: 1.2.3
            files:
              - url: App-x64.zip
                sha512: X64==
              - 'url': App-arm64.zip
                'size': 9
              - "url": Another-x64.zip
                "sha512": OTHER==
            path: App-x64.zip
            sha512: X64==
            """,
        "/flow/latest-mac.yml": """
            version: 1.2.3
            files:
              - url: App-x64.zip
                sha512: X64==
              - {url: App-arm64.zip,
                 sha512: ARM==, size: 42}
            path: App-x64.zip
            sha512: X64==
            """,
        "/intel/latest-mac.yml": """
            version: 1.2.3
            metadata:
              "files": [
                {url: Nested-arm64.zip, sha512: NESTED==}
              ]
              examples:
                - "url": Example-arm64.zip
                  "sha512": EXAMPLE==
            files:
              - "url": App-x64.zip
                "sha512": X64==
            path: App-x64.zip
            sha512: X64==
            """
    ]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "feed.invalid", let body = Self.fixtures[url.path],
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func resolve(_ directory: String, bundle: String) async throws -> RemoteVersion {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Feed.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let app = InstalledApp(
        name: "Fixture", bundleID: bundle, shortVersion: "0.1", buildVersion: "1",
        path: URL(fileURLWithPath: "/__fixture__/Capy.app"),
        isMASApp: false, sparkleFeedURL: nil,
        electronUpdate: ElectronUpdateConfig(
            provider: "generic", url: "https://feed.invalid/\(directory)/",
            owner: nil, repo: nil, channel: "latest"))
    guard let remote = try await ElectronManifestSource(session: session).latestVersion(for: app)
    else { throw Failure.missingVersion }
    return remote
}

func checkDetectionOnly(_ directory: String) async throws {
    let remote = try await resolve(directory, bundle: "test.\(directory)")
    guard remote.shortVersion == "1.2.3", remote.downloadURL == nil, remote.expectedSHA512 == nil,
          remote.downloadSize == nil, remote.vendorInstallerKind == nil else {
        throw Failure.unexpectedInstaller
    }
}

func checkFeeds() async throws {
    let stable = try await resolve("stable", bundle: "ai.capy.desktop")
    guard stable.shortVersion == "0.14.1",
          stable.downloadURL?.absoluteString == "https://feed.invalid/stable/Capy-0.14.1-arm64.zip",
          stable.expectedSHA512 == "ARM==", stable.downloadSize == 174_915_290,
          stable.vendorInstallerKind == .zip else { throw Failure.stable }
    print("CASE quoted-stable-archive")

    let nightly = try await resolve("nightly", bundle: "ai.capy.desktop.nightly")
    guard nightly.shortVersion == "0.12.1-nightly.20261214.435",
          nightly.downloadURL?.absoluteString == "https://feed.invalid/nightly/Capy%20Nightly-0.12.1-nightly.20261214.435-arm64.zip",
          nightly.expectedSHA512 == "NIGHTLY==", nightly.downloadSize == 173_329_071,
          nightly.vendorInstallerKind == .zip else { throw Failure.nightly }
    print("CASE plain-nightly-archive")

    let flow = try await resolve("flow", bundle: "test.flow")
    guard flow.shortVersion == "1.2.3",
          flow.downloadURL?.absoluteString == "https://feed.invalid/flow/App-arm64.zip",
          flow.expectedSHA512 == "ARM==", flow.downloadSize == 42,
          flow.vendorInstallerKind == .zip else { throw Failure.flow }
    print("CASE multiline-flow-archive")

    try await checkDetectionOnly("missing")
    print("CASE missing-file-checksum")
    try await checkDetectionOnly("intel")
    print("CASE intel-only-refusal")
}

let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
do {
    guard setenv("DUO_STATE_DIR", state.path, 1) == 0 else { throw Failure.state }
    try await checkFeeds()
} catch {
    try FileManager.default.removeItem(at: state)
    print("Probe failed: \(error)")
    exit(1)
}
try FileManager.default.removeItem(at: state)
