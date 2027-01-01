import CryptoKit
import Foundation

/// Whole-app feeds packaged by nsh, independent of TSX OTA and delta delivery.
/// Keep explicit recipes first (e.g. Disktree's regular archive and release notes).
public struct NSHUpdateSource: UpdateSource {
    public static let sourceName = "NSH"
    public let name = Self.sourceName
    private let session: URLSession
    public init(session: URLSession = .updates) { self.session = session }

    struct Config: Decodable, Hashable, Sendable {
        let id, version: String
        let github, url, publicKey, source: String?
        let channels: [String: String]?

        static func read(_ app: InstalledApp) -> Config? {
            let file = app.path.appendingPathComponent("Contents/Resources/nsh/assets/nsh-updater.json")
            guard app.nshUpdateEligible, AppRuntimeDetector.permitsBundledFeed(at: app.path),
                  let bytes = try? Data(contentsOf: file),
                  let config = try? JSONDecoder().decode(Self.self, from: bytes),
                  NSHUpdateSource.hasUniqueKeys(bytes),
                  !config.id.isEmpty, config.id == app.bundleID, config.version == app.shortVersion,
                  config.source == nil, config.channels?.isEmpty != false,
                  NSHVersion(config.version) != nil else { return nil }
            return config
        }

        var feed: URL? {
            if let github, url == nil,
               github.wholeMatch(of: #/[A-Za-z0-9-]+/[A-Za-z0-9_.-]+/#) != nil,
               !github.hasSuffix("/."), !github.hasSuffix("/..") {
                return URL(string: "https://github.com/\(github)/releases/latest/download/latest.json")
            }
            guard github == nil, publicKey != nil, let url else { return nil }
            return NSHUpdateSource.https(url)
        }
    }

    private struct Manifest: Decodable {
        let id, version: String
        let notes: String?
        let platforms: [String: Asset]?
        struct Asset: Decodable {
            let url: String
            let sha256: String?
            let size: Int64?
            let deltas: Deltas?

            // An unusable optional patch must not hide the full archive.
            struct Deltas: Decodable {
                struct Fields: Decodable {
                    let from, url, base, sha256, result: String
                    let size: Int64
                }
                let fields: [Fields]
                init(from decoder: Decoder) { fields = (try? [Fields](from: decoder)) ?? [] }
            }

            func patch(from current: String, to version: String, feed: URL) -> DeltaPatch? {
                guard let delta = deltas?.fields.first(where: { $0.from == current }),
                      let size, delta.size > 0, delta.size < size, delta.size <= NSHDelta.limit,
                      [delta.base, delta.sha256, delta.result].allSatisfy({
                          $0.wholeMatch(of: #/[0-9A-Fa-f]{64}/#) != nil
                      }), let url = NSHUpdateSource.https(delta.url, relativeTo: feed) else { return nil }
                var patch = DeltaPatch(fromBuild: current, url: url, size: delta.size, format: .nsh, toVersion: version)
                patch.nshHashes = .init(base: delta.base.lowercased(), patch: delta.sha256.lowercased(),
                                        result: delta.result.lowercased())
                return patch
            }
        }
    }

    /// Binds the offer to the installed feed. When a key is present, the digest
    /// and version come only from the verified, signed manifest.
    struct Archive: Hashable, Sendable {
        let config: Config
        let digest, version: String
        let deltaHashes: NSHDelta.Hashes?
        fileprivate init(config: Config, digest: String, version: String, deltaHashes: NSHDelta.Hashes?) {
            self.deltaHashes = deltaHashes
            self.config = config
            self.digest = digest
            self.version = version
        }
    }

    /// JSONDecoder silently picks one duplicate. NSH's serde structs reject
    /// duplicate fields. Walk only already-decoded JSON, skipping string values.
    private static func hasUniqueKeys(_ data: Data) -> Bool {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return false }
        var objects: [Set<String>] = []
        for token in text.matches(of: #/[\{\}]|"(?:[^"\\]|\\.)*"(?:\s*:)?/#.matchingSemantics(.unicodeScalar)) {
            switch token.0 {
            case "{": objects.append([])
            case "}":
                guard objects.popLast() != nil else { return false }
            default:
                guard token.0.last == ":" else { continue }
                guard !objects.isEmpty, let key = try? JSONDecoder().decode(
                    String.self, from: Data(token.0.dropLast().utf8)),
                    objects[objects.count - 1].insert(key).inserted else { return false }
            }
        }
        return objects.isEmpty
    }

    private static func https(_ raw: String, relativeTo base: URL? = nil) -> URL? {
        guard !raw.isEmpty, !raw.hasPrefix("//"), !raw.contains("\\"),
              let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              url.scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: URLRequest.versionFeedCachePolicy, timeoutInterval: 15)
        request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.versionFeedData(for: request, label: name)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", data.count <= 4 << 20 else { throw URLError(.badServerResponse) }
        return data
    }

