import Foundation

enum io_balena_etcher {
    static let set = AppRecipeSet(
        family: "io-balena-etcher",
        githubRules: [
        // Shared rationale for 2026-08-16 coverage batch: Recipes/com-ccswitch-desktop.swift.

        // Etcher renamed its assets from balenaEtcher. Both names ship an arm64
        // and an x64 DMG alongside Darwin ZIPs, so pin the arm64 DMG.
        // One-click: io.balena.etcher, Team 66H43P8FRG, notarized.
        GitHubReleaseRule(
            bundleID: "io.balena.etcher",
            owner: "balena-io", repo: "etcher",
            installAssetPattern: #"^(?:Etcher|balenaEtcher)-[0-9.]+-arm64\.dmg$"#,
            installerKind: .dmg),
        ])
}
