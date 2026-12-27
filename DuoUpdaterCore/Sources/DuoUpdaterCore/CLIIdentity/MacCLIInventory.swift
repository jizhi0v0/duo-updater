import CryptoKit
import Darwin
import Foundation
import MachO

/// The catalog is deliberately separate from path-based discovery. Only
/// matching lengths and Mach-O architectures warrant a full untracked read.
struct MacReleaseIndex {
    let store: FingerprintStore
    let candidates: [Int64: Set<String>]

    init(_ view: CLICatalogView, excluding product: CLIProduct? = nil) {
        let entries = view.records.filter { $0.platform == .macOS && $0.product != product }
        store = FingerprintStore(entries)
        candidates = Dictionary(grouping: entries, by: { Int64($0.size) }).mapValues { Set($0.map(\.architecture)) }
    }

    func architecture(_ fd: Int32) throws -> String? {
        var header = mach_header_64()
        guard pread(fd, &header, 8, 0) == 8 else { throw MacCLIInventory.Failure.unavailable }
        switch header.magic {
        case MH_MAGIC_64:
            if header.cputype == CPU_TYPE_ARM64 { return "arm64" }
            if header.cputype == CPU_TYPE_X86_64 { return "x86_64" }
            return nil
        case FAT_CIGAM, FAT_CIGAM_64, FAT_MAGIC, FAT_MAGIC_64: return "universal"
        default: return nil
        }
    }
}

/// Use the directory grant only for direct children. A provider's conventional
/// path and the user's explicit paths grant no access to their siblings.
struct MacCLISelection: Sendable {
    let folders: Set<String>
    let files: Set<String>

    init(folders: [String], files: [String]) {
        self.folders = Set(folders.filter { $0.hasPrefix("/") })
        self.files = Set(files.map { ($0 as NSString).expandingTildeInPath }.filter { $0.hasPrefix("/") })
    }

    var scope: CLIHistoryScope {
        let roots = folders.sorted().map { "d\0" + $0 } + files.sorted().map { "f\0" + $0 }
        return .init(account: CLIIdentityToken.digest("uid\0\(getuid())"),
                     identity: CLIIdentityToken.digest(roots.joined(separator: "\0")))
    }

    func snapshot() throws -> MacCLIInventory {
        var directories = Set<String>()
        var selected: [String: Set<String>] = [:]
        func canonical(_ raw: String) -> String? {
            guard FxScanner.allowsIdentityScan(raw) else { return nil }
            let resolved = URL(fileURLWithPath: raw, isDirectory: true).resolvingSymlinksInPath().path
            return FxScanner.allowsIdentityScan(resolved) ? resolved : nil
        }
        for path in folders {
            if let root = canonical(path) { directories.insert(root) }
        }
        for path in files {
            let url = URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
            guard let root = canonical(url.deletingLastPathComponent().path), !directories.contains(root) else { continue }
            selected[root, default: []].insert(url.lastPathComponent)
        }
        var inventory = MacCLIInventory()
        for root in directories.union(selected.keys).sorted() {
            try inventory.observe(directory: root, only: selected[root])
        }
        return inventory
    }
}

struct MacCLIInventory: Equatable, Sendable {
    enum Failure: Error { case unavailable, unstable, limit }
    struct File: Equatable, Sendable {
        let path: String
        let volume: String
        let stamp: LocalCLIFile
        let executable: Bool
        let inScanFolder: Bool

        func token(_ salt: String) -> String {
            let object = stamp.object
            return CLIIdentityToken.digest("mac-object\0\(salt)\0\(volume)\0\(object.inode)\0\(object.birthSeconds)\0\(object.birthNanos)")
        }

        /// Only the scoped token and a verified public release can escape
        /// this read. The plain digest for an unknown file is never saved.
        struct Content {
            let token: String
            let artifact: CLIArtifact?
        }

        func content(salt: String, remaining: inout Int64, targeted: Bool = true,
                     index: MacReleaseIndex = MacReleaseIndex(.bundled)) throws -> Content? {
            guard executable, stamp.size > 0 else { throw Failure.unavailable }
            return try Self.read(path, stamp: stamp, salt: salt, remaining: &remaining, targeted: targeted, index: index)
        }

