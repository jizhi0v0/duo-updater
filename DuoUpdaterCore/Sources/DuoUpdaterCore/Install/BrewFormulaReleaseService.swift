import Foundation

/// Release notes for one outdated Homebrew formula. A formula isn't an app, so it
/// has no Sparkle/recipe changelog — but most formulae are GitHub-hosted, and a
/// formula's stable source metadata (read from `brew info`) often names the repo
/// and the release tag. From that we fetch the GitHub release body and parse it into the
/// same structured `Changelog` the app rows render, so formula notes look native.
/// When no release source is known, the formula's homepage is the fallback.
// `Equatable` (not `Hashable`) because that is all anything needs: the cache
// round-trip test compares two values. Nothing hashes a `FormulaRelease` — it is
// never a dictionary key or a Set member — and widening a public type further
// than its use requires is API surface nobody asked for.
public struct FormulaRelease: Sendable, Codable, Equatable {
    /// Structured notes from GitHub or the project's own documentation. nil falls
    /// the UI back to `pageURL` (rendered in a web view).
    public let changelog: Changelog?
    /// The upstream release page or formula homepage when there's nothing structured.
    public let pageURL: URL?

    public init(changelog: Changelog?, pageURL: URL?) {
        self.changelog = changelog
        self.pageURL = pageURL
    }

    /// Worth persisting only when it carries something the UI can show; a fully-empty
    /// result is a transient failure (e.g. `brew info` hiccup) we'd rather retry.
    var isUseful: Bool { changelog != nil || pageURL != nil }
}

