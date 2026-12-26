import Foundation

enum dev_kdrag0n_MacVirt {
    static let bundleID = "dev.kdrag0n.MacVirt"

    static let set = AppRecipeSet(
        family: "dev-kdrag0n-MacVirt",
        probes: [
        // History: docs/app-audits/dev-kdrag0n-MacVirt.md#历史与实测
        // OrbStack — one Sparkle appcast (`appcast.new.xml`; the old `appcast.xml`
        // froze at an older release, History has which) carrying every channel as
        // <sparkle:channel> elements.
        // OrbStack has no Info.plist SUFeedURL, so it reaches us here, not via
        // SparkleAppcastSource; `AppScanner` reads `updates_optinChannel` to set
        // the install's channel (see `OrbStackChannel`) and we pick the matching
        // recipe per `channel`. Each anchors its regex to its own channel tag, so
        // a user is only ever offered their channel's build. Install stays on the
        // codesign path (Team HUAQ24HBR6) — OrbStack ships no SUPublicEDKey.
        orbStackRecipe(.stable, tag: "stable"),
        orbStackRecipe(.beta, tag: "beta"),
        orbStackRecipe(.canary, tag: "canary"),
        ],
        changelogs: [
        // OrbStack — VitePress docs at docs.orbstack.dev/release-notes. The page
        // is server-side rendered with the full changelog inline. Each version is
        // an <h2 id="v{major}-{minor}-{patch}-{month}-{day}"> whose visible text
        // is "v{version} ({month} {day})", followed immediately by a <ul>. The id
        // slug uses month names (e.g. "v2-1-3-may-10") so [\w-]+ is needed.
        ChangelogRecipe(
            bundleID: bundleID,
            source: URL(string: "https://docs.orbstack.dev/release-notes")!,
            entryPattern:
                #"<h2[^>]+id="v[\w-]+"[^>]*>v(?<version>[\d.]+)\s*\((?<date>[^)]+)\).*?</a></h2>\s*"#
                + #"<ul>(?<body>.*?)</ul>"#,
            itemPatterns: [#"<li>(?<item>.*?)</li>"#]),
        ],
        channelProofs: [
        // OrbStack publishes one appcast with a `<sparkle:channel>` tag per item and
        // promotes the same dmg across channels (History has a dated case where
        // all three carried the same build). The channel tag the patterns are
        // anchored to is the proof.
        // All three patterns must check the channel in the item that supplies
        // the DMG. Checking only the version could install a sibling build.
        ChannelProofKey(bundleID, .beta):
            .recipeAnchor(#"<sparkle:channel>beta"#, in: ["versionPattern", "displayVersionPattern", "install"]),
        ChannelProofKey(bundleID, .canary):
            .recipeAnchor(#"<sparkle:channel>canary"#, in: ["versionPattern", "displayVersionPattern", "install"]),
        ])

    /// The newest items can put the channel after the enclosure, older ones
    /// before it. Check the channel from the start of each item, then read
    /// the marketing version, CFBundleVersion and URL from its first full
    /// DMG. OrbStack can publish multiple builds of one marketing version.
    private static func orbStackRecipe(_ channel: ReleaseChannel, tag: String) -> VendorProbeRecipe {
        let withinItem = #"(?:(?!</?item\b).)*?"#
        let enclosure = #"(?s)<item\b[^>]*>(?=\#(withinItem)<sparkle:channel>\#(tag)</sparkle:channel>)"#
            + #"\#(withinItem)<enclosure url=""#
        let prefix = #"https://cdn-updates\.orbstack\.dev/arm64/OrbStack_v"#
        let version = #"[0-9]+(?:\.[0-9]+)+"#
        let build = #"[0-9]+"#
        let suffix = #"_arm64\.dmg"#
        return VendorProbeRecipe(
            bundleID: bundleID,
            url: URL(string: "https://cdn-updates.orbstack.dev/arm64/appcast.new.xml")!,
            mode: .responseBody,
            versionPattern: enclosure + #"\#(prefix)\#(version)_(\#(build))\#(suffix)""#,
            changelogURL: URL(string: "https://docs.orbstack.dev/release-notes"),
            versionIsBuild: true,
            displayVersionPattern: enclosure + #"\#(prefix)(\#(version))_\#(build)\#(suffix)""#,
            install: VendorInstallSpec(
                urlSource: .bodyPattern(enclosure + #"(\#(prefix)\#(version)_\#(build)\#(suffix))""#),
                kind: .dmg),
            channel: channel)
    }
}
