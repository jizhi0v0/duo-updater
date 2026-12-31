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

    private final class ClaudeServer: URLProtocol, @unchecked Sendable {
        static let body = Mutex(Data())

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.body.withLock { $0 })
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    public static func checkClaudeRollout() async throws {
        // The harness isolates Application Support. Only the in-memory protocol sees this fixture identity.
        let identity = URL.applicationSupportDirectory.appending(path: "Claude/ant-did")
        try FileManager.default.createDirectory(at: identity.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(UUID().uuidString.lowercased().utf8).base64EncodedData().write(to: identity, options: .withoutOverwriting)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ClaudeServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = VendorProbeSource(session: session)
        for channel in [ReleaseChannel.stable, .latest] {
            guard let recipe = VendorProbeRegistry.recipes.first(where: {
                $0.bundleID == ClaudeDesktopChannel.bundleID && $0.channel == channel && $0.variant != "ga"
            }) else { throw ProbeFailure(description: "Missing Claude Squirrel recipe") }
            let directory = channel == .stable ? "releases" : "releases-latest"
            let other = channel == .stable ? "releases-latest" : "releases"
            let root = "https://downloads.claude.ai/\(directory)/darwin/universal/"
            let url = root + "20.0.2/Claude-bbb.zip"
            let digest = String(repeating: "b", count: 64)
            let old = #"""
            {"version":"20.0.1","updateTo":{"version":"20.0.1","url":"\#(root)20.0.1/Claude-aaa.zip",
            "sha256":"\#(String(repeating: "a", count: 64))","pub_date":"2026-12-01T00:00:00"}}
            """#
            let current = #"""
            {"version":"20.0.2","updateTo":{"version":"20.0.2","url":"\#(url)",
            "sha256":"\#(digest)","pub_date":"2026-12-02T00:00:00"}}
            """#
            func probe(_ releases: String) async -> ProbeOutcome {
                let body = #"{"currentRelease":"20.0.2","releases":[\#(releases)]}"#
                ClaudeServer.body.withLock { $0 = Data(body.utf8) }
                return await source.probeOutcome(recipe)
            }
            let valid = await probe(old + "," + current)
            guard let offer = valid.remote, offer.shortVersion == "20.0.2", offer.vendorInstallerKind == .zip,
                  offer.downloadURL?.absoluteString == url, offer.expectedSHA256 == digest,
                  offer.publishedAt == Date(timeIntervalSince1970: 1_796_169_600)
            else { throw ProbeFailure(description: "Claude mixed releases on \(channel)") }

            let bare = #"{"version":"20.0.2","updateTo":{"version":"20.0.2","url":"\#(url)"}}"#
            let legacy = await probe(old + "," + bare)
            try expect(legacy.remote?.downloadURL?.absoluteString == url && legacy.remote?.expectedSHA256 == nil
                       && legacy.remote?.publishedAt == nil, "Claude borrowed metadata on \(channel)")
            for broken in [
                old, current + "," + current,
                current.replacingOccurrences(of: "/20.0.2/", with: "/20.0.1/"),
                current.replacingOccurrences(of: "/\(directory)/", with: "/\(other)/"),
                current.replacingOccurrences(of: #""updateTo":{"version":"20.0.2""#, with: #""updateTo":{"version":"20.0.1""#),
            ] {
                let failed = await probe(broken)
                try expect(failed.remote == nil && failed.failure?.kind == "versionPatternNoMatch",
                           "Claude accepted a mismatched or ambiguous release on \(channel)")
            }
        }
        print("CASE claude-rollout-binding")
        print("CASE claude-rollout-rejections")
    }

    public static func checkCape(_ session: URLSession) async throws {
        let app = URL.applicationSupportDirectory.appending(path: "Cape.app")
        let binary = app.appending(path: "Contents/MacOS/cape")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "so.cape.app", "CFBundleShortVersionString": "0.3.13",
                    "CFBundleVersion": "0.3.13"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        let installed = URL.applicationSupportDirectory.appending(path: "Installed/Cape.app")
        let liveBinary = installed.appending(path: "Contents/MacOS/cape")
        try FileManager.default.createDirectory(at: liveBinary.deletingLastPathComponent(), withIntermediateDirectories: true)
        let copy = InstalledApp(name: "Cape", bundleID: "so.cape.app", shortVersion: "0.3.11",
                                buildVersion: "0.3.11", path: installed, isMASApp: false, sparkleFeedURL: nil)
        let vendor = VendorProbeSource(session: session, hostOSVersion: "26.0")
        let arm = Data([0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1, 0, 0, 0, 0])
        let intel = Data([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1, 3, 0, 0, 0])
        var fat = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2])
        for offset: UInt8 in [48, 60] {
            fat.append(Data(repeating: 0, count: 11))
            fat.append(offset)
            fat.append(Data(repeating: 0, count: 8))
        }
        let html = #"""
        <article><a><time dateTime="2026-12-22">December 22, 2026</time></a><span>0.3.13</span>
        <div><li>Repeated highlight</li></div>
        <section><h3>Fonts<span>1</span></h3><ul><li>Font &amp; style</li></ul></section>
        <section><h3>Fixes<span>2</span></h3><ul><li>Image zoom</li><li>Window size</li></ul></section></article>
        <article><a><time dateTime="2026-12-09">December 9</time></a><span>0.1.0</span>
        <section><ul><li>First release</li></ul></section></article>
        """#
        for (header, variant, suffix, digit) in [(fat + arm + intel, "universal", "", "a"),
                                                (arm, "arm64", "-arm64", "b"), (intel, "x86_64", "-x86_64", "c")] {
            try header.write(to: liveBinary)
            try header.write(to: binary)
            guard let result = await vendor.probeDiagnostic(for: copy),
                  result.recipeID == "vendor:so.cape.app:stable:\(variant)", let offer = result.remote,
                  UpdateChecker.evaluate(installed: copy, remote: offer) == .updateAvailable(latest: "0.3.13")
            else { throw ProbeFailure(description: "Cape variant \(variant)") }
            if variant == "x86_64" && !HostArch.canRunIntelBuilds {
                try expect(offer.requiresManualInstaller, "Cape Intel compatibility")
            } else {
                try expect(offer.downloadURL?.lastPathComponent == "Cape-0.3.13\(suffix).zip" &&
                           offer.vendorInstallerKind == .zip && offer.requiresExactPackageVersion &&
                           offer.expectedSHA256 == String(repeating: digit, count: 64), "Cape mismatched archive")
                func verify(installedApp: URL?) throws {
                    try VendorInstaller.verifyOfferedPackage(
                        app: app, remote: offer, expectedBundleID: "so.cape.app", installedApp: installedApp)
                }
                try verify(installedApp: nil)
                try verify(installedApp: installed)
                let other = variant == "universal" ? arm : fat + arm + intel
                // The installer sweep has no installed copy to catch a ZIP for a different architecture.
                for (changed, live) in [(binary, nil as URL?), (binary, installed), (liveBinary, installed)] {
                    try other.write(to: changed)
                    do {
                        try verify(installedApp: live)
                        throw ProbeFailure(description: "Cape accepted a different staged or installed architecture")
                    } catch VendorInstaller.InstallError.packageEditionMismatch {}
                    try header.write(to: changed)
                }
            }
            let row = UpdateResult(app: copy, remote: offer, status: .updateAvailable(latest: "0.3.13"))
            guard let recipe = ChangelogRecipeSelection.recipe(for: row),
                  let notes = ChangelogService.parse(recipe, body: html)?.entries,
                  notes.map(\.version) == ["0.3.13", "0.1.0"], notes.last?.items == ["First release"],
                  notes.first?.items == ["Font & style", "Image zoom", "Window size"],
                  notes.first?.content == [.heading("Fonts"), .note("Font & style"), .heading("Fixes"),
                                           .note("Image zoom"), .note("Window size")]
            else { throw ProbeFailure(description: "Cape duplicated highlights or lost the full list") }
        }
        print("CASE cape-archives-and-notes")
        print("CASE cape-package-architecture")
        try arm.write(to: liveBinary)
        guard let armRecipe = so_cape_app.set.probes.first(where: { $0.variant == "arm64" }) else {
            throw ProbeFailure(description: "Missing Cape arm64 probe")
        }
        for path in ["cape-url", "cape-no-url", "cape-digest"] {
            let recipe = armRecipe.with(url: URL(string: "https://fixtures.invalid/" + path)!)
            let broken = await vendor.probeDiagnostic(recipe)
            try expect(broken.remote == nil, "Cape borrowed a sibling URL or checksum")
        }
        let root = app.deletingLastPathComponent()
        func archive(_ architecture: String, _ header: Data) async throws -> URL {
            try header.write(to: binary)
            let name = "Cape-0.3.13-\(architecture).zip"
            let made = try await ChildProcess.run("/usr/bin/zip", ["-qr", name, "Cape.app"],
                                                  workingDirectory: root, onCancel: .runToCompletion)
            try expect(made.succeeded, "Could not prepare Cape ZIP")
            return root.appending(path: name)
        }
        let armZip = try await archive("arm64", arm)
        let intelZip = try await archive("x86_64", intel)
        let armHash = try BundleArchive.sha256(of: armZip)
        let intelHash = try BundleArchive.sha256(of: intelZip)
        try expect(armHash != intelHash, "Cape fixture ZIPs are identical")
        for swapped in [false, true] {
            let hashes = swapped ? "\(intelHash)/\(armHash)" : "\(armHash)/\(intelHash)"
            let url = URL(string: "https://fixtures.invalid/cape-sha/" + hashes)!
            guard let offer = await vendor.probeDiagnostic(armRecipe.with(url: url)).remote,
                  offer.downloadURL?.lastPathComponent == armZip.lastPathComponent,
                  offer.expectedSHA256 == (swapped ? intelHash : armHash)
            else { throw ProbeFailure(description: "Cape digest fixture did not resolve") }
            let work = root.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            let bytes = try Data(contentsOf: armZip).count
            let download = DownloadedUpdate(archiveURL: armZip, bytesDownloaded: Int64(bytes), workDir: work)
            do {
                let payload = try await VendorInstaller.unpackVerified(
                    offer, download: download, bundleName: "Cape", recipeBundleID: "so.cape.app",
                    expectedBundleID: "so.cape.app", onStage: { _ in }, vetStub: { _ in })
                try expect(!swapped, "Cape ZIP passed with the Intel digest")
                try VendorInstaller.verifyOfferedPackage(
                    app: payload, remote: offer, expectedBundleID: "so.cape.app", installedApp: installed)
            } catch VendorInstaller.InstallError.checksumMismatch where swapped {}
        }
        print("CASE cape-archive-binding")
        let olderOS = VendorProbeSource(session: session, hostOSVersion: "15.7")
        guard case .outsideVendorOSWindow = await olderOS.probeDiagnostic(for: copy)?.failure
        else { throw ProbeFailure(description: "Cape offered below the minimum OS") }
        let raised = armRecipe.with(url: URL(string: "https://fixtures.invalid/cape-new-floor")!)
        guard case .outsideVendorOSWindow = await vendor.probeDiagnostic(raised).failure
        else { throw ProbeFailure(description: "Cape ignored a higher manifest floor") }
        try Data().write(to: liveBinary)
        guard let manual = try await vendor.latestVersion(for: copy), manual.requiresManualInstaller,
              manual.vendorInstallerKind == nil, manual.downloadURL?.absoluteString == "https://cape.so/download"
        else { throw ProbeFailure(description: "Cape guessed an unknown architecture") }
        print("CASE cape-os-and-unreadable-copy")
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
              case .redirectArchiveInfoPlist = registered.mode, registered.followRedirects,
              registered.install?.kind == .zip, registered.install?.nestedArchivePath == "Contents/Resources/BaiduIM.app" else {
            throw ProbeFailure(description: "Missing Baidu input method ZIP route")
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
                           !remote.requiresManualInstaller && remote.vendorInstallerKind == .zip &&
                           remote.requiresExactPackageVersion && remote.downloadURL?.absoluteString == BaiduServer.endpoint &&
                           remote.pageURL?.absoluteString == "https://srf.baidu.com/input/mac.html",
                           "Expected the nested Baidu build and public ZIP")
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
    public static func checkImageVersion(_ id: String, _ remote: RemoteVersion,
                                         previous: String, latest: String) throws {
        let app = URL.applicationSupportDirectory.appending(path: id + ".app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        for version in [latest, previous] {
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": version]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appending(path: "Info.plist"))
            do {
                try VendorInstaller.verifyOfferedPackageVersion(app: app, remote: remote, expectedBundleID: id)
                try expect(version == latest, "Accepted a stale disk image")
            } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
                try expect(version == previous && expected.marketing == latest && downloaded.marketing == previous,
                           "Unexpected disk image mismatch")
            }
        }
    }

    public static func checkStoreNotes(_ app: InstalledApp) throws {
        let result = UpdateResult(app: app, remote: nil, status: .unknown)
        try expect(ChangelogRecipeSelection.recipe(for: result) == nil, "Store copy inherited GitHub notes")
    }

    public static func checkNotes(_ app: InstalledApp, _ offer: RemoteVersion,
                                  session: URLSession, versions: [String], item: String) async throws {
        let result = UpdateResult(app: app, remote: offer, status: UpdateChecker.evaluate(installed: app, remote: offer))
        guard let recipe = ChangelogRecipeSelection.recipe(for: result),
              let log = await ChangelogService.loadUncached(recipe, feedPage: nil, session: session),
              log.entries.map(\.version) == versions, let current = log.entries.first,
              current.items == [item, "Restore selection."],
              current.content == [.heading("New"), .note(item), .heading("Fixed"), .note("Restore selection.")],
              let inline = offer.structuredChangelog?.entries.first,
              inline.version == current.version, inline.content == current.content
        else { throw ProbeFailure(description: "release history mismatch for \(app.name)") }
    }

    public static func decodedHeading(_ recipe: ChangelogRecipe, version: String) throws -> String {
        let body: String
        switch recipe.bundleID {
        case "com.macpaw.CleanMyMac5":
            body = #"<section><h2 class="version">Update \#(version)</h2><span class="date">December 2026</span><ul><li>Desktop fixes</li></ul></section>"#
        case "com.bytedance.inputmethod.doubaoime":
            body = #"{"platform":"macOS","version_name":"\#(version)","version_code":1,"change_log":"- Desktop fixes"}"#
        case "com.anthropic.claudefordesktop":
            body = "**v\(version)**\n\n2026-12-22\n\n**General**\n\n* Fixed desktop windows."
        case "notion.id":
            body = #"{"recordMap":{"block":{"p":{"value":{"value":{"type":"page","content":["h","b"]}}},"h":{"value":{"value":{"type":"header","properties":{"title":[["v\#(version)"]]}}}},"b":{"value":{"value":{"type":"bulleted_list","properties":{"title":[["Desktop fixes"]]}}}}}}}"#
        default:
            body = #"<section><h2>MongoDB Compass<!-- --> \#(version)<a class="headerlink"></a></h2><ul><li>Desktop fixes</li></ul></section>"#
        }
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
