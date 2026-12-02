import Foundation

enum org_pqrs_Karabiner_Elements_Settings {
    private static let bundleID = "org.pqrs.karabiner-elements.settings"

    static let set = AppRecipeSet(
        family: "org-pqrs-Karabiner-Elements-Settings",
        changelogs: [
            // History: docs/app-audits/org-pqrs-Karabiner-Elements-Settings.md#历史与实测
            // The main settings app shares the package's numbered GitHub releases.
            // The rolling beta tag has no corresponding version number.
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/pqrs-org/Karabiner-Elements/releases?per_page=40")!,
                mode: .json,
                channel: .stable,
                structuredFormat: .gitHubReleases),
        ],
        changelogPages: [
            bundleID: URL(string: "https://karabiner-elements.pqrs.org/docs/releasenotes/")!,
        ])
}
