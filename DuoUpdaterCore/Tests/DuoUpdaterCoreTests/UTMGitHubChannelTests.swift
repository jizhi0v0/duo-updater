import Foundation
import Testing
@testable import DuoUpdaterCore

/// UTM's bundle has no local Beta marker, and its previews are not a parallel
/// train — they graduate into the same numbering. These tests exercise the whole
/// path: prove the installed copy's channel from the exact GitHub release, then
/// pick what that copy should actually be offered.
///
/// The fixture is shaped like the real repository rather than like a two-channel
/// app, because that shape is what the code is for: `v4.7.0…v4.7.3` shipped as
/// "(Beta)" and `v4.7.4`/`v4.7.5` did not, while `v5.0.x` is a preview line that
/// has not graduated yet.
@Suite(.serialized)
struct UTMGitHubChannelTests {
    private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
        /// Every request path this protocol served, so a test can assert about
        /// requests NOT made — the memoised second check is invisible otherwise.
        nonisolated(unsafe) static var requested: [String] = []
        /// Forces the exact-tag endpoint to answer 403, the shape GitHub's shared
        /// rate limit takes. Used to prove the discovery probe does not relabel
        /// infrastructure as a broken recipe.
        nonisolated(unsafe) static var rateLimitTagLookups = false
        nonisolated(unsafe) static var hasRespin = false
        nonisolated(unsafe) static var plainIsPreview = false
        nonisolated(unsafe) static var plainListedFirst = true
        nonisolated(unsafe) static var respinTag = "v5.0.9-2"
        nonisolated(unsafe) static var respinBuildSettings = """
            MARKETING_VERSION = 5.0.9
            CURRENT_PROJECT_VERSION = 132
            """
        private static let lock = NSLock()
        static func record(_ path: String) {
            lock.lock(); defer { lock.unlock() }
            requested.append(path)
        }
        static func reset() {
            lock.lock(); defer { lock.unlock() }
            requested = []
        }
        static func paths() -> [String] {
            lock.lock(); defer { lock.unlock() }
            return requested
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let path = request.url?.path ?? ""
            Self.record(path)
            if request.url?.host == "raw.githubusercontent.com" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            }
            let body: String
            let status: Int
            if Self.rateLimitTagLookups, path.contains("/releases/tags/") {
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 403,
                    httpVersion: "HTTP/1.1", headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(#"{"message":"rate limit exceeded"}"#.utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let plain = Self.release(tag: "v5.0.9", prerelease: Self.plainIsPreview, body: "* Original 5.0.9")
            let respin = Self.release(tag: Self.respinTag, prerelease: false, body: "* Republished 5.0.9")
            switch path {
            case "/utmapp/UTM/v5.0.9-3/Build.xcconfig":
                status = 200
                body = "MARKETING_VERSION = 5.0.9\nCURRENT_PROJECT_VERSION = 133\n"
            case "/utmapp/UTM/v5.0.9-2/Build.xcconfig":
                status = 200
                body = Self.respinBuildSettings
            case "/utmapp/UTM/v5.0.9/Build.xcconfig":
                status = 200
                body = "MARKETING_VERSION = 5.0.9\nCURRENT_PROJECT_VERSION = 130\n"
            case "/utmapp/UTM/v5.0.8/Build.xcconfig":
                status = 200
                body = "MARKETING_VERSION = 5.0.8\nCURRENT_PROJECT_VERSION = 128\n"
            case "/utmapp/UTM/v5.0.5/Build.xcconfig":
                status = 200
                body = "MARKETING_VERSION = 5.0.5\nCURRENT_PROJECT_VERSION = 124\n"
            case "/repos/utmapp/UTM/releases/tags/v5.0.9-2" where Self.hasRespin:
                status = 200
                body = respin
            case "/repos/utmapp/UTM/releases/tags/v5.0.9" where Self.hasRespin:
                status = 200
                body = plain
            case "/repos/utmapp/UTM/releases/tags/v5.0.8" where Self.hasRespin:
                status = 200
                body = Self.release(tag: "v5.0.8", prerelease: false, body: "* Previous stable")
            case "/repos/utmapp/UTM/releases/tags/v5.0.5":
                status = 200
                body = Self.release(tag: "v5.0.5", prerelease: true, body: "* Newest preview")
            case "/repos/utmapp/UTM/releases/tags/v5.0.4":
                status = 200
                body = Self.release(tag: "v5.0.4", prerelease: true, body: "* Installed Beta")
            case "/repos/utmapp/UTM/releases/tags/v4.7.3":
                status = 200
                body = Self.release(tag: "v4.7.3", prerelease: true, body: "* Installed old Beta")
            case "/repos/utmapp/UTM/releases/tags/v4.7.4":
                status = 200
                body = Self.release(tag: "v4.7.4", prerelease: false, body: "* Installed Stable")
            case "/repos/utmapp/UTM/releases/tags/v3.0.0":
                status = 200
                body = Self.release(tag: "v3.0.0", prerelease: true, body: "* Abandoned line")
            case "/repos/utmapp/UTM/releases/tags/v5.0.3":
                status = 200
                // A schema drift must not turn "unknown" into Stable.
                body = """
                {
                  "tag_name":"v5.0.3",
                  "published_at":"2026-08-01T00:00:00Z",
                  "assets":[]
                }
                """
            case "/repos/utmapp/UTM/releases/latest" where Self.hasRespin:
                status = 200
                body = respin
            case "/repos/utmapp/UTM/releases/latest":
                status = 200
                body = Self.release(
                    tag: "v4.7.5", prerelease: false,
                    body: "## Changes (v4.7.5)\n* Stable-only QEMU update")
            case "/repos/utmapp/UTM/releases" where Self.hasRespin:
                status = 200
                let stable = Self.plainListedFirst ? [plain, respin] : [respin, plain]
                let previews = [
                    Self.release(tag: "v5.0.9-3", prerelease: true, body: "* Different major preview"),
                    Self.release(tag: "v6.0.1", prerelease: true, body: "* Future preview"),
                ]
                body = "[" + (stable + previews).joined(separator: ",") + "]"
            case "/repos/utmapp/UTM/releases":
                status = 200
                body = "[" + [
                    // Never offerable, at any version: a draft is not a release.
                    Self.release(tag: "v5.0.6", prerelease: true, draft: true,
                                 body: "* Unpublished draft"),
                    Self.release(tag: "v5.0.5", prerelease: true,
                                 body: "## Changes (v5.0.5)\n* Beta-only DirectX update"),
                    Self.release(tag: "v5.0.4", prerelease: true,
                                 body: "## Changes (v5.0.4)\n* Beta-only earlier preview"),
                    Self.release(tag: "v4.7.5", prerelease: false,
                                 body: "## Changes (v4.7.5)\n* Stable-only QEMU update"),
                    Self.release(tag: "v4.7.4", prerelease: false,
                                 body: "## Changes (v4.7.4)\n* Stable-only graduation"),
                    Self.release(tag: "v4.7.3", prerelease: true,
                                 body: "## Changes (v4.7.3)\n* Beta-only 4.7 preview"),
                    Self.release(tag: "v3.0.0", prerelease: true,
                                 body: "## Changes (v3.0.0)\n* Beta-only ancient preview"),
                ].joined(separator: ",") + "]"
            default:
                status = 404
                body = #"{"message":"Not Found"}"#
            }

            let response = HTTPURLResponse(
                url: request.url!, statusCode: status,
                httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        private static func release(
            tag: String, prerelease: Bool, draft: Bool = false, body: String
        ) -> String {
            let escapedBody = body
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return """
            {
              "tag_name":"\(tag)",
              "prerelease":\(prerelease),
              "draft":\(draft),
              "published_at":"2026-09-02T05:14:37Z",
              "html_url":"https://github.com/utmapp/UTM/releases/tag/\(tag)",
              "body":"\(escapedBody)",
              "assets":[{
                "name":"UTM.dmg",
                "browser_download_url":"https://github.com/utmapp/UTM/releases/download/\(tag)/UTM.dmg",
                "size":302621893
              }]
            }
            """
        }
    }

    private func source(
        channelStore: ResolvedChannelStore? = nil, hasRespin: Bool = false
    ) -> GitHubReleasesSource {
        FixtureProtocol.reset()
        FixtureProtocol.rateLimitTagLookups = false
        FixtureProtocol.hasRespin = hasRespin
        FixtureProtocol.plainIsPreview = false
        FixtureProtocol.plainListedFirst = true
        FixtureProtocol.respinTag = "v5.0.9-2"
        FixtureProtocol.respinBuildSettings = "MARKETING_VERSION = 5.0.9\nCURRENT_PROJECT_VERSION = 132\n"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        let rules = GitHubReleaseRegistry.rules.filter { $0.bundleID == "com.utmapp.UTM" }
        return GitHubReleasesSource(
            rules: rules, token: "fixture-token", session: URLSession(configuration: configuration),
            channelStore: channelStore)
    }

    private func app(
        version: String, build: String? = nil, path: String = "/Applications/UTM.app"
    ) -> InstalledApp {
        InstalledApp(
            name: "UTM", bundleID: "com.utmapp.UTM",
            shortVersion: version, buildVersion: build,
            path: URL(fileURLWithPath: path),
            isMASApp: false, isToolboxManaged: false, sparkleFeedURL: nil)
    }

    private func tempStore() -> ResolvedChannelStore {
        ResolvedChannelStore(fileURL: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("utm-channels-\(UUID().uuidString).json"))
    }

    @Test func aPreviewInstallIsOfferedTheNewestPreviewOfItsOwnLine() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "5.0.4")))

        #expect(remote.displayVersion == "5.0.5")
        #expect(remote.releaseChannel == .beta)
        #expect(remote.vendorInstallerKind == .dmg)
        #expect(remote.requiresManualInstaller == false)
        #expect(remote.downloadURL?.absoluteString
                == "https://github.com/utmapp/UTM/releases/download/v5.0.5/UTM.dmg")
        // The draft one version above it is never a candidate.
        #expect(!remote.releaseHistory.map(\.version).contains("5.0.6"))
        let items = try #require(remote.structuredChangelog?.entries.first?.items)
        #expect(items.contains { $0.contains("Beta-only DirectX update") })
    }

    /// The case both obvious answers get wrong, and the reason this rule is
    /// line-anchored rather than filtered or newest-first.
    ///
    /// A copy on `4.7.3 (Beta)` sits on a line that has since graduated. Offering
    /// it only prereleases strands it — the newest prerelease it would ever see is
    /// itself, so it reads "up to date" while `4.7.5` ships. Offering it the newest
    /// release of any kind walks it onto `5.0.5`, a preview of a line that has not
    /// shipped. The answer it wants is its own line's graduation.
    @Test func aPreviewInstallWhoseLineGraduatedIsOfferedThatGraduation() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "4.7.3")))

        #expect(remote.displayVersion == "4.7.5")
        #expect(remote.displayVersion != "5.0.5", "a 4.7 preview must not be walked onto the v5 line")
        #expect(remote.downloadURL?.absoluteString
                == "https://github.com/utmapp/UTM/releases/download/v4.7.5/UTM.dmg")
        // Its notes have to exist, which is what `includesPromotedStable` buys:
        // the release it is being offered is not a prerelease.
        let items = try #require(remote.structuredChangelog?.entries.first?.items)
        #expect(items.contains { $0.contains("Stable-only QEMU update") })
    }

    /// The other half of the ceiling: a line nobody ships any more must not pin
    /// the install to it forever.
    @Test func aPreviewInstallOnAnAbandonedLineFallsForwardToTheNewestStable() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "3.0.0")))
        #expect(remote.displayVersion == "4.7.5")
    }

    @Test func exactStableBuildOutranksTheBetaCask() async throws {
        let installed = app(version: "4.7.4").followingCaskChannel("utm@beta")
        #expect(installed.releaseChannel == .beta)
        let store = tempStore()
        let remote = try #require(try await source(channelStore: store).latestVersion(for: installed))
        #expect(await store.channel(for: installed) == .stable)
        #expect(remote.displayVersion == "4.7.5")
    }

    @Test func aStableInstallStaysOnTheStableTrackAndNeverSeesAPreview() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "4.7.4")))

        #expect(remote.displayVersion == "4.7.5")
        #expect(remote.releaseChannel == .stable)
        let items = try #require(remote.structuredChangelog?.entries.first?.items)
        #expect(items.contains { $0.contains("Stable-only QEMU update") })
        #expect(!items.contains { $0.contains("Beta-only") })
    }

    @Test func numberedStableRespinUpdatesOlderAndSameMarketingBuildsOnly() async throws {
        let checker = UpdateChecker(sources: [source(hasRespin: true)])
        let older = await checker.check(app(version: "5.0.8", build: "128"))
        let original = await checker.check(app(version: "5.0.9", build: "130"))
        let current = await checker.check(app(version: "5.0.9", build: "132"))

        #expect(older.hasUpdate)
        #expect(original.hasUpdate)
        #expect(current.status == .upToDate)
        for result in [older, original, current] {
            let remote = try #require(result.remote)
            #expect(remote.shortVersion == "5.0.9")
            #expect(remote.version == "132")
            #expect(remote.releaseChannel == .stable)
            #expect(remote.vendorInstallerKind == .dmg)
            #expect(remote.downloadURL?.path == "/utmapp/UTM/releases/download/v5.0.9-2/UTM.dmg")
        }
    }

    @Test func theExactBuildProvesEachTrackWhenPlainAndRespinTagsCoexist() async throws {
        let store = tempStore()
        let source = source(channelStore: store, hasRespin: true)
        FixtureProtocol.plainIsPreview = true
        // This synthetic combination makes the proof observable. The two real
        // v5.0.9 artifacts are stable, so checking only those would also pass if
        // the repack were attributed to the plain tag's track by mistake.
        let plain = app(version: "5.0.9", build: "130")
        let respin = app(version: "5.0.9", build: "132", path: "/Users/someone/Applications/UTM.app")
        _ = try await source.latestVersion(for: plain)
        _ = try await source.latestVersion(for: respin)
        #expect(await store.channel(for: plain) == .beta)
        #expect(await store.channel(for: respin) == .stable)
    }

    @Test func anOldBetaGetsTheStableRespinEvenWithPlainAndPreviewTagsOnTop() async throws {
        let store = tempStore()
        let source = source(channelStore: store, hasRespin: true)
        let installed = app(version: "4.7.3")
        let remote = try #require(try await source.latestVersion(for: installed))
        #expect(await store.channel(for: installed) == .beta)
        #expect(remote.version == "132")
        #expect(remote.downloadURL?.path == "/utmapp/UTM/releases/download/v5.0.9-2/UTM.dmg")
    }

    @Test func theDiscoveryProbeCanProveASuffixedTagWithoutRebuildingIt() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.channel == .beta
        })
        let source = source(hasRespin: true)
        FixtureProtocol.plainListedFirst = false

        let discovery = try await source.channelDiscoveryProbe(rule)
        #expect(discovery.failure == nil)
        #expect(discovery.provenVersion == "5.0.9")
        #expect(FixtureProtocol.paths().contains("/repos/utmapp/UTM/releases/tags/v5.0.9-2"))
    }

    @Test func mismatchedBuildSettingsDoNotFabricateARespinBuild() async {
        let checker = UpdateChecker(sources: [source(hasRespin: true)])
        FixtureProtocol.respinBuildSettings = "MARKETING_VERSION = 6.0.1\nCURRENT_PROJECT_VERSION = 132\n"
        let result = await checker.check(app(version: "5.0.9", build: "130"))

        #expect(result.remote == nil)
        guard case .error = result.status else {
            Issue.record("A mismatched build settings file must leave a retryable check failure")
            return
        }
    }

    @Test func aMalformedReleaseTagCannotSelectABuildSettingsPath() async throws {
        let source = source(hasRespin: true)
        FixtureProtocol.respinTag = "v5.0.9-2/../../somewhere"
        let stable = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.channel == .stable
        })
        let result = await source.resolveDiagnostic(stable)

        #expect(result.failure != nil)
        #expect(!FixtureProtocol.paths().contains { $0.hasSuffix("/Build.xcconfig") })
    }

    /// An unprovable copy loses its BADGE, not its row. Returning nil would drop
    /// GitHub as a source and — UTM having no Sparkle feed — leave the app at
    /// `.unknown`, silently stopping the update it could still have had. Real
    /// installs are affected: `v3.1.3` and `v3.0.4` were re-cut upstream as
    /// `-2` tags and no longer exist.
    @Test func anUnknownInstalledTagAnswersOnTheStableRuleRatherThanVanishing() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "9.9.9-local")))
        #expect(remote.displayVersion == "4.7.5")
        #expect(remote.releaseChannel == .stable)
    }

    @Test func missingReleaseStateAnswersOnTheStableRuleRatherThanVanishing() async throws {
        let remote = try #require(try await source().latestVersion(for: app(version: "5.0.3")))
        #expect(remote.displayVersion == "4.7.5")
    }

    /// A version that cannot form a tag must not be proven as anything, even
    /// though the row still gets a stable answer.
    @Test func anUnprovableCopyIsNotRecordedAsStable() async throws {
        let store = tempStore()
        _ = try await source(channelStore: store).latestVersion(for: app(version: "9.9.9-local"))
        #expect(await store.channel(for: app(version: "9.9.9-local")) == nil)
    }

    // MARK: - The sweep's view of the same mechanism

    @Test func theDiscoveryProbePassesWhenTheExactTagEndpointStillAnswers() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.installedTagPrefix != nil
        })
        let probe = try await source().channelDiscoveryProbe(rule)
        #expect(probe.failure == nil)
        #expect(probe.provenVersion == "5.0.5")
    }

    /// The diagnostic runs two mechanisms — channel discovery, then the resolve —
    /// and for a rule that takes its releases from the list endpoint both want the
    /// SAME page. Fetching it twice doubled this rule's share of the sweep's
    /// GitHub budget for nothing: a conditional GET cannot save it either, because
    /// the list's `ETag` moves whenever an asset's download counter does.
    @Test func theDiagnosticFetchesTheReleasesListOnce() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.installedTagPrefix != nil
        })
        let source = self.source()

        let outcome = await source.resolveDiagnostic(rule)

        // Unchanged answer: the pass-through must be invisible in the result.
        #expect(outcome.failure == nil)
        #expect(outcome.remote?.displayVersion == "5.0.5")
        let lists = FixtureProtocol.paths().filter { $0 == "/repos/utmapp/UTM/releases" }
        #expect(lists.count == 1, "the releases list was fetched \(lists.count) times")
    }

    /// The probe must not relabel infrastructure as a broken recipe: a 403 is the
    /// shared GitHub rate limit, which the sweep retries and never files. Letting
    /// it out as `channelDiscoveryBroken` (classification `.recipe`) would open an
    /// issue against UTM every time the hour's budget ran out.
    @Test func theDiscoveryProbeLetsRateLimitsKeepTheirClassification() async throws {
        let rule = try #require(GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.installedTagPrefix != nil
        })
        let source = self.source()
        FixtureProtocol.rateLimitTagLookups = true
        defer { FixtureProtocol.rateLimitTagLookups = false }

        do {
            _ = try await source.channelDiscoveryProbe(rule)
            Issue.record("a 403 must reach the caller as an error, not a probe verdict")
        } catch let status as GitHubReleasesSource.GitHubError {
            // The fixture sends no `X-RateLimit-Remaining`, which is how a
            // rejection that never reached the API looks — `statusError` reads
            // that as the budget being gone. See `GitHubForbiddenTests` for the
            // 403 that is NOT the limit.
            #expect(status.statusCode == 403)
            guard case .rateLimited = status else {
                Issue.record("a headerless 403 must stay classified as the rate limit")
                return
            }
        }
    }

    /// A version that could never form a tag this rule accepts must not cost an
    /// exact-tag request — a hand-built copy is checked as often as any other row,
    /// and that lookup could only ever 404.
    @Test func anUnusableInstalledVersionCostsNoExactTagRequest() async throws {
        let source = self.source()
        let remote = try await source.latestVersion(for: app(version: "not-a-version"))

        #expect(!FixtureProtocol.paths().contains { $0.contains("/releases/tags/") })
        // It still gets the stable answer — it just never claimed to be a preview.
        #expect(remote?.displayVersion == "4.7.5")
    }

    @Test func aProvenChannelIsRememberedInsteadOfReProvedOnEveryCheck() async throws {
        let store = tempStore()

        let first = try #require(try await source(channelStore: store)
            .latestVersion(for: app(version: "5.0.4")))
        #expect(first.releaseChannel == .beta)
        #expect(FixtureProtocol.paths().contains("/repos/utmapp/UTM/releases/tags/v5.0.4"))
        #expect(await store.channel(for: app(version: "5.0.4")) == .beta)

        let second = try #require(try await source(channelStore: store)
            .latestVersion(for: app(version: "5.0.4")))
        #expect(second.releaseChannel == .beta)
        #expect(!FixtureProtocol.paths().contains("/repos/utmapp/UTM/releases/tags/v5.0.4"),
                "a proof about one copy at one version does not need re-buying every check")
    }

    /// A stored proof must be scoped to the exact copy AND its exact version:
    /// the same path at a new version is a different install to classify.
    @Test func aRememberedChannelDoesNotSurviveTheCopyChangingVersion() async throws {
        let store = tempStore()
        await store.record(.beta, for: app(version: "5.0.4"))
        #expect(await store.channel(for: app(version: "5.0.4")) == .beta)
        #expect(await store.channel(for: app(version: "4.7.5")) == nil)
    }

    /// Two copies of one app can be installed at once on different channels —
    /// the development machine has exactly that. Keying by bundle id would make
    /// each row's badge depend on which copy was checked last.
    @Test func twoInstalledCopiesKeepSeparateProofs() async throws {
        let store = tempStore()
        let beta = InstalledApp(
            name: "UTM", bundleID: "com.utmapp.UTM", shortVersion: "5.0.5", buildVersion: "124",
            path: URL(fileURLWithPath: "/Applications/UTM.app"),
            isMASApp: false, isToolboxManaged: false, sparkleFeedURL: nil)
        let stable = InstalledApp(
            name: "UTM", bundleID: "com.utmapp.UTM", shortVersion: "4.7.5", buildVersion: "118",
            path: URL(fileURLWithPath: "/Users/someone/Applications/UTM.app"),
            isMASApp: false, isToolboxManaged: false, sparkleFeedURL: nil)

        await store.record(.beta, for: beta)
        await store.record(.stable, for: stable)

        #expect(await store.channel(for: beta) == .beta)
        #expect(await store.channel(for: stable) == .stable)
    }

    /// The row identity has to survive a check that failed, or a network blip
    /// repaints a Beta row as an ordinary Stable one and files its notes under
    /// the wrong cache key.
    @Test func aFailedCheckKeepsTheChannelAnEarlierCheckProved() async throws {
        let store = tempStore()
        let installed = app(version: "5.0.4")
        await store.record(.beta, for: installed)

        let checker = UpdateChecker(sources: [], channelStore: store)
        let result = await checker.check(installed)

        #expect(result.remote == nil)
        #expect(result.effectiveReleaseChannel == .beta)
        #expect(UpdateResult(app: installed, remote: nil, status: .unknown)
                .effectiveReleaseChannel == .stable,
                "without the store there is nothing to fall back to — that is the bug this fixes")
    }

    /// A proof must not outlive its evidence. Note the scope of that: a stored
    /// proof is deliberately trusted without re-checking until the copy changes
    /// version — that is the whole saving — so this covers the case where there
    /// was nothing stored and the lookup failed to prove anything.
    @Test func aFailedProofStoresNothing() async throws {
        let store = tempStore()
        let installed = app(version: "5.0.3")  // the schema-drift fixture

        _ = try await source(channelStore: store).latestVersion(for: installed)
        #expect(await store.channel(for: installed) == nil)
    }
}

