import Testing
import Foundation
@testable import DuoUpdaterCore

// MARK: - Derived from the registry

/// Two claims in `VendorProbeRecipe`'s own documentation, pinned here so they
/// cannot quietly stop being true. Worth pinning rather than counting: a count in
/// a comment goes stale in silence, which is exactly how both of these went wrong
/// — one said "no registry recipe combines the two" while three did.
@Suite struct EntryStartPatternRegistryClaims {

    /// `highestVersionEntry` skips its straddle guard under `selectHighest`, and
    /// the doc names WHICH recipes depend on that being skipped. Both directions
    /// fail: a new recipe combining the two flags without being named, and a named
    /// one that stopped combining them — a stale exemption is a free pass for the
    /// next drift (the `mayLookAlike` lesson).
    @Test func onlyTheDocumentedRecipesCombineSelectHighestWithEntryStartPattern() {
        let documented: Set<String> = ["com.tencent.xinWeChat", "com.windscribe.client"]
        let combining = Set(
            VendorProbeRegistry.recipes
                .filter { $0.entryStartPattern != nil && $0.selectHighest }
                .map(\.bundleID))

        #expect(combining == documented, """
            the recipes combining `selectHighest` with `entryStartPattern` have changed. \
            `VendorProbeRecipe.highestVersionEntry`'s doc names them as the recipes relying \
            on the straddle guard being skipped — update it and this set together.
            """)
    }

    @Test func hostCompatibleModeRequiresACheckableMinimumInTheSameEntry() async throws {
        let body = #"""
            <entry version="4.0" minimum="unknown">
            <entry version="3.0">
            <entry minimum="12.0">
            """#
        let server = try RecipeVerificationTests.StubServer(body: body, contentType: "text/html")
        defer { server.stop() }
        let recipe = VendorProbeRecipe(
            bundleID: "test.bundle", url: server.url,
            mode: .hostCompatibleEntries(releasePageBase: URL(string: "https://example.invalid/releases/")!),
            versionPattern: #"version="([0-9.]+)""#,
            minimumSystemVersionPattern: #"minimum="([^"]+)""#,
            entryStartPattern: "<entry ")
        let result = await VendorProbeSource(hostOSVersion: "15.0").probeDiagnostic(recipe)
        #expect(result.remote == nil)
        #expect(result.failure?.kind == "versionPatternNoMatch")
    }

    /// The warning on `entryStartPattern`: slicing re-anchors `^`/`$` to entry
    /// boundaries, so a recipe pinning its `versionPattern` to the whole document
    /// must not adopt slicing without re-deriving that pattern first. Nothing
    /// enforced it — and the count of anchored recipes the comment used to carry
    /// enforced nothing either.
    @Test func noAnchoredVersionPatternHasAdoptedEntryStartPattern() {
        let anchored: (VendorProbeRecipe) -> Bool = {
            $0.versionPattern.hasPrefix("^") || $0.versionPattern.hasSuffix("$")
        }
        let both = VendorProbeRegistry.recipes.filter { $0.entryStartPattern != nil && anchored($0) }

        #expect(both.isEmpty, """
            \(both.map(\.recipeID)) anchor `versionPattern` with ^ or $ AND slice with \
            `entryStartPattern`. Those anchors now mean "start/end of one entry", not of the \
            document — re-derive the pattern against a single sliced entry before allowing this.
            """)
        // Non-vacuity: both halves have to exist in the registry or the check is
        // measuring an empty intersection of empty sets.
        #expect(VendorProbeRegistry.recipes.contains { $0.entryStartPattern != nil })
        #expect(VendorProbeRegistry.recipes.contains(where: anchored))
    }
}

/// `VendorProbeRecipe.Mode.redirectArchiveInfoPlist` takes the version from the
/// archive's bundle, so the knobs that shape a version read from a pattern have
/// nothing to act on there — and `makeRemoteVersion` lets the bundle pair win over
/// them silently. Held for every registry recipe rather than for the one using the
/// mode today.
@Suite struct ArchiveInfoPlistRegistryClaims {

    @Test func noArchiveInfoPlistRecipeAlsoShapesItsVersionFromAPattern() {
        let usesMode: (VendorProbeRecipe) -> Bool = {
            if case .redirectArchiveInfoPlist = $0.mode { return true }
            return false
        }
        let conflicting = VendorProbeRegistry.recipes.filter {
            usesMode($0)
                && ($0.versionIsBuild || $0.displayVersionPattern != nil || $0.buildLineage != nil)
        }
        #expect(conflicting.isEmpty, """
            \(conflicting.map(\.recipeID)) combine `.redirectArchiveInfoPlist` with \
            `versionIsBuild`, `displayVersionPattern` or `buildLineage`; the archive's own \
            Info.plist overrides all three.
            """)
        // Non-vacuity: the mode is in use, or this checks an empty set.
        #expect(VendorProbeRegistry.recipes.contains(where: usesMode))
    }
}

@Test func intelliJVersionPatternSurvivesAFourthSegment() {
    // JetBrains shipped "2026.2.0.1" against a pattern pinned to exactly three
    // segments, so it matched nothing and the row fell to "unknown" — a silent
    // failure, since a probe that resolves no version isn't an error anywhere.
    let recipe = VendorProbeRegistry.recipes.first { $0.bundleID == "com.jetbrains.intellij" }
    let pattern = try! #require(recipe?.versionPattern)
    func version(in body: String) -> String? {
        guard let m = body.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(body[m])
        return match.range(of: #"[0-9]{4}(\.[0-9]+)+"#, options: .regularExpression)
            .map { String(match[$0]) }
    }
    #expect(version(in: #"{"version":"2026.2.0.1","build":"262.8665.337"}"#) == "2026.2.0.1")
    #expect(version(in: #"{"version":"2026.1.4"}"#) == "2026.1.4")
    // `majorVersion` is 2-component and must never be what we pick up.
    #expect(version(in: #"{"majorVersion":"2026.2"}"#) == nil)
}

@Test func whatsAppPatternStripsTheDownloadFilenamesExtraLeadingSegment() {
    // The bundle reports 26.22.20; the file is WhatsApp-2.26.31.27.dmg. Capturing
    // the whole thing would compare "2.26.31.27" against "26.22.20", read the
    // installed copy as NEWER, and hide every update forever.
    let recipe = VendorProbeRegistry.recipes.first { $0.bundleID == "net.whatsapp.WhatsApp" }
    let pattern = try! #require(recipe?.versionPattern)
    let location = "https://scontent.xx.fbcdn.net/v/t39/1000_n.dmg/WhatsApp-2.26.31.27.dmg?_nc_cat=107"
    let range = try! #require(location.range(of: pattern, options: .regularExpression))
    let matched = String(location[range])
    let version = try! #require(matched.range(of: #"[0-9]+\.[0-9]+\.[0-9]+(?=\.dmg)"#, options: .regularExpression))
    #expect(String(matched[version]) == "26.31.27")
    #expect(VersionComparator.isNewer("26.31.27", than: "26.22.20"))
    // The unstripped form is what this guards against.
    #expect(!VersionComparator.isNewer("2.26.31.27", than: "26.22.20"))
}

@Test func uuRemotePatternReadsTheVersionedPackageName() {
    let recipe = VendorProbeRegistry.recipes.first { $0.bundleID == "com.netease.uuremote" }
    let pattern = try! #require(recipe?.versionPattern)
    let location = "https://a56.gdl.netease.com/uuyc_4.35.0.pkg?key1=abc&key2=def"
    let range = try! #require(location.range(of: pattern, options: .regularExpression))
    #expect(String(location[range]) == "uuyc_4.35.0.pkg")
    // Both are read from a Location header, never by following the redirect: the
    // target is the installer itself (259 MB / 69 MB).
    #expect(recipe?.followRedirects == false)
    // One-click: pkg, handed to macOS's installer for the user to confirm.
    #expect(recipe?.install?.kind == .pkg)
}

@Test func athasManifestRequiresTheSelectedTrackAndMatchingArm64Archive() throws {
    let stable = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == AthasChannel.bundleID && $0.channel == .stable
    })
    let beta = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == AthasChannel.bundleID && $0.channel == .beta
    })
    let betaBody = #"""
    {"version":"0.19.0-beta.4","notes":"Athas v0.19.0-beta.4: the native (GPUI) Athas.\n","pub_date":"2026-11-22T11:16:54.477Z","platforms":{"darwin-aarch64":{"signature":"trimmed","url":"https://github.com/athasdev/athas/releases/download/v0.19.0-beta.4/Athas_aarch64.app.tar.gz"}}}
    """#
    let stableBody = betaBody.replacingOccurrences(of: "0.19.0-beta.4", with: "0.17.0")
    #expect(stable.requestHeaders == ["X-Athas-Update-Channel": "stable"])
    #expect(beta.requestHeaders == ["X-Athas-Update-Channel": "beta"])
    #expect(VendorProbeRecipe.extractVersion(from: stableBody, pattern: stable.versionPattern) == "0.17.0")
    #expect(VendorProbeRecipe.extractVersion(from: betaBody, pattern: beta.versionPattern) == "0.19.0-beta.4")
    #expect(VendorProbeRecipe.extractVersion(from: betaBody, pattern: stable.versionPattern) == nil)
    #expect(VendorProbeRecipe.extractVersion(from: stableBody, pattern: beta.versionPattern) == "0.17.0")
    let otherVersion = betaBody.replacingOccurrences(of: "/v0.19.0-beta.4/", with: "/v0.19.0-beta.3/")
    #expect(VendorProbeRecipe.extractVersion(from: otherVersion, pattern: beta.versionPattern) == nil)
    let intelOnly = betaBody.replacingOccurrences(of: "aarch64", with: "x86_64")
    #expect(VendorProbeRecipe.extractVersion(from: intelOnly, pattern: beta.versionPattern) == nil)
}

@Test func athasReadsTheSettingsOfTheInstalledGeneration() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }

    func write(_ contents: String, for id: String) throws {
        let directory = home.appendingPathComponent("Library/Application Support/\(id)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: directory.appendingPathComponent("settings.json"))
    }
    func channel(_ version: String) -> ReleaseChannel {
        AthasChannel.resolve(bundleStrings: ["CFBundleShortVersionString": version], home: home).channel
    }

    #expect(channel("0.19.0-beta.4") == .stable)
    try write(#"{"updateChannel":"beta"}"#, for: "com.code.athas")
    #expect(channel("0.16.1") == .stable)
    #expect(channel("0.16.2") == .beta)
    #expect(channel("0.17.0") == .beta)
    #expect(channel("0.19.0-beta.4") == .beta)
    try write(#"{"updateChannel":"stable",}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)
    #expect(channel("0.18.0-beta.2") == .beta)
    try write(#"{"updateChannel":"beta",}"#, for: "dev.athas.app")
    #expect(channel("0.20.0") == .beta)
    try write("{}", for: "dev.athas.app")
    #expect(channel("0.20.0") == .stable)
    // A present native file with invalid JSONC keeps GPUI on Stable instead
    // of reusing the legacy profile's valid beta opt-in.
    try write(#"{updateChannel:"beta"}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)
    try write(#"{"updateChannel":'beta'}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)
    try write(#"{"updateChannel":"beta",/* stray second comma */,}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)
    try write(#"{"updateChannel":"beta","nested":[1,,]}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)
    try write(#"""
    {
        "url": "https://example.test/a//b/*c*/",
        "nested": {"updateChannel": "stable",},
        /* last setting wins */ "updateChannel": "stable",
        "update\u0043hannel": "beta", // preserve genuine GPUI opt-ins
    }
    """#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .beta)
    try write(#"{"updateChannel":"beta","updateChannel":"stable"}"#, for: "dev.athas.app")
    #expect(channel("0.19.0-beta.4") == .stable)

    let nativeSettings = home.appendingPathComponent("Library/Application Support/dev.athas.app/settings.json")
    let utf16 = try #require(#"{"updateChannel":"beta"}"#.data(using: .utf16LittleEndian))
    try utf16.write(to: nativeSettings)
    #expect(channel("0.19.0-beta.4") == .stable)

    try write(#"{"updateChannel":"beta",}"#, for: "com.code.athas")
    #expect(channel("0.18.0-beta.2") == .stable)
    try FileManager.default.removeItem(at: nativeSettings)
    #expect(channel("0.19.0-beta.4") == .beta)
}

// MARK: - Signal

/// Older real Signal file lists, with truncated hashes. Current full hashes
/// and the production resolver are covered by ElectronZIPMigrationTests.
private enum SignalFeedFixture {
    static let beta = """
        version: 8.23.0-beta.1
        files:
          - url: signal-desktop-beta-mac-x64-8.23.0-beta.1.zip
            sha512: +eoIsBwXULOiZGrNqFahggIyL9N/9ku+qr/1d6B5jmpUu+QZ1q9f
            size: 149001180
          - url: signal-desktop-beta-mac-arm64-8.23.0-beta.1.zip
            sha512: TX5BDJafhAthnojxnyraqXlhAuIz9+B84u0Eara4vH6R4+p0DkKc
            size: 144039668
          - url: signal-desktop-beta-mac-universal-8.23.0-beta.1.dmg
            sha512: nQpe7uU/zhXzXmrkTBaaijVw3VEzJ7V0RLB5IzBzhrDXYyRhNQRP
            size: 263191264
        path: signal-desktop-beta-mac-x64-8.23.0-beta.1.zip
        sha512: +eoIsBwXULOiZGrNqFahggIyL9N/9ku+qr/1d6B5jmpUu+QZ1q9f
        vendor:
          minOSVersion: 21.0.1
        releaseDate: '2026-08-05T23:09:31.413Z'
        """

    static let stable = """
        version: 8.22.0
        files:
          - url: signal-desktop-mac-x64-8.22.0.zip
            sha512: fX3AK4YIeoHrl30iB3hc4YsBaImssX8NGg0Zoma+DJDdeJL6Y9NV
            size: 148929566
          - url: signal-desktop-mac-arm64-8.22.0.zip
            sha512: 0yLqy1+k93lqmITMfxmTC8QlZlVaD+9vZT7pfyeH+IB18lMn4Xhw
            size: 143982985
          - url: signal-desktop-mac-universal-8.22.0.dmg
            sha512: tnwYvOYmHj0U5V/Xdta4qsfhDzSg+Fxffry731Dk7HVShbxoCt6C
            size: 263091467
        path: signal-desktop-mac-x64-8.22.0.zip
        sha512: fX3AK4YIeoHrl30iB3hc4YsBaImssX8NGg0Zoma+DJDdeJL6Y9NV
        vendor:
          minOSVersion: 21.0.1
        releaseDate: '2026-08-05T21:53:25.563Z'
        """
}

/// Mirrors `VendorProbeSource.resolveInstall`'s `.bodyPatternRelative` branch,
/// which is private: capture group 1 is a filename, resolved against `base`.
private func resolveRelativeInstallURL(
    _ recipe: VendorProbeRecipe, body: String
) -> URL? {
    guard case .bodyPatternRelative(let pattern, let base)? = recipe.install?.urlSource,
          let raw = VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
    else { return nil }
    return URL(string: raw, relativeTo: base)?.absoluteURL
}

private func signalRecipe(_ bundleID: String) -> VendorProbeRecipe {
    VendorProbeRegistry.recipes.first { $0.bundleID == bundleID }!
}

/// Signal names the beta dmg `signal-desktop-beta-mac-universal-…`, with a
/// `beta-` segment stable doesn't have. The beta spec reused stable's pattern, so
/// it matched nothing: the version still resolved, one-click just vanished into
/// detection-only with no error anywhere. Each channel's pattern is pinned to its
/// own spelling, and must NOT match the other channel's feed — a cross-match would
/// hand a beta install a stable build (or vice versa).
@Test func signalInstallPatternsAreChannelSpecific() {
    let stable = signalRecipe("org.whispersystems.signal-desktop")
    let beta = signalRecipe("org.whispersystems.signal-desktop-beta")
    #expect(beta.channel == .beta)

    #expect(
        resolveRelativeInstallURL(beta, body: SignalFeedFixture.beta)?.absoluteString
            == "https://updates.signal.org/desktop/signal-desktop-beta-mac-arm64-8.23.0-beta.1.zip")
    #expect(
        resolveRelativeInstallURL(stable, body: SignalFeedFixture.stable)?.absoluteString
            == "https://updates.signal.org/desktop/signal-desktop-mac-arm64-8.22.0.zip")

    // The regression itself: stable's pattern is blind to the beta filename.
    #expect(resolveRelativeInstallURL(stable, body: SignalFeedFixture.beta) == nil)
    // And the fix stays one-way — beta's pattern must not claim a stable build.
    #expect(resolveRelativeInstallURL(beta, body: SignalFeedFixture.stable) == nil)

    // Only the arm64 ZIP is installable; the x64 ZIP and DMG stay excluded.
    for (recipe, body) in [(stable, SignalFeedFixture.stable), (beta, SignalFeedFixture.beta)] {
        let url = resolveRelativeInstallURL(recipe, body: body)?.absoluteString ?? ""
        #expect(url.hasSuffix(".zip"))
        #expect(url.contains("-arm64-"))
    }
}

/// The ZIP hash, unlike Signal's post-stapling DMG hash, describes the served
/// bytes. Read the matching arm64 entry rather than the top-level x64 entry.
@Test func signalRecipesCarryTheArm64ZIPChecksum() throws {
    for (id, body, expected) in [
        ("org.whispersystems.signal-desktop", SignalFeedFixture.stable, "0yLqy1+k93lqmITMfxmTC8QlZlVaD+9vZT7pfyeH+IB18lMn4Xhw"),
        ("org.whispersystems.signal-desktop-beta", SignalFeedFixture.beta, "TX5BDJafhAthnojxnyraqXlhAuIz9+B84u0Eara4vH6R4+p0DkKc"),
    ] {
        let spec = try #require(signalRecipe(id).install)
        #expect(spec.kind == .zip)
        let pattern = try #require(spec.checksumPattern)
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pattern) == expected)
    }
}

@Test func whatsAppAndUURemoteInstallFromTheirLatestRedirect() {
    // The install must re-resolve the redirect at download time rather than pin the
    // version that was current when the recipe was written — these endpoints always
    // point at the newest package.
    for id in ["net.whatsapp.WhatsApp", "com.netease.uuremote"] {
        let recipe = try! #require(VendorProbeRegistry.recipes.first { $0.bundleID == id })
        let spec = try! #require(recipe.install)
        guard case .redirect(let url) = spec.urlSource else {
            Issue.record("\(id) should install from its redirect endpoint")
            continue
        }
        #expect(url == recipe.url)
    }
}

// Real strings from the two Warp endpoints, 2026-08-10: the stable redirect body
// and the three channel entries of `releases.warp.dev/channel_versions.json`. Kept
// as one document so a pattern that leaks across channels fails here.
private let warpEndpointFixture = #"""
<a href="https://releases.warp.dev/stable/v0.2026.08.05.09.03.stable_01/Warp.dmg">Found</a>.
{"beta":{"version":"v0.2024.12.18.08.02.beta_00"},
 "canary":{"version":"v0.2022.09.29.08.08.canary_00"},
 "dev":{"last_prominent_update":"v0.2025.03.05.08.02.dev_00","version":"v0.2026.08.07.08.31.dev_00"},
 "preview":{"soft_cutoff":"v0.2026.06.03.09.49.preview_04","version":"v0.2026.08.05.09.03.preview_01"},
 "stable":{"soft_cutoff":"v0.2026.06.24.09.19.stable_03","version":"v0.2026.08.05.09.03.stable_01"}}
"""#

@Test func warpPatternsKeepTheBuildCounterTheAppReports() {
    // Warp's feed hides the build counter behind the channel name
    // (`v0.2026.08.05.09.03.stable_01`) while the app reports it as a plain
    // trailing segment (`0.2026.08.05.09.03.01`). Truncating it made the remote
    // read as BEHIND every installed copy, and — worse than the warning that
    // exposed it — a rebuild of the same timestamp was invisible, because both
    // builds resolved to the identical string.
    //
    // Expectations come from real bundles on all three tracks. The versions below
    // are later builds than the ones in application-test/records/dev-warp-Warp-Stable.md
    // (added in 19296da7, untracked in 4ff9a902; `git show 19296da7:` that path), which
    // records the same trailing-counter shape. Dev's `_00` is not a special case:
    // that app reports a literal trailing `.00`.
    let expected: [ReleaseChannel: String] = [
        .stable: "0.2026.08.05.09.03.01",
        .preview: "0.2026.08.05.09.03.01",
        .dev: "0.2026.08.07.08.31.00",
    ]
    // Derived from the registry, so a fourth Warp channel can't quietly skip this.
    let warp = VendorProbeRegistry.recipes.filter { $0.bundleID.hasPrefix("dev.warp.Warp-") }
    #expect(Set(warp.map(\.channel)) == Set(expected.keys))

    for recipe in warp {
        let want = try! #require(expected[recipe.channel])
        let got = VendorProbeRecipe.extractVersion(
            from: warpEndpointFixture, pattern: recipe.versionPattern)
        #expect(got == want, "\(recipe.bundleID) read \(got ?? "nil")")
    }

    // The shape of the bug, spelled out: the truncated form loses to the install.
    #expect(VersionComparator.isNewer("0.2026.08.05.09.03.01", than: "0.2026.08.05.09.03"))
}

@Test func warpAbandonedTracksStayUnprobed() {
    // beta froze at 2024-12 and canary at 2022-09; both are still in the feed, so
    // a recipe for either would report a years-stale "latest" as current.
    let channels = Set(
        VendorProbeRegistry.recipes
            .filter { $0.bundleID.hasPrefix("dev.warp.Warp-") }
            .map(\.channel))
    #expect(!channels.contains(.beta))
    #expect(!channels.contains(.canary))
}

// MARK: - 2026-08-16 vendor batch
//
// Bodies below are verbatim excerpts of the real endpoints, captured the day
// each recipe was written, so a pattern edit that stops matching them fails
// here rather than silently resolving nothing in production.

private func batchRecipe(_ bundleID: String) -> VendorProbeRecipe? {
    VendorProbeRegistry.recipes.first { $0.bundleID == bundleID }
}

private func batchVersion(_ bundleID: String, in body: String) -> String? {
    guard let recipe = batchRecipe(bundleID) else {
        Issue.record("no recipe for \(bundleID)")
        return nil
    }
    return VendorProbeRecipe.extractVersion(from: body, pattern: recipe.versionPattern)
}

/// The three electron-builder feeds share one shape, so they share one pattern —
/// pin all three against their real `latest-mac.yml` headers.
@Test func electronBuilderFeedsYieldTheirVersionLine() {
    #expect(batchVersion("dev.commandline.waveterm", in: """
        version: 0.14.5
        files:
          - url: Wave-darwin-arm64-0.14.5.zip
        """) == "0.14.5")
    #expect(batchVersion("com.termius-dmg.mac", in: """
        version: 9.43.1
        files:
          - url: Termius.zip
        """) == "9.43.1")
    #expect(batchVersion("com.unity3d.unityhub", in: """
        version: 3.20.1
        files:
          - url: 3.20.1/UnityHubSetup-3.20.1-arm64.zip
        """) == "3.20.1")
}

/// Lens versions end in a literal `-latest`, and so does the shipped bundle's
/// own CFBundleShortVersionString. Trimming it here would make the probe read
/// older than the install on every check.
@Test func lensKeepsTheLatestSuffixItsBundleAlsoCarries() {
    let resolved = batchVersion("com.electron.kontena-lens", in: """
        version: 2026.6.260931-latest
        files:
          - url: Lens-2026.6.260931-latest-arm64.dmg
        """)
    #expect(resolved == "2026.6.260931-latest")
    // Same string on both sides → no update. The stripped form would not compare
    // equal, which is the failure this pins.
    #expect(!VersionComparator.isNewer(resolved ?? "", than: "2026.6.260931-latest"))
}

/// iStat Menus' product name ends in a digit (`istatmenus7`), and the download
/// filename repeats it — the pattern must take the version after that 7, not
/// the 7 itself.
@Test func iStatMenusPatternSkipsTheProductNumber() {
    let location = "https://cdn.istatmenus.app/files/istatmenus7/versions/iStatMenus7.30.zip"
    #expect(batchVersion("com.bjango.istatmenus", in: location) == "7.30")
}

/// A point release is published as `iStatMenus7.50.1.zip`, so the pattern has to
/// recognise a third component — it only recognises the file now; the version
/// offered comes from the archive's `Info.plist` (see the next test).
@Test func iStatMenusPatternRecognisesPointReleaseFilenames() throws {
    let prefix = "https://cdn.istatmenus.app/files/istatmenus7/versions/"
    #expect(batchVersion("com.bjango.istatmenus", in: prefix + "iStatMenus7.50.1.zip") == "7.50.1")
    #expect(batchVersion("com.bjango.istatmenus", in: prefix + "iStatMenus7.20.7.zip") == "7.20.7")
    let recipe = try #require(batchRecipe("com.bjango.istatmenus"))
    guard case .redirectArchiveInfoPlist(let entry, nil) = recipe.mode else {
        Issue.record("expected .redirectArchiveInfoPlist, got \(recipe.mode)")
        return
    }
    #expect(entry == "iStat Menus.app/Contents/Info.plist")
}

/// End to end from the pair the vendor's real archives carry
/// (`CFBundleShortVersionString` / `CFBundleVersion`: 7.30.1 → 7.30/2284,
/// 7.50 → 7.50/2355, 7.50.1 → 7.50/2356) through the probe's own remote to the
/// verdict and to the landing check an install is judged by.
///
/// Mutation: drop `bundle:` from `makeRemoteVersion` → the remote is the filename's
/// `7.50.1`, every copy reads one update behind (the reported phantom), and the
/// installed 7.50.1 never "reaches" it.
@Test func iStatMenusOffersTheArchivesOwnBuild() throws {
    let recipe = try #require(batchRecipe("com.bjango.istatmenus"))
    let remote = VendorProbeSource.makeRemoteVersion(
        recipe: recipe, version: "7.50.1", install: nil, plan: nil, resolvedDownload: nil,
        bundle: VersionSide(marketing: "7.50", build: "2356"))
    #expect(remote.marketingMatchesBundle)

    func copy(_ short: String, _ build: String) -> InstalledApp {
        let path = "/Applications/ZZFixture-iStat Menus.app"
        #expect(!FileManager.default.fileExists(atPath: path))
        return InstalledApp(
            name: "iStat Menus", bundleID: "com.bjango.istatmenus",
            shortVersion: short, buildVersion: build,
            path: URL(fileURLWithPath: path), isMASApp: false, sparkleFeedURL: nil)
    }

    // Already on the re-published build (installed by iStat Menus' own updater,
    // say): current, with nothing to press.
    #expect(UpdateChecker.evaluate(installed: copy("7.50", "2356"), remote: remote) == .upToDate)
    // On the build it replaces: offered.
    #expect(UpdateChecker.evaluate(installed: copy("7.50", "2355"), remote: remote)
        == .updateAvailable(latest: "7.50"))
    // An older release that was itself re-published: offered.
    #expect(UpdateChecker.evaluate(installed: copy("7.30", "2284"), remote: remote)
        == .updateAvailable(latest: "7.50"))
    // What the bundle reports once this archive is installed is what was offered.
    #expect(VersionComparator.hasReached(
        remote.versionSide, disk: VersionSide(marketing: "7.50", build: "2356")))
}

/// Inkscape reads its version from the `/release/` redirect, and installs from
/// the media host's plain version-named path. The download PAGE is a dead end —
/// it hands the dmg out through an HTML meta refresh to a per-release gallery id
/// (59498 for 1.4.4_arm64) that nothing can template — so the install URL must
/// keep pointing at `media.inkscape.org`, which needs only the version.
@Test func inkscapeInstallsFromTheMediaHostNotTheGalleryID() throws {
    #expect(batchVersion("org.inkscape.Inkscape", in: "/release/inkscape-1.4.4/") == "1.4.4")
    let spec = try #require(batchRecipe("org.inkscape.Inkscape")?.install)
    #expect(spec.kind == .dmg)
    guard case .versionTemplate(let template) = spec.urlSource else {
        Issue.record("expected a version template"); return
    }
    #expect(!template.contains("gallery"))
    #expect(template.replacingOccurrences(of: "{version}", with: "1.4.4")
        == "https://media.inkscape.org/dl/resources/file/Inkscape-1.4.4_arm64.dmg")
}

/// The five that DO install must keep an install spec and the artifact kind that
/// was actually verified — a silent drop to detection-only would look like
/// "nothing changed" in the UI.
@Test func vendorBatchInstallKindsMatchTheVerifiedArtifacts() {
    let expected: [String: VendorInstallerKind] = [
        "dev.commandline.waveterm": .zip,
        "com.electron.kontena-lens": .zip,
        "com.termius-dmg.mac": .zip,
        "com.unity3d.unityhub": .zip,
        "com.bjango.istatmenus": .zip,
    ]
    for (bundleID, kind) in expected {
        let spec = batchRecipe(bundleID)?.install
        #expect(spec != nil, "\(bundleID) lost its install spec")
        #expect(spec?.kind == kind, "\(bundleID) installer kind drifted")
    }
}

// MARK: - Unity Hub / Wave: the arm64 zip item's sha512

/// Verbatim `latest-mac.yml` bodies, fetched 2026-10-07. Each lists the arm64
/// zip the URL pattern reads first, then the x64 zip and both dmgs (Wave lists
/// each of those three times), then a top-level `path:`/`sha512:` pair.
private let unityHubFeedFixture = """
    version: 3.22.2
    files:
      - url: 3.22.2/UnityHubSetup-3.22.2-arm64.zip
        sha512: /O1VW7I/GSStQqz67vxzaxt3QdTlJNe7s9ClY0huuIkIb2T7ni/lU5mns6akW7AfS/xRO0ubeiGUEeaUuhITtA==
        size: 222152452
      - url: 3.22.2/UnityHubSetup-3.22.2-x64.zip
        sha512: dgCZBDSGMuabckW6tDbRrXEjdW1qtjNJwyizsfIRg1Y7FajNDvZFyEYBpklHhntX5mdRkXHYXz88vOuc0FAJjw==
        size: 232873779
      - url: 3.22.2/UnityHubSetup-3.22.2-arm64.dmg
        sha512: bqjGocldUIOLBhwyyckJnn1MWfTeOKflA3vlxYaNRKFIhzm0hSql4g3EqHySjR2NqJmxojmf1xQ0WzeEUgo8gA==
        size: 166530334
      - url: 3.22.2/UnityHubSetup-3.22.2-x64.dmg
        sha512: /ZaovarR0zuYmSbNjNpqNtNwGzzT7RyRm9XfNjWg748FLoSeXdZnS68YiFyyREPN0AvKpwaVQP9zbVlOlDQ4dg==
        size: 183357860
    path: 3.22.2/UnityHubSetup-3.22.2-arm64.zip
    sha512: /O1VW7I/GSStQqz67vxzaxt3QdTlJNe7s9ClY0huuIkIb2T7ni/lU5mns6akW7AfS/xRO0ubeiGUEeaUuhITtA==
    releaseDate: 2026-10-02T20:03:36.105Z
    minimumSystemVersion: 22.0.0
    signature: 2/HUZab39LWeFrBlJUwQUOTywSnCXNq+FJxCQoonsOWgZTIrt3VUQXoTN7Do7T/0UtTiGi0VAbqho3/HTichDQ==
    signatures:
      - keyId: ac7dcb6adc4d43df7b03d64c97e1356fec31412318bd5374531ffc24a2a98ff3
        signature: 2/HUZab39LWeFrBlJUwQUOTywSnCXNq+FJxCQoonsOWgZTIrt3VUQXoTN7Do7T/0UtTiGi0VAbqho3/HTichDQ==
    """

private let waveFeedFixture = """
    version: 0.14.5
    files:
      - url: Wave-darwin-arm64-0.14.5.zip
        sha512: mFzBsQz8dWk5ZqeM0X8ilgDg688HMgvPpNFUVshfuv605oZAVUeN+fhl6ecUxm6GYgS7zX5pDK7HuCA+aTgprg==
        size: 192631777
      - url: Wave-darwin-x64-0.14.5.zip
        sha512: zrwftx9kSbYQjVqVUv9uL3pspTYANrz8y1gjUs4ZQT7wDrT/GEz9pt2rGcRnIpOO78xfrILFIuEFDs4WJyK5QQ==
        size: 200713028
      - url: Wave-darwin-x64-0.14.5.zip
        sha512: zrwftx9kSbYQjVqVUv9uL3pspTYANrz8y1gjUs4ZQT7wDrT/GEz9pt2rGcRnIpOO78xfrILFIuEFDs4WJyK5QQ==
        size: 200713028
      - url: Wave-darwin-x64-0.14.5.zip
        sha512: zrwftx9kSbYQjVqVUv9uL3pspTYANrz8y1gjUs4ZQT7wDrT/GEz9pt2rGcRnIpOO78xfrILFIuEFDs4WJyK5QQ==
        size: 200713028
      - url: Wave-darwin-arm64-0.14.5.dmg
        sha512: OvnTd4Z7vk5s4RubnQLal0m+maloBlNySwF5l48JjZvme4UlxayyBLJrZWDvtv4639RgJ8XhgOjMcMKLK7HOQQ==
        size: 200257009
      - url: Wave-darwin-arm64-0.14.5.dmg
        sha512: OvnTd4Z7vk5s4RubnQLal0m+maloBlNySwF5l48JjZvme4UlxayyBLJrZWDvtv4639RgJ8XhgOjMcMKLK7HOQQ==
        size: 200257009
      - url: Wave-darwin-arm64-0.14.5.dmg
        sha512: OvnTd4Z7vk5s4RubnQLal0m+maloBlNySwF5l48JjZvme4UlxayyBLJrZWDvtv4639RgJ8XhgOjMcMKLK7HOQQ==
        size: 200257009
      - url: Wave-darwin-x64-0.14.5.dmg
        sha512: mlmEu5c8855ydIJ4OHgIMCWs/2gG4nru8qyPsT9KXU2C+1kdgwrm2PSrS9D0VTHebVnZm6t1XW9MjE399eWu2Q==
        size: 208388868
      - url: Wave-darwin-x64-0.14.5.dmg
        sha512: mlmEu5c8855ydIJ4OHgIMCWs/2gG4nru8qyPsT9KXU2C+1kdgwrm2PSrS9D0VTHebVnZm6t1XW9MjE399eWu2Q==
        size: 208388868
      - url: Wave-darwin-x64-0.14.5.dmg
        sha512: mlmEu5c8855ydIJ4OHgIMCWs/2gG4nru8qyPsT9KXU2C+1kdgwrm2PSrS9D0VTHebVnZm6t1XW9MjE399eWu2Q==
        size: 208388868
    path: Wave-darwin-arm64-0.14.5.zip
    sha512: mFzBsQz8dWk5ZqeM0X8ilgDg688HMgvPpNFUVshfuv605oZAVUeN+fhl6ecUxm6GYgS7zX5pDK7HuCA+aTgprg==
    releaseDate: '2026-04-16T15:53:06.246Z'
    """

private let unityArm64ZipSHA512 =
    "/O1VW7I/GSStQqz67vxzaxt3QdTlJNe7s9ClY0huuIkIb2T7ni/lU5mns6akW7AfS/xRO0ubeiGUEeaUuhITtA=="
private let waveArm64ZipSHA512 =
    "mFzBsQz8dWk5ZqeM0X8ilgDg688HMgvPpNFUVshfuv605oZAVUeN+fhl6ecUxm6GYgS7zX5pDK7HuCA+aTgprg=="

@Suite struct ElectronFeedArm64ZipChecksumTests {

    /// (bundle id, live body, the arm64 zip item's `url:` line, its digest).
    private static let cases: [(String, String, String, String)] = [
        ("com.unity3d.unityhub", unityHubFeedFixture,
         "url: 3.22.2/UnityHubSetup-3.22.2-arm64.zip", unityArm64ZipSHA512),
        ("dev.commandline.waveterm", waveFeedFixture,
         "url: Wave-darwin-arm64-0.14.5.zip", waveArm64ZipSHA512),
    ]

    private static func checksum(_ bundleID: String, in body: String) throws -> String? {
        let spec = try #require(batchRecipe(bundleID)?.install)
        let pattern = try #require(spec.checksumPattern, "\(bundleID) has no checksumPattern")
        return VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
    }

    /// The digest is the arm64 zip item's — the file the URL pattern reads — in
    /// the base64 SHA-512 format the feed publishes, not the x64 zip's or a dmg's.
    @Test func theChecksumIsTheArm64ZipItemsSHA512() throws {
        for (bundleID, body, _, digest) in Self.cases {
            #expect(batchRecipe(bundleID)?.install?.checksumFormat == .sha512Base64)
            #expect(try Self.checksum(bundleID, in: body) == digest, "\(bundleID)")
        }
    }

    /// Key order inside the item does not matter: `sha512` ahead of `url`, with
    /// another key between, still pairs with that item.
    @Test func theChecksumDoesNotDependOnKeyOrder() throws {
        for (bundleID, body, urlLine, digest) in Self.cases {
            let reordered = body.replacingOccurrences(
                of: "  - \(urlLine)\n    sha512: \(digest)\n",
                with: "  - sha512: \(digest)\n    blockMapSize: 1\n    \(urlLine)\n")
            #expect(reordered != body, "\(bundleID) fixture did not change")
            #expect(try Self.checksum(bundleID, in: reordered) == digest, "\(bundleID)")
        }
    }

    /// The first arm64 zip item is the one the URL reads. If it carries no
    /// `sha512`, nothing is read — not the next item's (x64 zip), not a later
    /// repeat of the same name (Wave's feed repeats items), nor the top-level one.
    @Test func aDigestlessArm64ZipItemReadsNothing() throws {
        let other = String(repeating: "A", count: 86) + "=="
        for (bundleID, body, urlLine, digest) in Self.cases {
            let digestless = body
                .replacingOccurrences(
                    of: "  - \(urlLine)\n    sha512: \(digest)\n", with: "  - \(urlLine)\n")
                .replacingOccurrences(
                    of: "\npath: ", with: "\n  - \(urlLine)\n    sha512: \(other)\n    size: 1\npath: ")
            #expect(digestless.contains("  - \(urlLine)\n    size:"), "\(bundleID) fixture did not change")
            #expect(digestless.contains("sha512: \(other)"), "\(bundleID) repeat not added")
            #expect(digestless.contains("\nsha512: \(digest)"), "the top-level digest stays")
            #expect(try Self.checksum(bundleID, in: digestless) == nil, "\(bundleID)")
        }
    }
}

// MARK: - 2026-08-29 TimeMachineEditor

/// Verbatim excerpt of `https://tclementdev.com/timemachineeditor/`, fetched
/// 2026-08-29. There's only ever one channel for this app (no beta/nightly), so
/// "derived from the registry" here means "look the recipe up by bundle id" —
/// the same helper the rest of this file uses — rather than hardcoding the
/// pattern a second time in the test.
private let timeMachineEditorHomepageFixture = #"""
<h2>Download</h2>

<p><a href="https://tclementdev.com/timemachineeditor/TimeMachineEditor.pkg">TimeMachineEditor 5.2.2</a> (2023, February 16) - macOS 10.13 or newer</p>

<p>If you are a Homebrew user: <code>brew install --cask timemachineeditor</code></p>
"""#

/// The Homebrew cask for this bundle is `auto_updates: true`
/// (`HomebrewCaskSource` skips it), so this vendor probe is the only source
/// able to answer for `com.tclementdev.timemachineeditor.application` at all —
/// pin the version pattern against the real homepage markup.
@Test func timeMachineEditorReadsTheVersionFromTheDownloadLinkText() {
    #expect(
        batchVersion(
            "com.tclementdev.timemachineeditor.application",
            in: timeMachineEditorHomepageFixture) == "5.2.2")
}

/// The nearby "macOS 10.13" floor sits right after the link, in the same
/// sentence — the pattern must stop at `</a>` and not wander onto it.
@Test func timeMachineEditorPatternDoesNotDriftOntoTheOSFloor() {
    let recipe = try! #require(batchRecipe("com.tclementdev.timemachineeditor.application"))
    #expect(
        VendorProbeRecipe.extractVersion(
            from: #"(2023, February 16) - macOS 10.13 or newer"#,
            pattern: recipe.versionPattern) == nil)
}

/// The pkg installs a `/Library/LaunchDaemons` scheduler daemon alongside the
/// `.app` (confirmed by expanding the real pkg 2026-08-29), so a bundle-only
/// unpack (`.dmg`/`.zip`) would leave a stale daemon next to the updated app.
/// The install must go through the system installer, and the URL is a static

// MARK: - 2026-08-30 AnythingLLM

/// Verbatim body of `https://cdn.anythingllm.com/latest/version.txt`, fetched
/// 2026-08-30 — a one-line plain-text version body. This is the endpoint
/// Homebrew's own `anythingllm` cask names in its `livecheck` block.
private let anythingLLMVersionTxtFixture = "1.16.1"

/// The cask is not `auto_updates`, but `HomebrewCaskSource` never got a row for
/// this bundle id either way — this probe is the only source able to answer for
/// `com.anythingllm` at all. Pin the pattern against the real body.
@Test func anythingLLMReadsTheVersionFromThePlainTextBody() {
    #expect(batchVersion("com.anythingllm", in: anythingLLMVersionTxtFixture) == "1.16.1")
    #expect(batchVersion("com.anythingllm", in: anythingLLMVersionTxtFixture + "\n") == "1.16.1")
}

/// A body that grows a second line (e.g. the vendor starts appending a changelog
/// line) must read as "unknown", not as the first line's version — the `$`
/// anchor exists to keep this a one-line document.
@Test func anythingLLMPatternRejectsAMultiLineBody() {
    #expect(batchVersion("com.anythingllm", in: "1.16.1\n1.15.0") == nil)
}

/// The download is an UNVERSIONED moving `/latest/` pointer (no versioned path
/// exists on the CDN; 404), the same pairing the cask itself ships — the spec
/// must stay `.fixed` on the arm64 Silicon dmg and `kind: .dmg` (self-contained
/// bundle, no daemons — a drift to `.pkg` or to the Intel dmg would be wrong).
@Test func anythingLLMInstallIsADmgOverTheFixedSiliconURL() {
    let recipe = try! #require(batchRecipe("com.anythingllm"))
    let install = try! #require(recipe.install)
    guard case .fixed(let url) = install.urlSource else {
        Issue.record("expected a fixed install URL")
        return
    }
    #expect(url.absoluteString == "https://cdn.anythingllm.com/latest/AnythingLLMDesktop-Silicon.dmg")
    #expect(install.kind == .dmg)
}

/// filename that always serves the current release (no pattern to resolve).
@Test func timeMachineEditorInstallsViaThePkgFromAFixedURL() throws {
    let spec = try #require(
        batchRecipe("com.tclementdev.timemachineeditor.application")?.install)
    #expect(spec.kind == .pkg)
    guard case .fixed(let url) = spec.urlSource else {
        Issue.record("expected a fixed installer URL"); return
    }
    #expect(url.absoluteString == "https://tclementdev.com/timemachineeditor/TimeMachineEditor.pkg")
}

// MARK: - 2026-08-30 ChatGPT Classic

/// Verbatim body of
/// `https://persistent.oaistatic.com/sidekick/public/sparkle_public_appcast.xml`,
/// fetched 2026-08-30 (description elided; the version fields and enclosure are
/// verbatim).
private let chatGPTClassicAppcastFixture = #"""
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>ChatGPT Classic</title>
        <item>
            <title>1.2026.184</title>
            <pubDate>Wed, 15 Jul 2026 13:50:00 +0000</pubDate>
            <sparkle:version>1784145287</sparkle:version>
            <sparkle:shortVersionString>1.2026.184</sparkle:shortVersionString>
            <sparkle:minimumAutoupdateVersion>1784145287</sparkle:minimumAutoupdateVersion>
            <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
            <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
            <enclosure url="https://persistent.oaistatic.com/sidekick/public/ChatGPT_Classic.pkg" length="78412259" type="application/octet-stream" sparkle:installationType="package" sparkle:edSignature="fRwKbzOkVRrTkvIJd12bw8Lx2SGXX9JJKeId9rcrimBd3KoUZ6VoL5far+MpMffVMNtjoacSuQMHzS3xg44FAg=="/>
        </item>
    </channel>
</rss>
"""#

/// The bundle has no SUFeedURL (verified against the mounted dmg), so this
/// probe is the only source able to answer for `com.openai.chat` — the appcast
/// Homebrew's own `chatgpt-classic` livecheck reads. The version must come
/// from the item's shortVersionString (marketing field), not the build.
@Test func chatGPTClassicReadsTheVersionFromTheAppcast() {
    #expect(batchVersion("com.openai.chat", in: chatGPTClassicAppcastFixture) == "1.2026.184")
}

/// Detection-only on purpose, and this pins the reason so a later reader does
/// not "fix" it by adding an install spec.
///
/// The vendor pkg declares no destinations at all — `PackageInfo` has an empty
/// `<bundle-version/>` and no `<bundle path=…>`, and the Bom's only `.app`-bearing
/// entry is `ChatGPT Classic.app.zip`, whose components never end in `.app`. Both
/// readers `PackageInstaller.verifyOpenable` consults therefore return the empty
/// set, and that gate is fail-closed: an install would download 78 MB and throw
/// `packageDestinationsUnreadable` every single time. (Real metadata, 2026-09-03.)
@Test func chatGPTClassicStaysDetectionOnlyBecauseThePkgDeclaresNoDestination() throws {
    let recipe = try #require(batchRecipe("com.openai.chat"))
    #expect(recipe.install == nil)

    let packageInfo = """
    <?xml version="1.0" encoding="utf-8"?>
    <pkg-info overwrite-permissions="true" relocatable="false" \
    identifier="com.openai.chat.classic-update" postinstall-action="none" \
    version="1784145287" format-version="2" install-location="/" auth="root">
        <payload numberOfFiles="6" installKBytes="76981"/>
        <bundle-version/>
        <upgrade-bundle/>
    </pkg-info>
    """
    let bom = """
    .
    ./Library
    ./Library/Application Support
    ./Library/Application Support/OpenAI
    ./Library/Application Support/OpenAI/ChatGPT Classic Update
    ./Library/Application Support/OpenAI/ChatGPT Classic Update/ChatGPT Classic.app.zip
    """
    let location = PackageInstaller.installLocation(inPackageInfo: packageInfo)
    let declared = PackageInstaller.destinations(inPackageInfo: packageInfo)
        .union(PackageInstaller.destinations(inBomListing: bom, installLocation: location))
    #expect(declared.isEmpty)
}

// MARK: - 2026-08-30 Microsoft 365 Copilot

/// The fwlink 302s to a versioned pkg on the Office CDN; the filename carries
/// the BUILD (`1.2608.0301` == the expanded app's CFBundleVersion verbatim,
/// while its short is `1.2608`) — so versionIsBuild routes the comparison and
/// no segment surgery is needed (unlike OneDrive's path-component pattern).
@Test func m365CopilotReadsTheBuildFromTheRedirectedPkgFilename() throws {
    let recipe = try #require(batchRecipe("com.microsoft.m365copilot"))
    #expect(recipe.followRedirects == false)
    #expect(recipe.versionIsBuild)
    let url = "https://res.cdn.office.net/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Microsoft_365_Copilot_universal_1.2608.0301_Installer.pkg"
    #expect(
        VendorProbeRecipe.extractVersion(from: url, pattern: recipe.versionPattern)
            == "1.2608.0301")
}

/// The pkg installs Microsoft AutoUpdate as a sibling (verified by expanding
/// the real pkg 2026-08-30), so the install must go through the system
/// installer via the canonical fwlink — a bundle-only unpack would leave the
/// app next to a stale MAU.
@Test func m365CopilotInstallsViaTheFwlinkPkg() throws {
    let recipe = try #require(batchRecipe("com.microsoft.m365copilot"))
    let install = try #require(recipe.install)
    #expect(install.kind == .pkg)
    guard case .redirect(let url) = install.urlSource else {
        Issue.record("expected a redirect install URL"); return
    }
    #expect(url.absoluteString == "https://go.microsoft.com/fwlink/?linkid=2325438")
}

/// The fwlink is a two-hop chain (fwlink → aka.ms → CDN); probing the fwlink
/// with redirects disabled would read the bare aka.ms alias as the "version".
/// The probe must therefore point at the aka.ms alias directly, whose single
/// Location header is the versioned CDN pkg URL.
@Test func m365CopilotProbesTheSingleHopAkaMsAlias() throws {
    let recipe = try #require(batchRecipe("com.microsoft.m365copilot"))
    #expect(recipe.url.absoluteString == "https://aka.ms/M365CopilotForMac")
    #expect(recipe.followRedirects == false)
}

// MARK: - 2026-08-30 Chatbox

/// Verbatim body of `https://download.chatboxai.app/releases/latest-mac.yml`,
/// fetched 2026-08-30 — electron-builder feed, version on the first line.
/// Includes both architectures and containers to pin the ZIP/hash pairing.
private let chatboxMacYmlFixture = """
version: 1.22.6
files:
  - url: Chatbox-1.22.6-arm64-mac.zip
    sha512: K0ltIPtoUqXkAxw1r4CMO/dsT9oihH0KTUO32n0gLkjSVxhjRu+0FIHtnRVK0E0Ph2PJde7lxAG30QfEz/JrBA==
    size: 145831546
  - url: Chatbox-1.22.6-mac.zip
    sha512: R0lvQCu5AlHUUE9PwlP+kaaU2CJ9HQlHp477eck6pJyFE4/Lyf02jRumVxjBSvnbnITSAtr31kgTVg8hOQfjIQ==
    size: 153028792
  - url: Chatbox-1.22.6-arm64.dmg
    sha512: wUKJID49530D5hi9bMH9sLx8H/rj39wsZC9+lIo1H5790bKS/rptqfmSTKmybBCiBYJfBruQl1b0V2+uCun1KQ==
    size: 151499252
  - url: Chatbox-1.22.6.dmg
    sha512: dbqzsXqbfq/ItPwjCgkywHsMzhN0ibUOzxaMXp+zFxvTlVYryrQ1auDpMLC+AUMqSG48jFhF4ySIfZEPCvlpow==
    size: 158726093
path: Chatbox-1.22.6-arm64-mac.zip
sha512: K0ltIPtoUqXkAxw1r4CMO/dsT9oihH0KTUO32n0gLkjSVxhjRu+0FIHtnRVK0E0Ph2PJde7lxAG30QfEz/JrBA==
releaseDate: '2026-08-23T07:44:52.995Z'
"""

/// The cask is `auto_updates` (HomebrewCaskSource skips it) and the bundle has
/// no SUFeedURL — this probe is the only source able to answer for
/// `xyz.chatboxapp.app` at all. The version line sits on top of the feed.
@Test func chatboxReadsTheVersionFromTheElectronBuilderFeed() {
    #expect(batchVersion("xyz.chatboxapp.app", in: chatboxMacYmlFixture) == "1.22.6")
}

/// Resolve the arm64 ZIP and its checksum together, excluding the DMG and x64
/// entries from the same feed.
@Test func chatboxInstallPinsTheArm64ZIPWithItsChecksum() throws {
    let recipe = try #require(batchRecipe("xyz.chatboxapp.app"))
    let install = try #require(recipe.install)
    guard case .bodyPatternRelative(let pattern, let base) = install.urlSource else {
        Issue.record("expected a relative body-pattern install URL"); return
    }
    #expect(base.absoluteString == "https://download.chatboxai.app/releases/")
    let url = try #require(
        chatboxMacYmlFixture.range(of: pattern, options: .regularExpression)
            .map { String(chatboxMacYmlFixture[$0]) })
    #expect(url == "Chatbox-1.22.6-arm64-mac.zip")
    #expect(install.kind == .zip)
    let checksum = try #require(install.checksumPattern)
    let regex = try NSRegularExpression(pattern: checksum)
    let match = try #require(
        regex.firstMatch(
            in: chatboxMacYmlFixture, options: [],
            range: NSRange(chatboxMacYmlFixture.startIndex..., in: chatboxMacYmlFixture)))
    let group = try #require(Range(match.range(at: 1), in: chatboxMacYmlFixture))
    #expect(
        String(chatboxMacYmlFixture[group])
            == "K0ltIPtoUqXkAxw1r4CMO/dsT9oihH0KTUO32n0gLkjSVxhjRu+0FIHtnRVK0E0Ph2PJde7lxAG30QfEz/JrBA==")
}

// MARK: - Memoh

/// `desktopresource.memoh.ai/latest-mac.yml` as served 2026-09-16, verbatim.
/// arm64 is listed first here, so a bare first-match `sha512:` would also land
/// on the right digest — which is why the reordered case below exists.
private let memohMacYmlFixture = """
    version: "2026.9.16-1"
    files:
      - url: "Memoh-2026.9.16-1-mac-arm64.zip"
        sha512: "2nQGysc9RuYK2F6ZxeO1Cym5MXTqLau7xQN3QfGsudnRI/elyZpP5JjlNVMjbyKfcT4O60yowzUDuvGusgzkTQ=="
        size: 133932953
      - url: "Memoh-2026.9.16-1-mac-x64.zip"
        sha512: "0PWBao+XF6wd/PE0NABjXiXDAgy/LJdaNaVhBe+JUMLbXWC8RHnuGVLDAgdIjzwKbs4JZfyR/MuloQpdDBxTuw=="
        size: 138852100
    path: "Memoh-2026.9.16-1-mac-x64.zip"
    sha512: "0PWBao+XF6wd/PE0NABjXiXDAgy/LJdaNaVhBe+JUMLbXWC8RHnuGVLDAgdIjzwKbs4JZfyR/MuloQpdDBxTuw=="
    releaseDate: "2026-09-16T09:15:57.934Z"
    """

/// The installed bundle's CFBundleShortVersionString is `2026.9.16-1`, suffix
/// included, so the probe must keep the per-day counter — stripping it would
/// read one build behind the installed copy forever.
@Test func memohKeepsThePerDayBuildCounterItsBundleAlsoCarries() {
    #expect(batchVersion("ai.memoh.desktop", in: memohMacYmlFixture) == "2026.9.16-1")
    #expect(VersionComparator.isNewer("2026.9.16-2", than: "2026.9.16-1"))
    #expect(VersionComparator.isNewer("2026.9.17-1", than: "2026.9.16-3"))
}

/// A non-numeric suffix is not a build counter: the probe misses (unknown)
/// rather than reading a prerelease as the stable track.
@Test func memohPatternRejectsANonNumericSuffix() {
    #expect(batchVersion("ai.memoh.desktop", in: """
        version: "2026.9.16-beta.1"
        """) == nil)
}

@Test func memohInstallPinsTheArm64ZipAndItsOwnChecksum() throws {
    let recipe = try #require(batchRecipe("ai.memoh.desktop"))
    let install = try #require(recipe.install)
    #expect(install.kind == .zip)
    #expect(
        resolveRelativeInstallURL(recipe, body: memohMacYmlFixture)?.absoluteString
            == "https://desktopresource.memoh.ai/Memoh-2026.9.16-1-mac-arm64.zip")
    let checksum = try #require(install.checksumPattern)
    #expect(
        VendorProbeRecipe.extractVersion(from: memohMacYmlFixture, pattern: checksum)
            == "2nQGysc9RuYK2F6ZxeO1Cym5MXTqLau7xQN3QfGsudnRI/elyZpP5JjlNVMjbyKfcT4O60yowzUDuvGusgzkTQ==")
}

/// Same feed with the two entries swapped. Nothing but the checksum pattern's
/// anchor on the arm64 `url:` line keeps the x64 digest (listed first now, and
/// the one `path:` names) off the arm64 download.
@Test func memohChecksumStaysOnTheArm64EntryWhenTheFeedIsReordered() throws {
    let reordered = """
        version: "2026.9.16-1"
        files:
          - url: "Memoh-2026.9.16-1-mac-x64.zip"
            sha512: "0PWBao+XF6wd/PE0NABjXiXDAgy/LJdaNaVhBe+JUMLbXWC8RHnuGVLDAgdIjzwKbs4JZfyR/MuloQpdDBxTuw=="
            size: 138852100
          - url: "Memoh-2026.9.16-1-mac-arm64.zip"
            sha512: "2nQGysc9RuYK2F6ZxeO1Cym5MXTqLau7xQN3QfGsudnRI/elyZpP5JjlNVMjbyKfcT4O60yowzUDuvGusgzkTQ=="
            size: 133932953
        path: "Memoh-2026.9.16-1-mac-x64.zip"
        """
    let recipe = try #require(batchRecipe("ai.memoh.desktop"))
    let checksum = try #require(recipe.install?.checksumPattern)
    #expect(
        VendorProbeRecipe.extractVersion(from: reordered, pattern: checksum)
            == "2nQGysc9RuYK2F6ZxeO1Cym5MXTqLau7xQN3QfGsudnRI/elyZpP5JjlNVMjbyKfcT4O60yowzUDuvGusgzkTQ==")
    #expect(
        resolveRelativeInstallURL(recipe, body: reordered)?.lastPathComponent
            == "Memoh-2026.9.16-1-mac-arm64.zip")
}
