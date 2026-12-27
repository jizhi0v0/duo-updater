import Foundation
import SQLite3

enum DBXChannel {
    static let dataProtectionReason =
        "DBX needs a writable app and folder with its data outside the app. Check permissions and the DBX data location"

    private static var dataDirectory: URL? {
        if let custom = ProcessInfo.processInfo.environment["DBX_DATA_DIR"], !custom.isEmpty {
            guard custom.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appending(path: com_dbx_app.bundleID)
    }

    static func canReplaceBundle(_ bundle: URL, directory: URL? = dataDirectory) -> Bool {
        // The administrator panel would open after the final user-side check.
        guard let directory, !InPlaceSwap.needsElevatedReplace(target: bundle) else { return false }
        return OneClickGate.dataIsOutsideBundle(bundle, directory: directory, database: "dbx.db")
    }

    static func replacementRefusal(at target: URL) -> OneClickGateRegistry.Withheld {
        .init(appName: target.deletingPathExtension().lastPathComponent, reason: dataProtectionReason)
    }

    static func resolve(installedVersion: String?) -> ReleaseChannel {
        // Earlier releases had no channel selector or editor_settings record.
        if let installedVersion, DBXBuild.predatesDailyBuilds(installedVersion) { return .stable }
        guard let directory = dataDirectory else { return .undetermined }
        return channel(in: directory.appending(path: "dbx.db"))
    }

    static func channel(in database: URL) -> ReleaseChannel {
        var info = stat()
        guard lstat(database.path, &info) == 0 else {
            return errno == ENOENT ? .stable : .undetermined
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .undetermined }

        // A read-only SQLite open can create a WAL and shared-memory file.
        // Avoid that on an idle database. With a live writer the committed
        // preference may only be in the WAL, so use SQLite's normal reader.
        let wal = database.path + "-wal"
        let live = lstat(wal, &info) == 0
        if live {
            guard info.st_mode & S_IFMT == S_IFREG,
                  lstat(database.path + "-shm", &info) == 0, info.st_mode & S_IFMT == S_IFREG
            else { return .undetermined }
        } else if errno != ENOENT { return .undetermined }
        // NOFOLLOW also rejects symlinked ancestors, including macOS's /var.
        // Resolve the directory only. The database itself must stay a regular file.
        guard let parent = realpath(database.deletingLastPathComponent().path, nil) else { return .undetermined }
        defer { free(parent) }
        let file = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent(database.lastPathComponent)
        let uri = file.absoluteString + (live ? "" : "?immutable=1")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else { return .undetermined }
        sqlite3_busy_timeout(db, 50)
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 4 << 20)
        sqlite3_progress_handler(db, 10_000, { _ in 1 }, nil)

        // Project only this preference. The database also stores user data.
        let sql = """
            SELECT CASE
              WHEN json_valid(value_json) IS NOT 1 OR json_type(value_json) != 'object' THEN -1
              WHEN json_type(value_json, '$.updateChannel') IS NULL THEN 0
              WHEN json_extract(value_json, '$.updateChannel') = 'stable' THEN 0
              WHEN json_extract(value_json, '$.updateChannel') = 'beta' THEN 1
              ELSE -1 END
            FROM app_state WHERE key = 'editor_settings'
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v3(db, sql, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil) == SQLITE_OK
        else { return .undetermined }
        let result = sqlite3_step(statement)
        if !live, lstat(wal, &info) == 0 || errno != ENOENT { return .undetermined }
        switch result {
        case SQLITE_DONE: return .stable
        case SQLITE_ROW:
            switch sqlite3_column_int(statement, 0) {
            case 0: return .stable
            case 1: return .beta
            default: return .undetermined
            }
        default: return .undetermined
        }
    }
}
