import DuoUpdaterCore
import Foundation

/// Published versions, archive names and feed keys from the package audits.
/// The fixture owns the inputs independently of the runtime registries.
private enum Samples {
    typealias Release = (id: String, repo: String, old: String, version: String,
                         tag: String, file: String, decoy: String)
    static let releases: [Release] = [
        ("com.cleanzo.app", "echoVic/cleanzo", "0.1.0", "0.7.1", "v0.7.1", "cleanzo-0.7.1-arm64.dmg",
         "cleanzo-0.7.1-amd64.dmg"),
        ("com.echovic.curlgo", "echoVic/curlgo", "0.1.0", "0.2.2", "v0.2.2", "curlgo-0.2.2-arm64.dmg",
         "curlgo-0.2.2-darwin-arm64.tar.gz"),
    ]

    typealias Notes = (id: String, repo: String, tag: String, version: String, previousTag: String, old: String)
    static let histories: [Notes] = [
        ("app.amlun.sweep", "amlun/sweep", "v0.12.0", "0.12.0", "v0.11.0", "0.11.0"),
        ("app.perch.mac", "asafofer/perch", "v0.5.6", "0.5.6", "v0.5.5", "0.5.5"),
        ("app.voxcarrel.VoxCarrel", "gemglobalventures/voxcarrel", "v1.3.0", "1.3.0", "v1.2.2", "1.2.2"),
        ("com.cleanzo.app", "echoVic/cleanzo", "v0.7.1", "0.7.1", "v0.7.0", "0.7.0"),
        ("com.crissun.seven", "crismakes/Seven", "v0.24.1", "0.24.1", "v0.24.0", "0.24.0"),
        ("com.echovic.curlgo", "echoVic/curlgo", "v0.2.2", "0.2.2", "v0.2.1", "0.2.1"),
        ("com.spotask.app", "shiquda/SpotAsk", "v0.3.4", "0.3.4", "v0.3.3", "0.3.3"),
        ("dev.cresoedit.app", "cresohq/cresoedit", "v4.6.0", "4.6.0", "v4.5.0", "4.5.0"),
        ("dev.fedemas.keyameleon", "mastro993/keyameleon", "v0.10.0", "0.10.0", "v0.9.0", "0.9.0"),
        ("io.github.amlun.agentlens", "amlun/agentlens", "v0.3.1", "0.3.1", "v0.3.0", "0.3.0"),
    ]

    typealias Feed = (id: String, group: String?, url: String, key: String, signed: Bool)
    static let feeds: [Feed] = [
        ("app.perch.mac", nil, "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml",
         "ye80gO0XS2JbmC75mZkMY9SD3XLmc1FFvyZH15In7zw=", false),
        ("app.voxcarrel.VoxCarrel", nil,
         "https://github.com/gemglobalventures/voxcarrel/releases/download/updates/appcast.xml",
         "nrVwsgdoCteGX5TS35dIxB4r0vb9dWhskxOyXHDxfJ0=", false),
        ("com.crissun.seven", nil, "https://raw.githubusercontent.com/crismakes/Seven/main/appcast-arm64.xml",
         "ml/8QUAGsrwBHSbal4SqbCcO0YV5rqCBoQz5UYhqdnc=", false),
        ("com.spotask.app", nil, "https://github.com/shiquda/SpotAsk/releases/latest/download/appcast-arm64.xml",
         "EEIVlJPYB2JO+wK51tEVK/gf2AMo1HwpbTRHCHDOQu0=", false),
        ("dev.cresoedit.app", nil, "https://raw.githubusercontent.com/cresohq/cresoedit/sparkle-feed/appcast.xml",
         "tafDv9QFKhQERXg78Bw85WEDNAV5C9xxyiMpxyr1egc=", true),
        ("dev.fedemas.keyameleon", nil, "https://mastro993.github.io/keyameleon/appcast.xml",
         "YOWO1W+fEsKd5tzdFcWuBddWpoZMqS2qiwxidhllM4M=", false),
    ]

    static let moves: [(id: String, retired: String, live: String)] = [
        ("com.crissun.seven", "https://raw.githubusercontent.com/crismakes/Seven/main/appcast.xml",
         "https://raw.githubusercontent.com/crismakes/Seven/main/appcast-arm64.xml"),
        ("dev.fedemas.keyameleon", "https://github.com/mastro993/Keyameleon/releases/latest/download/appcast.xml",
         "https://mastro993.github.io/keyameleon/appcast.xml"),
    ]

