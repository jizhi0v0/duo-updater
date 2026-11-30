import Foundation
import Synchronization

enum BrewSocatChangelog {
    private static let origin = "https://sources.debian.org"
    static let index = URL(string: origin + "/api/src/socat/")!
    private static let packagePage = URL(string: origin + "/src/socat/")!
    private static let compressedLimit = 2 * 1024 * 1024
    private static let archiveLimit = 8 * 1024 * 1024
    private static let notesLimit = 512 * 1024
    // Alpine retains older Homebrew releases in their stable series after edge drops them.
    private static let retainedArchives = ["1.8.1.1": "v3.24", "1.8.0.1": "v3.21"]

    private struct Package: Decodable {
        struct Version: Decodable {
            let area: String
            let version: String
        }

        let package: String
        let versions: [Version]
    }

    static func release(version: String, session: URLSession) async -> FormulaRelease {
        let fallback = FormulaRelease(changelog: nil, pageURL: packagePage)
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil,
              let data = await fetch(index, session: session),
              let catalog = try? JSONDecoder().decode(Package.self, from: data),
              catalog.package == "socat",
              !Task.isCancelled
        else { return fallback }

        let source: URL
        let page: URL
        let notes: Data?
        if let revision = debianVersion(for: version, in: catalog) {
            // Later versions can relabel old entries. Fetch the file packaged
            // for this exact upstream version.
            source = URL(string: origin + "/data/main/s/socat/\(revision)/CHANGES")!
            page = URL(string: origin + "/src/socat/\(revision)/CHANGES/")!
            notes = await fetch(source, session: session)
        } else {
            // Homebrew's upstream tarball mirror.
            let directory = retainedArchives[version, default: "edge"]
            source = URL(string: "https://distfiles.alpinelinux.org/distfiles/\(directory)/socat-\(version).tar.gz")!
            page = URL(string: "https://repo.or.cz/socat.git/blob/refs/tags/tag-\(version):/CHANGES")!
            notes = await archiveChanges(source, version: version, session: session)
        }
        guard let notes else { return fallback }
        let changelog = await offCooperativePool {
            parse(String(decoding: notes, as: UTF8.self), version: version, source: source)
        }
        guard let changelog else { return fallback }
        return FormulaRelease(changelog: changelog, pageURL: page)
    }

    private static func debianVersion(for version: String, in catalog: Package) -> String? {
        let prefix = version + "-"
        return catalog.versions.first { row in
            row.area == "main" && row.version.hasPrefix(prefix)
                && row.version.dropFirst(prefix.count).wholeMatch(of: /[0-9][A-Za-z0-9.+~]*/) != nil
        }?.version
    }

    private static func fetch(_ url: URL, session: URLSession) async -> Data? {
        guard let (data, response) = try? await session.countedData(for: request(url), purpose: .changelog),
              isExactSuccess(response, url: url)
        else { return nil }
        return data
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.timeoutInterval = 15
        request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")
        return SameSite.confine(request)
    }

    private static func isExactSuccess(_ response: URLResponse, url: URL) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return http.url == url && (200..<300).contains(http.statusCode)
    }

    private static func archiveChanges(_ url: URL, version: String, session: URLSession) async -> Data? {
        guard let (bytes, response) = try? await session.countedBytes(for: request(url), purpose: .changelog),
              isExactSuccess(response, url: url),
              response.expectedContentLength <= Int64(compressedLimit)
        else { return nil }

        var compressed = Data()
        do {
            for try await byte in bytes {
                guard compressed.count < compressedLimit else { return nil }
                compressed.append(byte)
            }
        } catch {
            return nil
        }
        guard !Task.isCancelled,
              let tar = await offCooperativePool({ [compressed] in
                  GzipDecode.decompress(compressed, limit: archiveLimit)
              })
        else { return nil }

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuoUpdater-socat-\(UUID().uuidString)", isDirectory: true)
        guard await offCooperativePool({
            (try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)) != nil
        }) else { return nil }
        defer { await removeItemOffCooperativePool(at: scratch) }
        let archive = scratch.appendingPathComponent("source.tar")
        guard await offCooperativePool({ (try? tar.write(to: archive)) != nil }) else { return nil }

        // Read a single member to stdout, with no extracted files. Give tar a
        // file rather than a large stdin pipe it might close before reading.
        // A sparse member can expand beyond the tar file's size.
        let notes = Mutex<Data?>(Data())
        let outcome = try? await ChildProcess.run(
            "/usr/bin/tar", ["-xqOf", archive.path, "--", "socat-\(version)/CHANGES"],
            workingDirectory: scratch, standardOutput: .discard, standardError: .discard,
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(12)),
            onCancel: .terminateChild,
            onOutputChunk: { chunk in
                notes.withLock { buffer in
                    guard let count = buffer?.count, chunk.count <= notesLimit - count else {
                        buffer = nil
                        return
                    }
                    buffer?.append(chunk)
                }
            })
        guard let outcome, outcome.succeeded, !outcome.timedOut else { return nil }
        return notes.withLock { $0 }
    }

    private static func parse(_ text: String, version: String, source: URL) -> Changelog? {
        let exact = NSRegularExpression.escapedPattern(for: version)
        let heading = #"#{3,}[ \t]+V[ \t]+"#
        let recipe = ChangelogRecipe(
            bundleID: "socat", source: source,
            entryPattern: #"(?m)^\uFEFF?"# + heading + exact + #":?[ \t]*\r?\n(?<body>.*?)(?=^"# + heading + #"|\z)"#,
            itemPatterns: [#"(?m)^[ \t]+(?<item>\S[^\r\n]*(?:\r?\n[ \t]+\S[^\r\n]*)*)"#],
            stripTags: false, decodeEntities: false, maxEntries: 1, versionFromTemplate: true,
            headingPattern: #"(?m)^(?<heading>[A-Za-z][A-Za-z &/-]*):[ \t]*(?=\r?\n|\z)"#)
        return ChangelogExtractor.extract(from: text, using: recipe, version: version)
    }
}
