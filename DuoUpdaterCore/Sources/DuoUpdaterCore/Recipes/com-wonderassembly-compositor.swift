import Foundation

enum com_wonderassembly_compositor {
    // History: docs/app-audits/com-wonderassembly-compositor.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-wonderassembly-compositor",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.wonderassembly.compositor",
                source: URL(string: "https://api.github.com/repos/robbietilton/compositor/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){1,2})$"#),
        ])
}
