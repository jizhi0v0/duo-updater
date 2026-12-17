import Darwin
import Foundation

/// Private per-user cache. Keep the directory pinned through state replacement and slot selection.
final class FingerprintFiles: Sendable {
    enum CacheError: Error { case absent }
    let fd: Int32

    // A private mode alone cannot exclude inherited macOS access grants.
    private static func privateAccess(_ file: Int32) -> Bool {
        guard let acl = acl_get_fd(file) else { return errno == ENOENT }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        var position = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, position, &entry) == 0 {
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(entry, &tag) == 0, tag == ACL_EXTENDED_DENY else { return false }
            position = ACL_NEXT_ENTRY.rawValue
        }
        return errno == EINVAL
    }

    init(_ directory: String, create: Bool = false) throws {
        if create {
            let parent = URL(filePath: directory, directoryHint: .isDirectory).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            // Foundation may set attributes after creation. Other processes must never see a public cache.
            guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { throw RemoteLinuxError.invalidManifest }
        }
        let descriptor = open(directory, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        if descriptor < 0, errno == ENOENT { throw CacheError.absent }
        guard descriptor >= 0 else { throw RemoteLinuxError.invalidManifest }
        var meta = stat()
        guard fstat(descriptor, &meta) == 0, meta.st_uid == geteuid(), meta.st_mode & 0o077 == 0, Self.privateAccess(descriptor) else {
            close(descriptor)
            throw RemoteLinuxError.invalidManifest
        }
        fd = descriptor
    }

    deinit { close(fd) }

    // The cache directory itself is the common inode, including during initial creation.
    func tryLock() throws -> Bool {
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
        guard errno == EWOULDBLOCK else { throw RemoteLinuxError.invalidManifest }
        return false
    }

    func read(_ name: String, limit: Int) throws -> Data? {
        let file = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if file < 0, errno == ENOENT { return nil }
        guard file >= 0 else { throw RemoteLinuxError.invalidManifest }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              Self.privateAccess(file), info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_size > 0, info.st_size <= limit,
              let bytes = try handle.read(upToCount: limit + 1), bytes.count == info.st_size
        else { throw RemoteLinuxError.invalidManifest }
        return bytes
    }

    /// Look for retained indexes or commitments if the state file disappeared.
    /// Open a fresh cursor on this pinned directory rather than resolving the path again.
    func hasStoredDigests() throws -> Bool {
        let cursor = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard cursor >= 0 else { throw RemoteLinuxError.invalidManifest }
        guard let directory = fdopendir(cursor) else {
            close(cursor)
            throw RemoteLinuxError.invalidManifest
        }
        defer { closedir(directory) }
        guard let offset = MemoryLayout<dirent>.offset(of: \.d_name) else { throw RemoteLinuxError.invalidManifest }
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                guard errno == 0 else { throw RemoteLinuxError.invalidManifest }
                return false
            }
            guard entry.pointee.d_namlen == 64 else { continue }
            // Darwin returns variable-length records. Avoid copying the fixed-size d_name tuple.
            let name = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry).advanced(by: offset), count: 64)
            if LinuxCLIManifest.isSHA256(String(decoding: name, as: UTF8.self)) { return true }
        }
    }

    func index(_ digest: String) -> Data? {
        guard LinuxCLIManifest.isSHA256(digest),
              let data = try? read(digest, limit: FingerprintTrust.indexLimit),
              FingerprintTrust.hash(data) == digest else { return nil }
        return data
    }

    func store(_ data: Data, as name: String) throws {
        let temporary = ".pending-" + UUID().uuidString
        let file = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw RemoteLinuxError.invalidManifest }
        let writer = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        do {
            guard Self.privateAccess(file) else { throw RemoteLinuxError.invalidManifest }
            try writer.write(contentsOf: data)
            try writer.synchronize()
            try writer.close()
            guard renameat(fd, temporary, fd, name) == 0 else { throw RemoteLinuxError.invalidManifest }
        } catch {
            unlinkat(fd, temporary, 0)
            throw error
        }
    }
}
