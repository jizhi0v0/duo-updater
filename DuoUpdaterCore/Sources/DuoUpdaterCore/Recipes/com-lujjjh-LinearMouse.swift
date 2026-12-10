enum com_lujjjh_LinearMouse {
    private static let stableTag = #"^v([0-9]+(?:\.[0-9]+)+)$"#

    static let set = AppRecipeSet(
        family: "com-lujjjh-LinearMouse",
        githubRules: [
            // History: docs/app-audits/com-lujjjh-LinearMouse.md#一键安装
            // Before Sparkle, build 1 was reused across releases. GitHub
            // compares marketing versions and the installer checks the signer.
            GitHubReleaseRule(
                bundleID: LinearMouseChannel.bundleID,
                owner: "linearmouse", repo: "linearmouse",
                versionPattern: stableTag, installAssetPattern: #"^LinearMouse\.dmg$"#,
                installerKind: .dmg),
            // The original 0.2 bundle identifier cannot be replaced in place.
            GitHubReleaseRule(
                bundleID: "plus.programming.LinearMouse",
                owner: "linearmouse", repo: "linearmouse",
                versionPattern: stableTag, variant: "original-id"),
        ])
}
