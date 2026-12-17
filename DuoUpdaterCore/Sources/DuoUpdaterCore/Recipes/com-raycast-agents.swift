import Foundation

enum com_raycast_agents {
    // History: docs/app-audits/com-raycast-agents.md#历史与实测
    static let bundleID = "com.raycast.agents"
    static let set = AppRecipeSet(
        family: "com-raycast-agents",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://agents.raycast-releases.com/releases/latest?platform=macos&architecture=arm64")!,
                mode: .responseBody,
                versionPattern: #""version"\s*:\s*"([0-9]+(?:\.[0-9]+){3})""#,
                downloadURL: URL(string: "https://www.raycast.com/agents"),
                publishedAtPattern: #""created_at"\s*:\s*"([0-9T:.\-]+Z?)""#,
                // Resolve the short-lived signed DMG redirect at install time.
                install: VendorInstallSpec(
                    urlSource: .fixed(URL(string: "https://agents.raycast-releases.com/download/web?platform=macos&architecture=arm64")!),
                    kind: .dmg),
                hostRequirement: VendorHostRequirement(
                    minimumSystemVersion: "26.0", architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://agents.raycast-releases.com/releases?platform=macos&architecture=arm64")!,
                mode: .json, maxEntries: 20, structuredFormat: .raycastAgents),
        ])
}
