import Foundation

enum org_godotengine_godot {
    private static let standardAsset = #"Godot_v[0-9.]+-stable_macos\.(?:universal|arm64)\.zip"#
    private static let dotNetResource = "Contents/Resources/GodotSharp"

    static let set = AppRecipeSet(
        family: "org-godotengine-godot",
        githubRules: [
        // Shared rationale for 2026-08-16 coverage batch: Recipes/com-ccswitch-desktop.swift.

        // Godot — tags are `4.7.1-stable` (and `4.7-stable` for a .0 release), which
        // the default pattern reduces to what the app reports. Older releases ship
        // a universal macOS ZIP; newer releases offer a separate arm64 ZIP.
        // The pattern excludes `…_mono_macos.universal.zip`,
        // the .NET-enabled build, which is a DIFFERENT distribution of the same
        // bundle id — installing it over a plain install would silently switch the
        // user's editor flavour. One-click: org.godotengine.godot, Team 6K46PWY5DM,
        // notarized.
        GitHubReleaseRule(
            bundleID: "org.godotengine.godot",
            owner: "godotengine", repo: "godot",
            installAssetPattern: #"^\#(standardAsset)$"#,
            installerKind: .zip),
        ],
        // The .NET build uses the same signed identifier as the standard editor.
        // GodotSharp is present only in that edition. Homebrew has separate
        // casks; GitHub adds detection for both and one-click for standard.
        oneClickGates: [
            OneClickGate(
                bundleID: "org.godotengine.godot",
                requirement: .bundleResource(path: dotNetResource, present: false),
                reason: "this update is for the standard Godot editor; download the .NET editor from the release page",
                offering: #"^(?:GitHub:\#(standardAsset)|Homebrew:(?:godot|godot@3))$"#),
            OneClickGate(
                bundleID: "org.godotengine.godot",
                requirement: .bundleResource(path: dotNetResource, present: true),
                reason: "this update is for the Godot .NET editor; download the standard editor from the release page",
                offering: #"^Homebrew:godot-mono$"#),
        ])
}
