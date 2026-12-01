import Foundation

struct LoreRelease: Sendable {
    private static let repository = "EpicGames/lore"
    private static let api = URL(string: "https://api.github.com/repos/\(repository)/releases")!
    private static let downloads = URL(string: "https://github.com/\(repository)/releases/download")!
    static let versionPattern = #"[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}"#
    private static let tagPattern = #"\Av("# + versionPattern + #")\z"#

    typealias Fetch = @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data
    var fetch: Fetch = CLIGitHubDownload.get

    struct Archive: Sendable, Equatable {
        let version: String
        let digest: String

        var url: URL {
            downloads.appendingPathComponent("v\(version)").appendingPathComponent(Self.name(version))
        }

        static func name(_ version: String) -> String { "lore-v\(version)-aarch64-apple-darwin.tar.gz" }
    }

    struct Published: Decodable, Sendable {
        struct Asset: Decodable, Sendable {
            let name: String
            let digest: String?
        }

        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        var version: String { String(tag_name.dropFirst()) }

        var archive: Archive? {
            let matches = assets.filter { $0.name == Archive.name(version) }
            guard matches.count == 1, let digest = GitHubReleasesSource.sha256Digest(matches[0].digest) else {
                return nil
            }
            return Archive(version: version, digest: digest)
        }
    }

    enum Failure: LocalizedError {
        case invalidRelease, wrongDigest, wrongBinary

        var errorDescription: String? {
            switch self {
            case .invalidRelease: "GitHub did not return the requested stable Lore CLI release."
            case .wrongDigest: "The Lore CLI archive did not match the published checksum."
            case .wrongBinary: "The Lore CLI archive did not contain the signed Apple Silicon executable."
            }
        }
    }

    func latest() async throws -> Published {
        try await published(at: Self.api.appendingPathComponent("latest"), purpose: .versionCheck)
    }

    func tagged(_ version: String) async throws -> Published {
        guard ("v" + version).range(of: Self.tagPattern, options: .regularExpression) != nil else {
            throw Failure.invalidRelease
        }
        let url = Self.api.appendingPathComponent("tags").appendingPathComponent("v" + version)
        let release = try await published(at: url, purpose: .install)
        guard release.version == version else { throw Failure.invalidRelease }
        return release
    }

    private func published(at url: URL, purpose: RequestPurpose) async throws -> Published {
        let data = try await fetch(url, purpose, false, 2 * 1024 * 1024)
        guard let release = try? JSONDecoder().decode(Published.self, from: data),
              !release.draft, !release.prerelease,
              release.tag_name.range(of: Self.tagPattern, options: .regularExpression) != nil
        else { throw Failure.invalidRelease }
        return release
    }

    func notes(force: Bool) async throws -> Changelog {
        let url = URL(string: Self.api.absoluteString + "?per_page=30")!
        let data = try await fetch(url, .changelog, force, 8 * 1024 * 1024)
        let changelog = await offCooperativePool {
            StructuredChangelogDecoder.decodeGitHubReleases(
                String(decoding: data, as: UTF8.self), channel: .stable, maxEntries: nil, tagPattern: Self.tagPattern,
                rewritingBody: { body, _ in Self.releaseNotes(in: body) }
            )
        }
        guard let changelog else { throw CLIToolReleaseNotesError.noSections }
        return changelog
    }

    // The published notes sit between download and installer boilerplate.
    private static func releaseNotes(in body: String) -> String {
        guard let heading = body.range(of: #"(?m)^## Release Notes[ \t]*\r?$"#, options: .regularExpression)
        else { return "" }
        let rest = body[heading.upperBound...]
        let end = rest.range(of: #"(?m)^##[ \t]+"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    /// Read just the regular ./lore member; archive paths never reach the filesystem.
    func stage(_ release: Archive, at binary: URL) async throws {
        let archive = binary.appendingPathExtension("tar.gz")
        let data = try await fetch(release.url, .install, false, 64 * 1024 * 1024)
        try await offCooperativePool {
            try data.write(to: archive, options: .withoutOverwriting)
            guard CLIToolTrust.matches(CLIToolTrust.sha256(of: archive), published: release.digest) else {
                throw Failure.wrongDigest
            }
        }
        let bytes = try await StandaloneCLIArchive.executable(named: "./lore", in: archive, limit: 128 * 1024 * 1024)
        try await offCooperativePool {
            try LoreProvider.writeExecutable(bytes, to: binary)
            guard LoreProvider.isEpicBinary(binary) else { throw Failure.wrongBinary }
        }
    }
}
