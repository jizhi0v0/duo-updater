import Foundation
import DuoUpdaterCore

/// What earlier passes proved about a copy's release channel.
///
/// A protocol rather than `ResolvedChannelStore.Snapshot` itself so the assembly
/// below can be exercised without a `resolved-channels.json` on disk: `Snapshot`
/// decodes a file and drops every entry whose path is not actually there
/// (`ResolvedChannelStore.load`), so a fixture would have to mint real bundles.
protocol ChannelProofSource {
    func provenChannel(for app: InstalledApp) -> ReleaseChannel?
}

extension ResolvedChannelStore.Snapshot: ChannelProofSource {
    func provenChannel(for app: InstalledApp) -> ReleaseChannel? {
        ResolvedChannelStore.provenChannelSnapshot(for: app, in: self)
    }
}

extension InstalledApp {
    /// Match the copy for display purposes only. Direct builds need the
    /// full scan identity, including recipe-specific Homebrew receipts.
    /// Store builds are identified by their distribution and build even
    /// before Spotlight supplies the optional product-page ID.
    func sharesSourceSection(with other: InstalledApp) -> Bool {
        guard isMASApp || isTestFlightApp else { return self == other }
        return path == other.path && bundleID == other.bundleID
            && isMASApp == other.isMASApp && isTestFlightApp == other.isTestFlightApp
            && isiOSAppOnMac == other.isiOSAppOnMac && isToolboxManaged == other.isToolboxManaged
            && shortVersion == other.shortVersion && buildVersion == other.buildVersion
            && vendorBuildVersion == other.vendorBuildVersion && vendorBuildDate == other.vendorBuildDate
            && releaseChannel == other.releaseChannel
    }

    // The scanner and TestFlight may report different copies with the same
    // bundle ID. Only the direct copy uses the vendor's channel preference.
    var usesDirectUpdateChannel: Bool { !isMASApp && !isTestFlightApp }

    var watchedChannelID: String? {
        guard usesDirectUpdateChannel, let id = bundleID?.lowercased(),
              ChannelBinding.boundBundleIDs.contains(id) else { return nil }
        return id
    }

    func wasRefused(_ need: FullDiskAccessNeed, in refused: [FullDiskAccessNeed: Set<String>]) -> Bool {
        let usesRead = need == .testFlight ? isTestFlightApp : usesDirectUpdateChannel
        return usesRead && refused[need]?.contains(bundleID ?? id) == true
    }
}

/// Builds the rows a disk scan produces: the ones nothing has checked yet, and
/// the merge of a fresh scan onto the rows already on screen.
///
/// Lives outside `AppListModel` because this is the code that has been got wrong
/// most often — four of the defects found reviewing the channel-store change were
/// here, each one compiling and each one passing `make test`, because
/// `App/project.yml` had no test target over it. It is a plain enum of static
/// functions with no UI, no `Preferences` and no `AppListModel` so that the test
/// target can compile this one file instead of the whole app.
///
/// Keep it that way: if this file ever needs SwiftUI or `AppListModel`, the test
/// target stops building — which is the intended failure, not an obstacle to
/// route around.
enum ScanRowAssembly {
    /// A row for a copy nothing has checked in this process.
    ///
    /// Not `UpdateResult(app:remote:status:)`: `provenChannel` has a default, so
    /// omitting it compiles, and for an app whose bundle cannot name its own
    /// channel (UTM) that field is the only thing holding the row's channel
    /// before — or after a failure, instead of — a check. A bare row repaints a
    /// Beta row as Stable and files its notes under the wrong cache key. Every
    /// site that needs an unchecked row goes through here so the omission has
    /// nowhere left to happen.
    static func unchecked(_ app: InstalledApp, proofs: some ChannelProofSource) -> UpdateResult {
        UpdateResult(
            app: app, remote: nil, status: .unknown,
            provenChannel: proofs.provenChannel(for: app))
    }

