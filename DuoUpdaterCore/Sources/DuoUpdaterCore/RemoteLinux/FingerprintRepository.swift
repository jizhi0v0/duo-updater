import Foundation

/// Public files arrive over an untrusted transport. Only this verifier updates the private cache.
struct FingerprintRepository: Sendable {
    typealias Trust = FingerprintTrust
    typealias Fetch = @Sendable (_ path: String, _ limit: Int) async throws -> Data?

    struct Bootstrap: Sendable, Codable, Equatable {
        let root: String
        let revision: UInt32
        let pin: String
        let current: String
        let count: Int

        // Reconstruct the build's exact index from a newer append-only catalog, even offline.
        func checkPrefix(_ index: Trust.Index) throws {
            if index.revision < revision {
                guard count > 0, index.entries.count <= count else { throw Trust.invalid }
                if index.entries.count < count { return }
            }
            guard count > 0, index.entries.count >= count, index.revision != revision || index.entries.count == count
            else { throw Trust.invalid }
            let prefix = Trust.Index(schema: 1, revision: revision, entries: Array(index.entries.prefix(count)))
            guard try Trust.hash(Trust.canonical(prefix) + Data([10])) == current else { throw Trust.invalid }
        }

        /// A build can supply trusted history even when the first network refresh fails.
        func validated(_ stored: [Self]?, revision active: UInt32, pin: String, current: String?) throws -> [Self] {
            let ordered = ((stored ?? []) + [self]).sorted { $0.revision < $1.revision }
            var anchors = [Self]()
            for anchor in ordered {
                guard anchor.root == root, anchor.revision >= 2, anchor.count > 0 else { throw Trust.invalid }
                if let last = anchors.last {
                    guard anchor.count >= last.count else { throw Trust.invalid }
                    if last.revision == anchor.revision {
                        guard last == anchor else { throw Trust.invalid }
                        continue
                    }
                }
                anchors.append(anchor)
            }
            if let known = anchors.first(where: { $0.revision == active }) {
                guard known.pin == pin, current == nil || known.current == current else { throw Trust.invalid }
            } else if current == nil {
                throw Trust.invalid
            }
            return anchors
        }

        static let production = revisionFour(
            root: "e635750c053cb40b4c5154c3cc35eb25814c21bb0eb880739179f09de289c90b")

        static func revisionFour(root: String) -> Self {
            Self(
                root: root, revision: 4,
                pin: "cb022e0c742e4bef4ca567e6025c993f280f0543e04b3136af679b3978369ced",
                current: "405e3edadb72e9837eb4da2e2e09e7e43a377b4916e2ccf42f0166bf99abcef8", count: 231)
        }

        #if DUO_FINGERPRINT_PREVIEW
        // Separate pre-release authority. Never share its cache or keys with the production channel.
        static let preview = Self(
            root: "838c7c648f2c568b7f3f4e11c7fbe57843d5b82563b59e0a28c8159a414b1061",
            revision: 3,
            pin: "851148e6a390047ac4cb7cd63b9a77caab89fd94673a15fa57c864b3ce9ba8f9",
            current: "a6918a59ec238e1d662b3e426dacb704216a30c4fd644d709cb9307f7ffe79c3", count: 225)
        #endif
    }

    struct Checkpoint: Codable {
        let version: UInt32
        let digest: String
        let child: UInt32?
    }

    struct Commitment: Codable {
        let revision: UInt32
        let pin: String
        var parent: String?

        /// Only a superseded, interrupted download needs a separate commitment file.
        func persist(_ files: FingerprintFiles) throws -> String {
            let data = try Trust.canonical(self)
            let digest = Trust.hash(data)
            try files.store(data, as: digest)
            return digest
        }

        func previous(_ files: FingerprintFiles) throws -> Self? {
            guard let parent else { return nil }
            guard LinuxCLIManifest.isSHA256(parent), let data = try files.read(parent, limit: 256),
                  Trust.hash(data) == parent else { throw Trust.invalid }
            let older = try JSONDecoder().decode(Self.self, from: data)
            guard older.revision < revision else { throw Trust.invalid }
            return older
        }
    }

    struct State: Codable {
        var root: Data
        var assignments: [String: String]
        var roles: [String: Checkpoint] = [:]
        var announcements: [String: UInt32]?
        var pending: Commitment?
        var bootstraps: [Bootstrap]?
        var revision: UInt32
        var pin: String
        var current: String?
        var previous: String?
        var checked: Date?
        var expires: Date?

