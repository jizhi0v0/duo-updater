import Foundation

enum io_liriliri_tinker {
    // History: docs/app-audits/io-liriliri-tinker.md#历史与实测
    static let set = AppRecipeSet(
        family: "io-liriliri-tinker",
        githubRules: [
            // The TINKER-latest Electron feed does not resolve. Use the
            // product-specific macOS release, excluding the Intel DMG.
            GitHubReleaseRule(
                bundleID: "io.liriliri.tinker", owner: "liriliri", repo: "tinker",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^TINKER-[0-9]+(?:\.[0-9]+)+-mac-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
