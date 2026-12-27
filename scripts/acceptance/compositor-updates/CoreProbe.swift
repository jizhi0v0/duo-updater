import SQLite3
import Synchronization
import Foundation

public enum CompositorCoreProbe {
    private struct ProbeFailure: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw ProbeFailure(description: message)
        }
    }

    // Exercise the package version gate after the independent signature check.
    public static func checkOrbStackPackage(_ remote: RemoteVersion) throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let id = "dev.kdrag0n.MacVirt"
        for (version, build) in [("2.3.0", "25365"), ("2.2.5", "25366"), ("2.3.0", "25366")] {
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": build]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            let matches = version == "2.3.0" && build == "25366"
            do {
                try VendorInstaller.verifyOfferedPackageVersion(app: app, remote: remote, expectedBundleID: id)
                try expect(matches, "Accepted mismatched OrbStack package")
            } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
                try expect(!matches && expected == VersionSide(marketing: "2.3.0", build: "25366")
                           && downloaded == VersionSide(marketing: version, build: build),
                           "Wrong OrbStack package mismatch")
            }
        }
    }

    // The server supplies a final HEAD response and byte ranges. Everything
    // else, including the nested path, ZIP reader and update verdict, is real.
    private final class BaiduServer: URLProtocol, @unchecked Sendable {
        static let archive = Mutex(Data())
        static let endpoint = "https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip"
        static let artifact = URL(string: "https://imeresvrf.baidu.com/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip")!

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let data = Self.archive.withLock { $0 }
            var headers = ["Content-Length": String(data.count)]
            if request.httpMethod == "HEAD", request.url?.absoluteString == Self.endpoint {
                reply(200, headers, Data())
                return
            }
            guard request.url == Self.artifact, let range = request.value(forHTTPHeaderField: "Range"),
                  range.hasPrefix("bytes=") else {
                reply(400, [:], Data())
                return
            }
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let end = Int(parts[1]) else { reply(416, [:], Data()); return }
            let lower = parts[0].isEmpty ? max(0, data.count - end) : (Int(parts[0]) ?? -1)
            let upper = parts[0].isEmpty ? data.count - 1 : min(end, data.count - 1)
            guard lower >= 0, lower <= upper else { reply(416, [:], Data()); return }
            let bytes = data.subdata(in: lower..<(upper + 1))
            headers["Content-Length"] = String(bytes.count)
            headers["Content-Range"] = "bytes \(lower)-\(upper)/\(data.count)"
            reply(206, headers, bytes)
        }

        private func reply(_ status: Int, _ headers: [String: String], _ bytes: Data) {
            let response = HTTPURLResponse(url: Self.artifact, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    public static func checkBaiduArchive() async throws {
        let id = "com.baidu.inputmethod.BaiduIM"
        guard let registered = VendorProbeRegistry.recipes.first(where: { $0.bundleID == id && $0.channel == .stable }),
              case .redirectArchiveInfoPlist = registered.mode, registered.followRedirects, registered.install == nil else {
            throw ProbeFailure(description: "Missing Baidu input method detection-only redirect")
        }
        let recipe = try JSONDecoder().decode(VendorProbeRecipe.self, from: JSONEncoder().encode(registered))
        let legacyMode = Data(#"{"kind":"redirectArchiveInfoPlist","entry":"iStat Menus.app/Contents/Info.plist"}"#.utf8)
        let mode = try JSONDecoder().decode(VendorProbeRecipe.Mode.self, from: legacyMode)
        guard case .redirectArchiveInfoPlist("iStat Menus.app/Contents/Info.plist", nil) = mode,
              let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(mode)) as? [String: String],
              encoded == ["kind": "redirectArchiveInfoPlist", "entry": "iStat Menus.app/Contents/Info.plist"] else {
            throw ProbeFailure(description: "Changed the legacy archive version rule")
        }
        for decoy in ["baiduinput_mac_v6.0.3.66_1000e.dmg", "OtherBaiduIMInstaller.zip", "BaiduIMInstaller.zip.dmg"] {
            try expect(VendorProbeRecipe.extractVersion(from: decoy, pattern: recipe.versionPattern) == nil,
                       "Unexpected Baidu redirect accepted")
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BaiduServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = VendorProbeSource(session: session)
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents = root.appendingPathComponent("BaiduIMInstaller.app/Contents/Resources/BaiduIM.app/Contents")
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        do {
            let pairs = [(id, "6.2.1.9", true), (id + ".installer", "6.2.1.9", false),
                         (id, "6.2..9", false), (id, "6.3.1.9", false)]
            for (index, (identity, offered, valid)) in pairs.enumerated() {
                let info = ["CFBundleIdentifier": identity, "CFBundleShortVersionString": "6.2", "CFBundleVersion": offered]
                let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                try plist.write(to: contents.appendingPathComponent("Info.plist"))
                let name = String(index) + ".zip"
                let made = try await ChildProcess.run("/usr/bin/zip", ["-qr", name, "BaiduIMInstaller.app"],
                                                      workingDirectory: root, onCancel: .runToCompletion)
                try expect(made.succeeded, "Could not prepare Baidu ZIP")
                let zip = try Data(contentsOf: root.appendingPathComponent(name))
                BaiduServer.archive.withLock { $0 = zip }
                let outcome = await source.probeOutcome(recipe)
                if !valid {
                    try expect(outcome.remote == nil && outcome.failure?.kind == "archiveExtractionFailed",
                               "Wrong Baidu bundle or inconsistent version accepted")
                    continue
                }
                guard let remote = outcome.remote else { throw ProbeFailure(description: "Missing Baidu IME build") }
                try expect(remote.shortVersion == "6.2" && remote.version == "6.2.1.9" &&
                           remote.requiresManualInstaller && remote.vendorInstallerKind == nil &&
                           remote.downloadURL?.absoluteString == "https://srf.baidu.com/input/mac.html",
                           "Expected the nested Baidu build and manual download page")
                for (short, build, newer) in [("5.7", "5.7.0.16", true), ("6.0", "6.0.3.66", true),
                                             ("6.2", "6.2.1.8", true), ("6.2", "6.2.1.9", false), ("6.2", "6.2.1.10", false)] {
                    let app = InstalledApp(name: "BaiduIM", bundleID: id, shortVersion: short, buildVersion: build,
                                           path: URL(fileURLWithPath: "/Library/Input Methods/BaiduIM.app"),
                                           isMASApp: false, sparkleFeedURL: nil)
                    try expect(UpdateChecker.evaluate(installed: app, remote: remote)
                               == (newer ? .updateAvailable(latest: "6.2") : .upToDate), "Wrong Baidu build order")
                }
            }
        } catch {
            try files.removeItem(at: root)
            throw error
        }
        try files.removeItem(at: root)
        print("CASE baidu-ime-redirects")
        print("CASE baidu-ime-nested-build")
        print("CASE baidu-ime-archive-version-rule")
    }

    public static func run() throws {

        let bundleID = "com.wonderassembly.compositor"
        let expectedSource = "https://api.github.com/repos/robbietilton/compositor/releases?per_page=40"
        let expectedFeed = "https://raw.githubusercontent.com/robbietilton/Compositor/main/appcast.xml"

        // 1. compositor-changelog-recipe
        guard let recipe = ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable) else {
            throw ProbeFailure(description: "Missing stable ChangelogRecipe for \(bundleID)")
        }
        try expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.wonderassembly.unknown", channel: .stable) == nil,
                   "Expected no ChangelogRecipe for unrelated bundle ID")
        try expect(recipe.source.absoluteString == expectedSource,
                   "Unexpected changelog source: \(recipe.source.absoluteString)")
        let stablePayload = #"""
        [
          {"tag_name":"v2.0","prerelease":false,"draft":false,"published_at":"2026-12-19T22:16:20Z","body":"- Retro Print filter.\n- Bloom Threshold slider."},
          {"tag_name":"v1.9.5","prerelease":false,"draft":false,"published_at":"2026-12-17T05:33:21Z","body":"- Smoother Warp mesh curves."}
        ]
        """#
        guard let history = ChangelogService.parse(recipe, body: stablePayload) else {
            throw ProbeFailure(description: "ChangelogService.parse returned nil for stable releases")
        }
        try expect(history.entries.map(\.version) == ["2.0", "1.9.5"],
                   "Unexpected parsed versions: \(history.entries.map(\.version))")
        try expect(history.entries[0].items == ["Retro Print filter.", "Bloom Threshold slider."],
                   "Unexpected 2.0 items: \(history.entries[0].items)")
        try expect(history.entries[1].items == ["Smoother Warp mesh curves."],
                   "Unexpected 1.9.5 items: \(history.entries[1].items)")

        let feedURL = URL(string: expectedFeed)!
        let appcastXML = """
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel><item>
            <sparkle:version>92</sparkle:version>
            <sparkle:shortVersionString>2.0</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
            <changes><![CDATA[Retro Print filter.]]></changes>
            <enclosure url="https://github.com/robbietilton/Compositor/releases/download/v2.0/Compositor.dmg" type="application/octet-stream" />
          </item></channel>
        </rss>
        """
        let items = SparkleAppcastSource.parsedItems(Data(appcastXML.utf8), feedURL: feedURL, bundleID: bundleID)
        try expect(items.count == 1, "Expected 1 parsed Sparkle item, got \(items.count)")
        let installed = InstalledApp(
            name: "Compositor", bundleID: bundleID, shortVersion: "1.9.5", buildVersion: "91",
            path: URL(fileURLWithPath: "/Applications/Compositor.app"),
            isMASApp: false, sparkleFeedURL: feedURL)
        guard let best = SparkleAppcastSource.bestItem(
            for: installed, from: items, osVersion: "26.0", hostArch: .arm64
        ) else {
            throw ProbeFailure(description: "SparkleAppcastSource.bestItem returned nil for 1.9.5 copy")
        }
        try expect(best.shortVersionString == "2.0" && best.version == "92",
                   "Unexpected selected Sparkle item: \(String(describing: best.shortVersionString)) (\(String(describing: best.version)))")
        let inlineChangelog = SparkleAppcastSource.structuredChangelog(from: items, bundleID: bundleID)
        try expect(inlineChangelog == nil,
                   "Expected non-standard <changes> tag to produce no inline Sparkle changelog")
        let remote = RemoteVersion(shortVersion: best.shortVersionString, version: best.version,
                                   downloadURL: best.enclosureURL, sourceName: "Sparkle",
                                   structuredChangelog: inlineChangelog)
        let oldStatus = UpdateChecker.evaluate(installed: installed, remote: remote)
        try expect(oldStatus == .updateAvailable(latest: "2.0"),
                   "Expected 1.9.5 copy to report updateAvailable(2.0), got \(oldStatus)")
        let current = InstalledApp(
            name: "Compositor", bundleID: bundleID, shortVersion: "2.0", buildVersion: "92",
            path: URL(fileURLWithPath: "/Applications/Compositor.app"),
            isMASApp: false, sparkleFeedURL: feedURL)
        let currentStatus = UpdateChecker.evaluate(installed: current, remote: remote)
        try expect(currentStatus == .upToDate,
                   "Expected 2.0 copy to report upToDate, got \(currentStatus)")
        let update = UpdateResult(app: installed, remote: remote, status: oldStatus)
        try expect(ChangelogRecipeSelection.recipe(for: update)?.bundleID == bundleID,
                   "Expected ChangelogRecipeSelection to select Compositor GitHub changelog recipe")
        print("CASE compositor-changelog-recipe")

        // 2. compositor-changelog-rejects-prerelease
        let mixedPayload = #"""
        [
          {"tag_name":"v2.1-rc.1","prerelease":false,"draft":false,"published_at":"2026-12-20T08:00:00Z","body":"- Unflagged RC"},
          {"tag_name":"release-2.1","prerelease":false,"draft":false,"published_at":"2026-12-20T07:00:00Z","body":"- Non-matching tag"},
          {"tag_name":"v2.0","prerelease":false,"draft":false,"published_at":"2026-12-19T22:16:20Z","body":"- Stable release"}
        ]
        """#
        guard let filtered = ChangelogService.parse(recipe, body: mixedPayload) else {
            throw ProbeFailure(description: "ChangelogService.parse returned nil for mixed payload")
        }
        try expect(filtered.entries.map(\.version) == ["2.0"],
                   "Expected prerelease and non-matching tags to be rejected, got \(filtered.entries.map(\.version))")
        print("CASE compositor-changelog-rejects-prerelease")
    }
}

extension CompositorCoreProbe {
    public static func decodedHeading(_ recipe: ChangelogRecipe, version: String) throws -> String {
        let body = recipe.bundleID == "notion.id"
            ? #"{"recordMap":{"block":{"p":{"value":{"value":{"type":"page","content":["h","b"]}}},"h":{"value":{"value":{"type":"header","properties":{"title":[["v\#(version)"]]}}}},"b":{"value":{"value":{"type":"bulleted_list","properties":{"title":[["Desktop fixes"]]}}}}}}}"#
            : #"<section><h2>MongoDB Compass<!-- --> \#(version)<a class="headerlink"></a></h2><ul><li>Desktop fixes</li></ul></section>"#
        guard let first = ChangelogService.parse(recipe, body: body)?.entries.first else {
            throw ProbeFailure(description: "Missing changelog heading")
        }
        return first.version
    }
}

extension CompositorCoreProbe {
    public static func scannedUnic(_ config: String?, build: String) throws -> InstalledApp {
        // The acceptance entry point checks the isolated Application Support path first.
        let folder = URL.applicationSupportDirectory.appending(path: "unic")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "config.toml")
        if let config { try Data(config.utf8).write(to: file) }
        let app = folder.appending(path: "Unic.app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "app.uniclipboard.desktop", "CFBundleShortVersionString": "2.7.0",
                    "CFBundleVersion": build, "CFBundleName": "Unic"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        guard let scanned = AppScanner(locations: [folder]).readApp(at: app), scanned.channelIsAuthoritative
        else { throw ProbeFailure(description: "missing Unic scanner channel") }
        return scanned
    }

    public static func verifyDesktopPackages(_ remote: RemoteVersion) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appending(path: "Unic.app")
        let contents = app.appending(path: "Contents")
        let resources = contents.appending(path: "Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { if fm.fileExists(atPath: root.path) { try? fm.removeItem(at: root) } }
        let id = "app.uniclipboard.desktop"
        let plist = contents.appending(path: "Info.plist")
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "2.7.0", "CFBundleVersion": "9"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: plist)
        for (target, number) in [("darwin-arm64", 9), ("darwin-amd64", 9), ("darwin-arm64", 7)] {
            try Data("""
            {"product":"desktop","version":"2.7.0","build_number":\(number),"target":"\(target)"}
            """.utf8).write(to: resources.appending(path: "release-identity.json"))
            let valid = number == 9 && target == "darwin-arm64"
            do {
                try VendorInstaller.verifyOfferedPackageVersion(app: app, remote: remote, expectedBundleID: id)
                try expect(valid, "wrong desktop identity accepted")
            } catch VendorInstaller.InstallError.packageVersionMismatch {
                try expect(!valid, "correct desktop identity refused")
            }
        }

        // Use the digest of an empty file so a size mismatch cannot pass by
        // reporting a checksum failure from the digest check instead.
        let file = root.appending(path: "empty.tar.gz")
        try Data().write(to: file)
        let download = DownloadedUpdate(archiveURL: file, bytesDownloaded: 0, workDir: root)
        let wrongSize = RemoteVersion(shortVersion: "2.7.0", version: "9", downloadURL: remote.downloadURL,
                                      downloadSize: 1, sourceName: "Vendor", vendorInstallerKind: .tarGz,
                                      expectedSHA256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        do {
            _ = try await VendorInstaller.unpackVerified(
                wrongSize, download: download, bundleName: "Unic", recipeBundleID: id,
                onStage: { _ in }, vetStub: { _ in })
            throw ProbeFailure(description: "wrong archive size accepted")
        } catch VendorInstaller.InstallError.checksumMismatch {}

        let wrongDigest = RemoteVersion(shortVersion: "2.7.0", version: "9", downloadURL: remote.downloadURL,
                                        downloadSize: 0, sourceName: "Vendor", vendorInstallerKind: .tarGz,
                                        expectedSHA256: remote.expectedSHA256)
        do {
            _ = try await VendorInstaller.unpackVerified(
                wrongDigest, download: download, bundleName: "Unic", recipeBundleID: id,
                onStage: { _ in }, vetStub: { _ in })
            throw ProbeFailure(description: "wrong archive digest accepted")
        } catch VendorInstaller.InstallError.checksumMismatch {}

        // Portable data appearing between discovery and apply must stop the swap.
        let original = InstalledApp(name: "Unic", bundleID: id, shortVersion: "2.7.0", buildVersion: "7",
                                    path: app, isMASApp: false, sparkleFeedURL: nil, releaseChannel: .stable)
        let marker = contents.appending(path: "MacOS/portable.dat")
        try fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: marker)
        guard let copy = AppScanner(locations: [root]).readApp(at: app), copy.releaseChannel == .undetermined else {
            throw ProbeFailure(description: "portable copy inherited the default channel")
        }
        let result = UpdateResult(app: original, remote: remote, status: .updateAvailable(latest: "2.7.0 (9)"))
        do {
            try await VendorInstaller().apply(result, download: download, digestOnlyAllowed: false, onStage: { _ in })
            throw ProbeFailure(description: "channel change ignored")
        } catch VendorInstaller.InstallError.packageEditionMismatch {}
        try expect(try Data(contentsOf: plist) == data && fm.fileExists(atPath: marker.path), "portable data changed")
        try fm.removeItem(at: root)
        print("CASE unic-package-refusal")
    }
}

extension CompositorCoreProbe {
    public static func rejectDesktopDecoys() throws {
        let asset = """
        {"platform":"darwin-arm64","format":"app.tar.gz","updater":true,"size":60172797,
         "downloadUrl":"https://release.uniclipboard.app/artifacts/desktop/2.7.0/build.9/uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz",
         "sha256":"e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7",
         "signature":"NtPsF7twx5eEN5aoFcbqdmzpchyd9gttTeZKpIkSy6eYlzMyER7OJ8Uhh4tQ6fNZMhvpENLNC4G2Uz6Ae+qFAg=="}
        """
        func offer(_ assets: String, product: String = "desktop") -> RemoteVersion? {
            app_uniclipboard_desktop.offer("""
            {"product":"\(product)","version":"2.7.0","buildNumber":"9","channel":"stable","artifacts":[\(assets)]}
            """, channel: .stable, allowInstall: true)
        }
        try expect(offer(asset) != nil && offer(asset, product: "ios") == nil, "desktop product")
        for invalid in [asset + "," + asset, asset.replacingOccurrences(of: "e42d", with: "a42d"),
                        asset.replacingOccurrences(of: "https:", with: "http:"),
                        asset.replacingOccurrences(of: "darwin-arm64", with: "darwin-amd64")] {
            try expect(offer(invalid) == nil, "unsafe Unic archive accepted")
        }
    }
}

extension CompositorCoreProbe {
    public static func checkWeChat(_ session: URLSession) async throws {
        func app(_ version: String, _ build: String, id: String = "com.tencent.xinWeChat") -> InstalledApp {
            InstalledApp(name: "WeChat", bundleID: id, shortVersion: version, buildVersion: build,
                         path: URL(fileURLWithPath: "/Applications/WeChat.app"), isMASApp: false, sparkleFeedURL: nil)
        }
        let current = app("4.2.2", "270861")
        let latest = "4.2.2.13,270861"
        func checker(_ receipt: String, target: String = "4.2.2.13,270861", brewOnly: Bool = false) throws -> UpdateChecker {
            let file = target.replacingOccurrences(of: ",", with: "_")
            let json = """
            [{"token":"wechat","version":"\(target)","auto_updates":true,"artifacts":[{"app":["WeChat.app"]}],
              "url":"https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_\(file).dmg"}]
            """
            let source = HomebrewCaskSource(
                catalog: HomebrewCaskCatalog(testIndex: try HomebrewCaskCatalog.index(fromCatalogJSON: Data(json.utf8))),
                inventory: BrewLocalInventory(installedTokens: ["wechat"], installedVersions: ["wechat": receipt]),
                session: session, ownership: { _ in [] })
            let key = InstallPreferenceKey.key(for: current)
            let policy = BrewFallbackPolicy(blockedKeys: brewOnly ? [key] : [])
            return UpdateChecker(sources: [source, VendorProbeSource(recipes: com_tencent_xinWeChat.set.probes, session: session)],
                                 brewFallback: policy, installedTeam: { _ in nil })
        }
        for receipt in ["4.2.1.100,270692", "4.2.2.10,270800", "4.2.2.13,270800"] {
            let check = try checker(receipt, brewOnly: true)
            let row = await check.check(current)
            try expect(row.status == .upToDate && row.remote?.version == "270861"
                       && row.remote?.homebrewCaskVersion == latest && row.remote?.homebrewInstalledCaskVersion == receipt
                       && row.homebrewSourceIdentifier == "wechat", "WeChat repeated offer")
        }
        let check = try checker("4.2.1.100,270692")
        let rows = await check.check([current], freshening: true)
        try expect(rows.count == 1 && rows[0].status == .upToDate && rows[0].homebrewSourceIdentifier == "wechat"
                   && rows[0].remote?.sourceName == VendorProbeSource.sourceName,
                   "WeChat fallback lost owner")
        let ahead = await check.check(app("4.2.2", "270900"))
        try expect(ahead.status == .upToDate, "Offered older WeChat build")
        let historic = try await checker("4.1.10.31,39618", target: "4.1.10.53,39917", brewOnly: true)
            .check(app("4.1.10", "268853"))
        try expect(historic.status == .upToDate && historic.remote?.version == "268853", "Used a download ID as a build")
        print("CASE wechat-brew-current")

        let old = app("4.2.2", "270860")
        let update = await check.check(old)
        try expect(update.status == .updateAvailable(latest: "4.2.2.13") && update.remote?.sourceName == "Homebrew"
                   && update.remote?.sourceIdentifier == "wechat" && update.remote?.homebrewCaskVersion == latest
                   && UpdateChecker.reachedInstallTarget(installed: old, remote: update.remote) == false
                   && UpdateChecker.reachedInstallTarget(installed: current, remote: update.remote) == true,
                   "Lost WeChat build upgrade or target")
        let older = await check.check(app("4.2.1", "270861"))
        try expect(older.hasUpdate && older.remote?.version == nil, "Suppressed a marketing update")
        print("CASE wechat-brew-upgrade")

        let mismatch = try await checker("4.2.1.100,270692", target: "4.2.2.13,270862").check(current)
        let wrongRelease = try await checker("4.2.1.100,270692", target: "4.2.2.14,270865").check(current)
        let other = await check.check(app("4.2.2", "270861", id: "org.example.other"))
        for row in [mismatch, wrongRelease, other] {
            try expect(row.hasUpdate && row.remote?.version == nil && row.remote?.sourceName == "Homebrew",
                       "Applied unconfirmed WeChat build")
        }
        let settled = try await checker(latest, brewOnly: true).check(old)
        try expect(settled.status == .upToDate && settled.remote?.version == nil, "Reopened a settled Brew receipt")
        let dmg = URL(string: "https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.2.2.13_270861.dmg")!
        let partial = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <item><sparkle:version>270861</sparkle:version><sparkle:shortVersionString>4.2.2.13</sparkle:shortVersionString>
        <enclosure url="\(dmg.absoluteString)"/></item>
        """
        let data = Data(partial.utf8)
        try expect(SparkleAppcastParser.parse(data).first?.version == "270861"
                   && HomebrewCaskSource.weChatBuild(in: data, release: "4.2.2.13", dmg: dmg) == nil,
                   "Trusted incomplete feed or changed normal Sparkle parsing")
        print("CASE wechat-brew-unconfirmed")
    }
}

