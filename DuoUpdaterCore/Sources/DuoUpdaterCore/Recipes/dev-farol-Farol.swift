import Foundation

enum dev_farol_Farol {
    // History: docs/app-audits/dev-farol-Farol.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-farol-Farol",
        changelogs: [
            ChangelogRecipe(
                bundleID: "dev.farol.Farol",
                source: URL(string: "https://api.github.com/repos/snowztech/farol/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "dev.farol.farol": URL(string: "https://github.com/snowztech/farol/releases/latest/download/appcast.xml")!,
        ])
}
