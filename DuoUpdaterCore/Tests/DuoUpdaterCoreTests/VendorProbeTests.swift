import Testing
import Foundation
@testable import DuoUpdaterCore

// MARK: - Version extraction (the fragile, format-specific core)

@Test func extractsVersionFromDmgFilename() {
    let v = VendorProbeRecipe.extractVersion(
        from: "ToDesk_4.7.6.0.dmg",
        pattern: #"_(\d+(?:\.\d+){1,3})\.dmg$"#
    )
    #expect(v == "4.7.6.0")
}

// HBuilderX Alpha — alpha.json carries a short "displayVersion" before the real
// "version" pre-release string. The recipe pattern must skip displayVersion and
// capture the full "-alpha" build (which matches the installed CFBundleShortVersionString).
@Test func extractsHBuilderXAlphaVersionFromConfigJSON() {
    let recipe = try! #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "io.dcloud.HBuilderXAlpha" })
    #expect(recipe.channel == .alpha)  // linchpin: must match the app's detected channel
    let body = #"{"displayVersion":"5.11","version":"5.11.2026052520-alpha","release":"https://x"}"#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern)
        == "5.11.2026052520-alpha")
}

// ToDesk — the recipe reads the vendor's config API, whose rows carry both the GA
// release (`mac_version` / `mac_link`) and a percentage rollout (`mac_version_gray` /
// `mac_link_gray`) that is newer than GA. Only GA may come out: reading a gray row
// offers every install the build the vendor gives to a slice of users.
//
// The rows below are verbatim from a real response, trimmed to the ones that
// neighbour the anchor: GA, gray, DaaS (enterprise) and the `mac_downloader_*`
// installer app. In the response they come in `id` order, GA first, and an
// unanchored pkg-filename pattern happens to land GA there — so the same rows are
// also asserted with the gray and near-miss rows moved ahead of GA, which is the
// order that tells a GA anchor from a first-match one. `mac_downloader_version`
// holds the GA value in this response, so a pattern that drifted onto that row
// would still pass here; nothing in real data can tell those two apart today.
private let todeskGAFirstRows = [
    #"{"id":8,"type":1,"name":"mac_version","value":"4.10.1.0"}"#,
    #"{"id":9,"type":1,"name":"mac_release_date","value":"2026.8.28"}"#,
    #"{"id":10,"type":1,"name":"mac_link","value":"https://dl.todesk.com/macos/ToDesk_4.10.1.0.pkg"}"#,
    #"{"id":67,"type":1,"name":"mac_link_new","value":"https://dl.todesk.com/macos/ToDesk_4.10.1.0.pkg"}"#,
    #"{"id":78,"type":1,"name":"mac_gray_percent","value":"10"}"#,
    #"{"id":80,"type":1,"name":"mac_link_gray","value":"https://dl.todesk.com/macos/ToDesk_5.1.0.0.pkg"}"#,
    #"{"id":81,"type":1,"name":"mac_version_gray","value":"5.1.0.0"}"#,
    #"{"id":90,"type":1,"name":"daas_mac_link","value":"https://dl.todesk.com/daas/mac/ToDesk_DaaS_v1.1.0.1.pkg"}"#,
    #"{"id":91,"type":1,"name":"daas_mac_version","value":"1.1.0.1"}"#,
    #"{"id":94,"type":1,"name":"daas_mac_link_gray","value":"https://dl.todesk.com/daas/mac/ToDesk_DaaS-v1.1.0.1_392.pkg"}"#,
    #"{"id":153,"type":1,"name":"mac_downloader_version","value":"4.10.1.0"}"#,
    #"{"id":159,"type":1,"name":"mac_downloader_version_gray","value":"5.1.0.0"}"#,
]

private func todeskConfigBody(_ rows: [String]) -> String {
    #"{"code":200000,"data":{"list":["# + rows.joined(separator: ",") + "]}}"
}

@Test(arguments: [
    todeskGAFirstRows,
    // Gray, DaaS and installer-app rows ahead of GA.
    Array(todeskGAFirstRows[4...]) + Array(todeskGAFirstRows[..<4]),
])
func todeskReadsGAConfigRowNotTheGrayRollout(rows: [String]) throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.youqu.todesk.mac" })
    #expect(recipe.url.absoluteString == "https://www.todesk.com/api/config/getConfig?type=1")
    let body = todeskConfigBody(rows)

    let version = VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern)
    #expect(version == "4.10.1.0")
    #expect(version != "5.1.0.0")

    // The install URL is built from the RESOLVED version, and must be the
    // response's own GA `mac_link` — never its `mac_link_gray`.
    let spec = try #require(recipe.install)
    #expect(spec.kind == .pkg)
    guard case .versionTemplate(let template) = spec.urlSource else {
        Issue.record("expected a version template"); return
    }
    let installURL = template.replacingOccurrences(of: "{version}", with: try #require(version))
    let gaLink = VendorProbeRecipe.extractVersion(
        from: body, pattern: #""name":"mac_link","value":"([^"]+)""#)
    let grayLink = VendorProbeRecipe.extractVersion(
        from: body, pattern: #""name":"mac_link_gray","value":"([^"]+)""#)
    #expect(gaLink != nil && grayLink != nil)  // fixture guard: both links present
    #expect(installURL == gaLink)
    #expect(installURL != grayLink)
}

// Spotify — has no cheap version API; the version is read from the bundled
// Info.plist inside the 1.8MB stub-installer zip via the .zipEntryPlist mode.
// Can't exercise the network+unzip offline, so assert the recipe wiring and that
// the validator accepts a real dotted version while rejecting the binary-plist
// header / non-version noise the extractor would otherwise see on a bad parse.
@Test func spotifyZipPlistRecipeIsWiredAndValidatesVersion() {
    let recipe = try! #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.spotify.client" })
    guard case let .zipEntryPlist(entry, key) = recipe.mode else {
        Issue.record("expected .zipEntryPlist mode"); return
    }
    #expect(entry == "Install Spotify.app/Contents/Info.plist")
    #expect(key == "CFBundleShortVersionString")
    // versionPattern is the final validator over the plist value.
    #expect(VendorProbeRecipe.extractVersion(from: "1.2.92.148", pattern: recipe.versionPattern) == "1.2.92.148")
    #expect(VendorProbeRecipe.extractVersion(from: "bplist00", pattern: recipe.versionPattern) == nil)
    #expect(VendorProbeRecipe.extractVersion(from: "Spotify", pattern: recipe.versionPattern) == nil)
    // One-click install pulls the always-latest universal dmg (fixed URL).
    guard case let .fixed(url) = recipe.install?.urlSource else {
        Issue.record("expected fixed dmg install source"); return
    }
    #expect(url.absoluteString == "https://download.scdn.co/SpotifyARM64.dmg")
    #expect(recipe.install?.kind == .dmg)
}

// Alcove — the vendor retired `update.tryalcove.com` (NXDOMAIN, 2026-08-09), so
// the public fallback reads the `/latest` metadata document instead, the first
// public surface that keeps pace with the licensed channel.
@Test func alcoveProbesTheLiveMetadataEndpointAndStaysDetectionOnly() {
    let recipe = try! #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.henrikruscon.Alcove" })
    // The dead host must not survive anywhere in the recipe.
    #expect(!recipe.url.absoluteString.contains("update.tryalcove.com"))
    #expect(recipe.url.absoluteString == "https://download.tryalcove.com/latest")

    // A real response, verbatim. `minimum_system_version` is the trap: it also
    // ends in `version`, so an unanchored pattern reads "15 Sequoia" — or worse,
    // silently matches it the day the key order changes.
    let body = #"{"version":"1.7.9","build":203,"published_at":"2026-06-30T20:57:57.000Z""#
        + #","assets":[{"name":"Alcove.zip","size_bytes":15269999}]"#
        + #","minimum_system_version":"15 Sequoia"}"#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern) == "1.7.9")
    #expect(VendorProbeRecipe.extractVersion(
        from: #"{"minimum_system_version":"15 Sequoia"}"#,
        pattern: recipe.versionPattern) == nil)
    // Segment count isn't pinned, so a future 1.8 or 1.8.0.1 still reads.
    #expect(VendorProbeRecipe.extractVersion(
        from: #"{"version":"1.8","build":210}"#, pattern: recipe.versionPattern) == "1.8")
    #expect(VendorProbeRecipe.extractVersion(
        from: #"{"version":"1.8.0.1"}"#, pattern: recipe.versionPattern) == "1.8.0.1")

    // DETECTION ONLY, deliberately. The dmg on this same host is the trial build
    // and trails this metadata (1.7.9 here vs 1.7.7 in the bundle on 2026-08-09),
    // so an install spec would install 1.7.7, keep reporting 1.7.9, and re-offer
    // the update forever.
    #expect(recipe.install == nil,
            "the public dmg lags this metadata — installing it would be a phantom update")

    // This probe endpoint carries no release notes, so `changelogURL` stays as the
    // web-view fallback for a recipe miss.
    #expect(recipe.changelogURL?.absoluteString == "https://www.tryalcove.com/changelog")

    // Notes now come from a RECIPE again, and not from the host this assertion
    // used to say was gone. The old changelog recipe read `update.tryalcove.com`,
    // which is NXDOMAIN, and was removed for that reason — but the reason was that
    // one host, not "Alcove has no readable notes". `api.tryalcove.com/changelog`
    // is a different surface: public, unauthenticated (unlike the license-gated
    // update endpoint on the same host), and structured, with its newest release
    // matching the installed copy on 2026-08-22.
    let changelog = try! #require(
        ChangelogRecipeRegistry.recipe(forBundleID: "com.henrikruscon.Alcove"))
    #expect(changelog.structuredFormat == .alcoveChangelog)
    #expect(changelog.source.host == "api.tryalcove.com")
    #expect(!changelog.source.absoluteString.contains("update.tryalcove.com"))
}

@Test func extractsClaudeVersionFromRedirectLocationPath() {
    // Claude's `dmg/latest/redirect` 307s here; the version is a path segment,
    // not the filename (the filename is a content hash). The pattern must read
    // the directory between `/darwin/universal/` and the next slash.
    let location =
        "https://downloads.claude.ai/releases/darwin/universal/1.9659.4/Claude-8cc65547f75f6ddd5b8ff0e04d3a2c450a970ccc.dmg"
    let v = VendorProbeRecipe.extractVersion(
        from: location,
        pattern: #"/darwin/universal/([0-9]+\.[0-9]+\.[0-9]+)/"#
    )
    #expect(v == "1.9659.4")
}

@Test func extractsVersionWithGenericPattern() {
    // No capture group → whole match is used.
    let v = VendorProbeRecipe.extractVersion(
        from: "App-2.10.3.pkg",
        pattern: #"\d+\.\d+\.\d+"#
    )
    #expect(v == "2.10.3")
}

@Test func extractsVersionFromJSONBody() {
    let body = #"{"platform":"mac","latest":"3.2.1","url":"https://x/y.dmg"}"#
    let v = VendorProbeRecipe.extractVersion(
        from: body,
        pattern: #""latest"\s*:\s*"([\d.]+)""#
    )
    #expect(v == "3.2.1")
}

@Test func returnsNilWhenPatternDoesNotMatch() {
    let v = VendorProbeRecipe.extractVersion(
        from: "no-version-here.dmg",
        pattern: #"_(\d+\.\d+)\.dmg$"#
    )
    #expect(v == nil)
}

@Test func returnsNilForInvalidPattern() {
    let v = VendorProbeRecipe.extractVersion(from: "1.2.3", pattern: "([")
    #expect(v == nil)
}

// Regression: a structured body whose app version is listed first, followed by
// unrelated higher version-shaped numbers (plugin versions). First-match must
// win; highest-match would wrongly grab the plugin number — the HBuilderX trap.
@Test func firstMatchBeatsLaterHigherPluginVersions() {
    let body = #"{"version":"5.07.2026041006","plugins":[{"version":"8.0.0"},{"version":"1.2.3"}]}"#
    let pat = #""version"\s*:\s*"([0-9][0-9.]*)""#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pat) == "5.07.2026041006")
    // Highest would pick the unrelated plugin version — which is why selectHighest
    // must stay opt-in, not the default.
    #expect(VendorProbeRecipe.highestVersion(from: body, pattern: pat) == "8.0.0")
}

// Ascending Sparkle appcast: highestVersion picks the newest, first-match would
// grab the oldest. This is the case selectHighest exists for (VLC).
@Test func highestVersionPicksNewestFromAscendingFeed() {
    let xml = #"<item sparkle:version="3.0.14"/><item sparkle:version="3.0.20"/><item sparkle:version="3.0.23"/>"#
    let pat = #"sparkle:version="([0-9.]+)""#
    #expect(VendorProbeRecipe.extractVersion(from: xml, pattern: pat) == "3.0.14")
    #expect(VendorProbeRecipe.highestVersion(from: xml, pattern: pat) == "3.0.23")
}

@Test func extractsSurgeVersionFromSparkleShortVersionString() {
    let xml = """
    <item>
      <title>Surge Mac</title>
      <sparkle:shortVersionString>6.6.0</sparkle:shortVersionString>
      <sparkle:version>11270</sparkle:version>
      <description>Fixes and improvements.</description>
    </item>
    """
    let pat = #"<sparkle:shortVersionString>([0-9]+(?:\.[0-9]+){1,2})</sparkle:shortVersionString>"#
    #expect(VendorProbeRecipe.extractVersion(from: xml, pattern: pat) == "6.6.0")
}

@Test func takesFirstVersionWhenSeveralPresent() {
    // First match wins — keep recipe patterns specific to avoid grabbing the
    // wrong number (e.g. a macOS minimum) on a busy filename/body.
    let v = VendorProbeRecipe.extractVersion(
        from: "Foo_5.1.2_macos11.dmg",
        pattern: #"_(\d+(?:\.\d+){1,3})_"#
    )
    #expect(v == "5.1.2")
}

// MARK: - OrbStack multi-channel appcast (cross-channel containment)

/// One appcast carries every channel as separate `<item>`s. Each OrbStack recipe
/// is anchored to its own `<sparkle:channel>` tag and tempered so it can't reach
/// past `</item>` into a neighbouring item — so a user is only ever offered their
/// channel's build, even if the feed reorders or a channel's item lacks a version.
private func orbStackVersionPattern(_ channel: ReleaseChannel) -> String {
    VendorProbeRegistry.recipes.first {
        $0.bundleID == "dev.kdrag0n.MacVirt" && $0.channel == channel
    }!.versionPattern
}

@Test func orbStackChannelsResolveToTheirOwnItem() {
    let feed = """
    <item>
      <sparkle:channel>stable</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.1.3_20115_arm64.dmg" />
    </item>
    <item>
      <sparkle:channel>beta</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.0_20200_arm64.dmg" />
    </item>
    """
    #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: orbStackVersionPattern(.stable)) == "20115")
    #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: orbStackVersionPattern(.beta)) == "20200")
}

/// The whole point of the tempering: a channel whose own item carries no version
/// must resolve to nil — NOT bleed into the next item's (different-channel) build.
@Test func orbStackDoesNotLeakAcrossItems() {
    let feed = """
    <item>
      <sparkle:channel>stable</sparkle:channel>
    </item>
    <item>
      <sparkle:channel>beta</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v9.9.9_99999_arm64.dmg" />
    </item>
    """
    // Stable has no OrbStack_v before </item> → must be nil, not the beta 9.9.9.
    #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: orbStackVersionPattern(.stable)) == nil)
    #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: orbStackVersionPattern(.beta)) == "99999")
}

/// The same appcast has new items with the enclosure first and older ones with
/// the channel first. Give each channel a distinct build to expose cross-talk.
@Test func orbStackBindsVersionAndInstallerRegardlessOfChannelOrder() throws {
    let feed = """
    <item>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_arm64.dmg" length="379210467" />
      <sparkle:deltas>
        <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack25366-25365.delta" sparkle:deltaFrom="25365" />
      </sparkle:deltas>
      <sparkle:channel>canary</sparkle:channel>
    </item>
    <item>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.6_21126_arm64.dmg" />
      <sparkle:channel>stable</sparkle:channel>
    </item>
    <item>
      <sparkle:channel>stable</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.5_21124_arm64.dmg" />
    </item>
    <item>
      <sparkle:channel>beta</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.7_21127_arm64.dmg" />
    </item>
    """
    let expected: [(ReleaseChannel, String, String)] = [
        (.stable, "2.2.6", "21126"), (.beta, "2.2.7", "21127"), (.canary, "2.3.0", "25366")
    ]
    for (channel, version, build) in expected {
        let recipe = try #require(VendorProbeRegistry.recipes.first {
            $0.bundleID == "dev.kdrag0n.MacVirt" && $0.channel == channel
        })
        guard case .bodyPattern(let urlPattern) = recipe.install?.urlSource else {
            Issue.record("Expected OrbStack to resolve its installer from the appcast")
            continue
        }
        let displayPattern = try #require(recipe.displayVersionPattern)
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: recipe.versionPattern) == build)
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: displayPattern) == version)
        #expect(VendorProbeRecipe.extractVersion(from: feed, pattern: urlPattern)
            == "https://cdn-updates.orbstack.dev/arm64/OrbStack_v\(version)_\(build)_arm64.dmg")

        let noFullDMG = """
        <item><enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v9.9.9_99999_arm64.dmg" /></item>
        <item>
          <sparkle:channel>\(channel.rawValue)</sparkle:channel>
          <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_x86_64.dmg" />
          <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack25366-25365.delta" />
        </item>
        <item><enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v9.9.8_99998_arm64.dmg" /></item>
        """
        #expect(VendorProbeRecipe.extractVersion(from: noFullDMG, pattern: recipe.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: noFullDMG, pattern: displayPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: noFullDMG, pattern: urlPattern) == nil)
    }
}