extension CompositorCoreProbe {
    // The entry point isolates Application Support. Exercise the actual scanner
    // with identical numeric plists and different versions in Tauri's __const.
    public static func checkDBX(_ vendor: VendorProbeSource) async throws {
        let id = "com.dbx.app"
        let dir = URL.applicationSupportDirectory.appending(path: id)
        let app = dir.appending(path: "DBX.app")
        let contents = app.appending(path: "Contents")
        let macOS = contents.appending(path: "MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try expect(getenv("DBX_DATA_DIR") == nil, "DBX data directory must be isolated")
        let info = ["CFBundleIdentifier": id, "CFBundleName": "DBX", "CFBundleExecutable": "dbx",
                    "CFBundleShortVersionString": "0.6.85", "CFBundleVersion": "0.6.85"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))

        func scan(_ build: String) throws -> InstalledApp {
            let config = Data(#"{"productName":"DBX","version":"\#(build)","identifier":"com.dbx.app"}"#.utf8)
            var image = Data(count: 184)
            func word(_ offset: Int, _ value: UInt32) {
                withUnsafeBytes(of: value.littleEndian) { image.replaceSubrange(offset..<offset + 4, with: $0) }
            }
            word(0, 0xfeedfacf)
            word(4, 0x0100000c)
            word(12, 2)
            word(16, 1)
            word(20, 152)
            word(32, 0x19)
            word(36, 152)
            image.replaceSubrange(40..<46, with: "__TEXT".utf8)
            word(96, 1)
            image.replaceSubrange(104..<111, with: "__const".utf8)
            image.replaceSubrange(120..<126, with: "__TEXT".utf8)
            word(144, UInt32(config.count))
            word(152, 184)
            image.append(config)
            try image.write(to: macOS.appending(path: "dbx"))
            guard let copy = AppScanner(locations: [dir]).readApp(at: app),
                  copy.channelIsAuthoritative, copy.vendorBuildVersion == build else {
                throw ProbeFailure(description: "missing DBX channel or Tauri build")
            }
            return copy
        }
        let earlier = "0.6.85-beta.20261223.1", target = "0.6.85-beta.20261224.1"
        let old = try scan(earlier)
        guard old.releaseChannel == .stable, let stable = try await vendor.latestVersion(for: old),
              stable.shortVersion == "0.6.85", stable.version == target, stable.vendorInstallerKind == .tarGz,
              stable.downloadURL?.lastPathComponent == "DBX_\(target)_arm64.app.tar.gz",
              stable.structuredChangelog?.entries.first?.version == "0.6.85",
              stable.structuredChangelog?.entries.first?.items == ["Improved query editing"],
              UpdateChecker.evaluate(installed: old, remote: stable) == .updateAvailable(latest: "0.6.85"),
              UpdateChecker.reachedInstallTarget(installed: old, remote: stable) == false else {
            throw ProbeFailure(description: "DBX promoted stable release")
        }
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: app, remote: stable, expectedBundleID: id)
            throw ProbeFailure(description: "DBX accepted another build with the same plist")
        } catch VendorInstaller.InstallError.packageVersionMismatch {}
        let current = try scan(target)
        try VendorInstaller.verifyOfferedPackageVersion(app: app, remote: stable, expectedBundleID: id)
        try expect(UpdateChecker.evaluate(installed: current, remote: stable) == .upToDate &&
                   UpdateChecker.reachedInstallTarget(installed: current, remote: stable) == true &&
                   UpdateChecker.evaluate(installed: try scan("0.6.85-beta.20261225.1"), remote: stable) == .upToDate,
                   "DBX re-offered identical or older daily build")
        try Data("unknown build".utf8).write(to: macOS.appending(path: "dbx"))
        guard let unknown = AppScanner(locations: [dir]).readApp(at: app),
              unknown.vendorBuildVersion == nil,
              UpdateChecker.evaluate(installed: unknown, remote: stable) == .unknown,
              UpdateChecker.reachedInstallTarget(installed: unknown, remote: stable) == nil else {
            throw ProbeFailure(description: "DBX inferred a daily build from the numeric plist")
        }
        _ = try scan(earlier)
        print("CASE dbx-stable-promotion")
        print("CASE dbx-package-identity")

