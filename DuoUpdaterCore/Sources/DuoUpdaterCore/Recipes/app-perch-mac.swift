import Foundation

enum app_perch_mac {
    static let bundleID = "app.perch.mac"

    // History: docs/app-audits/app-perch-mac.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-perch-mac",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/asafofer/perch/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        sparkleFeeds: [
            // Perch shipped without a feed through 0.3.0.
            bundleID: URL(string: "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml")!,
        ],
        oneClickGates: [
            // 0.3.1–0.3.16 carry the current Sparkle key, but the signed download
            // introduces a Team ID. Keep detection without offering a swap that
            // the key-only identity check would refuse.
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A(?:0\.(?:[4-9]|[1-9][0-9]+)|[1-9][0-9]*\.[0-9]+)(?:\.[0-9]+)*\z"#),
                reason: "Install Perch 0.4.0 or later manually once to switch to its Developer ID signature."),
        ])
}
