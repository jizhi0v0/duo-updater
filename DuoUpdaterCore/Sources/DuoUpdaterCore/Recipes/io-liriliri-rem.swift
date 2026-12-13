import Foundation

enum io_liriliri_rem {
    // History: docs/app-audits/io-liriliri-rem.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-liriliri-rem",
        githubRules: [
            // The REM-latest Electron feed does not resolve. Use the
            // product-specific macOS release, excluding the Intel DMG.
            GitHubReleaseRule(
                bundleID: "io.liriliri.rem", owner: "liriliri", repo: "rem",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^REM-[0-9]+(?:\.[0-9]+)+-mac-arm64\.dmg$"#,
                installerKind: .dmg),
            // The original Electron build has no Team ID, so the rename
            // cannot authorize an in-place swap to a Developer ID app.
            GitHubReleaseRule(
                bundleID: "com.electron.rem", owner: "liriliri", repo: "rem",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                variant: "legacy-electron"),
        ])
}
