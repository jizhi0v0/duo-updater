import Foundation

/// Shared roots for direct children. Providers use published command names.
/// Passive signature matches use the same roots without adding provider paths.
enum CLIScanFolders {
    @TaskLocal static var configuredFolders: [String]?

    static var folders: [String] {
        if let configuredFolders { return configuredFolders }
        guard !DuoStateDirectory.isTestProcess else { return [] }
        // Settings writes to the app's standard defaults. Foundation rejects
        // opening the current bundle ID as a suite, so only duo needs a suite.
        let appID = "com.duoupdater.app"
        let defaults = Bundle.main.bundleIdentifier == appID ? UserDefaults.standard : UserDefaults(suiteName: appID)
        let custom = defaults?.stringArray(forKey: "CustomScanPaths") ?? []
        return AppScanner.defaultLocations.map(\.path) + custom
    }

    /// These scanners already deduplicate by resolved executable and prefer a replaceable direct copy.
    static func paths(for name: String, including defaults: [String]) -> [String] {
        defaults + candidates(name).filter { !defaults.contains($0) }
    }

    static func candidates(_ name: String, excluding defaults: [String] = [], allowAppTarget: Bool = false) -> [String] {
        var seen = Set(defaults.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        var paths: [String] = []
        for folder in folders {
            guard folder.hasPrefix("/") else { continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name).standardizedFileURL
            let resolved = url.resolvingSymlinksInPath().path
            guard FileManager.default.isExecutableFile(atPath: url.path),
                  (try? URL(fileURLWithPath: resolved).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  !URL(fileURLWithPath: resolved).pathComponents.contains("Caskroom"),
                  allowAppTarget || (!MiseScanner.isOwnedElsewhere(resolved) && !FlyctlScanner.isOtherOwner(resolved)) else { continue }
            if seen.insert(resolved).inserted {
                paths.append(url.path)
            } else if url.path == resolved, let index = paths.firstIndex(where: {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == resolved
            }) {
                paths[index] = url.path
            }
        }
        return paths
    }
}
