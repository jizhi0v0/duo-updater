import Foundation

/// One open executable for one detection. Load commands, section reads and
/// update data all use this descriptor, even if an installer replaces the path.
final class RuntimeImage {
    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let length: off_t
        let modified: Int
        let modifiedNanos: Int
        let changed: Int
        let changedNanos: Int

        private init?(_ value: stat) {
            guard value.st_mode & S_IFMT == S_IFREG else { return nil }
            device = value.st_dev
            inode = value.st_ino
            length = value.st_size
            modified = value.st_mtimespec.tv_sec
            modifiedNanos = value.st_mtimespec.tv_nsec
            changed = value.st_ctimespec.tv_sec
            changedNanos = value.st_ctimespec.tv_nsec
        }

        init?(_ file: FileHandle) {
            var value = stat()
            guard fstat(file.fileDescriptor, &value) == 0 else { return nil }
            self.init(value)
        }

        init?(at url: URL) {
            var value = stat()
            guard stat(url.path, &value) == 0 else { return nil }
            self.init(value)
        }

        var cacheKey: String {
            "\(device):\(inode):\(length):\(modified):\(modifiedNanos):\(changed):\(changedNanos)"
        }
    }

    let url: URL
    let file: FileHandle
    let identity: Identity
    lazy var commands = MachOImports.loadCommands(from: file)

    func commands(matching cpuType: UInt32) -> MachOImports.LoadCommands? {
        if commands?.cpuType == cpuType { return commands }
        return MachOImports.loadCommands(from: file, matching: cpuType)
    }

    init?(_ url: URL) {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let identity = Identity(file) else { return nil }
        self.url = url
        self.file = file
        self.identity = identity
    }

    deinit { try? file.close() }

    // A visit to a different image can veto an earlier candidate. Restoring
    // the path must not turn that veto into evidence for a lower priority UI.
    private var invalidated = false
    var isCurrent: Bool {
        guard !invalidated, identity == Identity(file), identity == Identity(at: url) else {
            invalidated = true
            return false
        }
        return true
    }
}

extension AppRuntimeDetector {
    /// The main entry, a delegated UI and a launcher payload can be distinct.
    /// Keep each file open only for this bundle read, including its SDK and feed.
    final class Images {
        private var opened: [String: RuntimeImage?] = [:]

        func image(at url: URL) -> RuntimeImage? {
            if let hit = opened[url.path] { return hit }
            let image = RuntimeImage(url)
            opened[url.path] = .some(image)
            return image
        }

        func linkedLibraries(at url: URL) -> Set<String>? {
            image(at: url)?.commands.map { Set($0.dylibs.keys) }
        }

        func markers(at url: URL) -> Set<BinaryMarker>? {
            guard let image = image(at: url),
                  let section = image.commands?.section("__TEXT", "__cstring") else { return nil }
            return BinaryMarker.read(from: image.file, section: section.range)
        }

        func goBuildInfo(at url: URL) -> GoBuildInfo? { image(at: url)?.goBuildInfo }

        var isCurrent: Bool { opened.values.allSatisfy { $0?.isCurrent != false } }

        func validated(_ reading: Reading) -> Reading {
            guard isCurrent else {
                return Reading(runtime: nil, frameworks: [], binary: nil)
            }
            return reading
        }
    }
}
