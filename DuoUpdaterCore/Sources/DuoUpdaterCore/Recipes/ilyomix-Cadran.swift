import Foundation

enum ilyomix_Cadran {
    // History: docs/app-audits/ilyomix-Cadran.md#历史与实测
    static let set = AppRecipeSet(
        family: "ilyomix-Cadran",
        changelogs: [
            ChangelogRecipe(
                bundleID: "ilyomix.Cadran",
                source: URL(string: "https://api.github.com/repos/Ilyomix/Cadran-releases/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){1,2})$"#),
        ])
}
