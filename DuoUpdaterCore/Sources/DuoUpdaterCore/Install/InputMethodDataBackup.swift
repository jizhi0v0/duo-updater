import Foundation

/// A snapshot of an input method's **user data** — the dictionary it learned, its
/// settings, its account state — taken beside the bundle rollback point that
/// `BackupStore` keeps, and restorable with it.
///
/// Why this exists at all, when `InPlaceSwap.rotateContents` provably touches
/// nothing outside `<App>.app/Contents`: the one-click for WeType shipped in
/// 0.3.25 and was withdrawn the same day because a user's input-method settings
/// were gone afterwards, and the evidence never convicted a specific step. What
/// *is* certain is where the loss would land — none of it lives in the bundle:
///
///     ~/Library/Application Support/WeType/userDict      the learned dictionary
///     ~/Library/Application Support/WeType/mmkv          settings and state
///     ~/Library/Preferences/com.tencent.inputmethod.wetype.plist
///
/// and that after a bundle swap the app itself gets to decide what to do with
/// them on next launch — a downgrade, a migration, a first-run path that thinks
/// it is a fresh install. That is the app's code running on the user's data, and
/// no gate of ours can stand in front of it. So this does the one thing that
/// survives being wrong about the cause: takes a copy first, and can put it back.
///
/// **It rides on the bundle rollback point, including when there isn't one.**
/// Taken from `InstallCoordinator.backUp`, so it happens exactly when a bundle
/// backup happens: it is skipped for an app whose bundle could not be copied, and
/// skipped entirely when the user has turned rollback points off. That is
/// deliberate — writing a copy of someone's data to disk after they asked for no
/// backups would be the wrong way to be careful — but it does mean "there is
/// always something to go back to" is true only while backups are on.
///
/// **The copy is close to free**, which is what makes "always, before every
/// input-method update" affordable: `ditto` clones on APFS, so the 578 MB
/// `DoubaoIme` support directory snapshots in 0.096 s (measured; `cp -Rc`, which
/// asks for `clonefile(2)` explicitly, takes the same 0.09 s — there was nothing
/// to win by reaching past `ditto`, which is also what every other copy in this
/// module's neighbourhood uses and the one that gets xattrs and ACLs right).
/// A consequence worth knowing before anyone reads a `du`: the snapshot *reports*
/// its full size while sharing nearly all of its blocks with the live data, and
/// only starts costing real space as the two diverge.
public enum InputMethodDataBackup {

    /// Test seam: when bound, discovery reads this instead of the real home.
    ///
    /// Task-local rather than a global, for the reason `BackupStore.rootOverride`
    /// spells out — Swift Testing runs suites in parallel, so a plain global would
    /// be visible to whatever else happened to be reading it.
    ///
    /// The trade that comes with it: task locals do not reach a `Task.detached`
    /// or a Dispatch thread. Carry it explicitly through the exchange and
    /// launch sweep so the final checks operate on the same home as staging.
    @TaskLocal public static var homeOverride: URL?

