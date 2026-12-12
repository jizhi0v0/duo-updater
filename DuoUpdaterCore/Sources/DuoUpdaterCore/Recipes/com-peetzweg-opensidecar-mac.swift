import Foundation

enum com_peetzweg_opensidecar_mac {
    // History: docs/app-audits/com-peetzweg-opensidecar-mac.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-peetzweg-opensidecar-mac",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.peetzweg.opensidecar.mac",
                source: URL(string: "https://api.github.com/repos/peetzweg/opendisplay/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
