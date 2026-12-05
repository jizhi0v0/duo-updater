import Foundation

struct GoReleaseCLI: Sendable {
    enum Tool: Sendable {
        // History: docs/app-audits/gemini-api.md#历史与实测
        case geminiAPI
        // History: docs/app-audits/img-cli.md#历史与实测
        case imgCLI

        var kind: CLIToolKind { self == .geminiAPI ? .geminiAPI : .imgCLI }
        var executable: String { kind.rawValue }
        var repository: String { self == .geminiAPI ? "google-gemini/gemini-api-cli" : "djyde/img-cli" }

        var installDirectoryVariable: String {
            self == .geminiAPI ? "GEMINI_INSTALL_DIR" : "IMG_CLI_INSTALL_DIR"
        }

        func assetName(for architecture: GoReleaseCLIBinary.Architecture) -> String? {
            switch self {
            case .geminiAPI: "gemini-api_Darwin_\(architecture.rawValue).tar.gz"
            case .imgCLI: architecture == .arm64 ? "img-cli_darwin_arm64.tar.gz" : nil
            }
        }
    }

    let tool: Tool
    private var api: URL { URL(string: "https://api.github.com/repos/\(tool.repository)/releases")! }
    private static let tagPattern = #"\Av([0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})\z"#

    typealias Fetch = @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data
    var fetch: Fetch = CLIGitHubDownload.get

    struct Archive: Equatable, Sendable {
        let tool: Tool
        let binary: GoReleaseCLIBinary
        let digest: String
        let assetName: String

        var url: URL {
            URL(string: "https://github.com/\(tool.repository)/releases/download")!
                .appendingPathComponent("v\(binary.version)")
                .appendingPathComponent(assetName)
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
    }

    func archive(in release: Published, for architecture: GoReleaseCLIBinary.Architecture) -> Archive? {
        guard let name = tool.assetName(for: architecture) else { return nil }
        let assets = release.assets.filter { $0.name == name }
        guard assets.count == 1, let digest = GitHubReleasesSource.sha256Digest(assets[0].digest) else { return nil }
        return Archive(tool: tool, binary: .init(architecture: architecture, version: release.version),
                       digest: digest, assetName: name)
    }

    enum Failure: LocalizedError {
        case invalidRelease, wrongDigest, wrongBinary

        var errorDescription: String? {
            switch self {
            case .invalidRelease: "GitHub did not return the requested stable CLI release."
            case .wrongDigest: "The CLI archive did not match the published checksum."
            case .wrongBinary: "The archive did not contain the CLI of the expected version and architecture."
            }
        }
    }

    static func isVersion(_ version: String) -> Bool {
        version.utf8.count <= 29 && ("v" + version).range(of: tagPattern, options: .regularExpression) != nil
    }

    func latest() async throws -> Published {
        try await published(at: api.appendingPathComponent("latest"), purpose: .versionCheck)
    }

    func tagged(_ version: String) async throws -> Published {
        guard Self.isVersion(version) else { throw Failure.invalidRelease }
        let url = api.appendingPathComponent("tags").appendingPathComponent("v\(version)")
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
        let url = URL(string: api.absoluteString + "?per_page=30")!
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
            named: tool.executable, in: archive, limit: 64 * 1024 * 1024)
        return try await offCooperativePool {
            try bytes.write(to: binary)
            let handle = try FileHandle(forReadingFrom: binary)
            defer { try? handle.close() }
            guard GoReleaseCLIBinary.read(from: handle, tool: tool) == release.binary,
                  let digest = CLIToolTrust.sha256(of: binary)
            else { throw Failure.wrongBinary }
            return digest
        }
    }
}
