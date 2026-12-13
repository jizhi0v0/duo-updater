import Foundation

enum io_liriliri_aya {
    // History: docs/app-audits/io-liriliri-aya.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-liriliri-aya",
        githubRules: [
            // The AYA-latest Electron feed does not resolve. Use the
            // product-specific macOS release, excluding the Intel DMG.
            GitHubReleaseRule(
                bundleID: "io.liriliri.aya", owner: "liriliri", repo: "aya",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^AYA-[0-9]+(?:\.[0-9]+)+-mac-arm64\.dmg$"#,
                installerKind: .dmg),
            // The original Electron build has no Team ID, so the rename
            // cannot authorize an in-place swap to a Developer ID app.
            GitHubReleaseRule(
                bundleID: "com.electron.aya", owner: "liriliri", repo: "aya",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                variant: "legacy-electron"),
        ])
}
