import Foundation
import DuoUpdaterCore

// Download every installer a recipe or audited public feed resolves, and read it
// the way the install route does — `ArtifactInspection` — on a machine where none
// of the apps are installed.
//
// `duo verify` deliberately never downloads an installer, so a failure that only
// the bytes can show reaches no report: WorkBuddy CN's bundle id changed at 5.5.4
// and the sweep stayed green for three weeks (#1030). This is the other half.
// It is meant for a hosted runner, where the download costs nothing; it holds one
// archive per host in flight and deletes each as soon as it has been read.
//
// Identity history and issue streaks are persisted separately from `duo verify`.

public struct InstallVerifyOptions: Sendable {
    public init() {}
    public var only: [String] = []
    public var hostConcurrency = 3
    public var allowStaleBinary = false
    public var githubToken: String?
    public var jsonPath: URL?
    public var markdownPath: URL?
    /// Read and update what each installer was the first time it was seen
    /// (`InstallIdentities`). Without it every run is judged on its own.
    public var identitiesPath: URL?
    /// Read and update failure streaks and issue numbers, as `duo verify
    /// --baseline` does — a file of its own, since the two jobs run on
    /// different machines and each commits what it writes.
    public var baselinePath: URL?
    /// Write the results as `duo verify --report` does, for `duo reconcile`.
    public var findingsPath: URL?
    /// Download every installer, even one this run would skip as already read
    /// (`InstallVerify.skipsDownload`). Without `identitiesPath` and
    /// `baselinePath` there is nothing to skip against, and every run is full.
    /// With them, a run is also full whenever one is owed
    /// (`InstallVerify.fullPassOwed`).
    public var full = false
}

public enum InstallVerify {

    public enum Status: String, Codable, Sendable {
        /// Downloaded, every check that runs without an installed copy passed.
        case ok
        /// Downloaded and readable, but not what the recipe says it installs.
        case warn
        /// A gate refused it, or it could not be fetched or unpacked.
        case failed
        /// The recipe resolved no installer to download.
        case unresolved
        /// Never fetched — see `detail`.
        case skipped
    }

    public struct Item: Codable, Sendable {
        public var recipeID: String
        public var registry: String
        public var bundleID: String
        public var probeHost: String
        public var version: String?
        /// Scheme, host and path of the download URL — never its query, fragment
        /// or userinfo, which is where a signature or token sits (`displayURL`).
        /// The report is uploaded as a 90-day artifact from a public repository.
        public var url: String?
        /// SHA-256 of the whole URL (`InstallIdentities.digest(ofURL:)`): what
        /// the identity store keeps in its place, and what a later run compares.
        public var urlSHA256: String?
        public var finalHost: String?
        public var kind: String?
        public var status: Status
        public var stage: ArtifactInspection.Stage?
        public var detail: String?
        /// The status a server refused the download with, if that is why it failed.
        public var httpStatus: Int?
        /// Generic feed resolution has no duplicate finding in `duo verify`.
        public var resolutionIsInfra: Bool? = nil
        public var warnings: [String] = []
        public var notes: [String] = []
        public var bytes: Int64 = 0
        public var seconds: Double = 0
        public var identity: ArtifactInspection.Identity?
        public var packageTeamIdentifier: String?
        /// Report-only, never part of signing history or issue streaks.
        public var nestedApps: ArtifactInspection.NestedAppScan?
    }

    public struct Report: Codable, Sendable {
        public var generatedAt: Date
        public var seconds: Double
        public var bytes: Int64
        /// The least free space the scratch volume had when sampled — before
        /// each item, and again once its archive and unpacked app are both on
        /// disk, just before they are deleted. What decides how many downloads
        /// can safely be in flight.
        public var minimumFreeBytes: Int64?
        public var hostConcurrency: Int
        public var items: [Item]
    }

    /// What one recipe asks to be downloaded.
    struct Target: Sendable {
        let recipeID: String
        let registry: String
        let bundleID: String
        let probeHost: String
        let resolve: @Sendable () async -> ProbeOutcome
        /// What the last runs left for this recipe; nil on a full pass, which
        /// downloads whatever it resolves.
        var previous: Previous? = nil
        /// The `SUPublicEDKey` recorded for this recipe's installer, on every
        /// pass: for a download without a Team ID it is the key copies installed
        /// from it check their updates against (`sparkleKeyCheck`).
        var recordedSparkleKey: String? = nil
        var ownsResolutionFinding = false
    }

    struct Previous: Sendable {
        let recorded: InstallIdentities.Recorded?
        let baseline: Baseline.Entry?
    }

