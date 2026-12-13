import Foundation

enum com_kuingsmile_piclist {
    // History: docs/app-audits/com-kuingsmile-piclist.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-kuingsmile-piclist",
        // Releases put the cross-platform installer matrix before the notes.
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.kuingsmile.piclist",
                source: URL(string: "https://api.github.com/repos/Kuingsmile/PicList/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                skipSections: ["📦 Download / 下载", "Windows", "macOS", "Linux"],
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: "com.kuingsmile.piclist", owner: "Kuingsmile", repo: "PicList",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^PicList-[0-9]+(?:\.[0-9]+)+-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
