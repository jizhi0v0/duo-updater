import Foundation

enum rs_in_olujic_dimmerly {
    // History: docs/app-audits/rs-in-olujic-dimmerly.md#历史与实测
    static let set = AppRecipeSet(
        family: "rs-in-olujic-dimmerly",
        changelogs: [
            ChangelogRecipe(
                bundleID: "rs.in.olujic.dimmerly",
                source: URL(string: "https://api.github.com/repos/olujicz/Dimmerly/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        sparkleFeeds: [
            "rs.in.olujic.dimmerly": URL(string: "https://github.com/olujicz/Dimmerly/releases/latest/download/appcast.xml")!,
        ])
}