        func persist(_ files: FingerprintFiles) throws {
            let data = try JSONEncoder().encode(self)
            guard data.count <= 512 << 10 else { throw Trust.invalid }
            try files.store(data, as: "state.json")
        }

        func fresh(_ files: FingerprintFiles, now: Date) -> Bool {
            guard let checked, let expires, now >= checked, now < expires, now.timeIntervalSince(checked) < 6 * 3600,
                  let current, let previous else { return false }
            return files.index(current) != nil && files.index(previous) != nil
        }
    }

    let directory: URL
    let bootstrap: Bootstrap
    let fetch: Fetch
    var clock: @Sendable () -> Date = { Date() }

    static let production = Self(
        directory: URL.applicationSupportDirectory.appending(path: "DuoUpdater/Fingerprints/catalog-v1")
            .appending(path: Bootstrap.production.root),
        bootstrap: .production, fetch: FingerprintTransport.fetch)

    #if DUO_FINGERPRINT_PREVIEW

    /// A development mirror is untrusted input. The caller supplies its root pin
    /// separately, and the build supplies the independent revision-four floor.
    static func localMirror(_ environment: [String: String],
                            storage: URL = .applicationSupportDirectory) throws -> Self? {
        let path = environment["DUO_FINGERPRINT_MIRROR"]
        let root = environment["DUO_FINGERPRINT_ROOT_SHA256"]
        guard path != nil || root != nil else { return nil }
        guard let path, path.hasPrefix("/"), let root, LinuxCLIManifest.isSHA256(root),
              environment["DUO_VERIFIED_INDEX_CACHE"] == nil else { throw Trust.invalid }
        let anchor = Bootstrap.revisionFour(root: root)
        let cache = storage.appending(path: "DuoUpdater/Fingerprints/local-v1").appending(path: root)
        return Self(directory: cache, bootstrap: anchor, fetch: { name, limit in
            try FingerprintFiles(path).read(name, limit: limit)
        })
    }

    #endif

    static func selectForQuery(directory: URL?, flag: String) async throws -> (snapshot: FingerprintPreview, stale: Bool) {
        #if DUO_FINGERPRINT_PREVIEW
        let env = ProcessInfo.processInfo.environment
        if flag == "--preview-index", let cache = env["DUO_VERIFIED_INDEX_CACHE"] {
            return (try FingerprintPreview.load(cache, bootstrap: .preview), true)
        }
        if let mirror = try localMirror(env) {
            let result = try await mirror.select()
            guard let index = result.snapshot else { throw Trust.invalid }
            return (index, result.stale)
        }
        #endif
        guard flag == "--index-stdin" else { throw Trust.invalid }
        let result = try await production.select(baseline: directory?.appending(path: "fingerprints-r4.json"))
        guard let index = result.snapshot else { throw Trust.invalid }
        return (index, result.stale)
    }

    private func state(_ files: FingerprintFiles, recordBuild: Bool = false) throws -> State? {
        guard let raw = try files.read("state.json", limit: 512 << 10) else {
            // A lost checkpoint must not look like a first launch, even online.
            guard try files.read("initialized", limit: 1) == nil,
                  try !files.hasStoredDigests() else { throw Trust.invalid }
            return nil
        }
        var state = try JSONDecoder().decode(State.self, from: raw)
        guard state.revision >= 2, (state.current == nil) == (state.previous == nil),
              state.bootstraps?.allSatisfy({ $0.root == bootstrap.root }) != false else { throw Trust.invalid }
        if recordBuild && state.bootstraps?.contains(bootstrap) != true {
            // Record this build's pin before checking for a conflict. A return to the
            // previous build must not restore a conflicting cache's eligibility.
            state.bootstraps = (state.bootstraps ?? []) + [bootstrap]
            state.checked = nil
            try state.persist(files)
        }
        state.bootstraps = try bootstrap.validated(state.bootstraps, revision: state.revision,
                                                  pin: state.pin, current: state.current)
        if let latest = state.bootstraps?.last, state.revision < latest.revision { state.checked = nil }
        return state
    }

    private func download(_ path: String, limit: Int = Trust.metadataLimit) async throws -> Data {
        try Task.checkCancellation()
        guard let raw = try await fetch(path, limit), !raw.isEmpty, raw.count <= limit else { throw Trust.invalid }
        try Task.checkCancellation()
        return raw
    }

