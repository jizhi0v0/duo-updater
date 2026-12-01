import Foundation

/// UpdaterHandler.setFeedURL replaces the packaged generic provider's base.
/// The legacy and production server lists are documented in the app audit.
struct AlibabaCloudClientFeed: Sendable {
    let url: URL
    let architecture: String
    let headers: [String: String]

    static let bundleID = "com.alibaba-cloud.client"

    static func needsRuntimeURL(_ app: InstalledApp, config: ElectronUpdateConfig) -> Bool {
        app.bundleID == bundleID && config.provider == "generic" && config.channel == "latest"
            && config.url == "https://aliyun-client-assist.oss-accelerate.aliyuncs.com/client/releases"
    }

    struct Options: Decodable {
        struct Updater: Decodable { let updaterServer: String? }
        struct General: Decodable {
            struct Language: Decodable { let current: String? }
            let language: Language?
        }
        let updater: Updater?
        let general: General?
    }

    static func resolve(for app: InstalledApp) -> Self? {
        guard app.releaseChannel == .stable, let version = app.shortVersion,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let optionsURL = support.appendingPathComponent("Alibaba Cloud Client/options.json")
        let options: Options?
        do {
            options = try JSONDecoder().decode(Options.self, from: Data(contentsOf: optionsURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            options = nil
        } catch { return nil }
        return resolve(version: version, options: options,
                       architectures: SignatureVerifier.executableArchitectures(ofAppAt: app.path),
                       country: Locale.current.region?.identifier ?? "")
    }

    static func resolve(version: String, options: Options?, architectures: Set<Int>, country: String) -> Self? {
        guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              VersionComparator.compare(version, "2.3.3") != .orderedAscending else { return nil }
        let arch: String
        if architectures.contains(NSBundleExecutableArchitectureARM64) { arch = "arm64" }
        else if architectures.contains(NSBundleExecutableArchitectureX86_64) { arch = "x64" }
        else { return nil }

        let legacy = VersionComparator.compare(version, "2.3.9") == .orderedAscending
        let host: String
        switch options?.updater?.updaterServer ?? "Shanghai" {
        case "Shanghai": host = "aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com"
        case "Beijing": host = "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com"
        default:
            host = legacy ? "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com"
                          : "aliyun-client-assist.oss-accelerate.aliyuncs.com"
        }
        let selected = options?.general?.language?.current ?? ""
        let language = selected.isEmpty ? (["CN", "ZH"].contains(country.uppercased()) ? "cn" : "en") : selected
        guard ["en", "cn"].contains(language) else { return nil }
        let base = legacy ? "client/beta" : "client"
        guard let url = URL(string: "https://\(host)/\(base)/releases/darwin/\(arch)/\(language)/latest-mac.yml")
        else { return nil }
        return Self(url: url, architecture: arch, headers: ["Referer": "cloud-assist/\(version)"])
    }
}