@Test func orbStackComparesBuildsOnlyWithinTheSameChannelAndMarketingVersion() async throws {
    let feed = """
    <item>
      <sparkle:channel>beta</sparkle:channel>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_99999_arm64.dmg" />
    </item>
    <item>
      <enclosure url="https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_arm64.dmg" />
      <sparkle:channel>canary</sparkle:channel>
    </item>
    """
    let recipe = try #require(dev_kdrag0n_MacVirt.set.probes.first { $0.channel == .canary })
    let server = try RecipeVerificationTests.StubServer(body: feed)
    defer { server.stop() }
    let outcome = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
    let remote = try #require(outcome.remote)
    #expect(remote.buildNamespace == .bundle)
    #expect(remote.version == "25366")
    #expect(remote.shortVersion == "2.3.0")
    #expect(remote.downloadURL?.absoluteString == "https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.3.0_25366_arm64.dmg")

    func installed(_ marketing: String, _ build: String) -> InstalledApp {
        InstalledApp(name: "OrbStack", bundleID: recipe.bundleID,
                     shortVersion: marketing, buildVersion: build,
                     path: URL(fileURLWithPath: "/Applications/OrbStack.app"),
                     isMASApp: false, sparkleFeedURL: nil, releaseChannel: .canary)
    }
    let previous = installed("2.3.0", "25365")
    let target = installed("2.3.0", "25366")
    #expect(UpdateChecker.evaluate(installed: previous, remote: remote) == .updateAvailable(latest: "2.3.0 (25366)"))
    #expect(UpdateChecker.evaluate(installed: target, remote: remote) == .upToDate)
    #expect(UpdateChecker.evaluate(installed: installed("2.3.0", "25367"), remote: remote) == .upToDate)
    #expect(UpdateChecker.evaluate(installed: installed("2.3.1", "1"), remote: remote) == .upToDate)
    #expect(UpdateChecker.evaluate(installed: installed("2.2.5", "30000"), remote: remote)
            == .updateAvailable(latest: "2.3.0 (25366)"))
    #expect(UpdateChecker.reachedInstallTarget(installed: previous, remote: remote) == false)
    #expect(UpdateChecker.reachedInstallTarget(installed: target, remote: remote) == true)

    let dir = try DigestOnlyInstallTests.scratch("orbstack-package-version")
    defer { try? FileManager.default.removeItem(at: dir) }
    let stale = try await DigestOnlyInstallTests.makeApp(
        at: dir.appendingPathComponent("Stale.app"), bundleID: recipe.bundleID,
        version: "2.3.0", build: "25365", signing: .sealed(identifier: nil))
    do {
        try VendorInstaller.verifyOfferedPackageVersion(app: stale, remote: remote, expectedBundleID: recipe.bundleID)
        Issue.record("Accepted a stale OrbStack build with the same marketing version")
    } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
        #expect(expected.build == "25366")
        #expect(downloaded.build == "25365")
    }
}

// MARK: - Source behaviour

@Test func sourceReturnsNilWhenNoRecipeForApp() async throws {
    let source = VendorProbeSource(recipes: [])  // empty table
    let app = InstalledApp(
        name: "ToDesk", bundleID: "com.youqu.todesk.mac",
        shortVersion: "4.7.0.0", buildVersion: nil,
        path: URL(fileURLWithPath: "/Applications/ToDesk.app"),
        isMASApp: false, sparkleFeedURL: nil
    )
    let remote = try await source.latestVersion(for: app)
    #expect(remote == nil)  // not applicable → engine falls through to .unknown
}

@Test func sourceReturnsNilForAppWithoutBundleID() async throws {
    let source = VendorProbeSource()
    let app = InstalledApp(
        name: "Mystery", bundleID: nil,
        shortVersion: "1.0", buildVersion: nil,
        path: URL(fileURLWithPath: "/Applications/Mystery.app"),
        isMASApp: false, sparkleFeedURL: nil
    )
    let remote = try await source.latestVersion(for: app)
    #expect(remote == nil)
}

// MARK: - Probe debugging harness (live; for hunting new recipes)

/// Ad-hoc harness for confirming a candidate recipe before adding it to
/// `VendorProbeRegistry`. Fill in `candidates` with a recipe to debug, run this
/// test, and read stderr to see what the probe resolves. Skipped (no-op) when
/// empty, so it stays green in CI. This is the "大量调试" workbench the project
/// memory `duo-updater-vendor-probe-plan` calls for.
// Regression: Postman's notes array is sorted newest-first; the pattern must
// anchor to "notes":[{ so it grabs the first entry's version, not a later one.
@Test func extractsPostmanVersionFromNotesArray() {
    let body = #"{"notes":[{"version":"12.13.2","content":"...","createdAt":"2026-06-02T00:00:00.000Z"},{"version":"12.12.7","content":"...","createdAt":"2026-05-30T00:00:00.000Z"}]}"#
    let pat = #""notes"\s*:\s*\[\s*\{[^}]*"version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pat) == "12.13.2")
}

@Test func probeCandidateRecipes() async {
    let err = FileHandle.standardError
    func log(_ s: String) { err.write((s + "\n").data(using: .utf8)!) }

    // ⬇️ Drop a recipe here to debug it, e.g.:
    // VendorProbeRecipe(
    //     bundleID: "com.youqu.todesk.mac",
    //     url: URL(string: "https://dl.todesk.com/.../latest")!,
    //     mode: .redirectFilename,
    //     versionPattern: #"_(\d+(?:\.\d+){1,3})\.dmg$"#)
    let candidates: [VendorProbeRecipe] = []

    guard !candidates.isEmpty else {
        log("[probe] no candidate recipes — skipping live harness")
        return
    }

    let source = VendorProbeSource(recipes: candidates)
    for recipe in candidates {
        let app = InstalledApp(
            name: recipe.bundleID, bundleID: recipe.bundleID,
            shortVersion: "0", buildVersion: nil,
            path: URL(fileURLWithPath: "/Applications/\(recipe.bundleID).app"),
            isMASApp: false, sparkleFeedURL: nil,
            releaseChannel: recipe.channel
        )
        let remote = (try? await source.latestVersion(for: app)) ?? nil
        log("[probe] \(recipe.bundleID) (\(recipe.url.absoluteString))")
        log("        -> version: \(remote?.shortVersion ?? "nil")  download: \(remote?.downloadURL?.absoluteString ?? "nil")")
    }
}

// MARK: - Wave-1 self-updater detection probes (fixtures from real responses)

@Test func slackProbeExtractsVersionFromRedirectFilename() {
    // The 302 from slack.com/ssb/download-osx-universal resolves to this filename.
    let filename = "Slack-4.50.128-macOS.dmg"
    #expect(VendorProbeRecipe.extractVersion(
        from: filename, pattern: #"^Slack-([0-9]+\.[0-9]+\.[0-9]+)-macOS\.dmg$"#) == "4.50.128")
}

