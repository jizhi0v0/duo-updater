import Foundation

enum com_aimessoft_nipaplay {
    static let bundleID = "com.aimessoft.nipaplay"
    static let classicCask = "aimessoft/nipaplay-reload/nipaplay-reload"
    static let originalID = "com.example.nipaplay"
    static let classicImage = #"^NipaPlay_[0-9]+\.[0-9]+\.[0-9]+_macOS_Universal\.dmg\z"#
    static let nextBundleVersion = #"2(?:\.[0-9]+){3}"#
    private static let stableTag = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#
    private static let nextVersion = #"2\.[0-9]+\.[0-9]+-alpha\.[0-9]+"#
    private static let nextTag = #"^v(\#(nextVersion))$"#
    private static let classicOffer = #"\A(?:GitHub:NipaPlay_[0-9]+\.[0-9]+\.[0-9]+_macOS_Universal\.dmg|Homebrew:(?i:aimessoft/nipaplay-reload/nipaplay-reload))\z"#
    private static let nextOffer = #"\AGitHub:NipaPlay_\#(nextVersion)_macOS_Universal\.dmg\z"#
    private static let storeReceipt = "Contents/_MASReceipt/receipt"
    private static let history = URL(string: "https://api.github.com/repos/AimesSoft/NipaPlay-Reload/releases?per_page=40")!

    static func publisherVersion(_ installed: String?) -> String? {
        guard let installed, installed.range(
            of: #"\A\#(nextBundleVersion)\z"#, options: .regularExpression) != nil,
              let last = installed.lastIndex(of: ".") else { return installed }
        return String(installed[..<last]) + "-alpha" + installed[last...]
    }

    // History: docs/app-audits/com-aimessoft-nipaplay.md#历史与实测
    // Next uses the same ID and signing Team. The Alpha tag's numeric suffix
    // becomes the fourth component of both macOS bundle version fields.
    static let set = AppRecipeSet(
        family: "com-aimessoft-nipaplay",
        changelogs: [bundleID, originalID].map { id in
            ChangelogRecipe(
                bundleID: id, source: history, mode: .json,
                channel: .stable, structuredFormat: .gitHubReleases,
                skipSections: ["维护与发布流程", "Contributors"],
                tagPattern: stableTag)
        } + [
            ChangelogRecipe(
                bundleID: bundleID, source: history, mode: .json,
                channel: .alpha, structuredFormat: .gitHubReleases,
                skipSections: ["维护与发布流程", "Contributors"],
                tagPattern: nextTag),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID, owner: "AimesSoft", repo: "NipaPlay-Reload",
                versionPattern: stableTag, candidateScope: .highestVersion,
                installAssetPattern: classicImage, installerKind: .dmg),
            // The original release has a different ID and no signing Team.
            GitHubReleaseRule(
                bundleID: originalID, owner: "AimesSoft", repo: "NipaPlay-Reload",
                versionPattern: stableTag, candidateScope: .highestVersion, variant: "original"),
            GitHubReleaseRule(
                bundleID: bundleID, owner: "AimesSoft", repo: "NipaPlay-Reload",
                usePrereleases: true, versionPattern: nextTag, candidateScope: .highestVersion,
                installAssetPattern: #"^NipaPlay_\#(nextVersion)_macOS_Universal\.dmg\z"#,
                installerKind: .dmg, channel: .alpha),
        ],
        githubChannelProofs: [
            ChannelProofKey(bundleID, .alpha): .artifact(#"/download/v\#(nextVersion)/"#),
        ],
        oneClickGates: [
            // The Store also ships a Mac version under this bundle ID.
            OneClickGate(
                bundleID: bundleID,
                requirement: .bundleResource(path: storeReceipt, present: true),
                reason: "this update requires a Mac App Store copy",
                offering: "^App Store:id6751284970$"),
            // Recheck ownership after the download, even if both copies have
            // the same bundle ID, Team and version.
            OneClickGate(
                bundleID: bundleID,
                requirement: .bundleResource(path: storeReceipt, present: false),
                reason: "update this copy through the Mac App Store",
                offering: "(?:\(classicOffer)|\(nextOffer))"),
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#),
                reason: "the Classic update requires a Classic installation",
                offering: classicOffer),
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedVersion(pattern: #"\A\#(nextBundleVersion)\z"#),
                reason: "the Next update requires a Next Alpha installation",
                offering: nextOffer),
        ])
}
