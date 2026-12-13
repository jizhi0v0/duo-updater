import Foundation

enum nl_carpefuturum_autowindow {
    // History: docs/app-audits/nl-carpefuturum-autowindow.md#历史与实测
    static let set = AppRecipeSet(
        family: "nl-carpefuturum-autowindow",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "nl.carpefuturum.autowindow",
                owner: "Carpe-Futurum", repo: "autowindow",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^AutoWindow-[0-9]+(?:\.[0-9]+){2}\.zip$"#,
                installerKind: .zip),
        ])
}