    public func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        guard app.runtime == .nsh, !app.isMASApp, !app.isTestFlightApp, !app.isiOSAppOnMac,
              !app.isToolboxManaged, let config = await offCooperativePool({ Config.read(app) }),
              let feed = config.feed else { return nil }
        do {
            guard let result = try await resolve(app, config, feed) else { return nil }
            try Task.checkCancellation()
            await RecipeHealth.shared.recordSuccess(id: config.id, source: name)
            return result
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            await RecipeHealth.shared.recordMiss(id: config.id, source: name, detail: error.localizedDescription)
            throw error
        }
    }

    private func resolve(_ app: InstalledApp, _ config: Config, _ feed: URL) async throws -> RemoteVersion? {
        let bytes = try await fetch(feed)
        if let key = config.publicKey {
            let sig = try await fetch(URL(string: "latest.json.sig", relativeTo: feed)!.absoluteURL)
            guard let raw = Data(base64Encoded: key.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let signature = Data(base64Encoded: String(decoding: sig, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)),
                  try Curve25519.Signing.PublicKey(rawRepresentation: raw)
                    .isValidSignature(signature, for: Data("nsh-updater-manifest\0".utf8) + bytes)
            else { throw URLError(.cannotDecodeContentData) }
        }
        let manifest = try JSONDecoder().decode(Manifest.self, from: bytes)
        guard Self.hasUniqueKeys(bytes), manifest.id == config.id, NSHVersion(manifest.version) != nil
        else { throw URLError(.cannotParseResponse) }
        guard let asset = manifest.platforms?["macos-aarch64"] else { return nil }
        guard let size = asset.size, size > 0, let hash = asset.sha256,
              hash.wholeMatch(of: #/[0-9A-Fa-f]{64}/#) != nil,
              let archive = Self.https(asset.url, relativeTo: feed),
              archive.path.hasSuffix(".tar.gz") else { throw URLError(.cannotParseResponse) }
        let digest = hash.lowercased()
        let team = await offCooperativePool { try? SignatureVerifier.teamIdentifier(at: app.path) }
        var trust = InstallTrust.developerID
        var canInstall = true
        if team == nil {
            if config.publicKey != nil {
                trust = .nshSignatureOnly
            } else if let repo = config.github {
                // A checksum in an unsigned manifest alone cannot unlock digest-only installs.
                canInstall = try await githubConfirms(repo, archive, digest, size)
                trust = .publishedDigestOnly
            }
        }
        // Digest-only consent covers the GitHub release archive alone.
        let patch = trust == .publishedDigestOnly ? nil
            : asset.patch(from: config.version, to: manifest.version, feed: feed)
        let notes = manifest.notes.flatMap {
            AppcastMarkdownParser.entry(from: $0, version: manifest.version, date: nil)
        }
        var remote = RemoteVersion(
            shortVersion: manifest.version, version: nil, marketingMatchesBundle: true,
            downloadURL: archive, pageURL: config.github.flatMap { URL(string: "https://github.com/\($0)/releases/latest") },
            downloadSize: size, sourceName: name, vendorInstallerKind: canInstall ? .tarGz : nil,
            requiresExactPackageVersion: true, expectedSHA256: canInstall ? digest : nil, installTrust: trust,
            structuredChangelog: notes.map { Changelog(entries: [$0]) }, deltas: patch.map { [$0] } ?? [])
        remote.nshArchive = Archive(config: config, digest: digest, version: manifest.version,
                                    deltaHashes: patch?.nshHashes)
        return remote
    }

    private func githubConfirms(_ repo: String, _ archive: URL, _ digest: String, _ size: Int64) async throws -> Bool {
        guard !archive.hasDirectoryPath,
              let api = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return false }
        let data: Data
        do {
            data = try await fetch(api)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            try Task.checkCancellation()
            return false
        }
        guard let release = GitHubReleasesSource.releases(from: data, list: false).first,
              !release.isDraft, !release.isPrerelease else { return false }
        let latest = URL(string: "https://github.com/\(repo)/releases/latest/download/")
        let directory = archive.deletingLastPathComponent()
        return release.assets.contains { asset in
            // The same filename can be escaped differently in the two feeds.
            return (directory == latest || directory == asset.url.deletingLastPathComponent())
                && archive.lastPathComponent.utf8.elementsEqual(asset.name.utf8)
                && asset.size == size && release.assetDigests[asset.name] == digest
        }
    }
}

/// NSH compares SemVer precedence, including prerelease identifiers but ignoring +build.
struct NSHVersion: Comparable {
    private let core: [UInt64]
    private let pre: [Substring]

    init?(_ raw: String) {
        guard let match = raw.wholeMatch(of: #/(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?/#)
        else { return nil }
        core = [match.1, match.2, match.3].compactMap { UInt64($0) }
        pre = match.4?.split(separator: ".") ?? []
        guard core.count == 3, !pre.contains(where: {
            $0.count > 1 && $0.first == "0" && $0.allSatisfy(\.isNumber)
        }) else { return nil }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core) }
        if lhs.pre.isEmpty != rhs.pre.isEmpty { return rhs.pre.isEmpty }
        return lhs.pre.lexicographicallyPrecedes(rhs.pre) { a, b in
            let an = a.allSatisfy(\.isNumber), bn = b.allSatisfy(\.isNumber)
            if an != bn { return an }
            if an && a.count != b.count { return a.count < b.count }
            return a < b
        }
    }
}
