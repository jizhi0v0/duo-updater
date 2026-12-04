import CryptoKit
import Foundation

enum me_saffer_sill_mac {
    static let bundleID = "me.saffer.sill.mac"
    private static let marketing = #"[0-9]+(?:\.[0-9]+)+"#
    private static let nightlyPage = URL(string: "https://github.com/Saffsanity/sill/releases/tag/nightly")!
    private static let nightlyArchive = URL(string: "https://github.com/Saffsanity/sill/releases/download/nightly/Sill-nightly.zip")!

    // History: docs/app-audits/me-saffer-sill-mac.md#历史与实测
    // Nightlies before SillChannel was added overlap these stable versions.
    // The bump to 0.6.2 came after the marker, so unmarked builds from then on
    // are stable. Do not route a historical copy without a known build.
    private static let historicalStableBuilds = [
        "0.3.0": "214",
        "0.3.1": "301",
        "0.4.0": "498",
        "0.5.1": "563",
        "0.6.0": "1276",
        "0.6.1": "1388",
    ]

    static func channel(bundleStrings: [String: String]) -> ReleaseChannel {
        guard let version = bundleStrings["CFBundleShortVersionString"],
              version.range(of: #"\A\#(marketing)\z"#, options: .regularExpression) != nil,
              let build = bundleStrings["CFBundleVersion"],
              build.range(of: #"\A[0-9]{1,9}\z"#, options: .regularExpression) != nil
        else { return .undetermined }
        switch bundleStrings["SillChannel"] {
        case "nightly":
            return .nightly
        case nil:
            return historicalStableBuilds[version] == build
                || !VersionComparator.isNewer("0.6.2", than: version) ? .stable : .undetermined
        default:
            return .undetermined
        }
    }

    // The rolling URL has a separately signed manifest. Accept only its
    // nightly key and fixed asset, and give the installer the digest from
    // these same signed bytes. A republish during download then fails the check.
    private static let nightlyKey = Data(base64Encoded: "LdPr0TWuzpFrPlCivrH1UGypmw65S2fQ76diCh+loRo=")!
    private static let manifestPattern = try! NSRegularExpression(
        pattern: #"\A(Sill nightly 1\nversion (\#(marketing))\nbuild ([0-9]{1,9})\ncommit [0-9a-f]{40}\nasset Sill-nightly\.zip\nsize [0-9]{1,12}\nsha256 [0-9a-f]{64}\ncdhash arm64 [0-9a-f]{40}\n(?:cdhash x86_64 [0-9a-f]{40}\n)?signed [0-9TZ:-]+\nkey 3e6d90f4\n)signature ([A-Za-z0-9+/]{86}==)\n\z"#)

    static func verifiedNightlyVersion(from body: String) -> VersionSide? {
        guard body.utf8.count <= 4096,
              let match = manifestPattern.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let signed = Range(match.range(at: 1), in: body),
              let marketing = Range(match.range(at: 2), in: body),
              let build = Range(match.range(at: 3), in: body),
              let encodedSignature = Range(match.range(at: 4), in: body),
              let signature = Data(base64Encoded: String(body[encodedSignature])),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: nightlyKey),
              key.isValidSignature(signature, for: Data(body[signed].utf8))
        else { return nil }
        return VersionSide(marketing: String(body[marketing]), build: String(body[build]))
    }

    static let set = AppRecipeSet(
        family: "me-saffer-sill-mac",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: nightlyArchive.appendingPathExtension("manifest"),
                mode: .sillNightlyManifest,
                versionPattern: #"(?m)^build ([0-9]{1,9})$"#,
                downloadURL: nightlyPage,
                changelogURL: nightlyPage,
                publishedAtPattern: #"(?m)^signed ([0-9TZ:-]+)$"#,
                install: VendorInstallSpec(
                    urlSource: .fixed(nightlyArchive),
                    kind: .zip,
                    checksumPattern: #"(?m)^sha256 ([0-9a-f]{64})$"#,
                    checksumFormat: .sha256Hex),
                channel: .nightly),
        ],
        changelogs: [
            // Cask-owned stable copies do not have the GitHub source's release
            // notes in their update result. Give those copies the same history.
            ChangelogRecipe(
                bundleID: bundleID,
                source: URL(string: "https://api.github.com/repos/Saffsanity/sill/releases?per_page=20")!,
                mode: .json,
                maxEntries: 20,
                channel: .stable,
                excludedChannels: [.nightly, .undetermined],
                structuredFormat: .gitHubReleases,
                tagPattern: #"^v(\#(marketing))$"#),
            // The first-published date on the prerelease stays fixed. Its
            // "Newest" line and the following PR section describe this build.
            ChangelogRecipe(
                bundleID: bundleID,
                source: nightlyPage,
                entryPattern: #"<strong>Newest: Sill for Mac (?<version>\#(marketing) \([0-9]+\)), (?<date>[0-9-]+),[^<]*(?:<a\b[^>]*>.*?</a>)?</strong>.*?(?<body><h3>Merged into main since Sill\b[^<]*</h3>\s*<ul>.*?</ul>)"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                maxEntries: 1,
                channel: .nightly,
                excludedChannels: [.stable, .undetermined],
                headingPattern: #"<h3>(?<heading>.*?)</h3>"#),
        ],
        githubRules: [
            GitHubReleaseRule(
                bundleID: bundleID,
                owner: "Saffsanity", repo: "sill",
                versionPattern: #"^v(\#(marketing))$"#,
                installAssetPattern: #"^Sill\.zip$"#,
                installerKind: .zip),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .nightly):
                .artifact(#"/Saffsanity/sill/releases/download/nightly/Sill-nightly\.zip$"#),
        ])
}
