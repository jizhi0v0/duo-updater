import Foundation
import Testing

@testable import DuoUpdaterCore

@Suite struct MediaReleaseTests {
    @Test(arguments: [
        ("com.aimessoft.nipaplay", "1.11.13", "v2.0.0-alpha.8",
         "NipaPlay_1.11.13_macOS_Universal.dmg",
         ["NipaPlay_1.11.13_macOS_Universal.pkg", "NipaPlay_1.11.13_macOS_Intel.dmg",
          "NipaPlay_2.0.0-alpha.8_macOS_Universal.dmg"]),
        ("com.xbyboxplayer.app", "6.0.4", "v3.24.41217", "boxplayer-6.0.4-mac-universal.dmg",
         ["boxplayer-6.0.4-mac-x64.dmg", "boxplayer-6.0.4-mac-arm64.app.tar.gz"]),
        ("me.hyliu.fluentreader", "1.3.2", "v1.3.2-beta", "Fluent.Reader.1.3.2.dmg",
         ["Fluent.Reader.Unpacked.1.3.2.x64.zip", "Fluent.Reader.1.3.2-beta.dmg"]),
    ])
    func selectsThePublicMacImage(
        _ sample: (id: String, version: String, rejected: String, image: String, others: [String])
    ) throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == sample.id })
        let pattern = try #require(rule.installAssetPattern)
        #expect(VendorProbeRecipe.extractVersion(
            from: "v" + sample.version, pattern: rule.versionPattern) == sample.version)
        #expect(VendorProbeRecipe.extractVersion(from: sample.rejected, pattern: rule.versionPattern) == nil)
        let assets = (sample.others + [sample.image]).map {
            (name: $0, url: URL(string: "https://example.org/\($0)")!, size: Int64?.none)
        }
        let selected = GitHubReleaseRule.installableAsset(
            from: assets, matching: pattern, preferring: .arm64, allowingIntelTranslation: false)
        #expect(selected?.url.lastPathComponent == sample.image)
    }

    private final class BoxPlayerFeed: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let url = request.url!
            func release(_ version: String, fileVersion: String) -> String {
                let name = "boxplayer-\(fileVersion)-mac-arm64.dmg"
                let asset = "https://github.com/gaozhangmin/boxplayer/releases/download/v\(version)/\(name)"
                return """
                {"tag_name":"v\(version)","prerelease":false,"draft":false,
                 "assets":[{"name":"\(name)","browser_download_url":"\(asset)"}]}
                """
            }
            let stale = release("6.0.5", fileVersion: "5.0.44")
            let valid = release("6.0.4", fileVersion: "6.0.4")
            let body = url.lastPathComponent == "latest" ? stale : "[\(stale),\(valid)]"
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func boxPlayerRejectsAnOldElectronImageUnderATauriTag() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoxPlayerFeed.self]
        let source = GitHubReleasesSource(
            rules: com_xbyboxplayer_app.set.githubRules, token: "fixture",
            session: URLSession(configuration: configuration))
        let app = InstalledApp(
            name: "BoxPlayer", bundleID: com_xbyboxplayer_app.bundleID, shortVersion: "6.0.3", buildVersion: "6.0.3",
            path: URL(fileURLWithPath: "/Applications/BoxPlayer.app"), isMASApp: false, sparkleFeedURL: nil)
        let remote = try #require(try await source.latestVersion(for: app))
        #expect(remote.shortVersion == "6.0.4")
        #expect(remote.requiresExactPackageVersion)
        #expect(remote.downloadURL?.lastPathComponent == "boxplayer-6.0.4-mac-arm64.dmg")
    }

    private final class NipaPlayFeed: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        static var feed: String {
            let releases = ["2.0.0-alpha.7", "1.11.13", "2.0.0-alpha.9", "2.0.0-alpha.8"].map { version in
                let assetVersion = version == "2.0.0-alpha.9" ? "2.0.0-alpha.7" : version
                let name = "NipaPlay_\(assetVersion)_macOS_Universal.dmg"
                let download = "https://github.com/AimesSoft/NipaPlay-Reload/releases/download/v\(version)/\(name)"
                return """
                {"tag_name":"v\(version)","draft":false,"prerelease":\(version.contains("-alpha.")),
                 "body":"- Fix playback","assets":[{"name":"\(name)","browser_download_url":"\(download)"}]}
                """
            }
            return "[" + releases.joined(separator: ",") + "]"
        }

        override func startLoading() {
            let url = request.url!
            #expect(url.path == "/repos/AimesSoft/NipaPlay-Reload/releases")
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.feed.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func nipaplayNextChecksTheSignedNumericVersionAndShowsAlphaNotes() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("NipaPlay-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: path) }
        func app(_ version: String) -> InstalledApp {
            let id = com_aimessoft_nipaplay.bundleID
            let channel = ReleaseChannel.detect(name: "NipaPlay", bundleID: id, keystoneChannel: nil, version: version)
            return InstalledApp(
                name: "NipaPlay", bundleID: id, shortVersion: version, buildVersion: version,
                path: path, isMASApp: false,
                sparkleFeedURL: nil, releaseChannel: channel)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NipaPlayFeed.self]
        let source = GitHubReleasesSource(
            rules: com_aimessoft_nipaplay.set.githubRules, token: "fixture",
            session: URLSession(configuration: configuration))
        #expect(app("1.11.12").releaseChannel == .stable)
        let store = RemoteVersion(
            shortVersion: "1.11.13", version: nil, downloadURL: URL(string: "https://apps.apple.com/cn/app/id6751284970"),
            sourceName: "App Store")
        #expect(OneClickGateRegistry.withholding(app("1.11.12"), offering: store) != nil)
        func tap(_ owner: String) -> RemoteVersion {
            RemoteVersion(
                shortVersion: "1.11.13", version: nil, downloadURL: nil, sourceName: "Homebrew",
                sourceIdentifier: "\(owner)/nipaplay-reload/nipaplay-reload")
        }
        #expect(OneClickGateRegistry.withholding(app("1.11.12"), offering: tap("aimessoft")) == nil)
        #expect(OneClickGateRegistry.withholding(app("1.11.12"), offering: tap("other")) != nil)
        let previous = app("2.0.0.7")
        #expect(OneClickGateRegistry.withholding(previous, offering: tap("aimessoft")) != nil)
        let cachedCask = UpdateResult(
            app: app("1.11.12"), remote: tap("aimessoft"), status: .updateAvailable(latest: "1.11.13"))
        let nextRow = cachedCask.carriedForward(
            onto: previous, remote: cachedCask.remote, status: .upToDate, proven: nil)
        #expect(nextRow.remote == nil)
        #expect(nextRow.status == .unknown)
        #expect(previous.releaseChannel == .alpha)
        let remote = try #require(try await source.latestVersion(for: previous))
        #expect(remote.shortVersion == "2.0.0.8")
        #expect(remote.version == "2.0.0.8")
        #expect(remote.marketingMatchesBundle)
        #expect(remote.publisherVersion == "2.0.0-alpha.8")
        #expect(remote.requiresExactPackageVersion)
        #expect(OneClickGateRegistry.withholding(previous, offering: remote) == nil)
        #expect(OneClickGateRegistry.withholding(app("1.11.13"), offering: remote) != nil)
        let stable = RemoteVersion(
            shortVersion: "1.11.13", version: nil,
            downloadURL: URL(string: "https://example.org/NipaPlay_1.11.13_macOS_Universal.dmg"),
            sourceName: "GitHub")
        #expect(OneClickGateRegistry.withholding(app("1.11.12"), offering: stable) == nil)
        #expect(OneClickGateRegistry.withholding(previous, offering: stable) != nil)
        let receipt = path.appendingPathComponent("Contents/_MASReceipt/receipt")
        try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist = path.appendingPathComponent("Contents/Info.plist")
        let classic = app("1.11.12")
        func replaceCopy(_ bundleID: String, version: String) throws {
            try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version],
                format: .xml, options: 0).write(to: plist)
        }
        try replaceCopy(com_aimessoft_nipaplay.bundleID, version: "1.11.12")
        for offer in [tap("aimessoft"), stable] {
            #expect(OneClickGateRegistry.mutablePathRefusal(for: classic, offering: offer) == nil)
        }
        try replaceCopy(com_aimessoft_nipaplay.originalID, version: "0.0.1")
        #expect(OneClickGateRegistry.mutablePathRefusal(for: classic, offering: tap("aimessoft")) != nil)
        try replaceCopy(com_aimessoft_nipaplay.originalID, version: "1.11.12")
        #expect(OneClickGateRegistry.mutablePathRefusal(for: classic, offering: tap("aimessoft")) != nil)
        try replaceCopy(com_aimessoft_nipaplay.bundleID, version: "1.11.12")
        try Data([1]).write(to: receipt)
        for offer in [tap("aimessoft"), stable] {
            #expect(OneClickGateRegistry.mutablePathRefusal(for: classic, offering: offer) != nil)
        }
        #expect(OneClickGateRegistry.withholding(previous, offering: remote) != nil)
        #expect(OneClickGateRegistry.withholding(classic, offering: store) == nil)
        try FileManager.default.removeItem(at: receipt)
        #expect(OneClickGateRegistry.mutablePathRefusal(for: classic, offering: store) != nil)
        let row = UpdateResult(app: previous, remote: remote, status: .updateAvailable(latest: "2.0.0.8"))
        let replaced = UpdateResult(app: app("1.11.13"), remote: stable, status: .upToDate)
        #expect(PreInstallGate.decision(offered: row, confirmed: replaced) == .alreadyCurrent)
        let regressed = UpdateResult(
            app: previous, remote: RemoteVersion(
                shortVersion: "2.0.0.7", version: "2.0.0.7", downloadURL: nil, sourceName: "GitHub"),
            status: .upToDate)
        #expect(PreInstallGate.decision(offered: row, confirmed: regressed) == .answerRegressed)
        #expect(ChangelogRecipeSelection.targetVersion(for: row) == "2.0.0-alpha.8")
        let unchecked = UpdateResult(app: previous, remote: nil, status: .unknown)
        #expect(ChangelogRecipeSelection.targetVersion(for: unchecked) == "2.0.0-alpha.7")
        let recipe = try #require(ChangelogRecipeSelection.recipe(for: row))
        let log = try #require(ChangelogService.parse(recipe, body: NipaPlayFeed.feed))
        #expect(log.entries.map(\.version) == ["2.0.0-alpha.8", "2.0.0-alpha.7"])
        #expect(remote.structuredChangelog?.entries.first?.version == remote.publisherVersion)
        #expect(remote.downloadURL?.lastPathComponent == "NipaPlay_2.0.0-alpha.8_macOS_Universal.dmg")
        #expect(UpdateChecker.evaluate(installed: previous, remote: remote) == .updateAvailable(latest: "2.0.0.8"))
        #expect(UpdateChecker.evaluate(installed: app("2.0.0.8"), remote: remote) == .upToDate)
    }

    @Test func boxPlayerAcceptsNativeDMGsWithoutAUniversalBuild() throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "com.xbyboxplayer.app" })
        let pattern = try #require(rule.installAssetPattern)
        let assets = ["boxplayer-6.0.1-mac-x64.dmg", "boxplayer-6.0.1-mac-arm64.dmg"].map {
            (name: $0, url: URL(string: "https://example.org/\($0)")!, size: Int64?.none)
        }
        let selected = GitHubReleaseRule.installableAsset(
            from: assets, matching: pattern, preferring: .arm64, allowingIntelTranslation: false)
        #expect(selected?.url.lastPathComponent == "boxplayer-6.0.1-mac-arm64.dmg")
    }

    @Test func boxPlayerLeavesTheElectronMigrationToTheUser() {
        let remote = RemoteVersion(
            shortVersion: "6.0.4", version: nil,
            downloadURL: URL(string: "https://example.org/boxplayer-6.0.4-mac-universal.dmg"),
            sourceName: "GitHub")
        func withheld(_ version: String?) -> Bool {
            let app = InstalledApp(
                name: "BoxPlayer", bundleID: "com.xbyboxplayer.app", shortVersion: version,
                buildVersion: version, path: URL(fileURLWithPath: "/Applications/BoxPlayer Fixture.app"),
                isMASApp: false, sparkleFeedURL: nil)
            return OneClickGateRegistry.withholding(app, offering: remote) != nil
        }
        #expect(withheld("5.0.44"))
        #expect(withheld(nil))
        #expect(!withheld("6.0.3"))
    }

    @Test func boxPlayerKeepsThePublishedTranslationsAndExcludesTheOlderProduct() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.xbyboxplayer.app"))
        let releases = """
        [
          {"tag_name":"v6.0.5","draft":false,"prerelease":false,"body":"- Stale image",
           "assets":[{"name":"boxplayer-5.0.44-mac-arm64.dmg",
            "browser_download_url":"https://github.com/gaozhangmin/boxplayer/releases/download/v6.0.5/boxplayer-5.0.44-mac-arm64.dmg"}]},
          {"tag_name":"v6.0.4","draft":false,"prerelease":false,
           "assets":[{"name":"boxplayer-6.0.4-mac-arm64.dmg",
            "browser_download_url":"https://github.com/gaozhangmin/boxplayer/releases/download/v6.0.4/boxplayer-6.0.4-mac-arm64.dmg"}],
           "body":"## 简体中文\\n### 修复\\n- 修复视频播放\\n## 繁體中文\\n### 修復\\n- 修復影片播放\\n## English\\n### Fixes\\n- Fix playback"},
          {"tag_name":"v3.13.5","draft":false,"prerelease":false,"body":"- XBYDriver"}
        ]
        """
        let log = try #require(ChangelogService.parse(recipe, body: releases))
        #expect(log.entries.map(\.version) == ["6.0.4"])
        #expect(log.entries.first?.items == ["修复视频播放", "修復影片播放", "Fix playback"])
    }

    @Test func onlyBoxPlayerMayMigrateFromTheOldCloudDriveID() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoxPlayerFeed.self]
        let source = GitHubReleasesSource(
            rules: com_xbyboxplayer_app.set.githubRules, token: "fixture",
            session: URLSession(configuration: configuration))
        func copy(_ id: String, _ version: String) -> InstalledApp {
            let channel = ReleaseChannel.detect(name: "BoxPlayer", bundleID: id, keystoneChannel: nil, version: version)
            return InstalledApp(
                name: "BoxPlayer", bundleID: id, shortVersion: version, buildVersion: version,
                path: URL(fileURLWithPath: "/Applications/BoxPlayer.app"), isMASApp: false,
                sparkleFeedURL: nil, releaseChannel: channel)
        }
        for version in ["3.11.2", "3.24.41217", "4", "5.0.0"] {
            let app = copy("com.alixby.app", version)
            #expect(app.recipeBundleID == nil)
            #expect(try await source.latestVersion(for: app) == nil)
            #expect(ChangelogRecipeSelection.recipe(for: UpdateResult(app: app, remote: nil, status: .unknown)) == nil)
        }
        #expect(copy("com.alixby.app", "4.0.0-beta").releaseChannel == .beta)
        #expect(copy("com.xbyboxplayer.app", "4.0.5-beta").releaseChannel == .beta)
        #expect(copy("com.xbyboxplayer.app", "4.0.13").releaseChannel == .stable)
        for app in [copy("com.alixby.app", "4.0.0-beta"), copy("com.alixby.app", "4.0.0"),
                    copy("com.xbyboxplayer.app", "4.0.5-beta")] {
            let remote = try #require(try await source.latestVersion(for: app))
            #expect(remote.shortVersion == "6.0.4")
            #expect(remote.requiresManualInstaller)
            #expect(remote.vendorInstallerKind == nil)
            let result = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "6.0.4"))
            #expect(ChangelogRecipeSelection.recipe(for: result)?.bundleID == app.bundleID)
            let cloud = copy("com.alixby.app", "3.11.2")
            let replaced = result.carriedForward(onto: cloud, remote: remote, status: result.status, proven: nil)
            #expect(replaced.remote == nil)
            #expect(replaced.status == .unknown)
        }
    }
}