    static func unchecked(_ apps: [InstalledApp], proofs: some ChannelProofSource) -> [UpdateResult] {
        apps.map { unchecked($0, proofs: proofs) }
    }

    /// Merge a fresh disk scan onto the rows already on screen, carrying each
    /// app's prior status/remote forward (re-evaluated against the new on-disk
    /// version) so a rescan doesn't blank out what we already knew. Shared by
    /// `refreshLocal` (the network-free rescan) and the in-flight `performRefresh`
    /// (so the sidebar holds the menu bar's data instead of flashing `.unknown`
    /// rows during a re-check). Apps new since the last scan come in unchecked.
    static func merged(
        _ found: [InstalledApp], prior: [UpdateResult], proofs: some ChannelProofSource
    ) -> [UpdateResult] {
        let byID = Dictionary(prior.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return found.map { app -> UpdateResult in
            guard let was = byID[app.id] else { return unchecked(app, proofs: proofs) }
            // A rescan re-derives the row's VERDICT. It must not re-derive the
            // row's IDENTITY. `carriedForward` is in Core and has tests; a version
            // gate written at the call site covered `provenChannel` and missed
            // that the same claim also rides on the carried `remote`, so the rule
            // does not live here.
            func carrying(_ remote: RemoteVersion?, _ status: UpdateStatus) -> UpdateResult {
                was.carriedForward(
                    onto: app, remote: remote, status: status,
                    proven: proofs.provenChannel(for: app))
            }
            // Re-derive status from the cached remote against the fresh on-disk
            // version. With no remote (App Store / Toolbox / unknown) keep what we
            // had, just refreshed to the new bundle info.
            guard let remote = was.remote else {
                // Except a vendor's OS refusal on a copy that has since moved. The
                // refusal was only shown because the refused release was newer than
                // the copy then on disk (`UpdateChecker`); with no remote to re-ask
                // that against, a moved copy — the user installed the release, or
                // the app updated itself — would keep being told the vendor "won't
                // offer" a build it may now have. Back to unchecked until the next
                // check answers again.
                switch was.status {
                case .outsideOSWindow, .testFlightIncompatible:
                    if was.app.shortVersion != app.shortVersion || was.app.buildVersion != app.buildVersion {
                        return carrying(nil, .unknown)
                    }
                default: break
                }
                return carrying(nil, was.status)
            }
            // A Toolbox row can't be re-run through `evaluate` (its verdict is a
            // Toolbox build compare, not a compare against `shortVersion`), but it
            // must still settle when Toolbox installs the update itself between our
            // checks — otherwise the cached "update available" stands beside the
            // freshly-rescanned version, reading "262.132.21 → 262.132.21".
            if remote.sourceName == "Toolbox" {
                return carrying(remote, UpdateChecker.evaluateToolbox(
                    cached: was.status, installed: app, remote: remote))
            }
            // A TestFlight row settles the way a check would answer it
            // (`UpdateChecker.testFlightVerdict`), against the build the store named
            // as the latest. TestFlight installs its betas itself, between our
            // checks, and the kept verdict used to stand until the next full round:
            // an update offered that was already installed, or "up to date" beside
            // a copy TestFlight had moved past what its store knew (#478). A row
            // the check refused to bound has no remote and kept its status above.
            // The tester, sign-in and announcement signals are not read here; they
            // can only take a verdict away, and the next round reads them.
            if remote.sourceName == "TestFlight" {
                guard let build = remote.version else { return carrying(remote, was.status) }
                let verdict = UpdateChecker.testFlightVerdict(
                    installed: app, latestShortVersion: remote.shortVersion, latestBuild: build)
                return verdict == .testFlightManaged
                    ? carrying(nil, .testFlightManaged)
                    : carrying(remote, verdict)
            }
            return carrying(remote, UpdateChecker.evaluate(installed: app, remote: remote))
        }
    }

    /// Which of a round's apps to check, and which TestFlight rows to keep
    /// instead.
    ///
    /// The scheduler's silent tick, when Full Disk Access cannot be asked about,
    /// skips TestFlight's store by rule and has nothing to answer a TestFlight row
    /// with: the checker would consult an empty store and call every one of them
    /// "no cached build". Measured 2026-09-10 on a Mac checking every five minutes:
    /// a refresh the user asked for found the TestFlight updates, and the
    /// scheduler's next tick, with nothing else in between, published the same
    /// list minus exactly those rows. So in such a round they are not checked;
    /// they keep the row already on screen: the last check's verdict, which
    /// `merged` re-derived against the build that check read if the copy on disk
    /// has moved since (`keepsTestFlightRows`, from
    /// `RefreshIntent.keepsTestFlightVerdicts(fullDiskAccess:)`).
    ///
    /// Not a round without the grant: nothing can read the store then, so a kept
    /// verdict is one nothing will ever refresh. Those rows are checked, and say
    /// they cannot tell, as the release notes promise.
    ///
    /// A TestFlight app whose row holds no verdict has nothing to keep, so it is
    /// checked as before and says what an empty store lets it say. That is not the
    /// rare case it looks like: a cold launch's first round, and any app installed
    /// since the last one, both put this round's own unchecked placeholder
    /// (`unchecked`, `.unknown`) on screen before the check. Carrying that left a
    /// beta blank — "no source covers it" — until a round that reads TestFlight;
    /// observed 2026-09-10 on the first menu open after an install.
    ///
    /// `keepsPlaceholders` reverses that for a store read mid-rebuild
    /// (`TestFlightInventory.isRebuilding`), where blank is the better of the two
    /// answers. That store has not been told which builds exist, so checking the
    /// beta publishes "up to date" beside an available build — and once published it
    /// is a verdict, which every later round then keeps, including every round
    /// against a store that stays half built. Blank is replaced by the first read
    /// of a finished store.
    static func roundPlan(
        _ checkable: [InstalledApp], keepsTestFlightRows: Bool, keepsPlaceholders: Bool = false,
        onScreen: [UpdateResult]
    ) -> (check: [InstalledApp], carried: [UpdateResult]) {
        guard keepsTestFlightRows else { return (checkable, []) }
        let rows = Dictionary(onScreen.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var check: [InstalledApp] = []
        var carried: [UpdateResult] = []
        for app in checkable {
            if app.isTestFlightApp, let row = rows[app.id], keepsPlaceholders || row.status != .unknown {
                carried.append(row)
            } else {
                check.append(app)
            }
        }
        return (check, carried)
    }

    /// A per-row recheck, from the rows it was handed and a fresh scan of their
    /// bundles: the rows to put back, and which of them are TestFlight rows kept as
    /// they were rather than checked.
    ///
    /// A TestFlight row is answered from TestFlight's store and nothing else
    /// (`UpdateChecker`'s TestFlight branch), so checking one without reading the
    /// store answers it from an empty one: "no cached build", on a row that had a
    /// verdict. The recheck used to skip the read for every row, so Check Again on
    /// a beta took its verdict away — measured 2026-09-11, `retry done: Amp →
    /// testFlightManaged` 59 ms after the click, while the round 28s later read
    /// its build from the same store, unchanged in between.
    ///
    /// So this does what a round does, in the round's order. The scan is taken
    /// without the store. The store is read if any row is a TestFlight row — by its
    /// old tag or by the scan's, since a copy can become one between checks — and
    /// the grant allows it; `mayRead` is asked only then, because it probes the
    /// disk and an install's recheck never has such a row. The scan is retagged
    /// from what was read (`AppScanner.applyingTestFlightInventory`), since a
    /// wrapped iPhone/iPad beta can be recognized from the store alone (#456), and
    /// `check` is handed that store.
    ///
    /// When the read is allowed but does not come back open, the TestFlight rows
    /// are kept rather than answered from the empty store — the answer this exists
    /// to stop — as in a round that skips the store (`roundPlan`), and kept the way
    /// that round keeps them: re-derived against the scan (`merged`), so a build
    /// TestFlight has installed since is not still offered. Without the grant
    /// nothing is kept, since nothing will ever read the store to refresh a kept
    /// verdict; those rows are checked and say they cannot tell, as in a round
    /// without it.
    ///
    /// A store that opened mid-rebuild keeps them the same way: it has not yet been
    /// told which builds exist, so a beta with an update would read as current
    /// (`TestFlightInventory.isRebuilding`), placeholders included, for the reason
    /// `roundPlan` gives. This does not wait the rebuild out — a click should not
    /// hang on it — so the row stays as it was until something reads a finished
    /// store: the file watcher's re-check when TestFlight launched, or a later round.
    ///
    /// On the main actor so `read` and `check` run where their caller formed them:
    /// the app's are main-actor closures, and handing them to a nonisolated async
    /// function does not compile under Swift 6. The slow work still happens off the
    /// main thread, inside them.
    @MainActor static func recheck(
        _ rows: [UpdateResult], scanned: [InstalledApp],
        mayRead: @autoclosure () -> Bool,
        read: () async -> TestFlightInventory?,
        proofs: some ChannelProofSource,
        check: ([InstalledApp], TestFlightInventory) async -> [UpdateResult]
    ) async -> (rows: [UpdateResult], kept: [UpdateResult]) {
        let unread = TestFlightInventory(macRows: [], accessible: false)
        let hasTestFlightRow = rows.contains(where: \.app.isTestFlightApp)
            || scanned.contains(where: \.isTestFlightApp)
        let reads = hasTestFlightRow && mayRead()
        let opened = reads ? await read() : nil
        let store = opened.flatMap { $0.accessible ? $0 : nil } ?? unread
        let apps = store.accessible
            ? AppScanner.applyingTestFlightInventory(store, to: scanned) : scanned
        // Only a row that was a TestFlight row has a TestFlight verdict to keep. One
        // whose copy became a beta since carries another source's verdict, which
        // must not stand for a beta, so it is checked and says it cannot tell.
        let wereTestFlight = Set(rows.filter(\.app.isTestFlightApp).map(\.id))
        let plan = roundPlan(
            apps, keepsTestFlightRows: reads && (!store.accessible || store.isRebuilding),
            keepsPlaceholders: reads && store.accessible && store.isRebuilding,
            onScreen: merged(apps, prior: rows, proofs: proofs).filter { wereTestFlight.contains($0.id) })
        return (await check(plan.check, store) + plan.carried, plan.carried)
    }
}

/// Only a completed check can establish a section. A local rescan may carry
/// an old offer onto a different build, which isn't a check of that build.
struct CheckedSourceGroups {
    private var known: [String: (app: InstalledApp, group: UpdateSourceGroup)] = [:]

    mutating func record(_ row: UpdateResult) {
        if case .error = row.status, row.remote == nil {
            if known[row.id]?.app.sharesSourceSection(with: row.app) != true { known[row.id] = nil }
            return
        }
        let group = UpdateSourceGroup(row)
        known[row.id] = group == .other ? nil : (row.app, group)
    }

    mutating func retainCopies(in rows: [UpdateResult]) {
        guard !known.isEmpty else { return }
        var retained: [String: (app: InstalledApp, group: UpdateSourceGroup)] = [:]
        retained.reserveCapacity(known.count)
        for row in rows {
            if let entry = known[row.id], entry.app.sharesSourceSection(with: row.app) {
                retained[row.id] = entry
            }
        }
        known = retained
    }

    func group(for row: UpdateResult) -> UpdateSourceGroup {
        if case .error = row.status, row.remote == nil,
           let entry = known[row.id], entry.app.sharesSourceSection(with: row.app) {
            return entry.group
        }
        return UpdateSourceGroup(row)
    }
}
