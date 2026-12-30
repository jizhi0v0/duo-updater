import Foundation

enum io_github_amlun_agentlens {
    // History: docs/app-audits/io-github-amlun-agentlens.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-github-amlun-agentlens",
        changelogs: [
            ChangelogRecipe(
                bundleID: "io.github.amlun.agentlens",
                source: URL(string: "https://api.github.com/repos/amlun/agentlens/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
