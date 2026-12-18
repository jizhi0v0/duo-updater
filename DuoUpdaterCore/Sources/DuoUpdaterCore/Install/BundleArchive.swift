import CryptoKit
import Foundation

/// Packs an app bundle into a single Apple Archive (`.aar`) and back out again.
///
/// It exists so a backup can be stored somewhere that is **not** a Mac-native
/// filesystem. A `.app` is a directory whose meaning lives as much in its metadata
/// as in its bytes — extended attributes, symlinks, permissions, hard links — and
/// an exFAT stick or an SMB share stores those approximately at best. Writing the
/// tree there and reading it back is not the same tree, which matters twice over:
/// the restored app's code signature breaks, and `BackupManifest` (computed on the
/// stored copy, rechecked on the way out) sees a different tree and refuses the
/// rollback. Both failures surface on the day the user actually needs the backup.
///
/// An archive moves that problem out of the destination filesystem's hands: the
/// metadata is encoded *inside* the byte stream, so the destination only has to
/// hold one opaque file, which even FAT can do. It is also the right shape for
/// this payload — we write a backup once and read it back whole, so none of the
/// random-write machinery of a disk image (`hdiutil` sparse bundles, band files,
/// the `F_FULLFSYNC` caveat on network servers) buys us anything.
///
/// Measured on Claude.app — 802 MB across 3421 files:
///
/// | algorithm | archive | time |
/// |---|---|---|
/// | `lzfse` (default) | 330 MB (41%) | 1.8 s |
/// | `lzma` | 242 MB (30%) | 22 s |
/// | extract (`lzfse`) | — | 1.1 s |
///
/// Two things that table understates. Compression is nearly free next to the
/// transfer it feeds, so the default costs essentially nothing. And 3421 files
/// becoming one is the larger win on a network share, where per-file round trips —
/// not bandwidth — are usually what makes a NAS backup slow.
///
/// Round-tripping is verified to preserve the vendor code signature, not merely
/// the file contents: AppCleaner, TestFlight, Pearcleaner and Claude all come back
/// `codesign --verify --deep --strict` clean. That check is separate from a
/// manifest comparison on purpose — `BackupManifest` does not hash extended
/// attributes, so a tree can match byte-for-byte and still restore an app whose
/// seal is broken.
public enum BundleArchive {

    /// Which way to trade time for size.
    ///
    /// `fast` is `lzfse`, Apple's own default, and is what a background transfer
    /// should use: on the measurement above it costs under two seconds for a
    /// 2.4× reduction. `smallest` is `lzma`, which buys a further 27% for twelve
    /// times the CPU — worth offering for a slow or small destination, not worth
    /// making the default.
    public enum Compression: String, Sendable, CaseIterable, Codable {
        case fast, smallest

        var algorithm: String {
            switch self {
            case .fast:     return "lzfse"
            case .smallest: return "lzma"
            }
        }
    }

