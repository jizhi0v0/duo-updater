import Darwin
import Foundation
import MachO
import Security

/// A file, independent of its name. Creation time helps distinguish reused
/// inodes. Change time is checked within a scan, never across a rename.
struct LocalCLIFile: Equatable, Sendable {
    struct Object: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanos: Int
    }
    let object: Object
    let size: Int64
    let changeSeconds: Int
    let changeNanos: Int

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o111 != 0, info.st_size > 0 else { return nil }
        object = Object(device: info.st_dev, inode: info.st_ino, birthSeconds: info.st_birthtimespec.tv_sec,
                        birthNanos: info.st_birthtimespec.tv_nsec)
        size = info.st_size
        changeSeconds = info.st_ctimespec.tv_sec
        changeNanos = info.st_ctimespec.tv_nsec
    }
}

extension FxScanner {
    /// Direct executable children in the same directories as ordinary name
    /// discovery. A match outside the provider's paths is for display only.
    func identifiedCopies(in folders: [String], excluding installs: [FxInstall]) -> [FxInstall] {
        var seen = Set(installs.compactMap { $0.executable.flatMap { LocalCLIFile($0)?.object } })
        var roots = Set<String>()
        var matches: [FxInstall] = []
        for folder in folders where folder.hasPrefix("/") {
            let root = URL(fileURLWithPath: folder, isDirectory: true).resolvingSymlinksInPath()
            guard roots.insert(root.path).inserted, Self.allowsIdentityScan(root.path),
                  let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [],
                      options: [.skipsSubdirectoryDescendants]) else { continue }
            let children = files.prefix(4096).compactMap { $0 as? URL }.sorted { $0.path < $1.path }
            for url in children {
                let path = url.path
                guard url.lastPathComponent != "fx", let file = LocalCLIFile(path),
                      !seen.contains(file.object), FileManager.default.isExecutableFile(atPath: path),
                      checkIdentifier(url), checkSignature(url) == .vercel else { continue }
                let quarantined = isQuarantined(url)
                guard LocalCLIFile(path) == file else { continue }
                seen.insert(file.object)
                matches.append(FxInstall(path: path, origin: .identified, executable: path,
                                         version: nil, signature: .vercel, quarantined: quarantined))
            }
        }
        return matches.sorted { $0.path < $1.path }
    }

    static func allowsIdentityScan(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/")
        return !parts.contains("caskroom") && !parts.contains("node_modules")
            && !parts.contains("cellar") && !parts.contains(where: { $0.hasSuffix(".app") })
            && !MiseScanner.isOwnedElsewhere(path) && !FlyctlScanner.isOtherOwner(path)
    }

    /// A cheap identifier lookup before the full seal check. An identifier
    /// alone is never accepted. Avoid reading whole unrelated executables.
    static func hasFxIdentifier(_ url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var magic: UInt32 = 0
        guard read(fd, &magic, 4) == 4,
              [MH_MAGIC_64, FAT_CIGAM, FAT_CIGAM_64, FAT_MAGIC, FAT_MAGIC_64].contains(magic) else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any] else { return false }
        return values[kSecCodeInfoIdentifier as String] as? String == signingIdentifier
    }
}
