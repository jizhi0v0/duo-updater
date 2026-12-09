import Foundation

enum org_sbarex_QLMarkdown {
    static let set = AppRecipeSet(
        family: "org-sbarex-QLMarkdown",
        githubRules: [
            // History: docs/app-audits/org-sbarex-QLMarkdown.md#历史与实测
            // The early QLMardown preview has no appcast and uses its own
            // ad-hoc-signed identifier. Offer the official release page.
            GitHubReleaseRule(
                bundleID: "org.sbarex.QLMardown",
                owner: "sbarex", repo: "QLMarkdown",
                versionPattern: #"^([0-9]+(?:\.[0-9]+)+)$"#),
        ])
}