    public enum ArchiveError: LocalizedError {
        case toolMissing
        case archiveFailed(code: Int32, message: String)
        case extractFailed(code: Int32, message: String)
        case producedNothing
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .toolMissing:
                return "The system archive tool (/usr/bin/aa) is missing."
            case .archiveFailed(let code, let message):
                let detail = message.isEmpty ? "" : " — \(message)"
                return "Could not pack the app into a backup archive (exit \(code))\(detail)."
            case .extractFailed(let code, let message):
                let detail = message.isEmpty ? "" : " — \(message)"
                return "Could not unpack the backup archive (exit \(code))\(detail)."
            case .producedNothing:
                return "Packing the app produced no archive."
            case .unreadable(let path):
                return "Could not read “\(path)”."
            }
        }
    }

    /// Apple Archive ships with the OS; there is no fallback and no vendored copy.
    static let tool = URL(fileURLWithPath: "/usr/bin/aa")

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: tool.path)
    }

    /// The fields we require the archive to carry.
    ///
    /// `aa`'s default set already includes these — the round-trip tests pass
    /// without the flag — but naming them makes the dependency explicit rather
    /// than inherited from an undocumented default that a future macOS is free to
    /// change. `attr` is `aa`'s own alias for `uid,gid,mod,flg,mtm,btm,ctm`.
    /// Adding to the field set is additive, so this cannot subtract anything.
    private static let requiredFields = "xat,acl,attr"

    // MARK: - Pack

    /// Pack `bundle` into a single archive at `file`.
    ///
    /// Writes to a sibling temporary name and renames into place, so an
    /// interrupted run (drive yanked, share dropped) can leave a `.partial`
    /// behind but never a truncated file under the real name. The caller sweeps
    /// those; a half-written archive that looked complete would be a backup that
    /// fails only at restore time.
     /// Where the archive is written before it is named. Spelled once so that
    /// anything watching a transfer in flight watches the file this actually
    /// writes — a second copy of this rule would be a progress reading that goes
    /// quietly wrong the day either changes.
    public static func partialURL(for file: URL) -> URL {
        file.deletingLastPathComponent()
            .appendingPathComponent(".\(file.lastPathComponent).partial")
    }

   public static func archive(
        bundle: URL, to file: URL, compression: Compression = .fast
    ) async throws {
        guard isAvailable else { throw ArchiveError.toolMissing }
        guard FileManager.default.fileExists(atPath: bundle.path) else {
            throw ArchiveError.unreadable(bundle.path)
        }

        let partial = partialURL(for: file)
        try? FileManager.default.removeItem(at: partial)

        // `-d bundle` archives the bundle's *contents*; the directory's own name is
        // not recorded. That is deliberate — the app's name lives in the sidecar
        // (`Meta.bundleName`), which every read path already requires, and keeping
        // it out of the archive means renaming a backup can never disagree with it.
        let result = await run([
            "archive",
            "-d", bundle.path,
            "-o", partial.path,
            "-a", compression.algorithm,
            "-include-field", requiredFields,
            "-no-ignore-eperm",
        ])

        guard result.status == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw ArchiveError.archiveFailed(code: result.status, message: result.message)
        }
        guard FileManager.default.fileExists(atPath: partial.path) else {
            throw ArchiveError.producedNothing
        }

        try? FileManager.default.removeItem(at: file)
        do {
            try FileManager.default.moveItem(at: partial, to: file)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    // MARK: - Unpack

    /// Unpack `archive` into `directory`, which becomes the restored bundle.
    ///
    /// `directory` must already exist and should be empty; `aa` writes the
    /// bundle's contents directly into it.
    ///
    /// Runs with `-no-ignore-eperm`, which is **not** `aa`'s default. Left at the
    /// default, a failure to set an attribute is swallowed and the extract still
    /// reports success — and a bundle whose extended attributes did not come back
    /// is a bundle whose code signature is broken, restored silently. That is
    /// precisely the failure this whole path exists to prevent, so it is worth
    /// the stricter reading: the cost is that a bundle carrying files this user
    /// cannot chown (a `.pkg` install that left root-owned payload) now refuses to
    /// unpack rather than unpacking wrong.
    ///
    /// The backup path does not hit that cost: it never packs `/Applications`
    /// in place, it packs the outbox copy `BackupStore.save` made with `ditto` as
    /// this user, which is user-owned. That holds for Mac App Store apps too —
    /// they are `root:wheel` when installed, and their `com.apple.macl` /
    /// App Store xattrs come back through the copy and the archive alike.
    public static func extract(archive: URL, into directory: URL) async throws {
        guard isAvailable else { throw ArchiveError.toolMissing }
        guard FileManager.default.fileExists(atPath: archive.path) else {
            throw ArchiveError.unreadable(archive.path)
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)

        let result = await run([
            "extract",
            "-i", archive.path,
            "-d", directory.path,
            "-no-ignore-eperm",
        ])
        guard result.status == 0 else {
            throw ArchiveError.extractFailed(code: result.status, message: result.message)
        }
    }

    // MARK: - Digest

    /// SHA-256 of a single file, streamed.
    ///
    /// This is the integrity gate for the copy that lives on the destination: one
    /// digest over one file, which no filesystem can disagree about. It replaces —
    /// for that copy — the tree-walking comparison `BackupManifest` has to do,
    /// and it is the reason the destination's filesystem stops mattering.
    ///
    /// Chunked for the same reason `BackupManifest.compute` is: an app archive
    /// runs to hundreds of megabytes, and reading one whole into memory to hash it
    /// is how a backup of a large app turns into a memory spike.
    public static func sha256(of file: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            throw ArchiveError.unreadable(file.path)
        }
        defer { try? handle.close() }
        return try sha256(reading: handle)
    }

    /// Read from the caller's open descriptor to EOF. The Electron cache
    /// must hash the exact file it checked, without reopening its path.
    static func sha256(reading handle: FileHandle) throws -> String {
        var hasher = SHA256()
        // Drain each bridged NSData even on a worker with a long-lived pool.
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 128 << 10) }),
              !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Process

    /// Every archive/extract running right now, so a quitting app can stop them
    /// instead of orphaning them.
    ///
    /// `aa` is a child process, and macOS does not take it down when we exit — an
    /// orphan would keep writing, finish, and rename a complete archive into
    /// place that nothing then records in a sidecar. The bytes would be invisible
    /// to every read path and swept by none of them, because the sweeper looks
    /// for `.partial` and this is not one.
    ///
    /// **All of them, not the latest one.** This was a single slot, on the
    /// reading that the app runs one `aa` at a time — which it does not: the
    /// transfer queue archives in the background while the workbench extracts a
    /// backup to compare it with. The second call overwrote the first, whose
    /// `defer` then cleared the second's entry, and `terminateInFlight` on quit
    /// cancelled whichever was left — orphaning exactly the archive this exists
    /// to kill.
    ///
    /// Held as tasks rather than pids: `ChildProcess` signals the child through
    /// cancellation, and a pid kept past the child's exit names whatever the
    /// kernel handed the number to next. Each run takes a token out and gives it
    /// back, so a finishing run can only ever remove its own.
    static let running = RunningChildren()

    /// Stop every running archive/extract. Safe to call when none run.
    public static func terminateInFlight() {
        running.cancelAll()
    }

    private static func run(_ arguments: [String]) async -> (status: Int32, message: String) {
        // Wrapped in a task of its own so `terminateInFlight` has something to
        // cancel from the main thread while this one is suspended on the child.
        let task = Task {
            try await ChildProcess.run(
                tool.path, arguments,
                standardOutput: .discard, standardError: .capture,
                onCancel: .terminateChild)
        }
        let token = running.add(task)
        defer { running.remove(token) }

        let outcome: ChildProcess.Outcome
        do { outcome = try await task.value } catch {
            return (-1, error.localizedDescription)
        }
        let message = String(decoding: outcome.standardError, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n").last.map(String.init) ?? ""
        return (outcome.terminationStatus, message)
    }
}

/// The `aa` children this process has running, by token.
///
/// Its own type so the bookkeeping can be tested without starting a process:
/// what went wrong in the single-slot version was not the cancelling but the
/// registration, and a test that has to race two real archives to see that is a
/// test that will not see it reliably.
final class RunningChildren: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Int: Task<ChildProcess.Outcome, Error>] = [:]
    private var nextToken = 0

    var count: Int { lock.withLock { tasks.count } }

    func add(_ task: Task<ChildProcess.Outcome, Error>) -> Int {
        lock.withLock {
            nextToken += 1
            tasks[nextToken] = task
            return nextToken
        }
    }

    /// Remove one run's entry. A token is used once, so a run that has finished
    /// cannot remove a later one that happens to be running.
    func remove(_ token: Int) {
        lock.withLock { _ = tasks.removeValue(forKey: token) }
    }

    /// Cancelled outside the lock: cancelling runs the tasks' handlers, and
    /// holding a lock across them invites the finishing task's `remove` to
    /// deadlock against us.
    func cancelAll() {
        for task in lock.withLock({ Array(tasks.values) }) { task.cancel() }
    }
}
