import CryptoKit
import Darwin
import Foundation

/// One verified Linux projection per invocation. The bundled constants
/// authenticate r4 only. Replies are bound to the actual bytes sent.
struct BundledFingerprintIndex {
    static let revision: UInt32 = 4
    static let digest = "405e3edadb72e9837eb4da2e2e09e7e43a377b4916e2ccf42f0166bf99abcef8"
    private static let indexLimit = 8 << 20
    let input: FileHandle
    let releases: [String: LinuxReleaseFingerprint]
    let store: FingerprintStore
    let catalogRevision: UInt32
    let catalogDigest: String
    private let cache: CLICatalogCache?
    private let view: CLICatalogView

    /// Only retained until the history transaction finishes. In particular,
    /// the workbench never keeps a full catalog per displayed host.
    struct Catalog: Sendable {
        let view: CLICatalogView
        let store: FingerprintStore
    }
    var catalog: Catalog { .init(view: view, store: store) }

    init(input: FileHandle, releases: [String: LinuxReleaseFingerprint], view: CLICatalogView = .bundled,
         digest: String = Self.digest, cache: CLICatalogCache? = nil) {
        self.input = input
        self.releases = releases
        self.catalogRevision = view.revision
        self.catalogDigest = digest
        self.cache = cache
        self.view = view
        store = FingerprintStore(releases.values.compactMap { release in
            guard let product = CLIProduct.allCases.first(where: { $0.name == release.name }) else { return nil }
            return CLIArtifact(product: product, platform: .linux, architecture: release.architecture,
                               version: release.installedVersion, sha256: release.sha256, size: release.size,
                               publisher: release.publisher)
        })
    }

    static func load(from directories: [URL], request: LinuxObservationRequest? = nil,
                     cache: CLICatalogCache = .shared) throws -> Self {
        do {
            let view = try cache.current()
            let index: Index
            let data: Data
            if view.revision == revision {
                guard let bundle = directories.lazy.compactMap({ try? loadCandidate($0) }).first
                else { throw CLICatalogError.unavailable }
                let entries = bundle.index.entries.filter { !view.revoked.contains($0.sha256) }
                index = Index(schema: 1, revision: revision, entries: entries)
                data = entries.count == bundle.index.entries.count ? bundle.data : try index.encoded()
            } else {
                let entries = view.records.filter { $0.platform == .linux }.map { record in
                    Entry(arch: record.architecture, name: record.product.name, publisher: record.publisher,
                          sha256: record.sha256, size: record.size, version: record.version)
                }
                index = Index(schema: 1, revision: view.revision, entries: entries)
                data = try index.encoded()
            }
            guard !index.entries.isEmpty, data.count <= indexLimit else { throw CLICatalogError.unavailable }
            return try make(index, data: data, request: request, view: view, cache: cache)
        } catch {
            throw RemoteLinuxError.invalidFingerprintIndex
        }
    }

    private static func loadCandidate(_ directory: URL) throws -> (index: Index, data: Data) {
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
        let format = LinuxReleaseFingerprint.Format()
        for entry in index.entries { try entry.release.validate(using: format) }
        return (index, data)
    }

    private static func make(_ index: Index, data: Data, request: LinuxObservationRequest?,
                             view: CLICatalogView, cache: CLICatalogCache) throws -> Self {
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
        let releases = Dictionary(uniqueKeysWithValues: index.entries.map { ($0.sha256, $0.release) })
        let catalog = Self(input: input, releases: releases, view: view,
                           digest: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), cache: cache)
        guard catalog.store.artifacts.count == index.entries.count else { throw RemoteLinuxError.invalidFingerprintIndex }
        return catalog
    }

    func verify(_ snapshot: LinuxPackageSnapshot) throws {
        if let cache, (try? cache.isCurrent(view)) != true { throw RemoteLinuxError.invalidFingerprintIndex }
        guard snapshot.fingerprints?.indexRevision == Int(catalogRevision),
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

    private struct Entry: Codable {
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

    private struct Index: Codable {
        let schema: Int
        let revision: UInt32
        let entries: [Entry]

        func encoded() throws -> Data {
            try CLICatalogManifest.encode(self) + Data([10])
        }
    }
}