    /// Whether an installer can go undownloaded this run: the probe resolved
    /// the version and URL that the last download that was read had, and
    /// nothing has gone wrong with this recipe since.
    ///
    /// - No recorded identity (a new recipe, a reset entry, a package with no
    ///   identity to record): download.
    /// - Version or URL differs from the last one read: download. A recorded
    ///   identity that changed is never updated, so it keeps differing.
    /// - The last outcome was not clean — a warning or failure streak, an
    ///   unreachable streak, or an issue still open: download, or a fix would
    ///   never register and the issue would never close.
    /// - No baseline entry: nothing says the last outcome was clean, so
    ///   download.
    ///
    /// The full pass owed every `fullPassInterval` (or forced with `--full`) is
    /// what still catches an installer replaced under an unchanged version and
    /// URL.
    static func skipsDownload(
        version: String?, urlSHA256: String, previous: Previous, requiredSparkleBuild: String? = nil
    ) -> Bool {
        // A rolling archive can move to a new build while keeping its URL and
        // marketing version. The inventory only remembers the display version,
        // so it cannot establish continuity for a distinct offered build.
        if let requiredSparkleBuild, requiredSparkleBuild != version { return false }
        guard let recorded = previous.recorded, let entry = previous.baseline,
              let version, recorded.lastSeenVersion == version,
              recorded.lastSeenURLSHA256 == urlSHA256
        else { return false }
        let issueOpen = entry.issueNumber != nil && entry.closedAt == nil
        return entry.consecutiveActionable == 0 && entry.consecutiveInfra == 0 && !issueOpen
    }

