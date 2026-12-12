import Foundation

enum com_awesomemacapps_capso {
    // History: docs/app-audits/com-awesomemacapps-capso.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-awesomemacapps-capso",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.awesomemacapps.capso",
                source: URL(string: "https://api.github.com/repos/lzhgus/Capso/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "com.awesomemacapps.capso": URL(string: "https://lzhgus.github.io/Capso/appcast.xml")!,
        ])
}