/// `carriedForward` is what a rescan uses to move a row onto a freshly-scanned
/// copy. It is tested here rather than in the App because `App/project.yml` has
/// no test target, and this particular rule has already been got wrong twice:
/// once by keeping a channel with no evidence behind it, and once by gating
/// `provenChannel` while the same claim rode along on the carried `remote`.
struct CarriedForwardChannelTests {
    private func app(_ short: String, build: String?) -> InstalledApp {
        InstalledApp(
            name: "UTM", bundleID: "com.utmapp.UTM",
            shortVersion: short, buildVersion: build,
            path: URL(fileURLWithPath: "/Applications/UTM.app"),
            isMASApp: false, isToolboxManaged: false, sparkleFeedURL: nil)
    }

    private func remote(_ version: String, channel: ReleaseChannel?) -> RemoteVersion {
        RemoteVersion(
            shortVersion: version, version: nil, downloadURL: nil, sourceName: "GitHub",
            releaseChannel: channel)
    }

    @Test func anUnchangedCopyKeepsWhatWasKnownAboutIt() {
        let was = UpdateResult(
            app: app("5.0.4", build: "123"), remote: remote("5.0.5", channel: .beta),
            status: .updateAvailable(latest: "5.0.5"), provenChannel: .beta)

        let now = was.carriedForward(
            onto: app("5.0.4", build: "123"), remote: was.remote,
            status: .updateAvailable(latest: "5.0.5"), proven: nil)

        #expect(now.effectiveReleaseChannel == .beta)
    }

