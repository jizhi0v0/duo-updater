import CryptoKit
import Foundation
import Security

/// Keeps one backup copy of each app's *previous* bundle so an update can be
/// rolled back — the safety net that makes a one-click in-place update feel safe.
///
/// Backups live under Application Support, one directory per app, holding the
/// replaced `.app` and a small JSON sidecar with the version it was. Retention is
/// deliberately **one**: we only ever need "the version before the last update,"
/// and app bundles are large, so a deeper history would balloon disk use for no
/// real benefit. Saving a new backup atomically supersedes the old one.
///
/// This is pure filesystem orchestration (no UI, no preferences): the App layer
/// decides *whether* to keep backups and calls `save`/`restore` accordingly, so
/// the install pipeline in Core stays untouched. The `rootOverride` seam lets
/// tests exercise the retention/path logic against a scratch directory.
public enum BackupStore {

    /// Test seam: when bound, backups read/write here instead of Application Support.
    ///
    /// Task-local rather than a plain global. It used to be
    /// `nonisolated(unsafe) static var`, justified as "mutated only by tests
    /// (single-threaded)" — but Swift Testing runs *suites* in parallel, and
    /// `.serialized` only orders tests within one suite, never across them. So
    /// `BackupStoreTests` could be holding its scratch root at the moment another
    /// suite read `root`, which is exactly how `DuoStateDirectoryTests` failed
    /// intermittently (~1 run in 5).
    ///
    /// Binding it to the task instead makes the override invisible outside the test
    /// that set it, so the two suites cannot see each other's value no matter how
    /// they interleave. Production never binds it and always gets nil.
    @TaskLocal public static var rootOverride: URL?

    /// Test seam for the *destination*, bound the same way and for the same
    /// reason as `rootOverride`. Production never binds it and reads
    /// ``configure(_:)``'s value instead.
    @TaskLocal public static var destinationOverride: BackupDestination?

    /// Test seam for the readable-but-not-active disks, bound like the two
    /// above. Production never binds it and reads ``configure(_:known:)``'s
    /// value instead.
    @TaskLocal public static var knownDisksOverride: [BackupDestination]?

    /// Test seam for the compression setting, bound like the three above.
    /// Production never binds it and reads ``configure(compression:)``'s value.
    @TaskLocal public static var compressionOverride: BundleArchive.Compression?

    /// Test seam for "is anything running from this bundle", which a reuse
    /// asks (see `write`). Bound like the seams above; production never binds
    /// it and asks `mayHaveProcesses(insideBundle:)`. A fixture in
    /// a temporary directory cannot be asked that for real: the bundle path
    /// resolves without `/private` while the kernel reports the process with it.
    @TaskLocal public static var runningOverride: (@Sendable (URL) -> Bool)?

    /// Where backups are written first, always on the boot volume.
    ///
    /// This is the store as it has always been — the name changed, the meaning
    /// did not. When no external destination is configured it is also where they
    /// stay; when one is configured it is the staging area a transfer drains.
    /// Keeping it as the first stop is what lets an unreachable disk degrade to
    /// "the rollback point is on this Mac for now" rather than "there is no
    /// rollback point", and it keeps every existing backup exactly where it is.
    public static var outboxRoot: URL {
        if let rootOverride { return rootOverride }
        return DuoStateDirectory.base
            .appendingPathComponent("DuoUpdater/Backups", isDirectory: true)
    }

    /// Former name of ``outboxRoot``, kept so existing callers and tests read
    /// unchanged.
    public static var root: URL { outboxRoot }

    /// Where install rollback points live (``Purpose/installRollbackPoint``):
    /// one directory per key, laid out exactly like the outbox, inside it.
    ///
    /// Apart because the outbox holds ONE copy per app (`save` replaces it,
    /// retention = 1), and a rollback point written there would replace the
    /// backup the user kept from back when backups were on. Inside the outbox
    /// because that is always the boot volume, which is what lets `ditto`
    /// clone rather than copy — and `.`-prefixed so every scan of the outbox,
    /// all of which pass `.skipsHiddenFiles` (``storedKeys(in:)``, the orphan
    /// prune, retention under low space, transfers, sizes), steps over it.
    /// Nothing that deletes the user's backups automatically can reach it.
    public static var rollbackPointsRoot: URL {
        outboxRoot.appendingPathComponent(".rollback-points", isDirectory: true)
    }

    /// ``rollbackPointsRoot`` as a store: plain bundles on this Mac, so the
    /// outbox's read and restore paths apply unchanged. Never active — new
    /// backups are not written here.
    static var rollbackPointStore: Store {
        Store(root: rollbackPointsRoot, location: .outbox, identity: nil, volumeName: nil,
              isActive: false)
    }

    /// Where an install's backup waits until the install changes the app
    /// (``savePending(appPath:key:version:buildVersion:bundleID:fromPackageInstall:fromAppStore:requireCompleteUserData:)``):
    /// one directory per key, laid out exactly like the outbox, inside it.
    ///
    /// Apart because the user's slot holds ONE generation (retention = 1), and
    /// a copy written there as the install starts replaced the previous one at
    /// once — so an install cancelled or failed after its backup had already
    /// spent the way back to the version before: app at N with a backup of
    /// N-1, the N→N+1 attempt backs up N, the cancel leaves N installed, and
    /// the backup of N-1 is gone while the one of N restores nothing. Here the
    /// copy waits, and becomes the user's backup only when the app is no
    /// longer what it was copied from (``settlePending(forKey:)``).
    ///
    /// Hidden from normal backup scans, transfers and low-space pruning.
    /// Cleanup lists these copies separately from restorable backups.
    /// Inside the outbox, so `ditto` clones and the promotion is a same-volume
    /// rename.
    public static var pendingBackupsRoot: URL {
        outboxRoot.appendingPathComponent(".pending", isDirectory: true)
    }

    /// ``pendingBackupsRoot`` as a store: plain bundles on this Mac. Never
    /// active or available for a normal restore.
    static var pendingStore: Store {
        Store(root: pendingBackupsRoot, location: .outbox, identity: nil, volumeName: nil,
              isActive: false)
    }

    // MARK: - Destination

    private nonisolated(unsafe) static var configuredDestination: BackupDestination = .local
    private nonisolated(unsafe) static var configuredKnownDisks: [BackupDestination] = []
    private nonisolated(unsafe) static var configuredCompression = UpdateSettings.backupCompressionDefault
    private static let destinationLock = NSLock()

    /// Point the store at a destination. Called once per process — the app at
    /// launch, `duo` in `main` — so no command can forget and silently use a
    /// different store than the one the user configured.
    ///
    /// `known` is every disk the user has ever adopted, which is a wider set than
    /// the one being written to: backups already sitting on a disk stay readable
    /// whenever it is plugged in, whether or not it is the disk new backups go
    /// to. Without that, switching disks would make a full set of rollback points
    /// vanish from every list while remaining on disk forever — invisible to the
    /// clean-up sheet that exists to reclaim them, and never superseded, because
    /// retention only ever replaces a backup within the store it is in.
    public static func configure(
        _ destination: BackupDestination, known: [BackupDestination] = []
    ) {
        destinationLock.lock()
        defer { destinationLock.unlock() }
        configuredDestination = destination
        configuredKnownDisks = known
    }

    /// How hard to squeeze a bundle on its way to the disk, as the user has it
    /// set. Told to the store the same way the destination is — on change and at
    /// launch — because the queue that does the app's transfers asks nobody:
    /// it takes ``transferToDestination(forKey:compression:)``'s default, and
    /// while that default was a constant the Settings control changed nothing
    /// the app did. `duo backups sync` passes its own and always did, so the two
    /// wrote the same store two different ways.
    public static func configure(compression: BundleArchive.Compression) {
        destinationLock.lock()
        defer { destinationLock.unlock() }
        configuredCompression = compression
    }

    public static var compression: BundleArchive.Compression {
        if let compressionOverride { return compressionOverride }
        destinationLock.lock()
        defer { destinationLock.unlock() }
        return configuredCompression
    }

    public static var destination: BackupDestination {
        if let destinationOverride { return destinationOverride }
        destinationLock.lock()
        defer { destinationLock.unlock() }
        return configuredDestination
    }

    /// Every disk that may be read from, active or not.
    public static var knownDisks: [BackupDestination] {
        if let knownDisksOverride { return knownDisksOverride }
        // Read through `destination`, not `configuredDestination`: a test that
        // binds only the destination seam must still see that disk here, or its
        // backups become unreadable while the test believes it configured one.
        let active = destination
        destinationLock.lock()
        defer { destinationLock.unlock() }
        // The active destination is included even when nothing registered a list:
        // that is the state of every installation configured before this existed,
        // and reading it as "no disks" would hide their backups.
        guard active.kind == .external, active.path?.isEmpty == false else {
            return configuredKnownDisks
        }
        if configuredKnownDisks.contains(where: { $0.path == active.path }) {
            return configuredKnownDisks
        }
        return [active] + configuredKnownDisks
    }

    /// Whether the configured destination can be written to right now.
    ///
    /// Every case is reported rather than collapsed into a bool because the
    /// difference matters to the user: a disk that is merely unplugged will come
    /// back on its own, one holding a different volume needs a decision, and a
    /// read-only mount needs a different fix again. Collapsing them is how a UI
    /// ends up saying "no backups" when the truthful answer is "your backup disk
    /// isn't connected".
    public enum Availability: Sendable, Equatable {
        /// No external destination configured; the outbox is the store.
        case localOnly(URL)
        case ready(URL)
        case volumeNotMounted(volumeName: String?, path: String)
        case identityMismatch(expected: String?, found: String?, path: String)
        case notWritable(path: String)

        /// The disk's name when its copies cannot be read right now, else nil.
        ///
        /// One accessor for all three unreachable cases on purpose. They differ
        /// in what the user has to do about it — which the Backups settings page
        /// spells out — but they are identical in the fact a list somewhere else
        /// is now shorter than the store, and that is the only thing the rollback
        /// surface needs to say.
        public var unreachableDiskName: String? {
            switch self {
            case .localOnly, .ready:
                return nil
            case .volumeNotMounted(let name, let path):
                return name ?? Self.diskName(fromPath: path)
            case .identityMismatch(_, _, let path), .notWritable(let path):
                return Self.diskName(fromPath: path)
            }
        }

        /// "Archive" out of "/Volumes/Archive/DuoUpdater Backups". Falls back to
        /// the whole path rather than inventing a name, since a destination need
        /// not live under `/Volumes` at all.
        private static func diskName(fromPath path: String) -> String {
            let parts = URL(fileURLWithPath: path).pathComponents
            guard let volumes = parts.firstIndex(of: "Volumes"),
                  parts.indices.contains(volumes + 1) else { return path }
            return parts[volumes + 1]
        }
    }

    /// Resolve the destination's state **without creating anything**.
    ///
    /// The order is deliberate: existence is checked before any thought of
    /// writing. `save` used to reach the destination through
    /// `createDirectory(withIntermediateDirectories: true)`, which on a detached
    /// disk does not fail — it happily builds the whole path on the boot volume.
    /// That is worse than losing the backup: the directory now squats the mount
    /// point, so when the real disk is plugged in macOS mounts it beside the
    /// decoy as `Archive 1`, and the user's backups are split across two places
    /// that each look correct.
    public static func availability(
        _ destination: BackupDestination = BackupStore.destination
    ) -> Availability {
        guard let directory = destination.directory else {
            return .localOnly(outboxRoot)
        }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return .volumeNotMounted(
                volumeName: destination.volumeName, path: directory.path)
        }

        // A marker we cannot read means this is not the place we configured —
        // most often nothing is mounted and something else made the directory.
        // Treating that as "not mounted" rather than "corrupt" is the reading
        // that matches what the user has to do about it: plug the disk in.
        let marker = BackupVolumeMarker.read(at: directory)
        if let expected = destination.identity {
            guard let marker else {
                return .volumeNotMounted(
                    volumeName: destination.volumeName, path: directory.path)
            }
            guard marker.identity == expected else {
                return .identityMismatch(
                    expected: expected, found: marker.identity, path: directory.path)
            }
        }

