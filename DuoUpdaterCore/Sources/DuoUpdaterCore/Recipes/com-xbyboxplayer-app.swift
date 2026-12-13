import Foundation

enum com_xbyboxplayer_app {
    static let bundleID = "com.xbyboxplayer.app"
    static let originalID = "com.alixby.app"
    static let macImage = #"^boxplayer-[0-9]+(?:\.[0-9]+)+-mac-(?:arm64|universal)\.dmg$"#
    private static let stableTag = #"^v((?:[5-9]|[1-9][0-9]+)(?:\.[0-9]+){2})$"#

    // History: docs/app-audits/com-xbyboxplayer-app.md#历史与实测
    // BoxPlayer 6 replaced the Electron client with a Tauri app under the
    // same ID and Team. Keep the transition manual for earlier copies.
    static let set = AppRecipeSet(
        family: "com-xbyboxplayer-app",
        // The three translations share nested headings and have no language
        // marker. Keep them together as published.
        changelogs: [bundleID, originalID].map { id in
            ChangelogRecipe(
                bundleID: id,
                source: URL(string: "https://api.github.com/repos/gaozhangmin/boxplayer/releases?per_page=40")!,
                mode: .json, structuredFormat: .gitHubReleases,
                tagPattern: stableTag)
        },
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "gaozhangmin", repo: "boxplayer",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: macImage, installerKind: .dmg),
            // The 4.x betas are a retired train. Only notify them of the
            // current stable build. The ID changed during that beta cycle.
            GitHubReleaseRule(
                bundleID: bundleID, owner: "gaozhangmin", repo: "boxplayer",
                versionPattern: stableTag, candidateScope: .highestVersion, channel: .beta),
            GitHubReleaseRule(
                bundleID: originalID, owner: "gaozhangmin", repo: "boxplayer",
                versionPattern: stableTag, candidateScope: .highestVersion, variant: "original"),
            GitHubReleaseRule(
                bundleID: originalID, owner: "gaozhangmin", repo: "boxplayer",
                versionPattern: stableTag, candidateScope: .highestVersion, channel: .beta, variant: "original"),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A(?:[6-9]|[1-9][0-9]+)\.[0-9]+\.[0-9]+\z"#),
                reason: "BoxPlayer 6 is a rewrite. Review the migration before installing it from the release page"),
        ])
}
