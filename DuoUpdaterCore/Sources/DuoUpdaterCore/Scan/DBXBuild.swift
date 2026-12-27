import Foundation

/// DBX promotes a daily build without rebuilding it. Both plist versions
/// can be the numeric base even when two copies are different daily builds.
public enum DBXBuild {
    public static let bundleID = "com.dbx.app"

    static func predatesDailyBuilds(_ version: String) -> Bool {
        VersionComparator.isNewer("0.6.63-beta.20261101.1", than: version)
    }

    public static func version(in bundle: URL, bundleID: String?, plistVersion: String?) -> String? {
        guard bundleID == Self.bundleID, let plistVersion else { return nil }
        // Releases before the daily channel and older builds with the full
        // suffix already expose an unambiguous comparison key.
        if plistVersion.contains("-beta.") || predatesDailyBuilds(plistVersion) {
            return plistVersion
        }
        let binary = bundle.appending(path: "Contents/MacOS/dbx")
        var info = stat()
        guard lstat(binary.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let section = MachOImports.loadCommands(at: binary)?.section("__TEXT", "__const"),
              let version = embeddedVersion(in: binary, section: section.range),
              version.split(separator: "-").first == Substring(plistVersion) else { return nil }
        return version
    }

    // Search just the constant section, retaining enough bytes across chunks
    // to read the preceding fields from the bundled Tauri configuration.
    static func embeddedVersion(in binary: URL, section: MachOImports.FileRange) -> String? {
        let window = 192
        var marker = ExecutableBytes.MarkerSearch(marker: Data(#""com.dbx.app""#.utf8), before: window)
        var versions = Set<String>()
        let readable = ExecutableBytes.readSection(section, of: binary, overlap: marker.overlap) { bytes, carried in
            marker.feed(bytes, carried: carried) { at in
                let prefix = String(decoding: bytes[max(0, at - window)..<at], as: UTF8.self)
                if let match = prefix.firstMatch(of: /"productName"\s*:\s*"DBX"\s*,\s*"version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+(?:-beta\.[0-9]{8}\.[0-9]+)?)"\s*,\s*"identifier"\s*:\s*$/) {
                    versions.insert(String(match.1))
                }
                return true
            }
        }
        return readable && versions.count == 1 ? versions.first : nil
    }
}
