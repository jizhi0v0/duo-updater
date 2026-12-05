import Foundation
import SQLite3

enum WoxChannel {
    static let portableDataPath = "Contents/MacOS/wox-user"
    static let dataProtectionReason =
        "Wox data may be inside this app bundle. Move or back up your Wox data before replacing the app"

    static func resolveCurrent(bundleURL: URL?, installedVersion: String?) -> ResolvedChannel {
        if let installedVersion, VersionComparator.isNewer("2.1.2-beta.1", than: installedVersion) {
            return ResolvedChannel(channel: .stable)
        }
        let portable = bundleURL?.appendingPathComponent(portableDataPath, isDirectory: true)
        var isDirectory: ObjCBool = false
        if let portable, FileManager.default.fileExists(atPath: portable.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return ResolvedChannel(channel: channel(in: portable.appendingPathComponent("wox.db")))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let directory = configuredDataDirectory(home: home) else {
            return ResolvedChannel(channel: .undetermined)
        }
        return ResolvedChannel(channel: channel(in: directory.appendingPathComponent("wox.db")))
    }

    private static func configuredDataDirectory(home: URL) -> URL? {
        let base = home.appendingPathComponent(".wox", isDirectory: true)
        let location = base.appendingPathComponent(".userdata.location")
        do {
            guard let bytes = try ChannelBinding.readSmallPreferenceFile(at: location, limit: 4096) else {
                return base.appendingPathComponent("wox-user", isDirectory: true)
            }
            guard let path = String(data: bytes, encoding: .utf8) else { return nil }
            let expanded = NSString(string: path.replacingOccurrences(of: "\n", with: "")).expandingTildeInPath
            guard expanded.hasPrefix("/"), !expanded.contains("\0") else { return nil }
            return URL(fileURLWithPath: expanded, isDirectory: true)
        } catch {
            return nil
        }
    }

    static func canReplaceBundle(
        _ bundle: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        // A dangling link can become live again. Leave any portable entry alone.
        let portable = bundle.appendingPathComponent(portableDataPath)
        var info = stat()
        guard lstat(portable.path, &info) == -1, errno == ENOENT,
              let directory = configuredDataDirectory(home: home) else { return false }
        let bundlePaths = [bundle.standardizedFileURL.path, bundle.resolvingSymlinksInPath().path]
        let locations = [directory, directory.appendingPathComponent("wox.db")]
        let resolvedLocations = locations.map { $0.resolvingSymlinksInPath() }
        let dataPaths = locations.map { $0.standardizedFileURL.path } + resolvedLocations.map(\.path)
        guard !bundlePaths.contains(where: { path in
            dataPaths.contains { $0 == path || $0.hasPrefix(path + "/") }
        }) else { return false }

        // APFS firmlinks can expose the same directory via two paths even
        // after symlink resolution. Compare filesystem identities as well.
        var bundleInfo = stat()
        guard stat(bundle.path, &bundleInfo) == 0 else { return false }
        for var ancestor in resolvedLocations {
            while ancestor.path != "/" {
                if stat(ancestor.path, &info) == 0 {
                    if info.st_dev == bundleInfo.st_dev, info.st_ino == bundleInfo.st_ino { return false }
                } else if errno != ENOENT, errno != ENOTDIR {
                    return false
                }
                ancestor.deleteLastPathComponent()
            }
        }
        return true
    }

    static func channel(in database: URL) -> ReleaseChannel {
        var info = stat()
        if lstat(database.path, &info) == -1 {
            return errno == ENOENT ? .stable : .undetermined
        }
        guard stat(database.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return .undetermined
        }
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return .undetermined
        }
        // Wox uses a primary-key lookup. Bound the work of arbitrary schemas
        // and allow a short retry while Wox is writing its own settings.
        sqlite3_busy_timeout(connection, 50)
        sqlite3_progress_handler(connection, 10_000, { _ in 1 }, nil)
        var statement: OpaquePointer?
        let sql = """
            SELECT value FROM wox_settings WHERE key = 'ReleaseChannel'
            AND EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'wox_settings')
            """
        guard sqlite3_prepare_v3(connection, sql, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil) == SQLITE_OK else {
            return .undetermined
        }
        defer { sqlite3_finalize(statement) }
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return .stable
        case SQLITE_ROW:
            guard let value = sqlite3_column_text(statement, 0),
                  sqlite3_column_bytes(statement, 0) == 4 else { return .stable }
            return String(cString: value) == "beta" ? .beta : .stable
        default: return .undetermined
        }
    }
}
