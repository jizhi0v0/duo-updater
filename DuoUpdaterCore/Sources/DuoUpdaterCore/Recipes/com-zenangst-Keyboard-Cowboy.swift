import Foundation

enum com_zenangst_Keyboard_Cowboy {
    // History: docs/app-audits/com-zenangst-Keyboard-Cowboy.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-zenangst-Keyboard-Cowboy",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.zenangst.Keyboard-Cowboy",
                source: URL(string: "https://api.github.com/repos/zenangst/KeyboardCowboy/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "com.zenangst.keyboard-cowboy": URL(string: "https://raw.githubusercontent.com/zenangst/KeyboardCowboy/main/appcast.xml")!,
        ])
}
