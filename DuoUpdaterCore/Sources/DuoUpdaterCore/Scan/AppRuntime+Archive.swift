import CryptoKit
import Darwin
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
              (json + 4...json + 7).contains(payload), start <= UInt64(key.length),
              let data = try? file.read(upToCount: Int(json)), data.count == json else { return false }
        if let digest {
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest.lowercased() == actual else { return false }
        }
        guard let index = try? JSONDecoder().decode(Index.self, from: data) else { return false }
        let available = UInt64(key.length) - start
        var usesExternalFile = false
        func manifestBytes() -> Data? {
            guard let record = index.record("package.json", available: available),
                  record.size <= 512 * 1024 else { return nil }
            let source: FileHandle
            if record.unpacked == true {
                usesExternalFile = true
                guard let external = record.openExternal("package.json", beside: url) else { return nil }
                source = external
            } else {
                guard let offset = record.offset.flatMap(UInt64.init),
                      (try? file.seek(toOffset: start + offset)) != nil else { return nil }
                source = file
            }
            defer { if source !== file { try? source.close() } }
            guard let bytes = try? source.read(upToCount: Int(record.size)), bytes.count == record.size
            else { return nil }
            return bytes
        }
        let entry: String
        if let main {
            // Unpacked package.json pointing into a named archive.
            entry = main
        } else {
            guard let bytes = manifestBytes(),
                  let package = try? JSONDecoder().decode(Package.self, from: bytes) else { return false }
            entry = package.main ?? "index.js"
        }
        func hasEntry(_ path: String) -> Bool {
            guard let record = index.record(path, available: available) else { return false }
            guard record.unpacked == true else { return true }
            usesExternalFile = true
            guard let external = record.openExternal(path, beside: url) else { return false }
            try? external.close()
            return true
        }
        guard !entry.isEmpty, !(entry as NSString).isAbsolutePath, !entry.utf8.contains(0),
              !(entry as NSString).pathComponents.contains(".."),
              [entry, entry + ".js", entry + "/index.js"].contains(where: hasEntry),
              key == Identity(file, main: main, digest: digest) else { return false }
        // A sibling edit need not change the archive inode or timestamps.
        if usesExternalFile { return true }
        verified.withLock {
            if $0.count >= 256 { $0.removeAll(keepingCapacity: true) }
            $0[url.path] = key
        }
        return true
    }

    private struct Package: Decodable { let main: String? }
    private struct Record: Decodable {
        let size: UInt64
        let offset: String?
        let unpacked: Bool?

        /// The caller already checked the archive's ownership. Anchor the
        /// sibling lookup there and forbid links anywhere below that directory.
        func openExternal(_ path: String, beside archive: URL) -> FileHandle? {
            let parent = archive.deletingLastPathComponent()
            guard !(path as NSString).pathComponents.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }),
                  parent.resolvingSymlinksInPath().path == archive.resolvingSymlinksInPath().deletingLastPathComponent().path
            else { return nil }
            let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard directory >= 0 else { return nil }
            defer { close(directory) }
            let relative = archive.lastPathComponent + ".unpacked/" + path
            let fd = openat(directory, relative, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            var metadata = stat()
            guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_size == size else {
                close(fd)
                return nil
            }
            return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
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
            let parts = (path as NSString).pathComponents.filter { $0 != "." && $0 != "/" }
            guard let last = parts.last else { return nil }
            var files = root
            for part in parts.dropLast() {
                let name = Key(stringValue: String(part))
                guard let node = try? files.nestedContainer(keyedBy: Key.self, forKey: name),
                      let children = try? node.nestedContainer(keyedBy: Key.self, forKey: .files) else { return nil }
                files = children
            }
            guard let item = try? files.decode(Record.self, forKey: Key(stringValue: String(last))),
                  item.size > 0 else { return nil }
            if item.unpacked == true { return item.offset == nil ? item : nil }
            guard let offset = item.offset.flatMap(UInt64.init),
                  offset <= available, item.size <= available - offset else { return nil }
            return item
        }
    }
}