@Test func discordProbeExtractsVersionFromDistroURL() throws {
    // Trimmed slice of the real stable manifest JSON. host_version is an array
    // (unusable — single capture group), so the version comes from the distro url
    // path; the 0.0.392 delta SOURCE must not be captured.
    let fixture = #"""
    {"full":{"host_version":[0,0,393],"url":"https://stable.dl2.discordapp.net/distro/app/stable/osx/universal/0.0.393/full.distro"},"deltas":[{"host_version":[0,0,392],"url":"https://stable.dl2.discordapp.net/distro/app/stable/osx/universal/0.0.393/from/0.0.392"}],"required_update":true}
    """#
    let stable = registryRecipe("com.hnc.Discord")
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: stable.versionPattern)
        == "0.0.393")

    // 2026-08-16: the vendor moved stable's CDN host from `stable.dl2.discordapp.net`
    // to plain `dl.discordapp.net` — captured verbatim from the live manifest, which
    // is what took this probe red in `duo verify`. The channel segment in the PATH is
    // the anchor that must carry the recipe, not the hostname.
    let movedHost = #"""
    {"full":{"host_version":[0,0,408],"url":"https://dl.discordapp.net/distro/app/stable/osx/universal/0.0.408/full.distro"},"deltas":[{"host_version":[0,0,407],"url":"https://dl.discordapp.net/distro/app/stable/osx/universal/0.0.408/from/0.0.407"}]}
    """#
    #expect(VendorProbeRecipe.extractVersion(from: movedHost, pattern: stable.versionPattern)
        == "0.0.408")

    // The install spec builds its dmg from that same string, so the version the
    // row reports is the version in the URL it downloads (the redirect this
    // replaced could answer a release behind).
    let reported = try #require(
        VendorProbeRecipe.extractVersion(from: fixture, pattern: stable.versionPattern))
    guard let install = stable.install, case let .versionTemplate(template) = install.urlSource else {
        Issue.record("Discord: expected a versionTemplate install"); return
    }
    #expect(template.replacingOccurrences(of: "{version}", with: reported)
        == "https://dl.discordapp.net/distro/app/stable/osx/universal/0.0.393/Discord.dmg")
}

@Test func discordPTBAndCanaryProbesExtractTheirOwnChannelVersion() throws {
    // PTB / Canary mirror Stable: same manifest shape, the version lives in the
    // per-channel distro url path. Each recipe's pattern is anchored to its OWN
    // channel literal so it can't grab a neighbour's number, and its `channel`
    // is the linchpin the source's gate matches against the installed app.
    let ptbBody = #"{"full":{"host_version":[0,0,237],"url":"https://ptb.dl2.discordapp.net/distro/app/ptb/osx/universal/0.0.237/full.distro"},"deltas":[{"url":"https://ptb.dl2.discordapp.net/distro/app/ptb/osx/universal/0.0.237/from/0.0.236"}]}"#
    let ptb = registryRecipe("com.hnc.DiscordPTB")
    #expect(ptb.channel == .ptb)
    #expect(VendorProbeRecipe.extractVersion(from: ptbBody, pattern: ptb.versionPattern) == "0.0.237")

    let canaryBody = #"{"full":{"host_version":[0,0,1136],"url":"https://canary.dl2.discordapp.net/distro/app/canary/osx/universal/0.0.1136/full.distro"},"deltas":[{"url":"https://canary.dl2.discordapp.net/distro/app/canary/osx/universal/0.0.1136/from/0.0.1135"}]}"#
    let canary = registryRecipe("com.hnc.DiscordCanary")
    #expect(canary.channel == .canary)
    #expect(VendorProbeRecipe.extractVersion(from: canaryBody, pattern: canary.versionPattern) == "0.0.1136")

    // Each channel's dmg is built on its own host from its own resolved version.
    guard let ptbInstall = ptb.install, case let .versionTemplate(ptbTemplate) = ptbInstall.urlSource,
          let canaryInstall = canary.install,
          case let .versionTemplate(canaryTemplate) = canaryInstall.urlSource else {
        Issue.record("PTB/Canary: expected versionTemplate installs"); return
    }
    let ptbReported = try #require(VendorProbeRecipe.extractVersion(from: ptbBody, pattern: ptb.versionPattern))
    let canaryReported = try #require(
        VendorProbeRecipe.extractVersion(from: canaryBody, pattern: canary.versionPattern))
    #expect(ptbTemplate.replacingOccurrences(of: "{version}", with: ptbReported)
        == "https://ptb.dl2.discordapp.net/distro/app/ptb/osx/universal/0.0.237/DiscordPTB.dmg")
    #expect(canaryTemplate.replacingOccurrences(of: "{version}", with: canaryReported)
        == "https://canary.dl2.discordapp.net/distro/app/canary/osx/universal/0.0.1136/DiscordCanary.dmg")

    // Cross-channel containment: the PTB pattern must NOT match a canary body.
    #expect(VendorProbeRecipe.extractVersion(from: canaryBody, pattern: ptb.versionPattern) == nil)
}

@Test func notionProbeExtractsVersionFromRedirectLocation() {
    // Real 307 Location from https://www.notion.so/desktop/mac/download
    let location = "https://desktop-release.notion-static.com/Notion-7.20.0-universal.dmg"
    #expect(VendorProbeRecipe.extractVersion(
        from: location, pattern: #"Notion-([0-9]+\.[0-9]+\.[0-9]+)-"#) == "7.20.0")
}

@Test func obsidianProbeReadsStableNotBeta() {
    // Real desktop-releases.json shape: stable latestVersion first, then a HIGHER
    // beta.latestVersion. First match (extractVersion) must return the stable one.
    let fixture = #"""
    {
        "minimumVersion": "0.14.5",
        "latestVersion": "1.12.7",
        "downloadUrl": "https://github.com/obsidianmd/obsidian-releases/releases/download/v1.12.7/obsidian-1.12.7.asar.gz",
        "beta": {
            "minimumVersion": "0.14.5",
            "latestVersion": "1.13.0",
            "downloadUrl": "https://releases.obsidian.md/release/obsidian-1.13.0.asar.gz"
        }
    }
    """#
    #expect(VendorProbeRecipe.extractVersion(
        from: fixture, pattern: #""latestVersion"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#) == "1.12.7")
}

@Test func figmaProbeExtractsVersion() {
    // Trimmed real body from https://desktop.figma.com/mac-arm/RELEASE.json
    let fixture = #"{"version":"126.4.11","name":"126.4.11","rollback":true,"url":"https://desktop.figma.com/mac-arm/Figma-126.4.11.zip"}"#
    #expect(VendorProbeRecipe.extractVersion(
        from: fixture, pattern: #""version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#) == "126.4.11")
}

@Test func onePasswordProbeTakesNewestTitleSkippingBareHeading() {
    // Trimmed slice of releases.1password.com/mac/stable/: the <h1> has no version
    // (must be skipped); the first versioned title is the newest stable build.
    let fixture = #"""
    <h1 class="c-heading c-heading--1">1Password for Mac</h1>
    <h6 class="c-heading c-updates__title">1Password for Mac 8.12.22</h6>
    <h6 class="c-heading c-updates__title">1Password for Mac 8.12.21</h6>
    """#
    #expect(VendorProbeRecipe.extractVersion(
        from: fixture, pattern: #"1Password for Mac\s+([0-9]+\.[0-9]+\.[0-9]+)"#) == "8.12.22")
}

@Test func sublimeTextProbeKeepsBuildPrefixForComparison() {
    // Trimmed real slice of sublimetext.com/download. The captured form MUST keep
    // the "Build " prefix so it compares like-for-like against the installed
    // CFBundleShortVersionString "Build 4200" (a bare "4200" would read as newer).
    let fixture = """
    <p class="latest"><i>Version:</i> Build 4200</p>
        <h3>Build 4192</h3>
        <h3>Build 4189</h3>
    """
    let pattern = #"class="latest"><i>Version:</i>\s*(Build\s+4[0-9]{3})"#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "Build 4200")
    #expect(VersionComparator.isNewer("Build 4200", than: "Build 4200") == false)
}

@Test func sublimeMergeProbeKeepsBuildPrefix() {
    // sublimemerge.com/download — same shape as Sublime Text; builds are 2xxx.
    let fixture = """
    <p class="latest"><i>Version:</i> Build 2125</p>
        <h3>Build 2123</h3>
    """
    let pattern = #"class="latest"><i>Version:</i>\s*(Build\s+[0-9]{4})"#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "Build 2125")
    #expect(VersionComparator.isNewer("Build 2125", than: "Build 2125") == false)
}

@Test func plexProbeScopesToMacOSAndDropsBuildSuffix() {
    // plex.tv/api/downloads/6.json — Windows block FIRST (proves MacOS scoping);
    // the 3-component capture drops the feed's .359 build (avoids phantom update).
    let fixture = #"""
    {"computer":{"Windows":{"version":"1.112.0.359-0d79a49f","releases":[{"url":"https://downloads.plex.tv/plex-desktop/1.112.0.359-0d79a49f/windows/Plex.exe"}]},"MacOS":{"version":"1.112.0.359-0d79a49f","releases":[{"url":"https://downloads.plex.tv/plex-desktop/1.112.0.359-0d79a49f/macos/Plex-universal.zip"}]}}}
    """#
    let pattern = #""MacOS"\s*:\s*\{[^}]*?"version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)"#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "1.112.0")
}

@Test func alfredProbeReadsVersionKeyFromPlistAppcast() {
    // alfredapp.com/app/update5/general.xml — plist; the version <key> is the
    // latest, distinct from the descending "## Alfred X.Y.Z" changelog markdown.
    let fixture = """
    <key>build</key>
    <integer>2320</integer>
    <key>changelogdata</key>
    <string># Change Log

    ## Alfred 5.7.3
    ## Alfred 5.7.2
    </string>
    <key>version</key>
    <string>5.7.3</string>
    """
    let pattern = #"<key>version</key>\s*<string>([0-9][0-9.]*)</string>"#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "5.7.3")
}

@Test func shottrProbeReadsStableNotBeta() {
    // shottr.cc/api/version.json — the "latestVersion" anchor must skip the
    // sibling "betaLatestVersion" listed just above it.
    let fixture = #"""
    {"betaBuild":"120","betaLatestVersion":"1.9.0","build":"128","latestVersion":"1.9.1","link":"https://shottr.cc/newversion.html","releaseDate":"2025-12-17"}
    """#
    let pattern = #""latestVersion"\s*:\s*"([0-9]+\.[0-9]+(?:\.[0-9]+)?)""#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "1.9.1")
}

@Test func theUnarchiverProbeReadsShortVersionAttribute() {
    // DevMate appcast — version is the sparkle:shortVersionString ATTRIBUTE on the
    // enclosure (descending feed → first match newest).
    let fixture = """
    <item><title>147</title>\
    <enclosure url="https://dl.devmate.com/com.macpaw.site.theunarchiver/147/TheUnarchiver-147.zip" sparkle:version="147" sparkle:shortVersionString="4.3.9"/></item>\
    <item><title>146</title>\
    <enclosure url="https://dl.devmate.com/com.macpaw.site.theunarchiver/146/TheUnarchiver-146.zip" sparkle:version="146" sparkle:shortVersionString="4.3.8"/></item>
    """
    let pattern = #"sparkle:shortVersionString="([0-9.]+)""#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "4.3.9")
}

@Test func orionProbeTakesHighestMarketingVersionNotBuild() {
    // cdn.kagi.com/updates/26_0/appcast.xml — ASCENDING; must take HIGHEST
    // shortVersionString (marketing 1.0.8), never the build (147.1).
    let fixture = """
    <item><sparkle:version>146</sparkle:version><sparkle:shortVersionString>1.0.7</sparkle:shortVersionString></item>
    <item><sparkle:version>147</sparkle:version><sparkle:shortVersionString>1.0.8</sparkle:shortVersionString></item>
    <item><sparkle:version>147.1</sparkle:version><sparkle:shortVersionString>1.0.8</sparkle:shortVersionString></item>
    """
    let pattern = #"<sparkle:shortVersionString>([0-9]+(?:\.[0-9]+)+)</sparkle:shortVersionString>"#
    #expect(VendorProbeRecipe.highestVersion(from: fixture, pattern: pattern) == "1.0.8")
}

@Test func microsoftTeamsProbeAnchorsToWebView2CanaryNotWebView2() {
    // The config/v1/MicrosoftTeams JSON carries two macOS tracks: WebView2
    // (lower version) and WebView2Canary (production/Public R4, higher version).
    // The pattern MUST anchor to "WebView2Canary"; a loose "macOS":{"latestVersion"
    // would grab the lower WebView2 track first.
    let fixture = #"""
    {"BuildSettings":{"WebView2":{"macOS":{"latestVersion":"25290.302.4044.3989","buildLink":"https://installer.teams.static.microsoft/production-osx/25290.302.4044.3989/MicrosoftTeams.pkg"}},"WebView2Canary":{"macOS":{"latestVersion":"26120.3106.4725.800","buildLink":"https://teamsinstaller.public.onecdn.static.microsoft/production-osx/26120.3106.4725.800/MicrosoftTeams.pkg"}}}}
    """#
    let pattern = #""WebView2Canary":\{"macOS":\{"latestVersion":"([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)""#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "26120.3106.4725.800")
}

/// OneDrive's standalone-updater Production manifest
/// (`g.live.com/0USSDMC_W5T/MacODSUProduction` → `oneclient.sfx.ms/Mac/Prod/<hash>.xml`),
/// fetched 2026-10-10, verbatim except the leading byte-order mark. The non-universal
/// `PkgBinaryURL` sits just above the universal one, and `CFBundleVersion` uses its
/// own scheme (`0906.0008`).
private let oneDriveProductionManifest = #"""
<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>RootManifestVersion</key>
    <integer>1</integer>
    <key>ManifestArray</key>
    <array>
      <dict>
        <key>CFBundleShortVersionString</key>
        <string>26.173.0906</string>
        <key>CFBundleVersion</key>
        <string>0906.0008</string>
        <key>MinimumRequiredVersion</key>
        <string>17.000.5001.0225</string>
        <key>MinApplicable</key>
        <string>17.003.6389.0225</string>
        <key>MaxApplicable</key>
        <string>26.999.9999.9999</string>
        <key>BinaryURL</key>
        <string>https://oneclient.sfx.ms/Mac/Apps/26.173.0906.0008/OneDrive.zip</string>
        <key>Sha1Hash</key>
        <string>63e57af9a2b53a0ece30ff203fb8c0d203541f6e</string>
        <key>PkgBinaryURL</key>
        <string>https://oneclient.sfx.ms/Mac/Installers/26.173.0906.0008/OneDrive.pkg</string>
        <key>PkgSha256Hash</key>
        <string>f12qB9IEAZ6RO9oaJaFJNE3KV/GHIim95HlFBWJ1ZFk=</string>
        <key>UniversalPkgBinaryURL</key>
        <string>https://oneclient.sfx.ms/Mac/Installers/26.173.0906.0008/universal/OneDrive.pkg</string>
        <key>UniversalPkgSha256Hash</key>
        <string>zAJwEw3DLPktJ6UqFFY5psu/DogoehtWA75Ckq+dpmo=</string>
        <key>UniversalBinaryURL</key>
        <string>https://oneclient.sfx.ms/Mac/Apps/26.173.0906.0008/universal/OneDrive.zip</string>
        <key>UniversalSha1Hash</key>
        <string>bd7d81729289e4ad9766d0a5c779a02eef36d510</string>
        <key>UpdatePeriod</key>
        <integer>1440</integer>
        <key>Throttle</key>
        <real>100</real>
      </dict>
    </array>
  </dict>
</plist>
"""#

@Test func oneDriveProbeReadsTheUpdaterManifest() throws {
    let recipe = registryRecipe("com.microsoft.OneDrive")
    #expect(recipe.url.absoluteString == "https://g.live.com/0USSDMC_W5T/MacODSUProduction")
    guard case .responseBody = recipe.mode else {
        Issue.record("OneDrive must read the manifest body")
        return
    }
    #expect(!recipe.versionIsBuild)
    // The marketing string, three components: what the installed bundle reports.
    #expect(VendorProbeRecipe.extractVersion(
        from: oneDriveProductionManifest, pattern: recipe.versionPattern) == "26.173.0906")

    let install = try #require(recipe.install)
    #expect(install.kind == .pkg)
    guard case .bodyPattern(let urlPattern) = install.urlSource else {
        Issue.record("OneDrive install URL must come from the manifest body")
        return
    }
    // The universal pkg of the SAME build the version was read from, not the
    // arm64/x64-only `PkgBinaryURL` above it.
    #expect(VendorProbeRecipe.extractVersion(from: oneDriveProductionManifest, pattern: urlPattern)
        == "https://oneclient.sfx.ms/Mac/Installers/26.173.0906.0008/universal/OneDrive.pkg")
}

// MARK: - Office suite probes (unified version via fwlink / XML)

@Test func microsoftOfficeFwlinkExtractsVersionFromLocation() {
    // All Office fwlinks 301 to versioned .pkg URLs on the Office CDN. The version
    // is a 3-component segment (16.109.26053122) embedded in the filename.
    // followRedirects:false reads the Location header.
    let location = "https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Microsoft_PowerPoint_16.109.26053122_Installer.pkg"
    let pattern = #"_(\d+\.\d+\.\d+)_Installer\.pkg"#
    #expect(VendorProbeRecipe.extractVersion(from: location, pattern: pattern) == "16.109.26053122")
}

/// A trimmed slice of the REAL Office AutoUpdate manifest (0409OPIM2019.xml,
/// fetched 2026-08-09): one delta entry (the first dict, keys alphabetical as
/// plist serialization emits them) plus the no-baseline full-updater entry that
/// follows the 24 delta entries. The previous fixture here was invented rather
/// than trimmed from the wire, which is exactly how the retired
/// `Update Version Location` key went unnoticed after Microsoft dropped it.
private let outlookManifestFixture = #"""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
<dict>
    <key>Application ID</key>
    <string>OPIM2019</string>
    <key>Baseline Version</key>
    <string>16.107.26030937</string>
    <key>BinaryUpdaterLocation</key>
    <string>https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Outlook_16.107.26030937_to_16.109.26053122_BinaryDelta.pkg</string>
    <key>BinaryUpdaterSize</key>
    <integer>216560</integer>
    <key>FullUpdaterLocation</key>
    <string>https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Microsoft_Outlook_16.109.26053122_Updater.pkg</string>
    <key>FullUpdaterSize</key>
    <integer>1318143</integer>
    <key>Location</key>
    <string>https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Outlook_16.107.26030937_to_16.109.26053122_Delta.pkg</string>
    <key>Payload</key>
    <string>Outlook_16.107.26030937_to_16.109.26053122_Delta.pkg</string>
    <key>Title</key>
    <string>Microsoft Outlook Update 16.109.3 (26053122)</string>
    <key>Update Version</key>
    <string>16.109.26053122</string>
</dict>
<dict>
    <key>Application ID</key>
    <string>OPIM2019</string>
    <key>Location</key>
    <string>https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Microsoft_Outlook_16.109.26053122_Updater.pkg</string>
    <key>Payload</key>
    <string>Microsoft_Outlook_16.109.26053122_Updater.pkg</string>
    <key>Update Version</key>
    <string>16.109.26053122</string>
</dict>
</array>
</plist>
"""#

@Test func microsoftOutlookProbeExtractsVersionFromXML() {
    // Outlook uses the Office AutoUpdate XML manifest which carries the version
    // in <key>Update Version</key><string>...</string> — the BUILD, not the
    // marketing string (the pkg declares CFBundleShortVersionString 16.109.3),
    // which is what `versionIsBuild` on the recipe is for.
    let recipe = try! #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.microsoft.Outlook" })
    #expect(recipe.versionIsBuild)
    #expect(VendorProbeRecipe.extractVersion(
        from: outlookManifestFixture, pattern: recipe.versionPattern) == "16.109.26053122")
}

// Regression for the 2026-08-09 silent one-click death: Microsoft removed the
// `Update Version Location` key the install spec read, so the version still
// resolved while the installer URL didn't — the row degraded to detection-only
// with no signal. The replacement templates the pkg off the same `Update Version`
// capture detection uses, so install can't break while detection survives.
@Test func microsoftOutlookOneClickTemplatesFullUpdaterNotADelta() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.microsoft.Outlook" })
    // The retired key is really gone from the wire format — the old pattern is dead.
    #expect(VendorProbeRecipe.extractVersion(
        from: outlookManifestFixture,
        pattern: #"<key>Update Version Location</key>\s*<string>([^<]+\.pkg)</string>"#) == nil)

    let install = try #require(recipe.install)
    #expect(install.kind == .pkg)
    guard case let .bodyPattern(pattern) = install.urlSource else {
        Issue.record("expected bodyPattern install source"); return
    }
    let resolved = try #require(
        VendorProbeRecipe.extractVersion(from: outlookManifestFixture, pattern: pattern))
    // The 1.29GB standalone package, signed by Team UBF8T346G9 (same as the
    // installed app) — NOT either patch form.
    #expect(resolved == "https://res.public.onecdn.static.microsoft/mro1cdnstorage/"
        + "C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/"
        + "Microsoft_Outlook_16.109.26053122_Updater.pkg")
    // The guard that matters. Both deltas sit in the same dict and the same CDN
    // directory, and alphabetical key order puts BinaryUpdaterLocation ahead of
    // FullUpdaterLocation — so a pattern that leaned on ordering alone would be
    // one manifest reshuffle away from installing a partial payload.
    #expect(!resolved.contains("Delta"))
    // …and the pkg carries the very build the probe reports (no scheme drift).
    #expect(resolved.contains(try #require(VendorProbeRecipe.extractVersion(
        from: outlookManifestFixture, pattern: recipe.versionPattern))))
}

// MARK: - Self-updaters with public Sparkle appcasts (safety-net probes)

@Test func bartenderProbeTakesHighestFromAscendingAppcast() {
    // Bartender's Sparkle appcast is ascending (oldest first); selectHighest picks
    // the newest version (6.5.2), not the first item (6.0.0).
    let fixture = """
    <item><sparkle:shortVersionString>6.0.0</sparkle:shortVersionString></item>
    <item><sparkle:shortVersionString>6.0.1</sparkle:shortVersionString></item>
    <item><sparkle:shortVersionString>6.5.2</sparkle:shortVersionString></item>
    """
    let pattern = #"<sparkle:shortVersionString>([0-9]+\.[0-9]+\.[0-9]+)</sparkle:shortVersionString>"#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "6.0.0")
    #expect(VendorProbeRecipe.highestVersion(from: fixture, pattern: pattern) == "6.5.2")
}

@Test func imageOptimProbeReadsVersionFromSparkleAppcast() {
    // ImageOptim's Sparkle appcast carries only the latest release on the
    // enclosure's sparkle:shortVersionString ATTRIBUTE. First match is current.
    let fixture = #"""
    <enclosure url="https://imageoptim.com/ImageOptim1.9.3.tar.xz" sparkle:version="1.9.3" sparkle:shortVersionString="1.9.3" />
    """#
    let pattern = #"sparkle:shortVersionString="([0-9]+\.[0-9]+\.[0-9]+)""#
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern) == "1.9.3")
}

// MARK: - Brave Beta / Nightly Sparkle appcast extraction

@Test func braveBetaProbeExtractsVersionFromAppcast() {
    // Real Brave Beta appcast: sparkle:shortVersionString is an ATTRIBUTE on the
    // <enclosure> (not an element). The feed is descending (newest first), so
    // first match is the latest version.
    let fixture = #"""
    <item>
      <title>Brave-Browser 192.114</title>
      <enclosure url="https://updates-cdn.bravesoftware.com/sparkle/Brave-Browser/beta/192.114/Brave-Browser-Beta-x64.dmg"
                 sparkle:version="192.114"
                 sparkle:shortVersionString="1.92.114.0"
                 length="162002408" type="application/octet-stream"/>
    </item>
    """#
    let recipe = registryRecipe("com.brave.Browser.beta")
    #expect(recipe.channel == .beta)
    // Compare on the BUILD. The feed's marketing string is Brave's own version
    // while the installed bundle reports a Chromium-prefixed one ("151.92.114.0"
    // for "1.92.114.0"), so comparing those puts 1 against 151, reads the installed copy
    // as newer, and hides every update. `sparkle:version` IS the bundle's
    // CFBundleVersion, so that's the pair that lines up.
    #expect(recipe.versionIsBuild)
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: recipe.versionPattern) == "192.114")
    // The marketing string is still what the user sees.
    let display = try! #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: display) == "1.92.114.0")
    // And the install pulls the arm64 artifact — the un-suffixed feed serves x64 only.
    #expect(recipe.url.absoluteString.contains("beta-arm64"))
}

@Test func braveNightlyProbeExtractsVersionFromAppcast() {
    // Same attribute shape as Beta, just a different channel endpoint.
    let fixture = #"""
    <item>
      <title>Brave-Browser 193.35</title>
      <enclosure url="https://updates-cdn.bravesoftware.com/sparkle/Brave-Browser/nightly/193.35/Brave-Browser-Nightly-x64.dmg"
                 sparkle:version="193.35"
                 sparkle:shortVersionString="1.93.35.0"
                 length="162002408" type="application/octet-stream"/>
    </item>
    """#
    let recipe = registryRecipe("com.brave.Browser.nightly")
    #expect(recipe.channel == .nightly)
    // Compare on the BUILD. The feed's marketing string is Brave's own version
    // while the installed bundle reports a Chromium-prefixed one ("151.93.35.0"
    // for "1.93.35.0"), so comparing those puts 1 against 151, reads the installed copy
    // as newer, and hides every update. `sparkle:version` IS the bundle's
    // CFBundleVersion, so that's the pair that lines up.
    #expect(recipe.versionIsBuild)
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: recipe.versionPattern) == "193.35")
    // The marketing string is still what the user sees.
    let display = try! #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: display) == "1.93.35.0")
    // And the install pulls the arm64 artifact — the un-suffixed feed serves x64 only.
    #expect(recipe.url.absoluteString.contains("nightly-arm64"))
}

// MARK: - Vivaldi Snapshot Sparkle appcast extraction

@Test func vivaldiSnapshotProbeExtractsVersionFromAppcast() {
    // Real Vivaldi Snapshot appcast: sparkle:shortVersionString is an ELEMENT
    // (not an attribute), and the feed carries only the latest release.
    let fixture = #"""
    <item>
      <title>8.1.4063.3</title>
      <sparkle:shortVersionString>8.1.4063.3</sparkle:shortVersionString>
      <sparkle:version>8.1.4063.3</sparkle:version>
      <enclosure url="https://downloads.vivaldi.com/snapshot-auto/Vivaldi.8.1.4063.3.universal.tar.xz" />
    </item>
    """#
    let recipe = registryRecipe("com.vivaldi.Vivaldi.snapshot")
    #expect(recipe.channel == .preview)
    #expect(VendorProbeRecipe.extractVersion(from: fixture, pattern: recipe.versionPattern) == "8.1.4063.3")
}

// MARK: - End-to-end version-routing (the verdict, not just extraction)
//
// The extraction tests above prove a recipe pulls *a string*; they don't prove
// that string is COMPARABLE to what the installed app reports. These run the
// real registry recipe through the source's RemoteVersion-assembly seam and the
// engine's `evaluate`, so a scheme mismatch (e.g. a build version compared
// against a marketing version) surfaces as a phantom update here.

private func registryRecipe(_ bundleID: String) -> VendorProbeRecipe {
    let match = VendorProbeRegistry.recipes.first { $0.bundleID == bundleID }
    #expect(match != nil, "no registry recipe for \(bundleID)")
    return match!
}

private func installedApp(
    bundleID: String, short: String, build: String?
) -> InstalledApp {
    InstalledApp(
        name: bundleID, bundleID: bundleID, shortVersion: short, buildVersion: build,
        path: URL(fileURLWithPath: "/Applications/\(bundleID).app"),
        isMASApp: false, sparkleFeedURL: nil)
}

/// Run a registry recipe's extracted version through the real source seam +
/// engine, exactly as a live probe would.
private func verdict(
    recipe: VendorProbeRecipe, extracted: String, installed: InstalledApp
) -> UpdateStatus {
    let plan: (url: URL, checksum: String?)? =
        recipe.install != nil ? (url: recipe.url, checksum: nil) : nil
    let remote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe, version: extracted, install: recipe.install, plan: plan,
        resolvedDownload: recipe.downloadURL ?? recipe.url)
    return UpdateChecker.evaluate(installed: installed, remote: remote)
}

@Test func officeBuildVersionRecipesDoNotPhantomUpdateWhenCurrent() {
    // The Office fwlink/XML recipes extract the BUILD (16.109.26053122) — the
    // installed app's CFBundleVersion — while its CFBundleShortVersionString is
    // the shorter 16.109.3. Without versionIsBuild the engine compares the build
    // against the marketing version (26053122 > 3 → perpetual phantom). With it,
    // an installed copy at the same build reads as up to date.
    let build = "16.109.26053122"
    for bundleID in [
        "com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint",
        "com.microsoft.onenote.mac", "com.microsoft.Outlook",
    ] {
        let recipe = registryRecipe(bundleID)
        #expect(recipe.versionIsBuild, "\(bundleID) must route its build version")
        let installed = installedApp(bundleID: bundleID, short: "16.109.3", build: build)
        #expect(
            verdict(recipe: recipe, extracted: build, installed: installed) == .upToDate,
            "\(bundleID) phantom-updated against its own installed build")
        // A genuinely newer build still surfaces as an update.
        #expect(
            verdict(recipe: recipe, extracted: "16.110.26060000", installed: installed)
                == .updateAvailable(latest: "16.110.26060000"),
            "\(bundleID) missed a real update")
    }
}

// The Release Log places a release exactly only when `publishedAt` survives the
// whole probe path — recipe pattern → ReleaseDate → RemoteVersion. Alcove's public
// endpoint states an ISO8601 time with fractional seconds, which is the shape most
// likely to fall through a parser, so assert the real value end to end.
@Test func alcoveProbeCarriesPublishedAtThroughToRemoteVersion() throws {
    let recipe = registryRecipe("com.henrikruscon.Alcove")
    let pattern = try #require(recipe.publishedAtPattern)
    let body = #"{"version":"1.7.9","build":203,"published_at":"2026-06-30T20:57:57.000Z",""#
        + #""assets":[],"minimum_system_version":"15 Sequoia"}"#

    let raw = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: pattern))
    #expect(raw == "2026-06-30T20:57:57.000Z")
    let parsed = try #require(ReleaseDate.parse(raw), "fractional-seconds ISO8601 must parse")
    // 2026-06-30T20:57:57Z — asserted as an epoch so a formatter silently reading
    // the timestamp in local time (a 2h skew here) can't pass unnoticed.
    #expect(parsed == Date(timeIntervalSince1970: 1782853077))

    // …and reaches RemoteVersion, which is what ReleaseTimelineStore gates on.
    let remote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe, version: "1.7.9", install: nil, plan: nil,
        resolvedDownload: recipe.downloadURL, publishedAt: parsed)
    #expect(remote.publishedAt == parsed)
}

@Test func anUnreadableCapturedPublishDateIsWarnedAbout() async throws {
    let body = #"{"version":"3.1.0","published":"sometime yesterday"}"#
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }
    let recipe = VendorProbeRecipe(
        bundleID: "com.example.unreadable-date", url: server.url,
        mode: .responseBody,
        versionPattern: #""version":"([^"]+)""#,
        publishedAtPattern: #""published":"([^"]+)""#)

    let outcome = await VendorProbeSource().probeDiagnostic(recipe)

    #expect(outcome.remote?.shortVersion == "3.1.0",
            "an optional date must not turn a good version into a probe failure")
    #expect(outcome.remote?.publishedAt == nil)
    #expect(outcome.failure == nil)
    #expect(outcome.warnings == [.publishedAtUnreadable("sometime yesterday")])
    #expect(outcome.warnings.first?.kind == "publishedAtUnreadable")
    #expect(outcome.warnings.first?.display
        == "publishedAtUnreadable: captured value did not parse: sometime yesterday")
}

@Test func aReadableCapturedPublishDateStaysQuiet() async throws {
    let body = #"{"version":"3.1.0","published":"2026-09-02T06:00:00Z"}"#
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }
    let recipe = VendorProbeRecipe(
        bundleID: "com.example.readable-date", url: server.url,
        mode: .responseBody,
        versionPattern: #""version":"([^"]+)""#,
        publishedAtPattern: #""published":"([^"]+)""#)

    let outcome = await VendorProbeSource().probeDiagnostic(recipe)

    #expect(outcome.remote?.publishedAt != nil)
    #expect(outcome.warnings.isEmpty)
}

// A `publishedAtPattern` that matches nothing at all must not be silently
// indistinguishable from a recipe that never declared one — issue #288.
// Before this warning existed, both produced the same `nil` `publishedAt`
// and an empty `outcome.warnings`, so `duo verify` had nothing to say about a
// recipe that lost its date field entirely.
@Test func aPublishedAtPatternThatMatchesNothingIsWarnedAbout() async throws {
    let body = #"{"version":"3.1.0","published_wrong_key":"2026-09-02T06:00:00Z"}"#
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }
    let recipe = VendorProbeRecipe(
        bundleID: "com.example.no-publish-match", url: server.url,
        mode: .responseBody,
        versionPattern: #""version":"([^"]+)""#,
        publishedAtPattern: #""published":"([^"]+)""#)

    let outcome = await VendorProbeSource().probeDiagnostic(recipe)

    #expect(outcome.remote?.shortVersion == "3.1.0",
            "a publishedAtPattern miss must not turn a good version into a probe failure")
    #expect(outcome.remote?.publishedAt == nil)
    #expect(outcome.failure == nil)
    #expect(outcome.warnings == [.publishedAtPatternNoMatch])
    #expect(outcome.warnings.first?.kind == "publishedAtPatternNoMatch")
    #expect(outcome.warnings.first?.display == "publishedAtPatternNoMatch")
}

// Recipes without a publishedAtPattern must stay absent rather than inventing a
// time — the timeline then shows its estimated "≈" window instead.
@Test func probeWithoutPublishedAtPatternLeavesReleaseTimeUnset() {
    let recipe = registryRecipe("com.spotify.client")
    #expect(recipe.publishedAtPattern == nil)
    let remote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe, version: "1.2.92.148", install: nil, plan: nil,
        resolvedDownload: recipe.downloadURL)
    #expect(remote.publishedAt == nil)
}

@Test func alcovePublicProbeComparesMarketingToMarketing() {
    // download.tryalcove.com/latest exposes BOTH `version` (1.7.9, marketing) and
    // `build` (203). The installed bundle is 1.7.9 (203), so grabbing the build
    // would compare 203 against 1.7.9 → a phantom update that never clears. Verified
    // against the real 2026-07-29 response: installed 1.7.9 reads as up to date.
    let recipe = registryRecipe("com.henrikruscon.Alcove")
    let installed = installedApp(
        bundleID: "com.henrikruscon.Alcove", short: "1.7.9", build: "203")
    #expect(verdict(recipe: recipe, extracted: "1.7.9", installed: installed) == .upToDate)
    // An older install still sees the real update.
    let old = installedApp(bundleID: "com.henrikruscon.Alcove", short: "1.7.7", build: "199")
    #expect(verdict(recipe: recipe, extracted: "1.7.9", installed: old)
                == .updateAvailable(latest: "1.7.9"))
}

@Test func intelliJEAPBuildRecipeStripsPrefixAndDoesNotPhantomUpdate() {
    // The EAP recipe extracts the bare build "262.7132.23" (versionIsBuild) while the
    // installed bundle's CFBundleVersion carries the product-code prefix
    // "IU-262.6653.22". The engine strips that prefix before comparing — so an install
    // already AT the latest build reads up to date (no perpetual phantom), and an
    // older build still surfaces the update.
    let recipe = registryRecipe("com.jetbrains.intellij-EAP")
    #expect(recipe.versionIsBuild, "EAP recipe must route its build version")
    #expect(recipe.channel == .preview, "EAP recipe must target the preview channel")

    // Already on the latest build (prefixed) → up to date, NOT a phantom update.
    let current = installedApp(bundleID: "com.jetbrains.intellij-EAP",
                               short: "EAP IU-262.7132.23", build: "IU-262.7132.23")
    #expect(
        verdict(recipe: recipe, extracted: "262.7132.23", installed: current) == .upToDate,
        "EAP phantom-updated against its own installed build")

    // An older installed build still surfaces the newer one.
    let older = installedApp(bundleID: "com.jetbrains.intellij-EAP",
                             short: "EAP IU-262.6653.22", build: "IU-262.6653.22")
    #expect(
        verdict(recipe: recipe, extracted: "262.7132.23", installed: older)
            == .updateAvailable(latest: "262.7132.23"),
        "EAP missed a real build bump")
}

// Pattern-level only: this drives `VendorProbeRecipe.extractVersion` directly
// against a body that happens to already be in version order, so it does NOT
// exercise `entryStartPattern`/`VendorProbeSource.probeOutcome`'s entry-scoped
// resolution — the path production actually takes on the real (publish-date
// ordered) feed. It stays as a pattern/stability-floor check; see
// `androidStudioCanaryPicksTheNewestTrainNotTheMostRecentlyPublishedEntry` below
// for the end-to-end ordering behaviour (issue #76).
@Test func androidStudioPreviewObeysStabilityFloorAndShowsCleanVersion() {
    // Faithful newest-first slice spanning TWO feature versions: the next version's
    // Canary 1 (2026.1.3, newest overall) sits above the current version's RC 1
    // (2026.1.2) and Canary 7 (2026.1.2). The quality ladder is Canary < Beta < RC.
    let body = #"""
    {"content":{"item":[\#
    {"build":"AI-261.25134.95.2613.15674866","platformVersion":"2026.1.3","name":"Android Studio Quail 3 | 2026.1.3 Canary 1","channel":"Canary","version":"2026.1.3.1"},\#
    {"build":"AI-261.25134.95.2612.15653154","platformVersion":"2026.1.2","name":"Android Studio Quail 2 | 2026.1.2 RC 1","channel":"RC","version":"2026.1.2.8"},\#
    {"build":"AI-261.25134.95.2612.15616290","platformVersion":"2026.1.2","name":"Android Studio Quail 2 | 2026.1.2 Canary 7","channel":"Canary","version":"2026.1.2.7"}\#
    ]}}
    """#

    func recipe(_ channel: ReleaseChannel) -> VendorProbeRecipe {
        let r = VendorProbeRegistry.recipes.first {
            $0.bundleID == "com.google.android.studio" && $0.channel == channel
        }
        #expect(r != nil, "no AS preview recipe for \(channel.rawValue)")
        return r!
    }
    func resolved(_ r: VendorProbeRecipe) -> (build: String, display: String) {
        let build = VendorProbeRecipe.extractVersion(from: body, pattern: r.versionPattern)
        let display = r.displayVersionPattern.flatMap {
            VendorProbeRecipe.extractVersion(from: body, pattern: $0)
        }
        #expect(build != nil && display != nil)
        return (build!, display!)
    }

    // Canary accepts the whole ladder → newest overall is the next version's Canary 1.
    let canary = resolved(recipe(.canary))
    #expect(canary.build == "AI-261.25134.95.2613.15674866")
    #expect(canary.display == "2026.1.3 Canary 1")

    // Beta accepts ONLY Beta/RC → it skips 2026.1.3 Canary 1 and lands on RC 1.
    // (A Beta must never be offered a Canary — that's a stability downgrade.)
    let beta = resolved(recipe(.beta))
    #expect(beta.build == "AI-261.25134.95.2612.15653154")
    #expect(beta.display == "2026.1.2 RC 1")

    // A Beta already on RC 1 is up to date — NOT pushed onto the newer Canary 1.
    let betaRemote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe(.beta), version: beta.build, install: nil, plan: nil,
        resolvedDownload: nil, display: beta.display)
    #expect(betaRemote.displayVersion == "2026.1.2 RC 1")
    let betaOnRC = installedApp(
        bundleID: "com.google.android.studio", short: "2026.1.2",
        build: "AI-261.25134.95.2612.15653154")
    #expect(
        UpdateChecker.evaluate(installed: betaOnRC, remote: betaRemote) == .upToDate,
        "Beta on RC 1 must not be offered the next version's Canary")

    // A Canary 7 install IS offered Canary 1 of the next version, shown cleanly.
    let canaryRemote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe(.canary), version: canary.build, install: nil, plan: nil,
        resolvedDownload: nil, display: canary.display)
    let canaryOn7 = installedApp(
        bundleID: "com.google.android.studio", short: "2026.1.2",
        build: "AI-261.25134.95.2612.15616290")
    #expect(
        UpdateChecker.evaluate(installed: canaryOn7, remote: canaryRemote)
            == .updateAvailable(latest: "2026.1.3 Canary 1"),
        "Canary should advance onto the newest preview, shown as a clean version")
}

/// Issue #76: `jb.gg/android-studio-releases-list.json` is ordered by
/// PUBLICATION DATE, not by version. When two feature trains are open at once
/// that stops being the same thing as "newest first" — real ordering captured
/// 2026-08-27 (671-item feed): `2026.1.4 RC 2` (older 261 train) sits at [0],
/// the actually-newest build `2026.2.1 Canary 2` (262 train) sits at [1], one
/// slot later, because Google happened to publish the RC a few hours after it.
///
/// Run end to end through `VendorProbeSource.probeDiagnostic` (not just
/// pattern extraction) against that real body, so `version`,
/// `displayVersionPattern` AND the install spec's URL are all checked
/// together — the exact three first-match reads `entryStartPattern` exists to
/// keep in sync (see its doc on `VendorProbeRecipe`; flipping `selectHighest`
/// on the version alone would have desynced them instead of fixing anything).
@Test func androidStudioCanaryPicksTheNewestTrainNotTheMostRecentlyPublishedEntry() async throws {
    // Trimmed but real: dates, builds, names and channels are byte-for-byte
    // what the feed served; only the sibling `.deb`/`.exe` download entries
    // and the checksums were dropped to keep the fixture short.
    let body = #"""
    {"content":{"item":[\#
    {"date":"August 25, 2026","platformBuild":"261.26222.65","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.1.4.6/android-studio-quail4-rc2-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-261.26222.65.2614.16166871","platformVersion":"2026.1.4","name":"Android Studio Quail 4 | 2026.1.4 RC 2","channel":"RC","version":"2026.1.4.6"},\#
    {"date":"August 20, 2026","platformBuild":"262.9437.185","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.2.1.2/android-studio-rabbit1-canary2-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-262.9437.185.2621.16128175","platformVersion":"2026.2.1","name":"Android Studio Rabbit 1 | 2026.2.1 Canary 2","channel":"Canary","version":"2026.2.1.2"},\#
    {"date":"August 17, 2026","platformBuild":"262.9437.185","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.2.1.1/android-studio-rabbit1-canary1-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-262.9437.185.2621.16076543","platformVersion":"2026.2.1","name":"Android Studio Rabbit 1 | 2026.2.1 Canary 1","channel":"Canary","version":"2026.2.1.1"},\#
    {"date":"August 17, 2026","platformBuild":"261.26222.65","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.1.4.5/android-studio-quail4-rc1-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-261.26222.65.2614.16087418","platformVersion":"2026.1.4","name":"Android Studio Quail 4 | 2026.1.4 RC 1","channel":"RC","version":"2026.1.4.5"}\#
    ]}}
    """#

    let canary = try #require(
        VendorProbeRegistry.recipes.first {
            $0.bundleID == "com.google.android.studio" && $0.channel == .canary
        })
    #expect(canary.entryStartPattern != nil,
            "the fix opts the canary recipe into entry-scoped resolution")

    // Same shipping recipe object, straight from the registry, pointed at a
    // loopback copy of the real body via `with(url:)` and `with(entryStartPattern:)`
    // — copy methods that carry over EVERY other field, so this is a true A/B on
    // the ONE thing the fix changes, not two hand-copied recipes that could
    // silently drift from what actually ships (see those methods' doc: an
    // earlier hand-copy here dropped `identities`/`track`/`variant`).
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }

    // RED — reproduces the reported bug: strip `entryStartPattern` (the recipe
    // as it shipped before this fix) and the plain first-match over the whole
    // feed lands on the older 261 train's RC, exactly as `duo verify` caught.
    let redOutcome = await VendorProbeSource().probeDiagnostic(
        canary.with(url: server.url).with(entryStartPattern: nil))
    #expect(
        redOutcome.remote?.version == "AI-261.26222.65.2614.16166871",
        "pre-fix recipe should reproduce the reported bug: first match over the whole feed lands on the older train's RC")
    #expect(redOutcome.remote?.shortVersion == "2026.1.4 RC 2")

    // GREEN — the shipping recipe resolves the entry whose OWN build compares
    // highest: version, display and the install URL all agree on the SAME
    // entry, the newer 262 train's Canary 2.
    let outcome = await VendorProbeSource().probeDiagnostic(canary.with(url: server.url))
    #expect(outcome.remote?.version == "AI-262.9437.185.2621.16128175")
    #expect(outcome.remote?.shortVersion == "2026.2.1 Canary 2")
    #expect(
        outcome.remote?.downloadURL?.absoluteString
            == "https://edgedl.me.gvt1.com/android/studio/install/2026.2.1.2/"
                + "android-studio-rabbit1-canary2-mac_arm.dmg")
}

/// Both Android Studio preview recipes must stay in lockstep on the fix — the
/// stability floor spans both, and only opting canary in would leave beta
/// exposed to the exact same cross-train ordering bug. Derived from the
/// registry so a future third preview channel is covered automatically.
@Test func androidStudioPreviewRecipesBothOptIntoEntryScopedResolution() {
    let previews = VendorProbeRegistry.recipes.filter {
        $0.bundleID == "com.google.android.studio" && $0.channel != .stable
    }
    #expect(!previews.isEmpty, "no Android Studio preview recipes in the registry")
    for recipe in previews {
        #expect(
            recipe.entryStartPattern != nil,
            "\(recipe.channel.rawValue) recipe must opt into entry-scoped resolution (issue #76)")
    }
}

/// Unit coverage of the primitive itself, isolated from any real feed: slicing
/// and the two ways it must decline (falling back to nil, which callers turn
/// into "search the whole body" — see `VendorProbeSource.probeOutcome`) rather
/// than crash or silently pick something arbitrary.
@Test func highestVersionEntryFallsBackWhenThereIsNothingToDisambiguate() {
    // No `entryStartPattern` match at all: nothing to slice.
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: #"{ "date":"x","build":"AI-1.0"}"#,
            entryStartPattern: #"\{"date":""#,
            versionPattern: #""build":"(AI-[^"]+)""#) == nil)

    // ONE match is a one-entry feed, not a fallback (issue #862): the slice
    // from it to the end is that entry, minus whatever precedes it.
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: #"{"content":[{"date":"x","build":"AI-1.0"}]}"#,
            entryStartPattern: #"\{"date":""#,
            versionPattern: #""build":"(AI-[^"]+)""#) == #"{"date":"x","build":"AI-1.0"}]}"#)

    // ...and goes through the same straddle guard as any winner: one marker in
    // front of two releases is not one release.
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: #"{"date":"x","build":"AI-2.0"},{ "date":"y","build":"AI-1.0"}"#,
            entryStartPattern: #"\{"date":""#,
            versionPattern: #""build":"(AI-[^"]+)""#) == nil)

    // Two entries, but neither's version matches `versionPattern`: no winner.
    let neitherMatches = #"{"date":"a","other":"1"}{"date":"b","other":"2"}"#
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: neitherMatches, entryStartPattern: #"\{"date":""#,
            versionPattern: #""build":"(AI-[^"]+)""#) == nil)

    // Two entries, only the SECOND matches: it wins even though it isn't
    // first — the whole point of the primitive.
    let onlySecondMatches = #"{"date":"a","other":"1"}{"date":"b","build":"AI-9.0"}"#
    let winner = VendorProbeRecipe.highestVersionEntry(
        in: onlySecondMatches, entryStartPattern: #"\{"date":""#,
        versionPattern: #""build":"(AI-[^"]+)""#)
    #expect(winner?.contains(#""build":"AI-9.0""#) == true)
}

/// A typo'd `entryStartPattern` doesn't fail loudly: `highestVersionEntry`
/// swallows an uncompilable regex with `try?` and falls back to whole-body
/// first-match — the exact pre-#76 behaviour, with nothing logged anywhere.
/// This is the only net that would catch that mistake before it ships, so it
/// has to be registry-wide, not just Android Studio's two recipes.
@Test func entryStartPatternsInTheRegistryAreValidRegexes() {
    for recipe in VendorProbeRegistry.recipes {
        guard let pattern = recipe.entryStartPattern else { continue }
        #expect(
            (try? NSRegularExpression(pattern: pattern)) != nil,
            "\(recipe.bundleID) [\(recipe.channel.rawValue)]: entryStartPattern '\(pattern)' does not compile as a regex")
    }
}

/// Issue #79: a recipe that reverts to whole-body first-match must SAY SO.
///
/// `entryStartPattern`'s fallback is the right call — a possibly-stale answer
/// beats no answer — but it used to be completely silent, so a recipe could
/// quietly go back to being the pre-#76 bug it was written to fix while
/// `duo verify` stayed green. The sweep's only history check fires on a version
/// moving BACKWARDS, which a first-match revert only trips inside the rare
/// two-trains-overlapping window that made #76 visible in the first place.
///
/// Driven with the shipping canary recipe against the real 2026-08-27 feed, with
/// ONE byte of the item separator changed (`{"date":"` → `{ "date":"`): a vendor
/// pretty-printing their JSON, which #79 measured as enough to zero out all 671
/// matches. That is the whole failure — the version still resolves, confidently
/// and wrongly, off the older train's RC.
@Test func aRecipeThatFallsBackToWholeBodyFirstMatchIsWarnedAbout() async throws {
    let items = #"""
    {"date":"August 25, 2026","platformBuild":"261.26222.65","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.1.4.6/android-studio-quail4-rc2-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-261.26222.65.2614.16166871","platformVersion":"2026.1.4","name":"Android Studio Quail 4 | 2026.1.4 RC 2","channel":"RC","version":"2026.1.4.6"},\#
    {"date":"August 20, 2026","platformBuild":"262.9437.185","download":[{"size":"1.5 GB","link":"https://edgedl.me.gvt1.com/android/studio/install/2026.2.1.2/android-studio-rabbit1-canary2-mac_arm.dmg","checksum":"deadbeef"}],"build":"AI-262.9437.185.2621.16128175","platformVersion":"2026.2.1","name":"Android Studio Rabbit 1 | 2026.2.1 Canary 2","channel":"Canary","version":"2026.2.1.2"}
    """#
    let healthy = #"{"content":{"item":["# + items + #"]}}"#
    // The one edit a vendor's formatter would make: a space after the brace.
    let reformatted = healthy.replacingOccurrences(of: #"{"date":""#, with: #"{ "date":""#)

    let canary = try #require(
        VendorProbeRegistry.recipes.first {
            $0.bundleID == "com.google.android.studio" && $0.channel == .canary
        })

    // Control: on the feed as it is served, slicing works and nothing is warned.
    let good = try RecipeVerificationTests.StubServer(body: healthy)
    defer { good.stop() }
    let healthyOutcome = await VendorProbeSource().probeDiagnostic(canary.with(url: good.url))
    #expect(healthyOutcome.remote?.version == "AI-262.9437.185.2621.16128175")
    #expect(!healthyOutcome.warnings.contains(.entryPatternNoMatch))

    // Reformatted: `entryStartPattern` matches nothing, every read reverts to
    // whole-body first-match, and the answer is the older train's RC — the exact
    // pre-#76 bug, back, with the version still resolving.
    let broken = try RecipeVerificationTests.StubServer(body: reformatted)
    defer { broken.stop() }
    let outcome = await VendorProbeSource().probeDiagnostic(canary.with(url: broken.url))
    #expect(outcome.failure == nil, "the fallback must still produce an answer")
    #expect(outcome.remote?.version == "AI-261.26222.65.2614.16166871",
            "reverting to first-match is what the warning is reporting")
    #expect(outcome.warnings.contains(.entryPatternNoMatch),
            "a silent revert to the pre-#76 behaviour is what issue #79 is about")
}

/// The warning fires on the fallback, not on the absence of `entryStartPattern`.
///
/// Nearly every recipe in the registry reads its whole body first-match by
/// design; warning on those would put the sweep permanently in `warn` and the
/// signal would be worthless within a day.
@Test func recipesWithNoEntryStartPatternAreNotWarnedAbout() async throws {
    let body = #"{"version":"3.1.0"}"#
    let server = try RecipeVerificationTests.StubServer(body: body)
    defer { server.stop() }
    let plain = VendorProbeRecipe(
        bundleID: "com.example.subject", url: server.url, mode: .responseBody,
        versionPattern: #""version":"([0-9.]+)""#)
    let outcome = await VendorProbeSource().probeDiagnostic(plain)
    #expect(outcome.remote?.shortVersion == "3.1.0")
    #expect(outcome.warnings.isEmpty)
}

/// The other two silent paths #79 names, at the primitive's own level: an
/// `entryStartPattern` that matches no entry, and a winning entry that trips the
/// self-containment guard. Both return nil — which is precisely what
/// `VendorProbeSource` now turns into the warning — so pinning them here keeps
/// the warning's coverage tied to the primitive's contract rather than to the
/// one reformatting scenario exercised end to end above. (One entry is not on
/// this list: it is a one-release feed, scoped normally — issue #862.)
@Test func everyWayHighestVersionEntryDeclinesIsAWarnedFallback() {
    let versionPattern = #"AI-([0-9.]+)"#
    let cases: [(why: String, body: String)] = [
        ("no entries", #"{ "date":"a","build":"AI-1.0"}"#),
        ("no entry matches versionPattern",
         #"{"date":"a","other":"1"}{"date":"b","other":"2"}"#),
        ("the winning entry is not self-contained",
         #"{"date":"a","build":"AI-1.0"}{"date":"b","build":"AI-9.0"}{"stray":"AI-9.5"}"#),
    ]
    for (why, body) in cases {
        #expect(
            VendorProbeRecipe.highestVersionEntry(
                in: body, entryStartPattern: #"\{"date":""#,
                versionPattern: versionPattern) == nil,
            "\(why) must decline so the caller falls back — and warns")
    }
    // An uncompilable pattern is the fourth, closed for authored recipes by
    // `entryStartPatternsInTheRegistryAreValidRegexes` but still live at runtime.
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: #"{"date":"a","build":"AI-1.0"}{"date":"b","build":"AI-9.0"}"#,
            entryStartPattern: #"\{"date":"[unclosed"#,
            versionPattern: versionPattern) == nil)
}

/// The primitive's central claim — version/display/URL can never land on
/// different releases — holds only while `entryStartPattern` slices BETWEEN
/// items. If a future feed nested the start marker inside one item, the
/// winning "entry" would straddle two releases: this pins that `entryStartPattern`
/// declines (falls back to nil, same as any other disqualified winner) rather
/// than silently trusting a slice that isn't self-contained.
@Test func highestVersionEntryDeclinesAWinningEntryThatContainsMoreThanOneRelease() {
    // Two `{"date":"` slices, but the SECOND one (which would win — "9.0" >
    // "1.0") is contaminated: it contains two `versionPattern` matches, as if
    // `entryStartPattern` had split mid-item and folded a second release's
    // fields into what should have been one entry.
    let midItemSplit =
        #"{"date":"a","build":"AI-1.0"}{"date":"b","build":"AI-9.0"}{"stray":"AI-9.5"}"#
    #expect(
        VendorProbeRecipe.highestVersionEntry(
            in: midItemSplit, entryStartPattern: #"\{"date":""#,
            versionPattern: #"AI-([0-9.]+)"#) == nil,
        "a winning entry with more than one versionPattern match must decline, not silently trust the slice")

    // Control: the same shape, but the winning entry is clean (exactly one
    // match) — must still resolve normally.
    let clean = #"{"date":"a","build":"AI-1.0"}{"date":"b","build":"AI-9.0"}"#
    let winner = VendorProbeRecipe.highestVersionEntry(
        in: clean, entryStartPattern: #"\{"date":""#, versionPattern: #"AI-([0-9.]+)"#)
    #expect(winner?.contains("AI-9.0") == true)
}

/// `selectHighest` must mean the same thing whether or not `entryStartPattern`
/// is also set: entries are scored by the SAME extractor
/// (`highestVersion`/`extractVersion`) the caller will apply to the winner
/// afterwards, so the two can't disagree about which entry "the highest
/// version" even refers to. Registry recipes do combine the two (WeChat and
/// Windscribe's prerelease tracks — `EntryStartPatternRegistryClaims` pins which),
/// and the primitive must not silently narrow `selectHighest`'s meaning for them
/// or for the next one.
@Test func highestVersionEntryScoresBySelectHighestWhenTheRecipeAsksForIt() {
    // Entry A's FIRST match ("1.0") is lower than entry B's ("2.0"), but A
    // contains a SECOND, higher match ("9.0") buried later — exactly the shape
    // `selectHighest` exists to find over a whole body.
    let body = #"{"date":"a","build":"AI-1.0","note":"superseded by AI-9.0"}{"date":"b","build":"AI-2.0"}"#
    let pattern = #"AI-([0-9.]+)"#

    // Without `selectHighest`, each entry is scored by its FIRST match: A
    // reads "1.0", B reads "2.0" — B wins, and it has only one match, so no
    // other invariant gets in the way.
    let firstMatchWinner = VendorProbeRecipe.highestVersionEntry(
        in: body, entryStartPattern: #"\{"date":""#, versionPattern: pattern)
    #expect(firstMatchWinner?.contains(#""build":"AI-2.0""#) == true)
    #expect(
        firstMatchWinner.flatMap { VendorProbeRecipe.extractVersion(from: $0, pattern: pattern) }
            == "2.0")

    // WITH `selectHighest`, each entry is scored by its OWN highest match: A
    // reads "9.0" (beating its own first-match "1.0"), B still reads "2.0" —
    // A wins this time, even though A's first match alone would have lost.
    let highestMatchWinner = VendorProbeRecipe.highestVersionEntry(
        in: body, entryStartPattern: #"\{"date":""#, versionPattern: pattern, selectHighest: true)
    #expect(highestMatchWinner?.contains("AI-1.0") == true)
    #expect(
        highestMatchWinner.flatMap { VendorProbeRecipe.highestVersion(from: $0, pattern: pattern) }
            == "9.0",
        "a selectHighest recipe must report 9.0, not silently degrade to entry-scored first-match (2.0)")
}

/// A stability-floor recipe's `ChannelArtifactProof` must accept EVERY build that
/// recipe is designed to resolve — and still reject the ones it is not.
///
/// Android Studio's preview recipes deliberately reach DOWN the quality ladder
/// (Canary → newest of {Canary, Beta, RC}; Beta → newest of {Beta, RC}), so their
/// marker cannot be the channel's own name. Written as `-canary[0-9]*-mac`, the
/// canary proof failed the moment Google's newest preview was an RC rather than a
/// Canary — `2026.1.4 RC 2` on 2026-08-26, resolved off the RIGHT train and
/// reported as a possible cross-channel install. The marker was narrower than the
/// floor, not the recipe wrong.
///
/// Derived from the registry, so a new Android Studio channel is covered the day
/// it is added, and neither side can be widened alone: narrowing the proof below
/// the floor fails the first half, widening it into `.*` fails the second.
@Test func androidStudioChannelProofsSpanTheWholeStabilityFloor() {
    // Real items, one per channel label the feed ships today, captured from
    // jb.gg/android-studio-releases-list.json on 2026-08-26 (trimmed to the fields
    // the patterns read, plus the arm64 dmg the install spec reads).
    //
    // `Beta` is absent on purpose: Google has published no `Beta` item since
    // 2025-03-18, and that last one predates the codename filenames — it is
    // `android-studio-2024.3.2.9-mac_arm.dmg`, byte-shaped exactly like a Release
    // of the same era, so NO url marker could tell them apart. The Beta train ships
    // release candidates in practice, which is what `rc` in both markers covers.
    let items: [(label: String, fields: String, dmg: String)] = [
        ("Canary",
         #""build":"AI-262.9437.185.2621.16128175","platformVersion":"2026.2.1","name":"Android Studio Rabbit 1 | 2026.2.1 Canary 2","channel":"Canary","version":"2026.2.1.2""#,
         "https://edgedl.me.gvt1.com/android/studio/install/2026.2.1.2/android-studio-rabbit1-canary2-mac_arm.dmg"),
        ("RC",
         #""build":"AI-261.26222.65.2614.16166871","platformVersion":"2026.1.4","name":"Android Studio Quail 4 | 2026.1.4 RC 2","channel":"RC","version":"2026.1.4.6""#,
         "https://edgedl.me.gvt1.com/android/studio/install/2026.1.4.6/android-studio-quail4-rc2-mac_arm.dmg"),
        ("Release",
         #""build":"AI-261.26222.65.2613.15948027","platformVersion":"2026.1.4","name":"Android Studio Quail 3 | 2026.1.3","channel":"Release","version":"2026.1.3.7""#,
         "https://edgedl.me.gvt1.com/android/studio/install/2026.1.3.7/android-studio-quail3-mac_arm.dmg"),
        ("Patch",
         #""build":"AI-261.26222.65.2613.16025427","platformVersion":"2026.1.4","name":"Android Studio Quail 3 | 2026.1.3 Patch 1","channel":"Patch","version":"2026.1.3.8""#,
         "https://edgedl.me.gvt1.com/android/studio/install/2026.1.3.8/android-studio-quail3-patch1-mac_arm.dmg"),
    ]

    let recipes = VendorProbeRegistry.recipes.filter {
        $0.bundleID == "com.google.android.studio" && $0.channel != .stable
    }
    #expect(!recipes.isEmpty, "no non-stable Android Studio recipes in the registry")

    // Keyed by nothing: two recipes may deliberately share a `(bundleID, channel)`
    // behind a `variant` (see `channelProofsCoverEveryChannelRecipe`), and a
    // dictionary would let one silently overwrite the other's floor.
    var floors: [(channel: ReleaseChannel, floor: Set<String>)] = []
    for recipe in recipes {
        guard case .bodyPattern(let installPattern)? = recipe.install?.urlSource else {
            Issue.record("\(recipe.channel.rawValue) install spec is no longer a bodyPattern")
            continue
        }
        var floor: [String] = []
        for item in items {
            // A one-item body, shaped like the feed. Whether the recipe's OWN
            // version pattern matches it is what puts this label on that recipe's
            // floor — no hand-kept ladder is written down here.
            let body =
                #"{"content":{"item":[{"download":[{"link":"\#(item.dmg)"}],\#(item.fields)}]}}"#
            let build = VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern)
            // And judge the proof against the URL the recipe would really hand the
            // installer, resolved by its own install pattern out of that same body.
            let resolved = VendorProbeRecipe.extractVersion(from: body, pattern: installPattern)

            guard let build else {
                // Off the floor → the marker must still say so, or it has stopped
                // discriminating and a Release/Patch could ride in unnoticed.
                let complaint = RecipeSanity.crossChannelArtifact(
                    recipe: recipe,
                    remote: VendorProbeSource.makeRemoteVersion(
                        recipe: recipe, version: "AI-0", install: recipe.install,
                        plan: (URL(string: item.dmg)!, nil), resolvedDownload: nil))
                let why = "\(recipe.channel.rawValue)'s marker accepts a \(item.label) artifact "
                    + "(\(item.dmg)) the recipe itself refuses — it no longer discriminates"
                #expect(complaint != nil, "\(why)")
                continue
            }
            floor.append(item.label)

            guard let url = resolved.flatMap(URL.init(string:)) else {
                let why = "\(recipe.channel.rawValue) accepts the \(item.label) build but its "
                    + "install pattern resolves no URL from that entry — it would fall through to "
                    + "an older release's artifact"
                Issue.record("\(why)")
                continue
            }
            let complaint = RecipeSanity.crossChannelArtifact(
                recipe: recipe,
                remote: VendorProbeSource.makeRemoteVersion(
                    recipe: recipe, version: build, install: recipe.install,
                    plan: (url, nil), resolvedDownload: nil))
            let why = "\(recipe.channel.rawValue) resolves \(item.label) builds by design, but "
                + "its channel proof rejects the artifact: \(complaint ?? "")"
            #expect(complaint == nil, "\(why)")
        }
        #expect(!floor.isEmpty, "\(recipe.channel.rawValue) accepts none of the sampled builds")
        floors.append((recipe.channel, Set(floor)))
    }

    // The floors must still NEST — a less stable channel reaches everything a more
    // stable one does, plus its own. Two floors that are equal, or that merely
    // overlap, mean the version patterns stopped expressing the ladder, and every
    // assertion above would go on passing vacuously.
    for i in floors.indices {
        for j in floors.indices where j > i {
            let (a, b) = (floors[i], floors[j])
            // Variants of ONE channel are two readings of the same rung; only
            // different channels have to sit at different heights.
            guard a.channel != b.channel else { continue }
            let reach = "\(a.channel.rawValue) reaches \(a.floor.sorted()) and "
                + "\(b.channel.rawValue) reaches \(b.floor.sorted())"
            guard a.floor != b.floor else {
                #expect(Bool(false), "\(reach) — the same rung, so the ladder has collapsed")
                continue
            }
            let nested = a.floor.isSubset(of: b.floor) || b.floor.isSubset(of: a.floor)
            #expect(nested, "\(reach) — neither contains the other, so this is no longer a ladder")
        }
    }
}

// WeChat's public appcast: the current release is emitted once per system-version
// band (all carrying the same `sparkle:version`), plus older items. A trimmed but
// faithful slice — item 1 has the enclosure dmg; item 3 is DOCTYPE-wrapped and has
// NO enclosure (it tells the user to download from the website).
private let weChatFeed = #"""
<?xml version="1.0" ?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>
<item>
<title>4.1.10.53</title>
<sparkle:version>268853</sparkle:version>
<sparkle:shortVersionString>4.1.10.53</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
<enclosure url="https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.10.53_39917.dmg?t=1781161112" length="496955386" type="application/octet-stream" sparkle:edSignature="aZyHiWF0=="/>
</item>
<item>
<title>4.1.10.53</title>
<sparkle:version>268853</sparkle:version>
<sparkle:maximumSystemVersion>14.3</sparkle:maximumSystemVersion>
<sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
<enclosure url="https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.10.53_39917.dmg?t=1781161112" sparkle:shortVersionString="4.1.10.53" type="application/octet-stream"/>
</item>
<item>
<title>4.1.10.53</title>
<sparkle:version>268853</sparkle:version>
<sparkle:minimumSystemVersion>14.3</sparkle:minimumSystemVersion>
</item>
<item>
<title>3.8.10.17</title>
<sparkle:version>27317</sparkle:version>
<sparkle:shortVersionString>3.8.10.17</sparkle:shortVersionString>
<enclosure url="https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_3.8.10.17_31000.dmg?t=1" type="application/octet-stream"/>
</item>
</channel></rss>
"""#

@Test func weChatProbesMarketingVersionAndDmg() {
    let recipe = registryRecipe("com.tencent.xinWeChat")
    #expect(recipe.selectHighest, "WeChat lists several shortVersionString — needs highest-wins")
    #expect(!recipe.versionIsBuild, "WeChat compares the MARKETING version (4.1.10), not the build")

    // The feed's 4-segment "4.1.10.53" is truncated to the 3-segment marketing
    // "4.1.10" — what the installed bundle and the official site report. The older
    // item (3.8.10.17 → 3.8.10) loses to it under selectHighest.
    #expect(VendorProbeRecipe.highestVersion(from: weChatFeed, pattern: recipe.versionPattern) == "4.1.10")

    // One-click pulls the FIRST enclosure (newest item), token query intact.
    guard case let .bodyPattern(pat) = recipe.install?.urlSource else {
        Issue.record("expected bodyPattern install source"); return
    }
    #expect(recipe.install?.kind == .dmg)
    #expect(
        VendorProbeRecipe.extractVersion(from: weChatFeed, pattern: pat)
            == "https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.10.53_39917.dmg?t=1781161112")
}

@Test func weChatMarketingVersionDoesNotPhantomUpdate() {
    let recipe = registryRecipe("com.tencent.xinWeChat")

    // On the latest marketing version → up to date, even though a newer build (268853)
    // exists for the same 4.1.10. We deliberately don't surface sub-builds.
    let current = installedApp(bundleID: "com.tencent.xinWeChat", short: "4.1.10", build: "268851")
    #expect(
        verdict(recipe: recipe, extracted: "4.1.10", installed: current) == .upToDate,
        "WeChat phantom-updated against the same marketing version")

    // A genuinely newer marketing version still surfaces, shown as "4.1.10".
    let behind = installedApp(bundleID: "com.tencent.xinWeChat", short: "4.1.9", build: "268000")
    #expect(
        verdict(recipe: recipe, extracted: "4.1.10", installed: behind)
            == .updateAvailable(latest: "4.1.10"),
        "WeChat missed a real marketing-version bump")
}

@Test func nonBuildRecipesStillCompareAgainstMarketingVersion() {
    // Teams and OneDrive stay non-build. `extracted` is what each recipe's pattern
    // captures (OneDrive: the manifest's 3-component marketing string); short
    // / build are the real installed Info.plist fields read from the vendor pkg.
    // An installed copy at the current version is up to date; a newer one surfaces.
    struct Case { let bundleID, short, build, current, newer: String }
    for c in [
        // Teams: short == build == the detected version.
        Case(bundleID: "com.microsoft.teams2", short: "26120.3106.4725.800",
             build: "26120.3106.4725.800", current: "26120.3106.4725.800",
             newer: "26121.0.0.0"),
        // OneDrive: short is 3-component, build merges the first two. The pattern
        // captures the manifest's CFBundleShortVersionString (== short).
        Case(bundleID: "com.microsoft.OneDrive", short: "26.078.0426",
             build: "26078.0426.0002", current: "26.078.0426", newer: "26.079.0501"),
    ] {
        let recipe = registryRecipe(c.bundleID)
        #expect(!recipe.versionIsBuild)
        let installed = installedApp(bundleID: c.bundleID, short: c.short, build: c.build)
        #expect(
            verdict(recipe: recipe, extracted: c.current, installed: installed) == .upToDate,
            "\(c.bundleID) phantom-updated against its own installed version")
        #expect(
            verdict(recipe: recipe, extracted: c.newer, installed: installed)
                == .updateAvailable(latest: c.newer),
            "\(c.bundleID) missed a real update")
    }
}

@Test func microsoftTeamsInstallBuildLinkAnchorsToCanaryTrack() {
    // The install pattern must pull the buildLink from the WebView2Canary block,
    // not the WebView2 block listed first — otherwise detection (Canary) and
    // install (WebView2) point at different version tracks.
    let fixture = #"""
    {"BuildSettings":{"WebView2":{"macOS":{"latestVersion":"25290.302.4044.3989","buildLink":"https://installer.teams.static.microsoft/production-osx/25290.302.4044.3989/MicrosoftTeams.pkg"}},"WebView2Canary":{"macOS":{"latestVersion":"26120.3106.4725.800","buildLink":"https://teamsinstaller.public.onecdn.static.microsoft/production-osx/26120.3106.4725.800/MicrosoftTeams.pkg"}}}}
    """#
    let recipe = registryRecipe("com.microsoft.teams2")
    guard case let .bodyPattern(pattern)? = recipe.install?.urlSource else {
        Issue.record("Teams recipe lost its bodyPattern install spec")
        return
    }
    let link = VendorProbeRecipe.extractVersion(from: fixture, pattern: pattern)
    #expect(link == "https://teamsinstaller.public.onecdn.static.microsoft/production-osx/26120.3106.4725.800/MicrosoftTeams.pkg")
}

// Thunderbird Nightly/Daily must have NO changelogURL: thunderbird.net publishes
// no nightly release notes and no recipe targets it, so a changelogURL would only
// embed the unrelated stable releases page. nil → honest "No release notes" state.
@Test func thunderbirdDailyHasNoChangelogURL() throws {
    let daily = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "org.mozilla.thunderbird-daily" })
    #expect(daily.channel == .nightly)
    #expect(daily.changelogURL == nil)
}

// Thunderbird — every channel is one-click via Mozilla's `download.mozilla.org`
// per-channel `-latest` redirect (302 → CDN `.dmg`). Lock in that each recipe
// carries a `.redirect` dmg install pointing at its own product code, so a future
// edit can't silently drop a channel back to detection-only or cross-wire it.
@Test func thunderbirdAllChannelsOneClickDmg() throws {
    let expected: [(channel: ReleaseChannel, product: String)] = [
        (.stable, "thunderbird-latest"),
        (.beta, "thunderbird-beta-latest"),
        (.esr, "thunderbird-esr-latest"),
        (.nightly, "thunderbird-nightly-latest"),
    ]
    for (channel, product) in expected {
        let recipe = try #require(
            VendorProbeRegistry.recipes.first {
                $0.bundleID.hasPrefix("org.mozilla.thunderbird") && $0.channel == channel
            },
            "missing Thunderbird recipe for channel \(channel)")
        let install = try #require(recipe.install, "\(channel) must be one-click")
        #expect(install.kind == .dmg)
        guard case let .redirect(url) = install.urlSource else {
            Issue.record("\(channel) install must use a .redirect URL source")
            continue
        }
        #expect(url.absoluteString.contains("product=\(product)"))
        #expect(url.absoluteString.contains("os=osx"))
    }
}

// Firefox — same Mozilla one-click mechanism as Thunderbird, across all five
// channels. Dev Edition's product code is `firefox-devedition-latest` (NOT a
// plain `-dev`), so lock that mapping in too.
@Test func firefoxAllChannelsOneClickDmg() throws {
    let expected: [(bundleID: String, channel: ReleaseChannel, product: String)] = [
        ("org.mozilla.firefox", .stable, "firefox-latest"),
        ("org.mozilla.firefox", .beta, "firefox-beta-latest"),
        ("org.mozilla.firefox", .esr, "firefox-esr-latest"),
        ("org.mozilla.firefoxdeveloperedition", .dev, "firefox-devedition-latest"),
        ("org.mozilla.nightly", .nightly, "firefox-nightly-latest"),
    ]
    for (bundleID, channel, product) in expected {
        let recipe = try #require(
            VendorProbeRegistry.recipes.first {
                $0.bundleID == bundleID && $0.channel == channel
            },
            "missing Firefox recipe for \(bundleID)/\(channel)")
        let install = try #require(recipe.install, "\(channel) must be one-click")
        #expect(install.kind == .dmg)
        guard case let .redirect(url) = install.urlSource else {
            Issue.record("\(channel) install must use a .redirect URL source")
            continue
        }
        #expect(url.absoluteString.contains("product=\(product)"))
        #expect(url.absoluteString.contains("os=osx"))
    }
}

// Signal stable resolves the arm64 ZIP from its matching file-list entry,
// excluding the x64 top-level path and the universal DMG.
@Test func signalOneClickResolvesArm64ZIP() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "org.whispersystems.signal-desktop" })
    let body = """
    version: 8.14.0
    files:
      - url: signal-desktop-mac-x64-8.14.0.zip
        sha512: ZIPx64sha==
        size: 145932354
      - url: signal-desktop-mac-arm64-8.14.0.zip
        sha512: ZIParm64sha==
        size: 137665143
      - url: signal-desktop-mac-universal-8.14.0.dmg
        sha512: DMGuniversalSha512Value==
        size: 256425367
    path: signal-desktop-mac-x64-8.14.0.zip
    """
    let install = try #require(recipe.install)
    #expect(install.kind == .zip)
    guard case let .bodyPatternRelative(pat, base) = install.urlSource else {
        Issue.record("expected bodyPatternRelative"); return
    }
    let fn = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: pat))
    // Must grab the arm64 ZIP, never the x64 ZIP or universal DMG.
    #expect(URL(string: fn, relativeTo: base)?.absoluteString
        == "https://updates.signal.org/desktop/signal-desktop-mac-arm64-8.14.0.zip")
}

// Obsidian — the manifest's own downloadUrl is an asar.gz we can't apply, so the
// one-click templates the GitHub release dmg from the STABLE latestVersion. The
// trap: a nested `beta` object carries a HIGHER latestVersion — the field regex
// (first match) must pick stable, or we'd ship a beta dmg to a stable install.
@Test func obsidianOneClickTemplatesStableDmgNotBeta() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "md.obsidian" })
    let body = """
    {"minimumVersion":"0.14.5","latestVersion":"1.12.7",\
    "downloadUrl":"https://github.com/obsidianmd/obsidian-releases/releases/download/v1.12.7/obsidian-1.12.7.asar.gz",\
    "beta":{"latestVersion":"1.13.1","downloadUrl":"https://releases.obsidian.md/release/obsidian-1.13.1.asar.gz"}}
    """
    let install = try #require(recipe.install)
    #expect(install.kind == .dmg)
    guard case let .bodyTemplate(template, fields) = install.urlSource else {
        Issue.record("expected bodyTemplate"); return
    }
    var filled = template
    for (i, pat) in fields.enumerated() {
        let v = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: pat))
        filled = filled.replacingOccurrences(of: "{\(i)}", with: v)
    }
    #expect(filled
        == "https://github.com/obsidianmd/obsidian-releases/releases/download/v1.12.7/Obsidian-1.12.7.dmg")
}

// Notion — one-click reuses the same /desktop/mac/download 307 the probe reads,
// HEAD-following it to the versioned universal dmg. Detection still uses
// followRedirects:false (reads the 307 itself) — the two must not be conflated.
@Test func notionOneClickRedirectsToDmg() throws {
    let recipe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "notion.id" })
    #expect(recipe.followRedirects == false) // detection still reads the 307, not the 203MB body
    let install = try #require(recipe.install)
    #expect(install.kind == .dmg)
    guard case let .redirect(url) = install.urlSource else {
        Issue.record("expected redirect install"); return
    }
    #expect(url.absoluteString == "https://www.notion.so/desktop/mac/download")
}

// Batch 3 one-click wiring — verify each recipe's install URLSource resolves the
// RIGHT installer from a realistic body (the traps: stable-vs-beta keys, the
// ascending Orion feed's newest-last enclosure, macOS-vs-Windows in the Plex feed).
@Test func batch3OneClickInstallSourcesResolveCorrectly() throws {
    func recipe(_ id: String, channel: ReleaseChannel = .stable) throws -> VendorProbeRecipe {
        try #require(VendorProbeRegistry.recipes.first { $0.bundleID == id && $0.channel == channel })
    }
    func bodyPattern(_ r: VendorProbeRecipe) throws -> String {
        guard case let .bodyPattern(p) = try #require(r.install).urlSource else {
            Issue.record("\(r.bundleID): expected bodyPattern"); return ""
        }
        return p
    }

    // Cursor — downloadUrl dmg.
    let cursorBody = #"{"downloadUrl":"https://downloads.cursor.com/production/abc/darwin/arm64/Cursor-darwin-arm64.dmg","version":"3.7.42"}"#
    #expect(VendorProbeRecipe.extractVersion(from: cursorBody, pattern: try bodyPattern(try recipe("com.todesktop.230313mzl4w4u92")))
        == "https://downloads.cursor.com/production/abc/darwin/arm64/Cursor-darwin-arm64.dmg")

    let grokBuildBody = #"{"version":"3.32.25","downloadUrl":"https://downloads.cursor.com/production/abc/darwin/arm64/GrokBuild-darwin-arm64.dmg"}"#
    let cursorInstall = try bodyPattern(try recipe("com.todesktop.230313mzl4w4u92"))
    #expect(VendorProbeRecipe.extractVersion(from: grokBuildBody, pattern: cursorInstall)
        == "https://downloads.cursor.com/production/abc/darwin/arm64/GrokBuild-darwin-arm64.dmg")
    let otherProduct = grokBuildBody.replacingOccurrences(of: "GrokBuild-darwin-arm64", with: "GrokBot-darwin-arm64")
    #expect(VendorProbeRecipe.extractVersion(from: otherProduct, pattern: cursorInstall) == nil)

    // Raycast — downloadURL (proxy-wrapped presigned url, no literal quote inside).
    let rayBody = #"{"version":"1.104.19","downloadURL":"https://worker.raycast-releases.com/?url=https%3A%2F%2Fx.dmg%26X-Amz-Algorithm%3DAWS4"}"#
    #expect(VendorProbeRecipe.extractVersion(from: rayBody, pattern: try bodyPattern(try recipe("com.raycast.macos")))
        == "https://worker.raycast-releases.com/?url=https%3A%2F%2Fx.dmg%26X-Amz-Algorithm%3DAWS4")

    // Shottr — must grab "package", NOT "betaPackage".
    let shottrBody = #"{"betaPackage":"https://shottr.cc/dl/eap/Shottr-1.9.pkg","package":"https://shottr.cc/dl/Shottr-1.9.1.pkg"}"#
    #expect(VendorProbeRecipe.extractVersion(from: shottrBody, pattern: try bodyPattern(try recipe("cc.ffitch.shottr")))
        == "https://shottr.cc/dl/Shottr-1.9.1.pkg")

    // Element stable + nightly — nested updateTo.url zip from each feed's body.
    let elBody = #"{"currentRelease":"1.12.21","releases":[{"updateTo":{"url":"https://packages.element.io/desktop/update/macos/Element-1.12.21-universal-mac.zip"}}]}"#
    #expect(VendorProbeRecipe.extractVersion(from: elBody, pattern: try bodyPattern(try recipe("im.riot.app")))
        == "https://packages.element.io/desktop/update/macos/Element-1.12.21-universal-mac.zip")

    // Plex — MacOS universal zip, not the Windows installer that appears earlier.
    let plexBody = #"{"Windows":{"releases":[{"url":"https://downloads.plex.tv/plex-desktop/1.1/windows/Plex-Setup.exe"}]},"#
        + #""MacOS":{"version":"1.112.0","releases":[{"url":"https://downloads.plex.tv/plex-desktop/1.112.0.359-0d79a49f/macos/Plex-1.112.0.359-0d79a49f-universal.zip"}]}}"#
    #expect(VendorProbeRecipe.extractVersion(from: plexBody, pattern: try bodyPattern(try recipe("tv.plex.desktop")))
        == "https://downloads.plex.tv/plex-desktop/1.112.0.359-0d79a49f/macos/Plex-1.112.0.359-0d79a49f-universal.zip")

    // Orion — ASCENDING feed: install must take the LAST enclosure (newest), not first.
    let orionRecipe = try recipe("com.kagi.kagimacOS")
    guard case let .bodyPatternLast(orionPat) = try #require(orionRecipe.install).urlSource else {
        Issue.record("Orion: expected bodyPatternLast"); return
    }
    let orionBody = """
    <item><enclosure url="https://browser.kagi.com/updates/14_0/126.zip"/></item>
    <item><enclosure url="https://cdn.kagi.com/updates/26_0/147.zip"/></item>
    <item><enclosure url="https://cdn.kagi.com/updates/26_0/147.1.zip"/></item>
    """
    #expect(VendorProbeRecipe.lastMatch(from: orionBody, pattern: orionPat)
        == "https://cdn.kagi.com/updates/26_0/147.1.zip")
    // First-match would wrongly grab the oldest.
    #expect(VendorProbeRecipe.extractVersion(from: orionBody, pattern: orionPat)
        == "https://browser.kagi.com/updates/14_0/126.zip")

    // Slack uses .redirect; just assert kind + that it's wired.
    if case .redirect = try #require(try recipe("com.tinyspeck.slackmacgap").install).urlSource {} else {
        Issue.record("Slack: expected redirect")
    }
    // Discord's three channels install from their own distro host, pinned to the
    // version the probe resolved — NOT from `discord.com/api/download…`, whose
    // redirect answers `format=dmg` with HTTP 400 and, without it, served a
    // build a release behind the manifest on 2026-11-03 (History has the
    // measurements). Each URL's host is also what its channel proof keys on.
    let discordTemplates: [(bundleID: String, channel: ReleaseChannel, template: String)] = [
        ("com.hnc.Discord", .stable,
         "https://dl.discordapp.net/distro/app/stable/osx/universal/{version}/Discord.dmg"),
        ("com.hnc.DiscordPTB", .ptb,
         "https://ptb.dl2.discordapp.net/distro/app/ptb/osx/universal/{version}/DiscordPTB.dmg"),
        ("com.hnc.DiscordCanary", .canary,
         "https://canary.dl2.discordapp.net/distro/app/canary/osx/universal/{version}/DiscordCanary.dmg"),
    ]
    for (bundleID, channel, template) in discordTemplates {
        guard case let .versionTemplate(actual) =
            try #require(try recipe(bundleID, channel: channel).install).urlSource else {
            Issue.record("\(bundleID): expected versionTemplate"); continue
        }
        #expect(actual == template)
    }
    #expect(try recipe("im.riot.nightly", channel: .nightly).install != nil)
}

// WeType (微信输入法) — reads the manifest the vendor's own stub installer reads.
//
// The real 2026-08-20 response of
// `z.weixin.qq.com/web/mac/download?channel=InstallInfo`, which 302s to a
// per-build `install_info_<ver>_<build>.json`.
private let weTypeInstallInfoFixture = #"""
{
  "zip_download_url": "https://download.weread.qq.com/app/wxkb/mac/2.2.3/WeType_2.2.3_657.zip",
  "zip_download_md5": "001fb418c7974c112bfc7ebbf47d483e",
  "zip_version": "2.2.3.657",
  "package_type": ""
}
"""#

@Test func weTypeReadsTheAppBuildNotTheInstallerStubs() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.tencent.inputmethod.wetype" })
    #expect(recipe.versionIsBuild)  // compared against CFBundleVersion, not 2.2.3
    #expect(recipe.url.absoluteString.contains("channel=InstallInfo"))

    // `zip_version` is major.minor.patch.build — the build is the LAST component,
    // and the marketing string is the first three. Splitting it the other way is
    // the whole bug this recipe used to have, in miniature.
    #expect(VendorProbeRecipe.extractVersion(
        from: weTypeInstallInfoFixture, pattern: recipe.versionPattern) == "657")
    let display = try #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(
        from: weTypeInstallInfoFixture, pattern: display) == "2.2.3")
}

/// What the previous recipe read, and why it was wrong — kept as a test so the
/// registry can never drift back to it.
///
/// It scraped `WeTypeInstaller_<x.y.z>_<build>_<letter>.zip` filenames off the
/// change-log page and treated that pair as the app's version. Those numbers
/// belong to the **installer stub**, which ships no payload: the stub in hand is
/// 2.2.0 (643) and installs 2.2.3 (657). The two schemes ran close enough to look
/// right, so nothing ever failed — the recipe just answered from the wrong
/// namespace, and only `remote is BEHIND the installed copy` in the nightly sweep
/// ever objected.
@Test func theInstallerStubFilenameIsNotTheAppVersion() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.tencent.inputmethod.wetype" })
    let oldPageBody = #"{"appInfo":{"mac":{"macwx_work_install_guide":"https://download.z.weixin.qq.com/app/mac/2.2.2/WeTypeInstaller_2.2.2_647_h.zip"}}}"#
    // The old source must no longer resolve to anything under the new pattern.
    #expect(VendorProbeRecipe.extractVersion(
        from: oldPageBody, pattern: recipe.versionPattern) == nil)
    #expect(!recipe.url.absoluteString.contains("change-log"))

    // The other trap the old recipe had to dodge, and that this endpoint removes
    // structurally: the change-log page lists every platform in one flat list
    // (`"platform":1`=iOS … `3`=macOS), so an unanchored highest-version pattern
    // takes iOS's number and reports a phantom update. The InstallInfo manifest
    // is macOS-only, so there is nothing to disambiguate.
    let flatList = """
    [{"id":120,"title":"x for iOS","version":"3.5.3","platform":1},\
    {"id":152,"title":"x for Mac","version":"2.2.2","platform":3}]
    """
    #expect(VendorProbeRecipe.highestVersion(
        from: flatList, pattern: #""version":"([0-9][^"]*)""#) == "3.5.3")
    #expect(VendorProbeRecipe.extractVersion(
        from: flatList, pattern: recipe.versionPattern) == nil)
}

/// One-click, restored 2026-08-28 after the 0.3.25 withdrawal. The install URL is
/// read from the same InstallInfo manifest the version comes from, and it is the
/// real payload (`WeType_<ver>_<build>.zip`, a notarized `WeType.app`) rather than
/// the marketing page's ~3 MB installer stub — so the archive unpacks straight to
/// the bundle and needs no `nestedArchivePath`, unlike DoubaoIme's.
///
/// Pinned against the verbatim fixture rather than a hand-written URL: the pattern
/// has to select exactly one thing out of the real response, and "exactly one" is
/// the property that stops a first-match rule from drifting onto a sibling field.
@Test func weTypeOneClickReadsThePayloadURLFromTheInstallManifest() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.tencent.inputmethod.wetype" })
    #expect(recipe.versionIsBuild)
    #expect(recipe.displayVersionPattern != nil)
    let spec = try #require(recipe.install)
    #expect(spec.kind == .zip)
    // The payload IS the app: no stub to unwrap on this vendor.
    #expect(spec.nestedArchivePath == nil)
    guard case .bodyPattern(let pattern) = spec.urlSource else {
        Issue.record("WeType's install URL must come from the manifest body")
        return
    }
    let matches = matchCount(of: pattern, in: weTypeInstallInfoFixture)
    #expect(matches == 1, "the install pattern must select exactly one URL, found \(matches)")
    #expect(VendorProbeRecipe.extractVersion(from: weTypeInstallInfoFixture, pattern: pattern)
        == "https://download.weread.qq.com/app/wxkb/mac/2.2.3/WeType_2.2.3_657.zip")
}

/// Count how many times `pattern` matches — the check that separates "this rule
/// picks the right entry" from "this rule happens to have the right entry first".
private func matchCount(of pattern: String, in body: String) -> Int {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return -1 }
    return regex.numberOfMatches(in: body, range: NSRange(body.startIndex..., in: body))
}

// 豆包输入法 (DoubaoIme) — the real 2026-08-21 response of
// `ime.doubao.com/api/v1/app/download_url?platform=macos`, verbatim (183 bytes).
// It carries THREE numbers and only one of them is the app's version.
private let doubaoImeDownloadURLFixture = #"""
{"code":0,"data":{"url":"https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/DoubaoImeInstaller_v90602_release.zip","version_code":1002007,"version_name":"V0.9.6"},"msg":"success"}
"""#

/// Three numbers in one response, and only ONE of them has a local counterpart in
/// the same namespace: the `v90602` in the zip filename, which the installed bundle
/// repeats in its custom `Wave Build Version Number` key. That is the comparison
/// pair. `version_name` is the string the row SHOWS, and `version_code` 1002007
/// belongs to nothing on this machine.
@Test func doubaoImeComparesTheVendorCodeAndShowsTheMarketingName() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.bytedance.inputmethod.doubaoime" })
    #expect(recipe.versionIsBuild)
    #expect(VendorProbeRecipe.extractVersion(
        from: doubaoImeDownloadURLFixture, pattern: recipe.versionPattern) == "90602")
    let display = try #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(
        from: doubaoImeDownloadURLFixture, pattern: display) == "0.9.6")

    // The number that must never be picked up: it sits in the same response, next to
    // the one that is right, and reads like a version code because it is one — just
    // from the vendor's other namespace.
    #expect(doubaoImeDownloadURLFixture.contains("\"version_code\":1002007"))
    #expect(VendorProbeRecipe.extractVersion(
        from: doubaoImeDownloadURLFixture, pattern: recipe.versionPattern) != "1002007")
}

/// `AppScanner` must hand `evaluate()` the vendor's code, never `CFBundleVersion`.
/// The installed bundle stamps every build `CFBundleVersion = 1`, so the substitution
/// is what makes this app comparable at all — and its ABSENCE (a future build that
/// drops the custom key) has to degrade to the marketing branch, not to `90602 > 1`.
@Test func doubaoImeBuildComesFromTheWaveKeyAndFallsBackToNothing() {
    #expect(AppScanner.buildVersionIsOverridden(bundleID: "com.bytedance.inputmethod.doubaoime"))
    #expect(AppScanner.waveBuildVersionNumber([
        "CFBundleVersion": "1",
        "Wave Build Version": "0.9.6.2",
        "Wave Build Version Number": "90602",
    ]) == "90602")
    // Numeric plists round-trip as NSNumber; both spellings must work.
    #expect(AppScanner.waveBuildVersionNumber(["Wave Build Version Number": 90602]) == "90602")
    // Absent, empty, or non-numeric → nil, which is what sends `evaluate()` back to
    // comparing marketing versions.
    #expect(AppScanner.waveBuildVersionNumber(["CFBundleVersion": "1"]) == nil)
    #expect(AppScanner.waveBuildVersionNumber(["Wave Build Version Number": ""]) == nil)
    #expect(AppScanner.waveBuildVersionNumber(["Wave Build Version Number": "0.9.6.2"]) == nil)

    // The shape a bundle without the scheme actually has. Taken from the 0.5.7 build
    // (2026-03-26, payload of `DoubaoImeInstaller_v0.5.7.app`), whose Info.plist has
    // no `Wave Build Version*` keys AND no `CFBundleVersion` at all; `channel-verify`
    // against that real bundle reads `build version <none>` and lands on the
    // marketing branch (`UPDATE 0.5.7 → 0.9.6`).
    //
    // Provenance, so nobody over-reads it: that build is from the 内测 period (Mac
    // 内测 late March 2026, public launch 2026-05-12), so it is evidence of what a
    // pre-scheme bundle looks like, NOT evidence that a shipped release might drop
    // the keys. The no-fallback design does not rest on that prediction — it costs
    // nothing and is strictly safer either way.
    #expect(AppScanner.waveBuildVersionNumber([
        "CFBundleIdentifier": "com.bytedance.inputmethod.doubaoime",
        "CFBundleShortVersionString": "0.5.7",
        "Doubaoime build version (short)": "0.5.7",
    ]) == nil)
}

/// The end-to-end verdict, through the same `evaluate` the app uses — both with the
/// custom key present (build namespace) and with it gone (marketing fallback). The
/// second half is the one that matters: it pins that a bundle without the key is
/// never compared as "1".
@Test func doubaoImeVerdictIsExactWithTheKeyAndSafeWithoutIt() {
    func app(build: String?) -> InstalledApp {
        InstalledApp(
            name: "DoubaoIme", bundleID: "com.bytedance.inputmethod.doubaoime",
            shortVersion: "0.9.6", buildVersion: build,
            path: URL(fileURLWithPath: "/Library/Input Methods/DoubaoIme.app"),
            isMASApp: false, sparkleFeedURL: nil)
    }
    func remote(_ build: String?, _ short: String) -> RemoteVersion {
        RemoteVersion(shortVersion: short, version: build, downloadURL: nil, sourceName: "Vendor")
    }

    // Key present: exact, and a same-marketing-version respin is visible.
    #expect(UpdateChecker.evaluate(
        installed: app(build: "90602"), remote: remote("90602", "0.9.6")) == .upToDate)
    #expect(UpdateChecker.evaluate(
        installed: app(build: "90601"), remote: remote("90602", "0.9.6"))
        == .updateAvailable(latest: "0.9.6"))

    // Key gone: no build on either side of the comparison, so the marketing branch
    // decides. NOT `90602 > 1`.
    #expect(UpdateChecker.evaluate(
        installed: app(build: nil), remote: remote(nil, "0.9.6")) == .upToDate)
    #expect(UpdateChecker.evaluate(
        installed: app(build: nil), remote: remote(nil, "0.9.7"))
        == .updateAvailable(latest: "0.9.7"))
}

/// Why the disk-vs-running restart check must SKIP an app whose build `AppScanner`
/// substitutes.
///
/// `lsappinfo` — the only source for what a running process is — reports
/// `CFBundleVersion` and nothing else. For 豆包输入法 that is a flat `1`, while the
/// scan reports `90602`. Compared against each other the disk side always wins, and
/// a current, freshly-launched input method wears a permanent Restart badge reading
/// `0.9.6 (1) → 0.9.6 (90602)`. That shipped, briefly, in the commit that introduced
/// the substitution; `AppListModel.computeRestartInfo` now skips these apps.
///
/// This pins the PREMISE (the two namespaces really do compare that way), so the
/// reason for the skip stays legible even though the skip itself lives in the app
/// target, which has no test bundle.
@Test func aSubstitutedBuildIsNotComparableWithTheRuntimeBuild() {
    #expect(AppScanner.buildVersionIsOverridden(bundleID: "com.bytedance.inputmethod.doubaoime"))
    #expect(AppScanner.buildVersionIsOverridden(bundleID: "com.apple.dt.Xcode"))
    // The false "needs restart" in miniature.
    #expect(VersionComparator.isNewer("90602", than: "1"))
    // An app whose build is NOT substituted compares like-for-like and must keep
    // working — this is the ordinary case the skip must not touch.
    #expect(!AppScanner.buildVersionIsOverridden(bundleID: "com.tencent.inputmethod.wetype"))
    #expect(VersionComparator.isNewer("657", than: "643"))
}

/// One-click, through one of the two recipes in the registry whose download is
/// NOT the app (QianwenIME is the other, a `.dmg` with the same shape):
/// `DoubaoImeInstaller_v<code>_release.zip` unpacks to an installer stub
/// carrying `DoubaoIme.zip` inside it. `nestedArchivePath` is what makes that
/// installable at all — without it the bundle-id gate refuses the stub's
/// `…doubaoime.installer` over the app's `…doubaoime`, which is the correct
/// refusal of the wrong bundle.
@Test func doubaoImeOneClickUnwrapsTheInstallerStub() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.bytedance.inputmethod.doubaoime" })
    #expect(recipe.displayVersionPattern != nil)
    #expect(UpdatePolicy.isInputMethod(
        URL(fileURLWithPath: "/Library/Input Methods/DoubaoIme.app")))
    let spec = try #require(recipe.install)
    #expect(spec.kind == .zip)
    #expect(spec.nestedArchivePath == "Contents/Resources/DoubaoIme.zip")
    guard case .bodyPattern(let pattern) = spec.urlSource else {
        Issue.record("DoubaoIme's install URL must come from the response body")
        return
    }
    let matches = matchCount(of: pattern, in: doubaoImeDownloadURLFixture)
    #expect(matches == 1, "the install pattern must select exactly one URL, found \(matches)")
    #expect(VendorProbeRecipe.extractVersion(from: doubaoImeDownloadURLFixture, pattern: pattern)?
        .hasSuffix("DoubaoImeInstaller_v90602_release.zip") == true)
}

// The same endpoint on 2026-10-11, verbatim (238 bytes): the filename gained a
// `_<date>_<time>_<id>` tail after `_release`, and a `release_date` field appeared.
// Issue #1178: the old `_release\.zip` anchor matched nothing in it.
private let doubaoImeSuffixedDownloadURLFixture = #"""
{"code":0,"data":{"release_date":"2026.10.10","url":"https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/DoubaoImeInstaller_v1000207_release_20261010_175807_23027789.zip","version_code":1002012,"version_name":"V1.0.2"},"msg":"success"}
"""#

/// #1178. The compared value is still the `v<code>` before `_release`; the tail
/// after it is a date, a time and an id, all digits, and none of them may be read
/// as the code. `1000207` is what the 1.0.2 payload's `DoubaoIme.app` carries in
/// `Wave Build Version Number`, and so does the installer stub around it (both
/// read 2026-10-11). `version_code` `1002012` still matches nothing local.
@Test func doubaoImeReadsTheCodeFromASuffixedInstallerName() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.bytedance.inputmethod.doubaoime" })
    #expect(VendorProbeRecipe.extractVersion(
        from: doubaoImeSuffixedDownloadURLFixture, pattern: recipe.versionPattern) == "1000207")
    let display = try #require(recipe.displayVersionPattern)
    #expect(VendorProbeRecipe.extractVersion(
        from: doubaoImeSuffixedDownloadURLFixture, pattern: display) == "1.0.2")

    let spec = try #require(recipe.install)
    guard case .bodyPattern(let pattern) = spec.urlSource else {
        Issue.record("DoubaoIme's install URL must come from the response body")
        return
    }
    let matches = matchCount(of: pattern, in: doubaoImeSuffixedDownloadURLFixture)
    #expect(matches == 1, "the install pattern must select exactly one URL, found \(matches)")
    #expect(VendorProbeRecipe.extractVersion(from: doubaoImeSuffixedDownloadURLFixture, pattern: pattern)
        == "https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/"
        + "DoubaoImeInstaller_v1000207_release_20261010_175807_23027789.zip")
}

/// #1178 through the production path: the real recipe, pointed at a loopback copy
/// of the 2026-10-11 response, through `probeDiagnostic` and then `evaluate`.
/// The installed 1.0.0 (`Wave Build Version Number` 1000002) is offered 1.0.2, a
/// copy already on 1000207 is up to date, and the installer the probe hands over
/// is the suffixed zip the response names, unwrapped through the same nested path.
@Test func doubaoImeSuffixedResponseResolvesThroughTheProbe() async throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.bytedance.inputmethod.doubaoime" })
    let server = try RecipeVerificationTests.StubServer(body: doubaoImeSuffixedDownloadURLFixture)
    defer { server.stop() }
    let outcome = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(outcome.remote, "failure: \(String(describing: outcome.failure))")
    #expect(remote.version == "1000207")
    #expect(remote.shortVersion == "1.0.2")
    #expect(remote.downloadURL?.absoluteString
        == "https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/"
        + "DoubaoImeInstaller_v1000207_release_20261010_175807_23027789.zip")
    #expect(remote.nestedArchivePath == "Contents/Resources/DoubaoIme.zip")

    func app(_ short: String, _ build: String) -> InstalledApp {
        InstalledApp(
            name: "DoubaoIme", bundleID: "com.bytedance.inputmethod.doubaoime",
            shortVersion: short, buildVersion: build,
            path: URL(fileURLWithPath: "/Library/Input Methods/DoubaoIme.app"),
            isMASApp: false, sparkleFeedURL: nil)
    }
    #expect(UpdateChecker.evaluate(installed: app("1.0.0", "1000002"), remote: remote)
        == .updateAvailable(latest: "1.0.2"))
    #expect(UpdateChecker.evaluate(installed: app("1.0.2", "1000207"), remote: remote) == .upToDate)
}

// The same endpoint on 2026-10-28, verbatim (215 bytes): a numeric `_2` segment
// now sits BETWEEN the code and `_release`. Issue #1704: `v([0-9]+)_release`
// matched nothing in it.
private let doubaoImeMidSegmentDownloadURLFixture = #"""
{"code":0,"data":{"release_date":"2026.10.26","url":"https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/DoubaoImeInstaller_v1000302_2_release.zip","version_code":1002014,"version_name":"V1.0.3"},"msg":"success"}
"""#

/// #1704 through the production path. `1000302` is what the 1.0.3 payload's
/// `DoubaoIme.app` carries in `Wave Build Version Number` (read 2026-10-28, beside
/// `Wave Build Version` 1.0.3.2), so the `_2` before `_release` is not part of the
/// compared code and must never be read as it.
@Test func doubaoImeReadsTheCodeBeforeANumericSegment() async throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.bytedance.inputmethod.doubaoime" })
    let server = try RecipeVerificationTests.StubServer(body: doubaoImeMidSegmentDownloadURLFixture)
    defer { server.stop() }
    let outcome = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    let remote = try #require(outcome.remote, "failure: \(String(describing: outcome.failure))")
    #expect(remote.version == "1000302")
    #expect(remote.shortVersion == "1.0.3")
    #expect(remote.downloadURL?.absoluteString
        == "https://lf-wave.doubaocdn.com/obj/doubao-ime/app/macos/"
        + "DoubaoImeInstaller_v1000302_2_release.zip")
    #expect(remote.nestedArchivePath == "Contents/Resources/DoubaoIme.zip")
}

/// Every recipe that declares a nested payload must name a path INSIDE a bundle's
/// `Contents` — derived from the registry rather than from a list, so the next one
/// inherits the check. A `..` or an absolute path here would be two steps upstream
/// of a privileged swap.
@Test func nestedPayloadPathsStayInsideTheBundle() {
    for recipe in VendorProbeRegistry.recipes {
        guard let nested = recipe.install?.nestedArchivePath else { continue }
        #expect(nested.hasPrefix("Contents/"), "\(recipe.bundleID): \(nested)")
        #expect(!nested.contains(".."), "\(recipe.bundleID): \(nested)")
        #expect(!nested.hasPrefix("/"), "\(recipe.bundleID): \(nested)")
    }
}

/// The two unwraps are alternatives, not layers: `nestedArchivePath` takes a
/// `.app` out of a signed stub, `contentsArchivePattern` assembles a bundle out
/// of a bare `Contents` directory. A recipe declaring both would describe two
/// different shapes for one download, and only the second would run.
@Test func aRecipeDeclaresOneKindOfNestedPayload() {
    for recipe in VendorProbeRegistry.recipes {
        guard let install = recipe.install else { continue }
        #expect(
            install.nestedArchivePath == nil || install.contentsArchivePattern == nil,
            "\(recipe.bundleID) declares both")
    }
}

/// A `contentsArchivePattern` selects a member of an archive by name, so it must
/// be anchored at both ends — an unanchored pattern would match a longer name
/// that merely contains it, and the member it picks becomes the app's interior.
@Test func contentsArchivePatternsAreAnchored() {
    for recipe in VendorProbeRegistry.recipes {
        guard let pattern = recipe.install?.contentsArchivePattern else { continue }
        #expect(pattern.hasPrefix("^"), "\(recipe.bundleID): \(pattern)")
        #expect(pattern.hasSuffix("$"), "\(recipe.bundleID): \(pattern)")
    }
}

// Alcove — the old public endpoint (update.tryalcove.com) went NXDOMAIN, so the
// no-credential probe now reads download.tryalcove.com/latest. Real 2026-07-29
// response below (verbatim, 210 bytes). Two things this locks down:
//   1. the key is `version`, and the sibling `minimum_system_version` must never be
//      mistaken for it — hence the `{`/`,` anchor before the key;
//   2. it stays DETECTION-ONLY: the public dmg beside this metadata was still the
//      1.7.7 (199) trial build while /latest said 1.7.9, so an install spec would
//      install a version older than the one detected and strand the row on a
//      phantom "update available".
@Test func alcovePublicProbeReadsVersionNotMinimumSystemVersion() throws {
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "com.henrikruscon.Alcove" })
    #expect(recipe.url.absoluteString == "https://download.tryalcove.com/latest")
    #expect(recipe.install == nil)      // see (2) above — do not re-attach
    #expect(!recipe.versionIsBuild)     // `version` is marketing (== CFBundleShortVersionString)

    let body = #"{"version":"1.7.9","build":203,"published_at":"2026-06-30T20:57:57.000Z",""#
        + #""assets":[{"name":"Alcove.zip","size_bytes":15269999},{"name":"Alcove.dmg","size_bytes":16086914}],"#
        + #""minimum_system_version":"15 Sequoia"}"#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern) == "1.7.9")

    // The `build` number must not leak into the compared value (203 > 1.7.9 would
    // be a permanent phantom update).
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern) != "203")

    // Field order isn't guaranteed: even with a version-shaped minimum_system_version
    // listed first, the anchor keeps us on the real `version` key.
    let reordered = #"{"build":203,"minimum_system_version":"15.2.1","version":"1.8.0","assets":[]}"#
    #expect(VendorProbeRecipe.extractVersion(from: reordered, pattern: recipe.versionPattern) == "1.8.0")

    // Regression: the retired update.tryalcove.com shape (`tag_name`) finds nothing
    // here, which is exactly how the old recipe went silently blank.
    #expect(VendorProbeRecipe.extractVersion(
        from: body, pattern: #""tag_name"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#) == nil)
}

// Muse (Meta) — the Homebrew cask's API listing, read for its version only. The
// head of the real 2026-09-25 `formulae.brew.sh/api/cask/muse.json`, with the keys
// that merely END in "version" (`bundle_version`, `bundle_short_version`,
// `pinned_version`) set to other numbers: the leading quote in the pattern is what
// keeps them out, and a cask that names its own bundle version must not win.
@Test func museReadsTheVersionOffTheCaskListingNotTheBundleKeys() throws {
    let r = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == "com.meta.endo" })
    guard case .responseBody = r.mode else { Issue.record("expected .responseBody"); return }
    #expect(r.url.absoluteString == "https://formulae.brew.sh/api/cask/muse.json")
    let body = #"{"token":"muse","full_token":"muse","old_tokens":[],"tap":"homebrew/cask","name":["Muse"],"homepage":"https://muse.ai/","url":"https://muse.ai/api/hatch/app-download/mac","url_specs":{},"version":"4.0","autobump":true,"installed":null,"installed_time":null,"bundle_version":"9.9","bundle_short_version":"9.8","pinned":false,"pinned_version":"9.7","sha256":"no_check"}"#
    #expect(VendorProbeRecipe.extractVersion(from: body, pattern: r.versionPattern) == "4.0")
    let bundleKeysFirst = #"{"bundle_version":"9.9","bundle_short_version":"9.8","version":"4.0"}"#
    #expect(VendorProbeRecipe.extractVersion(from: bundleKeysFirst, pattern: r.versionPattern) == "4.0")
    // Detection only: the cask's `url` answers `403 not_eligible` to anyone not
    // signed in to muse.ai, and every other link to the dmg is a signed fbcdn URL
    // that expires (`oe=`, about four and a half days out when measured). The
    // row's page is muse.ai, where a signed-in user downloads it.
    #expect(r.install == nil)
    #expect(r.downloadURL?.absoluteString == "https://muse.ai/")
}

/// Trim Enabler (DevMate): every item carries three `<sparkle:deltas>`
/// enclosures that repeat the main enclosure's `sparkle:shortVersionString`.
/// The version pattern used to be unanchored, so it matched four times inside
/// one `<item>`; `highestVersionEntry`'s one-match guard declined the slice and
/// a healthy feed warned `entryPatternNoMatch` (issue #1254). The fixture is
/// the header and the first two items of the live feed, read 2026-10-14.
@Test func trimEnablerReadsTheMainEnclosureOfEachItemWithoutTrippingTheGuard() async throws {
    let feed = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    	<channel>
    		<title>Trim Enabler</title>
    		<link></link>
    		<description></description>
    		<language>en</language>
    		<item>
    			<title>26</title>
    			<sparkle:minimumSystemVersion>10.9</sparkle:minimumSystemVersion>
    			<sparkle:releaseNotesLink>https://updates.devmate.com/releasenotes/26/org.cindori.TrimEnabler4.html</sparkle:releaseNotesLink>
    			<sparkle:releaseNotesLink xml:lang="en">https://updates.devmate.com/releasenotes/26/org.cindori.TrimEnabler4.html</sparkle:releaseNotesLink>
    			<pubDate>Sat, 02 Jan 2021 12:27:37 +0000</pubDate>
    			<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/26/1609590590/TrimEnabler-26.zip" length="63924802" type="application/octet-stream" sparkle:version="26" sparkle:shortVersionString="4.3.6"/>
    			<sparkle:deltas>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/26/1609590590/21.delta" sparkle:version="26" sparkle:shortVersionString="4.3.6" sparkle:deltaFrom="21" length="244256" type="application/octet-stream"/>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/26/1609590590/24.delta" sparkle:version="26" sparkle:shortVersionString="4.3.6" sparkle:deltaFrom="24" length="243660" type="application/octet-stream"/>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/26/1609590590/25.delta" sparkle:version="26" sparkle:shortVersionString="4.3.6" sparkle:deltaFrom="25" length="138424" type="application/octet-stream"/>
    			</sparkle:deltas>
    		</item>
    		<item>
    			<title>25</title>
    			<sparkle:minimumSystemVersion>10.9</sparkle:minimumSystemVersion>
    			<sparkle:releaseNotesLink>https://updates.devmate.com/releasenotes/25/org.cindori.TrimEnabler4.html</sparkle:releaseNotesLink>
    			<sparkle:releaseNotesLink xml:lang="en">https://updates.devmate.com/releasenotes/25/org.cindori.TrimEnabler4.html</sparkle:releaseNotesLink>
    			<pubDate>Wed, 11 Nov 2020 14:33:06 +0000</pubDate>
    			<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/25/1605105283/TrimEnabler-25.zip" length="64037173" type="application/octet-stream" sparkle:version="25" sparkle:shortVersionString="4.3.5"/>
    			<sparkle:deltas>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/25/1605105283/20.delta" sparkle:version="25" sparkle:shortVersionString="4.3.5" sparkle:deltaFrom="20" length="211288" type="application/octet-stream"/>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/25/1605105283/21.delta" sparkle:version="25" sparkle:shortVersionString="4.3.5" sparkle:deltaFrom="21" length="199240" type="application/octet-stream"/>
    				<enclosure url="https://dl.devmate.com/org.cindori.TrimEnabler4/25/1605105283/24.delta" sparkle:version="25" sparkle:shortVersionString="4.3.5" sparkle:deltaFrom="24" length="197001" type="application/octet-stream"/>
    			</sparkle:deltas>
    		</item>
    	</channel>
    </rss>
    """#
    let recipe = try #require(
        VendorProbeRegistry.recipes.first { $0.bundleID == "org.cindori.TrimEnabler4" })
    let server = try RecipeVerificationTests.StubServer(body: feed)
    defer { server.stop() }
    let outcome = await VendorProbeSource().probeDiagnostic(recipe.with(url: server.url))
    #expect(outcome.failure == nil)
    #expect(outcome.remote?.shortVersion == "4.3.6")
    #expect(outcome.remote?.publishedAt == Date(timeIntervalSince1970: 1_609_590_457),
            "pubDate binds to the newest <item>, not a delta or a sibling")
    #expect(outcome.remote?.downloadURL?.absoluteString
            == "https://dl.devmate.com/org.cindori.TrimEnabler4/26/1609590590/TrimEnabler-26.zip",
            "the one-click zip is the newest item's main enclosure")
    #expect(!outcome.warnings.contains(.entryPatternNoMatch),
            "a healthy DevMate feed with deltas must not degrade the recipe (#1254)")
}

