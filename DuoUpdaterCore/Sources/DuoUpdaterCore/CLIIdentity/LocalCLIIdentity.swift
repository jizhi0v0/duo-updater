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
        self.init(metadata: info)
    }

    init(metadata info: stat) {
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
            let selected = URL(fileURLWithPath: folder, isDirectory: true)
            let root = selected.resolvingSymlinksInPath()
            guard Self.allowsIdentityScan(selected.path), Self.allowsIdentityScan(root.path),
                  roots.insert(root.path).inserted,
                  let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [],
                      options: [.skipsSubdirectoryDescendants]) else { continue }
            let children = files.prefix(4096).compactMap { ($0 as? URL)?.path }.sorted()
            for path in children {
                guard let file = LocalCLIFile(path), !seen.contains(file.object) else { continue }
                let url = URL(fileURLWithPath: path, isDirectory: false)
                guard url.lastPathComponent != "fx", url.pathExtension.lowercased() != "app",
                      FileManager.default.isExecutableFile(atPath: path),
                      checkIdentifier(url), checkSignature(url) == .vercel else { continue }
                let quarantined = isQuarantined(url)
                let entry = selected.appendingPathComponent(url.lastPathComponent, isDirectory: false)
                // Directory enumeration can spell /var as /private/var.
                let executable = root.appendingPathComponent(url.lastPathComponent, isDirectory: false).path
                guard entry.resolvingSymlinksInPath().path == executable, LocalCLIFile(entry.path) == file else { continue }
                seen.insert(file.object)
                matches.append(FxInstall(path: entry.path, origin: .identified, executable: executable,
                                         version: nil, signature: .vercel, quarantined: quarantined))
            }
        }
        return matches.sorted { $0.path < $1.path }
    }

    static func allowsIdentityScan(_ directory: String) -> Bool {
        // Existing ownership rules match a directory prefix including the slash.
        let path = directory.hasSuffix("/") ? directory : directory + "/"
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
