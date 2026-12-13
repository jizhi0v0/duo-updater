import Foundation

enum io_github_gitemre_devicehubpro {
    // History: docs/app-audits/io-github-gitemre-devicehubpro.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-github-gitemre-devicehubpro",
        changelogs: [
            ChangelogRecipe(
                bundleID: "io.github.gitemre.devicehubpro",
                source: URL(string: "https://api.github.com/repos/gitemre/device-hub-pro/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
