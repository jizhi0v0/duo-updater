import CryptoKit
import Foundation

enum app_uniclipboard_desktop {
    static let bundleID = "app.uniclipboard.desktop"
    // History: docs/app-audits/app-uniclipboard-desktop.md#历史与实测
    static let set = AppRecipeSet(
        family: "app-uniclipboard-desktop",
        probes: [probe(.stable), probe(.alpha)],
        channelProofs: [
            ChannelProofKey(bundleID, .alpha): .recipeAnchor(#"/desktop/alpha\.json$"#, in: ["url"]),
        ])

    private static func probe(_ channel: ReleaseChannel) -> VendorProbeRecipe {
        VendorProbeRecipe(
            bundleID: bundleID,
            url: URL(string: "https://release.uniclipboard.app/v1/desktop/\(channel.rawValue).json")!,
            mode: .responseBody,
            versionPattern: #""version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#,
            downloadURL: URL(string: "https://github.com/UniClipboard/UniClipboard/releases"),
            install: VendorInstallSpec(
                urlSource: .bodyPattern(#""downloadUrl"\s*:\s*"(https://release\.uniclipboard\.app/[^"]+-darwin-arm64\.app\.tar\.gz)""#),
                kind: .tarGz, checksumPattern: #""sha256"\s*:\s*"([a-f0-9]{64})""#, checksumFormat: .sha256Hex),
            channel: channel)
    }

    static func configuredChannel(for app: URL) -> ReleaseChannel {
        // The portable data directory lives inside the bundle and cannot survive a swap.
        let bin = app.appending(path: "Contents/MacOS")
        guard !FileManager.default.fileExists(atPath: bin.appending(path: "portable.dat").path),
              !FileManager.default.fileExists(atPath: bin.appending(path: "data/config.toml").path)
        else { return .undetermined }
        let file = URL.applicationSupportDirectory.appending(path: "unic/config.toml")
        guard FileManager.default.fileExists(atPath: file.path) else { return .stable }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return .undetermined }
        return channel(in: text)
    }

    static func channel(in config: String) -> ReleaseChannel {
        var section = ""
        var selected: ReleaseChannel?
        for line in config.components(separatedBy: .newlines) {
            let value = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
            // Do not interpret text inside a multiline string as a preference.
            if value.contains(String(repeating: "\"", count: 3)) || value.contains(String(repeating: "'", count: 3)) {
                return .undetermined
            }
            if value.hasPrefix("[") {
                guard let header = value.wholeMatch(of: /\[\s*(.+?)\s*\]/),
                      !header.1.contains("\\") else { return .undetermined }
                section = String(header.1)
                continue
            }
            guard let separator = value.firstIndex(of: "=") else { continue }
            let key = value[..<separator].trimmingCharacters(in: .whitespaces)
            let path = section.isEmpty ? key : section + "." + key
            guard !key.contains("\\") else { return .undetermined }
            if path.wholeMatch(of: /(?:desktop|"desktop"|'desktop')/) != nil {
                // An inline table may contain its own update_channel.
                return .undetermined
            }
            guard path.wholeMatch(of: /(?:desktop|"desktop"|'desktop')\s*\.\s*(?:update_channel|"update_channel"|'update_channel')/) != nil
            else { continue }
            let raw = value[value.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            guard selected == nil, let match = raw.wholeMatch(of: /(["'])(alpha|stable)\1/)
            else { return .undetermined }
            selected = match.2 == "alpha" ? .alpha : .stable
        }
        return selected ?? .stable
    }

    private struct Feed: Decodable {
        let product, version, buildNumber, channel: String
        let artifacts: [Artifact]
        struct Artifact: Decodable {
            let platform, format, downloadUrl, sha256, signature: String
            let size: Int64
            let updater: Bool
        }
    }

    // release/products.toml in desktop/v2.7.0-build.7 pins the Ed25519 key.
    // unicd signs the 32 digest bytes, not the hex string or archive.
    static func offer(_ text: String, channel: ReleaseChannel, allowInstall: Bool) -> RemoteVersion? {
        guard let feed = try? JSONDecoder().decode(Feed.self, from: Data(text.utf8)),
              feed.product == "desktop", feed.channel == channel.rawValue,
              channel == .stable || channel == .alpha,
              feed.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil,
              feed.buildNumber.wholeMatch(of: /[1-9][0-9]*/) != nil,
              feed.version.split(separator: ".").allSatisfy({ part in
                  Int(part).map { String($0) == part } == true
              }), feed.buildNumber.count <= 9 else { return nil }
        let matches = feed.artifacts.filter { $0.platform == "darwin-arm64" && $0.updater }
        let tag = "desktop/v\(feed.version)-build.\(feed.buildNumber)"
        guard matches.count == 1, let asset = matches.first, asset.format == "app.tar.gz",
              asset.size > 0, asset.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil,
              let url = URL(string: asset.downloadUrl), url.scheme == "https",
              url.host == "release.uniclipboard.app", url.user == nil, url.password == nil,
              url.lastPathComponent == "uniclipboard-\(feed.version)-build.\(feed.buildNumber)-darwin-arm64.app.tar.gz",
              let raw = Data(base64Encoded: "4/pGKRfV8KGneAnMEci+DnpdrnoFLM5uVhDq0Kp/pvk="),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let signature = Data(base64Encoded: asset.signature) else { return nil }
        let digest = Data(asset.sha256.matches(of: /[0-9a-f]{2}/).compactMap { UInt8($0.output, radix: 16) })
        guard key.isValidSignature(signature, for: digest) else { return nil }
        let page = URL(string: "https://github.com/UniClipboard/UniClipboard/releases/tag/\(tag)")
        return RemoteVersion(
            shortVersion: feed.version, version: feed.buildNumber, marketingMatchesBundle: true,
            downloadURL: allowInstall ? url : page, pageURL: page, downloadSize: asset.size,
            sourceName: "Vendor", requiresManualInstaller: !allowInstall,
            vendorInstallerKind: allowInstall ? .tarGz : nil, requiresExactPackageVersion: true,
            expectedSHA256: asset.sha256, releaseChannel: channel)
    }

    static func matchesIdentity(_ app: URL, offer: RemoteVersion) -> Bool {
        struct Identity: Decodable {
            let product, version, target: String
            let build_number: Int
        }
        let file = app.appending(path: "Contents/Resources/release-identity.json")
        guard let data = try? Data(contentsOf: file),
              let identity = try? JSONDecoder().decode(Identity.self, from: data) else { return false }
        return identity.product == "desktop" && identity.target == "darwin-arm64"
            && identity.version == offer.shortVersion && String(identity.build_number) == offer.version
    }
}