    private static var home: URL {
        homeOverride ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// Subdirectory of a `BackupStore` generation. Required snapshots travel
    /// with the staged bundle. Best-effort snapshots attach after publication.
    ///
    /// Living inside the key directory is what gives this retention, pruning and
    /// removal for free: it is the same generation as the bundle it was taken
    /// with, and it goes when that goes.
    static let directoryName = "UserData"

    /// The name of the directory this snapshot is built in before it is swapped
    /// into place. Derived from `BackupStore.stagingPrefix` rather than spelled
    /// out, because that prefix is what `BackupStore.sweepStagingLeftovers`
    /// reclaims — see the comment in `save`, and
    /// `aStrandedUserDataSnapshotIsReclaimedByTheNextBackup`, which pins the two
    /// against each other.
    static func stagingName(key: String) -> String {
        "\(BackupStore.stagingPrefix(key: key))-userdata-\(UUID().uuidString)"
    }

    /// One captured location: where it came from, and what it is called in the
    /// store. Stored names are flat and sanitized, so a snapshot directory is
    /// browsable and nothing can escape it via `..` or a nested path.
    public struct Location: Sendable, Equatable {
        public let original: URL
        public let storedName: String
    }

    /// Sidecar recording exactly what was captured, so a restore puts each item
    /// back where it came from rather than re-deriving paths from a heuristic
    /// that may have changed by then.
    private struct Manifest: Codable {
        struct Entry: Codable, Equatable {
            let originalPath: String
            let storedName: String
        }
        let savedAt: Date
        let entries: [Entry]
        let uncaptured: Int?
    }

    struct SnapshotResult: Sendable {
        let locations: [Location]
        let missing: Int
    }

    // MARK: - Discovery

    /// The user-data locations belonging to the input method whose bundle is
    /// named `bundleName` (the `.app` filename without its extension) with bundle
    /// id `bundleID`.
    ///
    /// A heuristic, and deliberately a *logged* one — `save` records every path it
    /// captured, so a location this misses is visible in the record instead of
    /// being discovered by its absence after a rollback. It is built from the two
    /// naming conventions both input methods on record actually follow:
    ///
    ///   * `Application Support` is keyed by the **bundle name**: `WeType`,
    ///     `DoubaoIme`. Not by bundle id, for either of them.
    ///   * preferences are keyed by bundle id *or* by a sibling id that merely
    ///     contains the bundle name. DoubaoIme has three
    ///     (`com.bytedance.inputmethod.doubaoime`, `.settings`, `.installer`) and
    ///     a bundle-id prefix finds them all; WeType's settings pane writes to
    ///     `com.tencent.WeTypeSettings`, which shares no prefix with
    ///     `com.tencent.inputmethod.wetype` and is only reachable by name.
    ///
    /// Both rules are needed — either alone misses real settings on one of the two
    /// apps. Sandbox containers are included for whatever comes next; neither of
    /// these two has one.
    ///
    /// Sogou's support directory is shared with unrelated tools. Neither
    /// its vendor name nor a substring of a preference domain proves ownership.
    public static func locations(bundleName: String, bundleID: String?) -> [Location] {
        discover(bundleName: bundleName, bundleID: bundleID, requireComplete: false) ?? []
    }

    // Baidu's dictionary is named differently from its app. Match both
    // locations literally, never a container or another Baidu product's plist.
    private static func baiduProfile(in home: URL) -> [URL] {
        let library = home.appendingPathComponent("Library")
        return [library.appendingPathComponent("Application Support/BaiduInput", isDirectory: true),
                library.appendingPathComponent("Preferences/\(com_baidu_inputmethod_BaiduIM.bundleID).plist")]
    }

    /// A failed lookup is not evidence that the location is absent. Only
    /// ENOENT proves absence. A preference already seen in the listing must
    /// still be captured, even if it disappears before the next lookup.
    private static func discover(bundleName: String, bundleID: String?, requireComplete: Bool) -> [Location]? {
        guard permitsOwner(name: bundleName, id: bundleID) else { return nil }
        let fm = FileManager.default
        let library = home.appendingPathComponent("Library", isDirectory: true)
        var found: [Location] = []

        func absent(_ url: URL) -> Bool {
            (try? PreparedRestore.Identity.read(url) == nil) == true
        }
        var complete = true
        func add(_ url: URL, listed: Bool = false) {
            guard fm.fileExists(atPath: url.path) else {
                if requireComplete && (listed || !absent(url)) { complete = false }
                return
            }
            let name = storedName(for: url)
            if requireComplete {
                // Two different preferences may sanitize to the same filename,
                // or alias one another under the restore target comparison.
                guard !found.contains(where: { $0.storedName.lowercased() == name.lowercased()
                    || $0.original.path.lowercased() == url.path.lowercased() }) else { complete = false; return }
            } else if found.contains(where: { $0.storedName == name }) { return }
            found.append(Location(original: url, storedName: name))
        }

        if bundleID == com_baidu_inputmethod_BaiduIM.bundleID {
            guard bundleName == InputMethodHandoff.Method.baidu.rawValue else { return nil }
            for url in baiduProfile(in: home) {
                let parent = url.deletingLastPathComponent()
                guard parent.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath()
                    .appendingPathComponent("Library/\(parent.lastPathComponent)").path else { return nil }
                if absent(url) { continue }
                guard type(url) == expectedType(url) else { return nil }
                add(url, listed: true)
            }
            return complete ? found : nil
        }
        let names = dataNames(for: bundleName)
        for name in names {
            add(library.appendingPathComponent("Application Support/\(name)", isDirectory: true))
        }
        if let bundleID {
            add(library.appendingPathComponent("Containers/\(bundleID)", isDirectory: true))
        }

        let prefs = library.appendingPathComponent("Preferences", isDirectory: true)
        let entries: [String]
        do {
            entries = try fm.contentsOfDirectory(atPath: prefs.path)
        } catch {
            if requireComplete && !absent(prefs) { return nil }
            entries = []
        }
        for entry in entries where entry.hasSuffix(".plist") {
            let stem = String(entry.dropLast(".plist".count))
            guard preferencesMatch(stem: stem, names: names, bundleID: bundleID) else { continue }
            add(prefs.appendingPathComponent(entry), listed: true)
        }
        return complete ? found : nil
    }

    private static func hasNoUserData(_ method: InputMethodHandoff.Method, bundleID: String) -> Bool {
        discover(bundleName: method.rawValue, bundleID: bundleID, requireComplete: method.requiresStoppedCopy)?.isEmpty == true
    }

    // A different input method can be renamed SogouInput.app. Its own
    // preference domain and container remain identifiable by bundle ID.
    private static func permitsOwner(name: String, id: String?) -> Bool {
        guard !com_sogou_inputmethod_sogou.matches(id) else { return false }
        guard isSharedName(name) else { return true }
        guard let id else { return false }
        return !id.isEmpty && id != "." && id != ".." && !id.contains("/") && !id.contains("\0")
    }

    private static func dataNames(for name: String) -> [String] {
        isSharedName(name) ? [] : [name]
    }

    private static func isSharedName(_ name: String) -> Bool {
        ["sogou", "sogouinput"].contains(name.lowercased())
    }

    private static func preferencesMatch(
        stem: String, names: [String], bundleID: String?, recoveringPublishedJournal: Bool = false
    ) -> Bool {
        let matchesID = bundleID.map { stem == $0 || stem.hasPrefix($0 + ".") } ?? false
        if matchesID { return true }
        // A published exchange may already hold displaced data under a
        // formerly eligible name. Only recovery can use that older rule.
        guard recoveringPublishedJournal || !stem.localizedCaseInsensitiveContains("Sogou") else { return false }
        return names.contains { stem.localizedCaseInsensitiveContains($0) }
    }

    /// A flat, filesystem-safe name for one captured location. Keeps the leaf
    /// readable and prefixes the library subdirectory it came from, so
    /// `Application Support/WeType` and a hypothetical `Containers/WeType` cannot
    /// collide in the same snapshot.
    private static func storedName(for url: URL) -> String {
        let parent = url.deletingLastPathComponent().lastPathComponent
        let raw = "\(parent)-\(url.lastPathComponent)"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return String(raw.unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        })
    }

