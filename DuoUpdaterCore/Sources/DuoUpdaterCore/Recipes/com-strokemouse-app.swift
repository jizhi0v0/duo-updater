import Foundation

enum com_strokemouse_app {
    // History: docs/app-audits/com-strokemouse-app.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-strokemouse-app",
        // The appcast links to GitHub without inline release notes.
        changelogs: [
            ChangelogRecipe(
                bundleID: "com.strokemouse.app",
                source: URL(string: "https://api.github.com/repos/Licoy/StrokeMouse/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ],
        // The app constructs its architecture-specific URL at runtime.
        sparkleFeeds: [
            "com.strokemouse.app": URL(string: "https://github.com/Licoy/StrokeMouse/releases/latest/download/appcast-arm64.xml")!,
        ],
        // 0.0.40 switched from the self-signed certificate to Developer ID.
        // Earlier builds share the Sparkle key but cannot cross this boundary.
        oneClickGates: [
            OneClickGate(
                bundleID: "com.strokemouse.app",
                requirement: .installedVersion(
                    pattern: #"^(?:0\.0\.(?:[4-9][0-9]|[1-9][0-9]{2,})|0\.[1-9][0-9]*\.[0-9]+|[1-9][0-9]*\.[0-9]+\.[0-9]+)$"#),
                reason: "Install StrokeMouse 0.0.40 or later manually once to switch to its Developer ID signature."),
        ])
}