    typealias Manifest = (id: String, feed: String, key: String, url: String, version: String)
    static let manifests: [Manifest] = [
        ("app.amlun.sweep", "https://github.com/amlun/sweep/releases/latest/download/update-darwin-arm64.json",
         "p2tsWl/S8nMBLCxJgr6P9k3i+vPSiWXJW2EVlk6Tix0=",
         "https://github.com/amlun/sweep/releases/download/v0.12.0/sweep-0.12.0-darwin-arm64.tar.gz", "0.12.0"),
        ("com.cleanzo.app",
         "https://github.com/echoVic/cleanzo/releases/latest/download/update-darwin-arm64.json",
         "0ZE+ktIAa8WWCN9qm3Gyg+4q1He4iPKclVBRfi7lEQc=",
         "https://github.com/echoVic/cleanzo/releases/download/v0.7.1/cleanzo-0.7.1-darwin-arm64.tar.gz", "0.7.1"),
        ("com.echovic.curlgo",
         "https://github.com/echoVic/curlgo/releases/latest/download/update-darwin-arm64.json",
         "RUncuebhnh9E4Fh2vIkgTMlh0kkGRSYUJax6TqV3xcQ=",
         "https://github.com/echoVic/curlgo/releases/download/v0.2.2/curlgo-0.2.2-darwin-arm64.tar.gz", "0.2.2"),
        ("io.github.amlun.agentlens",
         "https://github.com/amlun/agentlens/releases/latest/download/update-darwin-arm64.json",
         "81m5DVXbIBJq28jbhXewfpgoPdujP/usCaIIz73Ab9Y=",
         "https://github.com/amlun/agentlens/releases/download/v0.3.1/agentlens-0.3.1-darwin-arm64.tar.gz",
         "0.3.1"),
    ]
}

