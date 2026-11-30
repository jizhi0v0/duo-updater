import Foundation

/// QEMU publishes release highlights on its blog and patch notes as stable
/// release announcements. The tarball timestamp locates the announcement;
/// the announcement itself must name the exact requested release.
struct BrewQEMUChangelog {
    private static let blogFeed = URL(string: "https://www.qemu.org/feed.xml")!
    static let downloads = URL(string: "https://www.qemu.org/download/#source")!
    let version: String
    let archive: URL
    private let isPatch: Bool

    init?(version: String) {
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+){2,3}/) != nil else { return nil }
        self.version = version
        isPatch = version.split(separator: ".").dropFirst(2).contains { Int($0) != 0 }
        archive = URL(string: "https://download.qemu.org/qemu-\(version).tar.xz")!
    }

    func release(session: URLSession) async -> FormulaRelease {
        let fallback = FormulaRelease(changelog: nil, pageURL: Self.downloads)
        var triedBlogPage: URL?
        if !isPatch,
           let (feed, _) = await response(Self.blogFeed, session: session),
           let page = blogPage(in: String(decoding: feed, as: UTF8.self)) {
            triedBlogPage = page
            if let release = await blogRelease(page, session: session) { return release }
        }

        guard !Task.isCancelled,
              let (_, head) = await response(archive, method: "HEAD", session: session),
              let timestamp = ReleaseDate.publishedFields(from: head.value(forHTTPHeaderField: "Last-Modified")).publishedAt
        else { return fallback }

        if !isPatch {
            // The feed is recent. Older release posts can appear a day after
            // the archive was staged.
            let slug = version.replacingOccurrences(of: ".", with: "-")
            let style = Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)
            for day in [timestamp, timestamp.addingTimeInterval(86_400)] {
                guard !Task.isCancelled else { return fallback }
                let path = day.formatted(style).replacingOccurrences(of: "-", with: "/")
                let page = URL(string: "https://www.qemu.org/\(path)/qemu-\(slug)/")!
                if page != triedBlogPage, let result = await blogRelease(page, session: session) { return result }
            }
            return fallback
        }

        // An announcement can reach the archive on the day after the tarball.
        // Probe the adjacent month only if that day crosses the month boundary.
        let months = Self.archiveMonths(timestamp)
        for month in months {
            guard !Task.isCancelled else { return fallback }
            let index = URL(string: "https://lists.nongnu.org/archive/html/qemu-stable/\(month)/")!
            guard let (data, _) = await response(index, session: session),
                  let message = messageFilename(in: String(decoding: data, as: UTF8.self))
            else { continue }
            let page = index.appendingPathComponent(message)
            guard let (mail, _) = await response(page, session: session) else {
                return FormulaRelease(changelog: nil, pageURL: page)
            }
            let changelog = await offCooperativePool {
                announcementNotes(String(decoding: mail, as: UTF8.self))
            }
            return FormulaRelease(changelog: changelog, pageURL: page)
        }
        return fallback
    }

    static func archiveMonths(_ date: Date) -> [String] {
        let style = Date.ISO8601FormatStyle().year().month().dateSeparator(.dash)
        let month = date.formatted(style)
        let tomorrow = date.addingTimeInterval(86_400).formatted(style)
        return month == tomorrow ? [month] : [month, tomorrow]
    }

    private var subject: String {
        #"\[ANNOUNCE\][ \t]+QEMU v?"# + NSRegularExpression.escapedPattern(for: version) + #" Stable released"#
    }

    func messageFilename(in index: String) -> String? {
        let pattern = #"(?i)<a\b[^>]*\bhref="(msg[0-9]+\.html)"[^>]*>\s*"# + subject + #"\s*</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: index, range: NSRange(index.startIndex..., in: index)),
              let filename = Range(match.range(at: 1), in: index)
        else { return nil }
        return String(index[filename])
    }

    func announcementNotes(_ html: String) -> Changelog? {
        parse(html, entry: #"(?mi)<h2\b[^>]*>\s*"# + subject
            + #"\s*</h2>.*?<pre\b[^>]*>.*?^Changelog \([^\r\n]*\):[ \t]*\r?$\n(?<body>.*?)(?=</pre>)"#,
            items: [#"(?m)^[0-9a-f]{7,40}(?: [0-9a-f]{7,40})? [^\r\n]+:[ \t]*\r?$\n"#
                + #"[ \t]+(?!Update version for )(?<item>\S[^\r\n]*(?:\r?\n(?![0-9a-f]{7,40} |[ \t]*\r?$)[^\r\n]+)*)"#])
    }

    func blogPage(in feed: String) -> URL? {
        let slug = version.replacingOccurrences(of: ".", with: "-")
        let pattern = #"<id>(/[0-9]{4}/[0-9]{2}/[0-9]{2}/qemu-"# + slug + #")/?</id>"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: feed, range: NSRange(feed.startIndex..., in: feed)),
              let path = Range(match.range(at: 1), in: feed)
        else { return nil }
        return URL(string: "https://www.qemu.org" + feed[path] + "/")
    }

    private func blogRelease(_ page: URL, session: URLSession) async -> FormulaRelease? {
        guard let (data, _) = await response(page, session: session),
              let changelog = await offCooperativePool({ blogNotes(String(decoding: data, as: UTF8.self)) })
        else { return nil }
        return FormulaRelease(changelog: changelog, pageURL: page)
    }

    func blogNotes(_ html: String) -> Changelog? {
        let exact = NSRegularExpression.escapedPattern(for: version)
        return parse(html, entry: #"<h1\b[^>]*>\s*QEMU version "# + exact
            + #"\s+released\s*</h1>\s*<div class="posted">(?<date>[^<]+)</div>"#
            + #".*?<p>Highlights include:</p>\s*<ul\b[^>]*>(?<body>.*?)</ul>"#,
            items: [#"<li\b[^>]*>(?<item>.*?)</li>"#])
    }

    private func parse(_ html: String, entry: String, items: [String]) -> Changelog? {
        let recipe = ChangelogRecipe(
            bundleID: "qemu", source: Self.downloads, entryPattern: entry, itemPatterns: items,
            maxEntries: 1, versionFromTemplate: true)
        let normalized = html.replacingOccurrences(of: "\r\n", with: "\n")
        return ChangelogExtractor.extract(from: normalized, using: recipe, version: version)
    }

    private func response(
        _ url: URL, method: String = "GET", session: URLSession
    ) async -> (Data, HTTPURLResponse)? {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.countedData(for: request, purpose: .changelog),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return (data, http)
    }
}