    private func coldAnchors(_ files: FingerprintFiles, recordBuild: Bool) throws -> [Bootstrap] {
        // Keep bundled evidence across offline starts before a root is available.
        let saved = try files.read("builds.json", limit: 512 << 10)
        var builds = try saved.map { try JSONDecoder().decode([Bootstrap].self, from: $0) } ?? []
        if recordBuild && !builds.contains(bootstrap) {
            builds.append(bootstrap)
            let data = try JSONEncoder().encode(builds)
            guard data.count <= 512 << 10 else { throw Trust.invalid }
            try files.store(data, as: "builds.json")
        }
        return try bootstrap.validated(builds, revision: bootstrap.revision, pin: bootstrap.pin, current: nil)
    }

    private func initial(_ files: FingerprintFiles) async throws -> State {
        let anchors = try coldAnchors(files, recordBuild: true)
        let raw = try await download("1.root.json")
        guard Trust.hash(raw) == bootstrap.root else { throw Trust.invalid }
        let root = try Trust.Envelope.parse(raw, role: "root")
        guard root.signed.version == 1 else { throw Trust.invalid }
        var assignments: [String: String] = [:]
        try root.signed.checkRoot(assignments: &assignments)
        try root.verify(under: [root.signed])
        return State(root: raw, assignments: assignments, bootstraps: anchors,
                     revision: bootstrap.revision, pin: bootstrap.pin)
    }

    private func updateRoots(_ state: inout State, files: FingerprintFiles) async throws -> Trust.Body {
        var root = try Trust.Envelope.parse(state.root, role: "root").signed
        try root.checkRoot(assignments: &state.assignments)
        while true {
            try Task.checkCancellation()
            guard root.version <= 32 else { throw Trust.invalid }
            guard let raw = try await fetch("\(root.version + 1).root.json", Trust.metadataLimit) else { break }
            let next = try Trust.Envelope.parse(raw, role: "root")
            guard next.signed.version == root.version + 1, next.signed.version <= 32 else { throw Trust.invalid }
            try next.signed.checkRoot(assignments: &state.assignments)
            // Keep each profile on its own bootstrap chain, even when rotating all keys.
            guard root.roles?["targets"]?.threshold == next.signed.roles?["targets"]?.threshold else {
                throw Trust.invalid
            }
            try next.verify(under: [root, next.signed])
            // Migrate announcements from checkpoints written by earlier previews.
            if state.announcements == nil {
                state.announcements = ["snapshot": state.roles["timestamp"]?.child ?? 0,
                                       "targets": state.roles["snapshot"]?.child ?? 0]
            }
            // Drop the retired authority's floor. An unchanged signer must still
            // advance its own serial when it binds the replacement child.
            if root.roles?["timestamp"] != next.signed.roles?["timestamp"] {
                state.roles.removeValue(forKey: "timestamp")
            }
            if root.roles?["snapshot"] != next.signed.roles?["snapshot"] {
                state.roles.removeValue(forKey: "snapshot")
                state.announcements?["snapshot"] = nil
                // A retired snapshot cannot keep an unfetched targets version in force.
                // The authenticated targets checkpoint remains in state.roles.
                state.announcements?["targets"] = nil
                if let time = state.roles["timestamp"] {
                    state.roles["timestamp"] = Checkpoint(version: time.version, digest: "", child: nil)
                }
            }
            state.checked = nil
            state.root = raw
            try state.persist(files)
            root = next.signed
        }
        return root
    }

