import Foundation

enum party_mihomo_app {
    // History: docs/app-audits/party-mihomo-app.md#历史与实测
    // The vendor checks /releases/latest even on development builds.
    // Only Catalina uses the legacy PKG. Current macOS gets the native
    // clash-party package, alongside its old mihomo-party alias.
    static let set = AppRecipeSet(
        family: "party-mihomo-app",
        githubRules: [
            GitHubReleaseRule(
                bundleID: "party.mihomo.app",
                owner: "mihomo-party-org", repo: "clash-party",
                versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
                installAssetPattern: #"^clash-party-macos-[0-9]+(?:\.[0-9]+)+-arm64\.pkg$"#,
                installerKind: .pkg),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: "party.mihomo.app",
                requirement: .installedAt(path: "/Applications/Clash Party.app"),
                reason: "The official installer updates only /Applications/Clash Party.app."),
        ])
}
