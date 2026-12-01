import Foundation

enum app_openmouse_desktop {
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#

    static let set = AppRecipeSet(
        family: "app-openmouse-desktop",
        changelogs: [
            ChangelogRecipe(
                bundleID: "app.openmouse.desktop",
                source: URL(string: "https://api.github.com/repos/OpenMouse-Project/Desktop/releases?per_page=40")!,
                mode: .json,
                structuredFormat: .gitHubReleases,
                tagPattern: stableTag),
        ],
        githubRules: [
            // The macOS DMG is ad-hoc signed. Arch Linux prereleases have their own tags.
            GitHubReleaseRule(
                bundleID: "app.openmouse.desktop",
                owner: "OpenMouse-Project", repo: "Desktop",
                versionPattern: stableTag,
                installAssetPattern: #"^OpenMouse\.dmg$"#,
                installerKind: .dmg,
                installTrust: .publishedDigestOnly),
        ])
}