/// Fetches a formula's release notes: `brew info` (local) for the repo/tag, then
/// the GitHub Releases API for the body. Lazy by design — the UI calls this only
/// when a formula is selected, so a screenful of outdated formulae never burns the
/// GitHub rate limit up front.
///
/// This is the SECOND cross-launch disk cache whose content comes from
/// `GitHubMarkdownParser` — `ChangelogDiskCache` is the other, and issue #112 was
/// filed against exactly this failure mode: a version's notes cached under an
/// older parser get served forever, because a released version's notes never
/// change but what THIS APP extracts from them can. `cached`/`persist` below stamp
/// and check `Changelog.parserGeneration` for the same reason and by the same
/// rule as `ChangelogDiskCache` — see its doc comment and `Changelog.parserGeneration`'s.
public actor BrewFormulaReleaseService {
    private enum DedicatedNotes {
        case azureCLI
        case gradle
        case node
        case cpython
        case qemu
        case socat
        case zulu
        case project(BrewCLIChangelog)

        init?(name: String) {
            if name == "azure-cli" {
                self = .azureCLI
            } else if name == "qemu" {
                self = .qemu
            } else if name == "socat" {
                self = .socat
            } else if ["zulu", "zulu@11", "zulu@17", "zulu@21", "zulu@25"].contains(name) {
                self = .zulu
            } else if name == "openjdk@17" || name == "openjdk@21" {
                self = .project(.openJDK)
            } else if name == "gradle" || name.wholeMatch(of: /gradle@[0-9]+/) != nil {
                self = .gradle
            } else if name == "node" || name.wholeMatch(of: /node@[0-9]+/) != nil {
                self = .node
            } else if name == "python" || name.wholeMatch(of: /python@3\.[0-9]+/) != nil {
                self = .cpython
            } else if name.wholeMatch(of: /go@[0-9]+\.[0-9]+/) != nil {
                self = .project(.go)
            } else if name.wholeMatch(of: /ffmpeg@[0-9]+(?:\.[0-9]+)?/) != nil {
                self = .project(.ffmpeg)
            } else if name == "oven-sh/bun/bun" {
                self = .project(.bun)
            } else if let project = BrewCLIChangelog(rawValue: name) {
                self = .project(project)
            } else {
                return nil
            }
        }

        var supportsCask: Bool {
            switch self {
            case .azureCLI, .zulu: return true
            case .gradle, .node, .cpython, .qemu, .socat: return false
            case .project(let project): return project.kind == .cask
            }
        }

        func cacheSource(for version: String, kind: BrewOutdatedFormula.Kind) -> URL? {
            switch self {
            case .qemu where kind == .formula:
                return BrewQEMUChangelog(version: BrewFormulaReleaseService.upstreamVersion(version))?.archive
            case .socat where kind == .formula:
                return BrewSocatChangelog.index
            default:
                return resolve(for: version, kind: kind)?.source
            }
        }

        func resolve(for version: String, kind: BrewOutdatedFormula.Kind) -> BrewChangelogDocument? {
            switch self {
            case .azureCLI:
                return BrewChangelogDocument(source: AzureCLIChangelog.source, page: AzureCLIChangelog.page) {
                    AzureCLIChangelog.parse($0, version: version)
                }
            case .gradle:
                let upstream = BrewFormulaReleaseService.upstreamVersion(version)
                guard kind == .formula, let page = GradleChangelog.source(for: upstream) else { return nil }
                return BrewChangelogDocument(source: page, page: page, notFoundPage: GradleChangelog.releases) {
                    GradleChangelog.parse($0, version: upstream)
                }
            case .node:
                let upstream = BrewFormulaReleaseService.upstreamVersion(version)
                guard kind == .formula, let parsed = NpmVersion(upstream), parsed.prerelease.isEmpty,
                      parsed.description == upstream,
                      let page = URL(string: "https://nodejs.org/en/blog/release/v\(upstream)")
                else { return nil }
                return BrewChangelogDocument(source: NodeChangelog.source(major: parsed.major), page: page) {
                    NodeChangelog.parse($0, version: upstream)
                }
            case .cpython:
                let upstream = BrewFormulaReleaseService.upstreamVersion(version)
                guard kind == .formula, let archive = CPythonChangelog(version: upstream) else { return nil }
                return BrewChangelogDocument(source: archive.source, page: archive.source) {
                    archive.parse($0)
                }
            case .qemu, .socat:
                return nil
            case .zulu:
                return kind == .cask ? BrewZuluChangelog.document(version: version) : nil
            case .project(let project):
                guard kind == project.kind else { return nil }
                return project.document(version: BrewFormulaReleaseService.upstreamVersion(version))
            }
        }
    }

    public nonisolated static func hasDedicatedNotes(for name: String) -> Bool {
        DedicatedNotes(name: name) != nil
    }

    // These casks use bare version tags. Third-party cask rows carry their full tap name.
    private static let versionTaggedCasks = [
        "kamillobinski/thock/thock": (owner: "kamillobinski", repo: "thock"),
        "pearcleaner": (owner: "alienator88", repo: "Pearcleaner"),
        "roversx/tap/launchnext": (owner: "RoversX", repo: "LaunchNext"),
    ]

    public nonisolated static func hasCaskNotes(for name: String) -> Bool {
        name == "codex" || versionTaggedCasks[name] != nil || DedicatedNotes(name: name)?.supportsCask == true
    }

    /// Fetch large archives and multi-request notes only when the user opens them.
    public nonisolated static func prefetchesUncachedNotes(for name: String) -> Bool {
        switch DedicatedNotes(name: name) {
        case .node?, .cpython?, .qemu?, .socat?: return false
        default: return true
        }
    }

    /// These project documents may point readers to issue or advisory details
    /// that the structured summary cannot carry.
    public nonisolated static func linksToOfficialNotes(for name: String) -> Bool {
        switch DedicatedNotes(name: name) {
        case .gradle?, .node?, .cpython?, .qemu?, .socat?, .zulu?, .project?: return true
        default: return false
        }
    }

    private let session: URLSession
    private let directory: URL

    /// `directory` defaults to `…/com.duoupdater.app/formula-releases` — the same
    /// container the changelog/image caches use. Overridable for tests.
    public init(session: URLSession = .updates, cacheDirectory: URL? = nil) {
        self.session = session
        if let cacheDirectory {
            self.directory = cacheDirectory
        } else {
            self.directory = DuoStateDirectory.base
                .appendingPathComponent("com.duoupdater.app", isDirectory: true)
                .appendingPathComponent("formula-releases", isDirectory: true)
        }
    }

    /// Wraps `FormulaRelease` with the parser generation that produced it, mirroring
    /// `ChangelogDiskCache.Stored` — kept OUT of `FormulaRelease` itself because that
    /// type is also what the UI holds in `FormulaReleaseStore`, and a
    /// caching concern has no business riding along on a domain value passed around
    /// the app. Non-optional and undefaulted for the same reason as
    /// `ChangelogDiskCache.Stored`: an entry written before this field existed has
    /// no honest generation to compare against, so it can't be assigned one — it can
    /// only be unknown, and decoding it here throws, which `cached` below already
    /// turns into a miss (same as any other corrupt/unreadable file). `persist`
    /// still overwrites this exact key's file on the next fetch, and the sibling
    /// prune below deletes every *other*-version file for the formula on each
    /// successful write regardless of decodability, so this doesn't accumulate
    /// unbounded undecodable files — same ~one-file-per-formula bound as before.
    private struct Stored: Codable {
        let release: FormulaRelease
        let parserGeneration: Int
        var dedicatedSource: URL? = nil
        var formulaRoutingGeneration: Int? = nil
    }

    private static let formulaRoutingGeneration = 1
    private static let newlyRoutedFormulae: Set<String> = [
        "llama.cpp", "mas", "mediamtx", "ollama", "redis", "iperf3", "maven", "ruby",
    ]

    /// The cross-launch disk-cached notes for a formula version, with NO `brew info`
    /// spawn and NO GitHub call. Used by the pre-warm probe and as the fast path in
    /// `release(for:…)`. A formula version's notes are immutable, so a hit is final
    /// PROVIDED it was written under the running build's `Changelog.parserGeneration`
    /// — a mismatch (or a pre-generation file with no such field at all) is treated
    /// as a miss, same as `ChangelogDiskCache.get`.
    public func cached(
        for name: String, version: String, kind: BrewOutdatedFormula.Kind = .formula
    ) -> FormulaRelease? {
        guard let data = try? Data(contentsOf: fileURL(name: name, version: version, kind: kind)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.parserGeneration == Changelog.parserGeneration
        else { return nil }
        // Discard older fallback entries and retry transient document misses.
        if let source = DedicatedNotes(name: name)?.cacheSource(for: version, kind: kind),
           stored.dedicatedSource != source || stored.release.changelog == nil {
            return nil
        }
        // Retry old homepage-only entries for the newly routed formulae once.
        if kind == .formula, stored.release.changelog == nil, Self.newlyRoutedFormulae.contains(name),
           stored.formulaRoutingGeneration != Self.formulaRoutingGeneration {
            return nil
        }
        return stored.release
    }

    public func release(
        for name: String, version: String, token: String?, kind: BrewOutdatedFormula.Kind = .formula
    ) async -> FormulaRelease {
        // Disk first: a version's notes never change, so a hit skips both the local
        // `brew info` Process and the (rate-limited) GitHub API call entirely.
        if let cached = cached(for: name, version: version, kind: kind) { return cached }

        // Filed against the formula, so the request log's App column names it.
        let computed = await RequestAttribution.withApp(BrewFormulaIconService.attributionID(forFormula: name)) {
            await compute(name: name, version: version, token: token, kind: kind)
        }
        if computed.isUseful, kind == .formula || computed.changelog != nil {
            persist(computed, name: name, version: version, kind: kind)
        }
        return computed
    }

    private func compute(
        name: String, version: String, token: String?, kind: BrewOutdatedFormula.Kind
    ) async -> FormulaRelease {
        let dedicated = DedicatedNotes(name: name)
        if case .qemu? = dedicated, kind == .formula,
           let qemu = BrewQEMUChangelog(version: Self.upstreamVersion(version)) {
            return await qemu.release(session: session)
        }
        if case .socat? = dedicated, kind == .formula {
            return await BrewSocatChangelog.release(version: Self.upstreamVersion(version), session: session)
        }
        if let notes = dedicated?.resolve(for: version, kind: kind) {
            let fallbackPage = notes.missingNotesPage ?? notes.page
            var request = URLRequest(url: notes.source)
            request.cachePolicy = URLRequest.versionFeedCachePolicy
            request.timeoutInterval = 30
            // These raw-text endpoints answer browser identities with a
            // challenge page or HTTP 403. Use the same app identity as GitHub.
            switch dedicated {
            case .project(.potrace)?, .project(.iperf)?, .project(.poppler)?:
                request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")
            default:
                request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            }
            var unavailablePage = fallbackPage
            if let (data, response) = try? await session.countedData(for: request, purpose: .changelog),
               let http = response as? HTTPURLResponse {
                if (200..<300).contains(http.statusCode),
                   let changelog = await offCooperativePool({ notes.parse(String(decoding: data, as: UTF8.self)) }) {
                    return FormulaRelease(changelog: changelog, pageURL: notes.page)
                }
                if http.statusCode == 404 {
                    unavailablePage = notes.notFoundPage ?? fallbackPage
                }
            }
            if case .project(.bun)? = dedicated, !Task.isCancelled {
                let upstream = Self.upstreamVersion(version)
                let ref = GitHubRef(owner: "oven-sh", repo: "bun", tag: "bun-v" + upstream)
                return await githubRelease(
                    ref, version: upstream, token: token, skipSections: ["Contributors"],
                    prepareBody: BrewCLIChangelog.bunGitHubNotesBody)
            }
            return FormulaRelease(changelog: nil, pageURL: unavailablePage)
        }
        if kind == .cask {
            if let repo = Self.versionTaggedCasks[name], version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)+/) != nil {
                let ref = GitHubRef(owner: repo.owner, repo: repo.repo, tag: version)
                return await githubRelease(ref, version: version, token: token) { body in
                    guard name == "pearcleaner" else { return body }
                    return body.replacingOccurrences(of: #"(?m)^- \[x\] "#, with: "- ", options: .regularExpression)
                }
            }
            guard name == "codex", CodexRelease.isVersion(version) else {
                return FormulaRelease(changelog: nil, pageURL: nil)
            }
            let ref = GitHubRef(owner: "openai", repo: "codex", tag: "rust-v" + version)
            return await githubRelease(ref, version: version, token: token, skipSections: CodexChangelog.skipSections)
        }
        guard let info = await Self.brewInfoOffActor(name: name) else {
            return FormulaRelease(changelog: nil, pageURL: nil)
        }
        guard let gh = Self.formulaGitHubRef(name: name, version: version, info: info) else {
            return FormulaRelease(changelog: nil, pageURL: info.homepage)
        }

        return await githubRelease(gh, version: version, token: token, homepage: info.homepage)
    }

    private func githubRelease(
        _ gh: GitHubRef, version: String, token: String?, homepage: URL? = nil,
        skipSections: [String] = [], prepareBody: @Sendable (String) -> String = { $0 }
    ) async -> FormulaRelease {
        let tagPage = URL(string:
            "https://github.com/\(gh.owner)/\(gh.repo)/releases/tag/\(Self.encode(gh.tag))")
        if gh.owner.lowercased() == "deepanshumishraa", gh.repo.lowercased() == "leaf", LeafRelease.isVersion(version),
           let notes = try? await LeafChangelog.fetch(force: false, version: version, session: session) {
            let entries = notes.entries.filter { $0.version == version }
            if !entries.isEmpty {
                return FormulaRelease(changelog: Changelog(entries: entries, itemSyntax: notes.itemSyntax), pageURL: tagPage)
            }
        }
        if let release = try? await fetchRelease(owner: gh.owner, repo: gh.repo, tag: gh.tag, token: token) {
            let changelog = release.body.flatMap {
                $0.isEmpty ? nil : GitHubMarkdownParser.parse(
                    body: prepareBody($0), version: version, date: release.publishedAt, skipSections: skipSections)
            }
            return FormulaRelease(changelog: changelog, pageURL: release.htmlURL ?? tagPage)
        }
        // The git tag exists but carries no GitHub *release* (common for tarball-only
        // tags): no body to parse, but the tag page (or homepage) still works.
        return FormulaRelease(changelog: nil, pageURL: tagPage ?? homepage)
    }

    // MARK: - Disk cache

    private func fileURL(name: String, version: String, kind: BrewOutdatedFormula.Kind) -> URL {
        let parent = kind == .cask ? directory.appendingPathComponent("casks", isDirectory: true) : directory
        return parent.appendingPathComponent(prefix(name: name) + sanitize(version) + ".json")
    }

    /// Persist a formula version's notes, stamped with the running build's
    /// `Changelog.parserGeneration`, and prune any older-version file for the same
    /// formula (only the current version is ever shown). Best-effort.
    ///
    /// Internal, not `private`: `compute` above spawns a real `brew info` `Process`
    /// and a real GitHub request, so exercising the disk-write path (does `persist`
    /// stamp the running generation?) through the public `release(for:…)` API would
    /// make that test dependent on Homebrew being installed and reachable over the
    /// network — exactly the kind of test this codebase avoids for its cache layers.
    /// `BrewFormulaReleaseServiceTests` calls this directly instead, the same
    /// reasoning `ChangelogDiskCache.directory` documents for its own test-only
    /// internal visibility.
    func persist(
        _ release: FormulaRelease, name: String, version: String, kind: BrewOutdatedFormula.Kind = .formula
    ) {
        let file = fileURL(name: name, version: version, kind: kind)
        let parent = file.deletingLastPathComponent()
        // Drop signed/session image URLs before the notes hit disk, the same way
        // `ChangelogDiskCache` does for the recipe changelog cache — this second
        // on-disk cache went through none of that filtering. The returned/ in-memory
        // `release` is unchanged; only the file is scrubbed.
        let onDisk = FormulaRelease(
            changelog: release.changelog.map(ChangelogDiskCache.persisted),
            pageURL: release.pageURL)
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let stored = Stored(release: onDisk, parserGeneration: Changelog.parserGeneration,
                                dedicatedSource: DedicatedNotes(name: name)?.cacheSource(for: version, kind: kind),
                                formulaRoutingGeneration: Self.formulaRoutingGeneration)
            try JSONEncoder().encode(stored).write(to: file, options: .atomic)
        } catch {
            Log.app.debug("formula release disk write failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let pfx = prefix(name: name)
        if let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) {
            for n in names where n.hasPrefix(pfx) && n != file.lastPathComponent {
                try? FileManager.default.removeItem(at: parent.appendingPathComponent(n))
            }
        }
    }

    private func prefix(name: String) -> String { sanitize(name) + "__" }

    /// Shared rule — see ``String/filesystemSafeToken``.
    private func sanitize(_ raw: String) -> String { raw.filesystemSafeToken }

    // MARK: - brew info (local)

    /// `Sendable` because `brewInfoOffActor` is a nonisolated `async` function that
    /// hands it back to this actor — it crosses a concurrency domain, it isn't
    /// decoration.
    struct Info: Sendable, Equatable {
        let homepage: URL?
        let stableURL: String?
        let stableTag: String?
        let stableVersion: String?
        let fullName: String?
        let tap: String?
    }

    /// Runs `brew info` so the ~0.5s subprocess never occupies this actor. It is
    /// `async` and awaits the child through `ChildProcess`, so `compute` suspends
    /// here and the actor is free for the whole subprocess. That suspension is
    /// load-bearing: a *synchronous* call has no ability to switch executors
    /// (SE-0338), so a `brewInfo` called synchronously from `compute` ran to
    /// completion on this actor, and the actor stayed occupied throughout.
    ///
    /// That serialized every client behind every other. With a GitHub token configured
    /// `prewarmFormulaReleases` calls `release(...)` for each uncached outdated formula
    /// — without a token it only reads the disk cache and never spawns a subprocess at
    /// all, so the storm below is token-gated — and the interactive path
    /// (`ensureFormulaReleaseLoading`, on user select) shares this actor. So selecting
    /// a formula whose notes were ALREADY on disk still spun for N x 0.5s: its cheap
    /// `cached(...)` hop queued behind the whole blocking chain. #112's parser
    /// generation invalidates every entry once after an upgrade, which is exactly when
    /// N is largest (11 of 23 outdated formulae on the author's machine, ~7s).
    ///
    /// Before `ChildProcess`, the only way to get that suspension around a
    /// blocking `waitUntilExit()` was to hop it onto another thread, and the rest
    /// of this comment is why that thread was Dispatch's — it still applies to
    /// every blocking call that remains (see `offCooperativePool`).
    ///
    /// Dispatch, NOT `Task.detached`: a detached task still runs on the *cooperative*
    /// pool, which is width-capped near the core count and does not overcommit when one
    /// of its threads blocks. Fanning out N blocking `waitUntilExit()` calls there
    /// saturates the `.utility` band and stalls unrelated `.utility` work — this repo
    /// puts `BackupStore.pruneOrphans`, `runChannelSwitchRecheck` and the `lsappinfo`
    /// probe in that band, and they overlap the very refresh that triggers this.
    /// Measured 23-wide on a 14-core M3 Max, worst added stall for an unrelated,
    /// freshly-enqueued `.utility` task:
    ///
    ///     Task.detached          0.95 - 1.07s     fan-out wall 2.34s
    ///     DispatchQueue.global   0.02 - 0.06s     fan-out wall 2.36s
    ///
    /// Same wall clock, ~25x less collateral, because Dispatch grows its pool when a
    /// thread blocks. That is why there is no concurrency limit here: a bound would be
    /// treating a symptom of the wrong vehicle.
    ///
    /// If you re-measure, probe in the SAME QoS band as the blocked threads. Darwin
    /// pools per-QoS, so a probe on `.medium` (or any other band) reports ~0.01s and
    /// looks perfectly healthy while `.utility` is fully saturated. An earlier revision
    /// of this comment shipped that ~0.01s figure and concluded, wrongly, that the
    /// vehicle didn't matter.
    ///
    /// Read the formula's identity and stable source from `brew info --json=v2`.
    /// stderr is discarded, as it was, and drained, so a long run of warnings
    /// cannot wedge the stdout read.
    ///
    /// Runs to completion if the caller is cancelled: `release(for:)` carries on
    /// after a cancel and hands the result to the notes UI, where a killed `brew
    /// info` would read as "this formula has no release notes". The hop this
    /// replaced could not be cancelled either. `brewPath` is a test seam.
    static func brewInfoOffActor(
        name: String, brewPath: @Sendable () -> String? = HomebrewInstaller.brewPath
    ) async -> Info? {
        guard let brew = brewPath() else { return nil }
        var env = ProcessInfo.processInfo.environmentWithSystemProxy
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        // `--` terminates option parsing so a name can never be misread as a flag.
        guard let outcome = try? await ChildProcess.run(
                brew, ["info", "--json=v2", "--formula", "--", name], environment: env,
                standardError: .discard, onCancel: .runToCompletion),
              outcome.succeeded,
              let root = try? JSONSerialization.jsonObject(with: outcome.standardOutput) as? [String: Any],
              let formula = (root["formulae"] as? [[String: Any]])?.first
        else { return nil }
        let homepage = (formula["homepage"] as? String).flatMap { URL(string: $0) }
        let stable = (formula["urls"] as? [String: Any])?["stable"] as? [String: Any]
        let versions = formula["versions"] as? [String: Any]
        return Info(homepage: homepage, stableURL: stable?["url"] as? String,
                    stableTag: stable?["tag"] as? String, stableVersion: versions?["stable"] as? String,
                    fullName: formula["full_name"] as? String, tap: formula["tap"] as? String)
    }

    // MARK: - GitHub derivation

    struct GitHubRef: Equatable { let owner: String; let repo: String; let tag: String }

    private static func upstreamVersion(_ version: String) -> String {
        version.replacingOccurrences(of: #"_[0-9]+$"#, with: "", options: .regularExpression)
    }

    /// The row can be showing an older installed version while brew is already
    /// describing a newer stable version. Only borrow the catalog tag for the
    /// version it describes. A bottle revision suffix does not change the upstream
    /// release. For known non-GitHub download URLs, derive the tag from the row's
    /// version so even an older installed version can find its exact notes.
    static func formulaGitHubRef(name: String, version: String, info: Info) -> GitHubRef? {
        let upstreamVersion = version == info.stableVersion ? version : Self.upstreamVersion(version)
        if upstreamVersion == info.stableVersion {
            if let archive = deriveGitHub(fromStableURL: info.stableURL) { return archive }
            if let tag = info.stableTag, !tag.isEmpty,
               let repo = NpmChangelog.gitHubRepository(info.stableURL) {
                return GitHubRef(owner: repo.owner, repo: repo.name, tag: tag)
            }
        }
        guard info.tap == "homebrew/core", info.fullName == name,
              upstreamVersion.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil
        else { return nil }
        switch name {
        case "redis": return GitHubRef(owner: "redis", repo: "redis", tag: upstreamVersion)
        case "iperf3": return GitHubRef(owner: "esnet", repo: "iperf", tag: upstreamVersion)
        case "maven": return GitHubRef(owner: "apache", repo: "maven", tag: "maven-\(upstreamVersion)")
        case "ruby":
            let tagVersion = upstreamVersion.hasPrefix("3.")
                ? upstreamVersion.replacingOccurrences(of: ".", with: "_") : upstreamVersion
            return GitHubRef(owner: "ruby", repo: "ruby", tag: "v\(tagVersion)")
        default: return nil
        }
    }

    /// Pull (owner, repo, tag) out of a formula's stable source URL. Handles the two
    /// GitHub forms Homebrew uses:
    ///   …/releases/download/<tag>/asset            (release asset)
    ///   …/archive/refs/tags/<tag>.tar.gz           (source tarball; also bare /archive/<tag>…)
    /// The tag is taken from the URL, NOT the formula version — some tags are
    /// prefixed (e.g. azure-cli's `azure-cli-2.87.0`).
    static func deriveGitHub(fromStableURL url: String?) -> GitHubRef? {
        guard let url else { return nil }
        let patterns = [
            #"github\.com/([^/]+)/([^/]+)/releases/download/([^/]+)/"#,
            #"github\.com/([^/]+)/([^/]+)/archive/(?:refs/tags/)?(.+?)\.(?:tar\.(?:gz|xz|bz2)|zip|tgz)$"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(url.startIndex..., in: url)
            guard let m = re.firstMatch(in: url, range: range), m.numberOfRanges == 4,
                  let oR = Range(m.range(at: 1), in: url),
                  let rR = Range(m.range(at: 2), in: url),
                  let tR = Range(m.range(at: 3), in: url)
            else { continue }
            var repo = String(url[rR])
            if repo.hasSuffix(".git") { repo.removeLast(4) }
            return GitHubRef(owner: String(url[oR]), repo: repo, tag: String(url[tR]))
        }
        return nil
    }

    private static func encode(_ tag: String) -> String {
        tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
    }

    // MARK: - GitHub release fetch

    private struct Release { let body: String?; let htmlURL: URL?; let publishedAt: String? }

    private func fetchRelease(owner: String, repo: String, tag: String, token: String?) async throws -> Release? {
        let endpoint = "https://api.github.com/repos/\(owner)/\(repo)/releases/tags/\(Self.encode(tag))"
        guard let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        // `.changelog`, not `.catalog`. This is one formula's release notes, read
        // to render them in the changelog pane — exactly what `.changelog`
        // documents. `.catalog` means the Homebrew index specifically: the
        // Requests window prints it as "Homebrew catalog" and `RequestQuery`
        // matches the search token `brew` to it, so tagging a per-formula
        // `api.github.com` fetch that way labelled it as something it is not.
        // Visible effect: these hops move from the Catalog row to the Changelog
        // row in the traffic breakdown. Hops recorded before this keep the label
        // they were written with — the purpose is stored per event — so the two
        // rows disagree with their own history across this version.
        let (data, response) = try await session.countedData(for: request, purpose: .changelog)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil  // 404 = tag has no GitHub release; treat as "no structured notes"
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return Release(
            body: obj["body"] as? String,
            htmlURL: (obj["html_url"] as? String).flatMap { URL(string: $0) },
            publishedAt: obj["published_at"] as? String
        )
    }
}
