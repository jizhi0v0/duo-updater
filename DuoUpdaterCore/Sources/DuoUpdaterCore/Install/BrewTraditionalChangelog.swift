import Foundation

extension BrewCLIChangelog {
    func traditionalDocument(version: String, exact: String) -> BrewChangelogDocument? {
        switch self {
        case .glib, .gdkPixbuf, .pango:
            return gnomeDocument(version: version, exact: exact)
        case .librsvg:
            return librsvgDocument(version: version, exact: exact)
        case .wget:
            let source = "https://cgit.git.savannah.gnu.org/cgit/wget.git"
            return recipe(
                source + "/plain/NEWS?h=v\(version)", page: source + "/tree/NEWS?h=v\(version)", version: version,
                like: #"(?m)^\*[ \t]+(?:Noteworthy changes in release|Changes in Wget)[ \t]+"# + exact
                    + #"(?:[ \t]+\((?<date>[0-9-]+)\))?(?:[ \t]+\[[^\]\r\n]+\])?[ \t]*\r?\n"#
                    + #"(?<body>.*?)(?=^\*[ \t]+|\z)"#,
                items: [#"(?m)^\*\*[ \t]+(?<item>\S[^\r\n]*(?:\r?\n[ \t]+\S[^\r\n]*)*)"#],
                html: false, notFound: source + "/tree/NEWS")
        case .potrace:
            let date = #"[A-Za-z]+[ \t]+[0-9]{1,2},[ \t]+[0-9]{4}"#
            return recipe(
                "https://potrace.sourceforge.net/NEWS", version: version,
                like: #"(?m)^(?<date>"# + date + #"):[ \t]+Release[ \t]+"# + exact + #"[ \t]*\r?\n"#
                    + #"(?<body>.*?)(?=^"# + date + #":[ \t]+Release[ \t]+|\z)"#,
                items: [#"(?m)^[ \t]+(?<item>\S[^\r\n]*(?:\r?\n[ \t]+\S[^\r\n]*)*)"#], html: false)
        case .automake:
            let source = "https://cgit.git.savannah.gnu.org/cgit/automake.git"
            return recipe(
                source + "/plain/NEWS?h=v\(version)", page: source + "/tree/NEWS?h=v\(version)", version: version,
                like: #"(?m)^New in "# + exact + #"(?:[ \t]+\((?<date>[0-9-]+)\))?:[ \t]*\r?\n"#
                    + #"(?<body>.*?)(?=^~{3,}[ \t]*\r?$|^New in |\z)"#,
                items: [#"(?m)^  -[ \t]+(?<item>\S[^\r\n]*(?:\r?\n(?:[ \t]*\r?\n)* {4,}\S[^\r\n]*)*)"#],
                headings: #"(?m)^\*[ \t]+(?<heading>\S[^\r\n]*)"#,
                html: false, notFound: source + "/tree/NEWS")
        case .poppler:
            let source = "https://gitlab.freedesktop.org/poppler/poppler/-/"
            let file = "poppler-\(version)/NEWS"
            return recipe(
                source + "raw/" + file, page: source + "blob/" + file, version: version,
                like: #"(?m)^Release[ \t]+"# + exact + #":[ \t]*\r?\n(?<body>.*?)(?=^Release[ \t]+|\z)"#,
                items: [#"(?m)^[ \t]+\*[ \t]+(?<item>\S[^\r\n]*(?:\r?\n(?: {10,}|\t{2,})\S[^\r\n]*)*)"#],
                headings: #"(?m)^[ \t]+(?<heading>[^\s*:][^:\r\n]*):[ \t]*(?=\r?\n[ \t]+\*[ \t])"#,
                html: false, notFound: "https://poppler.freedesktop.org/releases.html")
        case .iperf:
            return iperfDocument(version: version, exact: exact)
        case .inetutils:
            return inetutilsDocument(version: version, exact: exact)
        default:
            return nil
        }
    }

    private func inetutilsDocument(version: String, exact: String) -> BrewChangelogDocument {
        let source = "https://cgit.git.savannah.gnu.org/cgit/inetutils.git"
        let homepage = "https://www.gnu.org/software/inetutils/"
        if version.hasPrefix("1.") {
            let tag = "?h=inetutils-" + version.replacingOccurrences(of: ".", with: "_")
            let document = recipe(
                source + "/plain/NEWS" + tag, page: source + "/tree/NEWS" + tag, version: version,
                like: #"(?m)^(?<date>[A-Za-z]+[ \t]+[0-9]{1,2},[ \t]+[0-9]{4})[ \t]*\r?\nVersion "#
                    + exact + #":[ \t]*\r?\n(?<body>[^\x0c]*)"#,
                items: [#"(?m)^(?:\*[ \t]+|[ \t]*)(?<item>[^\s*].*?)(?=^\*[ \t]+|\z)"#],
                html: false, notFound: homepage)
            return BrewChangelogDocument(source: document.source, page: document.page, notFoundPage: document.notFoundPage) { text in
                // A starred item owns its following paragraphs and examples,
                // up to the next star, which can be a standalone change.
                let normalized = text.replacing(/(?m)^(\*[ \t]+[^\r\n]+)\R[ \t]*\R(?=[ \t]*[^\s*])/) {
                    "\($0.output.1): "
                }
                return document.parse(normalized)
            }
        }
        // Starting with 2.7, NEWS points to NEWS.md. The historical sections
        // in that file still use the original GNU NEWS heading markers.
        let file = version.compare("2.7", options: .numeric) == .orderedAscending ? "NEWS" : "NEWS.md"
        let tag = "?h=v\(version)"
        let releaseHeading = #"^[#*][ \t]+Noteworthy changes in release[ \t]+"#
        let document = recipe(
            source + "/plain/" + file + tag, page: source + "/tree/" + file + tag, version: version,
            like: "(?m)" + releaseHeading + exact
                + #"[ \t]+\((?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})\)(?:[ \t]+\[[^\]\r\n]+\])?[ \t]*\r?\n"#
                + "(?<body>.*?)(?=" + releaseHeading + #"|\z)"#,
            items: [#"(?m)^\*\*[ \t]+(?<item>\S.*?)(?=^\*{1,3}[ \t]+|\z)"#],
            headings: #"(?m)^\*[ \t]+(?<heading>\S[^\r\n]*)"#,
            html: false, notFound: homepage)

        return BrewChangelogDocument(source: document.source, page: document.page, notFoundPage: document.notFoundPage) { text in
            let normalized: String
            switch version {
            case "2.0":
                // This archive repeats the bullet marker on wrapped lines.
                normalized = text.replacing(/(?m)^(\*\*[ \t]+[^\r\n]+)\R\*\*[ \t]+/) { "\($0.output.1) " }
            case "2.2":
                // Adjacent component names share the paragraph that follows.
                normalized = text.replacing(/(?m)^(\*\*[ \t]+[a-z][a-z0-9-]*)\R\*\*[ \t]+([a-z][a-z0-9-]*)[ \t]*$/) {
                    "\($0.output.1), \($0.output.2):"
                }
            default:
                normalized = text
            }
            // A double-star component can contain triple-star subitems.
            // Put its name on those items so the next top-level note stands alone.
            let flattened = normalized.replacing(
                /(?ms)^\*\*[ \t]+([^\r\n]+)(?:\R[ \t]*)*\R(?=\*\*\*[ \t]+)(.*?)(?=^(?:\*{1,2}|#)[ \t]+|\z)/
            ) { group in
                group.output.2.replacing(/(?m)^\*\*\*[ \t]+/) { _ in "** \(group.output.1): " }
            }
            return document.parse(flattened)
        }
    }

    private var gnomeArchive: String { "https://download.gnome.org/sources/\(rawValue)/" }

    private func gnomeNews(_ version: String) -> String {
        let series = version.split(separator: ".").prefix(2).joined(separator: ".")
        return gnomeArchive + "\(series)/\(rawValue)-\(version).news"
    }

    private func gnomeDocument(version: String, exact: String) -> BrewChangelogDocument {
        // Pango published 1.58.1's notes in the 1.58.2 archive, together with
        // the explicit "No changes" entry for 1.58.2.
        let archiveVersion = self == .pango && version == "1.58.1" ? "1.58.2" : version
        let header: String
        if self == .gdkPixbuf {
            header = exact + #"(?:[ \t]+\([^)\r\n]+\))?"#
        } else {
            let prefix = self == .glib ? "in GLib " : #"(?:in |between [0-9]+(?:\.[0-9]+)+ and )"#
            let label = self == .pango && version.hasSuffix(".0")
                ? NSRegularExpression.escapedPattern(for: String(version.dropLast(2))) + #"(?:\.0)?"#
                : exact
            header = "Overview of changes " + prefix + label + #"(?:,[ \t]+(?<date>[0-9-]+))?"#
        }
        let nestedList = #":[ \t]*\r?\n[ \t]+[-*][ \t]"#
        return recipe(
            gnomeNews(archiveVersion), version: version,
            like: #"(?m)^"# + header + #"[ \t]*\r?\n(?:=+[ \t]*\r?\n)?"#
                + #"(?<body>.*?)(?=^Overview of changes |^[0-9]+\.[^\r\n]*\r?\n=|\z)"#,
            items: [#"(?m)^(?![-*][ \t]+[^\r\n]*"# + nestedList + #")[ \t]*[-*][ \t]+(?<item>\S[^\r\n]*"#
                + #"(?:\r?\n(?:[ \t]*\r?\n)*[ \t]+(?![ \t]|[-*][ \t])\S[^\r\n]*)*)"#],
            headings: #"(?m)^[-*][ \t]+(?<heading>[^\r\n]+?)(?="# + nestedList + ")",
            html: false, notFound: gnomeArchive)
    }

    private func librsvgDocument(version: String, exact: String) -> BrewChangelogDocument {
        let category = #"(?:New features since|Fixes since|Special thanks for this release cycle)"#
            + #"[^:\r\n]*(?:\r?\n[^:\r\n]+)?"#
        let crateVersion = #"librsvg(?:-rebind)? crate version\b"#
        return recipe(
            gnomeNews(version), version: version,
            like: #"(?m)^Version[ \t]+"# + exact + #"[ \t]*\r?\n=+[ \t]*\r?\n"#
                + #"(?<body>.*?)(?=^Version[ \t]+[0-9]|\z)"#,
            items: [
                #"(?m)^(?:"# + category + #":[ \t]*(?=\r?\n|\z)|(?!"# + crateVersion + #")(?:[-*][ \t]+)?"#
                    + #"(?<item>\S[^\r\n]*(?:\r?\n(?![-*][ \t])[ \t]*\S[^\r\n]*"#
                    + #"|\r?\n(?:[ \t]*\r?\n)+[ \t]+\S[^\r\n]*)*))"#,
                #"(?m)^(?<item>"# + crateVersion + #"[^\r\n]*)"#
            ],
            headings: #"(?m)^(?<heading>"# + category + #"):[ \t]*\r?$"#,
            html: false, notFound: gnomeArchive)
    }

    private func iperfDocument(version: String, exact: String) -> BrewChangelogDocument {
        let ref: String
        switch version {
        case "2.2.1", "2.1.6", "2.1.2":
            // The 2.2.1 snapshot also records older releases whose tagged
            // notes are unavailable or omit their own release section.
            ref = "5fe98129177e1a9a5b3313ecda88b1a8a308b05e"
        case "2.2.0", "2.1.9", "2.1.8", "2.1.7", "2.1.5", "2.1.4", "2.1.3", "2.1.1":
            ref = version.replacingOccurrences(of: ".", with: "-")
        default:
            ref = version
        }
        let page = "https://sourceforge.net/p/iperf2/code/ci/\(ref)/tree/doc/RELEASE_NOTES"
        return recipe(
            page + "?format=raw", page: page, version: version,
            like: #"(?m)^"# + exact + #"(?:[ \t]+(?:change set(?:[ \t]+as of)?[ \t]+)?"#
                + #"\((?:(?:release,|as of)[ \t]+)?(?<date>[^\r\n)]+)\))?[ \t]*\r?\n"#
                + #"-{3,}[ \t]*\r?\n(?<body>.*?)(?=^[0-9]+(?:\.[0-9]+)+[^\r\n]*\r?\n-{3,}[ \t]*\r?$|\z)"#,
            items: [#"(?m)^o[ \t]+(?<item>\S[^\r\n]*(?:\r?\n[ \t]+\S[^\r\n]*)*)"#],
            html: false, notFound: "https://sourceforge.net/projects/iperf2/files/")
    }
}
