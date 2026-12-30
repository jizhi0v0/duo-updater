import Foundation
import Testing

@testable import DuoUpdaterCore

/// One channel, several endpoints, highest wins — `VendorProbeSource.best`.
///
/// This exists for vendors that publish two equally legitimate views of "latest"
/// (Claude: a public GA redirect and a device-keyed staged-rollout endpoint) where
/// which one leads flips during a release ramp. Ranking is offline and pure, so it
/// is pinned here rather than against the network.
@Suite struct MultiEndpointChannelTests {

    private func outcome(
        _ version: String?, failure: ProbeFailure? = nil,
        publishedAt: Date? = nil, downloadURL: URL? = nil, tag: String = ""
    ) -> ProbeOutcome {
        ProbeOutcome(
            recipeID: "vendor:test:stable:\(tag.isEmpty ? (version ?? "none") : tag)",
            bundleID: "test", channel: .stable,
            remote: version.map {
                RemoteVersion(
                    shortVersion: $0, version: nil, downloadURL: downloadURL,
                    sourceName: VendorProbeSource.sourceName, publishedAt: publishedAt)
            },
            failure: failure)
    }

    @Test func theHighestVersionWins() throws {
        let best = try #require(VendorProbeSource.best(of: [
            outcome("1.30096.1"), outcome("1.30096.5"),
        ]))
        #expect(best.remote?.shortVersion == "1.30096.5")
    }

    /// Order must not decide it — the GA endpoint is listed first in the registry
    /// and today the rollout endpoint is the one that's ahead.
    @Test func orderDoesNotDecideIt() throws {
        let ascending = try #require(VendorProbeSource.best(of: [
            outcome("1.30096.1"), outcome("1.30096.5"),
        ]))
        let descending = try #require(VendorProbeSource.best(of: [
            outcome("1.30096.5"), outcome("1.30096.1"),
        ]))
        #expect(ascending.remote?.shortVersion == descending.remote?.shortVersion)
    }

    /// A broken endpoint must not drag down a working one, or adding the second
    /// endpoint would make detection *less* reliable than one alone.
    @Test func aFailingEndpointDoesNotSuppressAWorkingOne() throws {
        let best = try #require(VendorProbeSource.best(of: [
            outcome(nil, failure: .httpStatus(500)), outcome("1.30096.5"),
        ]))
        #expect(best.remote?.shortVersion == "1.30096.5")
    }

    /// When everything failed we still report a concrete failure, so the health
    /// record and the log name a reason instead of a bare "no version".
    @Test func allFailedStillReportsAFailure() throws {
        let best = try #require(VendorProbeSource.best(of: [
            outcome(nil, failure: .httpStatus(500)),
            outcome(nil, failure: .versionPatternNoMatch(sampleBytes: 10)),
        ]))
        #expect(best.remote == nil)
        #expect(best.failure != nil)
    }

    @Test func noOutcomesIsNil() {
        #expect(VendorProbeSource.best(of: []) == nil)
    }

    /// The tie is the interesting case, and it is NOT a coin flip. Only one of
    /// Claude's endpoints states a publish time, and the ramp is the only window
    /// in which that time is obtainable: `ReleaseTimelineStore.record` logs each
    /// version once at first sighting, so a version whose exact date we didn't
    /// capture before the endpoints converged is stuck as an estimated window
    /// forever. Letting registry order win a tie threw that away.
    @Test func aTieGoesToTheOutcomeCarryingAPublishDate() throws {
        let dated = Date(timeIntervalSince1970: 1_786_747_824)
        // Both orderings: the bare answer must not win by being listed first.
        for pair in [
            [outcome("1.30096.5", tag: "ga"),
             outcome("1.30096.5", publishedAt: dated, tag: "rollout")],
            [outcome("1.30096.5", publishedAt: dated, tag: "rollout"),
             outcome("1.30096.5", tag: "ga")],
        ] {
            let best = try #require(VendorProbeSource.best(of: pair))
            #expect(best.recipeID.hasSuffix("rollout"))
            #expect(best.remote?.publishedAt == dated)
        }
    }

    /// A *newer* version still wins even if the older answer is the richer one —
    /// the publish date is a tie-break, never a reason to report a stale version.
    @Test func aRicherOutcomeNeverBeatsANewerVersion() throws {
        let best = try #require(VendorProbeSource.best(of: [
            outcome("1.30096.1", publishedAt: Date(), downloadURL: URL(string: "https://x/a.zip")),
            outcome("1.30096.5"),
        ]))
        #expect(best.remote?.shortVersion == "1.30096.5")
    }

    /// With neither side dated, an installable answer beats a detection-only one,
    /// so adding a detection-only endpoint can't silently kill one-click.
    @Test func aTieWithoutDatesGoesToTheInstallableAnswer() throws {
        let best = try #require(VendorProbeSource.best(of: [
            outcome("1.30096.5", tag: "detect"),
            outcome("1.30096.5", downloadURL: URL(string: "https://x/a.zip"), tag: "install"),
        ]))
        #expect(best.recipeID.hasSuffix("install"))
    }
}

