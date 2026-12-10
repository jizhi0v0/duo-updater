import Foundation

enum app_mangodisk_desktop {
    static let set = AppRecipeSet(
        family: "app-mangodisk-desktop",
        githubRules: [
            // History: docs/app-audits/app-mangodisk-desktop.md#历史与实测
            // The Tauri self-updater uses a vendor manifest. GitHub publishes
            // the same public stable desktop release as the download site.
            // The universal DMG is distinct from the standalone CLI archive.
            GitHubReleaseRule(
                bundleID: "app.mangodisk.desktop",
                owner: "harry0703", repo: "MangoDisk",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#,
                installAssetPattern: #"^MangoDisk-[0-9]+(?:\.[0-9]+){2}-macos\.dmg$"#,
                installerKind: .dmg),
        ])
}