    // MARK: - Save

    /// Snapshot the input method's user data into the backup directory for `key`.
    ///
    /// Best-effort by contract, like the bundle backup it sits beside: a failure
    /// here must never block an update the user asked for. It is reported rather
    /// than swallowed — the caller logs what was captured — because a snapshot
    /// nobody knows is missing is worse than no snapshot at all.
    ///
    /// Returns the locations actually stored.
    @discardableResult
    ///
    /// `root` is the store the bundle copy went to: the outbox, or the pending
    /// copies' root for an install's backup (`BackupStore.pendingBackupsRoot`).
    public static func save(
        bundleName: String, bundleID: String?, key: String, in root: URL = BackupStore.root
    ) async -> [Location] {
        await saveReporting(bundleName: bundleName, bundleID: bundleID, key: key, in: root).locations
    }

    static func saveReporting(
        bundleName: String, bundleID: String?, key: String, in root: URL
    ) async -> SnapshotResult {
        let fm = FileManager.default
        let dir = snapshotDirectory(forKey: key, in: root)
        let sources = locations(bundleName: bundleName, bundleID: bundleID)
        let none = SnapshotResult(locations: [], missing: sources.count)
        guard !sources.isEmpty else { return none }
        // Only ever written beside a bundle backup that already landed. Without
        // that directory there is no generation to attach this to, and a snapshot
        // in a directory `BackupStore` does not know about would never be pruned.
        guard fm.fileExists(atPath: root.appendingPathComponent(key).path) else {
            Log.install.error(
                "user data: no backup directory for \(key, privacy: .public) — nothing to attach a snapshot to")
            return none
        }

        // Built in a hidden sibling and swapped in, for the same reason
        // `BackupStore.save` does: a half-written snapshot must not replace a
        // complete one from the previous update.
        //
        // The name has to START `.staging-<key>`, and that is load-bearing rather
        // than cosmetic: `BackupStore.sweepStagingLeftovers` is what reclaims a
        // staging directory whose cleanup never ran, and it selects on exactly
        // that prefix. A name of our own (this read `.userdata-staging-<key>-…`
        // before) matches nothing it looks for, so a snapshot interrupted between
        // `createDirectory` and the swap below would be stranded PERMANENTLY —
        // and invisibly, because every scan of the store's root passes
        // `.skipsHiddenFiles`, so retention would never prune it and
        // `backupSize` would never count it. That is a copy of the user's whole
        // input-method data directory, one per interruption, that nothing on
        // screen could account for. Keep the prefix; put the distinguishing part
        // after the key.
        //
        // Safe against the sweep deleting one of ours mid-write: the sweep runs
        // at the top of `BackupStore.save`, and `InstallCoordinator.backUp` only
        // calls us once that has returned.
        let staging = root.appendingPathComponent(
            stagingName(key: key), isDirectory: true)
        try? fm.removeItem(at: staging)
        guard (try? fm.createDirectory(at: staging, withIntermediateDirectories: true)) != nil else {
            Log.install.error(
                "user data: could not create a staging directory for \(key, privacy: .public)")
            return none
        }
        // Whatever the snapshot did not swap into place is still in `staging` — up
        // to a copy of the whole data directory — so it is removed on Dispatch.
        defer { await removeItemOffCooperativePool(at: staging) }
        let stored = await snapshot(sources, key: key, stagingIn: staging, into: dir)
        return SnapshotResult(locations: stored, missing: sources.count - stored.count)
    }