    /// Persist even if a later fetch fails. Same-version reissues must sign the same metadata.
    private func advance(_ role: String, parent: Trust.Link?, root: Trust.Body,
                         state: inout State, files: FingerprintFiles, now: Date) async throws -> Trust.Body {
        let name = (parent?.version.map { "\($0)." } ?? "") + role + ".json"
        let raw = try await download(name, limit: parent?.length ?? Trust.metadataLimit)
        try parent?.check(raw)
        let envelope = try Trust.Envelope.parse(raw, role: role)
        let body = envelope.signed
        guard try body.expiry() > now, parent == nil || parent?.version == body.version else { throw Trust.invalid }
        try envelope.verify(under: [root])
        let digest = try Trust.hash(Trust.canonical(body))
        let prior = state.roles[role]
        if let prior {
            guard body.version > prior.version || (body.version == prior.version && digest == prior.digest)
            else { throw Trust.invalid }
        }
        let child: UInt32?
        if role == "targets" {
            let floor = state.pending ?? Commitment(revision: state.revision, pin: state.pin)
            let revision: UInt32
            let descriptor: Trust.Link
            do {
                (revision, descriptor) = try body.catalog()
                let pin = descriptor.hashes.sha256
                let minimum = state.bootstraps?.max(by: { $0.revision < $1.revision }) ?? bootstrap
                guard revision >= minimum.revision, revision != minimum.revision || pin == minimum.pin,
                      revision >= floor.revision, revision != floor.revision || pin == floor.pin else { throw Trust.invalid }
            } catch {
                // A signed catalog rollback is invalid, but the authenticated role version remains binding.
                state.checked = nil
                state.roles[role] = Checkpoint(version: body.version, digest: digest, child: prior?.child)
                try state.persist(files)
                throw error
            }
            if revision > floor.revision {
                state.pending = Commitment(revision: revision, pin: descriptor.hashes.sha256,
                                           parent: try state.pending?.persist(files))
            }
            child = revision
        } else {
            let key = role == "timestamp" ? "snapshot" : "targets"
            do {
                child = try body.child(key).version
                guard let child, child >= state.roles[key]?.version ?? 0,
                      child >= state.announcements?[key] ?? 0, child >= prior?.child ?? 0 else { throw Trust.invalid }
                state.announcements?[key] = child
            } catch {
                state.checked = nil
                state.roles[role] = Checkpoint(version: body.version, digest: digest, child: prior?.child)
                try state.persist(files)
                throw error
            }
        }
        if prior?.version != body.version || prior?.child != child {
            state.checked = nil
            state.roles[role] = Checkpoint(version: body.version, digest: digest, child: child)
            try state.persist(files)
        }
        return body
    }

    private func activate(_ targets: Trust.Body, files: FingerprintFiles, state: inout State,
                          checked: Date, expires: Date) async throws {
        let (revision, link) = try targets.catalog()
        let prefix = "linux/v1/r\(revision)/"
        let pin = link.hashes.sha256
        let manifest = try await download(prefix + pin + ".manifest.json", limit: link.length)
        try link.check(manifest)
        let descriptor = try Trust.decode(Trust.Descriptor.self, manifest, newline: true)
        guard descriptor.revision == revision else { throw Trust.invalid }

        func payload(_ descriptor: Trust.Descriptor, _ slot: String, _ number: UInt32) async throws -> (String, Data, Trust.Index) {
            let proof = try descriptor.slot(slot)
            let data: Data
            if let local = files.index(proof.sha256) {
                data = local
            } else {
                data = try await download("linux/v1/r\(descriptor.revision)/" + proof.sha256 + "." + slot + ".json", limit: proof.size)
            }
            guard data.count == proof.size, Trust.hash(data) == proof.sha256 else { throw Trust.invalid }
            return (proof.sha256, data, try Trust.Index.checked(data, revision: number))
        }

        let current = try await payload(descriptor, "current", revision)
        let previous = try await payload(descriptor, "previous", revision - 1)
        guard current.2.entries.starts(with: previous.2.entries) else { throw Trust.invalid }
        // Combine installed, interrupted and bundled catalogs into a single chain.
        // Checking each against the newest catalog alone misses removal followed by re-addition.
        let anchors = state.bootstraps ?? [bootstrap]
        var pins = [state.revision: state.pin]
        var interrupted = Set<UInt32>()
        var cursor = state.pending
        while let pending = cursor {
            try Task.checkCancellation()
            guard pending.revision > state.revision, pending.revision <= revision else { throw Trust.invalid }
            interrupted.insert(pending.revision)
            pins[pending.revision] = pending.pin
            cursor = try pending.previous(files)
        }
        for anchor in anchors {
            guard revision >= anchor.revision, pins[anchor.revision].map({ $0 == anchor.pin }) ?? true
            else { throw Trust.invalid }
            pins[anchor.revision] = anchor.pin
        }
        guard pins[revision] == pin else { throw Trust.invalid }
        if revision == state.revision, let active = state.current {
            guard active == current.0 else { throw Trust.invalid }
        }
        var upper = previous
        var entries = previous.2.entries
        for number in pins.keys.sorted(by: >) {
            try Task.checkCancellation()
            let anchor = anchors.first { $0.revision == number }
            if let anchor, number == revision || !interrupted.contains(number) {
                if number == revision {
                    try anchor.checkPrefix(current.2)
                } else {
                    if number == upper.2.revision, upper.0 != anchor.current { throw Trust.invalid }
                    entries = Array(entries.prefix(anchor.count))
                    try anchor.checkPrefix(Trust.Index(schema: 1, revision: number, entries: entries))
                }
                continue
            }
            guard number < revision, let historicalPin = pins[number] else { continue }
            let digest: String
            if number == state.revision, let active = state.current {
                digest = active
            } else {
                let path = "linux/v1/r\(number)/\(historicalPin).manifest.json"
                let raw = try await download(path, limit: 4096)
                guard Trust.hash(raw) == historicalPin else { throw Trust.invalid }
                let prior = try Trust.decode(Trust.Descriptor.self, raw, newline: true)
                guard prior.revision == number else { throw Trust.invalid }
                let newer = try await payload(prior, "current", number)
                let older = try await payload(prior, "previous", number - 1)
                guard upper.2.revision != number || upper.0 == newer.0,
                      entries.starts(with: newer.2.entries), newer.2.entries.starts(with: older.2.entries)
                else { throw Trust.invalid }
                if let anchor {
                    try anchor.checkPrefix(newer.2)
                }
                upper = older
                entries = older.2.entries
                continue
            }
            if number == upper.2.revision {
                guard upper.0 == digest else { throw Trust.invalid }
                continue
            }
            let old: Data
            if let cached = files.index(digest) {
                old = cached
            } else {
                old = try await download("linux/v1/r\(number)/\(digest).current.json", limit: Trust.indexLimit)
                guard Trust.hash(old) == digest else { throw Trust.invalid }
            }
            let prefix = try Trust.Index.checked(old, revision: number)
            guard entries.starts(with: prefix.entries) else { throw Trust.invalid }
            entries = prefix.entries
        }

        for (digest, data, _) in [current, previous] where files.index(digest) == nil {
            try files.store(data, as: digest)
        }
        try Task.checkCancellation()
        guard clock() < expires else { throw Trust.invalid }
        state.pending = nil
        state.current = current.0
        state.previous = previous.0
        state.revision = revision
        state.pin = pin
        state.checked = checked
        state.expires = expires
        try state.persist(files)
    }

