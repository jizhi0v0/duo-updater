import Foundation

enum com_bartuerdem_Bartu {
    // History: docs/app-audits/com-bartuerdem-Bartu.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-bartuerdem-Bartu",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.bartuerdem.Bartu",
                source: URL(string: "https://api.github.com/repos/bvrtu/bartu/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
