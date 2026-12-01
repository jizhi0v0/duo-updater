import Darwin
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

    struct Options {
        let server: String?
        let language: String?

        /// The client stats options.json before loading it. Its hotkey migration
        /// runs before saved settings are merged and requires a hotkeys object.
        static func read(from url: URL) -> Self? {
            let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_size > 0, info.st_size <= 1024 * 1024,
                  let data = try? file.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hotkeys = object["hotkeys"] as? [String: Any],
                  hotkeys.values.allSatisfy(canMigrateHotkey)
            else { return nil }
            let updater = object["updater"] as? [String: Any]
            let general = object["general"] as? [String: Any]
            let language = general?["language"] as? [String: Any]
            return Self(server: updater?["updaterServer"] as? String, language: language?["current"] as? String)
        }

        /// The strict-mode migration assigns `enabled` to every truthy entry
        /// that lacks it. Assignment throws on a truthy JSON primitive.
        private static func canMigrateHotkey(_ value: Any) -> Bool {
            if let text = value as? String { return text.isEmpty }
            if let number = value as? NSNumber { return number.doubleValue == 0 }
            return true
        }
    }

    static func resolve(for app: InstalledApp) -> Self? {
        guard app.releaseChannel == .stable, let version = app.shortVersion,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let optionsURL = support.appendingPathComponent("Alibaba Cloud Client/options.json")
        return resolve(version: version, options: Options.read(from: optionsURL),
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
        switch options?.server ?? "Shanghai" {
        case "Shanghai": host = "aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com"
        case "Beijing": host = "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com"
        default:
            host = legacy ? "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com"
                          : "aliyun-client-assist.oss-accelerate.aliyuncs.com"
        }
        let selected = options?.language ?? ""
        let language = selected.isEmpty ? (["CN", "ZH"].contains(country.uppercased()) ? "cn" : "en") : selected
        guard ["en", "cn"].contains(language) else { return nil }
        let base = legacy ? "client/beta" : "client"
        guard let url = URL(string: "https://\(host)/\(base)/releases/darwin/\(arch)/\(language)/latest-mac.yml")
        else { return nil }
        return Self(url: url, architecture: arch, headers: ["Referer": "cloud-assist/\(version)"])
    }
}
