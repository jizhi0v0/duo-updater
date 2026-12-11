import Foundation

/// A managed row's release notes, read from where its adapter said they are
/// (`ManagedItem.NotesSource`): a repository's GitHub Releases, or a PyPI
/// project, crate or Go module that names one (`ProjectURLRepo`, `CratesIO`,
/// `GoModule`), or an upstream changelog document.
enum ManagedNotes {

    static func fetch(
        _ notes: ManagedItem.NotesSource?, force: Bool, installed: String? = nil, latest: String? = nil
    ) async throws -> Changelog {
        switch notes {
        case .gitHubReleases(let owner, let repo, let tagPrefix)?:
            return try await gitHubReleases(owner: owner, repo: repo, tagPrefix: tagPrefix, force: force)
        case .gitHubRelease(let owner, let repo, let tag, let version)?:
            guard let repository = NpmChangelog.gitHubRepository(owner + "/" + repo),
                  tag.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil else { return Changelog(entries: []) }
            let source = URL(string: "https://api.github.com/repos/\(repository.owner)/\(repository.name)/releases/tags/\(tag)")!
            return try await DenoChangelog.gitHubReleases(source, force: force, session: .updates) { data in
                guard let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      release["tag_name"] as? String == tag, (release["draft"] as? Bool) != true
                else { return nil }
                let entry = NpmChangelog.entry(release, version: version)
                return Changelog(entries: entry.map { [$0] } ?? [], itemSyntax: .markdown)
            }
        case .pypiProject(let project)?:
            let data = try await PyPIProject.fetch(project)
            guard let document = PyPIProject.parse(data),
                  let repository = ProjectURLRepo.repository(document.projectURLs, project: project)
            else { return Changelog(entries: []) }
            return try await gitHubReleases(owner: repository.owner, repo: repository.repo, tagPrefix: "", force: force)
        case .crate(let crate)?:
            guard let url = try await CratesIO.shared.repository(of: crate),
                  let repository = CratesIO.gitHub(url)
            else { return Changelog(entries: []) }
            return try await gitHubReleases(owner: repository.owner, repo: repository.repo, tagPrefix: "", force: force)
        case .goModule(let module)?:
            guard let origin = try await GoModule.origin(of: module) else { return Changelog(entries: []) }
            return try await gitHubReleases(owner: origin.owner, repo: origin.repo, tagPrefix: origin.tagPrefix, force: force)
        case .rawMarkdown(let url)?:
            // Node's `CHANGELOG_V<major>.md`, the one manager whose notes are
            // one Markdown document (`NodeChangelog`).
            return try await NodeChangelog.fetch(url, force: force)
        case .rubyMinorLine(let line)?:
            return try await DenoChangelog.gitHubReleases(rubyReleases, force: force, session: .updates) { data in
                parseRubyReleases(String(decoding: data, as: UTF8.self), line: line)
            }
        case .cpython?:
            guard let archive = CPythonChangelog.archive(installed: installed, latest: latest) else {
                return Changelog(entries: [])
            }
            return try await archive.fetch(force: force)
        default:
            return Changelog(entries: [])
        }
    }

    private static let rubyReleases = URL(string: "https://api.github.com/repos/ruby/ruby/releases?per_page=30")!

    /// Ruby's Release list interleaves its maintenance lines. Tags such as
    /// `v3_4_12` and `v4.0.9` both become dotted versions in the workbench.
    static func parseRubyReleases(_ body: String, line: String) -> Changelog? {
        guard DefinitionLines.Patch(line + ".0") != nil else { return nil }
        let linePattern = line.replacingOccurrences(of: ".", with: "[._]")
        guard let parsed = StructuredChangelogDecoder.decode(
            body, format: .gitHubReleases, channel: nil, maxEntries: nil,
            tagPattern: "^v(\(linePattern)[._][0-9]+)$")
        else { return nil }
        return Changelog(entries: parsed.entries.map { entry in
            Changelog.Entry(
                title: entry.title, version: entry.version.replacingOccurrences(of: "_", with: "."),
                date: entry.date, items: entry.items, content: entry.content, markdown: entry.markdown)
        }, itemSyntax: parsed.itemSyntax)
    }

    /// A tag of another product in the same repository (`tagPrefix`) is never
    /// read as this item's.
    static func gitHubReleases(
        owner: String, repo: String, tagPrefix: String, force: Bool, includePrereleases: Bool = false
    ) async throws -> Changelog {
        if owner.lowercased() == "deepanshumishraa", repo.lowercased() == "leaf" {
            return try await LeafChangelog.fetch(force: force)
        }
        let source = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=30")!
        let pattern = tagPrefix.isEmpty ? nil : "^" + NSRegularExpression.escapedPattern(for: tagPrefix) + "v?(\\d.*)$"
        return try await DenoChangelog.gitHubReleases(source, force: force, session: .updates) { data in
            StructuredChangelogDecoder.decode(
                String(decoding: data, as: UTF8.self), format: .gitHubReleases,
                channel: includePrereleases ? .preview : nil, maxEntries: nil,
                includesPromotedStable: includePrereleases, tagPattern: pattern)
        }
    }
}