/// The registry shape the Claude pair depends on. Offline: these are the
/// assumptions that, if quietly broken by a later edit, would put detection back
/// where it was on 2026-08-15 — blind for the length of a rollout ramp.
@Suite struct ClaudeRolloutRecipeTests {

    private static let bundleID = "com.anthropic.claudefordesktop"

    private var recipes: [VendorProbeRecipe] {
        VendorProbeRegistry.recipes.filter { $0.bundleID == Self.bundleID }
    }

    @Test func stableKeepsBothEndpointsAndLatestHasItsOwn() throws {
        let stable = recipes.filter { $0.channel == .stable }
        #expect(Set(stable.compactMap(\.variant)) == ["ga", "rollout"])
        #expect(stable.allSatisfy { !$0.url.absoluteString.contains("channelUuid") })
        let latest = recipes.filter { $0.channel == .latest }
        #expect(latest.count == 1)
        let endpoint = try #require(latest.first?.url)
        let query = try #require(URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.contains(URLQueryItem(name: "os_version", value: "__HOST_OS_VERSION__")))
        #expect(query.contains(URLQueryItem(name: "device_id", value: "__IDENTITY__")))
        #expect(query.contains(URLQueryItem(
            name: "channelUuid", value: "77a14fc4-808e-4345-ac3e-090be671bf94")))
    }

    @Test(arguments: [
        (#"{"preferences":{"releaseChannel":"latest"}}"#, ReleaseChannel.latest),
        (#"{"preferences":{"releaseChannel":"stable","ancientJournal":"latest"}}"#, .stable),
        (#"{"preferences":{"ancientJournal":"latest"}}"#, .latest),
        (#"{"preferences":{"releaseChannel":"invalid","ancientJournal":"latest"}}"#, .latest),
        (#"{"releaseChannel":"latest"}"#, .stable),
        (#"{"preferences":{"releaseChannel":true}}"#, .stable),
        ("{", .stable),
    ])
    func readsClaudesStoredChannel(json: String, expected: ReleaseChannel) {
        let preference = ClaudeDesktopChannel.releaseChannel(in: Data(json.utf8))
        #expect(ClaudeDesktopChannel.resolve(preference: preference).channel == expected)
    }

    @Test func managedAndOlderCopiesReadAsStable() {
        #expect(ClaudeDesktopChannel.resolve(preference: "latest", management: .managed).channel == .stable)
        #expect(ClaudeDesktopChannel.resolve(preference: "latest", management: .undetermined).channel == .undetermined)
        #expect(ClaudeDesktopChannel.resolve(preference: "stable", management: .undetermined).channel == .stable)
        #expect(ClaudeDesktopChannel.resolve(preference: "latest", installedVersion: "4.28.0").channel == .stable)
        #expect(ClaudeDesktopChannel.resolve(preference: "latest", installedVersion: "4.29.0").channel == .latest)
    }

    @Test func onlyDesktopPoliciesAffectTheChannel() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let user = root.appendingPathComponent("test-user", isDirectory: true)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let activePolicy = try PropertyListSerialization.data(
            fromPropertyList: ["disableAutoUpdates": true], format: .xml, options: 0)
        let noOp = try PropertyListSerialization.data(
            fromPropertyList: ["deploymentMode": "any"], format: .xml, options: 0)
        try activePolicy.write(to: root.appendingPathComponent("com.anthropic.claudecode.plist"))
        #expect(ClaudeDesktopChannel.managedPreferences(in: root, user: "test-user") == .unmanaged)

        let devicePolicy = root.appendingPathComponent("com.anthropic.claudefordesktop.plist")
        let userPolicy = user.appendingPathComponent("com.anthropic.claudefordesktop.plist")
        try noOp.write(to: devicePolicy)
        #expect(ClaudeDesktopChannel.managedPreferences(in: root, user: "test-user") == .unmanaged)
        let unknownPolicy = try PropertyListSerialization.data(
            fromPropertyList: ["UnexpectedPolicy": true], format: .xml, options: 0)
        try unknownPolicy.write(to: devicePolicy)
        #expect(ClaudeDesktopChannel.managedPreferences(in: root, user: "test-user") == .undetermined)
        try activePolicy.write(to: userPolicy)
        #expect(ClaudeDesktopChannel.managedPreferences(in: root, user: "test-user") == .managed)
        try fm.removeItem(at: userPolicy)
        try Data("unreadable policy".utf8).write(to: devicePolicy)
        #expect(ClaudeDesktopChannel.managedPreferences(in: root, user: "test-user") == .managed)
    }

    @Test func latestReadsThePublishedVersionDateAndZIPDigest() throws {
        let latest = try #require(recipes.first { $0.channel == .latest })
        let response = """
            {"currentRelease":"6.6695.0","releases":[{"version":"6.6695.0","updateTo":\
            {"version":"6.6695.0","pub_date":"2026-11-17T14:52:12.376020",\
            "url":"https://downloads.claude.ai/releases-latest/darwin/universal/6.6695.0/\
            Claude-82d7d93a9d84003697aee8216ab3a46012e8e2b6.zip",\
            "sha256":"76016338f630dea98d1c1c0fe5dd927a6d5fb100517b179f2e846b483354a5d4"}}]}
            """
        #expect(VendorProbeRecipe.extractVersion(from: response, pattern: latest.versionPattern) == "6.6695.0")
        #expect(VendorProbeRecipe.extractVersion(
            from: response, pattern: try #require(latest.publishedAtPattern)) == "2026-11-17T14:52:12.376020")
        let install = try #require(latest.install)
        guard case .bodyPattern(let pattern) = install.urlSource else {
            Issue.record("Latest must use the ZIP from the vendor response")
            return
        }
        #expect(VendorProbeRecipe.extractVersion(from: response, pattern: pattern)?
            .hasSuffix("/releases-latest/darwin/universal/6.6695.0/Claude-82d7d93a9d84003697aee8216ab3a46012e8e2b6.zip") == true)
        #expect(install.checksumFormat == .sha256Hex)
        #expect(VendorProbeRecipe.extractVersion(from: response, pattern: try #require(install.checksumPattern))
            == "76016338f630dea98d1c1c0fe5dd927a6d5fb100517b179f2e846b483354a5d4")

        let stable = response.replacingOccurrences(of: "/releases-latest/", with: "/releases/")
        let stale = response.replacingOccurrences(of: "/6.6695.0/", with: "/6.6395.0/")
        #expect(VendorProbeRecipe.extractVersion(from: stable, pattern: latest.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: stale, pattern: latest.versionPattern) == nil)
    }

    @Test func theInstallerSweepChecksTheBundledChannelMapping() throws {
        let asar = TestScratch.file("claude-channel-map")
        defer { try? FileManager.default.removeItem(at: asar) }
        let current = "77a14fc4-808e-4345-ac3e-090be671bf94"
        let rotated = "bce73019-afd1-4838-925b-57aacc484abe"
        func map(_ id: String) -> String {
            #"var channels={stable:null,latest:"\#(id)",staggered:"51760d71-67e2-4366-9bf5-4221cda21f61"};"#
        }
        func warnings(_ payload: String) throws -> [String] {
            try Data(payload.utf8).write(to: asar)
            return ClaudeDesktopChannel.installerWarnings(asar: asar, version: "4.29.0")
        }
        #expect(ClaudeDesktopChannel.installerWarnings(asar: asar, version: "4.28.0").isEmpty)
        #expect(ClaudeDesktopChannel.installerWarnings(asar: asar, version: "4.29.0").first?
            .hasPrefix("claudeLatestChannelUnverified:") == true)
        #expect(try warnings("\u{0}" + map(current) + map(current.uppercased())).isEmpty)
        #expect(try warnings(map(rotated)) == [
            "claudeLatestChannelChanged: the bundled map contains \(rotated). The Latest probe uses \(current)"
        ])
        #expect(try warnings("var unrelated = \"\(current)\";").first?
            .hasPrefix("claudeLatestChannelUnverified:") == true)
        #expect(try warnings(map(current) + map(rotated)).first?
            .hasPrefix("claudeLatestChannelUnverified:") == true)
        #expect(try warnings(map(current) + map("missing")).first?
            .hasPrefix("claudeLatestChannelUnverified:") == true)
    }

    /// The GA endpoint must stay id-free — it is the answer for a machine whose
    /// `ant-did` we can't read, and the reason the pair degrades gracefully.
    @Test func theGAEndpointNeedsNoIdentity() throws {
        let ga = try #require(recipes.first { $0.variant == "ga" })
        #expect(ga.identities.isEmpty)
        #expect(!ga.url.absoluteString.contains("device_id"))
    }

    @Test func theRolloutEndpointReadsClaudesOwnDeviceID() throws {
        let rollout = try #require(recipes.first { $0.variant == "rollout" })
        let identity = try #require(rollout.identities.first)
        #expect(identity.displayPath == "~/Library/Application Support/Claude/ant-did")
        #expect(rollout.url.absoluteString.contains("device_id=\(identity.placeholder)"))
    }

    /// The rollout endpoint's real 2026-08-15 body. Pinning the patterns against a
    /// captured response is the repo's rule for fragile recipes: a regex that only
    /// ever ran against a live endpoint proves nothing once the endpoint moves.
    private static let capturedBody = """
        {"currentRelease":"1.30096.5","releases":[{"version":"1.30096.5","updateTo":\
        {"name":"Claude 1.30096.5","version":"1.30096.5",\
        "pub_date":"2026-08-14T22:50:24.042387",\
        "url":"https://downloads.claude.ai/releases/darwin/universal/1.30096.5/\
        Claude-6e13464cbd9c3dc0501fe5ecb0568e3d3e9ea77a.zip",\
        "notes":"Production Release - No Notes"}}]}
        """

    @Test func thePatternsMatchTheCapturedResponse() throws {
        let rollout = try #require(recipes.first { $0.variant == "rollout" })

        #expect(
            VendorProbeRecipe.extractVersion(
                from: Self.capturedBody, pattern: rollout.versionPattern) == "1.30096.5")

        // `currentRelease`, not the first `version` — the two agree here, so pin
        // that the pattern actually keys on the authoritative field.
        #expect(rollout.versionPattern.contains("currentRelease"))

        let published = try #require(rollout.publishedAtPattern)
        #expect(
            VendorProbeRecipe.extractVersion(from: Self.capturedBody, pattern: published)
                == "2026-08-14T22:50:24.042387")

        let install = try #require(rollout.install)
        guard case .bodyPattern(let pattern) = install.urlSource else {
            Issue.record("rollout install must read the URL out of the same body")
            return
        }
        #expect(
            VendorProbeRecipe.extractVersion(from: Self.capturedBody, pattern: pattern)?
                .hasSuffix("Claude-6e13464cbd9c3dc0501fe5ecb0568e3d3e9ea77a.zip") == true)
    }

    /// The rollout body as served 2026-10-07: `updateTo` now carries a hex
    /// `sha256` (and `size`) of its zip. That zip, downloaded the same day, hashed
    /// to this `sha256` and was exactly `size` bytes.
    private static let digestBody = """
        {"currentRelease":"1.46388.4","releases":[{"version":"1.46388.4","updateTo":\
        {"name":"Claude 1.46388.4","version":"1.46388.4","pub_date":"2026-09-05T02:38:08.781303",\
        "url":"https://downloads.claude.ai/releases/darwin/universal/1.46388.4/\
        Claude-50e62f90a2c85243eef42913398f7c8f1534abef.zip",\
        "notes":"Production Release - No Notes",\
        "sha256":"494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617","size":355648442}}]}
        """

    @Test(arguments: [ReleaseChannel.stable, .latest])
    func squirrelKeepsTheAnnouncedArchiveAndItsMetadataTogether(_ channel: ReleaseChannel) async throws {
        let registered = try #require(recipes.first { $0.channel == channel && $0.variant != "ga" })
        func entries(_ body: String) throws -> [[String: Any]] {
            let text = channel == .latest ? body.replacingOccurrences(of: "/releases/", with: "/releases-latest/") : body
            let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            return try #require(json?["releases"] as? [[String: Any]])
        }
        let old = try entries(Self.capturedBody)
        let current = try entries(Self.digestBody)
        func probe(_ version: String, _ releases: [[String: Any]]) async throws -> RemoteVersion {
            let data = try JSONSerialization.data(withJSONObject: ["currentRelease": version, "releases": releases])
            let body = String(decoding: data, as: UTF8.self)
            let server = try RecipeVerificationTests.StubServer(body: body)
            defer { server.stop() }
            // The fixture endpoint has no device identity. Use the registered response rules unchanged.
            let recipe = VendorProbeRecipe(
                bundleID: registered.bundleID, url: server.url, mode: registered.mode,
                versionPattern: registered.versionPattern, publishedAtPattern: registered.publishedAtPattern,
                install: registered.install, channel: channel, variant: registered.variant)
            let result = await VendorProbeSource().probeOutcome(recipe)
            return try #require(result.remote)
        }
        let newer = try await probe("1.46388.4", old + current)
        #expect(newer.shortVersion == "1.46388.4")
        #expect(newer.downloadURL?.lastPathComponent == "Claude-50e62f90a2c85243eef42913398f7c8f1534abef.zip")
        #expect(newer.expectedSHA256 == "494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617")
        #expect(newer.publishedAt == ReleaseDate.parse("2026-09-05T02:38:08.781303"))

        let earlier = try await probe("1.30096.5", current + old)
        #expect(earlier.shortVersion == "1.30096.5")
        #expect(earlier.downloadURL?.lastPathComponent == "Claude-6e13464cbd9c3dc0501fe5ecb0568e3d3e9ea77a.zip")
        #expect(earlier.expectedSHA256 == nil)
        #expect(earlier.publishedAt == ReleaseDate.parse("2026-08-14T22:50:24.042387"))
    }

    @Test func squirrelRefusesContradictoryVersionsAndDuplicateOffers() throws {
        let body = Self.digestBody
        let root = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let entries = try #require(root["releases"] as? [[String: Any]])
        let duplicate = try JSONSerialization.data(withJSONObject: ["currentRelease": "1.46388.4", "releases": entries + entries])
        for invalid in [
            body.replacingOccurrences(of: #""currentRelease":"1.46388.4""#, with: #""currentRelease":"1.46388.5""#),
            body.replacingOccurrences(of: #""version":"1.46388.4","pub_date""#, with: #""version":"1.46388.3","pub_date""#),
            body.replacingOccurrences(of: "/1.46388.4/", with: "/1.46388.3/"),
            body.replacingOccurrences(of: "/releases/", with: "/releases-latest/"),
            String(decoding: duplicate, as: UTF8.self),
        ] {
            #expect(com_anthropic_claudefordesktop.releaseBody(from: invalid, channel: .stable) == nil)
        }
    }

    private func rolloutChecksumPattern() throws -> String {
        let rollout = try #require(recipes.first { $0.variant == "rollout" })
        let spec = try #require(rollout.install)
        #expect(spec.checksumFormat == .sha256Hex)
        return try #require(spec.checksumPattern)
    }

    /// The rollout zip is checked against the `sha256` beside its URL; the
    /// 2026-08-15 body, which had none, reads nothing.
    @Test func theRolloutEndpointChecksItsOwnZipsSHA256() throws {
        let pattern = try rolloutChecksumPattern()
        #expect(VendorProbeRecipe.extractVersion(from: Self.digestBody, pattern: pattern)
            == "494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617")
        #expect(VendorProbeRecipe.extractVersion(from: Self.capturedBody, pattern: pattern) == nil)

        let reordered = Self.digestBody.replacingOccurrences(
            of: #"{"name":"Claude 1.46388.4""#,
            with: #"{"sha256":"494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617","name":"Claude 1.46388.4""#)
            .replacingOccurrences(
                of: #","sha256":"494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617","size""#,
                with: #","size""#)
        #expect(reordered != Self.digestBody)
        #expect(VendorProbeRecipe.extractVersion(from: reordered, pattern: pattern)
            == "494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617")
    }

    /// The install reads the FIRST zip URL in the body. If that entry has no
    /// `sha256`, nothing is read — not a later release's digest, which would
    /// refuse the good download the URL names.
    @Test func aDigestlessFirstReleaseReadsNothingRatherThanALaterOne() throws {
        let later = #",{"version":"1.29000.1","updateTo":{"url":"https://downloads.claude.ai/releases/darwin/universal/1.29000.1/Claude-0000000000000000000000000000000000000000.zip","sha256":"\#(String(repeating: "a", count: 64))"}}"#
        let body = Self.capturedBody.replacingOccurrences(of: "}}]}", with: "}}" + later + "]}")
        #expect(body.contains(String(repeating: "a", count: 64)))
        let rollout = try #require(recipes.first { $0.variant == "rollout" })
        guard case .bodyPattern(let url) = try #require(rollout.install).urlSource else { return }
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: url)?
            .hasSuffix("Claude-6e13464cbd9c3dc0501fe5ecb0568e3d3e9ea77a.zip") == true)
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: try rolloutChecksumPattern()) == nil)
    }

    /// The GA endpoint is a bare 307: no digest to read, so it declares no
    /// checksum, and `best` hands over whole outcomes — when GA wins, its install
    /// carries no SHA-256 rather than the rollout endpoint's, which names a
    /// different zip whenever the two disagree.
    @Test func theGAEndpointNeverCarriesTheRolloutDigest() throws {
        let ga = try #require(recipes.first { $0.variant == "ga" })
        let rollout = try #require(recipes.first { $0.variant == "rollout" })
        #expect(try #require(ga.install).checksumPattern == nil)

        // Each outcome built the way the probe builds it, from ITS OWN body: the
        // GA `Location` (2026-10-07) and the rollout JSON above.
        func outcome(_ recipe: VendorProbeRecipe, body: String) throws -> ProbeOutcome {
            let spec = try #require(recipe.install)
            guard case .bodyPattern(let urlPattern) = spec.urlSource else {
                throw CocoaError(.featureUnsupported)
            }
            let version = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern))
            let url = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: urlPattern).flatMap(URL.init))
            let checksum = spec.checksumPattern.flatMap { VendorProbeRecipe.extractVersion(from: body, pattern: $0) }
            return ProbeOutcome(
                recipeID: recipe.recipeID, bundleID: recipe.bundleID, channel: recipe.channel,
                remote: VendorProbeSource.makeRemoteVersion(
                    recipe: recipe, version: version, install: spec, plan: (url, checksum),
                    resolvedDownload: nil),
                failure: nil)
        }
        let gaLocation = "https://downloads.claude.ai/releases/darwin/universal/2.19675.1/Claude-8613680e2e16d90700c039e084a7883f321ed4e3.zip"
        let gaOutcome = try outcome(ga, body: gaLocation)
        let rolloutOutcome = try outcome(rollout, body: Self.digestBody)
        #expect(gaOutcome.remote?.expectedSHA256 == nil)
        #expect(rolloutOutcome.remote?.expectedSHA256
            == "494c3c6e791c5c0a5041371f8234a6dffa9c9426165d5ef4c7dbcf85ade58617")

        let best = try #require(VendorProbeSource.best(of: [gaOutcome, rolloutOutcome]))
        #expect(best.remote?.downloadURL?.absoluteString == gaLocation)
        #expect(best.remote?.expectedSHA256 == nil)
        #expect(best.remote?.expectedSHA512 == nil)
    }

    /// The endpoint's `pub_date` carries no timezone, which `ISO8601DateFormatter`
    /// rejects outright — before this it read as "no release time" and Claude
    /// stayed out of the Release Log. Read as UTC: the stamp is 39s after the
    /// artifact's `Last-Modified: Fri, 14 Aug 2026 22:49:45 GMT`.
    @Test func theZonelessPubDateParsesAsUTC() throws {
        let parsed = try #require(ReleaseDate.parse("2026-08-14T22:50:24.042387"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: parsed)
        #expect(parts.year == 2026 && parts.month == 8 && parts.day == 14)
        #expect(parts.hour == 22 && parts.minute == 50 && parts.second == 24)

        // Whole seconds too, and a zoned stamp must still win its own formatter.
        #expect(ReleaseDate.parse("2026-08-14T22:50:24") != nil)
        #expect(ReleaseDate.parse("2026-08-14T22:50:24Z") == ReleaseDate.parse("2026-08-14T22:50:24"))
    }
}
