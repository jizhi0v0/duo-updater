import Foundation

enum RecordlyChannel {
    static func resolveCurrent(installedVersion: String?) -> ResolvedChannel {
        // The Experimental updates switch first shipped in 1.4.0-beta.1.
        if let installedVersion,
           VersionComparator.isNewer("1.4.0-beta.1", than: installedVersion) {
            return ResolvedChannel(channel: .stable)
        }
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Recordly/app-settings.json")
        guard (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: file) else { return resolve(settings: nil) }
        defer { try? handle.close() }
        let limit = 256 * 1024
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else {
            return resolve(settings: nil)
        }
        return resolve(settings: data)
    }

    static func resolve(settings data: Data?) -> ResolvedChannel {
        // Recordly tests the setting with JavaScript's === true.
        // JSONSerialization accepts trailing commas. Recordly reads UTF-8 and
        // uses JSON.parse, so skip complete strings when checking for them.
        guard let data, let text = String(data: data, encoding: .utf8),
              !text.contains("\0"), !Self.hasTrailingComma(text),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let flag = object["experimentalUpdatesEnabled"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue else {
            return ResolvedChannel(channel: .stable)
        }
        return ResolvedChannel(channel: .beta)
    }

    private static let stringsOrTrailingComma = try! NSRegularExpression(
        pattern: #""(?:[^"\\]|\\.)*"|(,[ \t\r\n]*[}\]])"#)

    private static func hasTrailingComma(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return stringsOrTrailingComma.matches(in: text, range: range)
            .contains { $0.range(at: 1).location != NSNotFound }
    }
}