    /// The branch the store was built for, and the one every other test here
    /// leaves free: a FAILED check carries no remote at all, so `provenChannel`
    /// is the only thing holding the row's identity. Mutation-checked — replacing
    /// `proven ?? (sameCopy ? provenChannel : nil)` with plain `proven` passes
    /// every other test in this suite and fails only this one.
    @Test func anUnchangedCopyWithNoRemoteKeepsItsProvenChannel() {
        let was = UpdateResult(
            app: app("5.0.4", build: "123"), remote: nil,
            status: .error("network"), provenChannel: .beta)

        let now = was.carriedForward(
            onto: app("5.0.4", build: "123"), remote: nil, status: .error("network"),
            proven: nil)

        #expect(now.provenChannel == .beta)
        #expect(now.effectiveReleaseChannel == .beta)
    }

    /// The copy was replaced between checks — the exact case `performLocalRescan`
    /// exists for. Nothing known about the old build describes the new one.
    @Test func aReplacedCopyKeepsNoChannelFromEitherCarrier() {
        let was = UpdateResult(
            app: app("4.7.3", build: "117"), remote: remote("4.7.5", channel: .beta),
            status: .updateAvailable(latest: "4.7.5"), provenChannel: .beta)

        let now = was.carriedForward(
            onto: app("4.7.5", build: "118"), remote: was.remote,
            status: .upToDate, proven: nil)

        #expect(now.provenChannel == nil)
        #expect(now.remote?.releaseChannel == nil,
                "the remote's channel describes the copy that WAS on disk; it goes stale with it")
        #expect(now.effectiveReleaseChannel == .stable)
    }

    /// A build-only bump is still a different copy — the marketing string alone
    /// would have called this the same one.
    @Test func aBuildOnlyBumpCountsAsAReplacedCopy() {
        let was = UpdateResult(
            app: app("1.0", build: "230"), remote: remote("1.0", channel: .beta),
            status: .upToDate, provenChannel: .beta)

        let now = was.carriedForward(
            onto: app("1.0", build: "232"), remote: was.remote, status: .upToDate, proven: nil)

        #expect(now.effectiveReleaseChannel == .stable)
    }

    /// Fresh evidence outranks anything carried, including for a copy that did
    /// change — that is what makes the strict gate above affordable.
    @Test func aProofAboutTheNewCopyWins() {
        let was = UpdateResult(
            app: app("4.7.3", build: "117"), remote: remote("4.7.5", channel: .beta),
            status: .upToDate, provenChannel: .beta)

        let now = was.carriedForward(
            onto: app("5.0.5", build: "124"), remote: was.remote,
            status: .upToDate, proven: .beta)

        #expect(now.effectiveReleaseChannel == .beta)
        #expect(now.provenChannel == .beta)
    }
}