    /// The parent generation is still hidden. A partial snapshot must never
    /// be eligible for promotion, even if the vendor updates the app later.
    static func stageCompleteSnapshot(bundleName: String, bundleID: String?, key: String, in generation: URL) async -> Bool {
        guard let bundleID, let method = InputMethodHandoff.Method(bundleID: bundleID),
              bundleName == method.rawValue,
              (try? PreparedRestore.checkParent(method, home: home)) != nil,
              let sources = discover(bundleName: bundleName, bundleID: bundleID, requireComplete: true)
        else { return false }
        guard !sources.isEmpty else { return true }
        let entries = sources.map { Manifest.Entry(originalPath: $0.original.path, storedName: $0.storedName) }
        // Never snapshot through a redirected parent or a linked leaf. The
        // published copy must also satisfy the same contract as a restore.
        func eligible(_ entry: Manifest.Entry, in directory: URL? = nil) -> Bool {
            guard let target = restoreTarget(entry, method: method, bundleID: bundleID) else { return false }
            let expected = expectedType(target)
            guard type(target) == expected else { return false }
            guard let directory else { return true }
            return type(directory.appendingPathComponent(entry.storedName)) == expected
        }
        guard entries.allSatisfy({ eligible($0) }) else { return false }
        let staging = generation.appendingPathComponent(directoryName, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)) != nil
        else { return false }
        let stored = await writeSnapshot(sources, key: key, stagingIn: staging)
        guard stored.count == sources.count, completeEntries(in: staging) == entries else { return false }
        return entries.allSatisfy { eligible($0, in: staging) }
    }

    private static func writeSnapshot(
        _ sources: [Location], key: String, stagingIn staging: URL
    ) async -> [Location] {
        var stored: [Location] = []
        for source in sources {
            let dest = staging.appendingPathComponent(source.storedName)
            guard await copyTree(from: source.original, to: dest) else {
                Log.install.error(
                    "user data: could not copy \(source.original.lastPathComponent, privacy: .public) — this snapshot will not include it")
                await removeItemOffCooperativePool(at: dest)
                continue
            }
            stored.append(source)
        }
        guard !stored.isEmpty else { return [] }

        let manifest = Manifest(
            savedAt: Date(),
            entries: stored.map {
                Manifest.Entry(originalPath: $0.original.path, storedName: $0.storedName)
            }, uncaptured: sources.count == stored.count ? nil : sources.count - stored.count)
        guard let data = try? JSONEncoder().encode(manifest),
              (try? data.write(to: staging.appendingPathComponent("userdata.json"), options: .atomic)) != nil
        else {
            Log.install.error(
                "user data: snapshot for \(key, privacy: .public) is complete but its manifest would not write — discarding it, since restore reads the manifest")
            return []
        }

        return stored
    }

    private static func snapshot(
        _ sources: [Location], key: String, stagingIn staging: URL, into dir: URL
    ) async -> [Location] {
        let stored = await writeSnapshot(sources, key: key, stagingIn: staging)
        guard !stored.isEmpty else { return [] }
        // `replaceItemAt` deletes the snapshot it displaces — a copy of the user's
        // whole input-method data directory — so the exchange goes to Dispatch.
        let failure: String? = await offCooperativePool(qos: .userInitiated) {
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: dir.path) {
                    _ = try fm.replaceItemAt(dir, withItemAt: staging)
                } else {
                    try fm.moveItem(at: staging, to: dir)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if let failure {
            Log.install.error(
                "user data: snapshot for \(key, privacy: .public) would not swap into place — \(failure, privacy: .public)")
            return []
        }
        return stored
    }

    // MARK: - Restore

    /// Where the snapshot for `key` lives in the outbox — the store on this Mac.
    ///
    /// Spelled once and used by both `save` and the default `restore`, because a
    /// second copy of this path is how a snapshot gets written somewhere nothing
    /// reads it back from.
    static func snapshotDirectory(forKey key: String, in root: URL = BackupStore.root) -> URL {
        root
            .appendingPathComponent(key, isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Whether a directory holds a snapshot this module can restore from.
    ///
    /// The manifest is the discriminator, not the directory: `restore` reads
    /// `userdata.json` and gives up without it, so a `UserData` directory that
    /// has one is a snapshot and one that does not is debris. Asking the same
    /// question the restore asks is what keeps "there is a snapshot" from
    /// meaning something weaker than "a rollback would put the data back".
    public static func snapshotExists(in directory: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("userdata.json").path)
    }

    /// Put the snapshot stored for `key` back over the live locations it came
    /// from. Returns the locations restored; throws only when the caller asked for
    /// a restore and there is no snapshot to give.
    ///
    /// Each item is exchanged atomically, and the snapshot is left in the store —
    /// a rollback must not consume the only copy of what it rolled back to.
    @discardableResult
    public static func restore(forKey key: String) async throws -> [Location] {
        try await restore(forKey: key, from: snapshotDirectory(forKey: key))
    }

    /// `restore(forKey:)` against a snapshot directory the caller names.
    ///
    /// The overload exists for the copy that lives on a backup disk: there the
    /// snapshot is an archive beside the bundle's, so `BackupStore` unpacks it
    /// into its rollback scratch and hands the unpacked directory here. Same
    /// manifest, same exchange — only the source differs, and taking it as a
    /// parameter is what keeps a destination rollback from silently reading the
    /// outbox path, which by then holds nothing at all.
    ///
    /// Without the app's names, every entry is still held to the three library
    /// directories `locations` captures from; see the overload that takes them
    /// for the full check.
    @discardableResult
    public static func restore(forKey key: String, from dir: URL) async throws -> [Location] {
        try await restore(forKey: key, from: dir, owner: nil).locations
    }

    /// `restore(forKey:from:)` for the input method whose bundle is named
    /// `bundleName` (without `.app`) with bundle id `bundleID`: an entry is put
    /// back only where `locations(bundleName:bundleID:)` could have captured it
    /// from.
    ///
    /// The manifest says where each item goes, and the manifest is a file in a
    /// backup store — on a backup disk, a file anyone who can write that disk
    /// wrote. Taken as given, an entry could name any path this user can write
    /// and have it replaced, with a stored name of `../x` reading from outside
    /// the snapshot. An entry that fails is skipped and logged, not fatal:
    /// restoring user data is best-effort, and the bundle is already back.
    @discardableResult
    public static func restore(
        forKey key: String, from dir: URL, bundleName: String, bundleID: String?
    ) async throws -> [Location] {
        try await restoreReporting(forKey: key, from: dir, bundleName: bundleName, bundleID: bundleID).locations
    }

    static func restoreReporting(
        forKey key: String, from dir: URL, bundleName: String, bundleID: String?
    ) async throws -> SnapshotResult {
        try await restore(forKey: key, from: dir, owner: (bundleName, bundleID))
    }

    private static func restore(
        forKey key: String, from dir: URL, owner: (name: String, id: String?)?
    ) async throws -> SnapshotResult {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("userdata.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              !manifest.entries.isEmpty,
              (0...(Int.max - manifest.entries.count)).contains(manifest.uncaptured ?? 0)
        else { throw BackupStore.BackupError.noBackup(key) }

        // Baidu snapshots require the process guard and a journaled
        // exchange. The legacy per-file restore has neither.
        if owner?.id == com_baidu_inputmethod_BaiduIM.bundleID || manifest.entries.contains(where: { entry in
            let leaf = URL(fileURLWithPath: entry.originalPath).lastPathComponent
            return baiduProfile(in: home).contains { $0.lastPathComponent.caseInsensitiveCompare(leaf) == .orderedSame }
        }) { throw UnavailableSnapshot() }

        // Old snapshots may include the entire shared Sogou directory and
        // unrelated preferences. Reject the whole generation before entry one,
        // including callers that have only the manifest and no bundle identity.
        if let owner, !permitsOwner(name: owner.name, id: owner.id) {
            throw com_sogou_inputmethod_sogou.UnsafeRestore()
        }
        if manifest.entries.contains(where: { entry in
            let path = URL(fileURLWithPath: entry.originalPath)
            let leaf = path.lastPathComponent
            // A moved home may leave the old absolute path unresolved.
            func under(_ folder: String) -> Bool {
                path.deletingLastPathComponent().lastPathComponent == folder || isParent(of: path, named: folder)
            }
            if isSharedName(leaf) { return under("Application Support") }
            if com_sogou_inputmethod_sogou.matches(leaf) { return under("Containers") }
            guard leaf.hasSuffix(".plist"), leaf.localizedCaseInsensitiveContains("Sogou"),
                  under("Preferences") else { return false }
            return !preferencesMatch(stem: String(leaf.dropLast(".plist".count)), names: [], bundleID: owner?.id)
        }) { throw com_sogou_inputmethod_sogou.UnsafeRestore() }

        var restored: [Location] = []
        for entry in manifest.entries {
            guard let target = allowedTarget(for: entry, owner: owner) else {
                Log.install.error(
                    "user data: the snapshot for \(key, privacy: .public) names \(entry.storedName, privacy: .public) at a place it could not have been taken from — not restoring it")
                continue
            }
            let source = dir.appendingPathComponent(entry.storedName)
            guard fm.fileExists(atPath: source.path) else { continue }
            // Copy out of the store first: the exchange consumes what it is handed,
            // and what it is handed must not be the stored snapshot itself. The key
            // is in the name so a leftover can be traced to its app.
            let scratch = fm.temporaryDirectory.appendingPathComponent(
                "DuoUpdater-userdata-\(key)-\(UUID().uuidString)", isDirectory: true)
            guard (try? fm.createDirectory(at: scratch, withIntermediateDirectories: true)) != nil
            else { continue }
            // A copy that did not get exchanged is still in `scratch`, so it is
            // removed on Dispatch.
            defer { await removeItemOffCooperativePool(at: scratch) }
            if await restoreEntry(entry, from: source, to: target, stagingIn: scratch) {
                restored.append(Location(original: target, storedName: entry.storedName))
            }
        }
        return SnapshotResult(locations: restored,
                              missing: manifest.entries.count - restored.count + (manifest.uncaptured ?? 0))
    }

    // Use the same resolved parent for the whole-manifest preflight and
    // each individual write, including manifests with a symlinked parent.
    private static func isParent(of target: URL, named name: String) -> Bool {
        target.deletingLastPathComponent().resolvingSymlinksInPath().path
            == home.appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent(name, isDirectory: true).resolvingSymlinksInPath().path
    }

    /// Where `entry` may be restored to, or nil when it names a place `save`
    /// could not have captured it from.
    ///
    /// Always: no `.`/`..` anywhere, a stored name that is exactly what
    /// `storedName(for:)` makes of the target, and a parent that is — symlinks
    /// resolved — one of `Application Support`, `Containers` or `Preferences`
    /// in this user's `Library`. With an `owner`, the leaf must also be one
    /// `locations` would pick for that app: a name of it under `Application
    /// Support`, its bundle id under `Containers`, a matching `.plist` under
    /// `Preferences`.
    private static func allowedTarget(
        for entry: Manifest.Entry, owner: (name: String, id: String?)?,
        recoveringPublishedJournal: Bool = false
    ) -> URL? {
        let path = entry.originalPath
        guard path.hasPrefix("/"),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              !path.contains("\0")
        else { return nil }
        let target = URL(fileURLWithPath: path)
        guard entry.storedName == storedName(for: target) else { return nil }
        let leaf = target.lastPathComponent
        if owner?.id == com_baidu_inputmethod_BaiduIM.bundleID {
            guard owner?.name == InputMethodHandoff.Method.baidu.rawValue,
                  baiduProfile(in: home).contains(where: { $0.path == path }) else { return nil }
            return target
        }
        let names = owner.map { dataNames(for: $0.name) }
        if isParent(of: target, named: "Application Support") {
            guard names?.contains(leaf) ?? true else { return nil }
        } else if isParent(of: target, named: "Containers") {
            if let owner { guard let id = owner.id, leaf == id else { return nil } }
        } else if isParent(of: target, named: "Preferences") {
            guard leaf.hasSuffix(".plist"), leaf != ".plist" else { return nil }
            if let owner, let names {
                let stem = String(leaf.dropLast(".plist".count))
                guard preferencesMatch(stem: stem, names: names, bundleID: owner.id,
                                       recoveringPublishedJournal: recoveringPublishedJournal) else { return nil }
            }
        } else {
            return nil
        }
        return target
    }

    /// One manifest entry of `restore`: stage it out of the store into `scratch`,
    /// then exchange it over `target`. True if it landed.
    private static func restoreEntry(
        _ entry: Manifest.Entry, from source: URL, to target: URL, stagingIn scratch: URL
    ) async -> Bool {
        let staged = scratch.appendingPathComponent(entry.storedName)
        guard await copyTree(from: source, to: staged) else {
            Log.install.error(
                "user data: could not stage \(entry.storedName, privacy: .public) out of the store")
            return false
        }
        // Off the cooperative pool: `replaceItemAt` deletes the live data it
        // displaces, which can be a large directory.
        let failure: String? = await offCooperativePool(qos: .userInitiated) {
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: target.path) {
                    _ = try fm.replaceItemAt(target, withItemAt: staged)
                } else {
                    try fm.createDirectory(
                        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: staged, to: target)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if let failure {
            Log.install.error(
                "user data: could not restore \(entry.storedName, privacy: .public) — \(failure, privacy: .public)")
            return false
        }
        return true
    }

    /// A crash may interrupt any one of the renames. Publish the directory
    /// with its journal in one rename before changing the first live item.
    /// No path from an on-disk record is used without owner validation.
    struct PreparedRestore: Sendable {
        struct Item: Sendable {
            let staged: URL
            let target: URL
        }
        let items: [Item]
        let method: InputMethodHandoff.Method
        let bundleID: String
        let userHome: URL

        struct RecoveryRequired: LocalizedError {
            let directory: URL
            let names: [String]
            var errorDescription: String? {
                "Input method data needs recovery in \(directory.path). Check only these unresolved entries before restarting: "
                    + names.joined(separator: ", ")
            }
        }

        struct Identity: Codable, Equatable {
            let device: dev_t
            let inode: ino_t

            static func read(_ url: URL) throws -> Self? {
                var info = stat()
                guard lstat(url.path, &info) == 0 else {
                    if errno == ENOENT { return nil }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                guard info.st_mode & S_IFMT != S_IFLNK else { throw UnavailableSnapshot() }
                return Self(device: info.st_dev, inode: info.st_ino)
            }
        }

        struct Journal: Codable {
            struct Entry: Codable {
                let target: String
                let stored: String
                let original: Identity?
                let replacement: Identity
            }
            let appPath: String
            let bundleID: String
            let before: Identity?
            let after: Identity
            let entries: [Entry]

            // Missing means the item did not exist at the time of exchange.
            // A later replacement by somebody else is never ours to undo.
            func reverse(in directory: URL) throws {
                var unresolved: [String] = []
                for entry in entries.reversed() {
                    let live = URL(fileURLWithPath: entry.target)
                    let parked = directory.appendingPathComponent(entry.stored)
                    do {
                        let saved = try Identity.read(parked)
                        // Still parked (or already put back): this entry holds
                        // no displaced user data. A preference daemon may have
                        // rewritten the untouched live file in the meantime.
                        if saved == entry.replacement { continue }
                        guard try Identity.read(live) == entry.replacement, saved == entry.original,
                              renamex_np(live.path, parked.path,
                                         UInt32(saved == nil ? RENAME_EXCL : RENAME_SWAP)) == 0 else {
                            throw UnavailableSnapshot()
                        }
                    } catch { unresolved.append(entry.stored) }
                }
                if !unresolved.isEmpty { throw RecoveryRequired(directory: directory, names: unresolved) }
            }
        }

        static func pending(_ method: InputMethodHandoff.Method, home: URL) -> URL {
            home.appendingPathComponent("Library/Application Support/DuoUpdater/Input Method Restores/\(method.rawValue)")
        }

        static func checkParent(_ method: InputMethodHandoff.Method, home: URL) throws {
            // Check each existing ancestor even if the journal directory
            // does not exist yet. Never create a child through a redirection.
            let directory = pending(method, home: home)
            var ancestor = home
            for component in directory.deletingLastPathComponent().pathComponents.dropFirst(home.pathComponents.count) {
                ancestor.appendPathComponent(component)
                guard try Identity.read(ancestor) != nil else { break }
            }
        }

        func publish(over app: URL, placement: URL? = nil, stagedContents: URL? = nil) throws -> (Journal, URL) {
            let directory = Self.pending(method, home: userHome)
            let fm = FileManager.default
            let parent = directory.deletingLastPathComponent()
            try Self.checkParent(method, home: userHome)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Self.checkParent(method, home: userHome)
            let before = try Identity.read(app.appendingPathComponent("Contents"))
            // The privileged Baidu exchange prepares Contents outside the
            // live bundle. Journal its actual inode before moving any data.
            guard stagedContents == nil || (method == .baidu && placement == nil) else { throw UnavailableSnapshot() }
            let replacement = stagedContents ?? placement?.appendingPathComponent("Contents")
                ?? app.appendingPathComponent(InPlaceSwap.rotationStagedName)
            guard let staging = items.first?.staged.deletingLastPathComponent(),
                  (placement == nil) == (before != nil), let after = try Identity.read(replacement)
            else { throw UnavailableSnapshot() }
            let entries = try items.map { item -> Journal.Entry in
                // The input method may have taken time to quit. Recheck the
                // parents now, before recording any displaced identities.
                let entry = Manifest.Entry(originalPath: item.target.path, storedName: item.staged.lastPathComponent)
                let target = $homeOverride.withValue(userHome) {
                    restoreTarget(entry, method: method, bundleID: bundleID)
                }
                guard target?.path == item.target.path, let replacement = try Identity.read(item.staged)
                else { throw UnavailableSnapshot() }
                return Journal.Entry(target: item.target.path, stored: item.staged.lastPathComponent,
                                     original: try Identity.read(item.target), replacement: replacement)
            }
            let journal = Journal(appPath: app.path, bundleID: bundleID, before: before, after: after, entries: entries)
            try JSONEncoder().encode(journal).write(to: staging.appendingPathComponent("restore.json"), options: .atomic)
            try Self.move(staging, to: directory)
            return (journal, directory)
        }

        static func move(_ source: URL, to dest: URL) throws {
            guard renamex_np(source.path, dest.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }

        // A generation predating a dictionary cannot downgrade over it.
        // For Baidu the preference file is a second, fixed profile location.
        func coversLiveProfile() -> Bool {
            let required = method == .baidu ? baiduProfile(in: userHome)
                : [userHome.appendingPathComponent("Library/Application Support/\(method.rawValue)")]
            return required.allSatisfy { url in
                if items.contains(where: { $0.target.path == url.path }) { return true }
                if method == .baidu { return (try? Identity.read(url) == nil) == true }
                return InPlaceSwap.isAbsent(url)
            }
        }

        func exchange<T>(over app: URL, placement: URL? = nil, stagedContents: URL? = nil,
                         check: () throws -> Void, finish: () throws -> T) throws -> T {
            guard coversLiveProfile() else { throw UnavailableSnapshot() }
            guard let staging = items.first?.staged.deletingLastPathComponent() else {
                let empty = $homeOverride.withValue(userHome) {
                    hasNoUserData(method, bundleID: bundleID)
                }
                guard empty else { throw UnavailableSnapshot() }
                return try finish()
            }
            let (journal, directory) = try publish(over: app, placement: placement, stagedContents: stagedContents)
            var settled = false
            defer {
                // Return the displaced copy to the caller's normal scratch
                // cleanup. A crash before this point leaves a recoverable pair.
                if settled {
                    do { try Self.move(directory, to: staging) }
                    catch { Log.install.error("Input method restore cleanup deferred to launch") }
                }
            }
            do {
                for entry in journal.entries {
                    let parked = directory.appendingPathComponent(entry.stored)
                    guard try Identity.read(URL(fileURLWithPath: entry.target)) == entry.original,
                          try Identity.read(parked) == entry.replacement else { throw UnavailableSnapshot() }
                    let flags = entry.original == nil ? RENAME_EXCL : RENAME_SWAP
                    guard renamex_np(parked.path, entry.target, UInt32(flags)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
                try check()
                let result = try finish()
                settled = true
                return result
            } catch {
                // A lost privileged reply cannot prove that the old bundle
                // survived. Leave an ambiguous exchange for the launch sweep.
                if stagedContents != nil,
                   (try? Identity.read(app.appendingPathComponent("Contents")) == journal.before) != true {
                    throw RecoveryRequired(directory: directory, names: journal.entries.map(\.stored))
                }
                try journal.reverse(in: directory)
                settled = true
                throw error
            }
        }
    }

    /// Called after the bundle sweep has decided which Contents survived.
    /// Unknown identities, occupied apps and unreadable journals are retained.
    static func recoverRestore(in app: URL) throws {
        typealias Plan = PreparedRestore
        guard let method = InputMethodHandoff.Method(rawValue: app.deletingPathExtension().lastPathComponent)
        else { return }
        let directory = Plan.pending(method, home: home)
        guard try Plan.Identity.read(directory) != nil else { return }
        try Plan.checkParent(method, home: home)
        let metadata = directory.appendingPathComponent("restore.json")
        guard try Plan.Identity.read(metadata) != nil else { throw UnavailableSnapshot() }
        let journal = try JSONDecoder().decode(Plan.Journal.self, from: Data(contentsOf: metadata))
        guard journal.appPath == app.path else { return }
        let id = journal.bundleID
        let contents = try Plan.Identity.read(app.appendingPathComponent("Contents"))
        if contents == nil {
            guard journal.before == nil, try Plan.Identity.read(app) == nil else { throw UnavailableSnapshot() }
        }
        guard InputMethodHandoff.Method(bundleID: id) == method,
              method != .baidu || InputMethodHandoff.isSystemCopy(app, method: method),
              !journal.entries.isEmpty,
              Set(journal.entries.map { $0.stored.lowercased() }).count == journal.entries.count,
              journal.entries.allSatisfy({ entry in
                  let item = Manifest.Entry(originalPath: entry.target, storedName: entry.stored)
                  return restoreTarget(item, method: method, bundleID: id,
                                       recoveringPublishedJournal: true)?.path == entry.target
              })
        else { throw UnavailableSnapshot() }
        if contents == journal.before {
            let installed = InstalledApp(name: method.rawValue, bundleID: id, shortVersion: nil, buildVersion: nil,
                                         path: app, isMASApp: false, sparkleFeedURL: nil)
            let processes = NestedAppGuard.liveProcesses(includeUninspectable: true)
            if let error = InputMethodHandoff.processRefusal(for: installed, processes: processes, beforeExchange: true) {
                throw error
            }
            try journal.reverse(in: directory)
        } else {
            guard contents == journal.after else { throw UnavailableSnapshot() }
            for entry in journal.entries {
                guard try Plan.Identity.read(directory.appendingPathComponent(entry.stored)) == entry.original
                else { throw UnavailableSnapshot() }
            }
        }
        // Retire atomically so cleanup cannot leave an incomplete active record.
        let expected = Set(journal.entries.map(\.stored) + ["restore.json"])
        guard try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)).isSubset(of: expected)
        else { throw UnavailableSnapshot() }
        let retired = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try Plan.move(directory, to: retired)
        try FileManager.default.removeItem(at: retired)
    }

    private static func restoreTarget(
        _ entry: Manifest.Entry, method: InputMethodHandoff.Method, bundleID: String,
        recoveringPublishedJournal: Bool = false
    ) -> URL? {
        guard let target = allowedTarget(for: entry, owner: (method.rawValue, bundleID),
                                         recoveringPublishedJournal: recoveringPublishedJournal) else { return nil }
        let parent = target.deletingLastPathComponent()
        guard ["Preferences", "Containers", "Application Support"].contains(parent.lastPathComponent),
              parent.deletingLastPathComponent().path == home.appendingPathComponent("Library").path,
              parent.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath()
                .appendingPathComponent("Library/\(parent.lastPathComponent)").path else { return nil }
        return target
    }

    struct UnavailableSnapshot: LocalizedError {
        var errorDescription: String? {
            "Could not prepare a complete copy of the input method’s dictionary and settings. Nothing was restored."
        }
    }

    /// A second rotation would lose the Contents identity the launch sweep
    /// uses to decide whether the displaced dictionary must go back.
    static func pendingRestoreRefusal(_ method: InputMethodHandoff.Method) -> InPlaceSwap.SwapError? {
        let directory = PreparedRestore.pending(method, home: home)
        if (try? PreparedRestore.Identity.read(directory) == nil) == true { return nil }
        return .invalidTarget(
            "A previous input method restore needs recovery. Quit the input method and restart DuoUpdater.")
    }

    static func checkJournalAvailability(_ method: InputMethodHandoff.Method) throws {
        try PreparedRestore.checkParent(method, home: home)
        if let refusal = pendingRestoreRefusal(method) { throw refusal }
    }

    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func expectedType(_ target: URL) -> FileAttributeType {
        target.deletingLastPathComponent().lastPathComponent == "Preferences" ? .typeRegular : .typeDirectory
    }

    private static func completeEntries(in directory: URL) -> [Manifest.Entry]? {
        let metadata = directory.appendingPathComponent("userdata.json")
        guard type(directory) == .typeDirectory, type(metadata) == .typeRegular,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: metadata)),
              !manifest.entries.isEmpty, manifest.uncaptured ?? 0 == 0 else { return nil }
        return manifest.entries
    }

    /// The supported input methods own a dictionary outside the
    /// bundle. Never replace just part of a recorded set or follow a link
    /// when detaching a vendor download from our private copy.
    static func prepareRestore(
        from directory: URL?, in scratch: URL, method: InputMethodHandoff.Method, bundleID: String
    ) async throws -> PreparedRestore {
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support/\(method.rawValue)")
        let invalid = UnavailableSnapshot()
        try checkJournalAvailability(method)
        guard let directory else {
            guard hasNoUserData(method, bundleID: bundleID) else { throw invalid }
            return PreparedRestore(items: [], method: method, bundleID: bundleID, userHome: home)
        }
        guard let entries = completeEntries(in: directory) else { throw invalid }
        let staging = scratch.appendingPathComponent("PreparedUserData")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        // Match the vendor's spelling on case-sensitive volumes. These
        // directories include pending install sessions as well as packages.
        let pendingDirectory: String? = switch method {
        case .doubao: "Updates"
        case .qianwen: "updates"
        case .weType, .baidu: nil
        }
        var items: [PreparedRestore.Item] = []
        for entry in entries {
            try Task.checkCancellation()
            guard let target = restoreTarget(entry, method: method, bundleID: bundleID),
                  !items.contains(where: { $0.target.path.lowercased() == target.path.lowercased() })
            else { throw invalid }
            let expected = expectedType(target)
            let source = directory.appendingPathComponent(entry.storedName)
            let staged = staging.appendingPathComponent(entry.storedName)
            guard type(source) == expected, type(target) == nil || type(target) == expected,
                  InPlaceSwap.isAbsent(staged), await copyTree(from: source, to: staged),
                  type(staged) == expected else { throw invalid }
            if let pendingDirectory, target.path == support.path {
                // Detach only the staged copy's top-level directory. Never
                // alter the snapshot or the live profile during preparation.
                let updates = staged.appendingPathComponent(pendingDirectory)
                if renamex_np(updates.path, scratch.appendingPathComponent("PendingUpdates").path,
                              UInt32(RENAME_EXCL)) != 0, errno != ENOENT {
                    throw invalid
                }
            }
            items.append(.init(staged: staged, target: target))
        }
        let plan = PreparedRestore(items: items, method: method, bundleID: bundleID, userHome: home)
        guard plan.coversLiveProfile() else { throw invalid }
        return plan
    }

    // MARK: - Copying

    /// Copy `source` to `dest` with `ditto` — the same tool the bundle backup
    /// uses, for the same reasons (symlinks, xattrs and ACLs survive), and on APFS
    /// it clones rather than duplicating blocks. On a filesystem that cannot clone
    /// this is a real copy and a real cost; it still happens, because a snapshot
    /// that silently did not exist is the failure this module was written to
    /// prevent. Not killed on cancellation, for the same reason.
    static func copyTree(from source: URL, to dest: URL) async -> Bool {
        guard let outcome = try? await ChildProcess.run(
            "/usr/bin/ditto", [source.path, dest.path],
            standardOutput: .discard, standardError: .capture, onCancel: .runToCompletion)
        else { return false }
        return copySucceeded(outcome)
    }

    // ditto can skip unreadable descendants, report a diagnostic and still
    // exit zero. Do not publish the tree or log paths from the diagnostic.
    static func copySucceeded(_ outcome: ChildProcess.Outcome) -> Bool {
        outcome.succeeded && outcome.standardError.isEmpty
    }
}
