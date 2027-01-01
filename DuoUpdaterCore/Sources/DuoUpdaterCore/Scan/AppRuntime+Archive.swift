import CryptoKit
import Foundation
import Synchronization

/// A launcher can ship an arbitrary ASAR alongside its own resources. Require
/// an actual application entry. Read only the index and small manifest, never
/// execute or extract a script, and keep no archive contents after the scan.
enum DesktopArchive {
    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let length: off_t
        let modified: Int
        let modifiedNanos: Int
        let changed: Int
        let changedNanos: Int
        let main: String?
        let digest: String?

        init?(_ file: FileHandle, main: String?, digest: String?) {
            var value = stat()
            guard fstat(file.fileDescriptor, &value) == 0, value.st_size > 16 else { return nil }
            device = value.st_dev
            inode = value.st_ino
            length = value.st_size
            modified = value.st_mtimespec.tv_sec
            modifiedNanos = value.st_mtimespec.tv_nsec
            changed = value.st_ctimespec.tv_sec
            changedNanos = value.st_ctimespec.tv_nsec
            self.main = main
            self.digest = digest
        }
    }
    private static let verified = Mutex<[String: Identity]>([:])

    static func containsApplication(_ url: URL, main: String? = nil, digest: String? = nil) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let key = Identity(file, main: main, digest: digest) else { return false }
        if verified.withLock({ $0[url.path] == key }) { return true }
        guard let prefix = try? file.read(upToCount: 16), prefix.count == 16 else { return false }
        func word(_ offset: Int) -> UInt64 {
            UInt64(prefix.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
        }
        let header = word(4), payload = word(8), json = word(12)
        let start = header + 8
        guard word(0) == 4, header == payload + 4, payload % 4 == 0,
              json >= 12, json <= AsarEntryReader.headerByteLimit,
              (json + 4...json + 7).contains(payload), start < UInt64(key.length),
              let data = try? file.read(upToCount: Int(json)), data.count == json else { return false }
        if let digest {
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest.lowercased() == actual else { return false }
        }
        guard let index = try? JSONDecoder().decode(Index.self, from: data) else { return false }
        let available = UInt64(key.length) - start
        let entry: String
        if let main {
            // Unpacked package.json pointing into a named archive.
            entry = main
        } else {
            guard let record = index.record("package.json", available: available),
                  record.size <= 512 * 1024, let offset = UInt64(record.offset),
                  (try? file.seek(toOffset: start + offset)) != nil,
                  let bytes = try? file.read(upToCount: Int(record.size)), bytes.count == record.size,
                  let package = try? JSONDecoder().decode(Package.self, from: bytes) else { return false }
            entry = package.main ?? "index.js"
        }
        guard !entry.isEmpty, !entry.hasPrefix("/"), !entry.split(separator: "/").contains(".."),
              [entry, entry + ".js", entry + "/index.js"].contains(where: {
                  index.record($0, available: available) != nil
              }), key == Identity(file, main: main, digest: digest) else { return false }
        verified.withLock {
            if $0.count >= 256 { $0.removeAll(keepingCapacity: true) }
            $0[url.path] = key
        }
        return true
    }

    private struct Package: Decodable { let main: String? }
    private struct Record: Decodable {
        let size: UInt64
        let offset: String
        let unpacked: Bool?
    }

    // Decode just the named paths. Materializing every child in a large
    // archive would allocate thousands of dictionaries per inventory pass.
    private struct Index: Decodable {
        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
            static let files = Key(stringValue: "files")
        }
        private let root: KeyedDecodingContainer<Key>

        init(from decoder: Decoder) throws {
            let node = try decoder.container(keyedBy: Key.self)
            root = try node.nestedContainer(keyedBy: Key.self, forKey: .files)
        }

        func record(_ path: String, available: UInt64) -> Record? {
            let parts = path.split(separator: "/").filter { $0 != "." }
            guard let last = parts.last else { return nil }
            var files = root
            for part in parts.dropLast() {
                let name = Key(stringValue: String(part))
                guard let node = try? files.nestedContainer(keyedBy: Key.self, forKey: name),
                      let children = try? node.nestedContainer(keyedBy: Key.self, forKey: .files) else { return nil }
                files = children
            }
            guard let item = try? files.decode(Record.self, forKey: Key(stringValue: String(last))),
                  item.unpacked != true, item.size > 0, let offset = UInt64(item.offset),
                  offset <= available, item.size <= available - offset else { return nil }
            return item
        }
    }
}
