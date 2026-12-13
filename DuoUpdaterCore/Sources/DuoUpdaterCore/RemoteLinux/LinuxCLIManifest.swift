import Foundation

public struct LinuxCLIManifest: Sendable {
    public struct Build: Decodable, Sendable {
        public let abi: String
        public let version: String
        public let channel: String
        public let build: String
        public let size: Int
        public let sha256: String
        let archive: String

        var managedDirectory: String { "\"$HOME/.local/share/duo/builds/\(sha256)\"" }
        var managedExecutable: String { "\(managedDirectory)/duo" }

        var identity: LinuxCLIIdentity { LinuxCLIIdentity(version: version, build: build, channel: channel) }
    }

    public let builds: [Build]
    let directory: URL

    private struct Document: Decodable {
        let manifestVersion: Int
        let builds: [Build]
    }

    public init(contentsOf url: URL) throws {
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
        guard document.manifestVersion == 1,
              Set(document.builds.map(\.abi)).count == document.builds.count,
              document.builds.allSatisfy({
                  Self.isSHA256($0.sha256) && (1...4 * 1024 * 1024).contains($0.size)
                  && $0.archive == "duo-linux-\($0.abi).tar.gz"
                  && $0.abi.wholeMatch(of: /[a-z0-9_]+/) != nil
              }) else {
            throw RemoteLinuxError.invalidManifest
        }
        builds = document.builds
        directory = url.deletingLastPathComponent()
    }

    public static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
