import Foundation

struct GeminiAPIRelease: Sendable {
    static let repository = "google-gemini/gemini-api-cli"
    private static let api = URL(string: "https://api.github.com/repos/\(repository)/releases")!
    private static let tagPattern = #"\Av([0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})\z"#

    typealias Fetch = @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data
    var fetch: Fetch = CLIGitHubDownload.get

    struct Archive: Equatable, Sendable {
        let binary: GeminiAPIBinary
        let digest: String

        var url: URL {
            URL(string: "https://github.com/\(GeminiAPIRelease.repository)/releases/download")!
                .appendingPathComponent("v\(binary.version)")
                .appendingPathComponent(Self.name(for: binary.architecture))
        }

        static func name(for architecture: GeminiAPIBinary.Architecture) -> String {
            "gemini-api_Darwin_\(architecture.rawValue).tar.gz"
        }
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

        func archive(for architecture: GeminiAPIBinary.Architecture) -> Archive? {
            let assets = assets.filter { $0.name == Archive.name(for: architecture) }
            guard assets.count == 1, let digest = GitHubReleasesSource.sha256Digest(assets[0].digest) else { return nil }
            return Archive(binary: GeminiAPIBinary(architecture: architecture, version: version), digest: digest)
        }
    }

    enum Failure: LocalizedError {
        case invalidRelease, wrongDigest, wrongBinary

        var errorDescription: String? {
            switch self {
            case .invalidRelease: "GitHub did not return the requested stable Gemini API CLI release."
            case .wrongDigest: "The Gemini API CLI archive did not match the published checksum."
            case .wrongBinary: "The archive did not contain gemini-api of the expected version and architecture."
            }
        }
    }

    static func isVersion(_ version: String) -> Bool {
        version.utf8.count <= 29 && ("v" + version).range(of: tagPattern, options: .regularExpression) != nil
    }

    func latest() async throws -> Published {
        try await published(at: Self.api.appendingPathComponent("latest"), purpose: .versionCheck)
    }

    func tagged(_ version: String) async throws -> Published {
        guard Self.isVersion(version) else { throw Failure.invalidRelease }
        let url = Self.api.appendingPathComponent("tags").appendingPathComponent("v\(version)")
        let release = try await published(at: url, purpose: .install)
        guard release.tag_name == "v" + version else { throw Failure.invalidRelease }
        return release
    }

    private func published(at url: URL, purpose: RequestPurpose) async throws -> Published {
        let data = try await fetch(url, purpose, false, 2 * 1024 * 1024)
        guard let release = try? JSONDecoder().decode(Published.self, from: data), !release.draft, !release.prerelease,
              release.tag_name.hasPrefix("v"), Self.isVersion(release.version)
        else { throw Failure.invalidRelease }
        return release
    }

    func notes(force: Bool) async throws -> Changelog {
        let url = URL(string: Self.api.absoluteString + "?per_page=30")!
        let data = try await fetch(url, .changelog, force, 8 * 1024 * 1024)
        let changelog = await offCooperativePool {
            StructuredChangelogDecoder.decode(String(decoding: data, as: UTF8.self), format: .gitHubReleases,
                                              channel: .stable, maxEntries: nil, tagPattern: Self.tagPattern)
        }
        guard let changelog else { throw CLIToolReleaseNotesError.noSections }
        return changelog
    }

    /// Writes only files inside the caller's private work directory.
    func stage(_ release: Archive, at binary: URL) async throws -> String {
        let archive = binary.appendingPathExtension("tar.gz")
        let data = try await fetch(release.url, .install, false, 32 * 1024 * 1024)
        try await offCooperativePool {
            try data.write(to: archive)
            guard CLIToolTrust.matches(CLIToolTrust.sha256(of: archive), published: release.digest) else {
                throw Failure.wrongDigest
            }
        }
        let bytes = try await StandaloneCLIArchive.executable(
            named: GeminiAPIBinary.name, in: archive, limit: 64 * 1024 * 1024)
        return try await offCooperativePool {
            try bytes.write(to: binary)
            guard GeminiAPIBinary.read(at: binary) == release.binary,
                  let digest = CLIToolTrust.sha256(of: binary)
            else { throw Failure.wrongBinary }
            return digest
        }
    }
}