        static func read(_ path: String, stamp: LocalCLIFile, salt: String, remaining: inout Int64,
                         targeted: Bool, index: MacReleaseIndex) throws -> Content? {
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw Failure.unavailable }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            func stable() -> Bool {
                var info = stat()
                return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
                    && LocalCLIFile(metadata: info) == stamp && LocalCLIFile(path) == stamp
            }
            guard stable() else { throw Failure.unstable }
            var arch: String?
            if let candidates = index.candidates[stamp.size], let cpu = try index.architecture(fd), candidates.contains(cpu) {
                arch = cpu
            }
            guard targeted || arch != nil else { return nil }
            guard stamp.size <= remaining else { throw Failure.limit }
            remaining -= stamp.size
            var hash = SHA256()
            var release = arch == nil ? nil : SHA256()
            hash.update(data: Data("mac-content\0\(salt)\0".utf8))
            var left = stamp.size
            while left > 0 {
                guard let data = try handle.read(upToCount: Int(min(left, 1 << 20))), !data.isEmpty else { throw Failure.unstable }
                hash.update(data: data)
                release?.update(data: data)
                left -= Int64(data.count)
            }
            guard stable() else { throw Failure.unstable }
            var artifact: CLIArtifact?
            if let arch, let release {
                let digest = release.finalize().map { String(format: "%02x", $0) }.joined()
                artifact = index.store.match(sha256: digest, platform: .macOS, architecture: arch, size: Int(stamp.size))
            }
            return Content(token: hash.finalize().map { String(format: "%02x", $0) }.joined(), artifact: artifact)
        }
    }

    enum Node: Equatable {
        case file(File), link(String), other
    }
    private var roots: [String: LocalCLIFile] = [:]
    private var volumes: [String: String] = [:]
    private var nodes: [String: Node] = [:]
    private var count = 0

    fileprivate mutating func observe(directory path: String, only names: Set<String>?) throws {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT {
            // Optional built-in folders often do not exist. A disappearance
            // changes the root digest and cannot confirm missing files.
            return
        }
        guard fd >= 0 else { throw Failure.unavailable }
        guard let directory = fdopendir(fd) else { close(fd); throw Failure.unavailable }
        defer { closedir(directory) }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var info = stat()
        guard fstat(fd, &info) == 0, let volume = try root.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        else { throw Failure.unavailable }
        let before = LocalCLIFile(metadata: info)
        roots[path] = before
        volumes[path] = volume
        func next() throws -> String? {
            errno = 0
            guard let row = readdir(directory) else {
                guard errno == 0 else { throw Failure.unavailable }
                return nil
            }
            let length = Int(row.pointee.d_namlen)
            let name = withUnsafeBytes(of: &row.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name else { throw Failure.unavailable }
            return name
        }
        var specified = names?.makeIterator()
        while let name = try (names == nil ? next() : specified?.next()) {
            if name == "." || name == ".." { continue }
            count += 1
            guard count <= 4096 else { throw Failure.limit }
            let child = root.appendingPathComponent(name, isDirectory: false).path
            guard nodes[child] == nil else { throw Failure.unstable }
            var meta = stat()
            if fstatat(fd, name, &meta, AT_SYMLINK_NOFOLLOW) != 0 {
                if names != nil && errno == ENOENT { continue }
                throw Failure.unstable
            }
            switch meta.st_mode & S_IFMT {
            case S_IFREG:
                let executable = meta.st_mode & 0o111 != 0 && !name.lowercased().hasSuffix(".app")
                nodes[child] = .file(File(path: child, volume: volume, stamp: .init(metadata: meta),
                                          executable: executable, inScanFolder: names == nil))
            case S_IFLNK:
                let destination = try FileManager.default.destinationOfSymbolicLink(atPath: child)
                nodes[child] = .link(destination)
            default: nodes[child] = .other
            }
        }
        guard fstat(fd, &info) == 0, before == LocalCLIFile(metadata: info), lstat(path, &info) == 0,
              before == LocalCLIFile(metadata: info) else { throw Failure.unstable }
    }

    /// Resolve a launcher against the snapshot, without opening the target of
    /// an untrusted link. Only direct, same-directory, authorized nodes qualify.
    func resolve(_ path: String) -> File? {
        var current = path
        for _ in 0...8 {
            switch nodes[current] {
            case .file(let file): return file
            case .link(let link):
                let root = (current as NSString).deletingLastPathComponent
                let target = link.hasPrefix("./") ? String(link.dropFirst(2)) : link
                if !target.contains("/") && target != "." && target != ".." {
                    current = (root as NSString).appendingPathComponent(target)
                } else if target.hasPrefix("/"), (target as NSString).deletingLastPathComponent == root {
                    current = target
                } else { return nil }
            default: return nil
            }
        }
        return nil
    }

    func observations(installs: [FxInstall], context: CLIHistoryContext,
                      catalog: CLICatalogView = .bundled, selectedOnly: Bool = false) -> CLIObservationBatch {
        let index = MacReleaseIndex(catalog)
        let request = context.request
        let salt = request.scopeSalt
        let anchors = roots.keys.sorted().map { path in
            let key = roots[path]!.object
            return "\(path)\0\(volumes[path]!)\0\(key.inode)\0\(key.birthSeconds)\0\(key.birthNanos)"
        }
        let root = CLIIdentityToken.digest("mac-roots\0\(salt)\0" + anchors.joined(separator: "\0"))
        var batch = CLIObservationBatch(root: root, complete: true)
        let tracked = Set(request.objects)
        let entries = Set(request.entries)
        let challenges = Dictionary(uniqueKeysWithValues: (request.bindings?.objects ?? []).map { ($0.token, $0.salt) })
        var matches: [LocalCLIFile.Object: CLIIdentification] = [:]
        var unavailable = Set<LocalCLIFile.Object>()
        for item in installs {
            guard let path = item.executable, let file = resolve(path), file.executable else { continue }
            if item.problem == .identityUnavailable { unavailable.insert(file.stamp.object) }
            guard let identity = item.identification else { continue }
            if matches[file.stamp.object]?.version == nil { matches[file.stamp.object] = identity }
        }
        var remaining: Int64 = 2 << 30
        // Record direct names before attaching launchers, even when a launcher
        // sorts first. A hard link is a separate entry for the same instance.
        var launchers: [(String, String)] = []
        var outsideFolders = Set<String>()
        var skipped = Set<String>()
        for path in nodes.keys.sorted() {
            let entry = CLIIdentityToken.digest("mac-entry\0\(salt)\0\(path)")
            guard let file = resolve(path) else {
                if entries.contains(entry) { batch.complete = false }
                continue
            }
            let object = file.token(salt)
            if unavailable.contains(file.stamp.object) {
                batch.complete = false
                batch.entities[object] = .init(entries: [:], unavailable: true)
                continue
            }
            // A conventional provider path can identify a signed product.
            // It cannot prove a manual choice. A hard link inside a granted
            // folder can still prove the same object, in either sort order.
            if !file.inScanFolder, matches[file.stamp.object] == nil, context.folderBoundObjects.contains(object) {
                outsideFolders.insert(object)
                continue
            }
            if path != file.path {
                launchers.append((entry, object))
                continue
            }
            let native = matches[file.stamp.object]
            let targeted = native != nil || tracked.contains(object)
            guard targeted || (!selectedOnly && file.executable && index.candidates[file.stamp.size] != nil),
                  !skipped.contains(object) else { continue }
            if batch.entities[object] != nil {
                batch.entities[object]?.entries[entry] = .hardLink
                continue
            }
            var contents: File.Content?
            do {
                contents = try file.content(salt: salt, remaining: &remaining, targeted: targeted, index: index)
            } catch {
                batch.complete = false
            }
            guard targeted || contents?.artifact != nil else {
                skipped.insert(object)
                continue
            }
            let proof = contents?.token
            let identity = CLIIdentification.resolve(artifact: contents?.artifact, native: native)
            let binding = proof.flatMap { content in
                challenges[object].map { CLIIdentityToken.digest("mac-bound-v1\0\($0)\0\(content)") }
            }
            batch.entities[object] = .init(entries: [entry: .regular], identity: proof == nil ? nil : identity,
                                           unavailable: proof == nil, content: proof, proof: binding)
        }
        for (entry, object) in launchers { batch.entities[object]?.entries[entry] = .symlink }
        for object in outsideFolders where batch.entities[object] == nil {
            batch.entities[object] = .init(entries: [:], unavailable: true)
            batch.complete = false
        }
        if batch.complete {
            batch.missing = tracked.subtracting(batch.entities.keys)
            batch.checkedEntries = entries
        }
        return batch
    }
}

