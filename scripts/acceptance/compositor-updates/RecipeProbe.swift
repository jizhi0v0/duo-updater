import Synchronization
import Foundation
import DuoUpdaterCore

// Answer the registered endpoints locally. An incomplete Squirrel query
// receives the older release seen on the public endpoint.
private final class RecipeResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    static func macRelease(_ version: String, budsy: Bool, image: String? = nil, preview: Bool = false) -> String {
        let repo = budsy ? "vedatkilic/budsy" : "git-tree-app/gittree"
        let name = budsy ? "Budsy-\(image ?? version).dmg" : "Git-Tree_\(image ?? version)_universal.dmg"
        let url = "https://github.com/\(repo)/releases/download/v\(version)/\(name)"
        let first = budsy ? "**New**" : "## New"
        let second = budsy ? "**Fixed**" : "## Fixed"
        let footer = budsy ? #"\n**Install / upgrade**\n- Download the DMG."# : ""
        return #"""
        {"tag_name":"v\#(version)","prerelease":\#(preview),"draft":false,"body":"\#(first)\n- Update \#(version)\n\n\#(second)\n- Restore selection.\n\#(footer)",
        "assets":[{"name":"\#(name)","browser_download_url":"\#(url)","digest":"sha256:\#(String(repeating: "d", count: 64))"}]}
        """#
    }

    static func macReleases(budsy: Bool) -> String {
        func release(_ version: String, image: String? = nil, preview: Bool = false) -> String {
            macRelease(version, budsy: budsy, image: image, preview: preview)
        }
        return "[" + [
            release(budsy ? "1.6.1" : "2.2.8"), release("5.0.0", preview: true),
            release("6.0.0").replacingOccurrences(of: #""prerelease":false,"#, with: ""),
            release("4.2.0").replacingOccurrences(of: "/download/v4.2.0/", with: "/download/v4.0.0/"),
            release("4.1.0", image: "4.0.0"), release("4.1.0", preview: true),
            release(budsy ? "1.6.2" : "3.2.1"),
        ].joined(separator: ",") + "]"
    }

    override func startLoading() {
        let url = request.url!
        let body: String
        switch url.absoluteString {
        case "https://api.github.com/repos/trycua/cua/git/matching-refs/tags/cua-driver-rs-v":
            body = #"[{"ref":"refs/tags/cua-driver-rs-v0.10.0"},{"ref":"refs/tags/cua-driver-rs-v0.88.1"},{"ref":"refs/tags/cua-driver-rs-v0.9.1"},{"ref":"refs/tags/cua-driver-rs-v0.99.0-rc1"}]"#
        case "https://api.github.com/repos/trycua/cua/releases/tags/cua-driver-rs-v0.88.1":
            body = #"""
            {"tag_name":"cua-driver-rs-v0.88.1","prerelease":true,"draft":false,"assets":[
            {"name":"cua-driver-rs-0.88.1-darwin-universal-binary.tar.gz","browser_download_url":"https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.88.1/cua-driver-rs-0.88.1-darwin-universal-binary.tar.gz"},
            {"name":"cua-driver-rs-0.88.1-darwin-universal.tar.gz","browser_download_url":"https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.88.1/cua-driver-rs-0.88.1-darwin-universal.tar.gz"}]}
            """#
        case "https://www.workbuddy.ai/v2/update?platform=workbuddy-darwin-arm64":
            body = #"{"version":"5.13.4.47406245","url":"https://download.workbuddystatic-intl.com/workbuddy/saas/darwin-arm64/WorkBuddy-darwin-arm64-5.13.4.47406245-82cc282b.zip","productVersion":"5.13.4.47406245","sha256hash":"6eac503f377bb25eb145b6a6ce878e2181a6b0b4138a15684c3c09d0eb223b99","timestamp":1798129445,"hash":"","name":"","supportsFastUpdate":false}"#
        case "https://www.workbuddy.ai/v2/update?platform=workbuddy-darwin-x64":
            body = #"{"version":"5.13.4.47406245","url":"https://download.workbuddystatic-intl.com/workbuddy/saas/darwin-x64/WorkBuddy-darwin-x64-5.13.4.47406245-82cc282b.zip","productVersion":"5.13.4.47406245","sha256hash":"ad6be9f42b79bcf0356175d9e936ebc584f76db2660f48c39941c29302dbe41d","timestamp":1798129445,"hash":"","name":"","supportsFastUpdate":false}"#
        case "https://fixtures.invalid/workbuddy-other":
            body = #"{"productVersion":"5.13.4.47406245","url":"https://download.workbuddystatic-intl.com.invalid/workbuddy/saas/darwin-arm64/WorkBuddy-darwin-arm64-5.13.4.47406245-82cc282b.zip"}"#
        case "https://dl.dbxio.com/releases/stable/latest.json", "https://dl.dbxio.com/releases/beta/latest.json",
             "https://fixtures.invalid/stable/dbx-beta-link", "https://fixtures.invalid/stable/dbx-older-build",
             "https://fixtures.invalid/stable/dbx-native", "https://fixtures.invalid/stable/dbx-intel":
            let stable = url.path.contains("/stable/")
            let native = url.lastPathComponent == "dbx-native"
            let build = native ? "0.6.85" : "0.6.85-beta.20261224.1"
            let arch = url.lastPathComponent == "dbx-intel" ? "x86_64" : "arm64"
            let version = stable ? "0.6.85" : build
            let channel = stable ? "stable" : "beta"
            let promotion = stable && !native ? #""promoted_from":"\#(build)","is_promoted":true"# : #""is_promoted":false"#
            let note = stable ? "Improved query editing" : "Preview connection filters"
            let archiveChannel = url.lastPathComponent == "dbx-beta-link" ? "beta" : channel
            let archiveBuild = url.lastPathComponent == "dbx-older-build" ? "0.6.85-beta.20261223.1" : build
            body = #"""
            {"channel":"\#(channel)","version":"\#(version)","release_tag":"v\#(version)",\#(promotion),
             "notes":"## Changes\n- \#(note)",
             "platforms":{"darwin-x86_64":{"url":"https://fixtures.invalid/intel"},
             "darwin-aarch64":{"url":"https://dl.dbxio.com/releases/\#(archiveChannel)/v\#(version)/DBX_\#(archiveBuild)_\#(arch).app.tar.gz?v=v\#(version)"}}}
            """#
        case "https://api.github.com/repos/DEEIX-AI/Winc/releases?per_page=40":
            body = #"""
            [{"tag_name":"v0.3.1031-nightly.3","draft":false,"prerelease":true,"body":"- Nightly only."},
             {"tag_name":"v0.3.1030","draft":false,"prerelease":false,"published_at":"2026-12-21T00:00:00Z","body":"- Open the worktree picker."}]
            """#
        case "https://dldir1.qq.com/weixin/mac/mac-release.xml":
            body = """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><sparkle:version>270861</sparkle:version><sparkle:shortVersionString>4.2.2.13</sparkle:shortVersionString>
            <enclosure url="https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.2.2.13_270861.dmg?t=1"/></item>
            <item><sparkle:version>268853</sparkle:version><sparkle:shortVersionString>4.1.10.53</sparkle:shortVersionString>
            <enclosure url="https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.10.53_39917.dmg"/></item>
            <item><sparkle:version>270861</sparkle:version><sparkle:shortVersionString>4.2.2.12</sparkle:shortVersionString>
            <enclosure url="https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.2.2.14_270865.dmg"/></item>
            </channel></rss>
            """
        case "https://www.codebuddy.cn/v2/update?platform=ide-darwin-arm64":
            body = #"{"version":"5.1.0.46905490","url":"https://download.codebuddy.cn/aiide/darwin-arm64/WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490","sha256hash":""}"#
        case "https://fixtures.invalid/legacy":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-arm64/CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip","productVersion":"5.0.0.45707234","sha256hash":"05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c"}"#
        case "https://fixtures.invalid/sibling":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-arm64/WorkBuddy-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490"}"#
        case "https://fixtures.invalid/intel":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-x64/WorkBuddyCode-darwin-x64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490"}"#
        case let address where address.hasPrefix("https://fixtures.invalid/cape-sha/"):
            // The last path components carry the digests of the ZIPs made by the probe.
            let digests = url.pathComponents.suffix(2)
            body = #"""
            {"version":"0.3.13","minimum_system":"26.0",
             "variants":{"arm64":{"url":"https://cdn.cape.so/mac/Cape-0.3.13-arm64.zip","sha256":"\#(digests.first!)"},
                         "x86_64":{"url":"https://cdn.cape.so/mac/Cape-0.3.13-x86_64.zip","sha256":"\#(digests.last!)"}}}
            """#
        case "https://cdn.cape.so/mac/latest.json", "https://fixtures.invalid/cape-digest",
             "https://fixtures.invalid/cape-url", "https://fixtures.invalid/cape-no-url",
             "https://fixtures.invalid/cape-new-floor":
            let feed = #"""
            {"version":"0.3.13","minimum_system":"26.0","date":"2026-12-22T15:52:52Z",
             "variants":{"arm64":{"url":"https://cdn.cape.so/mac/Cape-0.3.13-arm64.zip","sha256":"\#(String(repeating: "b", count: 64))"},
                         "x86_64":{"url":"https://cdn.cape.so/mac/Cape-0.3.13-x86_64.zip","sha256":"\#(String(repeating: "c", count: 64))"}},
             "url":"https://cdn.cape.so/mac/Cape-0.3.13.zip","sha256":"\#(String(repeating: "a", count: 64))"}
            """#
            switch url.lastPathComponent {
            case "cape-digest": body = feed.replacingOccurrences(of: String(repeating: "b", count: 64), with: "")
            case "cape-url": body = feed.replacingOccurrences(of: "-arm64.zip", with: "-x86_64.zip")
            case "cape-no-url":
                body = feed.replacingOccurrences(of: #""url":"https://cdn.cape.so/mac/Cape-0.3.13-arm64.zip","#, with: "")
            case "cape-new-floor": body = feed.replacingOccurrences(of: "26.0", with: "27.1")
            default: body = feed
            }
        case "https://release.gitkraken.com/darwin-arm64/RELEASES?v=0.0.0&darwin=24.0.0":
            body = #"{"name":"12.8.0","url":"https://api.gitkraken.dev/releases/production/darwin/arm64/12.8.0/GitKraken-v12.8.0.zip"}"#
        case "https://cdn-updates.orbstack.dev/arm64/appcast.new.xml":
            // Distinct versions make a match in the wrong item observable.
            body = """
            <item>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_arm64.dmg" />
              <sparkle:deltas><enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack25366-25365.delta" /></sparkle:deltas>
              <sparkle:channel>canary</sparkle:channel>
            </item>
            <item>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.6_22000_arm64.dmg" />
              <sparkle:channel>stable</sparkle:channel>
            </item>
            <item>
              <sparkle:channel>beta</sparkle:channel>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.7_23000_arm64.dmg" />
            </item>
            <item>
              <sparkle:channel>stable</sparkle:channel>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.5_21124_arm64.dmg" />
            </item>
            """
        case "https://fixtures.invalid/orbstack":
            body = """
            <item>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v3.0.0_30000_arm64.dmg" />
              <sparkle:channel>beta</sparkle:channel>
            </item>
            <item>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_x64.dmg" />
              <sparkle:channel>canary</sparkle:channel>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack25366-25365.delta" />
            </item>
            <item>
              <sparkle:channel>stable</sparkle:channel>
              <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.5_21124_arm64.dmg" />
            </item>
            """
        case "https://release.uniclipboard.app/v1/desktop/stable.json":
            body = #"""
            {
              "product": "desktop",
              "channel": "stable",
              "version": "2.7.0",
              "buildNumber": "9",
              "artifacts": [
                {
                  "platform": "darwin-amd64",
                  "format": "app.tar.gz",
                  "downloadUrl": "https://release.uniclipboard.app/artifacts/desktop/2.7.0/build.9/uniclipboard-2.7.0-build.9-darwin-amd64.app.tar.gz",
                  "updater": true,
                  "size": 65406890,
                  "signature": "n1gLGCOUfJCKf/il99RW23Xr9fG+AD/ux/kJCBBntF8NAxcJnI2fzagMZBd2LQPvt2ZgG15n8N9j5UQnvso8Cw==",
                  "sha256": "945e3159e4dbe285ebb239233c157ef4d50459b0e8edc8262387075c46945096"
                },
                {
                  "platform": "darwin-arm64",
                  "format": "app.tar.gz",
                  "downloadUrl": "https://release.uniclipboard.app/artifacts/desktop/2.7.0/build.9/uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz",
                  "updater": true,
                  "size": 60172797,
                  "signature": "NtPsF7twx5eEN5aoFcbqdmzpchyd9gttTeZKpIkSy6eYlzMyER7OJ8Uhh4tQ6fNZMhvpENLNC4G2Uz6Ae+qFAg==",
                  "sha256": "e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7"
                }
              ]
            }
            """#
        case "https://release.uniclipboard.app/v1/desktop/alpha.json":
            body = #"""
            {
              "product": "desktop",
              "channel": "alpha",
              "version": "2.8.0",
              "buildNumber": "2",
              "artifacts": [
                {
                  "platform": "darwin-amd64",
                  "format": "app.tar.gz",
                  "downloadUrl": "https://release.uniclipboard.app/artifacts/desktop/2.8.0/build.2/uniclipboard-2.8.0-build.2-darwin-amd64.app.tar.gz",
                  "updater": true,
                  "size": 65613755,
                  "signature": "uvrA6zm7fTZM/2rPtv172/hN+A7kZu3X5mrwkblcNQig8aNS3g1ENAR5suzFQzMqbKPFSIt+w3wj8xqEk7XbCA==",
                  "sha256": "9546defc845c1d553ab7f9c02d6eaaf288cd8e14a74044d25b0f56d1fe6decbd"
                },
                {
                  "platform": "darwin-arm64",
                  "format": "app.tar.gz",
                  "downloadUrl": "https://release.uniclipboard.app/artifacts/desktop/2.8.0/build.2/uniclipboard-2.8.0-build.2-darwin-arm64.app.tar.gz",
                  "updater": true,
                  "size": 60373602,
                  "signature": "NddbxP6jPLALyRD0LMZKe+v7YcqtHfqkCqX/bxVNECYx+1S2fVPeGZtRSsS0n/5Eh45u1ALi8+snO7qzV6aeCQ==",
                  "sha256": "29a73765e371e1857377e287feb0aab00f8cea6cebf6f762085a58fc7c478054"
                }
              ]
            }
            """#
        case "https://api.github.com/repos/xishang0128/sparkle/releases/latest":
            body = #"{"tag_name":"1.26.11","draft":false,"prerelease":false,"assets":[]}"#
        case "https://api.github.com/repos/cxasm/notepad--/releases/latest":
            body = #"{"tag_name":"notepad-v3.9.3","draft":false,"prerelease":false,"assets":[]}"#
        case "https://api.github.com/repos/Auto-Plugin/milkup/releases/latest":
            body = #"{"tag_name":"v1.0.18","draft":false,"prerelease":false,"assets":[]}"#
        case "https://api.github.com/repos/vedatkilic/budsy/releases?per_page=40":
            body = Self.macReleases(budsy: true)
        case "https://api.github.com/repos/git-tree-app/gittree/releases?per_page=40":
            body = Self.macReleases(budsy: false)
        case "https://api.github.com/repos/deskflow/deskflow/releases/latest",
             "https://api.github.com/repos/deskflow/deskflow/releases?per_page=20":
            func release(_ tag: String, file: String, count: Int = 1, preview: Bool = false) -> String {
                let name = "deskflow-\(file)-macos-arm64.dmg"
                let link = "https://github.com/deskflow/deskflow/releases/download/\(tag)/\(name)"
                let asset = #"{"name":"\#(name)","browser_download_url":"\#(link)"}"#
                let assets = Array(repeating: asset, count: count).joined(separator: ",")
                return #"{"tag_name":"\#(tag)","draft":false,"prerelease":\#(preview),"assets":[\#(assets)]}"#
            }
            let stale = release("v1.28.0", file: "1.24.0")
            body = url.lastPathComponent == "latest" ? stale : "[" + [
                stale, release("continuous", file: "continuous", preview: true),
                release("v1.30.0", file: "1.30.0", preview: true),
                release("v1.29.0", file: "1.29.0", count: 2),
                release("v1.25.0", file: "1.25.0"), release("v1.27.0", file: "1.27.0")
            ].joined(separator: ",") + "]"
        case "https://fixtures.invalid/beta":
            body = #"{"name":"12.9.0-beta.1"}"#
        default:
            body = #"{"name":"12.7.0"}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

// A page of previews triggers the alternate endpoint. Only Git Tree's
// response there establishes that the release is public.
private final class MacImageFallback: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let budsy = url.path.contains("/budsy/")
        let body: String
        if url.lastPathComponent == "latest" {
            body = budsy
                ? RecipeResponse.macRelease("1.6.2", budsy: true).replacingOccurrences(of: #""draft":false,"#, with: "")
                : RecipeResponse.macRelease("3.2.1", budsy: false)
        } else {
            body = "[" + RecipeResponse.macRelease("5.0.0", budsy: budsy, preview: true) + "]"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

// Omaha assigns a new group to each unrecognized request. Delay delivery
// so two independent clients have a chance to race on the same state file.
private final class GeminiResponse: URLProtocol, @unchecked Sendable {
    private static let requests = Mutex<[String]>([])
    static func takeRequests() -> [String] {
        requests.withLock { sent in
            defer { sent.removeAll() }
            return sent
        }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let envelope = json["request"] as? [String: Any],
              let app = (envelope["app"] as? [[String: Any]])?.first,
              let cohort = app["cohort"] as? String else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let assigned = Self.requests.withLock { sent in
            sent.append(cohort)
            return cohort == "1:rollout:" || sent.count == 1 ? "1:rollout:" : "1:prod:"
        }
        let version = assigned == "1:rollout:" ? "1.135.1.1291" : "1.131.4.1198"
        let body = #"""
        {"response":{"app":[{"cohort":"\#(assigned)","updatecheck":{"urls":{"url":[{"codebase":"https://dl.google.com/release2/gemini/"}]},"manifest":{"version":"\#(version)","packages":{"package":[{"name":"Gemini-\#(version).dmg","hash_sha256":"\#(String(repeating: "a", count: 64))"}]}}}}]}}
        """#
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(150)) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

public enum RecipeProbe {
    private enum Failure: Error { case mismatch(String) }
    private static func check(_ ok: Bool, _ name: String) throws {
        guard ok else { throw Failure.mismatch(name) }
    }

    private static func raycastNotes() async throws {
        let id = "com.raycast.macos"
        let app = InstalledApp(
            name: "Raycast", bundleID: id, shortVersion: "1.99.0", buildVersion: "0",
            path: URL(fileURLWithPath: "/Applications/Raycast.app"), isMASApp: false, sparkleFeedURL: nil)
        func selected(_ version: String) throws -> ChangelogRecipe {
            let remote = RemoteVersion(shortVersion: version, version: nil, downloadURL: nil, sourceName: "Vendor")
            let row = UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
            guard let recipe = ChangelogRecipeSelection.recipe(for: row) else { throw Failure.mismatch("Raycast target") }
            return recipe
        }
        let v1 = try selected("1.104.39")
        let v2 = try selected("2.18.0.0")
        let fallback = VendorProbeRegistry.recipes.first { $0.bundleID == id && $0.variant == "v1" }
        try check(v1.source.absoluteString == "https://www.raycast.com/changelog/macos/1-104-0"
                  && fallback?.changelogURL == v1.source && v2.source.absoluteString == "https://www.raycast.com/changelog",
                  "Raycast article and web links")
        func article(_ version: String, _ heading: String) -> String {
            #"<article><span id="\#(version)"></span><span class="p4g-ca_changelogDate">December 16, 2025</span><div class="markdown p4g-ca_changelogBody"><h2>\#(heading)</h2></div></article>"#
        }
        let foreign = article("2.18", "Agents") + article("0.71", "Beta")
        guard let other = ChangelogExtractor.extract(from: foreign, using: v2),
              let notes = ChangelogExtractor.extract(from: foreign + article("1.104.0", "Wrapped"), using: v1)
        else { throw Failure.mismatch("Raycast notes") }
        try check(other.entries.map(\.version) == ["2.18", "0.71"] &&
                  ChangelogExtractor.extract(from: foreign, using: v1) == nil &&
                  notes.entries.map(\.version) == ["1.104.0"] && notes.entries.first?.items == ["Wrapped"],
                  "Raycast versions and headings")
        print("CASE raycast-release-article")

        let directory = URL.applicationSupportDirectory.appending(path: "raycast-cache")
        let key = ChangelogDiskCache.Key(bundleID: id, channel: "default", version: "1.104.39")
        await ChangelogDiskCache(directory: directory).set(other, for: key)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard files.count == 1, let file = files.first,
              var stored = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        else { throw Failure.mismatch("Raycast cache entry") }
        stored["parserGeneration"] = 30
        try JSONSerialization.data(withJSONObject: stored).write(to: file)
        let reopened = ChangelogDiskCache(directory: directory)
        try check(await reopened.get(for: key) == nil, "Raycast stale v2 notes")
        await reopened.set(notes, for: key)
        try check(await ChangelogDiskCache(directory: directory).get(for: key) == notes, "Raycast fresh v1 notes")
        print("CASE raycast-cached-notes")
    }

    private static func winc(_ session: URLSession) async throws {
        let id = "com.deeix.winc"
        let monitors = AuditedUpdateFeeds.entries.filter { $0.bundleID == id }
        try check(monitors.count == 2, "Winc feed count")
        for (channel, path, version, key) in [
            (ReleaseChannel.stable, "", "0.3.978", "pDwr7YaErUmEOeCdhnTiUuSiYrbtcE2Ty0on+1b1VVA="),
            (.nightly, "nightly/", "0.3.1031-nightly.2", "C+9eRFvSVtBx1CQOu+XzK678WCBsLhron9uq/wfgPwE=")
        ] {
            let prefix = "https://winc.si/releases/\(path)appcast-macos-"
            try check(monitors.contains {
                $0.app.releaseChannel == channel && $0.signedFeedPublicKey == key &&
                $0.app.sparkleFeedURL?.absoluteString == prefix + "arm64.xml"
            }, "Winc signed monitor")
            for arch in ["arm64", "x86_64"] {
                let detected = ReleaseChannel.detect(
                    name: "winc", bundleID: id, keystoneChannel: nil, version: version,
                    sparkleFeedURL: prefix + arch + ".xml")
                try check(detected == channel, "Winc installed channel")
                let recipe = ChangelogRecipeRegistry.recipe(forBundleID: id, channel: detected, version: version)
                if channel == .nightly {
                    try check(recipe == nil, "Nightly inherited stable notes")
                } else {
                    guard let recipe,
                          let notes = await ChangelogService.loadUncached(recipe, feedPage: nil, session: session)
                    else { throw Failure.mismatch("Winc missing release notes") }
                    try check(notes.entries.map(\.version) == ["0.3.1030"], "Winc stable notes")
                }
            }
        }
        print("CASE winc-stable-notes")
        print("CASE winc-nightly-isolation")
        print("CASE winc-signed-monitors")
    }

    private static func gemini() async throws {
        guard let recipe = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "com.google.GeminiMacOS" })
        else { throw Failure.mismatch("Gemini recipe") }
        for initial in ["", "1:stale:"] {
            let file = URL.applicationSupportDirectory.appending(path: UUID().uuidString)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [GeminiResponse.self]
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            func source() -> VendorProbeSource {
                VendorProbeSource(session: session, echoedFields: EchoedFieldStore(fileURL: file))
            }
            let app = source(), cli = source()
            if !initial.isEmpty {
                await app.echoedFields?.record(initial, for: recipe.recipeID)
            }
            async let first = app.probeDiagnostic(recipe)
            async let second = cli.probeDiagnostic(recipe)
            let pair = await [first, second]
            let recheck = await source().probeDiagnostic(recipe)
            for outcome in pair + [recheck] {
                try check(outcome.remote?.shortVersion == "1.135.1.1291" &&
                          outcome.remote?.downloadURL?.lastPathComponent == "Gemini-1.135.1.1291.dmg", "Gemini offer")
            }
            try check(GeminiResponse.takeRequests() == [initial, "1:rollout:", "1:rollout:"], "Gemini reassignment")
        }
        print("CASE gemini-overlapping-checks")
    }

    public static func run() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecipeResponse.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = VendorProbeSource(session: session)
        guard let i4 = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "cn.i4Tools.mac" }),
              case .redirectFilename = i4.mode, !i4.followRedirects, i4.install == nil,
              i4.url.absoluteString == "https://url.i4.cn/FFRBr2aa" else { throw Failure.mismatch("i4Tools") }
        for (host, arch, expected) in [
            ("d-updater2.i4.cn", "arm64", "9.16.003"), ("d-updater.i4.cn", "arm64", "9.16.003"),
            ("d-updater2.i4.cn", "x64", nil), ("d-updater2.i4.cn.invalid", "arm64", nil)
        ] {
            let target = "https://\(host)/i4tools9/download/macos/\(arch)/i4Tools_v9.16.003_\(arch).dmg"
            try check(VendorProbeRecipe.extractVersion(from: target, pattern: i4.versionPattern) == expected, host)
        }
        print("CASE i4tools-detection-only")
        try await gemini()
        try await CompositorCoreProbe.checkClaudeRollout()
        try await CompositorCoreProbe.checkBaiduArchive()
        try await CompositorCoreProbe.checkWeChat(session)
        try await CompositorCoreProbe.checkCape(session)
        try await raycastNotes()
        try await winc(session)
        let international = VendorProbeRegistry.recipes.filter { $0.bundleID == "com.workbuddy.workbuddy-ai" }
        for (arch, digest) in [
            ("arm64", "6eac503f377bb25eb145b6a6ce878e2181a6b0b4138a15684c3c09d0eb223b99"),
            ("x64", "ad6be9f42b79bcf0356175d9e936ebc584f76db2660f48c39941c29302dbe41d")
        ] {
            guard let recipe = international.first(where: { $0.variant == arch }) else { throw Failure.mismatch(arch) }
            let offer = await source.probeDiagnostic(recipe).remote
            try check(offer?.shortVersion == "5.13.4" && offer?.vendorInstallerKind == .zip &&
                      offer?.expectedSHA256 == digest && offer?.downloadURL?.absoluteString ==
                      "https://download.workbuddystatic-intl.com/workbuddy/saas/darwin-\(arch)/WorkBuddy-darwin-\(arch)-5.13.4.47406245-82cc282b.zip", arch)
        }
        print("CASE workbuddy-intl-zips")
        guard let arm = international.first(where: { $0.variant == "arm64" }) else { throw Failure.mismatch("arm64") }
        for url in ["https://fixtures.invalid/workbuddy-other", "https://www.workbuddy.ai/v2/update?platform=workbuddy-darwin-x64"] {
            let decoy = await source.probeDiagnostic(arm.with(url: URL(string: url)!))
            try check(decoy.remote?.shortVersion == "5.13.4" && decoy.remote?.vendorInstallerKind == nil, url)
        }
        print("CASE workbuddy-intl-reject-decoys")
        try await desktopReleases(session, source)
        try await CompositorCoreProbe.checkDBX(source)
        guard let cn = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "com.tencent.codebuddycn" && $0.channel == .stable }),
              let git = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "com.axosoft.gitkraken" && $0.channel == .stable })
        else { throw Failure.mismatch("stable probes") }
        let renamed = await source.probeDiagnostic(cn)
        try check(renamed.remote?.version == "5.1.0.46905490" &&
                  renamed.remote?.shortVersion == "5.1.0" &&
                  renamed.remote?.downloadURL?.lastPathComponent == "WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip" &&
                  renamed.remote?.vendorInstallerKind == .zip && renamed.remote?.expectedSHA256 == nil &&
                  renamed.warnings.contains(.checksumPatternNoMatch), "renamed ZIP")
        print("CASE codebuddy-renamed-zip")
        let legacy = await source.probeDiagnostic(cn.with(url: URL(string: "https://fixtures.invalid/legacy")!))
        try check(legacy.remote?.downloadURL?.lastPathComponent == "CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip" &&
                  legacy.remote?.expectedSHA256 == "05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c", "legacy ZIP")
        for name in ["sibling", "intel"] {
            let result = await source.probeDiagnostic(cn.with(url: URL(string: "https://fixtures.invalid/\(name)")!))
            try check(result.remote?.shortVersion == "5.1.0" && result.remote?.vendorInstallerKind == nil, name)
        }
        print("CASE codebuddy-legacy-and-decoys")
        let release = await source.probeDiagnostic(git)
        try check(release.remote?.shortVersion == "12.8.0" &&
                  release.remote?.downloadURL?.absoluteString == "https://api.gitkraken.dev/releases/production/darwin/arm64/12.8.0/GitKraken-v12.8.0.zip", "Squirrel release")
        let beta = await source.probeDiagnostic(git.with(url: URL(string: "https://fixtures.invalid/beta")!))
        try check(beta.remote == nil && beta.failure != nil, "prerelease")
        print("CASE gitkraken-stable-query")

        for (track, version, build) in [
            (ReleaseChannel.canary, "2.3.0", "25366"), (.stable, "2.2.6", "22000"), (.beta, "2.2.7", "23000")
        ] {
            guard let recipe = VendorProbeRegistry.recipes.first(where: {
                $0.bundleID == "dev.kdrag0n.MacVirt" && $0.channel == track
            }) else { throw Failure.mismatch("missing OrbStack \(track)") }
            let result = await source.probeDiagnostic(recipe)
            let expected = "https://cdn-updates.orbstack.dev/arm64/OrbStack_v\(version)_\(build)_arm64.dmg"
            try check(result.remote?.shortVersion == version && result.remote?.downloadURL?.absoluteString == expected &&
                      result.remote?.vendorInstallerKind == .dmg, "OrbStack \(track) version and DMG")
            guard let remote = result.remote, remote.version == build, let number = Int(build) else {
                throw Failure.mismatch("OrbStack channel build")
            }
            func installed(_ marketing: String, _ local: Int) -> InstalledApp {
                InstalledApp(name: "OrbStack", bundleID: recipe.bundleID, shortVersion: marketing,
                             buildVersion: String(local), path: URL(fileURLWithPath: "/Applications/OrbStack.app"),
                             isMASApp: false, sparkleFeedURL: nil, releaseChannel: track)
            }
            try check(remote.requiresExactPackageVersion, "OrbStack requires matching package versions")
            let previous = installed(version, number - 1)
            try check(UpdateChecker.evaluate(installed: installed("2.1.0", 30000), remote: remote)
                      == .updateAvailable(latest: "\(version) (\(build))"), "OrbStack newer marketing version")
            try check(UpdateChecker.evaluate(installed: previous, remote: remote)
                      == .updateAvailable(latest: "\(version) (\(build))"), "OrbStack newer build")
            try check(UpdateChecker.reachedInstallTarget(installed: previous, remote: remote) == false,
                      "OrbStack old build still on disk")
            for copy in [installed(version, number), installed(version, number + 1), installed("3.0.0", 1)] {
                try check(UpdateChecker.evaluate(installed: copy, remote: remote) == .upToDate,
                          "OrbStack equal build or downgrade")
            }
            try check(UpdateChecker.reachedInstallTarget(installed: installed(version, number), remote: remote) == true,
                      "OrbStack target reached")
            if track == .canary {
                try CompositorCoreProbe.checkOrbStackPackage(remote)
                let invalid = await source.probeDiagnostic(recipe.with(url: URL(string: "https://fixtures.invalid/orbstack")!))
                try check(invalid.remote == nil && invalid.failure != nil, "OrbStack borrowed a sibling or non-arm64 installer")
            }
        }
        print("CASE orbstack-build-update")
        print("CASE orbstack-item-order")
        print("CASE orbstack-channel-isolation")

        for (id, heading, older, detected) in [
            ("com.macpaw.CleanMyMac5", "5.7.7", "5.7.6", "5.8.0"),
            ("com.bytedance.inputmethod.doubaoime", "1.1.3", "1.1.2", "1.2.1"),
            ("com.anthropic.claudefordesktop", "19.56994.1", "19.28495.0", "20.3155.1"),
            ("notion.id", "7.46.0", "7.45.0", "7.48.0"),
            ("com.mongodb.compass", "1.53.4", "1.53.3", "1.54.1")
        ] {
            guard let recipe = ChangelogRecipeRegistry.recipe(forBundleID: id) else { throw Failure.mismatch(id) }
            for version in [heading, older] {
                let entry = try CompositorCoreProbe.decodedHeading(recipe, version: version)
                let warning = Verify.changelogLagWarning(recipe, entry: entry, detected: detected)
                try check(entry == version && (warning == nil) == (version == heading), id)
            }
        }
        print("CASE exact-changelog-lag")
        print("CASE verified-notes-headings")
        guard let typeless = ChangelogRecipeRegistry.recipe(forBundleID: "now.typeless.desktop") else {
            throw Failure.mismatch("Typeless")
        }
        try check(Verify.changelogLagWarning(typeless, entry: "2.12.0", detected: "2.17.0") != nil &&
                  Verify.changelogLagWarning(typeless, entry: "2.17.0", detected: "2.17.0") == nil,
                  "Typeless old heading")
        print("CASE typeless-resumes-lag-checks")

        for (id, domain, key) in [
            ("com.itsytv.app", "itsytv.app", "PyW56wd83Q4gEUVYTq1FHfclHB5ecekBPUeoos0TQdc="),
            ("com.nickustinov.itsypad", "itsypad.app", "V6gzc4O3+xXui/9vWzPjQDevwkeuaRgiog28aCB9EHc=")
        ] {
            let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == id }
            guard entries.count == 1, let entry = entries.first else { throw Failure.mismatch(id) }
            try check(entry.recipeID == "sparkle:\(id):stable" && entry.app.releaseChannel == .stable &&
                      entry.app.sparkleFeedURL?.absoluteString == "https://\(domain)/appcast.xml" &&
                      entry.app.sparkleEdPublicKey == key, id)
        }
        print("CASE itsy-sparkle-stable")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode(InstallIdentities.self, from: Data(recipeIdentityJSON.utf8))
        for (id, first, team, key) in [
            ("github:qiudaomao/Retty:stable", "0.1.9", "SGZE33W2XX", nil as String?),
            ("github:nickustinov/itsytv-macos:stable", "1.6.2", "R892A93W42", "PyW56wd83Q4gEUVYTq1FHfclHB5ecekBPUeoos0TQdc="),
            ("github:nickustinov/itsypad-macos:stable", "1.18.0", "R892A93W42", "V6gzc4O3+xXui/9vWzPjQDevwkeuaRgiog28aCB9EHc=")
        ] {
            guard let record = records.entries[id] else { throw Failure.mismatch(id) }
            try check(record.firstSeenVersion == first && record.teamIdentifier == team &&
                      record.sparklePublicKey == key, id)
            var drift = record
            drift.teamIdentifier = nil
            try check(!InstallIdentities.changes(from: record, to: drift).isEmpty, "Team drift")
            if let key, let bundle = record.bundleIdentifier {
                guard let monitor = records.entries["sparkle:\(bundle):stable"] else { throw Failure.mismatch(id) }
                try check(monitor.sparklePublicKey == key &&
                          InstallIdentities.changes(from: record, to: monitor).isEmpty, id)
                drift = record
                drift.sparklePublicKey = nil
                try check(!InstallIdentities.changes(from: record, to: drift).isEmpty, "key drift")
            }
        }
        print("CASE installer-identity-continuity")

        let live = InstallVerify.liveRecipeIDs()
        let go = "vendor:app.getmoshi.desktop:stable"
        let tauri = "vendor:app.getmoshi.desktop.tauri:stable"
        let baseline = try decoder.decode(Baseline.self, from: Data(inventoryBaselineJSON.utf8))
        try check(live.contains(go) && !live.contains(tauri) &&
                  baseline.entries["install:" + go] != nil && baseline.entries["install:" + tauri] == nil &&
                  records.entries[go]?.teamIdentifier == "FL442366Y7" && records.entries[tauri] == nil,
                  "Moshi Go migration")
        try check(InstallVerify.missingInventoryItems(
            identityIDs: Set(records.entries.keys), baselineIDs: Set(baseline.entries.keys),
            live: live, only: ["app.getmoshi.desktop"]).isEmpty, "Moshi orphan")
        print("CASE moshi-migration-inventory")
        let sogou = "vendor:com.sogou.inputmethod.sogou:stable"
        try check(!live.contains(sogou) && records.entries[sogou] == nil &&
                  baseline.entries["install:" + sogou] == nil &&
                  VendorProbeRegistry.recipes.contains { $0.recipeID == sogou && $0.install == nil },
                  "Sogou detection without installer")
        print("CASE sogou-manual-inventory")

        let nodaKey = "y35yAT45nOPHTEkzdXLCeBbDmhIWHQLarFlMRaMUOVA="
        let kuvoKey = "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4="
        let royalKey = "48ZqGC3v4p507RvAi3q5V02dh3GyoLF7VAuFqN1qTdA="
        let mixed = "https://github.com/serhatandic/kuvo-code/releases/latest/download/appcast.xml"
        let royal = "https://royaltsx-v26.royalapps.com/app/updates"
        let feeds: [(String, String, String?, Bool)] = [
            ("sparkle:app.noda.mac:stable", "https://woodui.com/noda/appcast.xml", nodaKey, false),
            ("sparkle:run.kuvo.code:stable", mixed, kuvoKey, false),
            ("sparkle:run.kuvo.code:beta", mixed, kuvoKey, true),
            ("sparkle:run.kuvo.code:beta:beta-feed", "https://github.com/serhatandic/kuvo/releases/download/beta/appcast.xml", kuvoKey, true),
            ("sparkle:com.lemonmojo.RoyalTSX.App:stable", "https://royaltsx-v6.royalapps.com/updates_stable", nil, false),
            ("sparkle:com.lemonmojo.RoyalTSX.App:stable:v26", royal, royalKey, false),
            ("sparkle:com.lemonmojo.RoyalTSX.App:beta", royal, royalKey, true)
        ]
        let targets = InstallVerify.auditedTargets(only: ["app.noda.mac", "run.kuvo.code", "com.lemonmojo.RoyalTSX.App"])
        try check(Set(targets.map(\.recipeID)) == Set(feeds.map { $0.0 }) &&
                  live.contains("github:woodti/noda:stable") &&
                  GitHubReleaseRegistry.rules.contains {
                      $0.recipeID == "github:woodti/noda:stable" && $0.bundleID == "app.noda.mac" && $0.installAssetPattern != nil
                  }, "installer inventory")
        for (id, url, key, beta) in feeds {
            guard let app = AuditedUpdateFeeds.entries.first(where: { $0.recipeID == id })?.app else { throw Failure.mismatch(id) }
            try check(app.sparkleFeedURL?.absoluteString == url && app.sparkleEdPublicKey == key &&
                      app.releaseChannel == (beta ? .beta : .stable) && app.sparkleChannelNames == (beta ? ["beta"] : []), id)
        }
        print("CASE signed-feed-generations")
        for (id, bundle, first, date, team, key) in [
            ("github:woodti/noda:stable", "app.noda.mac", "0.1.7", "2026-12-14T03:38:22Z", "T4M23V77V6", nodaKey),
            ("sparkle:run.kuvo.code:beta", "run.kuvo.code", "0.8.0-beta.1", "2026-11-15T13:07:26Z", "C8Y523R7T5", kuvoKey)
        ] {
            guard let record = records.entries[id] else { throw Failure.mismatch(id) }
            try check(record.firstSeenVersion == first && record.teamIdentifier == team &&
                      record.signedIdentifier == bundle && record.bundleIdentifier == bundle &&
                      ISO8601DateFormatter().string(from: record.firstSeenAt) == date &&
                      record.architectures == ["arm64"] && record.sparklePublicKey == key, id)
            var drift = record
            drift.sparklePublicKey = nil
            try check(!InstallIdentities.changes(from: record, to: drift).isEmpty, id)
        }
        print("CASE noda-kuvo-continuity")
    }
}

extension RecipeProbe {
    private static func desktopReleases(_ session: URLSession, _ vendor: VendorProbeSource) async throws {
        let github = GitHubReleasesSource(token: "fixture", session: session)
        let settings = Settings(
            updateSettings: UpdateSettings(appStoreUpdateStrategy: .full, vendorInstallPolicy: .deferWhenRunning,
                                           allowsDigestOnlyInstalls: true),
            ignoredKeys: [], skippedVersions: [:], customScanPaths: [], maxConcurrency: 1,
            testFlightDetection: .off, keepBackups: true, githubToken: nil, alcove: nil)
        let env = InstallEnvironment(isHelperEnabled: false, runningAppPaths: [], stagedSelfUpdates: [:])
        func copy(_ id: String, _ version: String, _ build: String? = nil,
                  _ track: ReleaseChannel = .stable) -> InstalledApp {
            InstalledApp(name: id, bundleID: id, shortVersion: version, buildVersion: build,
                         path: URL(fileURLWithPath: "/Applications/Fixture.app"), isMASApp: false,
                         sparkleFeedURL: nil, releaseChannel: track, channelIsAuthoritative: true)
        }
        let driver = copy("com.trycua.driver", "0.88.0")
        guard let stable = try await github.latestVersion(for: driver),
              stable.shortVersion == "0.88.1", stable.vendorInstallerKind == .tarGz,
              stable.downloadURL?.lastPathComponent == "cua-driver-rs-0.88.1-darwin-universal.tar.gz",
              case .updateAvailable = UpdateChecker.evaluate(installed: driver, remote: stable)
        else { throw Failure.mismatch("Cua stable app archive") }
        print("CASE cua-stable-tags")
        for (id, old, new, reason) in [
            ("sparkle.app", "1.26.10", "1.26.11", "unsigned"),
            ("www.itdp.cn", "3.9.1", "3.9.3", "failed signature verification"),
            ("com.auto-plugin.milkup", "1.0.17", "1.0.18", "failed signature verification")
        ] {
            let app = copy(id, old)
            guard let offer = try await github.latestVersion(for: app),
                  offer.shortVersion == new, offer.requiresManualInstaller, offer.vendorInstallerKind == nil,
                  offer.pageURL?.host == "github.com",
                  case .updateAvailable = UpdateChecker.evaluate(installed: app, remote: offer) else {
                throw Failure.mismatch(id)
            }
            let result = UpdateResult(app: app, remote: offer, status: .updateAvailable(latest: new))
            guard case .refuse(let why, nil) = Install.classify(result, settings: settings, environment: env),
                  why.contains(reason) else { throw Failure.mismatch("manual refusal for " + id) }
        }
        let rolling = GitHubReleaseRegistry.rules.first { $0.bundleID == "sparkle.app" }
        try check(rolling.map { VendorProbeRecipe.extractVersion(from: "rolling", pattern: $0.versionPattern) == nil } == true,
                  "rolling accepted")
        print("CASE desktop-manual-releases")
        for (id, installed, latest, archive) in [
            ("com.nivorbit.budsy", "1.6.1", "1.6.2", "Budsy-1.6.2.dmg"),
            ("com.nivorbit.budsapp", "1.2.1", "1.6.2", ""),
            ("com.nivorbit.galaxybuds", "1.4.2", "1.6.2", ""),
            ("com.eslamfaisal.opengittree", "3.2.0", "3.2.1", "Git-Tree_3.2.1_universal.dmg")
        ] {
            let app = copy(id, installed)
            let budsy = id.hasPrefix("com.nivorbit.")
            guard let remote = try await github.latestVersion(for: app),
                  remote.shortVersion == latest,
                  UpdateChecker.evaluate(installed: app, remote: remote) == .updateAvailable(latest: latest)
            else { throw Failure.mismatch("wrong stable release for \(id)") }
            try await CompositorCoreProbe.checkNotes(app, remote, session: session,
                                                     versions: [latest, budsy ? "1.6.1" : "2.2.8"], item: "Update \(latest)")
            let row = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: latest))
            if archive.isEmpty {
                guard case .refuse = Install.classify(row, settings: settings, environment: env)
                else { throw Failure.mismatch("legacy copy became installable") }
                try check(remote.requiresManualInstaller && remote.vendorInstallerKind == nil &&
                          remote.downloadURL?.absoluteString == "https://github.com/vedatkilic/budsy/releases",
                          "automatic migration of unsigned Galaxy Buds copy")
            } else {
                guard case .install(.vendor) = Install.classify(row, settings: settings, environment: env),
                      remote.downloadURL?.lastPathComponent == archive,
                      remote.expectedSHA256 == String(repeating: "d", count: 64),
                      remote.vendorInstallerKind == .dmg, remote.requiresExactPackageVersion,
                      UpdateChecker.evaluate(installed: copy(id, latest), remote: remote) == .upToDate
                else { throw Failure.mismatch("wrong DMG or repeated update for \(id)") }
                try CompositorCoreProbe.checkImageVersion(id, remote, previous: installed, latest: latest)
            }
        }
        let store = InstalledApp(
            name: "Budsy", bundleID: "com.nivorbit.budsy", shortVersion: "1.6.1", buildVersion: "16",
            path: URL(fileURLWithPath: "/Applications/Store.app"), isMASApp: true, sparkleFeedURL: nil)
        guard try await github.latestVersion(for: store) == nil else {
            throw Failure.mismatch("Budsy store copy received a GitHub offer")
        }
        try CompositorCoreProbe.checkStoreNotes(store)
        print("CASE budsy-store-isolation")
        print("CASE budsy-image-and-manual-migration")
        print("CASE git-tree-stable-image-and-notes")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MacImageFallback.self]
        let alternateSession = URLSession(configuration: config)
        defer { alternateSession.invalidateAndCancel() }
        let fallback = GitHubReleasesSource(token: "fixture", session: alternateSession)
        let invalid = try await fallback.latestVersion(for: copy("com.nivorbit.budsy", "1.6.1"))
        let valid = try await fallback.latestVersion(for: copy("com.eslamfaisal.opengittree", "3.2.0"))
        try check(invalid == nil && valid?.shortVersion == "3.2.1" &&
                  valid?.downloadURL?.lastPathComponent == "Git-Tree_3.2.1_universal.dmg", "alternate release state")
        print("CASE github-tagged-image-fallback")

        // An old tagged-image cache entry may describe a release whose own
        // image was invalid. Verify a real disk read before and after reopening.
        let directory = URL.applicationSupportDirectory.appending(path: "image-cache")
        let key = ChangelogDiskCache.Key(bundleID: "org.deskflow.deskflow", channel: "stable", version: "1.27.0")
        let stale = Changelog(entries: [.init(version: "1.27.0", date: nil, items: ["Wrong image"])])
        await ChangelogDiskCache(directory: directory).set(stale, for: key)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard await ChangelogDiskCache(directory: directory).get(for: key) == stale,
              files.count == 1, let file = files.first,
              var stored = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        else { throw Failure.mismatch("Tagged image cache setup") }
        stored["parserGeneration"] = 31
        try JSONSerialization.data(withJSONObject: stored).write(to: file)
        try check(await ChangelogDiskCache(directory: directory).get(for: key) == nil, "Stale tagged image notes")
        print("CASE github-tagged-image-cache")

        let desk = "org.deskflow.deskflow"
        let old = copy(desk, "1.26.0.0")
        guard let image = try await github.latestVersion(for: old), image.shortVersion == "1.27.0.0",
              image.downloadURL?.lastPathComponent == "deskflow-1.27.0-macos-arm64.dmg",
              image.vendorInstallerKind == .dmg, image.installTrust == .developerID,
              image.requiresExactPackageVersion, !image.requiresManualInstaller,
              case .updateAvailable = UpdateChecker.evaluate(installed: old, remote: image),
              UpdateChecker.evaluate(installed: copy(desk, "1.27.0.0"), remote: image) == .upToDate
        else { throw Failure.mismatch("Deskflow tag or installer") }
        var unsigned = UpdateResult(app: old, remote: image, status: .updateAvailable(latest: "1.27.0.0"))
        guard case .install(.vendor) = Install.classify(unsigned, settings: settings, environment: env)
        else { throw Failure.mismatch("Deskflow signed copy cannot install") }
        unsigned.installedLacksTeamIdentifier = true
        guard case .refuse(let why, _) = Install.classify(unsigned, settings: settings, environment: env),
              why.contains("Team ID") else { throw Failure.mismatch("Deskflow unsigned copy") }
        print("CASE deskflow-stable-image")

        let id = "app.uniclipboard.desktop"
        let current = try CompositorCoreProbe.scannedUnic(nil, build: "7")
        let unknown = try CompositorCoreProbe.scannedUnic("[desktop]\nupdate_channel='other'", build: "7")
        let preview = try CompositorCoreProbe.scannedUnic("[desktop]\n\"update_channel\" = \"alpha\"", build: "9")
        guard current.releaseChannel == .stable, preview.releaseChannel == .alpha,
              unknown.releaseChannel == .undetermined, try await vendor.latestVersion(for: unknown) == nil,
              let offer = try await vendor.latestVersion(for: current),
              let next = try await vendor.latestVersion(for: preview),
              offer.version == "9", offer.shortVersion == "2.7.0", offer.releaseChannel == .stable,
              offer.downloadSize == 60172797, offer.vendorInstallerKind == .tarGz,
              offer.expectedSHA256 == "e42d4266dc20cdfb2e2ba0bd1c07725f504574f5943e23ae1db9231781426fd7",
              offer.downloadURL?.lastPathComponent == "uniclipboard-2.7.0-build.9-darwin-arm64.app.tar.gz",
              next.shortVersion == "2.8.0", next.version == "2", next.releaseChannel == .alpha
        else { throw Failure.mismatch("Unic channel or archive") }
        try CompositorCoreProbe.rejectDesktopDecoys()
        print("CASE unic-channel-and-archive")
        guard case .updateAvailable = UpdateChecker.evaluate(installed: current, remote: offer),
              UpdateChecker.evaluate(installed: copy(id, "2.7.0", "10"), remote: offer) == .upToDate,
              case .updateAvailable = UpdateChecker.evaluate(installed: preview, remote: next),
              UpdateChecker.evaluate(installed: copy(id, "2.8.0", "2"), remote: offer) == .upToDate,
              let recipe = VendorProbeRegistry.recipes.first(where: { $0.bundleID == id && $0.channel == .alpha })
        else { throw Failure.mismatch("Unic build order") }
        let outcome = await vendor.probeDiagnostic(recipe)
        for (version, build, expected) in [("2.7.0", "9", FindingStatus.ok), ("2.8.0", "10", .warn)] {
            let finding = Verify.classify(outcome, registry: .vendor, host: "release.uniclipboard.app",
                                          pattern: nil, attempts: 1, gatewayRetries: 0,
                                          installed: InstalledVersion(marketing: version, build: build, vendorBuild: nil),
                                          sanity: { _, _ in [] })
            try check(finding.status == expected, "Unic sweep build order")
        }
        print("CASE unic-build-order")
        try await CompositorCoreProbe.verifyDesktopPackages(offer)
    }
}