private final class AwesomeMacResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private static func answer(_ url: String) -> String? {
        if url == "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml" {
            return """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel><item>
                <sparkle:version>1123</sparkle:version>
                <sparkle:shortVersionString>0.5.6</sparkle:shortVersionString>
                <enclosure url="https://github.com/asafofer/perch-releases/releases/download/v0.5.6/Perch-0.5.6.zip"
                    sparkle:edSignature="fixture" type="application/octet-stream" length="3641773" />
              </item></channel>
            </rss>
            """
        }
        for r in Samples.releases where url == "https://api.github.com/repos/\(r.repo)/releases/latest" {
            let path = "https://github.com/\(r.repo)/releases/download/\(r.tag)/"
            func asset(_ name: String, _ digit: String) -> String {
                let digest = String(repeating: digit, count: 64)
                return #"""
                {"name":"\#(name)","browser_download_url":"\#(path)\#(name)","digest":"sha256:\#(digest)"}
                """#
            }
            return #"""
            {"tag_name":"\#(r.tag)","draft":false,"prerelease":false,
             "body":"## New\n- Switch windows.\n\n## Fixed\n- Restore selection.",
             "assets":[\#(asset(r.decoy, "a")),\#(asset(r.file, "b")),\#(asset(r.file + ".sha256", "c"))]}
            """#
        }
        for n in Samples.histories where url == "https://api.github.com/repos/\(n.repo)/releases?per_page=40" {
            return #"""
            [
              {"tag_name":"\#(n.tag)-rc.1","draft":false,"prerelease":false,"body":"- Early build"},
              {"tag_name":"\#(n.tag)","draft":false,"prerelease":false,"published_at":"2026-12-28T02:00:00Z","body":"## New\n- Switch windows.\n\n## Fixed\n- Restore selection."},
              {"tag_name":"\#(n.previousTag)","draft":false,"prerelease":false,"published_at":"2026-12-24T02:00:00Z","body":"- Remember positioning."}
            ]
            """#
        }
        for m in Samples.manifests where m.feed == url {
            return #"""
            {"version":"\#(m.version)","url":"\#(m.url)","size":5029,"signature":"fixture"}
            """#
        }
        return nil
    }

    override func startLoading() {
        guard let url = request.url, let body = Self.answer(url.absoluteString),
              let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

public enum AwesomeMacProbe {
    private enum Failure: Error { case mismatch(String) }

    private static func copy(_ id: String, _ version: String, store: Bool = false,
                             channel: ReleaseChannel = .stable, config: MyGoUpdateConfig? = nil) -> InstalledApp {
        InstalledApp(name: id, bundleID: id, shortVersion: version, buildVersion: version,
                     path: URL(fileURLWithPath: "/Applications/Fixture.app"), isMASApp: store,
                     sparkleFeedURL: nil, myGoUpdate: config,
                     releaseChannel: channel, channelIsAuthoritative: true)
    }

    private static func settings() -> Settings {
        Settings(
            updateSettings: UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning,
                                           allowsDigestOnlyInstalls: false),
            ignoredKeys: [], skippedVersions: [:], customScanPaths: [], maxConcurrency: 1,
            testFlightDetection: .off, keepBackups: true, githubToken: nil, alcove: nil)
    }

    private static func checkReleases(_ session: URLSession) async throws {
        let github = GitHubReleasesSource(token: "fixture", session: session)
        let settings = settings()
        // Keep the two competing sources in their production order. Only the
        // transport is local, and both feeds offer an update for the same ID.
        let sources: [any UpdateSource] = SourceStack.make(githubToken: nil).compactMap {
            switch $0 {
            case is MyGoUpdateSource: return MyGoUpdateSource(session: session)
            case is GitHubReleasesSource: return github
            default: return nil
            }
        }
        let checker = UpdateChecker(sources: sources)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        let live = InstallVerify.liveRecipeIDs()
        for r in Samples.releases {
            let app = copy(r.id, r.old)
            let early = await checker.check(app)
            guard early.hasUpdate, let offer = early.remote, offer.sourceName == "GitHub",
                  offer.shortVersion == r.version,
                  offer.downloadURL?.absoluteString == "https://github.com/\(r.repo)/releases/download/\(r.tag)/\(r.file)",
                  offer.vendorInstallerKind == (r.file.hasSuffix(".dmg") ? .dmg : .zip),
                  offer.installTrust == .developerID, offer.expectedSHA256 == String(repeating: "b", count: 64),
                  live.contains("github:\(r.repo):stable"),
                  case .updateAvailable = UpdateChecker.evaluate(installed: app, remote: offer),
                  UpdateChecker.evaluate(installed: copy(r.id, r.version), remote: offer) == .upToDate,
                  let note = offer.structuredChangelog?.entries.first, note.version == r.version,
                  note.content == [.heading("New"), .note("Switch windows."), .heading("Fixed"), .note("Restore selection.")]
            else { throw Failure.mismatch("release, notes or installer for \(r.id)") }
            let row = UpdateResult(app: app, remote: offer, status: .updateAvailable(latest: r.version))
            guard case .install(.vendor) = Install.classify(row, settings: settings, environment: env) else {
                throw Failure.mismatch("not installable for \(r.id)")
            }
            guard let linked = MyGoFeedCatalog.entries.first(where: { $0.bundleID == r.id }),
                  let manifest = Samples.manifests.first(where: { $0.id == r.id }),
                  let history = Samples.histories.first(where: { $0.id == r.id }) else {
                throw Failure.mismatch("no MyGo sample for \(r.id)")
            }
            let newer = await checker.check(copy(r.id, history.old, config: linked.config))
            guard newer.hasUpdate, let preferred = newer.remote, preferred.sourceName == "MyGo",
                  preferred.shortVersion == manifest.version, preferred.downloadURL?.absoluteString == manifest.url,
                  preferred.vendorInstallerKind == .tarGz, preferred.myGoSignature?.publicKey == manifest.key else {
                throw Failure.mismatch("GitHub displaced the linked manifest for \(r.id)")
            }
        }
        print("CASE awesome-mac-direct-upgrade")
        for r in Samples.releases {
            guard try await github.latestVersion(for: copy(r.id, r.old, store: true)) == nil,
                  try await github.latestVersion(for: copy(r.id, r.old, channel: .beta)) == nil else {
                throw Failure.mismatch("crossed a store receipt or channel for \(r.id)")
            }
        }
        print("CASE awesome-mac-direct-ownership")
    }

    private static func checkHistories(_ session: URLSession) async throws {
        for n in Samples.histories {
            let row = UpdateResult(app: copy(n.id, n.version), remote: nil, status: .unknown)
            let store = UpdateResult(app: copy(n.id, n.old, store: true), remote: nil, status: .unknown)
            guard ChangelogRecipeSelection.recipe(for: store) == nil,
                  let recipe = ChangelogRecipeSelection.recipe(for: row),
                  let history = await ChangelogService.loadUncached(recipe, version: n.version, feedPage: nil, session: session),
                  history.entries.map(\.version) == [n.version, n.old],
                  history.entries.first?.content ==
                    [.heading("New"), .note("Switch windows."), .heading("Fixed"), .note("Restore selection.")]
            else { throw Failure.mismatch("stable release history for \(n.id)") }
        }
        print("CASE awesome-mac-stable-history")
    }

    private static func checkFeeds(_ session: URLSession) async throws {
        let targets = InstallVerify.auditedTargets(only: Samples.feeds.map(\.id))
        guard targets.count == Samples.feeds.count else { throw Failure.mismatch("Sparkle inventory") }
        for f in Samples.feeds {
            let id = "sparkle:\(f.id):stable" + (f.group.map { ":" + $0 } ?? "")
            guard let entry = AuditedUpdateFeeds.entries.first(where: { $0.recipeID == id }),
                  let target = targets.first(where: { $0.recipeID == id }),
                  entry.app.sparkleFeedURL?.absoluteString == f.url,
                  entry.app.sparkleEdPublicKey == f.key, entry.app.releaseChannel == .stable,
                  entry.app.sparkleChannelNames.isEmpty, entry.usesRecordedSparkleKey,
                  entry.signedFeedPublicKey == (f.signed ? f.key : nil),
                  target.recordedSparkleKey == f.key, target.ownsResolutionFinding else {
                throw Failure.mismatch("public feed or key for \(id)")
            }
        }
        print("CASE awesome-mac-sparkle-inventory")
        for move in Samples.moves {
            guard let old = URL(string: move.retired),
                  SparkleFeedCatalog.replacement(forBundleID: move.id, declaredFeed: old)?.absoluteString == move.live,
                  SparkleFeedCatalog.replacement(forBundleID: move.id, declaredFeed: URL(string: move.live)) == nil,
                  SparkleFeedCatalog.replacement(forBundleID: move.id, declaredFeed: old.appendingPathComponent("beta")) == nil,
                  SparkleFeedCatalog.replacement(forBundleID: move.id + ".development", declaredFeed: old) == nil else {
                throw Failure.mismatch("retired stable feed or independent channel for \(move.id)")
            }
        }
        print("CASE awesome-mac-retired-feed")
        let id = "com.spotask.app"
        let arm = "https://github.com/shiquda/SpotAsk/releases/latest/download/appcast-arm64.xml"
        let intel = "https://github.com/shiquda/SpotAsk/releases/latest/download/appcast-x86_64.xml"
        guard SparkleFeedCatalog.feed(forBundleID: id, installedVersion: "0.2.3")?.absoluteString == arm,
              SparkleFeedCatalog.replacement(forBundleID: id, declaredFeed: URL(string: intel)) == nil,
              SparkleFeedCatalog.feed(forBundleID: "com.spotask.app.beta") == nil else {
            throw Failure.mismatch("pre-Sparkle fallback or explicit feed for \(id)")
        }
        try await checkPerch(session)
        print("CASE awesome-mac-missing-feed")
    }

    private static func checkPerch(_ session: URLSession) async throws {
        let id = "app.perch.mac"
        let feed = "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml"
        let source = SparkleAppcastSource(session: session)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        for (version, build, hasKey, signed) in [
            ("0.1.0", "1", false, false), ("0.3.0", "294", false, false),
            ("0.3.16", "557", true, false), ("0.4.0", "618", true, true),
        ] {
            let address = hasKey ? URL(string: feed) : SparkleFeedCatalog.feed(forBundleID: id, installedVersion: version)
            let app = InstalledApp(
                name: "Perch", bundleID: id, shortVersion: version, buildVersion: build,
                path: URL(fileURLWithPath: "/Applications/Perch.app"), isMASApp: false, sparkleFeedURL: address,
                sparkleEdPublicKey: hasKey ? "ye80gO0XS2JbmC75mZkMY9SD3XLmc1FFvyZH15In7zw=" : nil)
            guard address?.absoluteString == feed, let offer = try await source.latestVersion(for: app),
                  offer.shortVersion == "0.5.6", offer.version == "1123", offer.edSignature == "fixture",
                  offer.downloadURL?.lastPathComponent == "Perch-0.5.6.zip" else {
                throw Failure.mismatch("Perch detection at \(version)")
            }
            var row = UpdateResult(app: app, remote: offer, status: UpdateChecker.evaluate(installed: app, remote: offer))
            row.installedLacksTeamIdentifier = !signed
            guard row.hasUpdate else { throw Failure.mismatch("Perch upgrade at \(version)") }
            switch (signed, Install.classify(row, settings: settings(), environment: env)) {
            case (true, .install(.sparkle)): break
            case (false, .refuse(let reason, nil)) where reason.contains("0.4.0"): break
            default: throw Failure.mismatch("Perch signing transition at \(version)")
            }
        }
    }

    private static func checkManifests(_ session: URLSession) async throws {
        let source = MyGoUpdateSource(session: session)
        for m in Samples.manifests {
            guard let entry = MyGoFeedCatalog.entries.first(where: { $0.bundleID == m.id }),
                  entry.feed == m.feed, entry.publicKey == m.key,
                  let offer = try await source.latestVersion(for: copy(m.id, "0", config: entry.config)),
                  offer.downloadURL?.absoluteString == m.url, offer.shortVersion == m.version,
                  offer.vendorInstallerKind == .tarGz, offer.myGoSignature?.publicKey == m.key,
                  offer.myGoSignature?.signature == "fixture",
                  try await source.latestVersion(for: copy(m.id, "0")) == nil
            else { throw Failure.mismatch("manifest, binary key or missing configuration for \(m.id)") }
        }
        print("CASE awesome-mac-mygo-inventory")
    }

    public static func run() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AwesomeMacResponse.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        try await checkReleases(session)
        try await checkHistories(session)
        try await checkFeeds(session)
        try await checkManifests(session)
    }
}