/// Keep the catalog decision with the copies it governs across async reads.
/// A catalog can block an action, never authorize one. Nothing here is saved.
struct FxScan: Sendable {
    var installs: [FxInstall]
    let view: CLICatalogView?
    private let catalog: CLICatalogCache
    private var files: [String: LocalCLIFile] = [:]

    init(_ found: [FxInstall], catalog: CLICatalogCache, limit: Int64 = 2 << 30,
         rechecking priorFiles: [String: LocalCLIFile]? = nil) {
        self.catalog = catalog
        guard found.contains(where: { $0.signature == .vercel }) else {
            installs = found
            view = nil
            return
        }
        guard let current = try? catalog.current() else {
            installs = found.map { $0.checkingIdentity(.identityUnavailable) }
            view = nil
            return
        }
        let index = MacReleaseIndex(current, excluding: .fx)
        var remaining = limit
        var observed: [String: LocalCLIFile] = [:]
        var checked: [LocalCLIFile.Object: (stamp: LocalCLIFile, problem: FxInstall.Problem?)] = [:]
        func problem(_ install: FxInstall) -> FxInstall.Problem? {
            guard install.signature == .vercel else { return nil }
            guard let path = install.executable, let stamp = LocalCLIFile(path) else {
                return priorFiles == nil && index.candidates.isEmpty ? nil : .identityUnavailable
            }
            if let priorFiles {
                // Never apply the old seal or quarantine result to a new object
                // or to an entry that was redirected during an async read.
                guard priorFiles[path] == stamp,
                      URL(fileURLWithPath: install.path, isDirectory: false).resolvingSymlinksInPath().path == path
                else { return .identityUnavailable }
            }
            observed[path] = stamp
            guard index.candidates[stamp.size] != nil else { return nil }
            if let prior = checked[stamp.object], prior.stamp == stamp { return prior.problem }
            let result: FxInstall.Problem?
            do {
                let file = try MacCLIInventory.File.read(path, stamp: stamp, salt: current.latest?.manifest.digest ?? "",
                    remaining: &remaining, targeted: false, index: index)
                result = file?.artifact == nil ? nil : .identityConflict
            } catch {
                result = .identityUnavailable
            }
            checked[stamp.object] = (stamp, result)
            return result
        }
        let copies = found.map { $0.checkingIdentity(problem($0)) }
        // A large batch can outlive the catalog it was hashed against.
        guard (try? catalog.isCurrent(current)) == true else {
            installs = found.map { $0.checkingIdentity(.identityUnavailable) }
            view = nil
            return
        }
        installs = copies
        files = observed
        view = current
    }

    func revalidated() async -> Self {
        guard let view else { return self }
        return await offCooperativePool {
            if (try? catalog.isCurrent(view)) == true { return self }
            return Self(installs, catalog: catalog, rechecking: files)
        }
    }
}

private extension FxInstall {
    func checkingIdentity(_ issue: Problem?) -> Self {
        guard signature == .vercel, issue != problem else { return self }
        // Removing a veto requires fresh discovery. A mid-scan catalog
        // change alone cannot authorize a version read on a blocked copy.
        return Self(path: path, origin: origin, executable: executable, version: nil,
                    signature: signature, problem: issue ?? .identityUnavailable, quarantined: quarantined)
    }
}
