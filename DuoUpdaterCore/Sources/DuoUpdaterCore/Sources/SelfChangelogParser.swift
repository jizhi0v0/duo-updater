import Foundation

/// Reads the bare version headings in the authoring files and the dated,
/// bracketed headings in the published history. Historical prose retains
/// its paragraph layout, while categorized releases use the Markdown renderer.
public enum SelfChangelogParser {

    /// nil when the text carries no version section at all — a 404 body, an error
    /// page, or a file whose shape changed. The caller shows its own failure state
    /// rather than an empty list, which would read as "no releases".
    public static func parse(_ markdown: String, maxEntries: Int? = nil) -> Changelog? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?m)^##[ \t]+(?:(?<legacy>[0-9][0-9A-Za-z.\-]*)|\[(?<published>[0-9][0-9A-Za-z.\-]*)\](?: - (?<date>[0-9]{4}-[0-9]{2}-[0-9]{2}))?)[ \t]*$"#)
        else { return nil }

        let ns = markdown as NSString
        let headings = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        guard !headings.isEmpty else { return nil }

        var entries: [Changelog.Entry] = []
        for (i, heading) in headings.enumerated() {
            func capture(_ name: String) -> String? {
                let range = heading.range(withName: name)
                return range.location == NSNotFound ? nil : ns.substring(with: range)
            }
            guard let version = capture("published") ?? capture("legacy") else { continue }
            // Body runs from the end of this heading to the start of the next one,
            // or to the end of the file for the last (oldest) section.
            let start = heading.range.location + heading.range.length
            let end = i + 1 < headings.count ? headings[i + 1].range.location : ns.length
            let body = ns.substring(with: NSRange(location: start, length: end - start))

            let markdown = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let categorized = markdown.hasPrefix("### ")
            let items = categorized ? bullets(in: markdown) : paragraphs(in: body)
            guard !items.isEmpty else { continue }
            entries.append(Changelog.Entry(version: version, date: capture("date"), items: items,
                                          markdown: categorized ? markdown : nil))
            if let cap = maxEntries, entries.count >= cap { break }
        }
        guard !entries.isEmpty else { return nil }
        // `.markdown`: the bold lead sentence that opens every paragraph is the
        // whole readability of this file. Rendered as plain text it would show the
        // asterisks instead.
        return Changelog(entries: entries, itemSyntax: .markdown)
    }

    private static func bullets(in markdown: String) -> [String] {
        var items: [String] = []
        for line in markdown.split(whereSeparator: { $0.isNewline }) {
            if line.hasPrefix("- ") {
                items.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("  "), !items.isEmpty {
                items[items.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            }
        }
        return items
    }

    /// Blank-line-separated paragraphs, each collapsed onto one line. A paragraph
    /// wrapped across source lines is one item, not several — the wrapping is an
    /// artifact of editing the file, not of what it says.
    private static func paragraphs(in body: String) -> [String] {
        body
            .components(separatedBy: "\n\n")
            .map { block in
                block
                    .split(whereSeparator: { $0.isNewline })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }
}
