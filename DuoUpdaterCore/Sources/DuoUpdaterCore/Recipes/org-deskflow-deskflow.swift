import Foundation

enum org_deskflow_deskflow {
    static let bundleID = "org.deskflow.deskflow"

    // History: docs/app-audits/org-deskflow-deskflow.md#历史与实测
    static let set = AppRecipeSet(
        family: "org-deskflow-deskflow",
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "deskflow", repo: "deskflow",
                versionPattern: #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#,
                candidateScope: .highestVersion,
                installAssetPattern: #"^deskflow-[0-9]+\.[0-9]+\.[0-9]+-macos-arm64\.dmg$"#,
                installerKind: .dmg),
        ])
}
