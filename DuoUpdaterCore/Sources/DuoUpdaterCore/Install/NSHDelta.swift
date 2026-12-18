import CryptoKit
import Foundation
import libzstd

/// NSH v0.10's zstd prefix is a deterministic GNU tar, not the previous
/// download. The result is the *uncompressed* new tar, with its own digest.
enum NSHDelta {
    struct Hashes: Hashable, Sendable {
        let base, patch, result: String
    }

    // One-shot decoding uses the output as its window. Larger apps and frames
    // without a pledged size take the normal full-download route.
    static let limit = 256 << 20
    enum Failure: Error { case unsupported, mismatch }

    static func rebuild(_ app: URL, patch: URL, hashes: Hashes, workDir: URL) throws -> URL {
        let bytes = try read(patch, limit: limit)
        guard digest(bytes) == hashes.patch else { throw Failure.mismatch }
        let size = bytes.withUnsafeBytes { ZSTD_getFrameContentSize($0.baseAddress, $0.count) }
        guard size > 0, size <= limit else { throw Failure.unsupported }
        let prefix = try baseline(app)
        guard digest(prefix) == hashes.base else { throw Failure.mismatch }
        guard let context = ZSTD_createDCtx() else { throw Failure.unsupported }
        defer { ZSTD_freeDCtx(context) }
        var tar = Data(count: Int(size))
        let written = tar.withUnsafeMutableBytes { out in
            bytes.withUnsafeBytes { input in
                prefix.withUnsafeBytes { dictionary in
                    // The prefix starts with "app/", never the zstd dictionary magic.
                    ZSTD_decompress_usingDict(context, out.baseAddress, out.count,
                                              input.baseAddress, input.count,
                                              dictionary.baseAddress, dictionary.count)
                }
            }
        }
        guard written == tar.count, digest(tar) == hashes.result else { throw Failure.mismatch }
        let file = workDir.appendingPathComponent(UUID().uuidString + ".tar")
        try tar.write(to: file, options: .withoutOverwriting)
        return file
    }

    private static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unsupported }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= limit else { throw Failure.unsupported }
        let data = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard data.count == info.st_size else { throw Failure.mismatch }
        return data
    }

    static func baseline(_ app: URL) throws -> Data {
        var archive = Data()
        try append(app, name: "app", to: &archive)
        archive.append(Data(count: 1024))
        return archive
    }

    /// Match nsh-updater's delta::base: depth-first, byte-sorted, no link
    /// traversal, fixed modes, zero IDs/times, and two terminal zero blocks.
    private static func append(_ path: URL, name: String, to archive: inout Data) throws {
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: path.path)
        let type = attributes[.type] as? FileAttributeType
        let directory = type == .typeDirectory
        let link = type == .typeSymbolicLink
        let member = directory ? name + "/" : name
        let target = link ? try fm.destinationOfSymbolicLink(atPath: path.path) : ""
        // Fall back for GNU long-name extensions rather than truncate a name.
        guard member.utf8.count <= 100, target.utf8.count <= 100,
              archive.count <= limit - 2048 else { throw Failure.unsupported }
        let body = directory || link ? Data() : try read(path, limit: limit - archive.count - 2048)
        var header = [UInt8](repeating: 0, count: 512)
        func put(_ offset: Int, _ value: String) {
            header.replaceSubrange(offset..<(offset + value.utf8.count), with: value.utf8)
        }
        put(0, member)
        put(100, directory ? "0000755" : link ? "0000777" : "0000644")
        put(108, "0000000")
        put(116, "0000000")
        put(124, String(format: "%011o", body.count))
        put(136, "00000000000")
        put(156, directory ? "5" : link ? "2" : "0")
        put(157, target)
        put(257, "ustar  ")
        let checksum = header.reduce(8 * 32) { $0 + Int($1) }
        put(148, String(format: "%07o", checksum))
        archive.append(contentsOf: header)
        archive.append(body)
        archive.append(Data(count: (512 - body.count % 512) % 512))
        if directory {
            let names = try fm.contentsOfDirectory(atPath: path.path)
            for child in names.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) })
                where !child.hasPrefix("._") && !child.hasPrefix(".nsh-updater-") {
                try append(path.appendingPathComponent(child, isDirectory: false),
                           name: name + "/" + child, to: &archive)
            }
        }
    }
}
