import Foundation

enum com_nikitaverba_Seawall {
    // History: docs/app-audits/com-nikitaverba-Seawall.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-nikitaverba-Seawall",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.nikitaverba.Seawall",
                source: URL(string: "https://api.github.com/repos/NikOneZ1/seawall/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