    func refresh(force: Bool = false) async throws {
        let files = try FingerprintFiles(directory.path, create: true)
        while try !files.tryLock() {
            try await Task.sleep(for: .milliseconds(100))
        }
        defer { withExtendedLifetime(files) {} }
        try Task.checkCancellation()
        let now = clock()
        var trusted: State
        if let cached = try state(files, recordBuild: true) {
            trusted = cached
        } else {
            trusted = try await initial(files)
            try trusted.persist(files)
        }
        // Establish the marker before any rotated authority or catalog can be accepted.
        if try files.read("initialized", limit: 1) == nil {
            try files.store(Data([1]), as: "initialized")
        }
        if !force && trusted.fresh(files, now: now) { return }
        let root = try await updateRoots(&trusted, files: files)
        guard try root.expiry() > now else { throw Trust.invalid }
        let time = try await advance("timestamp", parent: nil, root: root, state: &trusted, files: files, now: now)
        let snapshot = try await advance("snapshot", parent: time.child("snapshot"), root: root,
                                         state: &trusted, files: files, now: now)
        let targets = try await advance("targets", parent: snapshot.child("targets"), root: root,
                                        state: &trusted, files: files, now: now)
        let expires = try min(root.expiry(), time.expiry(), snapshot.expiry(), targets.expiry())
        try await activate(targets, files: files, state: &trusted, checked: now, expires: expires)
    }

    /// Bound the whole refresh, including root rotation, within the SSH control socket idle window.
    private func refreshWithin(_ timeout: Duration) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await refresh() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    func select(baseline: URL? = nil, timeout: Duration = .seconds(8)) async throws -> (snapshot: FingerprintPreview?, stale: Bool) {
        do {
            try await refreshWithin(timeout)
        } catch {
            try Task.checkCancellation()
            func cold(_ anchors: [Bootstrap]) throws -> (FingerprintPreview?, Bool) {
                guard let baseline else { return (nil, true) }
                guard anchors.last == bootstrap else { throw Trust.invalid }
                return (try FingerprintPreview.bundled(baseline, bootstrap: bootstrap), true)
            }
            let files: FingerprintFiles
            do {
                files = try FingerprintFiles(directory.path)
            } catch FingerprintFiles.CacheError.absent {
                return try cold([bootstrap])
            }
            guard let cached = try state(files) else {
                return try cold(coldAnchors(files, recordBuild: false))
            }
            guard cached.current != nil else {
                return try cold(cached.bootstraps ?? [])
            }
            return (try FingerprintPreview.load(files, bootstrap: bootstrap), true)
        }
        try Task.checkCancellation()
        return (try FingerprintPreview.load(FingerprintFiles(directory.path), bootstrap: bootstrap), false)
    }
}
