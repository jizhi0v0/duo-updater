import Foundation

enum com_dbx_app {
    static let bundleID = DBXBuild.bundleID
    private static let releases = "https://github.com/t8y2/dbx/releases"
    private static let base = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let daily = #"\#(base)-beta\.[0-9]{8}\.[0-9]+"#

    // History: docs/app-audits/com-dbx-app.md#历史与实测
    // DBX publishes the desktop channel manifests independently of its agents,
    // Linux compatibility builds and plugins in the same GitHub repository.
    static let set = AppRecipeSet(
        family: "com-dbx-app",
        probes: [probe(.stable), probe(.beta)],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .artifact(#"^https://dl\.dbxio\.com/releases/beta/v[0-9.]+-beta\.[0-9]{8}\.[0-9]+/"#),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID, requirement: .dbxDataOutsideBundle,
                reason: DBXChannel.dataProtectionReason),
        ])

    private static func probe(_ channel: ReleaseChannel) -> VendorProbeRecipe {
        VendorProbeRecipe(
            bundleID: bundleID,
            url: URL(string: "https://dl.dbxio.com/releases/\(channel.rawValue)/latest.json")!,
            mode: .responseBody,
            versionPattern: #""version"\s*:\s*"(\#(channel == .stable ? base : daily))""#,
            downloadURL: URL(string: releases),
            install: VendorInstallSpec(
                urlSource: .bodyPattern(#""darwin-aarch64"\s*:\s*\{[^{}]*"url"\s*:\s*"(https://dl\.dbxio\.com/releases/[^"]+_arm64\.app\.tar\.gz[^"]*)""#),
                kind: .tarGz),
            channel: channel)
    }

    private struct Manifest: Decodable {
        let channel, version, release_tag: String
        let is_promoted: Bool
        let promoted_from, notes, published_at, pub_date: String?
        let platforms: [String: Platform]
        struct Platform: Decodable { let url: String }
    }

    private static func matchesArchive(_ archive: String, channel: ReleaseChannel,
                                       version: String, build: String) -> Bool {
        let directory = "https://dl.dbxio.com/releases/\(channel.rawValue)/v\(version)"
        let path = "\(directory)/DBX_\(build)_arm64.app.tar.gz"
        return archive == path || archive == path + "?v=v" + version
    }

    // The stable path and the daily filename must agree on which release
    // was promoted. A link to a beta directory is still a sweep finding.
    static func isPromotedArchive(_ remote: RemoteVersion) -> Bool {
        guard remote.releaseChannel == .stable, remote.buildNamespace == .vendor,
              let version = remote.shortVersion, let build = remote.version,
              let archive = remote.downloadURL?.absoluteString,
              isDailyBuild(version: version, build: build) else { return false }
        return matchesArchive(archive, channel: .stable, version: version, build: build)
    }

    private static func isDailyBuild(version: String, build: String) -> Bool {
        build.hasPrefix(version + "-beta.") &&
            build.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]{8}\.[0-9]+/) != nil
    }

    // DBX lets users who select Beta switch from a native stable release
    // to a daily build of that base even though SemVer ranks it lower.
    // A promoted release already carries a daily version, so it cannot
    // take this shortcut and still compares by the actual shipped build.
    static func isBetaOptIn(installed: InstalledApp, remote: RemoteVersion) -> Bool {
        guard installed.bundleID == bundleID, installed.releaseChannel == .beta,
              remote.sourceName == VendorProbeSource.sourceName, remote.releaseChannel == .beta,
              remote.buildNamespace == .vendor,
              let current = installed.vendorBuildVersion, let target = remote.version else { return false }
        return isDailyBuild(version: current, build: target)
    }

    // Promotion keeps the tested beta binary. The stable version is the label
    // in the UI, while the embedded Tauri version identifies the signed bytes.
    static func offer(_ text: String, channel: ReleaseChannel, allowInstall: Bool) -> RemoteVersion? {
        guard let feed = try? JSONDecoder().decode(Manifest.self, from: Data(text.utf8)),
              feed.channel == channel.rawValue, feed.release_tag == "v" + feed.version,
              let archive = feed.platforms["darwin-aarch64"]?.url else { return nil }
        let build = feed.promoted_from ?? feed.version
        switch channel {
        case .stable:
            guard feed.is_promoted || feed.promoted_from == nil,
                  feed.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil,
                  build == feed.version || isDailyBuild(version: feed.version, build: build)
            else { return nil }
        case .beta:
            guard !feed.is_promoted, feed.promoted_from == nil,
                  feed.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]{8}\.[0-9]+/) != nil
            else { return nil }
        default: return nil
        }
        guard matchesArchive(archive, channel: channel, version: feed.version, build: build),
              let url = URL(string: archive) else { return nil }

        let page = URL(string: channel == .stable ? "\(releases)/tag/\(feed.release_tag)" : releases)
        let date = feed.published_at ?? feed.pub_date
        let fields = ReleaseDate.publishedFields(from: date)
        let notes = feed.notes.flatMap { $0.isEmpty ? nil : $0 }
        let log = notes.flatMap { GitHubMarkdownParser.parse(body: $0, version: feed.version, date: date) }
        return RemoteVersion(
            shortVersion: feed.version, version: build, buildNamespace: .vendor,
            downloadURL: allowInstall ? url : page, pageURL: page,
            sourceName: "Vendor", requiresManualInstaller: !allowInstall,
            vendorInstallerKind: allowInstall ? .tarGz : nil, requiresExactPackageVersion: true,
            releaseNotesHTML: log == nil ? notes : nil, structuredChangelog: log,
            publishedAt: fields.publishedAt, vendorDay: fields.vendorDay, releaseChannel: channel)
    }
}
