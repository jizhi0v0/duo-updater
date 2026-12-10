import Foundation

enum app_evergarden_desktop {
    // History: docs/app-audits/app-evergarden-desktop.md#历史与实测
    // MyGo supplies the version and signed archive but no inline release notes.
    static let set = AppRecipeSet(
        family: "app-evergarden-desktop",
        changelogs: [
            ChangelogRecipe(
                bundleID: "app.evergarden.desktop",
                source: URL(string: "https://api.github.com/repos/liliMozi/evergarden-releases/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
