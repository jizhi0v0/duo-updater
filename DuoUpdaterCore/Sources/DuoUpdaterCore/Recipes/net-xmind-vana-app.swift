import Foundation

enum net_xmind_vana_app {
    static let bundleID = "net.xmind.vana.app"
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    static let betaVersion = version + "-beta"
    private static let artifactSuffix = #"-[0-9]{12}\.dmg\z"#
    private static let releases = URL(string: "https://xmind.com/changelog")!

    // The DMG names the same minute as CFBundleVersion. Newer builds add a zero.
    static func archiveBuild(_ bundleBuild: String?) -> String? {
        guard let bundleBuild,
              bundleBuild.range(of: #"\A[0-9]{12}0?\z"#, options: .regularExpression) != nil
        else { return nil }
        return String(bundleBuild.prefix(12))
    }

    static let set = AppRecipeSet(
        family: "net-xmind-vana-app",
        probes: [
            // History: docs/app-audits/net-xmind-vana-app.md#历史与实测
            probe(url: URL(string: "https://xmind.app/zen/download/mac/")!,
                  channel: .stable, version: version, changelogURL: releases),
            probe(url: URL(string: "https://xmind.app/desktop-beta/download/mac/")!,
                  channel: .beta, version: betaVersion),
        ],
        changelogs: [
            // Mobile and Web use identical markup. Start at the Desktop list,
            // then continue only at the end of the previous card (ICU \G).
            ChangelogRecipe(
                bundleID: bundleID,
                source: releases,
                entryPattern: #"(?:<section\b[^>]*data-platform-column="desktop"[^>]*>\s*<h2>Desktop</h2>\s*<div[^>]*>\s*<ol class="changelog-entries">|(?!\A)\G)"#
                    + #"(?:(?!</?section\b).)*?<li class="changelog-entry"[^>]*>\s*<time\b[^>]*>(?<date>[^<]+)</time>\s*<h3>Xmind (?<version>\#(version))</h3>"#
                    + #"\s*<div class="collection-prose">(?<body>(?:(?!</?section\b|</div>|<li class="changelog-entry").)*?)</div>\s*</li>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                channel: .stable,
                excludedChannels: [.beta],
                headingPattern: #"<h3\b[^>]*>(?<heading>.*?)</h3>"#),
            // The native beta manifest publishes the current release's numbered
            // notes in a JSON string. Its version carries the same beta suffix
            // as the installed copy and the public beta installer.
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://www.xmind.app/xmind/update/beta-latest-mac.json")!,
                entryPattern: #"\A\s*\{\s*"version"\s*:\s*"(?<version>\#(betaVersion))"\s*,.*?"releaseNotes"\s*:\s*"(?<body>(?:[^"\\]|\\.)*)""#,
                itemPatterns: [#"(?:\A|\\n)\s*[0-9]+\.\s*(?<item>.*?)(?=\\n|\z)"#],
                mode: .json,
                maxEntries: 1,
                channel: .beta,
                excludedChannels: [.stable]),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .artifact("-beta" + artifactSuffix),
        ],
        oneClickGates: [
            // Xmind also distributes separately licensed enterprise packages.
            // The public stable and beta builds both declare this release type.
            OneClickGate(
                bundleID: bundleID,
                requirement: .asarEntry(
                    path: "package.json",
                    pattern: #"(?<=[,{])\s*"releaseType"\s*:\s*"vana_macosx"\s*[,}]"#),
                reason: "the installed copy does not declare Xmind's public macOS edition; update it from its own distribution"),
        ])

    private static func probe(
        url: URL, channel: ReleaseChannel, version: String, changelogURL: URL? = nil
    ) -> VendorProbeRecipe {
        // The download timestamp distinguishes repacks of the same marketing
        // version. Both values and the installer come from this one Location.
        let prefix = #"\Ahttps://dl3\.xmind\.app/Xmind-for-macOS-"#
        return VendorProbeRecipe(
            bundleID: bundleID,
            url: url,
            mode: .redirectFilename,
            versionPattern: prefix + #"\#(version)-([0-9]{12})\.dmg\z"#,
            downloadURL: url,
            changelogURL: changelogURL,
            versionIsBuild: true,
            buildNamespace: .vendor,
            displayVersionPattern: prefix + #"(\#(version))"# + artifactSuffix,
            install: VendorInstallSpec(urlSource: .bodyPattern(#"\A(.+)\z"#), kind: .dmg),
            followRedirects: false,
            channel: channel,
            installedVersionPattern: #"\A\#(version)\z"#)
    }
}
