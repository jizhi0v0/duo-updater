import Foundation

enum com_depthpicture_PixPin {
    static let bundleID = "com.depthpicture.PixPin"
    private static let stableDownload = URL(string: "https://pixpin.cn/download/")!
    private static let stableNotes = URL(string: "https://pixpin.cn/changelog/summary/")!
    private static let betaIndex = URL(string: "https://pixpin.cn/docs/beta-changelog/instructions")!
    private static let version = #"[0-9]+(?:\.[0-9]+){2,3}"#
    private static let betaLink = #"href="(/docs/beta-changelog/v\#(version))""#
    private static let stablePath = #"https://down\.pixpin\.cn/PixPin_mac_"#
    private static let stableAsset =
        #"<a\b[^>]*\bhref="(\#(stablePath)\#(version)_uni\.dmg)"[^>]*\bdata-download-artifact="macInstaller""#
    private static let betaAsset =
        #"<a\b[^>]*\bhref="(https://download\.pixpinapp\.com/PixPin_mac_\#(version)_uni\.dmg)""#

    // The official pages name the public Mac DMGs. The app's own phased updater
    // can offer a different build for a particular device.
    // History: docs/app-audits/com-depthpicture-PixPin.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-depthpicture-PixPin",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: stableDownload,
                mode: .responseBody,
                versionPattern: #"<a\b[^>]*\bhref="\#(stablePath)(\#(version))_uni\.dmg"[^>]*\bdata-download-artifact="macInstaller""#,
                downloadURL: stableDownload,
                changelogURL: stableNotes,
                install: VendorInstallSpec(urlSource: .bodyPattern(stableAsset), kind: .dmg)),
            VendorProbeRecipe(
                bundleID: bundleID,
                url: betaIndex,
                mode: .linkedReleasePage(linkPattern: betaLink),
                versionPattern: #"<a\b[^>]*\bhref="https://download\.pixpinapp\.com/PixPin_mac_(\#(version))_uni\.dmg""#,
                downloadURL: betaIndex,
                changelogURL: betaIndex,
                install: VendorInstallSpec(urlSource: .bodyPattern(betaAsset), kind: .dmg),
                channel: .beta),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: stableNotes,
                entryPattern: #"<a\b[^>]*class="cl-(?:latest|release)-card"[^>]*data-release-version="(?<version>\#(version))"[^>]*>(?:(?!</a>).)*?<time datetime="(?<date>[^"]+)".*?</time>(?<body>.*?)(?=</a>)"#,
                itemPatterns: [#"<p class="cl-description">(?<item>.*?)</p>"#],
                channel: .stable),
            ChangelogRecipe(
                bundleID: bundleID,
                source: betaIndex,
                entryPattern: #"<h2\b[^>]*>\s*<a\b[^>]*>(?<version>\#(version))</a>(?:(?!</h2>).)*</h2>(?<body>.*?)(?=<h2\b|</article>|\z)"#,
                itemPatterns: [#"<li[^>]*>(?<item>.*?)</li>"#],
                indexLinkPattern: betaLink,
                channel: .beta),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .recipeAnchor(
                #"/docs/beta-changelog/instructions$"#, in: ["url"]),
        ])

    static func resolveCurrent() -> ResolvedChannel {
        let config = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PixPin/Config/PixPinConfig.json")
        do {
            return ResolvedChannel(channel: try channel(from: Data(contentsOf: config)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ResolvedChannel(channel: .stable)
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }
    }

    static func channel(from data: Data) throws -> ReleaseChannel {
        let config = try JSONDecoder().decode(Configuration.self, from: data)
        switch config.upgradeType?.v {
        case 0, nil: return .stable
        case 1: return .beta
        default: return .undetermined
        }
    }

    private struct Configuration: Decodable {
        struct Setting: Decodable {
            let v: Int
        }

        let upgradeType: Setting?

        enum CodingKeys: String, CodingKey {
            case upgradeType = "System.Update.UpgradeMode.UpgradeType#s.mac"
        }
    }
}
