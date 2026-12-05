import Foundation

enum com_omnigroup_OmniDiskSweeper {
    static let bundleID = "com.omnigroup.OmniDiskSweeper"
    private static let stableFeed = URL(string: "https://update.omnigroup.com/appcast/\(bundleID)")!
    private static let testFeed = stableFeed.appendingPathComponent("0").appendingPathComponent("test")
    private static let downloadPage = URL(string: "https://www.omnigroup.com/more")!
    private static let testPage = URL(string: "https://omnistaging.omnigroup.com/omnidisksweeper/")!
    private static let notesPage = "https://www.omnigroup.com/releasenotes/omnidisksweeper/"
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#

    static func isStableNotesVersion(_ version: String?) -> Bool {
        version?.range(of: #"\A\#(Self.version)\z"#, options: .regularExpression) != nil
    }

    // History: docs/app-audits/com-omnigroup-OmniDiskSweeper.md
    static let set = AppRecipeSet(
        family: "com-omnigroup-OmniDiskSweeper",
        probes: [probe(test: false), probe(test: true)],
        changelogs: [changelog(test: false), changelog(test: true)],
        channelProofs: [
            ChannelProofKey(bundleID, .preview):
                .recipeAnchor(#"(?i)\btest\b"#, in: ["url", "versionPattern", "install"]),
        ])

    static func channel(bundleTrack: String?, visibleTracks: Any?) -> ReleaseChannel {
        // OSU takes the first visible track, falling back to the bundle's track.
        guard bundleTrack == nil || bundleTrack == "" || bundleTrack == "test" else { return .undetermined }
        guard visibleTracks == nil || visibleTracks is [String] else { return .undetermined }
        switch (visibleTracks as? [String])?.first ?? bundleTrack ?? "" {
        case "": return .stable
        case "test": return .preview
        default: return .undetermined
        }
    }

    private static func probe(test: Bool) -> VendorProbeRecipe {
        let stableTrack = #"<omniappcast:updateTrack\s*/>|<omniappcast:updateTrack>\s*</omniappcast:updateTrack>"#
        let track = test ? stableTrack + #"|<omniappcast:updateTrack>\s*test\s*</omniappcast:updateTrack>"# : stableTrack
        let bundleBuild = #"<omniappcast:buildVersion>(\#(version))</omniappcast:buildVersion>"#
        let stableArchive = #"https://downloads\.omnigroup\.com/software/(?:macOS|MacOSX)/[0-9.]+/OmniDiskSweeper-\#(version)\.txz"#
        let testArchive = #"https://omnistaging\.omnigroup\.com/omnidisksweeper/releases/OmniDiskSweeper-v\#(version)-[0-9a-f]+-Test\.tbz2"#
        let archive = test ? "(?:" + stableArchive + "|" + testArchive + ")" : stableArchive
        let enclosure = #"<enclosure\b[^>]*\surl=""#
        let digestAttribute = #""[^>]*\somniappcast:sha(?:2-)?256=""#
        let digest = #"[0-9a-f]{64}"#
        // Omni lets public test subscribers receive a newer stable build too.
        // Pick by build and read the archive and its digest from the same entry.
        return VendorProbeRecipe(
            bundleID: bundleID,
            url: test ? testFeed : stableFeed,
            mode: .responseBody,
            versionPattern: bundleBuild + #"(?:(?!</item>)[\s\S])*?(?:\#(track))"#,
            downloadURL: test ? testPage : downloadPage,
            changelogURL: test ? testPage : nil,
            versionIsBuild: true,
            displayVersionPattern: test
                ? #"<title>OmniDiskSweeper (\#(version)(?: test)?)(?: v\#(version))?</title>"#
                : #"<omniappcast:marketingVersion>(\#(version))</omniappcast:marketingVersion>"#,
            publishedAtPattern: #"<pubDate>([^<]+)</pubDate>"#,
            minimumSystemVersionPattern: #"<omniappcast:minimumSystemVersion>v(\#(version))</omniappcast:minimumSystemVersion>"#,
            entryStartPattern: #"<item\b"#,
            install: VendorInstallSpec(
                urlSource: .bodyPattern(enclosure + "(" + archive + ")" + digestAttribute + digest + "\""),
                kind: .tarGz,
                checksumPattern: enclosure + archive + digestAttribute + "(" + digest + ")\"",
                checksumFormat: .sha256Hex),
            channel: test ? .preview : .stable)
    }

    private static func changelog(test: Bool) -> ChangelogRecipe {
        ChangelogRecipe(
            bundleID: bundleID,
            source: test ? testPage : URL(string: notesPage)!,
            entryPattern: #"<h3 class="key">OmniDiskSweeper (?<version>\#(version))</h3>(?<body>.*?)</article>"#,
            itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
            maxEntries: 1,
            indexLinkPattern: test
                ? #"href="(https://update\.omnigroup\.com/releasenotes/omnidisksweeper/OmniDiskSweeper-v[0-9.]+-[0-9a-f]+-Test/?)""#
                : nil,
            channel: test ? .preview : .stable,
            sourceTemplate: test ? nil : notesPage + "{version}")
    }
}
