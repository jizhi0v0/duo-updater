import Darwin
import Foundation

enum LocalCargoManifest {
    // Scans run on every refresh and the tracker can point outside CARGO_HOME.
    static func read(path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= 256 * 1024,
              let data = try? file.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
        else { return nil }
        return data
    }

    /// Read only explicit fields of [package]. Inherited workspace fields and
    /// multiline values before or within the table cannot establish identity here.
    static func repository(in data: Data, package: String) -> NpmChangelog.Repository? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var inPackage = false
        var name: String?
        var repository: String?
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if line.isEmpty || line.hasPrefix("#") { continue }
            if inPackage, line.hasPrefix("[") { break }
            if line.contains("\"\"\"") || line.contains("'''") { return nil }
            if !inPackage {
                inPackage = line.wholeMatch(of: /\[package\][ \t]*(?:#.*)?/) != nil
                continue
            }
            if let field = line.wholeMatch(of: /(name|repository)[ \t]*=[ \t]*(?:"([^"\\]+)"|'([^']+)')[ \t]*(?:#.*)?/) {
                guard let value = field.2 ?? field.3 else { return nil }
                if field.1 == "name" {
                    guard name == nil else { return nil }
                    name = String(value)
                } else {
                    guard repository == nil else { return nil }
                    repository = String(value)
                }
            } else {
                // An array or inline table can continue on later lines. Ignore
                // only complete single-line values; their contents may quote brackets.
                let syntax = line.replacing(/"(?:\\.|[^"\\])*"|'[^']*'|#.*/, with: "")
                guard !syntax.contains(/["']/),
                      syntax.count(of: "[") == syntax.count(of: "]"),
                      syntax.count(of: "{") == syntax.count(of: "}") else { return nil }
            }
        }
        guard name == package, let repository,
              repository.wholeMatch(of: /https:\/\/github\.com\/[A-Za-z0-9][A-Za-z0-9-]*\/[A-Za-z0-9][A-Za-z0-9._-]*\/?/) != nil
        else { return nil }
        return NpmChangelog.gitHubRepository(repository.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
}
