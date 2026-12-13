import Foundation

enum xyz_yetone_apps_openai_translator {
    // History: docs/app-audits/xyz-yetone-apps-openai-translator.md#历史与实测
    static let set = AppRecipeSet(
        family: "xyz-yetone-apps-openai-translator",
        githubRules: [
            // The product was renamed without changing the bundle ID.
            // Pick the desktop DMG, not the Tauri updater archive.
            GitHubReleaseRule(
                bundleID: "xyz.yetone.apps.openai-translator", owner: "nextai-translator", repo: "nextai-translator",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^NextAI\.Translator_[0-9]+(?:\.[0-9]+)+_aarch64\.dmg$"#,
                installerKind: .dmg),
        ])
}