@Test func i4ToolsUsesTheFullVersionFromTheAppleSiliconRedirect() throws {
    let recipe = try #require(cn_i4Tools_mac.set.probes.first)
    let arm = "https://d-updater.i4.cn/i4tools9/download/macos/arm64/i4Tools_v9.12.019_arm64.dmg"
    let mirror = "https://d-updater2.i4.cn/i4tools9/download/macos/arm64/i4Tools_v9.16.003_arm64.dmg"
    #expect(VendorProbeRecipe.extractVersion(from: mirror, pattern: recipe.versionPattern) == "9.16.003")
    for host in ["d-updater3.i4.cn", "d-updater2.i4.cn.invalid"] {
        let decoy = mirror.replacingOccurrences(of: "d-updater2.i4.cn", with: host)
        #expect(VendorProbeRecipe.extractVersion(from: decoy, pattern: recipe.versionPattern) == nil)
    }
    let intel = "https://d-updater.i4.cn/i4tools9/download/macos/x64/i4Tools_v9.12.019_x64.dmg"
    #expect(VendorProbeRecipe.extractVersion(from: arm, pattern: recipe.versionPattern) == "9.12.019")
    #expect(VendorProbeRecipe.extractVersion(from: intel, pattern: recipe.versionPattern) == nil)
    #expect(recipe.install == nil)
}
