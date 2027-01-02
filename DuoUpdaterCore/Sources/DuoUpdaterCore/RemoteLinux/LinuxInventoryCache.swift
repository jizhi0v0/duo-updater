import CryptoKit
import Foundation

/// Display-only inventory. Neither peer verification nor update results can come from disk.
public struct LinuxInventoryCache {
    private struct Inventory: Codable {
        let binding: Data
        let lists: [String: List]
    }

    private struct List: Codable {
        let schema: Int
        let cli: LinuxCLIIdentity
        let receivedAt: Date
        let packages: [LinuxPackageRow]
    }

    private let file: URL
    public init(deviceID: UUID, directory: URL = DuoStateDirectory.cachesBase
        .appendingPathComponent("com.duoupdater.app/RemoteInventory")) {
        file = directory.appendingPathComponent(deviceID.uuidString)
    }

    private func binding(_ destination: RemoteLinuxClient.Destination, _ peer: LinuxSSHIdentity) throws -> Data {
        let fields: [String?] = [file.lastPathComponent, destination.host, destination.port.map(String.init),
                      destination.identityFile?.path, peer.hostKey, peer.account]
        return Data(SHA256.hash(data: try JSONEncoder().encode(fields)))
    }

    public func save(_ snapshots: [LinuxPackageSnapshot], for destination: RemoteLinuxClient.Destination,
                     security: RemoteLinuxClient.Security) throws {
        var lists: [String: List] = [:]
        for snapshot in snapshots where snapshot.operation == .list && security.matches(snapshot.peer) {
            let rows = snapshot.packages.map {
                LinuxPackageRow(name: $0.name, architecture: $0.architecture, installedVersion: $0.installedVersion,
                                held: $0.held, candidateVersion: nil, candidateSources: nil, entryID: $0.entryID)
            }
            lists[snapshot.sourceID] = List(schema: snapshot.schema, cli: snapshot.cli,
                                            receivedAt: snapshot.receivedAt, packages: rows)
        }
        guard !lists.isEmpty else { return }
        let inventory = Inventory(binding: try binding(destination, security.peer), lists: lists)
        let directory = file.deletingLastPathComponent()
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(UUID().uuidString)
        guard files.createFile(atPath: temporary.path, contents: try JSONEncoder().encode(inventory),
                               attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        if rename(temporary.path, file.path) != 0 {
            let code = errno
            try? files.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    public func load(for destination: RemoteLinuxClient.Destination, security: RemoteLinuxClient.Security,
                     sources: [LinuxPackageSource]) -> [LinuxPackageSnapshot] {
        guard let data = try? Data(contentsOf: file),
              let inventory = try? JSONDecoder().decode(Inventory.self, from: data),
              inventory.binding == (try? binding(destination, security.peer)) else {
            remove()
            return []
        }
        return sources.compactMap { source in
            guard let list = inventory.lists[source.id],
                  source.operations["list"]?.contains(list.schema) == true,
                  list.packages.allSatisfy({ $0.candidateVersion == nil && $0.candidateSources == nil }) else {
                return nil
            }
            return LinuxPackageSnapshot(sourceID: source.id, peer: security.peer, operation: .list,
                                        schema: list.schema, cli: list.cli, receivedAt: list.receivedAt,
                                        packages: list.packages, summary: nil, wireOutput: nil)
        }
    }

    public func remove() {
        // A cache entry is always one file. Never recursively remove a directory.
        _ = unlink(file.path)
    }
}
