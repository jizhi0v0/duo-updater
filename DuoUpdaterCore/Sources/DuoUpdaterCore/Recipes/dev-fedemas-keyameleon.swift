import Foundation

enum dev_fedemas_keyameleon {
    // History: docs/app-audits/dev-fedemas-keyameleon.md#历史与实测
    static let set = AppRecipeSet(
        family: "dev-fedemas-keyameleon",
        changelogs: [
            ChangelogRecipe(
                bundleID: "dev.fedemas.keyameleon",
                source: URL(string: "https://api.github.com/repos/mastro993/keyameleon/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        supersededFeeds: [
            // The older bundle asks for a release asset that now returns HTTP 404.
            "dev.fedemas.keyameleon": SparkleFeedCatalog.SupersededFeed(
                declared: URL(string: "https://github.com/mastro993/Keyameleon/releases/latest/download/appcast.xml")!,
                live: URL(string: "https://mastro993.github.io/keyameleon/appcast.xml")!),
        ])
}