        guard fm.isWritableFile(atPath: directory.path) else {
            return .notWritable(path: directory.path)
        }
        return .ready(directory)
    }

    /// The destination directory, or nil when backups are local-only.
    /// Throws when one is configured but unreachable — never a URL that merely
    /// looks usable.
    static func destinationRoot() throws -> URL? {
        switch availability() {
        case .localOnly:
            return nil
        case .ready(let url):
            return url
        case .volumeNotMounted(let name, let path):
            throw BackupError.destinationUnavailable(name ?? path)
        case .identityMismatch(_, _, let path):
            throw BackupError.destinationIsADifferentDisk(path)
        case .notWritable(let path):
            throw BackupError.destinationNotWritable(path)
        }
    }

    /// The **active** destination directory when it happens to be reachable,
    /// else nil. For the write-side paths — a transfer, a sweep of the scratch a
    /// transfer left, an automatic prune — which must act on the one store this
    /// Mac owns and no other.
    ///
    /// Read paths use ``reachableStores()`` instead. The distinction is the
    /// safety rule of this whole feature and is worth stating where it is
    /// easiest to get wrong: a disk that is merely *readable* may be another
    /// Mac's, holding backups for apps that were never installed here. Pruning
    /// across it would delete them all, each one correctly identified as an
    /// orphan and each one someone else's only rollback point.
    static var reachableDestinationRoot: URL? {
        if case .ready(let url) = availability() { return url }
        return nil
    }

    /// One store a backup can be read out of.
    ///
    /// Carries the disk's identity and name so a listing can say *which* disk a
    /// backup is on. That question did not exist while there was one destination
    /// and `Backup.Location` answered it by implication; with several readable at
    /// once, "on the backup disk" names nothing.
    public struct Store: Sendable, Equatable, Identifiable {
        /// The directory holding one subdirectory per backed-up app.
        public let root: URL
        /// What a stored copy looks like here: a bundle in the outbox, an
        /// archive on a disk. Not *which* store — that is ``identity``.
        public let location: Backup.Location
        /// The marker identity of the disk. Nil for the outbox.
        public let identity: String?
        /// The disk's name, for UI copy. Nil for the outbox, which every surface
        /// names in its own words ("On this Mac").
        public let volumeName: String?
        /// Whether new backups are written here.
        public let isActive: Bool

        public var id: String { identity ?? root.path }
    }

    /// The store on this Mac. Always present, always readable, always written to
    /// first.
    public static var outboxStore: Store {
        Store(root: outboxRoot, location: .outbox, identity: nil, volumeName: nil,
              isActive: destination.kind != .external)
    }

    /// Every store readable right now: this Mac, then each known disk that is
    /// mounted and carries the marker we recorded for it.
    ///
    /// The outbox comes first so a caller that stops at the first hit prefers the
    /// local copy — it is the newer one by construction (a transfer clears it
    /// only after the disk's copy is complete) and restoring from it does not go
    /// over a cable.
    public static func reachableStores() -> [Store] {
        [outboxStore] + reachableDisks()
    }

    /// The active destination as a store, given the root ``destinationRoot()``
    /// already resolved. Only the write paths have that root in hand.
    private static func activeStore(root: URL) -> Store {
        Store(root: root, location: .destination, identity: destination.identity,
              volumeName: destination.volumeName, isActive: true)
    }

    /// The known disks that are reachable right now, the active one first.
    ///
    /// Each is checked with the same ``availability(_:)`` the active destination
    /// goes through, so a path whose marker is missing or belongs to a different
    /// disk is skipped here exactly as it is refused there. Nothing is created:
    /// a disk that is not plugged in is simply absent from the list.
    public static func reachableDisks() -> [Store] {
        let active = destination
        var out: [Store] = []
        var seen = Set<String>()
        for disk in knownDisks {
            guard case .ready(let url) = availability(disk) else { continue }
            guard seen.insert(disk.identity ?? url.standardizedFileURL.path).inserted
            else { continue }
            out.append(Store(
                root: url, location: .destination,
                identity: disk.identity, volumeName: disk.volumeName,
                isActive: active.kind == .external && active.path == disk.path))
        }
        return out
    }

    /// A stored backup: what is on disk plus the metadata we show in the UI.
    public struct Backup: Sendable, Equatable {
        /// Which of the two stores this copy came out of.
        public enum Location: Sendable, Equatable {
            /// A plain `.app` directory on the boot volume.
            case outbox
            /// A `.aar` archive on the configured external destination.
            case destination
        }

        public let key: String
        public let version: String?
        /// The build the backed-up bundle carried, when it had one. Nil on
        /// backups taken before this was recorded.
        public let buildVersion: String?
        /// Both halves, for anything asking whether the installed copy has
        /// actually moved on from this backup. A marketing-only comparison says
        /// "no" for every app that keeps one marketing version across builds,
        /// which hid the Rollback row after a real update.
        public var versionSide: VersionSide {
            VersionSide(marketing: version, build: buildVersion)
        }
        /// Where the stored copy lives: the `.app` directory for an outbox
        /// backup, the archive file for one on the destination. Read `location`
        /// before assuming which — a destination copy is a single file, so
        /// walking it as a directory yields nothing rather than failing.
        public let bundlePath: URL
        /// Which store this copy was read out of — this Mac, or a named disk.
        public let store: Store
        /// What the stored copy looks like. Derived rather than stored a second
        /// time: a store has exactly one shape, and two fields that could
        /// disagree is one more state than this type has.
        public var location: Location { store.location }
        public let savedAt: Date
        /// Whether the update this backup was taken for was applied by a `.pkg`
        /// through the system installer.
        ///
        /// It matters at restore time: a pkg can install helpers, daemons and
        /// launch items alongside the `.app`, and we only ever copy the bundle.
        /// Restoring one therefore gives an older app beside newer components,
        /// which is worth saying out loud rather than presenting as a clean
        /// rollback. Nil for backups written before this was recorded.
        public let fromPackageInstall: Bool?
        /// Whether the update this backup was taken for was applied through the
        /// App Store.
        ///
        /// It matters at restore time for a reason the other routes don't have: a
        /// rollback here undoes the bundle but not the store's opinion of it. The
        /// update reappears in App Store's Updates list immediately, and — with
        /// automatic app updates on, which is the default — the store re-applies
        /// it on its own, silently undoing the rollback. Worth saying while the
        /// user is deciding. Nil for backups written before this was recorded.
        public let fromAppStore: Bool?
        /// Files the copy deliberately left out, relative to the bundle root
        /// (`Contents/mmkv.default`): unreadable and outside the code seal, so the
        /// app's own runtime state rather than payload. Empty when nothing was
        /// omitted or the backup predates recording it. A bundle diff against
        /// this backup needs it, or those files read as added by the update.
        public let omittedFiles: [String]
        /// What the stored copy hashed to when it was written — the manifest
        /// digest, surfaced so callers can name *this* copy rather than the key,
        /// which outlives every generation ever stored under it.
        ///
        /// Nil for a backup written before manifests existed, and for one whose
        /// bundle held a file we could not read: `BackupManifest.compute` answers
        /// nil for the whole copy in that case, and a copy we never fingerprinted
        /// is one nothing may be cached against. See ``BackupFactsLibrary``.
        public var fingerprint: String? { manifest?.digest }
        fileprivate let manifest: BackupManifest?
        /// Build identity recorded before archiving the bundle to another disk.
        var archivedBuildIdentity: String? = nil
        /// Whether this is the user's backup or an install rollback point. See
        /// ``Purpose``.
        public var purpose: Purpose = .userBackup
    }

    /// What a stored copy is for.
    ///
    /// Until install rollback points there was only one kind, and nothing said
    /// so: `Meta` carried where the update came from (`fromPackageInstall`,
    /// `fromAppStore`) and whether to leave the copy on this Mac, but nothing
    /// about why the copy existed. Now there are two, and they differ in every
    /// rule that matters — where they live, what deletes them, who sees them.
    public enum Purpose: String, Codable, Sendable, Equatable {
        /// A backup the user asked for: Keep Backups on, or "Back Up & Update"
        /// for one install. Also what every sidecar without the field means,
        /// which is every backup written before the field existed — so nothing
        /// on disk needs migrating.
        case userBackup
        /// Taken automatically just before a third-party route (brew, the App
        /// Store) changes an app, for a user who has no backup being
        /// taken. Those routes do the swap themselves and can leave the app
        /// deleted when interrupted — `brew install --cask --force` removes the
        /// old bundle before moving the new one in, and a signal skips its
        /// revert (a dead pipe likely breaks it). Stored apart from the user's
        /// backup slot (see ``rollbackPointsRoot``) and removed once the install
        /// succeeds.
        case installRollbackPoint
    }

    /// JSON sidecar persisted next to a backed-up bundle.
    private struct Meta: Codable {
        let version: String?
        /// Optional so sidecars written before it decode unchanged; nil leaves
        /// the comparison marketing-only, i.e. exactly what it was.
        var buildVersion: String?
        let bundleID: String?
        let originalPath: String
        let bundleName: String
        var savedAt: Date
        /// Optional so sidecars written before this field decode unchanged —
        /// a stricter decoder would make every existing backup unreadable, and
        /// `backup(forKey:)` returns nil without a readable sidecar.
        var fromPackageInstall: Bool?
        /// Optional for the same reason as `fromPackageInstall`.
        var fromAppStore: Bool?
        /// Files deliberately left out of the copy: unreadable, and not covered
        /// by the code signature, so they are the app's own runtime state rather
        /// than shipped payload. Restoring without them is fine — the app writes
        /// them again — but the user is told, because it means losing whatever
        /// state lived there.
        var omittedFiles: [String]?
        /// What the stored copy hashed to when we wrote it. Optional for the
        /// same reason; a backup without one falls back to the old
        /// vendor-signature gate at restore, which is the best that can be said
        /// about a copy we never fingerprinted.
        var manifest: BackupManifest?
        /// Name of the archive holding this backup at the destination, e.g.
        /// `Slack.aar` — the bundle's own name with its extension swapped, and
        /// **no version in it**. Optional for the same reason as the fields
        /// above — an outbox-only backup has none, and neither does one written
        /// before there were destinations.
        ///
        /// This read `Slack-4.35.121.aar`, which ``archiveName(forBundle:)`` has
        /// never produced: retention is one, so a key directory holds exactly one
        /// generation and the name has nothing to disambiguate. The version is in
        /// `version` beside it. Corrected because a reader who believed the
        /// example would look for the version here and build a name nothing
        /// answers to; on the disk this was measured against, the two input
        /// methods' archives are `SogouInput.aar` and `QianwenIME.aar`.
        var archiveName: String?
        /// SHA-256 of that archive as written.
        ///
        /// This is the integrity gate for the copy on the destination, and it is
        /// deliberately a different question from `manifest`. One digest over one
        /// file is something no filesystem can disagree about, which is the whole
        /// reason a backup can live on a volume that could never hold the bundle
        /// itself. `manifest` still guards the restore, but it is computed on the
        /// unpacked tree — on APFS, both times.
        var archiveSHA256: String?
        /// Size of the archive on disk, so the UI can show what the move bought.
        var archiveBytes: Int64?
        /// Name of the archive holding this generation's input-method user-data
        /// snapshot at the destination, e.g. `WeType.UserData.aar` — the bundle's
        /// own stem with `.UserData` inserted, never a bare `UserData.aar`.
        ///
        /// Worth spelling out because the obvious-looking name is the wrong one:
        /// `UserData.aar` is what ``archiveName(forBundle:)`` produces for an app
        /// called `UserData.app`, so anything that recognised snapshots by that
        /// string would be reading a bundle archive. See
        /// ``userDataArchiveName(forBundle:)`` for the collision that cost.
        ///
        /// A second archive rather than a directory copied beside the bundle's,
        /// for the reason the bundle is archived at all: the destination is a
        /// disk we deliberately assume nothing about, and a snapshot restored
        /// without its xattrs and ACLs is a snapshot that quietly gives the user
        /// back something other than what was taken. Absent on every generation
        /// that has no snapshot — which is every non-input-method app, and every
        /// input-method generation transferred before this field existed. See
        /// ``generationsMissingUserDataSnapshot()`` for what that second group
        /// means.
        var userDataArchiveName: String?
        /// SHA-256 of that archive as written, read back off the destination.
        /// The same integrity gate `archiveSHA256` is, for the same reason, and
        /// checked before the snapshot is unpacked over anyone's live data.
        var userDataArchiveSHA256: String?
        /// True while a copy still exists only in the outbox and is waiting to be
        /// moved to the destination. Absent means "not waiting", which is the
        /// right reading for every backup written before transfers existed.
        var pendingTransfer: Bool?
        /// Set when the user chose a backup disk and said to leave this copy
        /// where it is. Absent means "move it when there is somewhere to move
        /// it to", which is what every backup means by default.
        ///
        /// Note what this is **not**: a flag written at save time recording
        /// whether a destination existed then. That was tried and was wrong in
        /// the case that matters — see ``pendingTransferKeys()``. This is
        /// written only when someone is looking at a sheet naming these exact
        /// backups and presses the button that says to leave them.
        var keepOnThisMac: Bool?
        /// What this copy is for. Optional for the same reason as the fields
        /// above, and absent means ``Purpose/userBackup``: every sidecar written
        /// before the field existed is one.
        var purpose: Purpose?
        /// ``BundleStatIdentity`` of the bundle at `originalPath`, read just
        /// before it was copied — what lets a retried install see that the
        /// bundle it is about to back up is this copy's source, unchanged, and
        /// reuse it (see ``reusableBackup(key:store:isUserBackup:identity:version:buildVersion:bundleID:appPath:fromPackageInstall:fromAppStore:purpose:)``).
        /// Optional for the same reason as the fields above; absent — on every
        /// older sidecar, and whenever the walk could not vouch for the tree —
        /// means the next attempt copies again, which is what it always did.
        var sourceIdentity: String?
        /// ``BundleStatIdentity`` of the stored copy itself, read just after its
        /// manifest. A retry used to replace a copy that had been altered in
        /// the store since (the backed-up app launched from here and wrote into
        /// itself, a cleaning tool); reusing it instead must not keep the
        /// alteration, so the copy is walked again and has to match this.
        /// Only on a copy that is a plain bundle on this Mac; absent means no
        /// reuse.
        var storedIdentity: String?
        var archivedBuildIdentity: String?
    }

    /// A filesystem-safe directory name for one installed copy of an app. It keeps
    /// the bundle id/name as a readable prefix, but scopes the key by resolved path:
    /// two installed copies can share a bundle id (Android Studio channels,
    /// duplicate app bundles), and their rollback points must never overwrite each
    /// other.
    public static func key(bundleID: String?, path: URL) -> String {
        let label = sanitized(bundleID ?? path.deletingPathExtension().lastPathComponent)
        let pathID = shortPathID(path)
        return "\(label)-\(pathID)"
    }

    /// Current key followed by the pre-path-scoped key. Read paths use this so
    /// backups written before the collision fix still appear and can be restored;
    /// new writes always use ``key(bundleID:path:)``.
    ///
    /// Then the path-scoped key of every id a `BundleIDMigration` pairs with this
    /// one: the update that crossed a rename saved its backup under the old id,
    /// and from then on the bundle at this path is the new one (PrintCraft →
    /// PdfCraft, 2026-10-09: `duo backups restore` said "no backup stored" with
    /// the 0.2.1 copy in the store). Path-scoped only — a bare legacy key is not
    /// tied to this copy, and no backup that old crossed a rename. A key found
    /// this way holds a different bundle id, which `restore` gates on Team.
    public static func keyCandidates(
        bundleID: String?, path: URL, migrations: [BundleIDMigration] = BundleIDMigration.all
    ) -> [String] {
        let current = key(bundleID: bundleID, path: path)
        let legacy = legacyKey(bundleID: bundleID, path: path)
        var out = current == legacy ? [current] : [current, legacy]
        for related in bundleID.map({ BundleIDMigration.relatedBundleIDs(of: $0, in: migrations) })?
            .dropFirst() ?? [] {
            let renamed = key(bundleID: related, path: path)
            if !out.contains(renamed) { out.append(renamed) }
        }
        return out
    }

    private static func legacyKey(bundleID: String?, path: URL) -> String {
        sanitized(bundleID ?? path.path)
    }

    private static func sanitized(_ raw: String) -> String {
        let safe = raw.unicodeScalars.map { scalar -> Character in
            let c = Character(scalar)
            if c.isLetter || c.isNumber || c == "." || c == "-" || c == "_" { return c }
            return "_"
        }
        let joined = String(safe)
        // Guard against an empty or all-dots name that could resolve oddly.
        return joined.isEmpty || joined.allSatisfy { $0 == "." } ? "app" : joined
    }

    private static func shortPathID(_ path: URL) -> String {
        let resolved = path.resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(resolved.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Save

    /// The first path inside `appPath` we cannot read, or nil when the whole
    /// bundle is copyable.
    ///
    /// Worth checking before `save` because `ditto` fails *late*: it copies what
    /// it can and only then exits non-zero, so a bundle with one unreadable file
    /// costs a full-size copy that is thrown away. A `.pkg`-installed app is the
    /// common case — those are frequently root-owned and keep runtime state
    /// inside their own bundle (ToDesk writes an mmkv database and log caches
    /// under `Contents/`, root-owned and unreadable by the user), so this is the
    /// difference between "no rollback point, and here is why" and 300 MB of
    /// pointless copying on every install.
    ///
    /// A stat per file, so cheap next to the copy it guards.
    public static func firstUnreadablePath(in appPath: URL) -> String? {
        let fm = FileManager.default
        guard let walker = fm.enumerator(
            at: appPath, includingPropertiesForKeys: [.isRegularFileKey],
            options: [])
        else { return appPath.path }
        for case let url as URL in walker {
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile
            guard isRegular == true else { continue }
            if !fm.isReadableFile(atPath: url.path) { return url.path }
        }
        return nil
    }

    /// Copy the bundle currently at `appPath` into the backup store as the
    /// rollback point for `key`, replacing any previous backup (retention = 1).
    /// Returns the stored backup. Throws if the copy fails — the caller should
    /// treat that as "no rollback point" but must NOT block the update on it.
    @discardableResult
    public static func save(
        appPath: URL, key: String, version: String?, buildVersion: String? = nil,
        bundleID: String?,
        fromPackageInstall: Bool = false, fromAppStore: Bool = false
    ) async throws -> Backup {
        try await write(
            appPath: appPath, key: key, version: version, buildVersion: buildVersion,
            bundleID: bundleID, fromPackageInstall: fromPackageInstall,
            fromAppStore: fromAppStore, purpose: .userBackup)
    }

    /// Copy the bundle at `appPath` as an install rollback point for `key` —
    /// see ``Purpose/installRollbackPoint``. The same copy, fingerprint and
    /// sidecar as ``save(appPath:key:version:buildVersion:bundleID:fromPackageInstall:fromAppStore:)``,
    /// into ``rollbackPointsRoot`` instead of the user's slot, so the user's
    /// backup of this app — one from back when backups were on — is never the
    /// thing it replaces. Replaces only an earlier rollback point for `key`.
    ///
    /// On the boot volume whatever the backup destination is: the outbox
    /// always is, and on the same volume as the app `ditto` clones, which is
    /// what makes taking one on every third-party install affordable (a 475 MB
    /// app cost 4–5 MB of free space measured on the dev Mac; `--noclone` cost
    /// 507 MB).
    @discardableResult
    public static func saveInstallRollbackPoint(
        appPath: URL, key: String, version: String?, buildVersion: String? = nil,
        bundleID: String?,
        fromPackageInstall: Bool = false, fromAppStore: Bool = false
    ) async throws -> Backup {
        try await write(
            appPath: appPath, key: key, version: version, buildVersion: buildVersion,
            bundleID: bundleID, fromPackageInstall: fromPackageInstall,
            fromAppStore: fromAppStore, purpose: .installRollbackPoint)
    }

    /// Copy the bundle at `appPath` as the user's backup for `key` ahead of an
    /// install, into ``pendingBackupsRoot`` — not over the user's backup, which
    /// stays the rollback point until ``settlePending(forKey:)``
    /// finds the app changed. Replaces only an earlier pending copy for `key`,
    /// and reuses it when the bundle is the one it was taken from.
    ///
    /// Returns the stored copy: the pending one, or the user's backup when that
    /// is already a copy of this very bundle (nothing is then pending).
    @discardableResult
    public static func savePending(
        appPath: URL, key: String, version: String?, buildVersion: String? = nil,
        bundleID: String?,
        fromPackageInstall: Bool = false, fromAppStore: Bool = false, requireCompleteUserData: Bool = false
    ) async throws -> Backup {
        try await write(
            appPath: appPath, key: key, version: version, buildVersion: buildVersion,
            bundleID: bundleID, fromPackageInstall: fromPackageInstall,
            fromAppStore: fromAppStore, purpose: .userBackup, pending: true,
            requireCompleteUserData: requireCompleteUserData)
    }

    /// The copy all three of the above make, into the store `purpose` and
    /// `pending` name.
    private static func write(
        appPath: URL, key: String, version: String?, buildVersion: String?,
        bundleID: String?,
        fromPackageInstall: Bool, fromAppStore: Bool, purpose: Purpose, pending: Bool = false,
        requireCompleteUserData: Bool = false
    ) async throws -> Backup {
        let fm = FileManager.default
        let isUserBackup = purpose == .userBackup
        // Do not settle an old pending generation or replace the user's slot
        // when the input method and its shared data cannot be rolled back.
        if com_sogou_inputmethod_sogou.matches(bundleID) || com_sogou_inputmethod_sogou.isCopy(appPath) {
            throw BackupError.copyFailed(appPath.lastPathComponent)
        }
        // A pending copy left by an earlier attempt over a bundle that has
        // changed since is the copy of the version before that change: it
        // becomes the user's backup before this one takes its slot, as it
        // would have at the end of the attempt that took it.
        if pending { await settlePending(forKey: key) }
        // Where this copy goes, and where its staging is built: the user's slot
        // in the outbox, the pending one, or the rollback points' own directory
        // inside it. All on the boot volume, so the swap at the end stays a
        // same-volume rename.
        let store = pending ? pendingStore : isUserBackup ? outboxStore : rollbackPointStore
        let root = store.root
        // Always the outbox, never the destination — even when one is configured.
        // Writing here first is what makes an unplugged disk a delay rather than a
        // missing rollback point, and it keeps the manifest recorded below computed
        // on APFS, which is what lets the same manifest gate a restore later.
        let dir = root.appendingPathComponent(key, isDirectory: true)
        let name = appPath.lastPathComponent

        // A retried install — cancelled, then started again over the same
        // update — would otherwise copy, hash and (with a backup disk) archive
        // again the very bundle the store already holds. Walked before the copy
        // below, never after: a write that lands while `ditto` runs is then
        // newer than what this records, so the next attempt cannot match it.
        // Not for an input method: its user-data snapshot is taken after this
        // returns, into the outbox key directory, and needs the fresh
        // generation there to attach to.
        let racyWindow = BundleStatIdentity.currentRacyWindow
        let sourceIdentity = InPlaceSwap.usesContentsRotation(target: appPath)
            ? nil
            : await offCooperativePool(qos: .userInitiated) {
                BundleStatIdentity.compute(for: appPath, racyWindow: racyWindow)
            }
        if let sourceIdentity,
           let candidate = await reusableBackup(
               key: key, store: store, isUserBackup: isUserBackup, identity: sourceIdentity,
               version: version, buildVersion: buildVersion, bundleID: bundleID,
               appPath: appPath, fromPackageInstall: fromPackageInstall,
               fromAppStore: fromAppStore, purpose: purpose, pending: pending) {
            // A running app can change its own files through a shared mapping
            // without moving any time the walk reads (see `BundleStatIdentity`);
            // once nothing runs from the bundle, every such mapping is gone and
            // its write shows. Asked after the match, so it is only paid — and
            // only logged — when it is what stands between a retry and reuse.
            let isRunning = runningOverride ?? { mayHaveProcesses(insideBundle: $0) }
            if await offCooperativePool(qos: .userInitiated, { isRunning(appPath) }) {
                Log.install.notice(
                    "backup: not reusing the stored copy of \(name, privacy: .public) — it is running, and a running app can change its own files without the filesystem showing it; copying again")
            } else {
                // The same answer a copy cut off by the cancel gives, so the
                // caller stops the install rather than going on.
                if Task.isCancelled { throw CancellationError() }
                // Dated now: the copy is what a backup taken now would hold, and
                // the low-space prune removes the oldest `savedAt` first — the
                // cancelled attempt's date would put the rollback point for the
                // latest update ahead of backups taken since.
                var refreshed = candidate.meta
                refreshed.savedAt = Date()
                let redated = (try? JSONEncoder().encode(refreshed)).map {
                    (try? $0.write(to: candidate.dir.appendingPathComponent("backup.json"),
                                   options: .atomic)) != nil
                } ?? false
                if !redated {
                    Log.install.error(
                        "backup: could not re-date the reused copy of \(name, privacy: .public) — it keeps the date of the attempt that made it")
                }
                if let reused = backup(forKey: key, in: candidate.store) {
                    Log.install.notice(
                        "backup: reusing the stored copy of \(name, privacy: .public) \(version ?? "?", privacy: .public) (\(buildVersion ?? "?", privacy: .public)) — the bundle on disk is the one it was taken from, unchanged; nothing copied\(reused.location == .destination ? " or transferred" : "", privacy: .public)")
                    return reused
                }
            }
        }

        // Build the new backup in a hidden staging dir FIRST, then swap it into place
        // atomically. Retention = 1 must not delete the prior rollback point until the
        // new copy is fully written — otherwise a failed/interrupted re-backup (disk
        // full, crash) would leave the user with no backup at all for an app that's
        // about to change versions. The staging name is hidden (`.`-prefixed, so it's
        // skipped by `allBackups`' directory scan) and keyed per app, so it self-cleans
        // across a crashed prior attempt.
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Unique per attempt. It used to be one fixed name per app, on the reasoning
        // that a leftover from a crashed attempt would be cleared by the next run —
        // which holds only while the leftover is ours to delete. ToDesk's was not:
        // a crash mid-copy left a half-written bundle whose files a package install
        // had made root-owned, the `try?` removal in front of it failed silently,
        // `createDirectory(withIntermediateDirectories:)` then succeeded *because
        // the directory already existed*, and ditto copied into a destination that
        // still held those files:
        //
        //     ditto: …/.staging-com.youqu.todesk.mac-…/ToDesk.app/Contents/advInfo.json:
        //            Operation not permitted
        //
        // So one crash permanently disabled backups for that app, and every update
        // since had said only "proceeding without a rollback point". A name nothing
        // else can be sitting on removes that failure mode entirely: whatever is
        // stranded in the store may waste space, but it can no longer poison the
        // next attempt.
        let staging = root.appendingPathComponent(
            "\(stagingPrefix(key: key))-\(UUID().uuidString)", isDirectory: true)
        await sweepStagingLeftovers(in: root, key: key)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)

        let staged = staging.appendingPathComponent(name)

        // An app that keeps runtime state inside its own bundle (ToDesk writes an
        // mmkv database and log caches under Contents/, root-owned) leaves files
        // we cannot read. Those are not payload — the seal never covered them and
        // the app rewrites them — so the copy may skip them. A file the seal DOES
        // cover is payload, and a bundle without it is broken, so there is
        // nothing worth storing.
        //
        // Walking the bundle is blocking disk work, so it — and the other two
        // whole-bundle walks below — goes to Dispatch. The `ditto`/`chflags` in
        // between are awaited through `ChildProcess` and need no hop; until they
        // were, this whole function ran inside one `offCooperativePool` hop in
        // `InstallCoordinator.backUp`.
        let unreadable = await offCooperativePool(qos: .userInitiated) {
            BackupManifest.unreadableFiles(in: appPath)
        }
        guard unreadable.sealed.isEmpty else {
            Log.install.error(
                "backup: \(name, privacy: .public) has \(unreadable.sealed.count, privacy: .public) sealed file(s) we cannot read, first \(unreadable.sealed.first ?? "?", privacy: .public) — that is payload, so there is nothing worth storing")
            await removeItemOffCooperativePool(at: staging)
            throw BackupError.payloadUnreadable(unreadable.sealed.first ?? appPath.path)
        }

        // `ditto` preserves the bundle's symlinks, xattrs, and (importantly) its
        // code signature exactly — a plain copy can mangle them. It reports one
        // status for the whole run, so a non-zero exit is only acceptable once we
        // have confirmed the ONLY things it dropped are the ones we meant to drop.
        // Asked before the copy rather than discovered by it: a full startup
        // disk breaks far more than this backup.
        //
        // What is being reserved is not, for most apps, the copy itself.
        // With the app on the same APFS volume as the outbox, `ditto` clones:
        // copying Postman.app (475 MB logical) took 4-5 MB of free space,
        // against 507 MB with `--noclone` (measured twice each, 2026-10-09).
        // The cost arrives when the update replaces the original and the
        // backup keeps the old blocks from being freed — about the app's
        // full size. An app on another volume cannot be cloned, and the copy
        // costs that size at once. Either way the logical size is what is
        // reserved. Block and metadata overhead beyond it (~7% for Postman, one
        // app measured) is not added; the floor's 10 GB covers it for any
        // bundle up to about 140 GB at that rate.
        let estimate = unreadable.bytes
        if let shortfall = spaceShortfall(forCopyOf: estimate) {
            Log.install.error(
                "backup: skipped \(name, privacy: .public) — \(shortfall.free, privacy: .public) bytes free, a \(estimate, privacy: .public)-byte copy needs \(shortfall.needed, privacy: .public) to keep the floor")
            await removeItemOffCooperativePool(at: staging)
            throw BackupError.insufficientSpace(needed: shortfall.needed, free: shortfall.free)
        }

        // A rollback point nobody asked for does not delete the user's backups
        // of other apps to make room for itself: falling under the floor stops
        // this copy instead, and the install goes ahead without one.
        let (ditto, outOfSpace) = await runDittoWatchingSpace(
            from: appPath, to: staged, key: key, mayDeleteBackups: isUserBackup)
        if outOfSpace, !ditto.ok {
            Log.install.error(
                "backup: stopped copying \(name, privacy: .public) — this Mac fell under the free-space floor and no older backup was left to delete")
            await removeItemOffCooperativePool(at: staging)
            throw BackupError.insufficientSpace(
                needed: estimate + freeSpaceFloorBytes, free: outboxFreeBytes() ?? 0)
        }
        // Stopped by the install's cancel (`runDittoWatchingSpace`), or refused
        // to start because it already was. Nothing of this copy is kept, and
        // the backup it would have replaced was never touched. A copy that
        // finished before the cancel landed goes on and is stored.
        if !ditto.ok, Task.isCancelled {
            Log.install.notice(
                "backup: stopped copying \(name, privacy: .public) — the install was cancelled; nothing of this copy is kept")
            await removeItemOffCooperativePool(at: staging)
            throw CancellationError()
        }
        if !ditto.ok {
            Log.install.error(
                "backup: ditto exited \(ditto.status, privacy: .public) copying \(name, privacy: .public) — \(ditto.stderrTail, privacy: .public)")
            // No expected omissions means the copy failed for some other reason
            // (a missing source, a full disk) and there is nothing to forgive.
            // Without this, a source that does not exist produced an empty copy
            // that passed the omission check and got stored as a backup.
            guard !unreadable.unsealed.isEmpty else {
                Log.install.error(
                    "backup: nothing about \(name, privacy: .public) was expected to be skipped, so the copy failed for its own reason")
                await removeItemOffCooperativePool(at: staging)
                throw BackupError.copyFailed(appPath.path)
            }
            let omitted = unreadable.unsealed
            let unexpected = await offCooperativePool(qos: .userInitiated) {
                BackupManifest.unexpectedOmissions(
                    source: appPath, copy: staged, expected: omitted)
            }
            guard unexpected.isEmpty else {
                Log.install.error(
                    "backup: copy of \(name, privacy: .public) lost \(unexpected.count, privacy: .public) file(s) it should have kept")
                await removeItemOffCooperativePool(at: staging)
                throw BackupError.copyFailed(appPath.path)
            }
        }

        // Our copy from here on, so it must not inherit a flag that would stop us
        // ever replacing or removing it — see `clearUserImmutableFlags`. Done before
        // the fingerprint so the manifest describes what is actually stored.
        if await !clearUserImmutableFlags(under: staged) {
            Log.install.error(
                "backup: could not clear immutable flags on the copy of \(name, privacy: .public) — retention may not be able to replace it later")
        }

        if requireCompleteUserData {
            let restorable = await offCooperativePool(qos: .userInitiated) {
                guard let method = InputMethodHandoff.Method(bundleID: bundleID), method.requiresStoppedCopy else { return true }
                if method == .baidu, !InputMethodHandoff.isSystemCopy(appPath, method: method) { return false }
                let installed = InstalledApp(name: name, bundleID: bundleID, shortVersion: version,
                                             buildVersion: buildVersion, path: appPath, isMASApp: false, sparkleFeedURL: nil)
                return InputMethodHandoff.restorableBackup(at: staged, for: installed)
            }
            guard restorable, await InputMethodDataBackup.stageCompleteSnapshot(
                bundleName: appPath.deletingPathExtension().lastPathComponent,
                bundleID: bundleID, key: key, in: staging)
            else {
                await removeItemOffCooperativePool(at: staging)
                throw BackupError.copyFailed(name)
            }
        }

        let savedAt = Date()
        // Fingerprinted from the staged copy, not the source: what restore has
        // to be able to trust is that the bytes in the store are the ones that
        // came out of this copy, and hashing the source would certify something
        // we did not keep.
        let manifest = await offCooperativePool(qos: .userInitiated) {
            BackupManifest.compute(for: staged)
        }
        // What the copy looks like now, for a reuse to check it is still this.
        // No racy window: the copy is ours, and nothing writes into it between
        // here and a retry that could land on the very timestamp read here.
        let storedIdentity = sourceIdentity == nil || manifest == nil
            ? nil
            : await offCooperativePool(qos: .userInitiated) {
                BundleStatIdentity.compute(for: staged, racyWindow: 0)
            }
        if manifest == nil {
            Log.install.error(
                "backup: could not fingerprint \(name, privacy: .public) — restoring it will fall back to the signature gate")
        }
        let meta = Meta(
            version: version, buildVersion: buildVersion, bundleID: bundleID,
            originalPath: appPath.path, bundleName: name, savedAt: savedAt,
            fromPackageInstall: fromPackageInstall, fromAppStore: fromAppStore,
            omittedFiles: unreadable.unsealed.isEmpty ? nil : unreadable.unsealed,
            manifest: manifest,
            // Marked from the destination *setting*, not from whether the disk
            // happens to be plugged in: the copy is owed either way, and a backup
            // taken while the disk was out would otherwise never be picked up when
            // it came back. Never a rollback point: it stays on this Mac, where
            // the clone is close to free and the restore needs no disk.
            pendingTransfer: isUserBackup && destination.kind == .external ? true : nil,
            purpose: purpose,
            // Only beside a manifest: a copy we never fingerprinted is one
            // nothing may be reused against.
            sourceIdentity: manifest == nil ? nil : sourceIdentity,
            storedIdentity: storedIdentity)
        // The sidecar is what EVERY read path keys off (`backup(forKey:)` returns nil
        // without it), so a backup whose sidecar didn't write is unusable. Fail the
        // save (leaving the prior backup intact) rather than leave an invisible bundle.
        guard let metaData = try? JSONEncoder().encode(meta),
              (try? metaData.write(to: staging.appendingPathComponent("backup.json"),
                                   options: .atomic)) != nil else {
            Log.install.error(
                "backup: the copy of \(name, privacy: .public) is complete but its sidecar would not write — discarding it, since every read path keys off the sidecar")
            await removeItemOffCooperativePool(at: staging)
            throw BackupError.copyFailed(appPath.path)
        }

        // New backup is complete in `staging`; now replace the old one atomically (a
        // same-volume rename, so the swap window is a single near-instant operation
        // rather than the multi-second copy above).
        let superseding = fm.fileExists(atPath: dir.path)
        if superseding {
            // The copy being superseded has to be deletable for the exchange to
            // finish. One written before we started stripping `uchg` — or by any
            // path where stripping failed — still carries it, and `replaceItemAt`
            // cannot remove it. Clearing it here is what lets retention ever get
            // past a single poisoned generation.
            await clearUserImmutableFlags(under: dir)
        }
        // The exchange itself is near-instant, but `replaceItemAt` then deletes the
        // generation it displaced — a whole app bundle — so it goes to Dispatch.
        // Only the exchange: `backup(forKey:)` in the failure branch reads `root`,
        // which honours a task-local a Dispatch thread does not have.
        let exchangeError: (any Error)? = await offCooperativePool(qos: .userInitiated) {
            do {
                if superseding {
                    _ = try FileManager.default.replaceItemAt(dir, withItemAt: staging)
                } else {
                    try FileManager.default.moveItem(at: staging, to: dir)
                }
                return nil
            } catch {
                return error
            }
        }
        if let error = exchangeError {
            // `replaceItemAt` can put the new item in place and *then* fail removing
            // the one it displaced. Reporting that as a failed backup is worse than
            // wrong: it tells the user there is no rollback point while a complete,
            // fingerprinted one sits in the store, and the update proceeds as though
            // it were unprotected. Ask what is actually on disk instead of inferring
            // it from the throw.
            if let landed = isUserBackup && !pending ? backup(forKey: key) : backup(forKey: key, in: store),
               landed.savedAt == savedAt {
                Log.install.error(
                    "backup: \(name, privacy: .public) is stored and usable, but the copy it replaced would not delete — \(error.localizedDescription, privacy: .public)")
                return landed
            }
            Log.install.error(
                "backup: \(name, privacy: .public) copied and fingerprinted, but swapping it into place failed — \(error.localizedDescription, privacy: .public)")
            await removeItemOffCooperativePool(at: staging)
            throw BackupError.copyFailed(appPath.path)
        }
        let dest = dir.appendingPathComponent(name)
        // Migration cleanup: a copy backed up before keys became path-scoped left
        // a dir under the bare bundle-id legacy key. Now that the canonical,
        // path-scoped backup exists (and `keyCandidates` would only ever fall back
        // to that orphan), drop it so retention stays at one copy on disk instead
        // of leaking a whole stale bundle per migrated app.
        // The user's slot only: under the rollback points' root there is no
        // legacy key, and the outbox's is not this copy's to remove. A pending
        // copy is not the canonical backup yet; its promotion does this.
        let legacy = legacyKey(bundleID: bundleID, path: appPath)
        if isUserBackup, !pending, legacy != key {
            // Flags cleared: an orphan under the legacy key is by definition an
            // old backup, so it is exactly the generation that can still carry
            // one, and nothing ever revisits that key to try again.
            await removeClearingImmutableFlagsOffPool(
                at: root.appendingPathComponent(legacy, isDirectory: true))
        }
        return Backup(
            key: key, version: version, buildVersion: buildVersion,
            bundlePath: dest, store: store, savedAt: savedAt,
            fromPackageInstall: fromPackageInstall, fromAppStore: fromAppStore,
            omittedFiles: unreadable.unsealed, manifest: manifest,
            purpose: purpose)
    }

    /// Whether anything may be running out of `bundle`, for a reuse to stand
    /// down on. A path match first; then, for every process whose executable
    /// path the kernel will not give (its file was replaced while it ran —
    /// see ``AppRestarter/processNamesWithoutPath()``), its short name against
    /// the names of the executables in the bundle. Answering yes for a
    /// same-named process from somewhere else only costs a copy.
    ///
    /// The two process reads are parameters only so a test can stand in for
    /// a process the kernel cannot place, which a test cannot start.
    static func mayHaveProcesses(
        insideBundle bundle: URL,
        hasProcesses: (URL) -> Bool = AppRestarter.hasProcesses(insideBundle:),
        unplacedNames: () -> [[UInt8]] = AppRestarter.processNamesWithoutPath
    ) -> Bool {
        if hasProcesses(bundle) { return true }
        let unplaced = unplacedNames()
        guard !unplaced.isEmpty else { return false }
        return anyExecutable(executableNames(in: bundle), isNamed: unplaced)
    }

    /// Whether one of `executables` (file names) is what a process with one of
    /// these short names was started from. The kernel keeps 15 bytes of the
    /// name, so a 15-byte name matches any executable whose UTF-8 bytes it
    /// begins — compared as bytes, since the cut can split a character; a
    /// shorter one is the whole name.
    ///
    /// The kernel takes the name from the path the launcher passed to `exec`,
    /// not from the directory entry, and APFS finds a file whichever Unicode
    /// normalization that path is in. So each executable is tried in its own
    /// spelling and in both canonical forms. Measured 2026-10-19: a file named
    /// in NFD and started through its NFC spelling got the NFC bytes
    /// (`Café-Überwach`); `enumerator(atPath:)` hands back the on-disk bytes
    /// unchanged, a mixed-form name included. Not covered: a launch through a
    /// spelling that mixes forms differently from all three.
    static func anyExecutable(_ executables: [String], isNamed names: [[UInt8]]) -> Bool {
        let cut = 15
        let spellings = executables.flatMap { executable in
            [executable, executable.precomposedStringWithCanonicalMapping,
             executable.decomposedStringWithCanonicalMapping].map { Array($0.utf8) }
        }
        return names.contains { short in
            spellings.contains { full in
                short.count >= cut ? full.starts(with: short) : full == short
            }
        }
    }

    /// File names of everything in `bundle` a process could have been started
    /// from: regular files with an execute bit, and symlinks, which `exec` can
    /// go through under their own name.
    static func executableNames(in bundle: URL) -> [String] {
        let base = bundle.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(atPath: base) else { return [] }
        var names = Set<String>()
        while let relative = walker.nextObject() as? String {
            var st = stat()
            guard lstat(base + "/" + relative, &st) == 0 else { continue }
            let type = st.st_mode & S_IFMT
            if type == S_IFLNK || (type == S_IFREG && st.st_mode & 0o111 != 0) {
                names.insert((relative as NSString).lastPathComponent)
            }
        }
        return Array(names)
    }

    /// The stored generation for `key` that a new copy of `appPath` would
    /// only duplicate, or nil when one has to be made.
    ///
    /// Looked for where `write` would put the new copy — the outbox slot, or
    /// the rollback points' — and, for a user backup only, on the active disk
    /// when that slot is empty: a finished transfer removes the outbox copy,
    /// and the disk's is then the generation. A slot that holds anything at all
    /// is the only place asked, so a newer outbox copy can never be passed over
    /// for an older one on the disk.
    ///
    /// Everything has to agree, not only the walk: the label pair, the bundle
    /// id, the path and name, the route flags and the purpose, and the copy
    /// must have a manifest — the gate a restore checks it against — and still
    /// be what was stored: a bundle on this Mac walks to its recorded
    /// ``Meta/storedIdentity``, an archive on the disk is still its recorded
    /// size (its digest is checked on restore, as always).
    private static func reusableBackup(
        key: String, store: Store, isUserBackup: Bool, identity: String,
        version: String?, buildVersion: String?, bundleID: String?, appPath: URL,
        fromPackageInstall: Bool, fromAppStore: Bool, purpose: Purpose, pending: Bool
    ) async -> (store: Store, dir: URL, meta: Meta)? {
        var candidate = store
        // A pending write asks its own slot first, then the user's: a backup
        // there taken of this very bundle (before pending copies existed, the
        // install's copy went straight there) already is what the install's
        // copy would become.
        if pending,
           !FileManager.default.fileExists(
               atPath: store.root.appendingPathComponent(key, isDirectory: true).path) {
            candidate = outboxStore
        }
        let local = candidate.root.appendingPathComponent(key, isDirectory: true)
        if !FileManager.default.fileExists(atPath: local.path) {
            guard isUserBackup, let diskRoot = try? destinationRoot() else { return nil }
            candidate = activeStore(root: diskRoot)
        }
        let dir = candidate.root.appendingPathComponent(key, isDirectory: true)
        guard let meta = readMeta(in: dir),
              meta.sourceIdentity == identity,
              meta.manifest != nil,
              meta.version == version, meta.buildVersion == buildVersion,
              meta.bundleID == bundleID,
              meta.originalPath == appPath.path,
              meta.bundleName == appPath.lastPathComponent,
              meta.fromPackageInstall == fromPackageInstall,
              meta.fromAppStore == fromAppStore,
              (meta.purpose ?? .userBackup) == purpose
        else { return nil }
        switch candidate.location {
        case .outbox:
            guard let stored = meta.storedIdentity else { return nil }
            // A whole-bundle walk, so to Dispatch; `dir` is resolved already.
            let copy = dir.appendingPathComponent(meta.bundleName)
            let now = await offCooperativePool(qos: .userInitiated) {
                BundleStatIdentity.compute(for: copy, racyWindow: 0)
            }
            guard now == stored else { return nil }
        case .destination:
            guard meta.archiveSHA256 != nil, let archiveName = meta.archiveName,
                  let bytes = meta.archiveBytes,
                  let onDisk = try? FileManager.default.attributesOfItem(
                    atPath: dir.appendingPathComponent(archiveName).path)[.size] as? Int64,
                  onDisk == bytes
            else { return nil }
        }
        return (candidate, dir, meta)
    }

    // MARK: - Pending copies

    /// What ``settlePending(forKey:)`` did.
    public enum PendingSettlement: Sendable, Equatable {
        /// There was no pending copy for the key.
        case none
        /// The app is still the bundle the copy was taken from: kept, for a
        /// retry to reuse, and the user's backup is still the rollback point.
        case kept
        /// The app changed: the copy is the user's backup now.
        case promoted
        /// The app changed, but the copy would not move into place. It stays
        /// pending, for the next settle or the launch sweep.
        case promotionFailed
    }

    /// Decide `key`'s pending copy: the user's backup once the app it was
    /// taken from is no longer that bundle, kept while it still is.
    ///
    /// Read off the disk rather than taken from the install's word, so one
    /// rule serves the end of an attempt, a hand-off that finished later
    /// (Installer, an app's own updater after a Relaunch), the launch after a
    /// process that died between its swap and this, and the start of a later
    /// copy. The app counts as changed when it is missing or unreadable — a
    /// swap that was cut off, for which this copy is the way back — or when
    /// its Info.plist names another version or build than the copy's.
    ///
    /// Not when only its files moved, and not on the install's word either.
    /// An app that writes into its own bundle while it runs would otherwise
    /// spend the rollback point on an install that changed nothing, and so
    /// would a swap that put the same version back — a download that was not
    /// the advertised one, which the host reports as "applied nothing" after
    /// the coordinator said `applied`. When the version pair stays the same,
    /// compare the signed code, or the main executable of an unsigned app.
    ///
    /// `missingAppIsChanged` false (the sweep, which has no install of its
    /// own to vouch for): an app that is not there counts as unchanged. It may
    /// sit on a volume that is not mounted — whose mount point folder can
    /// outlive it, so the folder test below cannot tell — or have been put in
    /// the Trash. The sweep passes true only for an app the install journal
    /// records as cut off, whose way back this copy is. (It promotes the copy
    /// of a missing app with no backup at all itself, folder or not: there
    /// is nothing for that promotion to cost — `hasNoBackup(forPendingKey:)`.)
    @discardableResult
    public static func settlePending(
        forKey key: String, missingAppIsChanged: Bool = true
    ) async -> PendingSettlement {
        // Resolved here: `pendingBackupsRoot` honours a task-local the hop
        // below does not have.
        let dir = pendingBackupsRoot.appendingPathComponent(key, isDirectory: true)
        guard let meta = readMeta(in: dir) else { return .none }
        guard let copy = backupPayload(meta, in: dir, location: .outbox),
              hasReadableBundle(at: copy) else { return .promotionFailed }
        let app = URL(fileURLWithPath: meta.originalPath)
        let superseded = await offCooperativePool(qos: .userInitiated) {
            pendingIsSuperseded(app: app, copy: copy, missingAppIsChanged: missingAppIsChanged)
        }
        guard superseded else { return .kept }
        return await promotePending(forKey: key) ? .promoted : .promotionFailed
    }

    /// The test ``settlePending(forKey:)`` applies — see there.
    static func pendingIsSuperseded(app: URL, copy: URL, missingAppIsChanged: Bool) -> Bool {
        guard hasReadableBundle(at: app) else {
            guard missingAppIsChanged else { return false }
            // Its folder gone with it is a volume that is not mounted — a scan
            // folder on an external disk — not an app that changed; promoting
            // then would spend the earlier backup on an app that is intact.
            return FileManager.default.fileExists(atPath: app.deletingLastPathComponent().path)
        }
        if versionPair(of: app) != versionPair(of: copy) { return true }
        guard buildDiffers(at: app, from: buildIdentity(of: copy), verifyingInstall: true)
        else { return false }
        do {
            try verifyRestoreIdentity(staged: copy, over: app)
            try verifyRestoreAuthenticity(staged: copy, over: app)
            return true
        } catch {
            return false
        }
    }

    private static func buildIdentity(of bundle: URL) -> String? {
        if let hash = CLIToolProcesses.fileCDHash(bundle.path) {
            return "cdhash:" + hash.base64EncodedString()
        }
        guard let executable = InstallJournal.mainExecutable(in: bundle)?.resolvingSymlinksInPath(),
              executable.path.hasPrefix(bundle.resolvingSymlinksInPath().path + "/"),
              (try? executable.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              InstallJournal.signature(of: bundle) == .unsigned,
              let hash = CLIToolTrust.sha256(of: executable)
        else { return nil }
        return "sha256:" + hash
    }

    private static func buildDiffers(
        at app: URL, from oldBuild: String?, verifyingInstall: Bool = false
    ) -> Bool {
        guard let oldBuild, let newBuild = buildIdentity(of: app), oldBuild != newBuild else {
            return false
        }
        if newBuild.hasPrefix("cdhash:") {
            return InstallJournal.signature(of: app, strict: verifyingInstall) == .valid
        }
        return !oldBuild.hasPrefix("cdhash:")
    }

    /// `CFBundleShortVersionString` and `CFBundleVersion` as the bundle's own
    /// Info.plist has them — never a label the scanner derived.
    private static func versionPair(of bundle: URL) -> [String?] {
        guard let data = try? Data(contentsOf: BundleLayout.infoPlistURL(for: bundle)),
              let info = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return [nil, nil] }
        return [info["CFBundleShortVersionString"] as? String, info["CFBundleVersion"] as? String]
    }

    /// Move `key`'s pending copy over the user's backup: the exchange `write`
    /// makes at the end of a copy into the user's slot, made once the install
    /// it was taken for has changed the app. False when there is no pending
    /// copy, or it would not move.
    static func promotePending(forKey key: String) async -> Bool {
        let fm = FileManager.default
        let pendingDir = pendingBackupsRoot.appendingPathComponent(key, isDirectory: true)
        guard let meta = readMeta(in: pendingDir),
              let copy = backupPayload(meta, in: pendingDir, location: .outbox),
              hasReadableBundle(at: copy) else { return false }
        // A vendor update can trigger this sweep without a Duo install.
        guard !com_sogou_inputmethod_sogou.matches(meta.bundleID),
              !com_sogou_inputmethod_sogou.isCopy(copy) else { return false }
        guard await offCooperativePool(qos: .userInitiated, {
            integrityHolds(for: key, recorded: meta.manifest, staged: copy)
        }) else { return false }
        let root = outboxRoot
        let dir = root.appendingPathComponent(key, isDirectory: true)
        // A copy of the generation being replaced that is on its way to the
        // disk removes `dir` when it finishes — by then the promoted copy.
        // Waited out, as Clean Up's delete waits it out.
        await BackupTransferQueue.shared.withhold([key])
        let superseding = fm.fileExists(atPath: dir.path)
        // The generation being replaced has to be deletable for the exchange
        // to finish — see the same step in `write`.
        if superseding { await clearUserImmutableFlags(under: dir) }
        let exchangeError: (any Error)? = await offCooperativePool(qos: .userInitiated) {
            do {
                if superseding {
                    _ = try FileManager.default.replaceItemAt(dir, withItemAt: pendingDir)
                } else {
                    try FileManager.default.createDirectory(
                        at: root, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: pendingDir, to: dir)
                }
                return nil
            } catch {
                return error
            }
        }
        await BackupTransferQueue.shared.release([key])
        if let exchangeError {
            // `replaceItemAt` can put the copy in place and then fail removing
            // the one it displaced: ask the disk, as `write` does.
            guard !fm.fileExists(atPath: pendingDir.path),
                  readMeta(in: dir)?.savedAt == meta.savedAt else {
                Log.install.error(
                    "backup: \(meta.bundleName, privacy: .public)'s copy stays pending — moving it over the previous backup failed: \(exchangeError.localizedDescription, privacy: .public)")
                return false
            }
            Log.install.error(
                "backup: \(meta.bundleName, privacy: .public)'s copy is the backup now, but the one it replaced would not delete — \(exchangeError.localizedDescription, privacy: .public)")
        }
        // The migration cleanup `write` makes for a copy into the user's slot.
        let legacy = legacyKey(bundleID: meta.bundleID, path: URL(fileURLWithPath: meta.originalPath))
        if legacy != key {
            await removeClearingImmutableFlagsOffPool(
                at: root.appendingPathComponent(legacy, isDirectory: true))
        }
        Log.install.notice(
            "backup: \(meta.bundleName, privacy: .public) \(meta.version ?? "?", privacy: .public) (\(meta.buildVersion ?? "?", privacy: .public)) is the backup now — the app is no longer the bundle it was copied from")
        return true
    }

    /// Drop `key`'s pending copy, leaving the user's backup as it is.
    public static func discardPending(forKey key: String) {
        discardPending(at: pendingBackupsRoot.appendingPathComponent(key, isDirectory: true))
    }

    /// ``discardPending(forKey:)`` with the directory already resolved, for a
    /// caller that deletes on a Dispatch thread, where a test's root is not seen.
    static func discardPending(at dir: URL) {
        removeClearingImmutableFlags(at: dir)
    }

    /// Whether the app pending copy `key` was taken from has no backup of
    /// the user's anywhere a promotion could replace or remove: under none of
    /// the keys its backup can be read under (``keyCandidates(bundleID:path:migrations:)``
    /// — promotion removes the legacy one), on this Mac or on the backup disk,
    /// which, when one is configured, has to be connected to say so. False
    /// when there is no pending copy.
    static func hasNoBackup(forPendingKey key: String) -> Bool {
        guard let meta = readMeta(in: pendingBackupsRoot.appendingPathComponent(key, isDirectory: true))
        else { return false }
        let keys = Set([key] + keyCandidates(
            bundleID: meta.bundleID, path: URL(fileURLWithPath: meta.originalPath)))
        var roots = [outboxRoot]
        if destination.kind == .external {
            guard let disk = reachableDestinationRoot else { return false }
            roots.append(disk)
        }
        let fm = FileManager.default
        return !roots.contains { root in
            keys.contains { fm.fileExists(atPath: root.appendingPathComponent($0, isDirectory: true).path) }
        }
    }

    /// Every pending copy's key and the app it was taken from.
    static func pendingOrigins() -> [(key: String, appPath: URL)] {
        storedKeys(in: pendingBackupsRoot).compactMap { key in
            readMeta(in: pendingBackupsRoot.appendingPathComponent(key, isDirectory: true))
                .map { (key, URL(fileURLWithPath: $0.originalPath)) }
        }
    }

    // MARK: - Transfer

    /// What the archive of `bundleName` is called on the disk.
    static func archiveName(forBundle bundleName: String) -> String {
        (bundleName as NSString).deletingPathExtension + ".aar"
    }

    /// What the user-data snapshot's archive is called on the disk.
    ///
    /// Derived from the bundle name, and specifically built so it can never
    /// equal ``archiveName(forBundle:)`` for that same bundle: the two archives
    /// share one directory, and `BundleArchive.archive` removes whatever is at
    /// its target before renaming the new file in, so two names that coincide is
    /// not a clash anyone would see — it is the snapshot silently overwriting
    /// the bundle archive whose digest was already recorded, followed by
    /// `forceRemove(outboxDir)` deleting the only other copy. The rollback point
    /// would be gone and would announce itself only as a digest mismatch at
    /// restore time.
    ///
    /// This read `UserData.aar` first, with a comment claiming a fixed name
    /// avoided exactly that collision. It caused it: an input method installed
    /// as `/Library/Input Methods/UserData.app` archives to `UserData.aar`, byte
    /// for byte. Inserting the marker before the extension instead makes the two
    /// differ by construction — `Foo.aar` against `Foo.UserData.aar` — for every
    /// bundle name there is, rather than for every one somebody thought of.
    static func userDataArchiveName(forBundle bundleName: String) -> String {
        (bundleName as NSString).deletingPathExtension + ".UserData.aar"
    }

    /// How much of the copy in flight for `key` has landed on the disk.
    ///
    /// Read from the size of the file `BundleArchive` is streaming into, which
    /// is the only thing here that knows. Returns nil when nothing is being
    /// written for that key — the copy has not started, has just finished and
    /// been renamed, or there is no disk.
    ///
    /// **Bytes on the disk, not bytes read from the app.** The archive is
    /// compressed as it is written, so this number ends well below the size of
    /// the bundle it came from — which is why it is offered as a figure and
    /// never as a fraction of one. A percentage would need a denominator nobody
    /// has: the compressed size is not known until it is reached.
    public static func transferBytesLanded(forKey key: String) -> Int64? {
        guard let root = try? destinationRoot(),
              let meta = readMeta(in: outboxRoot.appendingPathComponent(key, isDirectory: true))
        else { return nil }
        let archive = root
            .appendingPathComponent(stagingPrefix(key: key), isDirectory: true)
            .appendingPathComponent(archiveName(forBundle: meta.bundleName))
        let partial = BundleArchive.partialURL(for: archive)
        return (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64)
            ?? nil
    }

    /// Keys whose backup is still sitting in the outbox owing a copy to the
    /// destination — what a drain works through.
    ///
    /// **Everything in the outbox**, once a destination is configured, not only
    /// what was saved since. The outbox is a staging area by definition, so
    /// anything left in it is owed. Filtering on the `pendingTransfer` flag
    /// written at save time looked tidier and was wrong in the case that matters:
    /// backups taken before the disk was ever chosen would never move, which on a
    /// real machine meant the 23.87 GB the user was trying to reclaim was exactly
    /// the part that stayed put. The flag remains in the sidecar of the copy on
    /// the disk, where it records that the move is settled.
    ///
    /// A directory only counts when it is actually a backup — a readable sidecar
    /// and the bundle it names. Skipping that check to save the reads was a false
    /// economy: `save` leaves a directory behind when it refuses a bundle it
    /// cannot fully read (ToDesk and VSCodium both do this, keeping root-owned
    /// state inside their own bundles), and those remnants went into the queue as
    /// work that could never succeed.
    public static func pendingTransferKeys() -> [String] {
        guard destination.kind == .external else { return [] }
        return storedKeys(in: outboxRoot).filter { key in
            let dir = outboxRoot.appendingPathComponent(key, isDirectory: true)
            guard let meta = readMeta(in: dir), meta.keepOnThisMac != true else { return false }
            return FileManager.default.fileExists(
                atPath: dir.appendingPathComponent(meta.bundleName).path)
        }
    }

    /// How many key directories a store holds, without reading any of them.
    /// A change signal for a UI that has to notice a backup appearing, at the
    /// cost of one directory listing.
    public static func storedKeyCount(in store: Store) -> Int {
        storedKeys(in: store.root).count
    }

    /// Backups held on this Mac by an explicit choice, rather than owed to a disk.
    public static func heldOnThisMacKeys() -> [String] {
        storedKeys(in: outboxRoot).filter { key in
            readMeta(in: outboxRoot.appendingPathComponent(key, isDirectory: true))?
                .keepOnThisMac == true
        }
    }

    /// Mark the outbox copies of `keys` as staying here.
    ///
    /// Takes explicit keys rather than "everything in the outbox now" so the set
    /// the user was shown is the set that is held: a backup written between the
    /// sheet being drawn and the button being pressed belongs to the new
    /// destination, not to a decision made before it existed.
    public static func holdOnThisMac(keys: [String]) {
        setHold(true, on: keys)
    }

    /// Undo ``holdOnThisMac(keys:)``, so the queue owes them again. Passing nil
    /// releases every held backup, which is what "copy everything now" means.
    public static func releaseHold(keys: [String]? = nil) {
        setHold(false, on: keys ?? heldOnThisMacKeys())
    }

    private static func setHold(_ held: Bool, on keys: [String]) {
        for key in keys {
            let dir = outboxRoot.appendingPathComponent(key, isDirectory: true)
            guard var meta = readMeta(in: dir) else { continue }
            // Cleared rather than set to false: absent is already the default
            // reading, and a sidecar that says nothing is one fewer field for a
            // later reader to wonder about.
            meta.keepOnThisMac = held ? true : nil
            guard let data = try? JSONEncoder().encode(meta) else { continue }
            try? data.write(
                to: dir.appendingPathComponent("backup.json"), options: .atomic)
        }
    }

    /// The app's name for a key, for a progress line someone can read.
    /// `com.pais.handy-1551b69e…` is an identity, not a name.
    public static func displayName(forKey key: String) -> String? {
        for store in reachableStores() {
            if let meta = readMeta(in: store.root.appendingPathComponent(key, isDirectory: true)) {
                return (meta.bundleName as NSString).deletingPathExtension
            }
        }
        return nil
    }

    /// Archive the outbox copy of `key` onto the destination and drop the local
    /// one. Throws — without touching either copy — when the disk is not there.
    ///
    /// The order is the whole of the safety argument, so it is worth stating
    /// plainly: the archive lands, then its digest is read back **from the
    /// destination**, then the sidecar is written, and only then is the local
    /// copy removed. At every point before that last step there is a complete,
    /// restorable backup somewhere. Reversing any two of them would open a
    /// window where a yanked cable leaves the user with no rollback point for an
    /// app that has just been updated — which is the one outcome this whole
    /// feature exists to avoid.
    ///
    /// The digest is deliberately computed by reading the file back off the
    /// destination rather than from the bytes we just had in hand. It costs one
    /// sequential read and it is the only thing here that actually proves the
    /// write arrived; hashing the source would certify something we did not
    /// store, which is the same mistake `save` explicitly avoids.
    @discardableResult
    public static func transferToDestination(
        forKey key: String, compression: BundleArchive.Compression? = nil
    ) async throws -> Backup {
        // Resolved per call, not captured once: the setting can change between
        // one transfer and the next, and the queue never passes one.
        let compression = compression ?? Self.compression
        guard let root = try destinationRoot() else {
            throw BackupError.destinationUnavailable(destination.volumeName ?? "backup disk")
        }
        let fm = FileManager.default
        let transferLock = try InstallLock.acquire(at: outboxRoot.appendingPathComponent(".transfer.lock"))
        defer { transferLock.release() }
        let outboxDir = outboxRoot.appendingPathComponent(key, isDirectory: true)
        guard let sourceIdentity = BackupSizeIndex.identity(of: outboxDir),
              let meta = readMeta(in: outboxDir)
        else { throw BackupError.noBackup(key) }
        let bundle = outboxDir.appendingPathComponent(meta.bundleName)
        guard fm.fileExists(atPath: bundle.path) else { throw BackupError.noBackup(key) }

        // Safe to create: `destinationRoot()` has already established that the
        // root exists and carries our marker, so this cannot conjure a path on
        // the boot volume.
        let targetDir = root.appendingPathComponent(key, isDirectory: true)
        let staging = root.appendingPathComponent(stagingPrefix(key: key), isDirectory: true)
        guard forceRemove(staging) else { throw BackupError.copyFailed(staging.path) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { await removeClearingImmutableFlagsOffPool(at: staging) }

        let archiveName = archiveName(forBundle: meta.bundleName)
        let archive = staging.appendingPathComponent(archiveName)
        // Stage the whole generation on the destination so a failed archive
        // or metadata write cannot split the previous generation.
        try await BundleArchive.archive(bundle: bundle, to: archive, compression: compression)

        let digest = try BundleArchive.sha256(of: archive)
        let bytes = (try? fm.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? nil

        // The generation's input-method user-data snapshot travels with it.
        //
        // It did not, before this change, and the shape of that bug is worth keeping
        // written down: the transfer packed `meta.bundleName` and nothing else,
        // then removed the whole outbox directory — so `UserData/` was dropped at
        // pack time and destroyed one line later, leaving a generation on the disk
        // that looked complete and could only ever restore the bundle. That is
        // precisely the downgrade-onto-newer-data case `InputMethodDataBackup`
        // exists to prevent, and nothing on screen said so.
        //
        // Packed BEFORE the sidecar is written, like the bundle archive above and
        // for the same reason: the sidecar is what makes this directory a readable
        // backup, so a transfer cut off anywhere before it leaves the outbox copy —
        // snapshot and all — as the one complete generation. A failure here is
        // therefore fatal to the transfer rather than best-effort: carrying on
        // would write a sidecar claiming a generation we know is incomplete, and
        // the local copy that still had the snapshot would then be deleted.
        let userData = outboxDir.appendingPathComponent(InputMethodDataBackup.directoryName,
                                                        isDirectory: true)
        var userDataArchiveName: String?
        var userDataDigest: String?
        if InputMethodDataBackup.snapshotExists(in: userData) {
            let name = Self.userDataArchiveName(forBundle: meta.bundleName)
            let userDataArchive = staging.appendingPathComponent(name)
            try await BundleArchive.archive(
                bundle: userData, to: userDataArchive, compression: compression)
            userDataArchiveName = name
            userDataDigest = try BundleArchive.sha256(of: userDataArchive)
        }

        var moved = meta
        moved.archivedBuildIdentity = await offCooperativePool(qos: .utility) {
            buildIdentity(of: bundle)
        }
        moved.archiveName = archiveName
        moved.archiveSHA256 = digest
        moved.archiveBytes = bytes
        moved.userDataArchiveName = userDataArchiveName
        moved.userDataArchiveSHA256 = userDataDigest
        moved.pendingTransfer = false
        guard let data = try? JSONEncoder().encode(moved),
              (try? data.write(to: staging.appendingPathComponent("backup.json"),
                               options: .atomic)) != nil else {
            throw BackupError.copyFailed(archive.path)
        }
        // Record what comparing this backup would otherwise have to unpack the whole
        // archive for. Here rather than in `save` for three reasons that all point
        // the same way: this is the only route a copy ever reaches a disk by, so the
        // cost is paid exactly where it is repaid; the bundle is still sitting on the
        // boot volume and has just been read end to end to compress it, so the walk
        // is local and warm; and a transfer runs on `BackupTransferQueue`, not on the
        // update the user is waiting for. A backup that stays on this Mac gets no
        // entry, which is the case where there was nothing to unpack anyway.
        //
        // Keyed by the manifest digest, which the sidecar above carries over
        // unchanged — so the entry written here is the one the comparison looks up
        // through the copy on the disk. Nil for a backup we never fingerprinted; see
        // `BackupFactsLibrary.Reference`.
        if let digest = meta.manifest?.digest {
            // Resolved here, not inside the hop — see `BackupFactsLibrary.entry(for:)`.
            let entry = BackupFactsLibrary.entry(
                for: BackupFactsLibrary.Reference(key: key, fingerprint: digest))
            let start = ContinuousClock.now
            let recorded = await offCooperativePool(qos: .utility) {
                guard let facts = try? BundleFactsReader.scan(root: bundle),
                      BackupSizeIndex.identity(of: outboxDir) == sourceIdentity else { return false }
                return BackupFactsLibrary.store(facts, at: entry)
            }
            if recorded {
                Log.install.notice(
                    "backup: recorded what \(key, privacy: .public) holds, so comparing it will not unpack the archive — \(String(describing: ContinuousClock.now - start), privacy: .public)")
            } else {
                Log.install.error(
                    "backup: could not record what \(key, privacy: .public) holds — comparing it with the installed app will unpack the archive")
            }
        }

        // Installs in another process must leave this generation alone from
        // the source check through publication and local removal.
        let installLock = ProcessInstallLock.shared
        try await installLock.claim()
        defer { await installLock.release() }
        try await offCooperativePool(qos: .utility) {
            let fm = FileManager.default
            guard BackupSizeIndex.identity(of: outboxDir) == sourceIdentity else {
                throw BackupError.noBackup(key)
            }
            if fm.fileExists(atPath: targetDir.path) {
                let previous = readMeta(in: targetDir)
                do {
                    _ = try fm.replaceItemAt(targetDir, withItemAt: staging,
                                             options: [.usingNewMetadataOnly])
                } catch {
                    // The replacement may already have landed before cleanup threw.
                    if (try? Data(contentsOf: targetDir.appendingPathComponent("backup.json"))) == data {
                        return
                    }
                    if !fm.fileExists(atPath: targetDir.path), let previous,
                       let relocated = (error as NSError).userInfo["NSFileOriginalItemLocationKey"] as? URL,
                       relocated.isFileURL, relocated != staging,
                       let original = readMeta(in: relocated),
                       original.savedAt == previous.savedAt,
                       original.archiveSHA256 == previous.archiveSHA256,
                       backupPayload(original, in: relocated, location: .destination) != nil {
                        try fm.moveItem(at: relocated, to: targetDir)
                    }
                    throw error
                }
            } else {
                try fm.moveItem(at: staging, to: targetDir)
            }
        }

        let store = activeStore(root: root)
        guard let committed = readMeta(in: targetDir), committed.archiveSHA256 == digest,
              let backup = backup(forKey: key, in: store),
              committed.userDataArchiveName == nil || hasUserDataSnapshot(key: key, meta: committed, in: store)
        else {
            throw BackupError.noBackup(key)
        }
        if BackupSizeIndex.identity(of: outboxDir) == sourceIdentity { forceRemove(outboxDir) }
        Log.install.notice(
            "backup: moved \(key, privacy: .public) to the backup disk (\(bytes ?? 0, privacy: .public) bytes)")
        return backup
    }

    // MARK: - Cleanup of interrupted work

    /// Remove scratch left behind by a transfer that was cut off — a yanked
    /// disk, a crash, a sleep the copy did not survive.
    ///
    /// Age is the only usable signal across processes, but a network volume's
    /// timestamps come from the server's clock and can be skewed, so this is the
    /// backstop and not the guard: `excluding` carries the keys a queue knows
    /// are in flight right now, and those are skipped regardless of what their
    /// mtime claims.
    public static func sweepStaleScratch(
        olderThan age: TimeInterval = 24 * 60 * 60, excluding inFlight: Set<String> = []
    ) {
        sweepStaleScratch(in: outboxRoot, age: age, inFlight: inFlight)
        if let destination = reachableDestinationRoot {
            sweepStaleScratch(in: destination, age: age, inFlight: inFlight)
        }
        sweepStaleRollbackPointStaging(age: age)
        sweepStaleRollbackPointStaging(age: age, in: pendingBackupsRoot)
    }

    /// The install rollback points stage in their own root
    /// (`.rollback-points/.staging-<key>-<UUID>`), which the walk above skips
    /// with every other hidden name. One a killed process left behind would
    /// otherwise go only when that app takes its next point. Staging alone:
    /// the points themselves are no scratch, however old. The pending copies
    /// stage in theirs (`.pending/.staging-…`) and are swept the same way.
    private static func sweepStaleRollbackPointStaging(age: TimeInterval, in root: URL? = nil) {
        let cutoff = Date().addingTimeInterval(-age)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root ?? rollbackPointsRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [])
        else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(".staging-") {
            guard let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate, modified < cutoff else { continue }
            if forceRemove(entry) {
                Log.install.notice(
                    "backup: removed staging \(entry.lastPathComponent, privacy: .public) under \((root ?? rollbackPointsRoot).lastPathComponent, privacy: .public), left by an interrupted install")
            }
        }
    }

    private static func sweepStaleScratch(in root: URL, age: TimeInterval, inFlight: Set<String>) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-age)
        let keys: [URLResourceKey] = [.contentModificationDateKey]

        func isStale(_ url: URL) -> Bool {
            guard let modified = (try? url.resourceValues(forKeys: Set(keys)))?
                .contentModificationDate else { return false }
            return modified < cutoff
        }

        guard let entries = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: keys, options: []) else { return }
        for entry in entries {
            let name = entry.lastPathComponent
            // A save that never finished: `.staging-<key>` at the store root.
            if name.hasPrefix(".staging-") {
                let key = String(name.dropFirst(".staging-".count))
                if !inFlight.contains(key), isStale(entry) { forceRemove(entry) }
                continue
            }
            // A transfer that never finished: the archive's `.partial` lives one
            // level down, inside the key's own directory, because that is where
            // it has to be for the rename into place to stay on one volume.
            guard !name.hasPrefix("."), !inFlight.contains(name) else { continue }
            guard let inner = try? fm.contentsOfDirectory(
                at: entry, includingPropertiesForKeys: keys, options: []) else { continue }
            for file in inner where file.lastPathComponent.hasSuffix(".partial") {
                if isStale(file) { forceRemove(file) }
            }
            // A key directory with no sidecar is not a backup — no read path can
            // see it and no other sweep would ever remove it. It is what an
            // interrupted transfer leaves when the archive landed but the sidecar
            // never did: dead bytes that would sit on the disk forever. Only ever
            // true inside our own store root, which is why the store owns a
            // subdirectory rather than the folder the user picked.
            if readMeta(in: entry) == nil, isStale(entry) {
                forceRemove(entry)
            }
        }
    }

    // MARK: - Query

    /// Whether restoring this backup would actually change the installed copy.
    ///
    /// The workbench hides a rollback that would be a no-op. That filter compared
    /// the backup's *marketing* label against the installed marketing string, so
    /// for an app that keeps one marketing version across builds every rollback
    /// looked like a no-op and the row vanished — after a real update, with a
    /// complete backup sitting on disk and no way to reach it.
    ///
    /// A backup with nothing comparable (an old sidecar with no version at all) is
    /// treated as distinct: offering a rollback that turns out to be a no-op is a
    /// far smaller failure than hiding one the user needs.
    public static func rollbackIsDistinct(installed: VersionSide, backup: VersionSide) -> Bool {
        guard !backup.isEmpty, !installed.isEmpty else { return true }
        return !VersionComparator.isSame(installed, as: backup)
    }

    /// The workbench calls this off the main thread for backups whose version
    /// pair alone would hide the rollback action.
    public static func rollbackBuildDiffers(installedAt app: URL, backup: Backup) -> Bool {
        let oldBuild = backup.location == .outbox
            ? buildIdentity(of: backup.bundlePath) : backup.archivedBuildIdentity
        return buildDiffers(at: app, from: oldBuild)
    }

    /// The sidecar in `dir`, or nil when there is none — or when it names its
    /// payload in a way `save` never writes.
    ///
    /// The names are joined onto store and scratch directories, so a sidecar
    /// someone else wrote must not be able to point them anywhere else: a
    /// `bundleName` of `../../x/Other.app` unpacked a destination archive
    /// outside the restore's scratch, and that happened before any integrity
    /// check could refuse it. `save` always writes `appPath.lastPathComponent`
    /// and derives both archive names from it, so a sidecar that disagrees is
    /// not one of ours, and "not a backup" is what nil already means here.
    private static func readMeta(in dir: URL) -> Meta? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("backup.json")),
              let meta = try? JSONDecoder().decode(Meta.self, from: data)
        else { return nil }
        guard isSingleBundleName(meta.bundleName) else { return nil }
        if let name = meta.archiveName, name != archiveName(forBundle: meta.bundleName) {
            return nil
        }
        if let name = meta.userDataArchiveName,
           name != userDataArchiveName(forBundle: meta.bundleName) {
            return nil
        }
        return meta
    }

    /// One path component naming an app bundle: what `save` records.
    static func isSingleBundleName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\0")
            && name.hasSuffix(".app") && name != ".app"
    }

    /// The backup for `key` held in a specific store.
    private static func backup(forKey key: String, in store: Store) -> Backup? {
        let dir = store.root.appendingPathComponent(key, isDirectory: true)
        guard let meta = readMeta(in: dir),
              let payload = backupPayload(meta, in: dir, location: store.location)
        else { return nil }
        return Backup(
            key: key, version: meta.version, buildVersion: meta.buildVersion,
            bundlePath: payload, store: store, savedAt: meta.savedAt,
            fromPackageInstall: meta.fromPackageInstall, fromAppStore: meta.fromAppStore,
            omittedFiles: meta.omittedFiles ?? [], manifest: meta.manifest,
            archivedBuildIdentity: meta.archivedBuildIdentity,
            purpose: meta.purpose ?? .userBackup)
    }

    private static func backupPayload(_ meta: Meta, in dir: URL, location: Backup.Location) -> URL? {
        let payload: URL
        switch location {
        case .outbox:
            payload = dir.appendingPathComponent(meta.bundleName)
        case .destination:
            // No archive name means the sidecar was copied but the archive was
            // not — nothing to restore from, so this is not a backup.
            guard let archiveName = meta.archiveName else { return nil }
            payload = dir.appendingPathComponent(archiveName)
        }
        // Not followed: a payload that is a symlink is not something `save` or a
        // transfer writes, and following it would restore whatever it points at.
        guard let type = (try? FileManager.default.attributesOfItem(atPath: payload.path))?[.type]
                as? FileAttributeType else { return nil }
        switch location {
        case .outbox: guard type == .typeDirectory else { return nil }
        case .destination: guard type == .typeRegular else { return nil }
        }
        return payload
    }

    /// The current backup for `key`, or nil if none exists.
    ///
    /// The outbox wins when a key exists in both. It is the newer copy by
    /// construction — a transfer only clears it after the destination copy is
    /// complete — and restoring from it is a local directory copy rather than
    /// unpacking an archive across a cable.
    public static func backup(forKey key: String) -> Backup? {
        for store in reachableStores() {
            if let found = backup(forKey: key, in: store) { return found }
        }
        return nil
    }

    // MARK: - Install rollback points

    /// The install rollback point for `key`, or nil. Never a user backup:
    /// ``backup(forKey:)`` answers for those, and does not see these.
    public static func rollbackPoint(forKey key: String) -> Backup? {
        backup(forKey: key, in: rollbackPointStore)
    }

    /// Every install rollback point, keyed by app key.
    ///
    /// Outside an install in progress, one left here guards an app that an
    /// install cut off left missing or unreadable: every attempt that ends
    /// normally settles its point (``InstallCoordinator/settleInstallRollbackPoint(for:)``),
    /// and the launch sweep drops the rest whose app is back. A point whose
    /// app is still broken stays until it is restored or deleted.
    public static func allRollbackPoints() -> [String: Backup] {
        var out: [String: Backup] = [:]
        for key in storedKeys(in: rollbackPointsRoot) {
            if let found = rollbackPoint(forKey: key) { out[key] = found }
        }
        return out
    }

    /// The install rollback points, described the way ``listing()`` describes
    /// backups, each row carrying ``Purpose/installRollbackPoint`` so a surface
    /// can say what it is ("saved when an update was interrupted").
    ///
    /// A separate call rather than rows in ``listing()``: every surface that
    /// reads that today deletes a row through ``remove(forKey:)``, which is the
    /// user's backup of the same key. A rollback-point row there would offer to
    /// delete one thing and delete the other.
    public static func rollbackPointListing() -> [Listing] {
        listing(in: rollbackPointStore)
            .sorted { ($0.savedAt ?? .distantPast) > ($1.savedAt ?? .distantPast) }
    }

    /// Drop the install rollback point for `key`: the install it was taken for
    /// succeeded, the user restored it, or the user deleted it. Leaves the
    /// user's backup of the same key alone, and the recorded facts with it —
    /// those describe that backup. A whole bundle copy, so off the pool.
    public static func removeRollbackPoint(forKey key: String) async {
        await removeClearingImmutableFlagsOffPool(
            at: rollbackPointsRoot.appendingPathComponent(key, isDirectory: true))
    }

    /// Each rollback point's key and the path it was taken from. A point
    /// without a readable sidecar is left out: nothing says where its app was,
    /// so nothing can say it is no longer needed.
    static func rollbackPointOrigins() -> [(key: String, appPath: URL)] {
        storedKeys(in: rollbackPointsRoot).compactMap { key in
            readMeta(in: rollbackPointsRoot.appendingPathComponent(key, isDirectory: true))
                .map { (key, URL(fileURLWithPath: $0.originalPath)) }
        }
    }

    /// Whether `app` is a bundle whose Info.plist reads — any version of it.
    /// What decides that a rollback point is no longer needed: an install that
    /// left this true did not leave the app deleted (brew's failure mode) or
    /// emptied (the same, when the successor has the bundle's name). Read the
    /// way ``installedShortVersion(atPath:)`` reads it, through `BundleLayout`,
    /// so a wrapped iOS app counts as readable rather than holding its point
    /// forever.
    static func hasReadableBundle(at app: URL) -> Bool {
        guard let data = try? Data(contentsOf: BundleLayout.infoPlistURL(for: app)),
              let info = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return false }
        return !info.isEmpty
    }

    // MARK: - Restore

    /// Swap the backed-up bundle for `key` back over `target`, returning the
    /// version restored. Copies the backup to a scratch dir first (so the stored
    /// backup survives the move that `InPlaceSwap` performs), then runs the same
    /// validated, atomic swap an install uses. The backup is left in place — a
    /// rollback shouldn't also destroy the only copy of the version it restored.
    ///
    /// Runs to completion if the calling task is cancelled: every child process
    /// in it is `.runToCompletion`, and `InPlaceSwap.replace` is too.
    @discardableResult
    public static func restore(forKey key: String, over target: URL) async throws -> String? {
        try await restoreReportingUserData(forKey: key, over: target).version
    }

    /// What a rollback did, beyond the version it put back.
    ///
    /// The bundle half of a rollback has always been able to report itself — it
    /// either threw or it returned a version. The user-data half could not: it was
    /// best-effort and logged, so an input-method rollback that restored the code
    /// and left the data at whatever the newer version made of it looked, on
    /// screen, exactly like one that restored both. That is the one outcome the
    /// snapshot exists to prevent, so it is carried out of here as a value the
    /// caller has to look at rather than a line in the log.
    public struct RestoreOutcome: Sendable, Equatable {
        /// The version the bundle was rolled back to, when the sidecar named one.
        public let version: String?
        public let userData: UserDataOutcome
        /// From the verified staged input method. An older sidecar may lack
        /// the build, and a later scan can already see another vendor update.
        public let inputMethodBuild: String?
    }

    /// The user-data half of a rollback.
    public enum UserDataOutcome: Sendable, Equatable {
        /// Not an input method — its state is inside the bundle that was just
        /// restored, so there is nothing else to say.
        case notApplicable
        /// The snapshot went back over the live data, at this many locations.
        case restored(Int)
        case partial(restored: Int, missing: Int)
        /// An input method whose generation carries no snapshot: the bundle is
        /// back and its dictionary, settings and account state are not. The
        /// reason is usually that the backup predates the snapshot, or — for a
        /// generation transferred by a build from before the snapshot travelled
        /// — that it was dropped on the way to the backup disk.
        case noSnapshot
        /// There was a snapshot and putting it back failed.
        case failed(String)

        /// Whether the user has to be told. Both of the non-nominal cases mean
        /// the same thing where it matters: the app went back and its data did
        /// not, so it is now a downgraded input method reading data a newer
        /// version wrote.
        public var isBundleOnly: Bool {
            switch self {
            case .notApplicable, .restored: return false
            case .partial(let restored, _): return restored == 0
            case .noSnapshot, .failed: return true
            }
        }
    }

    /// ``restore(forKey:over:)``, reporting what became of the input-method user
    /// data as well as the version. The plain `restore` is this, minus the half a
    /// caller with nowhere to show it cannot use.
    ///
    /// `purpose` picks which copy of `key` to put back: the user's backup, or
    /// the install rollback point. A rollback point is removed once it is back
    /// — it exists only to undo the install that never finished, and the app
    /// now holds exactly what it holds. A user backup stays, as it always has.
    @discardableResult
    public static func restoreReportingUserData(
        forKey key: String, over target: URL, from purpose: Purpose = .userBackup,
        matching selectedBackup: Backup? = nil, handoff: InputMethodHandoff.Request? = nil
    ) async throws -> RestoreOutcome {
        let stored = purpose == .userBackup ? backup(forKey: key) : rollbackPoint(forKey: key)
        guard let backup = stored else {
            throw BackupError.noBackup(key)
        }
        // A menu can outlive the backup it offered. Compare the generation at
        // the point of use so a re-read cannot select a replacement under the
        // same key. A transfer to another store preserves these fields.
        if let selectedBackup,
           backup.key != selectedBackup.key || backup.savedAt != selectedBackup.savedAt
               || backup.fingerprint != selectedBackup.fingerprint {
            throw BackupError.backupChanged(target.deletingPathExtension().lastPathComponent)
        }
        // Refuse a known generation before copying an archive or touching the
        // target. Older sidecars can lack the ID, so also check after unpacking.
        let directory = backup.bundlePath.deletingLastPathComponent()
        if com_sogou_inputmethod_sogou.matches(readMeta(in: directory)?.bundleID)
            || com_sogou_inputmethod_sogou.isCopy(target) {
            throw com_sogou_inputmethod_sogou.UnsafeRestore()
        }
        let fm = FileManager.default
        // Per attempt, not per key. Keyed on the app alone, two restores of the
        // same key shared one working directory — and since each deletes it going
        // in and again coming out, the second pulled the tree out from under the
        // first mid-copy. A unique name also means `createDirectory` below can
        // never be reporting success on somebody else's directory.
        let scratch = fm.temporaryDirectory
            .appendingPathComponent(
                "DuoUpdater-rollback-\(key)-\(UUID().uuidString)", isDirectory: true)
        // Builds written before the name carried an attempt id left their scratch
        // at the bare per-key path, and one holding a copy of a backup old enough
        // to carry `uchg` cannot be deleted by a plain `removeItem` — so it sat
        // there. Nothing reads it any more, but it is a whole bundle copy, so it
        // is reclaimed here rather than left in `/var/folders` forever. Only that
        // exact name: an attempt id belongs to a restore that may be running now.
        await removeClearingImmutableFlagsOffPool(
            at: fm.temporaryDirectory
                .appendingPathComponent("DuoUpdater-rollback-\(key)", isDirectory: true))
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        // Deleting a whole bundle copy, so it goes to Dispatch; flags cleared
        // because the copy carries whatever the backed-up app set on its files.
        defer { await removeClearingImmutableFlagsOffPool(at: scratch) }
        let outcome = try await restore(
            backup, key: key, stagingIn: scratch, over: target,
            requireSameGeneration: selectedBackup != nil, handoff: handoff)
        if purpose == .installRollbackPoint { await removeRollbackPoint(forKey: key) }
        return outcome
    }

    /// `restore(forKey:over:)` from the point its scratch directory exists.
    private static func restore(
        _ backup: Backup, key: String, stagingIn scratch: URL, over target: URL,
        requireSameGeneration: Bool, handoff: InputMethodHandoff.Request?
    ) async throws -> RestoreOutcome {
        // A destination copy is a single archive, not a directory, so it is
        // unpacked rather than copied — and unpacking is what puts the bundle's
        // metadata back after a filesystem that could not hold it.
        let staged: URL
        /// Where the snapshot for this generation can be read from, once the
        /// bundle is back. For an outbox backup that is the store itself; for a
        /// destination one it has to be unpacked first, and it is unpacked HERE,
        /// before the swap, so a rollback either has both halves in hand or knows
        /// it does not — rather than discovering after the bundle is already live
        /// that the archive it was counting on will not extract.
        var snapshotDirectory: URL?
        switch backup.location {
        case .outbox:
            staged = scratch.appendingPathComponent(backup.bundlePath.lastPathComponent)
            let ditto = await runDitto(from: backup.bundlePath, to: staged)
            guard ditto.ok else {
                Log.install.error(
                    "restore: ditto exited \(ditto.status, privacy: .public) copying the stored \(backup.bundlePath.lastPathComponent, privacy: .public) out of the backup store — \(ditto.stderrTail, privacy: .public)")
                throw BackupError.copyFailed(backup.bundlePath.path)
            }
        case .destination:
            staged = try await unpackFromDestination(backup, key: key, into: scratch)
        }
        // Identify the unpacked backup even if the target vanished, was
        // renamed or is outside Input Methods. The legacy path would exchange
        // code first and only then discover an unavailable or unsafe profile.
        if com_sogou_inputmethod_sogou.isCopy(staged) || com_sogou_inputmethod_sogou.isCopy(target) {
            throw com_sogou_inputmethod_sogou.UnsafeRestore()
        }
        let restoresUserData = InPlaceSwap.usesContentsRotation(target: target)
        // A CLI or workbench restore has no menu selection. Bind the two
        // halves of a guarded restore to the generation we just looked up too.
        let method = InputMethodHandoff.Method(
            bundleID: SignatureVerifier.infoPlist(of: staged)["CFBundleIdentifier"] as? String)
        // Reject an unsupported target before the ordinary bundle-only fallback.
        if method?.requiresStoppedCopy == true, !restoresUserData {
            throw InPlaceSwap.SwapError.invalidTarget("Restore this input method only at its system installation path.")
        }
        let requireSameGeneration = requireSameGeneration || (restoresUserData && method != nil)
        if restoresUserData {
            switch backup.location {
            case .outbox:
                // A rollback point carries no snapshot of its own, and the one
                // in the outbox belongs to the user's backup of this key — a
                // different generation. Reported as `.noSnapshot` below.
                let dir = InputMethodDataBackup.snapshotDirectory(forKey: key)
                snapshotDirectory = backup.purpose == .userBackup
                    && InputMethodDataBackup.snapshotExists(in: dir) ? dir : nil
            case .destination:
                snapshotDirectory = try await unpackUserDataFromDestination(
                    backup, key: key, into: scratch)
            }
        }
        if requireSameGeneration, let snapshot = snapshotDirectory, backup.location == .outbox {
            // The outbox path can be replaced before the data restore runs,
            // which is after the bundle swap. Keep this copy with the staged bundle.
            let stagedSnapshot = scratch.appendingPathComponent(snapshot.lastPathComponent)
            guard await InputMethodDataBackup.copyTree(from: snapshot, to: stagedSnapshot)
            else { throw BackupError.copyFailed(snapshot.path) }
            snapshotDirectory = stagedSnapshot
        }
        // Integrity gate before swapping a backup over the live app: a stored copy
        // that has changed since we wrote it has been corrupted or tampered with,
        // and swapping it in would brick the live app. Hard-fail rather than
        // restore it — a rollback that knowingly installs a damaged bundle is worse
        // than leaving the (working) current app in place. See `integrityHolds` for
        // why this asks about our own copy rather than the vendor's signature.
        //
        // Off the cooperative pool: it hashes the whole staged bundle, and for a
        // backup without a manifest it falls back to `SecStaticCodeCheckValidity`
        // (the #351 call). See `offCooperativePool`. The recorded manifest is read
        // HERE, before the hop: `root` honours the `rootOverride` task-local, and a
        // Dispatch thread has no task-locals — read inside the hop, a test's
        // scratch store silently became the real one and the tamper check passed
        // a tampered copy (`tamperingWithTheStoredCopyIsRefused` went red).
        // Whichever store this backup came out of: a disk copy's sidecar sits
        // beside its archive, not in the outbox.
        let recorded: BackupManifest?
        if requireSameGeneration {
            // A transfer can remove the outbox sidecar after staging. Use the
            // manifest read with the selected backup, even if its store moved.
            recorded = backup.manifest
            if recorded == nil || restoresUserData {
                // The bundle manifest cannot identify a legacy bundle or its
                // separate user-data snapshot. Check the generation after copying.
                let current = backup.purpose == .userBackup ? Self.backup(forKey: key) : rollbackPoint(forKey: key)
                // If the source moved before we could copy its snapshot, let the
                // user retry against the new location instead of restoring only the bundle.
                let snapshotAvailable = !restoresUserData || snapshotDirectory != nil
                    || current?.store.root == backup.store.root
                guard current?.savedAt == backup.savedAt, current?.fingerprint == backup.fingerprint,
                      snapshotAvailable else {
                    throw BackupError.backupChanged(target.deletingPathExtension().lastPathComponent)
                }
            }
        } else {
            let directory = backup.store.root.appendingPathComponent(key, isDirectory: true)
            recorded = readMeta(in: directory)?.manifest
        }
        guard await offCooperativePool(qos: .userInitiated, {
            integrityHolds(for: key, recorded: recorded, staged: staged)
        }) else {
            throw BackupError.backupCorrupted(backup.bundlePath.lastPathComponent)
        }
        // A key found through a `BundleIDMigration` holds the other id of the
        // pair, so "this backup is this app" no longer follows from the key.
        // Blocking Security calls when the ids differ, so off the pool.
        //
        // The requirement the authenticity gate checked is handed to the swap,
        // so a privileged swap checks the copy root made against the same text
        // — the scratch copy checked here is in this user's temporary
        // directory, and anything running as this user can replace it before
        // root copies it. Nil (no installed signature to check against) makes
        // the swap refuse its privileged route.
        let (rootCheck, stagedID) = try await offCooperativePool(qos: .userInitiated) {
            let stagedID = try verifyRestoreIdentity(staged: staged, over: target)
            return (try verifyRestoreAuthenticity(staged: staged, over: target), stagedID)
        }
        // A live input method can keep serving the displaced dictionary.
        // Prepare both halves first, then commit them under one process guard.
        if restoresUserData,
           let plan = try await offCooperativePool(qos: .userInitiated, {
               try InputMethodHandoff.Restore(staged: staged, target: target, request: handoff)
           }) {
            let data = try await InputMethodDataBackup.prepareRestore(
                from: snapshotDirectory, in: scratch, method: plan.method, bundleID: plan.bundleID)
            try await plan.apply(staged: staged, data: data, request: handoff)
            return RestoreOutcome(version: backup.version, userData: snapshotDirectory == nil
                                  ? .noSnapshot : .restored(data.items.count), inputMethodBuild: plan.restoredBuild)
        }
        // The restore's point of no return (`InstallCommit`): a cancel before it
        // leaves the live app as it is and the scratch copy to the `defer`; one
        // during it is not seen.
        //
        // Nothing at the target — the app vanished, as an interrupted brew
        // install leaves it — is not something to swap with: `replace` refuses
        // a target that does not exist, by design, before its privileged path
        // could act on it. Put the copy where it was instead. A target that is
        // there but emptied (brew clears a bundle's contents when the new one
        // has the same name) is still a bundle, and takes the ordinary swap.
        try await InstallCommit.run("restore swap") {
            if InPlaceSwap.isAbsent(target) {
                try await InPlaceSwap.placeBack(
                    newApp: staged, at: target, stagedCheck: rootCheck, refuseElevationWithoutCheck: true)
            } else {
                // A rollback point may predate the user moving data inside the live bundle.
                let originalCheck = InPlaceSwap.preExchangeCheck
                try await InPlaceSwap.$preExchangeCheck.withValue({
                    try originalCheck?()
                    try verifyRestoreDataLocation(stagedID: stagedID, over: target)
                }) {
                    let isDBX = stagedID == com_dbx_app.bundleID
                    do {
                        _ = try await InPlaceSwap.replace(
                            newApp: staged, over: target, stagedCheck: rootCheck,
                            refuseElevationWithoutCheck: true, refuseElevation: isDBX)
                    } catch is UnanchoredElevatedInstallError where isDBX {
                        throw DBXChannel.replacementRefusal(at: target)
                    }
                }
            }
        }
        // The app is back, so an install recorded as having cut it off no
        // longer describes it.
        InstallJournal.resolveInterrupted(at: target)
        // An input method's settings and learned dictionary are not in the bundle,
        // so restoring the bundle alone rolls back the code and leaves the data at
        // whatever the newer version made of it. Restore the snapshot taken with
        // this backup, if there is one. Best-effort and reported: the bundle is
        // already back, and failing the rollback now would be a worse answer than
        // an incomplete one that says so.
        var userData: UserDataOutcome = .notApplicable
        if InPlaceSwap.usesContentsRotation(target: target) {
            guard let snapshotDirectory else {
                // Reported, not merely logged. A bundle-only rollback of an input
                // method leaves a downgraded app reading data a newer version
                // wrote — the exact case the snapshot exists to prevent — and the
                // user is the only one who can decide what to do about it.
                Log.install.error(
                    "rollback: \(target.lastPathComponent, privacy: .public) is back, but this generation carries no user-data snapshot — its dictionary and settings are whatever the newer version left")
                return RestoreOutcome(version: backup.version, userData: .noSnapshot, inputMethodBuild: nil)
            }
            do {
                // Held to where this app's data can live, by the names of the
                // bundle now in place: the snapshot's manifest is a file in the
                // store, and names its own targets.
                let snapshot = try await InputMethodDataBackup.restoreReporting(
                    forKey: key, from: snapshotDirectory,
                    bundleName: target.deletingPathExtension().lastPathComponent,
                    bundleID: SignatureVerifier.infoPlist(of: target)["CFBundleIdentifier"] as? String)
                // Said plainly because the files on disk are only half of it: a
                // running input method holds its preferences and its mmkv/dictionary
                // files open, so what it is using is not what was just restored
                // until it is restarted. Not measured either way for these two apps
                // — stated as the caveat it is rather than implied to be handled.
                Log.install.notice(
                    "rollback: restored \(snapshot.locations.count, privacy: .public) user-data location(s) with \(target.lastPathComponent, privacy: .public), \(snapshot.missing, privacy: .public) missing")
                userData = snapshot.missing == 0
                    ? .restored(snapshot.locations.count)
                    : .partial(restored: snapshot.locations.count, missing: snapshot.missing)
            } catch {
                Log.install.error(
                    "rollback: \(target.lastPathComponent, privacy: .public) is back, but its user data was not restored — \(error.localizedDescription, privacy: .public)")
                userData = .failed(error.localizedDescription)
            }
        }
        return RestoreOutcome(version: backup.version, userData: userData, inputMethodBuild: nil)
    }

    static func verifyRestoreDataLocation(stagedID: String?, over target: URL) throws {
        if stagedID == com_github_wox.bundleID, !WoxChannel.canReplaceBundle(target) {
            throw OneClickGateRegistry.Withheld(
                appName: target.deletingPathExtension().lastPathComponent, reason: WoxChannel.dataProtectionReason)
        }
        if stagedID == com_dbx_app.bundleID, !DBXChannel.canReplaceBundle(target) {
            throw DBXChannel.replacementRefusal(at: target)
        }
    }

    /// Refuse to put a backup back over a copy with a different bundle id,
    /// unless a registered rename pairs the two and both are signed by its Team.
    ///
    /// Same id — every backup found under the app's own key — passes without
    /// reading a signature, so nothing changes for it, ad-hoc and unsigned apps
    /// included. The ids are Info.plist's, the same ones the keys are made from;
    /// the signed identifier is not used, because a linker-signed ad-hoc build
    /// signs as its executable's name, not its bundle id (measured 2026-10-09:
    /// `clang` into `T.app` with `CFBundleIdentifier` `com.example.t` reports
    /// `Identifier=T`).
    /// Retain the checked ID through the exchange. A later plist read may fail.
    @discardableResult
    static func verifyRestoreIdentity(
        staged: URL, over target: URL, migrations: [BundleIDMigration] = BundleIDMigration.all
    ) throws -> String? {
        let backup = SignatureVerifier.infoPlist(of: staged)
        let installed = SignatureVerifier.infoPlist(of: target)
        let backupID = backup["CFBundleIdentifier"] as? String
        let installedID = installed["CFBundleIdentifier"] as? String
        guard backupID != installedID else { return backupID }
        // Nothing at the target names itself: it is gone, or brew emptied it.
        // There is no other identity to refuse in favour of, and the key —
        // path-scoped — already ties this backup to this location. Refusing
        // here would refuse exactly the restore an interrupted install needs.
        guard installedID != nil || !installed.isEmpty else {
            Log.install.notice(
                "rollback: nothing readable at \(target.lastPathComponent, privacy: .public) to compare with — restoring \(backupID ?? "?", privacy: .public) by its path-scoped key")
            return backupID
        }
        guard let backupID, let installedID,
              BundleIDMigration.restoreMigration(
                backup: backupID, installed: installedID,
                backupVersion: backup["CFBundleShortVersionString"] as? String,
                installedVersion: installed["CFBundleShortVersionString"] as? String,
                backupTeam: validatedTeamIdentifier(at: staged),
                installedTeam: try? SignatureVerifier.teamIdentifier(at: target),
                in: migrations) != nil
        else {
            Log.install.error(
                "rollback: the backup is \(backupID ?? "?", privacy: .public) and the installed copy is \(installedID ?? "?", privacy: .public), and no registered rename with a matching Team pairs them — refusing to restore")
            throw BackupError.identityMismatch(backup: backupID ?? "?", installed: installedID ?? "?")
        }
        return backupID
    }

    /// Refuse to put a backup back over a certificate-signed app unless the
    /// backup satisfies the installed copy's designated requirement.
    ///
    /// The integrity gate cannot answer this: the manifest it compares against
    /// sits in the same store as the copy, so whoever can rewrite one can
    /// rewrite both, and the hash takes no key. The installed copy's signature
    /// is the one reference the store does not hold.
    ///
    /// - Only when the installed copy has a certificate chain. An ad-hoc copy's
    ///   designated requirement is its own cdhash, which no other build meets,
    ///   so applying it would refuse every legitimate rollback of that app; an
    ///   unsigned copy has nothing to compare with. A target that is gone or
    ///   emptied has no signature either — both pass here, and the swap then
    ///   refuses only its privileged route (`refuseElevationWithoutCheck`).
    /// - The installed copy's own designated requirement, Team or no Team. It
    ///   is what already binds the app to its developer across certificate
    ///   renewals, and it carries both the Developer ID and the App Store
    ///   branch. A requirement pinned on `certificate leaf[subject.OU]` alone
    ///   refuses every App Store app: their leaf is Apple's certificate and the
    ///   Team is only in the code directory (measured 2026-10-25 on AndroMeld,
    ///   Developer and Microsoft Word, all from the App Store).
    /// - A backup signed as a different identifier — a `BundleIDMigration`
    ///   rollback, which `verifyRestoreIdentity` has already admitted — is held
    ///   to the same requirement with only its `identifier` clause re-aimed.
    /// - `kSecCSDoNotValidateResources`: apps that write inside their own
    ///   bundle (ToDesk, EasyConnect — see `BackupManifest`) break their
    ///   resource seal, and a faithful copy of one must still roll back. The
    ///   code directory and main executable are still checked.
    /// - What skipping resources gives up structurally is asked separately.
    ///   `kSecCSStrictValidate` refuses a main executable or `Contents` that is
    ///   a link; it does not refuse `Contents/MacOS` as a link out of the bundle
    ///   (measured 2026-10-25), so that is checked here, for every backup: the
    ///   signature checks pass on the genuine copy it points at, and once the
    ///   bundle is back the executable is whatever that file becomes. No app in
    ///   `/Applications` on the development machine (199) has either link.
    ///
    /// Returns what a privileged swap re-checks root's own copy against
    /// (`InPlaceSwap.stagedCopyCheck`), or nil when there is no installed
    /// signature to check against.
    @discardableResult
    static func verifyRestoreAuthenticity(
        staged: URL, over target: URL
    ) throws -> InPlaceSwap.StagedCopyRequirement? {
        for interior in ["Contents", "Contents/MacOS"] {
            let path = staged.appendingPathComponent(interior).path
            if (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
                == .typeSymbolicLink {
                Log.install.error(
                    "rollback: \(interior, privacy: .public) in the backup of \(target.lastPathComponent, privacy: .public) is a link — refusing to restore")
                throw BackupError.backupCorrupted(staged.lastPathComponent)
            }
        }
        guard let installed = staticCode(at: target),
              let info = signingInformation(installed),
              let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              !certificates.isEmpty
        else { return nil }
        var designated: SecRequirement?
        var designatedText: CFString?
        let backup = staticCode(at: staged)
        var requirement: SecRequirement?
        var requirementText: String?
        if SecCodeCopyDesignatedRequirement(installed, [], &designated) == errSecSuccess,
           let designated,
           SecRequirementCopyString(designated, [], &designatedText) == errSecSuccess,
           let designatedText,
           let text = restoreRequirementText(
               installedDR: designatedText as String,
               installedIdentifier: info[kSecCodeInfoIdentifier as String] as? String,
               backupIdentifier: backup.flatMap(signingInformation)?[kSecCodeInfoIdentifier as String]
                   as? String) {
            _ = SecRequirementCreateWithString(text as CFString, [], &requirement)
            requirementText = text
        }
        let status: OSStatus
        if let requirement, let backup {
            status = checkValidity(backup, requirement, strict: true)
        } else {
            status = errSecCSReqFailed
        }
        guard status == errSecSuccess, let requirementText else {
            Log.install.error(
                "rollback: the backup of \(target.lastPathComponent, privacy: .public) does not satisfy the installed copy's designated requirement (status \(status, privacy: .public)) — refusing to restore")
            throw BackupError.signerMismatch(target.lastPathComponent)
        }
        return InPlaceSwap.StagedCopyRequirement(
            text: requirementText, validatesResources: false)
    }

    /// The requirement text a backup is held to: the installed copy's
    /// designated requirement, with its `identifier` clause re-aimed at the
    /// backup's signed identifier when the two differ. Nil — refuse — when the
    /// clause is not there exactly once to re-aim, or the identifier is not one
    /// that can be spliced into requirement text safely.
    ///
    /// Duplicates `SignatureVerifier.requirement(_:reaimedFrom:to:)` from #1661,
    /// which is a separate PR this one must not depend on; once both are on
    /// main this can call that instead.
    static func restoreRequirementText(
        installedDR: String, installedIdentifier: String?, backupIdentifier: String?
    ) -> String? {
        guard let backupIdentifier, backupIdentifier != installedIdentifier else { return installedDR }
        guard let installedIdentifier, isPlainIdentifier(installedIdentifier),
              isPlainIdentifier(backupIdentifier)
        else { return nil }
        let quoted = "identifier \"\(installedIdentifier)\""
        let quotedCount = installedDR.components(separatedBy: quoted).count - 1
        if quotedCount == 1 {
            return installedDR.replacingOccurrences(
                of: quoted, with: "identifier \"\(backupIdentifier)\"")
        }
        guard quotedCount == 0 else { return nil }
        // `SecRequirementCopyString` may leave a plain identifier unquoted.
        let pattern = "identifier " + NSRegularExpression.escapedPattern(for: installedIdentifier)
            + "(?=$|[\\s)])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(installedDR.startIndex..., in: installedDR)
        guard regex.numberOfMatches(in: installedDR, range: range) == 1 else { return nil }
        return regex.stringByReplacingMatches(
            in: installedDR, range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: "identifier \"\(backupIdentifier)\""))
    }

    /// Characters a signing identifier is made of, and nothing that could end
    /// a quoted string in requirement text.
    private static func isPlainIdentifier(_ identifier: String) -> Bool {
        !identifier.isEmpty && identifier.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_")
        }
    }

    /// The Team ID `bundle` is signed with, only if its signature actually
    /// holds for that Team. `teamIdentifier(at:)` reports what a signature
    /// claims without checking it, which is not enough to vouch for a backup.
    ///
    /// Two ways a Team holds: a Developer ID signature, whose leaf certificate
    /// carries the Team as its OU; or an App Store signature, whose leaf is
    /// Apple's (`1.2.840.113635.100.6.1.9`) — Apple signed the code directory
    /// the Team is read from, so it is Apple's word for it.
    static func validatedTeamIdentifier(at bundle: URL) -> String? {
        guard let team = try? SignatureVerifier.teamIdentifier(at: bundle),
              let developerID = teamRequirement(team),
              let code = staticCode(at: bundle)
        else { return nil }
        if checkValidity(code, developerID) == errSecSuccess { return team }
        var appStore: SecRequirement?
        let text = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists"
        guard SecRequirementCreateWithString(text as CFString, [], &appStore) == errSecSuccess,
              let appStore, checkValidity(code, appStore) == errSecSuccess
        else { return nil }
        return team
    }

    /// Any certificate Apple issued to `team` as a Developer ID, renewals
    /// included.
    static func teamRequirement(_ team: String) -> SecRequirement? {
        // A Team ID is ten alphanumerics; anything else is not one, and must
        // not be spliced into requirement text.
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return nil }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
        else { return nil }
        return requirement
    }

    private static func signingInformation(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(
                code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return info as? [String: Any]
    }

    private static func staticCode(at url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// `strict` adds `kSecCSStrictValidate`: a bundle "structured in a way that
    /// would allow tampering" is refused without resources being validated —
    /// measured 2026-10-25 refusing a main executable or `Contents` that links
    /// out of the bundle, and passing ToDesk and EasyConnect as installed.
    private static func checkValidity(
        _ code: SecStaticCode, _ requirement: SecRequirement, strict: Bool = false
    ) -> OSStatus {
        var flags = kSecCSCheckAllArchitectures | kSecCSDoNotValidateResources
        if strict { flags |= kSecCSStrictValidate }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), requirement)
    }

    /// Unpack this generation's user-data snapshot out of the destination into
    /// `scratch`, or nil when it carries none.
    ///
    /// The digest is checked before unpacking for the same reason the bundle
    /// archive's is — it is the only question bytes on a foreign filesystem can
    /// answer — but the consequence of failing it is different, and deliberately
    /// so: a corrupt snapshot does not fail the rollback, it degrades it to
    /// bundle-only, which the caller then has to say out loud. The bundle is the
    /// thing that must be right or absent; the snapshot is the thing the user
    /// needs to know the truth about.
    private static func unpackUserDataFromDestination(
        _ backup: Backup, key: String, into scratch: URL
    ) async throws -> URL? {
        let dir = backup.bundlePath.deletingLastPathComponent()
        guard let meta = readMeta(in: dir), let name = meta.userDataArchiveName else { return nil }
        let archive = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: archive.path) else {
            Log.install.error(
                "rollback: the sidecar for \(key, privacy: .public) names a user-data snapshot that is not on the disk")
            return nil
        }
        if let expected = meta.userDataArchiveSHA256 {
            guard (try? BundleArchive.sha256(of: archive)) == expected else {
                Log.install.error(
                    "rollback: the user-data snapshot for \(key, privacy: .public) on the backup disk does not match what was written — not restoring it")
                return nil
            }
        }
        let staged = scratch.appendingPathComponent(
            InputMethodDataBackup.directoryName, isDirectory: true)
        do {
            try await BundleArchive.extract(archive: archive, into: staged)
        } catch {
            Log.install.error(
                "rollback: the user-data snapshot for \(key, privacy: .public) would not unpack — \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return InputMethodDataBackup.snapshotExists(in: staged) ? staged : nil
    }

    /// Unpack a destination archive into `scratch`, returning the bundle.
    ///
    /// The digest is checked **before** unpacking rather than after. It is the
    /// only integrity question that can be asked about bytes sitting on a
    /// foreign filesystem, it costs one sequential read of a file we are about
    /// to read anyway, and failing here means the manifest gate downstream never
    /// has to explain a difference that a truncated transfer already accounts for.
    private static func unpackFromDestination(
        _ backup: Backup, key: String, into scratch: URL
    ) async throws -> URL {
        let dir = backup.bundlePath.deletingLastPathComponent()
        guard let meta = readMeta(in: dir) else { throw BackupError.noBackup(key) }

        if let expected = meta.archiveSHA256 {
            let actual = try BundleArchive.sha256(of: backup.bundlePath)
            guard actual == expected else {
                Log.install.error(
                    "rollback: the archive for \(key, privacy: .public) on the backup disk does not match what was written — refusing to restore")
                throw BackupError.backupCorrupted(backup.bundlePath.lastPathComponent)
            }
        }

        // The leaf only, as the outbox case takes it: `readMeta` already refuses
        // a name with a path in it, and this keeps it so if that ever changes.
        let staged = scratch.appendingPathComponent(
            (meta.bundleName as NSString).lastPathComponent)
        try await BundleArchive.extract(archive: backup.bundlePath, into: staged)
        return staged
    }

    // MARK: - Generations with no user-data snapshot

    /// One stored generation of an input method that cannot restore its user
    /// data — the bundle is there, the snapshot beside it is not.
    public struct MissingUserDataSnapshot: Sendable, Equatable {
        public let key: String
        /// The app's name without `.app`, for a line someone can read.
        public let name: String
        public let version: String?
        /// Which store the generation is in, so a report can name the disk.
        public let store: Store
    }

    /// Every stored generation of an input method with no user-data snapshot.
    ///
    /// Why this is worth asking at all: builds from before this change dropped
    /// the snapshot
    /// when they moved a generation to a backup disk (see the comment in
    /// ``transferToDestination(forKey:compression:)``), so a user who adopted a
    /// backup disk has input-method rollback points on it that silently restore
    /// the bundle alone. They are indistinguishable from a generation that never
    /// had a snapshot — an older backup, or one taken while rollback points were
    /// off — and that is fine, because **the answer is the same either way**.
    ///
    /// What is deliberately *not* offered is a repair. The obvious one — snapshot
    /// the live data now and attach it to the old generation — would attach the
    /// data written by the NEWER version to the rollback point for the OLDER one,
    /// so a later rollback would restore the bundle and then put back exactly the
    /// data the rollback was trying to get away from, while reporting success.
    /// That is worse than the gap it papers over. The data that belonged with
    /// these generations was deleted on the machines it happened on and is not
    /// recoverable; the honest handling is to know which generations are affected
    /// and to say so at the moment it matters, which
    /// ``UserDataOutcome/noSnapshot`` does at rollback time.
    ///
    /// Recognised by the install path recorded in the sidecar rather than by
    /// anything about the copy, matching `UpdatePolicy.isInputMethod` — the same
    /// rule that decided a snapshot was owed in the first place.
    public static func generationsMissingUserDataSnapshot() -> [MissingUserDataSnapshot] {
        var out: [MissingUserDataSnapshot] = []
        var seen = Set<String>()
        for store in reachableStores() {
            for key in storedKeys(in: store.root) {
                let dir = store.root.appendingPathComponent(key, isDirectory: true)
                guard let meta = readMeta(in: dir) else { continue }
                guard UpdatePolicy.isInputMethod(URL(fileURLWithPath: meta.originalPath))
                else { continue }
                // The outbox wins over a disk copy of the same key, the way
                // `backup(forKey:)` reads them — a rollback would use that one,
                // so it is the one whose snapshot decides the answer.
                guard seen.insert(key).inserted else { continue }
                guard !hasUserDataSnapshot(key: key, meta: meta, in: store) else { continue }
                out.append(MissingUserDataSnapshot(
                    key: key,
                    name: (meta.bundleName as NSString).deletingPathExtension,
                    version: meta.version, store: store))
            }
        }
        return out
    }

    /// Whether the generation for `key` in `store` can restore user data.
    ///
    /// Asks the store the question its own rollback would ask: the outbox keeps
    /// the snapshot as a directory with a manifest, the destination keeps it as
    /// an archive the sidecar names. A sidecar that names one is not enough —
    /// the file has to be there, since the whole failure being detected here is
    /// a generation whose record and contents disagree.
    private static func hasUserDataSnapshot(key: String, meta: Meta, in store: Store) -> Bool {
        switch store.location {
        case .outbox:
            return InputMethodDataBackup.snapshotExists(
                in: store.root
                    .appendingPathComponent(key, isDirectory: true)
                    .appendingPathComponent(InputMethodDataBackup.directoryName, isDirectory: true))
        case .destination:
            guard let name = meta.userDataArchiveName else { return false }
            return FileManager.default.fileExists(
                atPath: store.root
                    .appendingPathComponent(key, isDirectory: true)
                    .appendingPathComponent(name).path)
        }
    }

    // MARK: - Verification

    /// What a stored backup would do if it were needed right now.
    ///
    /// The distinction between the cases is the whole point. "Not verifiable" is
    /// not a pass and not a failure — a backup written before fingerprints were
    /// recorded genuinely cannot be checked, and reporting it as fine would be a
    /// reassurance nobody earned. Only ``mismatch`` means the bytes changed.
    public struct VerifyOutcome: Sendable, Equatable {
        public enum Result: Sendable, Equatable {
            case ok
            /// The stored copy is not what was stored.
            case mismatch(String)
            /// Nothing to compare against.
            case unverifiable(String)
            /// The copy could not be read at all.
            case unreadable(String)

            public var isFailure: Bool {
                if case .mismatch = self { return true }
                if case .unreadable = self { return true }
                return false
            }
        }
        public let key: String
        public let name: String
        public let version: String?
        /// Which store the checked copy is in, so a report can name the disk. A
        /// run covers several at once, and "on the backup disk" identifies none
        /// of them.
        public let store: Store
        public var location: Backup.Location { store.location }
        public let result: Result
    }

    /// Check every stored backup without restoring anything.
    ///
    /// Each store is asked the strongest question that is cheap there. An outbox
    /// copy is a bundle on APFS, so its recorded manifest is recomputed in place —
    /// the same comparison a rollback would make, at the same fidelity, for the
    /// cost of a tree walk. A destination copy is one archive on a filesystem we
    /// deliberately assume nothing about, so the digest recorded when it was
    /// written is recomputed: that proves the bytes on the disk are the bytes we
    /// sent, which is the only question those bytes can answer without unpacking.
    ///
    /// `deep` closes the remaining gap on the destination by extracting the
    /// archive to a scratch directory and comparing the manifest — exactly what a
    /// restore does, without the swap. It needs room for a full bundle and takes
    /// as long as a rollback would, which is why it is not the default.
    public static func verify(deep: Bool = false) async -> [VerifyOutcome] {
        var out: [VerifyOutcome] = []
        for store in reachableStores() {
            out += await verify(in: store, deep: deep)
        }
        return out
    }

    private static func verify(in store: Store, deep: Bool) async -> [VerifyOutcome] {
        let root = store.root
        let location = store.location
        let fm = FileManager.default

        // A nested function rather than `compactMap`'s closure: a deep check
        // unpacks an archive, which is a child process this has to await.
        func check(_ key: String) async -> VerifyOutcome? {
            let dir = root.appendingPathComponent(key, isDirectory: true)
            // No sidecar is not a damaged backup, it is not a backup — the sweeper
            // deals with those, and reporting them here would put remnants in a
            // list whose every other row is something the user can act on.
            guard let meta = readMeta(in: dir) else { return nil }
            func outcome(_ result: VerifyOutcome.Result) -> VerifyOutcome {
                VerifyOutcome(
                    key: key, name: (meta.bundleName as NSString).deletingPathExtension,
                    version: meta.version, store: store, result: result)
            }

            switch location {
            case .outbox:
                let bundle = dir.appendingPathComponent(meta.bundleName)
                guard fm.fileExists(atPath: bundle.path) else {
                    return outcome(.unreadable("the stored bundle is gone"))
                }
                guard let recorded = meta.manifest else {
                    return outcome(.unverifiable("taken before fingerprints were recorded"))
                }
                guard let current = BackupManifest.compute(for: bundle) else {
                    return outcome(.unreadable("the stored bundle could not be fingerprinted"))
                }
                guard current == recorded else {
                    return outcome(.mismatch(
                        "\(current.fileCount) files now, \(recorded.fileCount) when it was stored"))
                }
                return outcome(.ok)

            case .destination:
                guard let archiveName = meta.archiveName else {
                    return outcome(.unreadable("the sidecar names no archive"))
                }
                let archive = dir.appendingPathComponent(archiveName)
                guard fm.fileExists(atPath: archive.path) else {
                    return outcome(.unreadable("the archive is gone"))
                }
                guard let expected = meta.archiveSHA256 else {
                    return outcome(.unverifiable("moved before digests were recorded"))
                }
                guard let actual = try? BundleArchive.sha256(of: archive) else {
                    return outcome(.unreadable("the archive could not be read"))
                }
                guard actual == expected else {
                    return outcome(.mismatch("the archive is not the one that was written"))
                }
                guard deep else { return outcome(.ok) }
                return outcome(await deepCheck(archive: archive, meta: meta))
            }
        }

        var results: [VerifyOutcome] = []
        for key in storedKeys(in: root) {
            if let result = await check(key) { results.append(result) }
        }
        return results
    }

    private static func deepCheck(archive: URL, meta: Meta) async -> VerifyOutcome.Result {
        guard let recorded = meta.manifest else {
            return .unverifiable("taken before fingerprints were recorded")
        }
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(
            "DuoUpdater-verify-\(UUID().uuidString)", isDirectory: true)
        defer { forceRemove(scratch) }
        let staged = scratch.appendingPathComponent(
            (meta.bundleName as NSString).lastPathComponent)
        do {
            try await BundleArchive.extract(archive: archive, into: staged)
        } catch {
            return .unreadable("the archive would not unpack — "
                + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
        guard let current = BackupManifest.compute(for: staged) else {
            return .unreadable("the unpacked bundle could not be fingerprinted")
        }
        guard current == recorded else {
            return .mismatch(
                "\(current.fileCount) files unpacked, \(recorded.fileCount) when it was stored")
        }
        return .ok
    }

    /// Whether the staged copy is still what we stored.
    ///
    /// Prefers the manifest recorded at save time, which asks the question a
    /// gate on a *backup* should ask. Falls back to the vendor code signature
    /// only for backups written before manifests existed — that gate refuses
    /// apps which break their own seal by writing state inside their bundle
    /// (ToDesk, EasyConnect), so a faithful copy of what the user was running
    /// was rejected as "corrupted".
    /// Both the recorded manifest and the recomputation are taken on APFS — the
    /// sidecar's was computed on the outbox copy, and `staged` is in the
    /// temporary directory — so this comparison never straddles two filesystems
    /// no matter where the bytes were parked in between. That is what keeps a
    /// backup on an exFAT stick or an SMB share restorable rather than only
    /// apparently stored.
    private static func integrityHolds(
        for key: String, recorded: BackupManifest?, staged: URL
    ) -> Bool {
        if let recorded {
            guard let current = BackupManifest.compute(for: staged) else {
                Log.install.error(
                    "rollback: could not fingerprint the staged backup for \(key, privacy: .public) — refusing to restore")
                return false
            }
            guard current == recorded else {
                Log.install.error(
                    "rollback: backup for \(key, privacy: .public) does not match what was stored (\(current.fileCount, privacy: .public) files now, \(recorded.fileCount, privacy: .public) then) — refusing to restore")
                return false
            }
            return true
        }

        guard backupSignatureLooksValid(staged) else {
            Log.install.error(
                "rollback: backup for \(key, privacy: .public) has no stored fingerprint and failed signature validation — refusing to restore")
            return false
        }
        return true
    }

    /// True if the staged backup either validates cleanly or is simply unsigned;
    /// false only when a present signature fails to validate (corruption/tampering).
    private static func backupSignatureLooksValid(_ bundle: URL) -> Bool {
        do {
            try SignatureVerifier.verifyCodeSignature(appAt: bundle)
            return true
        } catch let SignatureVerifier.VerifyError.codeSignatureInvalid(status)
                    where status == errSecCSUnsigned {
            return true
        } catch {
            return false
        }
    }

    /// Keys that have a directory under `root`, hidden entries skipped so the
    /// `.staging-` scratch and the volume marker never read as backups.
    private static func storedKeys(in root: URL) -> [String] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return dirs.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }.map(\.lastPathComponent)
    }

    /// Every current backup, keyed by app key — one scan of each store.
    /// Lets the UI light up rollback affordances without a stat per app.
    ///
    /// The union matters more than it looks. A read path that saw only the
    /// destination would report "no backups" whenever the disk was detached,
    /// which is indistinguishable, on screen, from having none — and the copies
    /// waiting in the outbox to be transferred would be invisible precisely
    /// while they were the only ones present.
    public static func allBackups() -> [String: Backup] {
        var out: [String: Backup] = [:]
        // Reverse order, so the outbox is applied last and wins a collision: it
        // is the newer copy, and restoring from it does not go over the cable.
        // Between two disks the first one listed wins, which is the active disk —
        // the only one this Mac has been writing to.
        for store in reachableStores().reversed() {
            for key in storedKeys(in: store.root) {
                if let found = backup(forKey: key, in: store) { out[key] = found }
            }
        }
        return out
    }

    /// Drop the backup for `key` (e.g. the user dismissed it).
    ///
    /// Removes it from every store that can be read, not just the one being
    /// written to. Dropping only one copy would leave the others to reappear at
    /// the next refresh, which reads as the deletion having silently failed.
    ///
    /// This is the one deletion that crosses onto a disk this Mac does not write
    /// to, and it is safe for the reason an automatic prune is not: someone
    /// pressed a button naming this backup. See ``reachableDestinationRoot``.
    public static func remove(forKey key: String) {
        for store in reachableStores() {
            removeClearingImmutableFlags(
                at: store.root.appendingPathComponent(key, isDirectory: true))
        }
        discardPending(forKey: key)
        // The recorded facts describe bytes that are now gone, and they are held
        // outside the store, so nothing above would ever reach them.
        BackupFactsLibrary.drop(forKey: key)
    }

    /// One stored backup, described for a UI that has to let someone choose which
    /// ones to delete: what app it belongs to, when it was taken, how much disk it
    /// is holding, and whether it can still do its job.
    public struct Listing: Sendable, Identifiable, Equatable {
        public let key: String
        public var id: String { store.root.appendingPathComponent(key).path }
        public let name: String
        /// What the backup would restore — the version that was replaced.
        public let version: String?
        /// What is installed at that path right now, so the row can show the update
        /// this backup undoes (`2.0.11 → 2.0.14`). Nil when the app is gone, or when
        /// its plist can't be read. Deciding whether a rollback point still matters
        /// is mostly a question of how far behind it now is.
        public let currentVersion: String?
        public let savedAt: Date?
        public let sizeBytes: Int64
        /// The backed-up bundle itself, for an icon. Present even when the original
        /// app is long gone, which is exactly when a name alone identifies least.
        public let bundlePath: URL?
        /// False when the original app is gone — nothing left to restore onto.
        public let appStillInstalled: Bool
        /// Pending copies and backups without a readable sidecar cannot be
        /// restored. Cleanup lists them because they still occupy space.
        public let isRestorable: Bool
        /// Which store this row came out of, so a sheet about reclaiming space
        /// can say *whose* space — this Mac's, or a named disk's.
        public let store: Store
        public var location: Backup.Location { store.location }
        /// The user's backup, or an install rollback point — see ``Purpose``.
        public let purpose: Purpose
        public fileprivate(set) var isPending = false
        fileprivate var directoryIdentity: String?

        public init(
            key: String, name: String, version: String?, currentVersion: String?,
            savedAt: Date?, sizeBytes: Int64, bundlePath: URL?, appStillInstalled: Bool,
            isRestorable: Bool, store: Store, purpose: Purpose = .userBackup
        ) {
            self.key = key
            self.name = name
            self.version = version
            self.currentVersion = currentVersion
            self.savedAt = savedAt
            self.sizeBytes = sizeBytes
            self.bundlePath = bundlePath
            self.appStillInstalled = appStillInstalled
            self.isRestorable = isRestorable
            self.store = store
            self.purpose = purpose
        }
    }

    /// Product version of the app currently at `path`, when readable.
    private static func installedShortVersion(atPath path: String) -> String? {
        let bundle = URL(fileURLWithPath: path)
        let plist = BundleLayout.infoPlistURL(for: bundle)
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return FeishuBuild.version(in: bundle, bundleID: info["CFBundleIdentifier"] as? String)
            ?? AppScanner.clashMiReleaseVersion(in: bundle, info: info)
            ?? info["CFBundleShortVersionString"] as? String
    }

    /// Every stored backup with its size, newest first. Walks each directory to
    /// measure it, so call it off the main thread.
    ///
    /// Both stores are listed, and a key present in both appears **twice** — one
    /// row per copy. That is deliberate for a sheet whose job is reclaiming
    /// space: a backup mid-transfer really is occupying both disks, and merging
    /// the rows would hide half of what deleting it would free.
    public static func listing() -> [Listing] {
        listing(includingPending: false)
    }

    public static func cleanupListing() -> [Listing] {
        listing(includingPending: true)
    }

    public static func pendingListing() -> [Listing] {
        listing(in: pendingStore)
    }

    private static func listing(includingPending: Bool) -> [Listing] {
        var out: [Listing] = []
        for store in reachableStores() { out += listing(in: store) }
        if includingPending { out += pendingListing() + rollbackPointListing() }
        // Undated (sidecar-less) entries sort last: they are the ones to clear out,
        // not the ones to reason about.
        return out.sorted { ($0.savedAt ?? .distantPast) > ($1.savedAt ?? .distantPast) }
    }

    private static func listing(in store: Store) -> [Listing] {
        let fm = FileManager.default
        let (root, location) = (store.root, store.location)
        let isPending = root == pendingBackupsRoot
        let isRollbackPoint = root == rollbackPointsRoot
        let keys = storedKeys(in: root)
        let dirs = keys.map { root.appendingPathComponent($0, isDirectory: true) }
        // Every size in one pass, so a store whose backups have not changed since
        // the last look is read rather than walked — the difference between the
        // sheet opening at once and it opening after every file of every backup
        // has been visited. See ``BackupSizeIndex``.
        let sizes = BackupSizeIndex.shared.sizes(of: dirs, measuring: directorySize)
        var out: [Listing] = []
        for (index, key) in keys.enumerated() {
            let dir = dirs[index]
            let identity = BackupSizeIndex.identity(of: dir)
            let meta = readMeta(in: dir)
            // The payload is a directory in the outbox and a single file on the
            // destination, so what stands in for "the bundle" differs; on the
            // destination there is no `.app` to take an icon from.
            let payload: URL? = location == .outbox
                ? (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
                    .first { $0.pathExtension == "app" }
                : meta?.archiveName.map { dir.appendingPathComponent($0) }
            var row = Listing(
                key: key,
                name: meta?.bundleName ?? payload?.lastPathComponent ?? key,
                version: meta?.version,
                currentVersion: meta.flatMap { installedShortVersion(atPath: $0.originalPath) },
                savedAt: meta?.savedAt,
                sizeBytes: sizes[index],
                bundlePath: payload,
                appStillInstalled: meta.map { fm.fileExists(atPath: $0.originalPath) } ?? false,
                isRestorable: !isPending && meta.flatMap { backupPayload($0, in: dir, location: location) } != nil,
                store: store,
                purpose: isRollbackPoint ? .installRollbackPoint : meta?.purpose ?? .userBackup)
            row.directoryIdentity = identity
            row.isPending = isPending
            out.append(row)
        }
        return out
    }

    /// Remove only the generation selected in Cleanup. A promotion or transfer
    /// may replace a row between opening the sheet and pressing Delete.
    public static func removeCleanupCopy(
        _ row: Listing, lock: ProcessInstallLock = .shared
    ) async -> Bool {
        guard row.purpose == .userBackup, let identity = row.directoryIdentity else { return false }
        do { try await lock.claim() } catch { return false }
        defer { await lock.release() }
        let claims = InstallRollbackPointClaims.pendingBackups
        guard await claims.beginSweeping(row.key) else { return false }
        defer { await claims.endSweeping(row.key) }
        guard !InstallJournal.journaledBackupKeys().contains(row.key) else { return false }

        if row.isPending {
            guard row.store.root == pendingBackupsRoot else { return false }
        } else {
            guard reachableStores().contains(where: {
                $0.root == row.store.root && $0.identity == row.store.identity
            }) else { return false }
        }
        let dir = row.store.root.appendingPathComponent(row.key, isDirectory: true)
        let transferLockPath = outboxRoot.appendingPathComponent(".transfer.lock")
        let removed = await offCooperativePool(qos: .utility) {
            let transferLock: InstallLock?
            if row.isPending {
                transferLock = nil
            } else {
                guard let claim = try? InstallLock.acquire(at: transferLockPath) else { return false }
                transferLock = claim
            }
            defer { transferLock?.release() }
            guard BackupSizeIndex.identity(of: dir) == identity else { return false }
            return removeClearingImmutableFlags(at: dir)
        }
        if removed, !row.isPending, backup(forKey: row.key) == nil {
            BackupFactsLibrary.drop(forKey: row.key)
        }
        return removed
    }

    // MARK: - Cleanup

    /// Removes backups whose original app no longer exists at the recorded path —
    /// uninstalled, moved, or replaced under a fresh path-scoped key. Retention
    /// per key is already 1 (`save` supersedes the prior backup atomically), so
    /// the only unbounded growth left is these orphans: nothing ever revisits a
    /// key once its app is gone, and a large app bundle backup left behind is
    /// pure disk waste with no path left to restore onto. Returns the bytes freed.
    /// Prunes both stores, and simply skips the destination when the disk is not
    /// connected — a detached disk is not an orphan, and deleting on the strength
    /// of "I could not see it" is how a backup disk gets emptied by being left at
    /// the office.
    ///
    /// Note that "nothing to prune" and "could not look at the destination" both
    /// return zero. Nothing distinguishes them today because nothing asks; the
    /// caller discards this value entirely. Give this a richer return type when
    /// a surface exists that would say something different about the two.
    ///
    /// Deliberately **not** extended to the other readable disks. "Orphan" here
    /// means "no app at the recorded path *on this Mac*", which is a sound reading
    /// only for a store this Mac owns and has been writing to. A disk that is
    /// merely plugged in may carry another Mac's backups, and every one of them
    /// would qualify — the prune would be correct about each and would empty the
    /// disk. See ``reachableDestinationRoot``.
    ///
    /// Never the backup of an app with an install journal file: an install
    /// cut off after its third party removed the app leaves exactly "nothing
    /// at the recorded path", and with backups on this backup is that app's
    /// only way back (`InstallJournal.journaledBackupKeys`).
    @discardableResult
    public static func pruneOrphans() -> Int64 {
        let held = InstallJournal.journaledBackupKeys()
        var freed = pruneOrphans(in: outboxRoot, sparing: held)
        // An install's copy of an app removed since: the sweep keeps it (an
        // app that is not there may be on a volume that is not mounted), and
        // nothing lists it, so this is the one place it goes — under the
        // same setting and the same journal guard as the backups themselves.
        freed += pruneOrphans(in: pendingBackupsRoot, sparing: held)
        if let destination = reachableDestinationRoot {
            freed += pruneOrphans(in: destination, sparing: held)
        }
        return freed
    }

    private static func pruneOrphans(in root: URL, sparing held: Set<String>) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for key in storedKeys(in: root) where !held.contains(key) {
            let dir = root.appendingPathComponent(key, isDirectory: true)
            guard let meta = readMeta(in: dir) else { continue }
            guard !fm.fileExists(atPath: meta.originalPath) else { continue }
            // Measured before the removal (there is nothing left to walk after
            // it) but only counted once the removal actually happened: this
            // number is shown to the user as space reclaimed, and a prune that
            // could not delete reclaimed nothing.
            let size = directorySize(dir)
            if removeClearingImmutableFlags(at: dir) {
                freed += size
                BackupFactsLibrary.drop(forKey: key)
            }
        }
        return freed
    }

    /// Total on-disk size of every stored backup, for display in Settings.
    ///
    /// Both stores together. Settings shows them apart — the point of moving the
    /// store is to watch one number shrink — but the sum is what the existing
    /// callers ask for, so ``storeSizes()`` answers the split question.
    public static func totalSize() -> Int64 {
        let sizes = storeSizes()
        return sizes.outbox + sizes.destination
    }

    /// On-disk size of this Mac's store and of the **active** disk. `destination`
    /// is zero when that disk is not connected, which is indistinguishable from
    /// "empty" and should be presented alongside ``availability()`` rather than on
    /// its own. Use ``sizesByStore()`` where several disks may be readable.
    public static func storeSizes() -> (outbox: Int64, destination: Int64) {
        (storeSize(of: outboxRoot),
         reachableDestinationRoot.map(storeSize(of:)) ?? 0)
    }

    /// What each readable store is holding, in the order ``reachableStores()``
    /// lists them. Walks every backup in every store, so call it off the main
    /// thread.
    public static func sizesByStore() -> [(store: Store, bytes: Int64)] {
        reachableStores().map { ($0, storeSize(of: $0.root)) }
    }

    public static func storeSize(of root: URL) -> Int64 {
        guard var dirs = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return 0 }
        // This Mac's figure includes the install rollback points: they are this
        // Mac's disk too, inside the outbox, and the hidden directory that keeps
        // normal backup scans off them would otherwise keep them out of the total.
        if root.standardizedFileURL == outboxRoot.standardizedFileURL {
            dirs += (try? FileManager.default.contentsOfDirectory(
                at: rollbackPointsRoot, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
            // Cleanup also lists the pending copies on this Mac.
            dirs += (try? FileManager.default.contentsOfDirectory(
                at: pendingBackupsRoot, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])) ?? []
        }
        // Through the same index the listing reads, which is what makes the two
        // agree and what lets the settings page's own measurement pay for the
        // sheet's: by the time "Clean Up…" is pressed, this has already been asked.
        return BackupSizeIndex.shared.sizes(of: dirs, measuring: directorySize).reduce(0, +)
    }

    /// Logical size of everything under `url`. See `directorySize`.
    static func logicalSize(of url: URL) -> Int64 { directorySize(url) }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey],
            options: [], errorHandler: nil)
        else { return 0 }
        // Logical size, including the input-method user-data snapshot
        // (`InputMethodDataBackup`) that now sits beside the bundle in a key
        // directory. That snapshot is an APFS clone, so on the day it is taken it
        // shares nearly all its blocks with the live data and this number
        // overstates what was spent — DoubaoIme's reads 639.3 MB against 578 MB of
        // shared extents. It is still the right number to show: the clone's blocks
        // become the backup's own as the live copy diverges, so this is what the
        // rollback point grows to cost, and a display saying "occupies nothing"
        // would be wrong for every day after the first.
        //
        // `totalFileAllocatedSizeKey` is not the fix it looks like — measured, it
        // reports a 40 MB clone as 40 MB allocated, identically to its source. It
        // does not see through sharing, so switching to it changes nothing except
        // to add a claim that is not true.
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    // MARK: - Errors

    public enum BackupError: LocalizedError {
        case copyFailed(String)
        case noBackup(String)
        case backupChanged(String)
        case backupCorrupted(String)
        case payloadUnreadable(String)
        case destinationUnavailable(String)
        case destinationIsADifferentDisk(String)
        case destinationNotWritable(String)
        case identityMismatch(backup: String, installed: String)
        /// The installed copy is signed with a certificate and the backup is
        /// not signed by the same developer.
        case signerMismatch(String)
        /// This Mac is too low on space to hold a copy: either before the copy
        /// (`needed` is what it would have taken) or because it fell under the
        /// floor mid-copy with no older backup left to delete.
        case insufficientSpace(needed: Int64, free: Int64)

        public var errorDescription: String? {
            switch self {
            case .insufficientSpace(let needed, let free):
                let format = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                return "This Mac has \(format(free)) free and a backup needs \(format(needed)), "
                    + "so no rollback point was stored."
            case .identityMismatch(let backup, let installed):
                return "The backup is “\(backup)” and the installed app is “\(installed)”, "
                    + "so it was not restored over it."
            case .signerMismatch(let name):
                return "The backup of “\(name)” is not signed by the same developer as the installed app, "
                    + "so it was not restored over it."
            case .destinationUnavailable(let name):
                return "The backup disk “\(name)” isn’t connected."
            case .destinationIsADifferentDisk(let path):
                return "A different disk is mounted at “\(path)”, so it was left alone."
            case .destinationNotWritable(let path):
                return "“\(path)” can’t be written to."
            case .copyFailed(let path):
                return "Could not copy the app bundle at “\(path)”."
            case .noBackup(let key):
                return "There is no backup to roll back to for “\(key)”."
            case .backupChanged(let name):
                return "The backup for “\(name)” changed after it was selected."
            case .payloadUnreadable(let path):
                return "“\(path)” is part of the app's signed payload and is not readable "
                    + "by you, so no rollback point could be stored."
            case .backupCorrupted(let name):
                return "The backup for “\(name)” no longer matches what was stored and was not restored."
            }
        }
    }

    /// Remove something inside our own store, including when a file in it is
    /// flagged immutable.
    ///
    /// `ditto` faithfully copies BSD file flags, which is what we want of a
    /// backup — and it means a `uchg` file inside an app bundle comes along into
    /// the store. `removeItem` then fails with EPERM on that one file and, with
    /// `try?`, fails silently: the backup stays, the sweeper appears to run, the
    /// space is never reclaimed, and Clean Up reports success while deleting
    /// nothing. Found on a real machine, where ToDesk's `advInfo.json` had been
    /// locked by hand and every ToDesk backup had become undeletable.
    ///
    /// Clearing the flag is safe **here specifically** because the target is
    /// always a copy this store made, never the user's own file — and only the
    /// user-settable flags are touched, since the system ones need root and
    /// their presence is a genuine reason to stop. A restore is unaffected: it
    /// unpacks its own copy, flags and all.
    @discardableResult
    private static func forceRemove(_ url: URL) -> Bool {
        let fm = FileManager.default
        do { try fm.removeItem(at: url); return true } catch {}
        guard fm.fileExists(atPath: url.path) else { return true }

        clearUserFlags(at: url)
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            Log.install.error(
                "backup: could not remove \(url.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Clear `uchg`/`uappnd` from `url` and everything under it.
    ///
    /// `lstat`/`lchflags` rather than the follow-the-link pair: a symlink inside
    /// a bundle must have its own flags cleared, and following one would let a
    /// link reach outside the store.
    private static func clearUserFlags(at url: URL) {
        let clearable = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)
        func clear(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_flags & clearable != 0 else { return }
            _ = lchflags(path, info.st_flags & ~clearable)
        }
        clear(url.path)
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil, options: [], errorHandler: nil)
        else { return }
        for case let child as URL in walker { clear(child.path) }
    }

    /// What `ditto` did, rather than just whether it worked.
    ///
    /// The stderr used to go to `nullDevice`, so a failed backup could only ever
    /// be reported as "failed" — while ditto had, at that moment, named the exact
    /// file it could not copy. Keeping it is the difference between a report you
    /// can act on and one that needs the failure reproduced first.
    struct DittoOutcome: Sendable {
        let ok: Bool
        let status: Int32
        /// The tail of stderr. ditto emits one line per skipped file, and a big
        /// bundle can produce hundreds; the last few are what identify the fault.
        let stderrTail: String
    }

    /// Clear the user-immutable (`uchg`) flag under a copy we own.
    ///
    /// `ditto` preserves file flags, and an app is free to set `uchg` on files it
    /// wants to protect — ToDesk does, on `Contents/advInfo.json`. An immutable
    /// file cannot be deleted by anyone but root, its own owner included, so the
    /// flag rides into the backup store and makes our copy permanently
    /// undeletable: the staging directory cannot be cleared, and retention cannot
    /// replace the copy it is meant to supersede. The vendor's reason for the flag
    /// applies to the app they installed, not to a rollback copy in our own
    /// Application Support, so we drop it.
    ///
    /// Only `uchg`. `schg` is the system-immutable flag and needs root to clear;
    /// nothing we store should carry one, and if something does, failing loudly
    /// later is better than pretending we can handle it here.
    ///
    /// Not killed on cancellation: it runs on a copy that is about to be stored,
    /// replaced or deleted, and every one of those needs it to have finished.
    @discardableResult
    private static func clearUserImmutableFlags(under url: URL) async -> Bool {
        guard let outcome = try? await ChildProcess.run(
            "/usr/bin/chflags", ["-R", "nouchg", url.path],
            standardOutput: .discard, standardError: .discard, onCancel: .runToCompletion)
        else { return false }
        return outcome.succeeded
    }

    /// Delete something we own, clearing `uchg` off it and retrying if the first
    /// attempt is refused.
    ///
    /// `save` strips the flag from every copy it stores, so nothing written since
    /// carries one — but a backup taken before that did, and it is still sitting
    /// in the store. Those are the copies the removal paths meet: a plain
    /// `removeItem` fails EPERM on the one locked file, and spelled `try?` it
    /// fails silently, which is worse than loudly. The removal is a partial one —
    /// it unlinks what it can before the refusal — so it can take `backup.json`
    /// with it and leave a bundle behind that `pruneOrphans` then skips for want
    /// of a sidecar, while `totalSize` goes on counting it.
    ///
    /// Clearing is safe here because the target is always a copy this store made,
    /// never the user's own file, and only the user-settable flags go: `schg`
    /// needs root, and something wearing one is a genuine reason to stop rather
    /// than something to work around. A restore is unaffected either way — it
    /// copies its own bundle out with `ditto`, flags and all.
    ///
    /// In-process rather than the `chflags` of `clearUserImmutableFlags`, which
    /// needs an async context: every caller here is already on a Dispatch thread
    /// doing the deletion, and `lchflags` never follows a symlink, so a link
    /// inside a bundle has its own flag cleared instead of reaching outside the
    /// store.
    @discardableResult
    private static func removeClearingImmutableFlags(at url: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            // `lstat`, not `fileExists`: it answers for the link itself, and
            // "already gone" is the one failure that is not one.
            var probe = stat()
            guard lstat(url.path, &probe) == 0 else { return true }
        }
        clearUserImmutableFlags(inProcessUnder: url)
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            Log.install.error(
                "backup: \(url.lastPathComponent, privacy: .public) would not delete even after clearing its immutable flags — \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// `removeClearingImmutableFlags` off the cooperative pool, for the callers
    /// in an async context that can be deleting a whole bundle copy.
    ///
    /// Resolve `url` before calling, as `removeItemOffCooperativePool` says: a
    /// Dispatch thread has no task-locals, so a path built from `root` inside the
    /// hop would ignore a test's override.
    private static func removeClearingImmutableFlagsOffPool(at url: URL) async {
        await offCooperativePool(qos: .userInitiated) {
            _ = removeClearingImmutableFlags(at: url)
        }
    }

    /// Clear `uchg`/`uappnd` from `url` and everything under it, without a child
    /// process. See `removeClearingImmutableFlags` for why the flags go at all.
    private static func clearUserImmutableFlags(inProcessUnder url: URL) {
        let clearable = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)
        func clear(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_flags & clearable != 0 else { return }
            _ = lchflags(path, info.st_flags & ~clearable)
        }
        clear(url.path)
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil, options: [], errorHandler: nil)
        else { return }
        for case let child as URL in walker { clear(child.path) }
    }

    /// The prefix every staging directory for `key` shares — the bundle copy's own
    /// and `InputMethodDataBackup`'s user-data snapshot alike.
    ///
    /// One function rather than the literal spelled out at each site, because
    /// `sweepStagingLeftovers` selects on exactly this and nothing else ever will:
    /// a stager that invents its own name is stranded PERMANENTLY when its cleanup
    /// does not run, and invisibly, since every scan of the store's root passes
    /// `.skipsHiddenFiles` — so retention never prunes it and `backupSize` never
    /// counts it. `InputMethodDataBackup` shipped that way briefly and its snapshot
    /// is a copy of the user's entire input-method data directory.
    static func stagingPrefix(key: String) -> String { ".staging-\(key)" }

    /// Best-effort removal of staging dirs left by earlier attempts for this app.
    /// Best-effort is the point: one that will not go is reported and stepped
    /// around, never allowed to fail the backup that follows. Hidden names, so
    /// `allBackups`' directory scan skips them either way.
    ///
    /// Internal rather than private so `InputMethodDataBackupTests` can pin that
    /// the user-data snapshot's own name is one this reclaims.
    static func sweepStagingLeftovers(in root: URL, key: String) async {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in entries where name.hasPrefix(stagingPrefix(key: key)) {
            let leftover = root.appendingPathComponent(name)
            // Anything we copied may carry a `uchg` the source set; clear it before
            // trying, or a leftover written before this existed can never be swept.
            await clearUserImmutableFlags(under: leftover)
            // A leftover is a partial bundle copy or a user-data snapshot, so
            // deleting it is real disk work: off the cooperative pool.
            let failure: String? = await offCooperativePool(qos: .userInitiated) {
                do {
                    try FileManager.default.removeItem(at: leftover)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            if let failure {
                Log.install.error(
                    "backup: leftover staging dir \(name, privacy: .public) would not clear — \(failure, privacy: .public); this backup uses a fresh one, but that directory is stranded until it is removed by hand")
            }
        }
    }

    /// `ditto src dst`, with stderr's last few lines kept for the log.
    ///
    /// stderr used to go to a temporary file because nothing drained a `Pipe`
    /// while `ditto` ran, and a bundle noisy enough to fill the buffer would have
    /// blocked it forever. `ChildProcess` drains both pipes as the child writes, so
    /// it is captured directly now. Runs to completion on cancellation by
    /// default: a half copy is what `restore` exists to avoid. `save` passes
    /// `.terminateChild` (`runDittoWatchingSpace`) because its half copy is only
    /// ever staging, which it deletes.
    private static func runDitto(
        from src: URL, to dst: URL,
        onCancel: ChildProcess.Cancellation = .runToCompletion
    ) async -> DittoOutcome {
        try? FileManager.default.removeItem(at: dst)
        let outcome: ChildProcess.Outcome
        do {
            outcome = try await ChildProcess.run(
                "/usr/bin/ditto", [src.path, dst.path],
                standardOutput: .discard, onCancel: onCancel)
        } catch {
            return DittoOutcome(ok: false, status: -1, stderrTail: "could not start ditto: \(error)")
        }
        let text = String(data: outcome.standardError, encoding: .utf8) ?? ""
        let lines = text.split(separator: "\n")
        let tail = lines.suffix(4).joined(separator: " | ")
        return DittoOutcome(
            ok: outcome.terminationStatus == 0, status: outcome.terminationStatus,
            stderrTail: lines.count > 4 ? "(\(lines.count) lines) … \(tail)" : tail)
    }
}

// MARK: - Free space on this Mac

extension BackupStore {

    /// Free space below which a backup is not worth taking. Every backup is
    /// written to the outbox first, which is always on the boot volume, so this
    /// is a floor for this Mac's startup disk: a rollback point that fills it is
    /// not a safety net, it is the outage.
    public static let freeSpaceFloorBytes: Int64 = 10 << 30

    /// Test seam: the free bytes the guard believes the outbox's volume has.
    /// Bound like ``rootOverride``; production never binds it.
    @TaskLocal static var freeBytesOverride: (@Sendable () -> Int64?)?

    /// Test seam: runs in ``reclaimFreeSpace(sparing:target:)`` after a key is
    /// withheld from the transfer queue and before it is deleted — where a copy
    /// to the disk that was under way has just finished. Production never binds it.
    @TaskLocal static var reclaimAfterWithholdOverride: (@Sendable (String) -> Void)?

    /// Test seam: how often the copy is watched. Production reads half a second.
    @TaskLocal static var spaceWatchIntervalOverride: Duration?

    /// Free bytes on the volume the outbox sits on, or nil when it will not say
    /// — in which case nothing here refuses or deletes anything.
    ///
    /// This is the figure Finder shows — it counts purgeable space macOS would
    /// clear for us — and it is not cheap: 19.4 ms a read when measured on the
    /// dev Mac (2026-10-09), because it asks another process, against 0.002 ms
    /// for `statfs`. Fine once per backup; not every half second. See
    /// ``outboxRawFreeBytes()``.
    static func outboxFreeBytes() -> Int64? {
        if let freeBytesOverride { return freeBytesOverride() }
        return BackupDestinationProbe.freeBytes(at: outboxVolumeProbe)
    }

    /// The raw free figure: blocks free right now, purgeable space not
    /// counted. The copy watcher polls this one and pays for the purgeable-aware
    /// figure only once this one is under the floor — so on a disk with room to
    /// spare, watching costs one `statfs` per half second.
    ///
    /// Trusting it above the floor does not depend on how it compares with
    /// ``outboxFreeBytes()`` (Apple documents no ordering; measured on the dev
    /// Mac it read lower, 107.6 GB against 115.0 GB): these are blocks the
    /// copy can write into without anything being purged first.
    static func outboxRawFreeBytes() -> Int64? {
        if let freeBytesOverride { return freeBytesOverride() }
        // `statfs` rather than `volumeAvailableCapacityKey`: a fresh syscall
        // every time, where `URL.resourceValues` caches on the URL value and a
        // reused URL would keep answering with the first reading.
        var info = statfs()
        guard statfs(outboxVolumeProbe.path, &info) == 0 else { return nil }
        return Int64(info.f_bavail) * Int64(info.f_bsize)
    }

    /// The outbox may not exist yet; its nearest existing parent is on the
    /// same volume.
    private static var outboxVolumeProbe: URL {
        var probe = outboxRoot
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        return probe
    }

    /// Whether a copy of `estimate` bytes would leave the floor intact. Asked
    /// before the copy starts: when it would not, the backup is skipped rather
    /// than started, and nothing is deleted to make room for it.
    static func spaceShortfall(forCopyOf estimate: Int64) -> (needed: Int64, free: Int64)? {
        guard let free = outboxFreeBytes() else { return nil }
        let needed = estimate + freeSpaceFloorBytes
        return free < needed ? (needed, free) : nil
    }

    /// The extreme case: the disk fell under the floor while a copy was running
    /// — usually because something else on the Mac is writing too. Best effort
    /// at getting back above it: delete this Mac's oldest backups, one at a
    /// time, re-reading free space after each, sparing `key` (the app being
    /// backed up, whose previous rollback point is still the only one it has
    /// until this copy lands).
    ///
    /// Only the outbox is touched. It is the only store on this volume, so it is
    /// the only one whose deletions give space back here.
    ///
    /// Returns true when free space is at or above `target` again, false when
    /// there was nothing left to delete — the caller then gives up its copy.
    /// `target` is the floor unless an install is making room to apply; see
    /// ``DiskSpaceGuard/ensureRoom(for:sparing:)``.
    ///
    /// `mayDelete` false asks only the question — is free space at `target` —
    /// and deletes nothing: the answer for a copy that is not worth anyone's
    /// backup (an install rollback point).
    ///
    /// Never the backup of an app with an install journal file, for the
    /// reason `pruneOrphans` spares it: it may be the only way back for an app
    /// an install left missing or broken.
    static func reclaimFreeSpace(
        sparing key: String, target: Int64 = freeSpaceFloorBytes, mayDelete: Bool = true
    ) async -> Bool {
        if let raw = outboxRawFreeBytes(), raw >= target { return true }
        guard var free = outboxFreeBytes() else { return true }
        if free >= target { return true }
        guard mayDelete else { return false }
        let root = outboxRoot
        let isExternal = destination.kind == .external
        let held = InstallJournal.journaledBackupKeys()
        let oldestFirst: [(key: String, meta: Meta)] = storedKeys(in: root)
            .filter { $0 != key && !held.contains($0) }
            .compactMap { candidate in
                readMeta(in: root.appendingPathComponent(candidate, isDirectory: true))
                    .map { (candidate, $0) }
            }
            .sorted { $0.meta.savedAt < $1.meta.savedAt }
        for (victim, listed) in oldestFirst {
            let dir = root.appendingPathComponent(victim, isDirectory: true)
            // Out of the transfer queue first, as Clean Up's delete does: a
            // copy of this backup to the disk that is under way would otherwise
            // end `.failed`, naming a backup that no longer exists.
            await BackupTransferQueue.shared.withhold([victim])
            reclaimAfterWithholdOverride?(victim)
            // Read again after the wait: a copy that was under way has since
            // moved this backup to the disk and taken it off this Mac, which
            // freed the space without losing it — and the facts it recorded
            // describe the copy on the disk, so they must stay.
            guard let meta = readMeta(in: dir) else {
                await BackupTransferQueue.shared.release([victim])
                Log.install.notice(
                    "backup: \(listed.bundleName, privacy: .public) moved to the backup disk while space was being freed — kept")
                guard let now = outboxFreeBytes() else { return true }
                free = now
                if free >= target { return true }
                continue
            }
            let removed = await offCooperativePool(qos: .userInitiated) {
                removeClearingImmutableFlags(at: dir)
            }
            await BackupTransferQueue.shared.release([victim])
            guard removed else { continue }
            // With a backup disk configured, a copy that is no longer owed has
            // already reached it, and the facts still describe that one.
            if !isExternal || meta.pendingTransfer == true {
                BackupFactsLibrary.drop(forKey: victim)
            }
            Log.install.error(
                "backup: this Mac is short of free space (\(free, privacy: .public) bytes, wanted \(target, privacy: .public)) — deleted the backup of \(meta.bundleName, privacy: .public) (\(meta.version ?? "?", privacy: .public)) to make room")
            guard let now = outboxFreeBytes() else { return true }
            free = now
            if free >= target { return true }
        }
        return false
    }

    /// `runDitto`, watched: while the copy runs, free space is re-read every
    /// half second, and a fall under the floor is answered by
    /// ``reclaimFreeSpace(sparing:)``. When that runs out of backups to delete
    /// the copy is stopped, and `outOfSpace` says why it failed.
    ///
    /// The caller's cancellation stops the copy too: the backup comes before
    /// an install's commit point, so a cancelled install must not sit through
    /// a copy of the whole bundle first. What it leaves is staging only, which
    /// the caller removes (`write`). Two unstructured tasks rather than a task
    /// group — see the Swift 6.4 release-build miscompile around `for await`
    /// over a group.
    static func runDittoWatchingSpace(
        from src: URL, to dst: URL, key: String, mayDeleteBackups: Bool = true
    ) async -> (outcome: DittoOutcome, outOfSpace: Bool) {
        let copy = Task { await runDitto(from: src, to: dst, onCancel: .terminateChild) }
        let interval = spaceWatchIntervalOverride ?? .milliseconds(500)
        let watcher = Task<Bool, Never> {
            while !Task.isCancelled {
                // cancel-ok: the loop checks Task.isCancelled every pass (its while condition)
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return false }
                if await !reclaimFreeSpace(sparing: key, mayDelete: mayDeleteBackups) {
                    copy.cancel()
                    return true
                }
            }
            return false
        }
        // An unstructured task is no one's child, so the caller's cancel is
        // forwarded by hand; `.terminateChild` then ends the `ditto`.
        let outcome = await withTaskCancellationHandler {
            await copy.value
        } onCancel: {
            copy.cancel()
        }
        watcher.cancel()
        return (outcome, await watcher.value)
    }
}
