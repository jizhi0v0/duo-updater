import Foundation

enum app_voxcarrel_VoxCarrel {
    // History: docs/app-audits/app-voxcarrel-VoxCarrel.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-voxcarrel-VoxCarrel",
        changelogs: [
            ChangelogRecipe(
                bundleID: "app.voxcarrel.VoxCarrel",
                source: URL(string: "https://api.github.com/repos/gemglobalventures/voxcarrel/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
