import Foundation

enum com_chiranjeebhub_clipstack {
    // History: docs/app-audits/com-chiranjeebhub-clipstack.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-chiranjeebhub-clipstack",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.chiranjeebhub.clipstack",
                source: URL(string: "https://api.github.com/repos/chiranjeebhub/ClipStack/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){1,2})$"#),
        ])
}
