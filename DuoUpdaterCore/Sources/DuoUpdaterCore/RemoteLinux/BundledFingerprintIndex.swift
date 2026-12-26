import CryptoKit
import Darwin
import Foundation

/// Bind each SSH query and its response to the exact index shipped with this build.
struct BundledFingerprintIndex {
    static let revision: UInt32 = 4
    static let digest = "405e3edadb72e9837eb4da2e2e09e7e43a377b4916e2ccf42f0166bf99abcef8"
    private static let indexLimit = 8 << 20
    let input: FileHandle
    let releases: [String: LinuxReleaseFingerprint]
    let store: FingerprintStore

    init(input: FileHandle, releases: [String: LinuxReleaseFingerprint]) {
        self.input = input
        self.releases = releases
        store = FingerprintStore(releases.values.compactMap { release in
            guard let product = CLIProduct.allCases.first(where: { $0.name == release.name }) else { return nil }
            return CLIArtifact(product: product, platform: .linux, architecture: release.architecture,
                               version: release.installedVersion, sha256: release.sha256, size: release.size,
                               publisher: release.publisher)
        })
    }

    static func load(from directories: [URL], request: LinuxObservationRequest? = nil) throws -> Self {
        for directory in directories {
            if let index = try? loadCandidate(directory, request: request) { return index }
        }
        throw RemoteLinuxError.invalidFingerprintIndex
    }

    private static func loadCandidate(_ directory: URL, request: LinuxObservationRequest?) throws -> Self {
        let url = directory.appending(path: "fingerprints-r\(revision).json")
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw RemoteLinuxError.invalidFingerprintIndex }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= indexLimit,
              let data = try file.read(upToCount: indexLimit + 1), data.count == info.st_size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw RemoteLinuxError.invalidFingerprintIndex }
        let index = try JSONDecoder().decode(Index.self, from: data)
        guard index.schema == 1, index.revision == revision, !index.entries.isEmpty,
              Set(index.entries.map(\.sha256)).count == index.entries.count
        else { throw RemoteLinuxError.invalidFingerprintIndex }
        for entry in index.entries { try entry.release.validate() }

        // An anonymous copy binds SSH input to the bytes checked above.
        guard let file = tmpfile() else { throw RemoteLinuxError.invalidFingerprintIndex }
        defer { fclose(file) }
        let copy = dup(fileno(file))
        guard copy >= 0 else { throw RemoteLinuxError.invalidFingerprintIndex }
        let input = FileHandle(fileDescriptor: copy, closeOnDealloc: true)
        if let request {
            try input.write(contentsOf: JSONEncoder().encode(request) + Data([10]))
        }
        try input.write(contentsOf: data)
        try input.seek(toOffset: 0)
        let catalog = Self(input: input, releases: Dictionary(uniqueKeysWithValues: index.entries.map { ($0.sha256, $0.release) }))
        guard catalog.store.artifacts.count == index.entries.count else { throw RemoteLinuxError.invalidFingerprintIndex }
        return catalog
    }

    func verify(_ snapshot: LinuxPackageSnapshot) throws {
        guard snapshot.fingerprints?.indexRevision == Int(Self.revision),
              snapshot.fingerprints?.indexState == .current else { throw RemoteLinuxError.invalidResponse }
        for row in snapshot.packages {
            guard let match = row.fingerprint, releases[match.sha256] == match else {
                throw RemoteLinuxError.invalidResponse
            }
        }
    }

    func identified(_ snapshot: LinuxPackageSnapshot) throws -> LinuxPackageSnapshot {
        try verify(snapshot)
        var result = snapshot
        for row in snapshot.packages {
            guard let release = row.fingerprint, let id = row.entryID,
                  let artifact = store.match(sha256: release.sha256, platform: .linux,
                                             architecture: row.architecture, size: release.size)
            else { throw RemoteLinuxError.invalidResponse }
            result.identifications[id] = .exact(artifact)
        }
        return result
    }

    private struct Entry: Decodable {
        let arch: String
        let name: String
        let publisher: String
        let sha256: String
        let size: Int
        let version: String

        var release: LinuxReleaseFingerprint {
            .init(publisher: publisher, sha256: sha256, size: size, name: name,
                  architecture: arch, installedVersion: version, installation: "unknown")
        }
    }

    private struct Index: Decodable {
        let schema: Int
        let revision: UInt32
        let entries: [Entry]
    }
}
