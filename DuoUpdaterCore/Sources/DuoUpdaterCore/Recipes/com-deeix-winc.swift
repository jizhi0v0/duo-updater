import Foundation

enum com_deeix_winc {
    // Keep the installed copy's signed Sparkle feed. Nightly releases list downloads only.
    static let set = AppRecipeSet(
        family: "com-deeix-winc",
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.deeix.winc",
                source: URL(string: "https://api.github.com/repos/DEEIX-AI/Winc/releases?per_page=40")!,
                mode: .json, channel: .stable, excludedChannels: [.nightly],
                structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
