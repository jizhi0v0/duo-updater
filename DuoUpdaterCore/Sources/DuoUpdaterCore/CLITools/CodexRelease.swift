import Foundation

/// Published standalone packages for the installed Codex track.
public struct CodexRelease: Sendable {

    public static let channel = URL(string: "https://releases.openai.com/codex/channels/latest")!

    static func isAlpha(_ version: String?) -> Bool {
        version?.contains("-alpha") == true
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case http(Int)
        case unreadable
        case draft
        case noPublishedAlpha(String)
        /// The release has no package for this Mac.
        case noPackage(String)

        public var description: String {
            switch self {
            case .http(let status): return "HTTP \(status)"
            case .draft: return "the release is a draft"
            case .noPublishedAlpha(let target): return "no published standalone package for \(target) among the eight newest alpha tags"
            case .unreadable: return "the answer could not be read"
            case .noPackage(let target): return "the release has no package for \(target)"
            }
        }
    }

    typealias Fetch = @Sendable (URL) async throws -> (Data, Int)

    let fetch: Fetch

    public init(session: URLSession = .updates) {
        self.init(fetch: { url in
            var request = URLRequest(url: url)
            request.cachePolicy = URLRequest.versionFeedCachePolicy
            request.timeoutInterval = 15
            if ChangelogService.isGitHubAPI(url), let token = await ChangelogService.gitHubToken() {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await session.countedData(for: request, purpose: .versionCheck)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        })
    }

    /// The seam tests use, so nothing here reaches the network.
    init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    public func latest(target: String, alpha: Bool = false) async throws -> String {
        if alpha {
            let (refs, status) = try await fetch(CodexChangelog.tags)
            guard status == 200 else { throw Failure.http(status) }
            let versions = await offCooperativePool {
                CodexChangelog.versions(refs, alpha: true).sorted { Self.compare($0, $1) == .orderedDescending }
            }
            // Bound API usage if upstream stops publishing standalone archives.
            // An inconclusive search is reported as unknown, never up-to-date.
            for version in versions.prefix(8) {
                try Task.checkCancellation()
                let (data, status) = try await fetch(URL(string: CodexChangelog.api + version)!)
                if status == 404 { continue } // A tag can precede publication.
                guard status == 200 else { throw Failure.http(status) }
                let published: String
                do {
                    published = try Self.parse(data, target: target, requiresUploadedState: true)
                } catch Failure.draft {
                    continue
                } catch Failure.noPackage {
                    continue // This target may still be uploading.
                }
                guard published == version else { throw Failure.unreadable }
                return published
            }
            throw Failure.noPublishedAlpha(target)
        }
        // Follow the installer’s stable feed, including its GitHub fallback.
        let fallback = URL(string: "https://api.github.com/repos/openai/codex/releases/latest")!
        do {
            return try await stableVersion(at: Self.channel, target: target)
        } catch {
            try Task.checkCancellation()
            return try await stableVersion(at: fallback, target: target)
        }
    }

    private func stableVersion(at url: URL, target: String) async throws -> String {
        let (data, status) = try await fetch(url)
        guard status == 200 else { throw Failure.http(status) }
        let version = try Self.parse(data, target: target, requiresUploadedState: url != Self.channel)
        guard !version.contains("-") else { throw Failure.unreadable }
        return version
    }

    static func parse(_ data: Data, target: String, requiresUploadedState: Bool) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, tag.hasPrefix("rust-v")
        else { throw Failure.unreadable }
        if json["draft"] as? Bool == true { throw Failure.draft }
        let version = String(tag.dropFirst("rust-v".count))
        guard isVersion(version) else { throw Failure.unreadable }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let names = Set(assets.compactMap { asset -> String? in
            if requiresUploadedState || asset["state"] != nil {
                guard asset["state"] as? String == "uploaded" else { return nil }
            }
            guard GitHubReleasesSource.sha256Digest(asset["digest"]) != nil else { return nil }
            return asset["name"] as? String
        })
        guard names.contains("codex-package-\(target).tar.gz"), names.contains("codex-package_SHA256SUMS") else {
            throw Failure.noPackage(target)
        }
        return version
    }

    /// The versions the installer accepts (`validate_version`):
    /// `x.y.z[-alpha[.N[.M]]|-beta[.N]]`. Also what makes a version safe to put
    /// in a URL or a path.
    static func isVersion(_ s: String) -> Bool {
        parse(s) != nil
    }

    /// Numbers, then the pre-release's rank (alpha 0, beta 1, a release 2) and its
    /// own numbers.
    private struct Parsed {
        let core: [Int]
        let rank: Int
        let pre: [Int]
    }

    private static func parse(_ s: String) -> Parsed? {
        guard s.count <= 40 else { return nil }
        let halves = s.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        func numbers<S: StringProtocol>(_ part: S) -> [Int]? {
            let pieces = part.split(separator: ".", omittingEmptySubsequences: false)
            var values: [Int] = []
            for piece in pieces {
                guard !piece.isEmpty, piece.count <= 9, piece.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let value = Int(piece)
                else { return nil }
                values.append(value)
            }
            return values
        }
        guard let core = numbers(halves[0]), core.count == 3 else { return nil }
        guard halves.count == 2 else { return Parsed(core: core, rank: 2, pre: []) }
        let tail = halves[1]
        for (label, rank, most) in [("alpha", 0, 2), ("beta", 1, 1)] where tail.hasPrefix(label) {
            let rest = tail.dropFirst(label.count)
            if rest.isEmpty { return Parsed(core: core, rank: rank, pre: []) }
            guard rest.hasPrefix("."), let pre = numbers(rest.dropFirst()), pre.count <= most else { return nil }
            return Parsed(core: core, rank: rank, pre: pre)
        }
        return nil
    }

    /// Semantic order: `0.160.0-alpha.6.2` < `0.160.0-beta` < `0.160.0` <
    /// `0.161.0-alpha.1`. A string that is not a Codex version sorts below every
    /// one that is, so it is never "newer".
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        switch (parse(a), parse(b)) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        case let (x?, y?):
            for (l, r) in zip(x.core, y.core) where l != r { return l < r ? .orderedAscending : .orderedDescending }
            if x.rank != y.rank { return x.rank < y.rank ? .orderedAscending : .orderedDescending }
            for index in 0..<max(x.pre.count, y.pre.count) {
                let l = index < x.pre.count ? x.pre[index] : -1
                let r = index < y.pre.count ? y.pre[index] : -1
                if l != r { return l < r ? .orderedAscending : .orderedDescending }
            }
            return .orderedSame
        }
    }
}
