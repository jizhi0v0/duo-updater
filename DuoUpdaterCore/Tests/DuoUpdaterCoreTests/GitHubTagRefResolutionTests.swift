import Testing
import Foundation
@testable import DuoUpdaterCore

/// `GitHubReleaseRule.tagRefPrefix`: a rule that finds its releases by tag ref
/// instead of by position on the `/releases` list page (#947). Cua Driver's
/// nightly train sank off its list page twice, the second time after the page
/// had been deepened, because the vendor's planner held the train while every
/// other train in the monorepo kept publishing (the audit doc has the walk).
/// These pin that such a rule never asks for the list page, orders the tags
/// itself, and walks past a tag that cannot answer.
@Suite(.serialized)
struct GitHubTagRefResolutionTests {

    /// Answers by exact URL string; anything unscripted is a 404, which is
    /// what GitHub answers for a tag with no release behind it.
    private final class ByURLProtocol: URLProtocol, @unchecked Sendable {
        final class Script: @unchecked Sendable {
            private let lock = NSLock()
            private var answers: [String: String] = [:]
            private var requested: [String] = []
            func load(_ table: [String: String]) { lock.lock(); answers = table; requested = []; lock.unlock() }
            func answer(for url: String) -> String? {
                lock.lock(); defer { lock.unlock() }
                requested.append(url)
                return answers[url]
            }
            var urls: [String] { lock.lock(); defer { lock.unlock() }; return requested }
        }
        static let script = Script()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let body = Self.script.answer(for: request.url!.absoluteString)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: body == nil ? 404 : 200,
                httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data((body ?? #"{"message": "Not Found"}"#).utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ByURLProtocol.self]
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    /// The registry's own nightly rule, so the test runs what users run.
    private static var nightlyRule: GitHubReleaseRule {
        get throws {
            try #require(
                GitHubReleaseRegistry.rules.first {
                    $0.bundleID == "com.trycua.driver" && $0.channel == .nightly
                },
                "com.trycua.driver has no nightly rule any more")
        }
    }

    private static let refsURL =
        "https://api.github.com/repos/trycua/cua/git/matching-refs/tags/nightly-cua-driver-rs-v"
    private static func tagURL(_ tag: String) -> String {
        "https://api.github.com/repos/trycua/cua/releases/tags/\(tag)"
    }

    /// A `matching-refs` body, in the order given. GitHub's real order is lexical.
    private static func refs(_ tags: [String]) -> String {
        "[" + tags.map {
            #"{"ref": "refs/tags/\#($0)", "object": {"type": "commit", "sha": "0"}}"#
        }.joined(separator: ",") + "]"
    }

    /// One release object as `/releases/tags/<tag>` returns it.
    private static func release(_ tag: String, assets: [String]? = nil) -> String {
        let suffix = tag.dropFirst("nightly-cua-driver-rs-v".count)
        let names = assets ?? [
            "cua-driver-rs-\(suffix)-darwin-universal.tar.gz",
            "cua-driver-rs-\(suffix)-darwin-universal-binary.tar.gz",
        ]
        let assetJSON = names.map {
            #"{"name": "\#($0)", "browser_download_url": "https://github.com/trycua/cua/releases/download/\#(tag)/\#($0)", "size": 10}"#
        }.joined(separator: ",")
        return """
        {"tag_name": "\(tag)", "assets": [\(assetJSON)], "prerelease": true, "draft": false,
         "published_at": "2026-09-29T04:57:48Z", "html_url": "https://github.com/trycua/cua/releases/tag/\(tag)"}
        """
    }

    // Real tags from `trycua/cua`, plus one older base whose lexical position
    // (`v0.9…` sorts after `v0.30…`) is the trap a lexical pick falls into.
    private static let newest = "nightly-cua-driver-rs-v0.30.5-nightly.20260929.36522098176"
    private static let second = "nightly-cua-driver-rs-v0.30.3-nightly.20260928.36378326676"
    private static let lexicalRefs = [
        "nightly-cua-driver-rs-v0.19.4-nightly.20260812.31613035038",
        "nightly-cua-driver-rs-v0.30.2-nightly.20260927.36294544935",
        second,
        newest,
        "nightly-cua-driver-rs-v0.9.0-nightly.20260720.30000000000",
    ]

    @Test func stableDriverUsesNumericTagOrderWithoutReadingTheMonorepoPage() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.trycua.driver" && $0.channel == .stable
        })
        let refs = "https://api.github.com/repos/trycua/cua/git/matching-refs/tags/cua-driver-rs-v"
        let tag = "cua-driver-rs-v0.88.1"
        let asset = "cua-driver-rs-0.88.1-darwin-universal.tar.gz"
        ByURLProtocol.script.load([
            refs: Self.refs(["cua-driver-rs-v0.10.0", tag, "cua-driver-rs-v0.9.1", "cua-driver-rs-v0.99.0-rc1"]),
            Self.tagURL(tag): Self.release(tag, assets: [asset]),
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())
        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)
        #expect(outcome.remote?.shortVersion == "0.88.1")
        #expect(outcome.remote?.downloadURL?.lastPathComponent == asset)
        #expect(ByURLProtocol.script.urls == [refs, Self.tagURL(tag)])
    }

    // MARK: - The #947 shape

    /// The regression itself: the newest nightly is answered from its tag, and
    /// the list page — where it sat below dozens of other trains' releases —
    /// is never requested. Mutations this pins: taking the refs in the order
    /// GitHub returns them (answers 0.9.0 or 0.19.4), and falling through to
    /// the list page (an extra URL, and a miss, since the page is unscripted).
    @Test func theNewestNightlyIsFoundByTagWithoutTheListPage() async throws {
        let rule = try Self.nightlyRule
        ByURLProtocol.script.load([
            Self.refsURL: Self.refs(Self.lexicalRefs),
            Self.tagURL(Self.newest): Self.release(Self.newest),
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())

        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.failure == nil)
        #expect(outcome.remote?.shortVersion == "0.30.5")
        #expect(outcome.remote?.downloadURL?.absoluteString.hasSuffix(
            "cua-driver-rs-0.30.5-nightly.20260929.36522098176-darwin-universal.tar.gz") == true)
        #expect(ByURLProtocol.script.urls == [Self.refsURL, Self.tagURL(Self.newest)])
    }

    /// A tag pushed before its release is published 404s by tag; the rule
    /// takes the next newest instead of reporting nothing.
    @Test func aTagWithoutAReleaseIsPassedOver() async throws {
        let rule = try Self.nightlyRule
        ByURLProtocol.script.load([
            Self.refsURL: Self.refs(Self.lexicalRefs),
            Self.tagURL(Self.second): Self.release(Self.second),
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())

        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.remote?.shortVersion == "0.30.3")
        #expect(ByURLProtocol.script.urls
                == [Self.refsURL, Self.tagURL(Self.newest), Self.tagURL(Self.second)])
    }

    /// A release without the macOS bundle is walked past the same way a list
    /// page walks past it, and the walk stops at the first one that answers.
    @Test func aReleaseWithoutTheMacOSAssetIsWalkedPast() async throws {
        let rule = try Self.nightlyRule
        ByURLProtocol.script.load([
            Self.refsURL: Self.refs(Self.lexicalRefs),
            Self.tagURL(Self.newest): Self.release(Self.newest, assets: ["checksums.txt"]),
            Self.tagURL(Self.second): Self.release(Self.second),
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())

        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.remote?.shortVersion == "0.30.3")
        #expect(ByURLProtocol.script.urls
                == [Self.refsURL, Self.tagURL(Self.newest), Self.tagURL(Self.second)])
    }

    /// No tag under the prefix fits the pattern: a version-pattern miss that
    /// names what it saw, never a quiet "up to date".
    @Test func noMatchingTagIsAVersionPatternMiss() async throws {
        let rule = try Self.nightlyRule
        ByURLProtocol.script.load([
            Self.refsURL: Self.refs(["nightly-cua-driver-rs-v1.0.0-preview.1"]),
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())

        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.remote == nil)
        guard case .versionPatternNoMatch = outcome.failure else {
            Issue.record("expected versionPatternNoMatch, got \(String(describing: outcome.failure))")
            return
        }
        #expect(outcome.bodySample == "nightly-cua-driver-rs-v1.0.0-preview.1")
        #expect(ByURLProtocol.script.urls == [Self.refsURL])
    }

    // MARK: - Ordering

    /// Numeric, not lexical, and a nightly's date and run id order builds that
    /// share a base — the order the vendor's installer sorts into.
    @Test func tagsAreOrderedNumericallyNewestFirst() throws {
        let rule = try Self.nightlyRule
        let prefix = try #require(rule.tagRefPrefix)
        let ordered = GitHubReleasesSource.newestTagsFirst(
            [
                "nightly-cua-driver-rs-v0.28.3-nightly.20260916.35055871159",
                "nightly-cua-driver-rs-v0.10.0-nightly.20260721.1",
                "nightly-cua-driver-rs-v0.28.3-nightly.20260922.35786783243",
                "nightly-cua-driver-rs-v0.9.1-nightly.20260720.1",
                "nightly-cua-driver-rs-v0.28.3-nightly.20260922.35786783200",
                "cua-driver-rs-v0.34.0",
            ],
            prefix: prefix, pattern: rule.versionPattern)
        #expect(ordered == [
            "nightly-cua-driver-rs-v0.28.3-nightly.20260922.35786783243",
            "nightly-cua-driver-rs-v0.28.3-nightly.20260922.35786783200",
            "nightly-cua-driver-rs-v0.28.3-nightly.20260916.35055871159",
            "nightly-cua-driver-rs-v0.10.0-nightly.20260721.1",
            "nightly-cua-driver-rs-v0.9.1-nightly.20260720.1",
        ])
    }

    // MARK: - FluidVoice beta (#1824)

    /// The registry rule must select by numeric tag order, even if a release
    /// list's first row is an older beta. Stable and Windows tags share the repo.
    @Test(arguments: [
        ["v1.6.13-beta.1", "v1.6.13-beta.2"],
        ["v1.6.13-beta.2", "v1.6.13-beta.1"],
        ["v1.6.13-beta.10", "v1.6.13-beta.2"],
    ])
    func fluidVoiceBetaSelectsTheNewestTag(_ betaTags: [String]) async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.FluidApp.app" && $0.channel == .beta
        })
        let newest = betaTags.contains("v1.6.13-beta.10")
            ? "v1.6.13-beta.10" : "v1.6.13-beta.2"
        let version = String(newest.dropFirst())
        let root = "https://api.github.com/repos/altic-dev/FluidVoice"
        let refsURL = root + "/git/matching-refs/tags/v"
        let releaseURL = root + "/releases/tags/" + newest
        func betaRelease(_ tag: String) -> String {
            let version = String(tag.dropFirst())
            return """
            {"tag_name":"\(tag)","prerelease":true,"draft":false,
             "body":"- Fixed beta dictation.",
             "assets":[{"name":"Fluid-oss-\(version).dmg",
              "browser_download_url":"https://github.com/altic-dev/FluidVoice/releases/download/\(tag)/Fluid-oss-\(version).dmg"}]}
            """
        }
        // These list responses reproduce the old rule's stale first-match
        // answer. Removing tagRefPrefix must fail on the version, not just URL.
        let staleList = "[" + betaRelease("v1.6.12-beta.1") + "]"
        ByURLProtocol.script.load([
            refsURL: Self.refs(["v9.0.0", "windows-v99.0.0"] + betaTags),
            releaseURL: betaRelease(newest),
            root + "/releases?per_page=1": staleList,
            root + "/releases?per_page=\(rule.listPageSize)": staleList,
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())
        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.failure == nil)
        #expect(outcome.remote?.shortVersion == version)
        #expect(outcome.remote?.downloadURL?.lastPathComponent == "Fluid-oss-\(version).dmg")
        #expect(ByURLProtocol.script.urls == [refsURL, releaseURL])
    }


    // MARK: - AFFiNE canary (#1838)

    /// GitHub's release list returned .907 ahead of the already-observed .909.
    /// The registry rule must order matching tags numerically and fetch the
    /// greatest canary by exact tag, independent of refs or list order.
    @Test(arguments: [
        ["v2026.10.25-canary.907", "v2026.10.27-canary.909"],
        ["v2026.10.27-canary.909", "v2026.10.25-canary.907"],
    ])
    func affineCanarySelectsTheGreatestMatchingTag(_ canaryTags: [String]) async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "pro.affine.canary" && $0.channel == .canary
        })
        let newest = "v2026.10.27-canary.909"
        let version = String(newest.dropFirst())
        let root = "https://api.github.com/repos/toeverything/AFFiNE"
        let refsURL = root + "/git/matching-refs/tags/v"
        let releaseURL = root + "/releases/tags/" + newest
        func canaryRelease(_ tag: String) -> String {
            let version = String(tag.dropFirst())
            return """
            {"tag_name":"\(tag)","prerelease":true,"draft":false,
             "assets":[{"name":"affine-\(version)-canary-macos-arm64.dmg",
              "browser_download_url":"https://github.com/toeverything/AFFiNE/releases/download/\(tag)/affine-\(version)-canary-macos-arm64.dmg"}]}
            """
        }
        let staleList = "[" + canaryRelease("v2026.10.25-canary.907") + "]"
        ByURLProtocol.script.load([
            refsURL: Self.refs(["v0.27.4", "v0.27.5-beta.1"] + canaryTags),
            releaseURL: canaryRelease(newest),
            root + "/releases?per_page=1": staleList,
            root + "/releases?per_page=\(rule.listPageSize)": staleList,
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())
        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.failure == nil)
        #expect(outcome.remote?.shortVersion == version)
        #expect(outcome.remote?.downloadURL?.lastPathComponent
                == "affine-\(version)-canary-macos-arm64.dmg")
        #expect(ByURLProtocol.script.urls == [refsURL, releaseURL])
    }

    @Test(arguments: [true, false])
    func tempoRequiresConfirmedStableReleaseInItsTagScope(stableHasAsset: Bool) async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "dev.aoyama.tempo" })
        let api = "https://api.github.com/repos/maoyama/Changes"
        let refsURL = "\(api)/git/matching-refs/tags/v1."
        let betaURL = "\(api)/releases/tags/v1.19"
        let missingStateURL = "\(api)/releases/tags/v1.20"
        let differentTagURL = "\(api)/releases/tags/v1.21"
        let stableURL = "\(api)/releases/tags/v1.18"
        let download = "https://github.com/maoyama/Changes/releases/download"
        let beta = """
        {"tag_name":"v1.19","prerelease":true,"draft":false,"assets":[
          {"name":"Tempo.zip","browser_download_url":"\(download)/v1.19/Tempo.zip","size":10}]}
        """
        let missingState = """
        {"tag_name":"v1.20","draft":false,"assets":[
          {"name":"Tempo.zip","browser_download_url":"\(download)/v1.20/Tempo.zip","size":10}]}
        """
        let differentTag = """
        {"tag_name":"v2.5","prerelease":false,"draft":false,"assets":[
          {"name":"Tempo.zip","browser_download_url":"\(download)/v2.5/Tempo.zip","size":10}]}
        """
        let asset = stableHasAsset ? "Tempo.zip" : "Checksum.txt"
        let stable = """
        {"tag_name":"v1.18","prerelease":false,"draft":false,"assets":[
          {"name":"\(asset)","browser_download_url":"\(download)/v1.18/\(asset)","size":10}]}
        """
        ByURLProtocol.script.load([
            refsURL: Self.refs(["v1.18", "v1.19", "v1.20", "v1.21"]),
            differentTagURL: differentTag,
            missingStateURL: missingState,
            betaURL: beta,
            stableURL: stable,
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())

        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)

        #expect(outcome.remote?.shortVersion == (stableHasAsset ? "1.18" : nil))
        #expect(outcome.remote?.downloadURL?.absoluteString
                == (stableHasAsset ? "\(download)/v1.18/Tempo.zip" : nil))
        #expect(ByURLProtocol.script.urls == [refsURL, differentTagURL, missingStateURL, betaURL, stableURL])
    }

    @Test(arguments: [
        (dev_aoyama_changes.changesBundleID, "v2.5", "Changes.zip", "2.4"),
        (dev_aoyama_changes.tempoBundleID, "v1.18", "Tempo.zip", "1.17"),
        (io_github_nuttyartist_notes.bundleID, "v2.3.1", "Notes.2.3.1.dmg", "2.3.0"),
    ])
    func batch14RejectsThePreviousVersionInTheSelectedAsset(
        example: (id: String, tag: String, asset: String, previous: String)
    ) async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == example.id })
        let api = "https://api.github.com/repos/\(rule.slug)"
        let release = """
        {"tag_name":"\(example.tag)","prerelease":false,"draft":false,"assets":[
          {"name":"\(example.asset)","browser_download_url":"https://github.com/\(rule.slug)/releases/download/\(example.tag)/\(example.asset)","size":10}]}
        """
        var responses = ["\(api)/releases/latest": release]
        if let prefix = rule.tagRefPrefix {
            responses["\(api)/git/matching-refs/tags/\(prefix)"] = Self.refs([example.tag])
            responses["\(api)/releases/tags/\(example.tag)"] = release
        }
        ByURLProtocol.script.load(responses)
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())
        let outcome = await source.resolveDiagnostic(
            rule, preferring: .arm64, allowingIntelTranslation: false)
        let remote = try #require(outcome.remote)
        let expectedVersion = String(example.tag.dropFirst())
        #expect(remote.shortVersion == expectedVersion)

        let dir = try DigestOnlyInstallTests.scratch("batch14-version")
        defer { try? FileManager.default.removeItem(at: dir) }
        let previous = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Previous.app"), bundleID: example.id,
            version: example.previous, build: "1", signing: .sealed(identifier: nil))
        #expect(throws: VendorInstaller.InstallError.self) {
            try VendorInstaller.verifyOfferedPackageVersion(
                app: previous, remote: remote, expectedBundleID: example.id)
        }
        let expected = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Expected.app"), bundleID: example.id,
            version: expectedVersion, build: "1", signing: .sealed(identifier: nil))
        try VendorInstaller.verifyOfferedPackageVersion(
            app: expected, remote: remote, expectedBundleID: example.id)
    }

    // MARK: - Registry invariants

    /// The tag-ref path replaces only the `.newest` list walk. A line-anchored
    /// scope needs the window a list gives, `installedTagPrefix` discovery
    /// reads the list page, and tag refs keep both stable and prerelease rules
    /// within the requested prefix.
    @Test func tagRefRulesAreWellFormed() {
        let tagRefRules = GitHubReleaseRegistry.rules.filter { $0.tagRefPrefix != nil }
        #expect(!tagRefRules.isEmpty, "no rule uses tagRefPrefix, so this guard checks nothing")
        for rule in tagRefRules {
            let key = "\(rule.bundleID)/\(rule.channel.rawValue)"
            #expect(rule.candidateScope == .newest, "\(key): tagRefPrefix needs .newest scope")
            #expect(rule.installedTagPrefix == nil, "\(key): tagRefPrefix and installedTagPrefix don't combine")
            #expect(rule.tagRefPrefix?.isEmpty == false, "\(key): an empty prefix lists every tag in the repo")
        }
    }
    @Test func dshDesktopFindsStableBeyondPreviewReleases() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first { $0.bundleID == "ai.deepseek.dsh.desktop" })
        let root = "https://api.github.com/repos/anywhere-labs/dsh-desktop"
        let name = "DSH.Desktop-2.0.18-universal.dmg"
        ByURLProtocol.script.load([
            root + "/git/matching-refs/tags/v": Self.refs([
                "v2.0.27-next", "v2.0.25-beta.3", "v2.0.17", "v2.0.18"
            ]),
            root + "/releases/tags/v2.0.18": """
                {"tag_name":"v2.0.18","prerelease":false,"draft":false,
                 "assets":[{"name":"\(name)","browser_download_url":"https://github.com/anywhere-labs/dsh-desktop/releases/download/v2.0.18/\(name)"}]}
                """
        ])
        let source = GitHubReleasesSource(rules: [rule], session: Self.session())
        let result = await source.resolveDiagnostic(rule, preferring: .arm64, allowingIntelTranslation: false)
        #expect(result.remote?.shortVersion == "2.0.18")
        #expect(result.remote?.downloadURL?.lastPathComponent == name)
        #expect(ByURLProtocol.script.urls == [root + "/git/matching-refs/tags/v", root + "/releases/tags/v2.0.18"])
    }
}