        try expect(OneClickGateRegistry.withholding(old, offering: stable) == nil,
                   "DBX outside data directory was blocked")
        let staged = dir.appending(path: "Backup.app")
        try FileManager.default.copyItem(at: app, to: staged)
        let verifiedID = try BackupStore.verifyRestoreIdentity(staged: staged, over: app)
        try FileManager.default.removeItem(at: staged.appending(path: "Contents/Info.plist"))
        try BackupStore.verifyRestoreDataLocation(stagedID: verifiedID, over: app)
        let data = contents.appending(path: "local.db")
        let link = dir.appending(path: "dbx.db")
        try Data("keep".utf8).write(to: data)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: data)
        try expect(OneClickGateRegistry.withholding(old, offering: stable) != nil &&
                   OneClickGateRegistry.mutablePathRefusal(for: old, offering: stable) != nil,
                   "DBX data moved into the bundle before replacement")
        do {
            try BackupStore.verifyRestoreDataLocation(stagedID: verifiedID, over: app)
            throw ProbeFailure(description: "DBX rollback allowed over a database in the live bundle")
        } catch is OneClickGateRegistry.Withheld {}
        try expect(try Data(contentsOf: data) == Data("keep".utf8), "DBX data changed during refusal")
        try FileManager.default.removeItem(at: link)
        print("CASE dbx-data-location")

        // Wox uses the same path check with a different database name.
        let wox = dir.appending(path: ".wox/wox-user")
        try FileManager.default.createDirectory(at: wox, withIntermediateDirectories: true)
        try expect(WoxChannel.canReplaceBundle(app, home: dir), "Wox external data was blocked")
        try FileManager.default.createSymbolicLink(at: wox.appending(path: "wox.db"), withDestinationURL: data)
        try expect(!WoxChannel.canReplaceBundle(app, home: dir), "Wox database inside the bundle was missed")
        print("CASE wox-data-location")

        do {
            let incoming = dir.appending(path: "Incoming.app")
            try FileManager.default.copyItem(at: app, to: incoming)
            defer { chmod(app.path, 0o755) }
            try expect(chmod(app.path, 0o555) == 0 && InPlaceSwap.needsElevatedReplace(target: app) &&
                       OneClickGateRegistry.withholding(old, offering: stable) != nil, "DBX requires elevation")
            do {
                try BackupStore.verifyRestoreDataLocation(stagedID: verifiedID, over: app)
                throw ProbeFailure(description: "DBX rollback over a protected copy")
            } catch is OneClickGateRegistry.Withheld {}
            let result = UpdateResult(app: old, remote: stable, status: .updateAvailable(latest: "0.6.85"))
            try await InPlaceSwap.$elevatedShellOverride.withValue({ _ in
                throw ProbeFailure(description: "DBX requested administrator privileges")
            }) {
                do {
                    try await VendorInstaller().installApp(incoming, over: result, stagedCheck: nil, refuseElevation: false)
                    throw ProbeFailure(description: "DBX replaced a protected copy")
                } catch is OneClickGateRegistry.Withheld {}
            }
            try expect(try Data(contentsOf: data) == Data("keep".utf8), "DBX elevated refusal changed existing data")
        }
        print("CASE dbx-elevation-refusal")

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try expect(sqlite3_open(dir.appending(path: "dbx.db").path, &db) == SQLITE_OK, "DBX fixture database")
        func execute(_ sql: String) throws {
            try expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "DBX fixture setting")
        }
        try execute("PRAGMA journal_mode=WAL; CREATE TABLE app_state(key TEXT PRIMARY KEY, value_json TEXT)")
        try execute(#"INSERT INTO app_state VALUES('editor_settings','{"updateChannel":"beta"}')"#)
        try expect(OneClickGateRegistry.mutablePathRefusal(for: old, offering: stable) != nil,
                   "DBX accepted the old offer after a live channel change")
        try expect(DBXChannel.resolve(installedVersion: "0.6.60") == .stable &&
                   DBXBuild.version(in: app, bundleID: id, plistVersion: "0.6.60") == "0.6.60" &&
                   DBXBuild.version(in: app, bundleID: id, plistVersion: earlier) == earlier,
                   "DBX misread an older or suffix-bearing copy")
        let preview = try scan(earlier)
        guard preview.releaseChannel == .beta, let beta = try await vendor.latestVersion(for: preview),
              beta.releaseChannel == .beta, beta.shortVersion == target, beta.version == target,
              beta.structuredChangelog?.entries.first?.version == target,
              beta.structuredChangelog?.entries.first?.items == ["Preview connection filters"],
              OneClickGateRegistry.mutablePathRefusal(for: preview, offering: beta) == nil,
              UpdateChecker.evaluate(installed: preview, remote: beta) == .updateAvailable(latest: target),
              UpdateChecker.evaluate(installed: try scan(target), remote: beta) == .upToDate,
              beta.downloadURL?.path.contains("/beta/") == true else {
            throw ProbeFailure(description: "DBX ignored the committed channel")
        }
        guard let release = VendorProbeRegistry.recipes.first(where: { $0.bundleID == id && $0.channel == .stable }),
              let daily = VendorProbeRegistry.recipes.first(where: { $0.bundleID == id && $0.channel == .beta }),
              RecipeSanity.crossChannelArtifact(recipe: release, remote: stable) == nil,
              RecipeSanity.crossChannelArtifact(recipe: daily, remote: beta) == nil,
              RecipeSanity.crossChannelArtifact(recipe: release, remote: beta) != nil,
              RecipeSanity.crossChannelArtifact(recipe: daily, remote: stable) != nil else {
            throw ProbeFailure(description: "DBX sweep mixed promotion and beta channels")
        }
        let direct = release.with(url: URL(string: "https://fixtures.invalid/stable/dbx-native")!)
        let plain = await vendor.probeDiagnostic(direct)
        try expect(plain.remote?.version == "0.6.85" &&
                   plain.remote?.downloadURL?.lastPathComponent == "DBX_0.6.85_arm64.app.tar.gz",
                   "DBX rejected a stable build without a promotion")
        let optedIn = try scan("0.6.85")
        let updated = try scan(target)
        guard let native = plain.remote, optedIn.releaseChannel == .beta,
              UpdateChecker.evaluate(installed: optedIn, remote: beta) == .updateAvailable(latest: target),
              UpdateChecker.reachedInstallTarget(installed: optedIn, remote: beta) == false,
              UpdateChecker.reachedInstallTarget(installed: updated, remote: beta) == true else {
            throw ProbeFailure(description: "DBX skipped the user's opt-in to a same-base daily build")
        }
        try execute(#"UPDATE app_state SET value_json='{"updateChannel":"stable"}'"#)
        let returning = try scan(target)
        let onStable = try scan("0.6.85")
        try expect(returning.releaseChannel == .stable &&
                   UpdateChecker.evaluate(installed: returning, remote: native) == .updateAvailable(latest: "0.6.85") &&
                   UpdateChecker.reachedInstallTarget(installed: returning, remote: native) == false &&
                   UpdateChecker.evaluate(installed: onStable, remote: stable) == .upToDate &&
                   UpdateChecker.reachedInstallTarget(installed: onStable, remote: native) == true,
                   "DBX misordered a native stable build and a daily of the same base")
        try expect(UpdateChecker.reachedInstallTarget(installed: onStable, remote: beta) == false &&
                   UpdateChecker.reachedInstallTarget(installed: returning, remote: beta) == true,
                   "DBX let a changed channel decide the attempted Beta install")
        print("CASE dbx-same-base-channel-switch")
        for path in ["dbx-beta-link", "dbx-older-build", "dbx-intel"] {
            let recipe = release.with(url: URL(string: "https://fixtures.invalid/stable/" + path)!)
            let broken = await vendor.probeDiagnostic(recipe)
            try expect(broken.remote == nil, "DBX offered an unbound promotion")
        }
        print("CASE dbx-archive-channel-proof")
        try execute("UPDATE app_state SET value_json=NULL")
        let unreadable = try scan("0.6.85")
        try expect(unreadable.releaseChannel == .undetermined &&
                   UpdateChecker.reachedInstallTarget(installed: unreadable, remote: beta) == false &&
                   UpdateChecker.reachedInstallTarget(installed: try scan(target), remote: beta) == true,
                   "DBX lost the attempted Beta target when settings became unreadable")
        try expect(try scan(earlier).releaseChannel == .undetermined, "DBX interpreted SQL NULL as stable")
        try execute("UPDATE app_state SET value_json='{'")
        let broken = try scan(earlier)
        let refused = try await vendor.latestVersion(for: broken)
        try expect(broken.releaseChannel == .undetermined && refused == nil,
                   "DBX selected a channel for damaged settings")
        print("CASE dbx-channel-preference")
    }
}
