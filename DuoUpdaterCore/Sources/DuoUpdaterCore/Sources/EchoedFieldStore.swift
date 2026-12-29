import Foundation

/// The last value each recipe's service assigned to its
/// `RequestBody.EchoedField`, kept across checks, restarts, and the two
/// processes that check.
///
/// Exists for Omaha's `cohort` (#1621): sent back, it keeps every query in the
/// cohort the server last put us in, so the check that offers an update and the
/// pre-install re-check that confirms it are answered from the same rollout
/// group.
///
/// A file rather than memory so the cohort survives a restart, and one file for
/// the menu bar and `duo` so the two are one client to the service, not two
/// rolling separately — each process makes its own offers and re-checks them
/// itself. So this re-reads the file on every `value(for:)` rather than holding
/// a copy, and writes it through on every change. Both are cheap: one entry per
/// recipe that declares a field — one today — and the value changes only when
/// the server moves us.
///
/// Hold a separate file lock from the read through the reply. Locking the
/// data file itself would lose exclusion when an atomic write replaces it.
/// Without this, two concurrent probes with an empty or stale cohort can
/// receive different assignments, invalidating the first offer at re-check.
///
/// Keyed by `recipeID`, not by install: the cohort belongs to DuoUpdater as a
/// client of that service, and every copy of the app is asked about the same way.
///
/// A cohort names a rollout group, not a machine (Chromium's protocol document:
/// "A machine-readable string identifying the release cohort (channel) that the
/// app belongs to"), and it is only ever sent back to the service that assigned
/// it. A field holding anything that identifies a machine does not belong here.
public actor EchoedFieldStore {

    /// The instance the app and CLI share. Nothing defaults to it: a source
    /// built without a store sends the empty value and records nothing, so a
    /// test that constructs one directly never writes the real file. Only
    /// `SourceStack.make` callers wire it in.
    public static let shared = EchoedFieldStore()

    struct Entry: Codable, Sendable, Equatable {
        var value: String
        /// Never read; there so a human looking at the file can tell when the
        /// service last moved us.
        var assignedAt: Date
    }

    private let fileURL: URL

    /// - Parameter fileURL: defaults to
    ///   `<DuoStateDirectory.base>/com.duoupdater.app/echoed-request-fields.json`,
    ///   so a `duo verify` sweep pointed elsewhere by `DUO_STATE_DIR` keeps its
    ///   own cohorts out of the app's.
    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    static func defaultFileURL() -> URL {
        DuoStateDirectory.base
            .appendingPathComponent("com.duoupdater.app", isDirectory: true)
            .appendingPathComponent("echoed-request-fields.json")
    }

    /// Actor isolation alone does not span a network suspension or another
    /// process. Keep waiting cancellable and bounded by one request timeout.
    func withAssignment<T: Sendable>(_ operation: @Sendable () async -> T) async throws -> T {
        try Task.checkCancellation()
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(fileURL.appendingPathExtension("lock").path,
                      O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        // As with a failed record, a read-only state directory must not
        // prevent version checks.
        guard fd >= 0 else { return await operation() }
        defer { close(fd) }
        let deadline = ContinuousClock.now + .seconds(15)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK else { return await operation() }
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(25))
        }
        try Task.checkCancellation()
        return await operation()
    }

    /// What the service last assigned for this recipe, read from disk now.
    public func value(for recipeID: String) -> String? {
        Self.load(from: fileURL)[recipeID]?.value
    }

    /// Record what a reply assigned. An unchanged value writes nothing; an empty
    /// one removes the entry, which sends the empty value next time either way.
    public func record(_ value: String, for recipeID: String) {
        var entries = Self.load(from: fileURL)
        if value.isEmpty {
            guard entries.removeValue(forKey: recipeID) != nil else { return }
        } else {
            guard entries[recipeID]?.value != value else { return }
            entries[recipeID] = Entry(value: value, assignedAt: Date())
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Not fatal: the next request is then asked as a fresh client, which
            // is what every request was before this store existed.
            Log.source.error(
                "echoed-request-fields: could not write \(self.fileURL.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A corrupt or hand-edited file decodes to nothing: the next request is
    /// asked as a fresh client and the reply writes a good file back.
    private static func load(from url: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return [:] }
        return decoded
    }
}