    /// `url` as the report shows it: scheme, host and path. A download URL can
    /// carry a presigned signature or a token in its query (Raycast's R2 link,
    /// NetEase, QQ Music, WhatsApp did), or credentials in its userinfo.
    static func displayURL(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.host ?? "-"
        }
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.string ?? url.host ?? "-"
    }

    /// How long incremental runs may go without a full pass.
    static let fullPassInterval: TimeInterval = 7 * 24 * 60 * 60

    /// Whether this run must download everything because the last full pass
    /// that was kept (`InstallIdentities.lastFullPassAt`) is missing or older
    /// than `fullPassInterval`. Owed rather than scheduled: a full run whose
    /// state never reaches `main` — dropped, or not committed — leaves the stamp
    /// where it was, so the next run owes one still.
    static func fullPassOwed(lastFullPassAt: Date?, now: Date) -> Bool {
        guard let lastFullPassAt else { return true }
        return now.timeIntervalSince(lastFullPassAt) >= fullPassInterval
    }

    /// Record a full pass, but only one that looked at everything: a run that
    /// skipped unchanged installers, or one narrowed by `--only`, did not.
    /// Called only once every download is in, so a run that dies part-way
    /// records nothing.
    static func stampFullPass(
        _ store: inout InstallIdentities, incremental: Bool, only: [String], at date: Date
    ) {
        guard !incremental, only.isEmpty else { return }
        store.lastFullPassAt = date
    }

    /// Missing historical targets still produce findings, but they are not
    /// downloads left to do in the current inventory.
    static func finishPass(
        _ items: inout [Item], store: inout InstallIdentities,
        incremental: Bool, only: [String], at date: Date
    ) {
        for index in items.indices {
            compare(&items[index], with: &store, at: date)
        }
        stampFullPass(&store, incremental: incremental, only: only, at: date)
    }

    public static func run(_ options: InstallVerifyOptions) async -> Int32 {
        if case .stale(let reason) = SourceStamp.verdict() {
            guard options.allowStaleBinary else {
                die(SourceStamp.complaint(reason), code: 2)
            }
            print("\n  ⚠︎ \(reason).\n    Running anyway because --allow-stale-binary was passed.\n")
        }

        var token = options.githubToken
        if token == nil { token = await GitHubToken.resolve() }
        let github = GitHubReleasesSource(token: token)
        let vendor = VendorProbeSource()

        var identities: InstallIdentities?
        if let path = options.identitiesPath {
            do { identities = try InstallIdentities.load(from: path) } catch {
                die("""
                    could not read \(path.path): \(error)
                    Refusing to run: starting over would record today's installers as \
                    correct whatever they are. Restore the file from git.
                    """, code: 2)
            }
        }

        // Loaded here, before anything is downloaded: what it says about each
        // recipe's last outcome decides whether this run downloads it at all.
        let priorBaseline = options.baselinePath.map(Baseline.load)
        let tracked = identities != nil && priorBaseline != nil
        let owed = tracked
            && fullPassOwed(lastFullPassAt: identities?.lastFullPassAt, now: Date())
        let incremental = tracked && !options.full && !owed
        let mode: String
        if incremental {
            mode = "unchanged ones not downloaded"
        } else if options.full {
            mode = "full pass (--full)"
        } else if owed {
            let last = identities?.lastFullPassAt
                .map { $0.formatted(.iso8601.year().month().day()) } ?? "never"
            mode = "full pass (owed: last one \(last))"
        } else {
            mode = "full pass"
        }
        let previous: @Sendable (String) -> Previous? = { [identities] recipeID in
            guard incremental else { return nil }
            return Previous(
                recorded: identities?.entries[recipeID],
                baseline: priorBaseline?.entries[findingID(recipeID)])
        }

        var targets: [Target] = []
        var skipped: [Item] = []
        var selector = VerifyOptions()
        selector.only = options.only
        for recipe in Verify.filtered(VendorProbeRegistry.recipes, selector)
        where recipe.install != nil {
            let host = recipe.url.host ?? "-"
            if let reason = Verify.unsupportedHostReason(for: recipe) {
                skipped.append(Item(
                    recipeID: recipe.recipeID, registry: "vendor", bundleID: recipe.bundleID,
                    probeHost: host, status: .skipped, detail: reason))
                continue
            }
            // Never fetched by `duo verify` either: its URL, headers and body would
            // all flow into a report.
            if RegistrySecurity.isCredentialBearing(bundleID: recipe.bundleID) {
                skipped.append(Item(
                    recipeID: recipe.recipeID, registry: "vendor", bundleID: recipe.bundleID,
                    probeHost: host, status: .skipped, detail: "credential-bearing — never fetched"))
                continue
            }
            targets.append(Target(
                recipeID: recipe.recipeID, registry: "vendor", bundleID: recipe.bundleID,
                probeHost: host,
                resolve: { await vendor.probeDiagnostic(recipe) },
                previous: previous(recipe.recipeID),
                recordedSparkleKey: identities?.entries[recipe.recipeID]?.sparklePublicKey))
        }
        for rule in Verify.filtered(GitHubReleaseRegistry.rules, selector)
        where rule.installAssetPattern != nil {
            targets.append(Target(
                recipeID: rule.recipeID, registry: "github", bundleID: rule.bundleID,
                probeHost: "api.github.com",
                resolve: { await github.resolveDiagnostic(rule) },
                previous: previous(rule.recipeID),
                recordedSparkleKey: identities?.entries[rule.recipeID]?.sparklePublicKey))
        }
        targets += auditedTargets(
            only: options.only, previous: previous,
            recordedKeys: identities?.entries.compactMapValues(\.sparklePublicKey) ?? [:])
        guard !targets.isEmpty || !skipped.isEmpty else {
            die("nothing to verify — no recipe with an installer matches "
                + options.only.joined(separator: ", "), code: 2)
        }

        print("""

          duo verify-install
          \(targets.count) installers  (\(skipped.count) skipped)  \
        \(options.hostConcurrency) hosts at a time  \
        \(mode)
          ─────────────────────────────────────────────
        """)
        let feedTargets = targets.filter { $0.ownsResolutionFinding }
        print("  audited public feeds: \(feedTargets.count) selected of \(AuditedUpdateFeeds.entries.count); "
            + "\(AuditedUpdateFeeds.uncoveredRows.count) indexed rows and "
            + "\(AuditedUpdateFeeds.uncoveredTracks.count) tracks explicitly uncovered")

        let started = Date()
        let disk = FreeSpaceWatermark()
        await disk.sample()
        let inspected = await byHost(targets, concurrency: options.hostConcurrency) { target in
            await disk.sample()
            let item = await verify(target, disk: disk)
            print(line(item))
            return item
        }
        var items = (inspected + skipped).sorted { $0.recipeID < $1.recipeID }
        // Never discard trust history because a target vanished from the
        // compiled inventory. Surface the exact missing IDs until a reviewer
        // explicitly retires their persisted identity/baseline entries.
        items += missingInventoryItems(
            identityIDs: Set(identities?.entries.keys.map { $0 } ?? []),
            baselineIDs: Set(priorBaseline?.entries.keys.map { $0 } ?? []),
            live: liveRecipeIDs(), only: options.only)
        if var store = identities, let path = options.identitiesPath {
            finishPass(&items, store: &store, incremental: incremental, only: options.only, at: Date())
            // Each item's line went out as it finished; identity is judged only
            // once every download is in, so its verdict needs its own lines.
            let changed = items.filter { $0.warnings.contains { $0.hasPrefix("identityChanged:") } }
            if !changed.isEmpty {
                print("\n  identity changes since first seen:")
                for item in changed { print(line(item)) }
            }
            do { try store.save(to: path) } catch {
                die("could not write \(path.path): \(error.localizedDescription)", code: 2)
            }
        }
        if options.baselinePath != nil || options.findingsPath != nil {
            var baseline = priorBaseline ?? Baseline()
            let findings = items.map(finding)
            for finding in findings { _ = baseline.reconcile(finding) }
            baseline.updatedAt = Date()
            // Retiring a source is explicit: preserve issue IDs and trust
            // history even when a catalog/registry edit removes its target.
            do {
                if let path = options.baselinePath { try baseline.save(to: path) }
                if let path = options.findingsPath { try DuoKit.Report.json(findings, to: path) }
            } catch {
                die("could not write the baseline or findings: \(error.localizedDescription)", code: 2)
            }
        }
        let report = Report(
            generatedAt: Date(), seconds: Date().timeIntervalSince(started),
            bytes: items.reduce(0) { $0 + $1.bytes },
            minimumFreeBytes: await disk.minimum, hostConcurrency: options.hostConcurrency,
            items: items)

        let summary = summaryText(report)
        print(summary)
        if let path = options.jsonPath {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            do { try encoder.encode(report).write(to: path) } catch {
                die("could not write \(path.path): \(error.localizedDescription)", code: 2)
            }
        }
        if let path = options.markdownPath {
            do { try markdown(report).write(to: path, atomically: true, encoding: .utf8) } catch {
                die("could not write \(path.path): \(error.localizedDescription)", code: 2)
            }
        }
        return items.contains { $0.status == .failed || $0.status == .warn } ? 1 : 0
    }

    // MARK: - one installer

    static func verify(_ target: Target, disk: FreeSpaceWatermark) async -> Item {
        let started = Date()
        var item = await inspect(target, disk: disk)
        item.seconds = Date().timeIntervalSince(started)
        return item
    }

    private static func inspect(_ target: Target, disk: FreeSpaceWatermark) async -> Item {
        var item = Item(
            recipeID: target.recipeID, registry: target.registry, bundleID: target.bundleID,
            probeHost: target.probeHost, status: .unresolved)

        let outcome = await target.resolve()
        guard let remote = outcome.remote else {
            item.detail = outcome.failure.map { "\($0.kind): \($0.detail)" } ?? "the probe answered nothing"
            applyResolutionFailure(outcome, target: target, to: &item)
            return item
        }
        item.version = remote.displayVersion
        item.kind = remote.vendorInstallerKind.map { "\($0)" }
        guard let url = remote.downloadURL,
              remote.vendorInstallerKind != nil || target.registry == "sparkle" else {
            let said = outcome.warnings.map(\.display)
            item.detail = said.isEmpty ? "the probe resolved no installer" : said.joined(separator: "; ")
            applyResolutionFailure(outcome, target: target, to: &item)
            return item
        }
        item.url = displayURL(url)
        item.urlSHA256 = InstallIdentities.digest(ofURL: url.absoluteString)
        if let previous = target.previous,
           skipsDownload(version: item.version, urlSHA256: InstallIdentities.digest(ofURL: url.absoluteString),
                         previous: previous,
                         requiredSparkleBuild: remote.requiresMatchingSparkleBuild ? (remote.version ?? "") : nil) {
            item.status = .skipped
            item.detail = "unchanged since "
                + (previous.recorded?.lastSeenAt.formatted(.iso8601.year().month().day()) ?? "?")
                + ": same version and URL, last outcome clean — not downloaded"
            return item
        }

        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "duo-verify-install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workDir) }
        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        } catch {
            item.status = .failed
            item.detail = "could not create a scratch directory: \(error.localizedDescription)"
            return item
        }

        let bundleName = target.bundleID.split(separator: ".").last.map(String.init) ?? "App"
        let inspection = await ArtifactInspection.inspect(
            remote, bundleName: bundleName, workDir: workDir,
            sparklePublicKey: target.registry == "sparkle" ? target.recordedSparkleKey : nil,
            expectedBundleID: target.bundleID)
        // Here, not after returning: the archive and the unpacked app are both
        // still in `workDir`, and the `defer` above deletes them on the way out.
        await disk.sample()
        switch inspection {
        case .failure(let failure):
            item.status = .failed
            item.stage = failure.stage
            item.detail = failure.message
            item.bytes = failure.bytes
            item.httpStatus = failure.httpStatus
        case .success(let inspected):
            item.kind = "\(inspected.kind)"
            item.bytes = inspected.bytes
            item.finalHost = inspected.finalHost
            item.identity = inspected.identity
            item.packageTeamIdentifier = inspected.packageTeamIdentifier
            item.nestedApps = inspected.nestedApps
            item.notes = inspected.notes
            if inspected.sparkleSignatureVerified {
                item.notes.append("sparkleArchiveSignatureVerified: the full archive verifies against "
                    + "the previously recorded or audited public key")
            }
            // The installer read fine, but it is an older release's: newer ones
            // carry none the rule matches — renamed (PrintCraft, #1087) or absent.
            let renamed = outcome.warnings
                .filter { ProbeWarning.installPatternKinds.contains($0.kind) }
                .map(\.display)
            item.warnings = inspected.warnings + renamed + warnings(
                identity: inspected.identity, remote: remote, recipeBundleID: target.bundleID,
                sparkleSignatureVerified: inspected.sparkleSignatureVerified)
            item.notes += notes(identity: inspected.identity, remote: remote)
            if target.registry != "sparkle", let check = await sparkleKeyCheck(
                identity: inspected.identity, recordedKey: target.recordedSparkleKey,
                bundleID: target.bundleID) {
                let verdict = sparkleKeyVerdict(check)
                item.warnings += verdict.warnings
                item.notes += verdict.notes
            }
            item.status = item.warnings.isEmpty ? .ok : .warn
        }
        return item
    }

    // MARK: - The update key of an app without a Team ID

    /// What `sparkleKeyCheck` came back with: the feed could not be read, or its
    /// newest item was checked.
    enum SparkleKeyAnswer: Sendable, Equatable {
        case feedUnreadable(String)
        case checked(UpdateKeyCheck)
    }

    /// For a download with no Team ID that carries a Sparkle feed, the update key
    /// is the only thing a one-click of a copy installed from it is checked
    /// against (`SparkleInstaller`'s key-only route). So: read that feed through
    /// `SparkleAppcastSource`, and verify its newest item's smallest signed file
    /// against the key recorded for this recipe — the bundle's own on a first
    /// sighting. Nil when the download has a Team ID, no feed or no key: the
    /// route does not apply.
    static func sparkleKeyCheck(
        identity: ArtifactInspection.Identity?, recordedKey: String?, bundleID: String
    ) async -> SparkleKeyAnswer? {
        guard let identity, identity.teamIdentifier == nil,
              let feed = identity.sparkleFeedURL.flatMap(URL.init(string:)),
              let key = recordedKey ?? identity.sparklePublicKey, !key.isEmpty
        else { return nil }
        let source = SparkleAppcastSource()
        // A copy as the source sees one: the version only decides `status`,
        // which is not read here.
        let app = InstalledApp(
            name: bundleID, bundleID: bundleID, shortVersion: "0", buildVersion: "0",
            path: URL(fileURLWithPath: "/nonexistent/\(bundleID).app"), isMASApp: false,
            sparkleFeedURL: feed, sparkleEdPublicKey: key)
        let remote: RemoteVersion
        do {
            guard let answered = try await source.latestVersion(for: app) else {
                return .feedUnreadable("\(feed.host ?? feed.absoluteString) answered no item")
            }
            remote = answered
        } catch {
            return .feedUnreadable("\(feed.host ?? feed.absoluteString): \(error.localizedDescription)")
        }
        return .checked(await source.checkKey(remote, publicKey: key))
    }

    /// The decision half, offline. A key that does not verify, or a feed that
    /// stopped signing, ends every one-click of the app — and its own Sparkle
    /// refuses the same update — so both are warnings. Everything that says
    /// nothing about the key (unreachable, too large, no feed answer) is a note.
    static func sparkleKeyVerdict(_ answer: SparkleKeyAnswer) -> (warnings: [String], notes: [String]) {
        switch answer {
        case .feedUnreadable(let detail):
            return ([], ["sparkleKeyNotChecked: the feed could not be read (\(detail))"])
        case .checked(.verified(let file, let bytes)):
            return ([], ["sparkleKeyVerified: \(file.lastPathComponent) (\(bytes) B) verifies against the update key"])
        case .checked(.invalid(let file)):
            return (["sparkleKeyMismatch: \(file.lastPathComponent), the feed's newest signed file, does not "
                + "verify against the update key recorded for this app — it has no Team ID, so every "
                + "one-click is refused, and its own Sparkle refuses the update too"], [])
        case .checked(.noSignedFile):
            return (["sparkleUnsigned: the feed's newest item carries no EdDSA signature — the app has "
                + "no Team ID, so every one-click is refused"], [])
        case .checked(.tooLarge(let file, let bytes)):
            return ([], ["sparkleKeyNotChecked: \(file.lastPathComponent) is \(megabytes(bytes)), "
                + "more than the check downloads"])
        case .checked(.unreachable(let file, let detail)):
            return ([], ["sparkleKeyNotChecked: \(file.lastPathComponent) could not be fetched (\(detail))"])
        }
    }

    /// Hold one item's download against what was recorded for its recipe. Only
    /// a download that was read counts: a failed or unresolved one says nothing
    /// about the vendor's identity, and must neither record nor clear anything.
    static func compare(_ item: inout Item, with store: inout InstallIdentities, at date: Date) {
        // A newly catalogued feed already has an audited key. If its first
        // archive fails that key, recording the package's replacement key here
        // would make the second sweep trust it and clear the warning before
        // the baseline's reporting threshold. Leave the first sighting
        // unrecorded until continuity is restored or explicitly reviewed.
        if store.entries[item.recipeID] == nil,
           item.warnings.contains(where: {
               $0.hasPrefix("sparkleArchiveSignatureChanged:")
                   || $0.hasPrefix("sparkleKeyOnlyIdentityInvalid:")
                   || $0.hasPrefix("sparkleUpdateKeyRemoved:")
           }) {
            item.notes.append("identityNotRecorded: the first archive failed its Sparkle anchor or payload identity checks")
            return
        }
        guard item.status == .ok || item.status == .warn,
              let observed = InstallIdentities.observed(
                  identity: item.identity, packageTeamIdentifier: item.packageTeamIdentifier,
                  version: item.version, urlSHA256: item.urlSHA256, at: date)
        else { return }
        let changes = store.record(item.recipeID, observed)
        guard !changes.isEmpty else { return }
        let recorded = store.entries[item.recipeID]
        let since = recorded.map {
            " (recorded at \($0.lastSeenVersion ?? "?"), \($0.lastSeenAt.formatted(.iso8601.year().month().day())))"
        } ?? ""
        item.warnings.append("identityChanged: " + changes.joined(separator: "; ") + since
            + keyOnlyConsequence(recorded: recorded, changes: changes))
        item.status = .warn
    }

    /// What an `identityChanged` means for an app with no Team ID whose recorded
    /// Sparkle key changed (not a first key: `none → key` is an adoption, which a
    /// reviewer accepts after checking the key against the vendor's own repo).
    /// The key is that app's only anchor, but the install path never reads this
    /// file: what a copy accepts depends on which key signed the update, which
    /// `sparkleKeyCheck` reports, not on whether the change is accepted here.
    static func keyOnlyConsequence(recorded: InstallIdentities.Recorded?, changes: [String]) -> String {
        guard let recorded, recorded.teamIdentifier == nil, recorded.sparklePublicKey != nil,
              changes.contains(where: { $0.hasPrefix("Sparkle key ") })
        else { return "" }
        return " — this app has no Team ID, so its update key is the only thing a one-click checks, "
            + "against the key in each installed copy (not this file): DuoUpdater refuses an update "
            + "signed with the new key for copies carrying the old one (an ad-hoc copy's own Sparkle "
            + "refuses it too; one signed with its own certificate may still take it through its own "
            + "updater), and one signed with the old key that ships the new one is an ordinary "
            + "rotation. Accepting the new key here changes neither"
    }

    /// This command's id for a recipe in `Baseline` and on an issue. Namespaced
    /// like every registry's, so it cannot share a streak or an issue with the
    /// sweep's own finding for the same recipe.
    static func findingID(_ recipeID: String) -> String { "install:" + recipeID }

    /// An item as `Baseline` and `Reconcile` read a finding.
    ///
    /// - A download that stopped at the network is `infra`: a vendor CDN that
    ///   drops a long transfer from a US data centre (Baidu Netdisk, run
    ///   37876975684: "The network connection was lost" after 252 MB) is not a
    ///   broken recipe, and only a run of them is news. So is a 5xx, a 408 and a
    ///   429 — the server is there and may answer next time.
    /// - A download the server refused (any other 4xx — the asset was deleted or
    ///   renamed) is `broken`: waiting out the infra window would take days and
    ///   then file it as an unreachable host, which it is not.
    /// - A response with invalid content (such as an HTML landing page), or a
    ///   gate that refused the bytes — digest, unpacking, signature — is
    ///   `broken`.
    /// - Unresolved is `skipped`: resolving the installer is `duo verify`'s
    ///   finding to file, and filing it here as well would open a second issue.
    /// - No version: `Baseline` would hold it to the last one and repeat the
    ///   sweep's own "went backwards" check under a second id.
    /// - Not the install-pattern warnings (`ProbeWarning.installPatternKinds`):
    ///   they come from resolving the installer, which the sweep reports under
    ///   its own id — kept, they would file each one twice. The report still
    ///   shows them.
    static func finding(_ item: Item) -> Finding {
        let warnings = item.warnings.filter { warning in
            !ProbeWarning.installPatternKinds.contains { warning.hasPrefix($0 + ":") }
        }
        let status: FindingStatus
        switch item.status {
        case .ok: status = .ok
        case .warn: status = warnings.isEmpty ? .ok : .warn
        case .failed:
            if item.stage == .resolve {
                status = item.resolutionIsInfra == true ? .infra : .broken
            } else {
                status = item.stage == .download && !isRefusal(item.httpStatus) ? .infra : .broken
            }
        case .unresolved, .skipped: status = .skipped
        }
        let host = item.finalHost ?? item.url.flatMap { URL(string: $0)?.host } ?? item.probeHost
        return Finding(
            recipeID: findingID(item.recipeID), registry: .install, bundleID: item.bundleID,
            channel: "-", status: status,
            failureKind: item.stage.map { "install.\($0.rawValue)" },
            failureDetail: item.status == .failed ? item.detail : nil,
            warnings: warnings, endpointHost: host,
            elapsedMs: Int(item.seconds * 1000))
    }

    /// A status that says the request itself is wrong rather than the moment.
    static func isRefusal(_ status: Int?) -> Bool {
        guard let status else { return false }
        return (400..<500).contains(status) && status != 408 && status != 429
    }

    /// Every recipe this command could download, whatever `--only` says — what
    /// the identity store keeps entries for.
    static func liveRecipeIDs() -> Set<String> {
        Set(VendorProbeRegistry.recipes.filter { $0.install != nil }.map(\.recipeID)
            + GitHubReleaseRegistry.rules.filter { $0.installAssetPattern != nil }.map(\.recipeID)
            + AuditedUpdateFeeds.entries.map(\.recipeID))
    }

    /// What an installed copy's gates would refuse, judged from the download
    /// alone.
    static func warnings(
        identity: ArtifactInspection.Identity?, remote: RemoteVersion, recipeBundleID: String,
        sparkleSignatureVerified: Bool = false
    ) -> [String] {
        guard let identity else { return [] }
        var out: [String] = []
        // Recipes are keyed by the bundle id an installed copy reports, so a
        // download that carries another one is either a vendor rename (#1030) or
        // a recipe resolving some other product's installer. Gate 4 refuses both.
        let downloaded = identity.bundleIdentifier ?? identity.signedIdentifier
        let expected = remote.vendorInstallerApp?.bundleIdentifier ?? recipeBundleID
        if let downloaded, downloaded != expected {
            out.append("bundleIDMismatch: the download is \(downloaded), expected \(expected)")
        }
        // Gate 3 refuses a download without a Team unless the route is digest-only.
        if identity.teamIdentifier == nil, remote.installTrust == .developerID,
           !sparkleSignatureVerified {
            out.append("noTeamIdentifier: the download is not Developer ID signed")
        }
        if identity.teamIdentifier == nil, sparkleSignatureVerified {
            // The archive key alone is insufficient on production's key-only
            // route: the new app must retain an update key and both its plist
            // and code-signing identifier must name this exact product.
            if identity.sparklePublicKey?.isEmpty != false {
                out.append("sparkleUpdateKeyRemoved: the no-Team payload contains no update key — "
                    + "existing copies refuse it even though the archive signature verifies")
            }
            if identity.bundleIdentifier != recipeBundleID || identity.signedIdentifier != recipeBundleID {
                out.append("sparkleKeyOnlyIdentityInvalid: the no-Team payload's plist and signed "
                    + "identifiers must both match \(recipeBundleID)")
            }
        }
        return out
    }

    /// Worth reading but not, on its own, a fault.
    static func notes(identity: ArtifactInspection.Identity?, remote: RemoteVersion) -> [String] {
        guard let identity, let probed = remote.shortVersion, let bundled = identity.shortVersion,
              probed != bundled else { return [] }
        return ["versionDiffers: the probe said \(probed), the bundle says \(bundled)"]
    }

    // MARK: - plumbing

    /// One installer at a time per host, up to `concurrency` hosts at once —
    /// the same politeness as `Verify.byHost`, and the same bound on how many
    /// archives sit on disk together.
    static func byHost(
        _ targets: [Target], concurrency: Int,
        work: @escaping @Sendable (Target) async -> Item
    ) async -> [Item] {
        let groups = Dictionary(grouping: targets, by: \.probeHost).values
            .sorted { $0[0].probeHost < $1[0].probeHost }
        var items: [Item] = []
        var next = 0
        await withTaskGroup(of: [Item].self) { group in
            func addNext() {
                guard next < groups.count else { return }
                let batch = groups[next]
                next += 1
                group.addTask {
                    var out: [Item] = []
                    for target in batch { out.append(await work(target)) }
                    return out
                }
            }
            for _ in 0..<min(max(1, concurrency), groups.count) { addNext() }
            for await produced in group {
                items.append(contentsOf: produced)
                addNext()
            }
        }
        return items
    }

    actor FreeSpaceWatermark {
        private(set) var minimum: Int64?
        func sample() {
            // Asked of the file system each time: a `URL`'s resource values are
            // cached on the value, and a fresh read is the whole point here.
            guard let attributes = try? FileManager.default.attributesOfFileSystem(
                      forPath: NSTemporaryDirectory()),
                  let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value
            else { return }
            minimum = min(minimum ?? free, free)
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }

    static func line(_ item: Item) -> String {
        let mark: String
        switch item.status {
        case .ok: mark = "✓"
        case .warn: mark = "⚠"
        case .failed: mark = "✗"
        case .unresolved: mark = "?"
        case .skipped: mark = "-"
        }
        var parts = ["  \(mark) \(item.recipeID)"]
        if let version = item.version { parts.append(version) }
        if item.bytes > 0 { parts.append(megabytes(item.bytes)) }
        parts.append(String(format: "%.0fs", item.seconds))
        if let identity = item.identity {
            parts.append("\(identity.bundleIdentifier ?? "?") / \(identity.teamIdentifier ?? "no team")")
        } else if let team = item.packageTeamIdentifier {
            parts.append("pkg / \(team)")
        }
        var out = parts.joined(separator: "  ")
        if let stage = item.stage { out += "\n      \(stage.rawValue): \(item.detail ?? "")" }
        else if let detail = item.detail { out += "\n      \(detail)" }
        for warning in item.warnings { out += "\n      \(warning)" }
        return out
    }

    static func counts(_ report: Report) -> [(Status, Int)] {
        [Status.ok, .warn, .failed, .unresolved, .skipped].map { status in
            (status, report.items.filter { $0.status == status }.count)
        }
    }

    static func summaryText(_ report: Report) -> String {
        let tally = counts(report).map { "\($0.0.rawValue) \($0.1)" }.joined(separator: "  ")
        let disk = report.minimumFreeBytes.map { "  lowest free disk \(megabytes($0))" } ?? ""
        return """

          ─────────────────────────────────────────────
          \(tally)
          \(megabytes(report.bytes)) in \(String(format: "%.0f", report.seconds))s\(disk)
        """
    }

    static func markdown(_ report: Report) -> String {
        var out = "## duo verify-install\n\n"
        out += counts(report).map { "**\($0.0.rawValue)** \($0.1)" }.joined(separator: " · ")
        out += "\n\n\(megabytes(report.bytes)) downloaded in \(String(format: "%.0f", report.seconds)) s"
        out += ", \(report.hostConcurrency) hosts at a time"
        if let free = report.minimumFreeBytes { out += ", lowest free disk \(megabytes(free))" }
        out += "\n\n"
        // Not the installers left undownloaded because nothing changed — on most
        // runs that is nearly all of them, and the tally above counts them.
        let flagged = report.items.filter {
            $0.status != .ok && !($0.status == .skipped && $0.url != nil)
        }
        if !flagged.isEmpty {
            out += "| recipe | status | stage | detail |\n|---|---|---|---|\n"
            for item in flagged {
                let detail = ([item.detail].compactMap { $0 } + item.warnings + item.notes)
                    .joined(separator: "; ")
                    .replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "\n", with: " ")
                out += "| `\(item.recipeID)` | \(item.status.rawValue) | \(item.stage?.rawValue ?? "") | \(detail) |\n"
            }
            out += "\n"
        }
        let review = report.items.compactMap { item -> String? in
            guard let scan = item.nestedApps, scan.candidates > 0 || !scan.complete else { return nil }
            let count = scan.complete ? String(scan.candidates) : "incomplete (found \(scan.candidates))"
            return "| `\(item.recipeID)` | \(count) |"
        }
        if !review.isEmpty {
            out += "### Nested apps to review\n\n"
            out += "Static directory hints from app payloads inspected this run. "
                + "Skipped downloads are unexamined. Check whether helpers run independently before changing update policy.\n\n"
            out += "| recipe | candidate app directories |\n|---|---|\n"
            out += review.joined(separator: "\n") + "\n\n"
        }
        let largest = report.items.sorted { $0.bytes > $1.bytes }.prefix(10).filter { $0.bytes > 0 }
        if !largest.isEmpty {
            out += "### Largest\n\n| recipe | size | time |\n|---|---|---|\n"
            for item in largest {
                out += "| `\(item.recipeID)` | \(megabytes(item.bytes)) | \(String(format: "%.0f", item.seconds)) s |\n"
            }
        }
        return out
    }
}
