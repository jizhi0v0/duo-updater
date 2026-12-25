import Foundation
import DuoUpdaterCore

// Replay a pinned response so this test keeps comparing the same two builds.
private final class StableFeed: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.absoluteString == "https://release.uniclipboard.app/v1/desktop/stable.json"
        else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
        let feed = """
        {"product":"desktop","channel":"stable","version":"2.7.0","buildNumber":"9","artifacts":[
        {"platform":"darwin-arm64","format":"app.tar.gz","updater":true,"size":60172797,
         "downloadUrl":"https://release.uniclipboard.app/artifacts/desktop/2.7.0/build.9/uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz",
         "sha256":"e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7",
         "signature":"NtPsF7twx5eEN5aoFcbqdmzpchyd9gttTeZKpIkSy6eYlzMyER7OJ8Uhh4tQ6fNZMhvpENLNC4G2Uz6Ae+qFAg=="}]}
        """
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(feed.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private enum Failure: Error { case isolation, original, offer, acceptedCorruption, replaced, rescan }

private func exercise(_ home: URL) async throws {
    let fm = FileManager.default
    guard let resources = Bundle.main.resourceURL else { throw Failure.isolation }
    let id = "app.uniclipboard.desktop"
    let old = resources.appending(path: "uniclipboard-2.7.0-build.7-darwin-arm64.app.tar.gz")
    let incoming = resources.appending(path: "uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz")
    let location = home.appending(path: "Applications")
    try fm.createDirectory(at: location, withIntermediateDirectories: false)
    let target = try await ArchiveExtractor.extractApp(from: old, workDir: location, expectedBundleID: id)
    guard target.resolvingSymlinksInPath().path.hasPrefix(location.resolvingSymlinksInPath().path + "/")
    else { throw Failure.isolation }
    let scanner = AppScanner(locations: [location])
    func verified(_ build: String) throws -> InstalledApp {
        try SignatureVerifier.verifyCodeSignature(appAt: target)
        guard let app = scanner.scan(bundlesAt: [target]).first, app.bundleID == id,
              app.shortVersion == "2.7.0", app.buildVersion == build, app.releaseChannel == .stable,
              try SignatureVerifier.teamIdentifier(at: target) == "8XG39X5CL8"
        else { throw Failure.rescan }
        return app
    }
    let original = try verified("7")
    let inode = try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as? NSNumber
    guard let inode else { throw Failure.original }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StableFeed.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let source = VendorProbeSource(session: session)
    guard let remote = try await source.latestVersion(for: original), remote.version == "9",
          remote.downloadURL?.lastPathComponent == incoming.lastPathComponent,
          case .updateAvailable(let latest) = UpdateChecker.evaluate(installed: original, remote: remote)
    else { throw Failure.offer }
    let result = UpdateResult(app: original, remote: remote, status: .updateAvailable(latest: latest))
    let installer = VendorInstaller()
    for corrupt in [true, false] {
        let work = home.appending(path: UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        let archive = work.appending(path: incoming.lastPathComponent)
        try fm.copyItem(at: incoming, to: archive)
        if corrupt {
            let writer = try FileHandle(forWritingTo: archive)
            try writer.write(contentsOf: Data([0])) // replace the gzip magic, retaining the length
            try writer.close()
        }
        let download = DownloadedUpdate(archiveURL: archive, bytesDownloaded: 60172797, workDir: work)
        do {
            try await installer.apply(result, download: download, digestOnlyAllowed: false, onStage: { _ in })
            if corrupt { throw Failure.acceptedCorruption }
        } catch VendorInstaller.InstallError.checksumMismatch where corrupt {
            _ = try verified("7")
            guard try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as? NSNumber == inode
            else { throw Failure.replaced }
            print("CASE unic-corrupt-archive-preserves-original")
        }
    }
    let updated = try verified("9")
    guard let current = try await source.latestVersion(for: updated), current.version == "9",
          UpdateChecker.evaluate(installed: updated, remote: current) == .upToDate else { throw Failure.rescan }
    print("CASE unic-signed-replacement")
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
do {
    guard setenv("CFFIXED_USER_HOME", root.path, 1) == 0,
          URL.applicationSupportDirectory.resolvingSymlinksInPath().path ==
            root.resolvingSymlinksInPath().appending(path: "Library/Application Support").path
    else { throw Failure.isolation }
    try await exercise(root)
} catch {
    try FileManager.default.removeItem(at: root)
    throw error
}
try FileManager.default.removeItem(at: root)
