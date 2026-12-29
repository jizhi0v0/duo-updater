import Foundation
import Observation
import AppKit
import CryptoKit
import DuoUpdaterCore

/// What kind of volume a backup disk sits on, measured rather than assumed —
/// the backup destination picker used to draw every disk as an external drive,
/// which was wrong the moment a network share or (in principle) the boot
/// volume itself could be a destination.
///
/// `volumeIsRemovable` is not the test for `.external`: measured false for a
/// real external USB SSD. `volumeIsInternal` is what actually separates the
/// boot disk from one that was plugged in, and `volumeIsLocal` catches a
/// network share, which is neither.
enum BackupVolumeKind: Sendable {
    case internalDisk, external, network
}

/// How to draw one disk in the destination picker: the real per-volume icon
/// when one could be resolved (live or cached), and the volume kind for
/// picking a sensible symbol when it could not.
///
/// Not `Sendable` — `NSImage` isn't (see `ImageMemoryCache`'s own doc comment)
/// — so this is only ever built on the main actor, after the PNG bytes that
/// back it have already crossed from the detached task that fetched them.
struct BackupDiskAppearance {
    let icon: NSImage?
    let kind: BackupVolumeKind
}

/// Identity for one rendered changelog in the workbench. Some apps share a
/// bundle id across channels (Thunderbird Stable/ESR/Beta), and templated
/// recipes fetch per-version pages, so bundle id alone is not enough.
struct ChangelogCacheKey: Hashable {
    // LINT.IfChange(changelog-key)
    let bundleID: String
    let channel: ReleaseChannel
    let version: String?
    /// `ChangelogRecipeSelection.feedPage(for:recipe:)`: nil for every recipe with
    /// a fixed source. A feed-resolved page carries the reader's language, so the
    /// same version can be two different sets of notes (#557).
    let feedPage: URL?
    // LINT.ThenChange(DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogDiskCache.swift:changelog-key)
}

/// Owns the scanned app list, their update status, and in-flight installs.
@MainActor
@Observable
final class AppListModel {
    var appSearchText = ""
    var appFilters: Set<AppFacet> = []
    /// Either picker also changes the visible workbench list. A closing
    /// popover must only end its own presentation.
    var openAppFilterPickers: Set<UUID> = []

    private(set) var results: [UpdateResult] = [] {
        // Drop (or, for `pathFacts`, re-observe) the derived memos whenever the
        // list itself is replaced. This is the *only* thing that invalidates them,
        // which is what lets their getters be a bare lookup: any change to an app —
        // its path moving to a location with different permissions, or the
        // permissions changing under an identical path — arrives as a write here,
        // and staleness is bounded to one scan cycle, the same window every other
        // derived fact in this model lives in.
        didSet {
            cachedHiddenCasks = nil
            checkedSourceGroups.retainCopies(in: results)
            resultsGeneration &+= 1
            reobservePathFacts()
            orphanedStoreCopiesCache = nil
            pruneSettledInstallErrors()
            pruneRestoreWarnings()
            pruneRetractedNotes()
            // A bundle swapped under an unchanged path by anything but our own
            // install (the CLI, a vendor updater, Finder) shows up here first.
            AppIconCache.revalidate(results.map(\.app.path.path))
        }
    }

    /// Bumped by every write to `results`, element writes included. Lets work done
    /// off the main actor against a snapshot of `results` tell, once back, whether
    /// the rows it read are still the rows on screen — without comparing them; and
    /// lets the workbench keep its sorted lists between passes the same way.
    @ObservationIgnored private(set) var resultsGeneration = 0

    /// Drop the install errors that no longer describe anything real. Hung off the
    /// same write that invalidates the memos above because that is the one place
    /// every re-derivation of a row arrives — a scan, a check, a single-row
    /// refresh — and an error has to stop being shown the moment its row settles,
    /// whichever of those settled it.
    ///
    /// Nothing else clears one: every `installErrors` write site is the start of
    /// another action on that row, so before this a refused install left its red
    /// line under a row that had since gone "up to date ✓" and kept it there
    /// through every rescan until the app was relaunched. `UpdatePolicy` owns
    /// which rows count as settled (and, importantly, which do not).
    private func pruneSettledInstallErrors() {
        let hadErrors = !installErrors.isEmpty
        // A failed staged relaunch's line has its own, exact retraction
        // (`retractLandedRelaunchFailures`); `.upToDate` is not evidence about it.
        let ownRetraction = Set(installErrors.keys.filter {
            stagedRelaunchFailures[$0]?.message == installErrors[$0]
        })
        // On a copy, so a pass that settles nothing writes nothing observed.
        var errors = installErrors
        UpdatePolicy.pruneInstallErrors(
            &errors, failedRestores: &failedRestores, exempt: ownRetraction,
            results: results, installing: Set(installing.keys))
        // A still-actionable update may now belong to another build or copy.
        for (id, retry) in nestedInstallRetries where !results.contains(where: retry.matches) {
            errors[id] = nil
        }
        if errors != installErrors { installErrors = errors }
        guard hadErrors else { return }
        retractLandedRelaunchFailures()
    }

    /// Take down the "didn't apply" lines whose update has since landed (or whose
    /// app is gone), and forget registrations some other writer has already
    /// replaced. The decision is `StagedRelaunchFailure.retractable` in Core.
    private func retractLandedRelaunchFailures() {
        guard !stagedRelaunchFailures.isEmpty else { return }
        let installed = Dictionary(
            results.map { ($0.id, $0.app.versionSide) }, uniquingKeysWith: { first, _ in first })
        for id in StagedRelaunchFailure.retractable(
            stagedRelaunchFailures, errors: installErrors, installed: installed
        ) {
            installErrors[id] = nil
        }
        stagedRelaunchFailures = stagedRelaunchFailures.filter {
            installErrors[$0.key] == $0.value.message
        }
    }

    private func showsRestoredDoubaoBuild(_ build: String, for id: String) -> Bool {
        results.contains {
            $0.id == id && $0.app.bundleID == AppScanner.doubaoImeBundleID && $0.app.buildVersion == build
        }
    }

    // A settled row still needs the warning. A different build at the same
    // path does not. Leave any subsequent writer's note alone.
    private func pruneRestoreWarnings() {
        for (id, warning) in restoreWarnings {
            if installNotes[id] == warning.text {
                if showsRestoredDoubaoBuild(warning.build, for: id) { continue }
                installNotes[id] = nil
            }
            restoreWarnings[id] = nil
        }
    }

    /// The notes half of the same problem. `installNotes` renders in the same
    /// place in the row as the error and went stale the same way: "brought it to
    /// the front so its own updater applies the update" outlived the hand-off it
    /// described, because the only thing that ever took it down was the *next*
    /// action on that row.
    ///
    /// Only the in-flight notes are eligible — `inFlightNotes` says which, and its
    /// doc says what it deliberately leaves out — and only while they are still
    /// the text on screen. `backupCurrent`'s "applied without a rollback point" is
    /// never registered: it describes the install that just finished, so a settled
    /// row is when it starts to matter, not when it stops.
    ///
    /// The second pass is housekeeping, not policy: a registration whose note some
    /// other writer has already replaced can never be acted on again, and leaving
    /// it would let the registry outlive every text in it.
    private func pruneRetractedNotes() {
        guard !inFlightNotes.isEmpty else { return }
        // Only a Relaunch note waits on staging. An unrelated installer note
        // must still settle even if the app has staged another update meanwhile.
        let waitingOnStaging = pendingSelfUpdate.filter { id, _ in
            guard let note = inFlightNotes[id] else { return false }
            return restartWontQuitNotes[id] == note
        }
        for id in UpdatePolicy.retractableNoteIDs(
            notes: installNotes, writtenByUs: inFlightNotes,
            results: results, installing: Set(installing.keys), stagedSelfUpdates: waitingOnStaging
        ) {
            if let revert = relaunchRevertNotes[id], installNotes[id] == revert.busy.text {
                // Same moment as the disk, not as the row: one `Info.plist` read,
                // only for a revert note the settle rule wants down.
                guard !RelaunchRecheck.revertStillOnDisk(
                    expected: revert.expected, disk: RelaunchRecheck.read(revert.bundle)) else { continue }
                relaunchRevertNotes[id] = nil
                restoreCoveredNote(revert.busy, id)
            } else {
                installNotes[id] = nil
            }
        }
        // While an update is still pending, its replacement offer may add
        // or remove a mandatory migration. A running-app handoff must never
        // keep suggesting direct installation across that change.
        for (id, handoff) in selfUpdaterHandoffs {
            guard inFlightNotes[id] == handoff.note, installNotes[id] == handoff.note,
                  let row = results.first(where: { $0.id == id }) else { continue }
            // A different application can take over the same path before the next scan.
            guard row.app.bundleID == handoff.bundleID else {
                installNotes[id] = nil
                continue
            }
            guard row.hasUpdate, row.remote != nil else { continue }
            let gate = OneClickGateRegistry.manualVersionGate(for: row.app, offering: row.remote)
            if gate?.reason != handoff.migration { installNotes[id] = nil }
        }
        inFlightNotes = inFlightNotes.filter { installNotes[$0.key] == $0.value }
        selfUpdaterHandoffs = selfUpdaterHandoffs.filter { inFlightNotes[$0.key] == $0.value.note }
        relaunchRevertNotes = relaunchRevertNotes.filter { installNotes[$0.key] == $0.value.busy.text }
    }
    private(set) var isScanning = false
    private(set) var isChecking = false
    /// True for the whole of `performRefresh`, unlike `isScanning`/`isChecking`
    /// which each cover only one leg of it. A user-present refresh suspends TWICE
    /// with both of those false: at `ChangelogCache.invalidateAll()` before the scan,
    /// and at the TestFlight read between the legs (up to 2s). SwiftUI renders at
    /// both. `results` still carries the previous round's `.error` rows there — long
    /// enough for a failure banner keyed on those to flash in and back out — and
    /// every whole-list control read as enabled (#253).
    ///
    /// Surfaces that must stay quiet for a whole round read this instead, via
    /// `listActivity`.
    private(set) var isRefreshing = false
    private(set) var lastScan: Date?

    /// Per-app install progress, keyed by app id.
    private(set) var installing: [String: InstallStage] {
        get { installTable.stages }
        set {
            installTable.stages = newValue
            smoothInstallRows()
        }
        _modify {
            yield &installTable.stages
            smoothInstallRows()
        }
    }
    /// `installing`, and which rows an install owned while a local rescan was
    /// reading the disk (`InstallTable`, `InstallOwnership`): those keep the
    /// row their install wrote.
    private var installTable = InstallTable()
    /// True while "Update All" is running. Blocks a second batch from being
    /// started while the first one still has queued work.
    private(set) var isInstallingAll = false
    /// True while `repairStaleXcodeCopyNames` runs, so the rescan it triggers
    /// after a rename cannot re-enter it.
    private var isRepairingXcodeNames = false
    /// From an "Update All" click until it has claimed its batch or let it go
    /// (`ListActivity.isStartingInstallAll`): the helper-status read it waits
    /// for first.
    private(set) var isStartingInstallAll = false
    let installSpace = InstallSpaceState()
    /// The Cancel each row an install runs for offers (`InstallCancelState`),
    /// from the moment the install is registered — or claimed by "Update All" —
    /// until it returns. A row with no entry offers none: a rollback, a re-check.
    private(set) var installCancels: [String: InstallCancelState] = [:] {
        didSet { smoothInstallRows() }
    }
    /// What the rows draw of `installing` and `installCancels`: the same rows,
    /// without stages and "Cancelling…" that would only flash
    /// (`InstallRowSmoothing`). Membership matches the raw stages synchronously.
    let installDisplay = InstallRowDisplays()
    @ObservationIgnored private var installRowSmoothing = InstallRowSmoothing<String>()
    @ObservationIgnored private var installRowWake: Task<Void, Never>?
    /// One `runInstall` per row at a time: a click in the previous run's tail
    /// waits for it (`InstallRowRuns`).
    private let rowRuns = InstallRowRuns()
    /// From a click on Cancel All until the batch ends: the button says so.
    private(set) var isCancellingAll = false
    /// What that clicked Cancel All says, from the rows as they draw
    /// (`InstallRowSmoothing.Output.cancelAllPhase(holding:)`); nil until a
    /// click, and again once the batch ends.
    private(set) var cancelAllPhase: InstallRowSmoothing<String>.CancelAllPhase?
    /// The running "Update All"'s targets, for its Cancel All and for a row's
    /// Cancel on a target it has not started (`InstallBatchQueue`).
    @ObservationIgnored private var batchQueue: InstallBatchQueue?
    /// The running "Update All"'s claim on each of its targets: a row whose
    /// latest claim is not the batch's was clicked again after the batch was
    /// done with it, and that run is not the batch's to cancel.
    @ObservationIgnored private var batchClaims: [String: InstallRowRuns.Claim] = [:]
    /// Installs an earlier run cut off (`InstallJournal.interruptedInstalls`),
    /// as last read — after the launch's cleanup, after each install and each
    /// Restore. Their rows offer Restore, or Reinstall, instead of Update.
    private(set) var interruptedInstalls: [InstallJournal.InterruptedInstall] = []
    /// `interruptedInstalls` by path, as the row tables want it: whether each
    /// has a copy to restore from. Under the path as the journal wrote it and
    /// as standardized, so a row's id finds it either way.
    @ObservationIgnored private var interruptedByPath: [String: Bool] = [:]
    /// Per-app install error message, keyed by app id.
    private(set) var installErrors: [String: String] = [:] {
        didSet {
            for id in nestedInstallRetries.keys where oldValue[id] != installErrors[id] {
                nestedInstallRetries[id] = nil
            }
        }
    }
    private var nestedInstallRetries: [String: NestedInstallRetry] = [:]
    /// Per-app informational note (not an error), keyed by app id — e.g. "opened
    /// the running app so its own updater applies the update" under the
    /// defer-to-self-updater install policy. Cleared when a new action starts.
    private(set) var installNotes: [String: String] = [:]
    /// App ids whose on-disk bundle is newer than the version their running
    /// process launched with — i.e. updated (by us, the app's own updater, or
    /// brew) but not yet relaunched, so still executing old code.
    private(set) var needsRestart: Set<String> = []
    /// Product version of each surviving process whose bundle build can stay fixed.
    /// The LaunchServices build can stay fixed even through an update and rollback.
    @ObservationIgnored private var sameBuildRunningVersions: [String: [pid_t: String]] = [:]
    /// Running apps whose bundle was replaced during Update All, before the batch's
    /// deferred `lsappinfo` sweep can promote them into `needsRestart`. Keep these
    /// rows visible as “Installed · waiting to restart”; a checkmark would falsely
    /// imply the old running process had already been replaced. The value is the
    /// pre-install display version used for the running → installed line.
    private(set) var pendingBatchRestart: [String: String] = [:]

    /// A native updater already attempted the relaunch. A recovery warning
    /// must not cause Update All to send a second, ordinary quit.
    @ObservationIgnored private var batchManualRecovery: Set<String> = []
    /// App ids whose own Squirrel updater has already downloaded and staged a
    /// newer build (in the ShipIt cache) but not yet swapped it in — the app's
    /// "Relaunch to update" state. We surface a Relaunch action for these instead
    /// of offering our own Update, which would re-download and collide with the
    /// pending swap. Keyed by id → the staged update's details.
    private(set) var pendingSelfUpdate: [String: StagedSelfUpdate] = [:]
    /// App ids with a Sparkle installer parked on their quit whose staged build
    /// this user cannot read — typically an installer running as root that staged
    /// under `/var/root`, but also a staged package or an unpack still in progress
    /// (see `sparkleInstallerArmedWithUnreadableStaging`). Same Relaunch, same
    /// stand-down as `pendingSelfUpdate`, with no version to name. Written only by
    /// `computeSelfUpdateStaging`, which moves a row from here into
    /// `pendingSelfUpdate` when the privileged helper can name the build (#588).
    private(set) var armedSelfInstallers: Set<String> = []
    @ObservationIgnored private var stagingRecheck = StagingRecheck()
    @ObservationIgnored private var stagingRecheckTask: Task<Void, Never>?
    /// Installer packages already downloaded and handed to the system installer,
    /// keyed by row id. While one is present and still matches the version on offer,
    /// the row shows "Install" (re-open the local package) rather than "Update"
    /// (download it again). Mirrored to `Preferences` so it survives a relaunch.
    private(set) var stagedPackages: [String: StagedPackage] = [:]

    private struct AdGuardInstallerWatch {
        let id: UUID
        let handoff: AdGuardInstallerRelaunch
        let log: AdGuardInstallerRelaunch.InstallerLog
        var task: Task<Void, Never>?
    }
    @ObservationIgnored private var adGuardInstallerWatches: [String: AdGuardInstallerWatch] = [:]
    /// Rows whose handed-off installer package has LANDED on disk while a copy that
    /// predates the hand-off is still running the old code — the pkg equivalent of
    /// `needsRestart`. Kept separate because `computeRestartInfo` rebuilds
    /// `needsRestart` from a version comparison that is blind to apps whose
    /// `Info.plist` version is frozen across builds (WeChat DevTools reports Electron's
    /// `36.6.0` on every 2.02.x build); this set is driven by launch time instead and
    /// then unioned into `needsRestart` so the existing Relaunch affordance just works.
    /// See `reconcilePackageRestarts` and `PackageRestartState`.
    private(set) var packageRestartPending: Set<String> = []
    /// Rows we've already posted a "ready to restart" notification for after a pkg
    /// landed, so a repeated rescan doesn't re-notify. Cleared when the row settles
    /// (relaunched, quit, or restarted from here).
    private var notifiedPackageRestart: Set<String> = []
    /// App ids whose staged self-update is mid-relaunch (we've quit the app and are
    /// waiting for its ShipIt to swap & relaunch). Drives a per-row spinner and,
    /// crucially, blocks re-entry: the swap can take tens of seconds, during which
    /// the Relaunch button must not fire a second quit.
    private(set) var relaunching: Set<String> = []
    /// Rows whose app an automatic update quit and has not reopened yet
    /// (`quitForSwap` to the reopen, or `reopenIfItQuitsLate`'s watch). Its own
    /// set, not `relaunching`: `install` clears that on every exit, and the hold
    /// has to outlive the install. `quitGuardWork` reads it, so DuoUpdater's own
    /// silent update and a Quit wait for the reopen.
    private(set) var automaticQuitHolds: Set<String> = []

    /// True for the whole of the Update All staged-relaunch loop.
    ///
    /// `relaunching` cannot stand in for this. The loop awaits one row at a
    /// time, so between two rows the set is empty — a finished row's `defer`
    /// sees "nothing in flight" a moment before the next row quits its app.
    /// Only a flag that spans the gap can hold a transfer back across it.
    @ObservationIgnored private var batchRelaunchInFlight = false

    /// Rows that left an installer window open, or due to open at a moment we
    /// cannot see coming.
    ///
    /// Has to outlive `relaunchStagedUpdate`: under Update All the batch's own
    /// release runs *after* every row's `defer` has gone, so a local could not
    /// hold anything back across it. Cleared when that row is tried again — a
    /// fresh attempt supersedes the hold its predecessor left.
    @ObservationIgnored private var installerWindowPendingIds: Set<String> = []
    /// A quit we asked for that the app hasn't come back from yet.
    ///
    /// Every path that arms one of these has the same shape: DuoUpdater quits a
    /// running app so an update can take effect, the app's own quit-confirmation
    /// dialog (a save prompt, Claude's "active conversation" sheet) keeps it up,
    /// and we deliberately give up waiting rather than force-kill unsaved work.
    /// Giving up on *waiting* must not mean giving up on the *hand-off*: when the
    /// user answers that dialog minutes later the quit finally goes through — the
    /// swap lands, or was already on disk — and with nobody left watching, the app
    /// simply stays closed. Worse, the only visible trace (the Restart badge, the
    /// "Relaunch to apply it" banner) is cleared by the very rescan that observes
    /// the app is gone. This marker lets the NSWorkspace terminate observer pick
    /// the hand-off back up — see `settleQuitHandoffs`.
    struct QuitHandoff: Sendable {
        /// What has to be true on disk before the app is brought back.
        ///
        /// The enum and both of its version comparisons live in Core now
        /// (`RelaunchLanding`), because neither could be tested here — `App` has
        /// no test target — and both were wrong in the same way for an app whose
        /// marketing version does not move between builds.
        typealias Landing = RelaunchLanding

        /// The row at bail time — the bundle to poll and the row to refresh.
        let result: UpdateResult
        /// What the relay waits for before launching.
        let landing: Landing
        /// Whether relaunching should hand the app the front spot — it was
        /// frontmost when we bailed (its quit dialog was up, over our click).
        let activates: Bool
        /// Bail time. A marker older than `quitHandoffMaxAge` is dropped instead
        /// of relayed: past that, a quit is the user closing the app, not a late
        /// answer to the dialog our relaunch attempt put up.
        let armedAt: Date
        /// For `restart`'s `.applied` hand-off only: the bundle and the parked
        /// installer as they stood before the quit the user is being asked for,
        /// so the relay can run the same post-relaunch recheck `restart` does.
        /// Cleared by `beginBundleChange` — after an install or rollback of ours
        /// it no longer describes the bundle.
        var recheckFrom: RelaunchRecheck.Reading? = nil
        var recheckInstaller: ParkedInstallerProbe? = nil
    }
    /// Armed quit hand-offs by row id. In-memory only (the window is minutes);
    /// reset by the next relaunch attempt for the row, dropped by
    /// `computeSelfUpdateStaging` when the staging it was armed for goes away,
    /// and consumed (at most once) by `settleQuitHandoffs`.
    private var quitHandoffs: [String: QuitHandoff] = [:]
    /// Hand-offs taken out of `quitHandoffs` whose relay has not returned yet.
    /// `settleQuitHandoffs` empties the marker synchronously but the relay
    /// claims `relaunching` only inside its `Task`, so without this the backup
    /// gate (`startOwedBackupTransferIfIdle`) saw nothing in flight in between,
    /// right as the app's own installer starts swapping.
    private var settlingQuitHandoffs: Set<String> = []
    /// How long an armed quit hand-off stays live. In Core, because `duo
    /// restart` waits this long for the same answer (`StagedRelaunch.QuitPatience`).
    private static let quitHandoffMaxAge = StagedRelaunch.quitHandoffMaxAge
    /// How long after the app quits a relay waits for a rollback or install of
    /// ours to end before it gives up and leaves the app quit
    /// (`waitOutBundleChange`). The patience this relay already gives a vendor's
    /// swap to land (its 900 ticks). Meant to cover a rollback, whose restore is a
    /// copy, a manifest hash and a swap — the hash alone was measured at 8.7 s for
    /// Word (`appStoreRouteWillNotInstall`); a whole restore of a large bundle was
    /// not measured. Not meant to cover an install, whose claim also spans its
    /// download and an App Store quit prompt. Reopening an app minutes
    /// after the user answered its dialog is no longer something they connect to
    /// that answer.
    private static let quitHandoffBundleChangePatience: TimeInterval = 180
    /// Row ids whose `relaunching` entry a relay put there and still owns.
    ///
    /// `relaunching` is a set with several writers, and `performInstall` removes
    /// the id on its exits without knowing who inserted it. Every other writer
    /// that inserts drops the id from here, so a relay's `defer` never removes an
    /// entry a later `restart` or Relaunch put there.
    @ObservationIgnored private var relayRelaunchHolds: Set<String> = []
    /// App ids for which an incremental (AX) App Store update has downloaded but the
    /// app is still running, so App Store is asking to quit it to finish installing.
    /// id → the app's display name (for the prompt). Drives a "Relaunch to finish
    /// update" affordance; tapping it records an answer in `quitAnswers`, which the
    /// installer reads on its next poll.
    private(set) var awaitingQuitConfirm: [String: String] = [:]
    /// App ids that just finished updating and whose new build is already fully in
    /// effect (in-place swap, or an incremental App Store update that already quit +
    /// reopened the app). Without this the row would vanish the instant the on-disk
    /// version swaps — which reads as "did it fail?" mid-progress. We hold the row a
    /// couple of seconds showing an "Updated ✓" confirmation, then let it drop out.
    private(set) var justUpdated: Set<String> = []
    /// Live Accessibility (AX) trust, mirrored from `AXIsProcessTrusted()`. Unlike
    /// App Management, AX *does* expose a status, so onboarding/Settings can show it
    /// flip to "Granted" the moment the user toggles it — we poll it while a relevant
    /// window is open (`begin/endTrustPolling`).
    private(set) var accessibilityTrusted = AppStoreAXInstaller.isTrusted
    /// Live App Management (`kTCCServiceSystemPolicyAppBundles`) status, read via the
    /// private `TCCAccessPreflight` SPI. `.unknown` when the SPI is unavailable — the UI
    /// falls back to its honest "can't verify, grant to be safe" presentation then.
    private(set) var appManagementStatus = TCCPreflight.appManagementStatus()
    /// Live Full Disk Access status, for the Welcome card and the Diagnostics row —
    /// asked by opening files only it opens, so it follows the switch while
    /// DuoUpdater runs (`TCCPreflight.fullDiskAccessStatus`). Whether TestFlight's
    /// store is read is asked live instead (`mayReadTestFlightStore`): this copy
    /// only moves while a window watches it.
    private(set) var fullDiskAccessStatus = TCCPreflight.fullDiskAccessStatus()
    /// Whether it is known to be missing — what the question mark on a TestFlight
    /// row explains, and when it offers "Grant…". Not when the status cannot be
    /// read: that is no evidence it is missing.
    var fullDiskAccessMissing: Bool {
        fullDiskAccessStatus == .denied || fullDiskAccessStatus == .notDetermined
    }
    /// Why a TestFlight row cannot bound its beta right now — the mark it carries
    /// and what tapping the mark says (`TestFlightUnboundedReason`). One property
    /// so the popover and the workbench are handed the same answer rather than each
    /// combining the setting and the permission for itself.
    var testFlightUnboundedReason: TestFlightUnboundedReason {
        .of(detection: prefs.testFlightDetection,
            fullDiskAccessMissing: fullDiskAccessMissing)
    }
    /// The system's latest approval reading. The full-download App Store action
    /// also remains available during the client's brief approval recheck.
    var helperEnabled: Bool { helperClient.isEnabled }
    @ObservationIgnored private var helperWasEnabledOnRefresh = false
    private(set) var packageHelperAvailable = false
    /// The user's answer to a pending quit-to-install prompt, keyed by app id, read
    /// by the AX installer on each poll and cleared when it withdraws the question.
    ///
    /// Deliberately state and not a continuation. Awaiting one made the installer
    /// stop watching while it waited, and the answer often arrives somewhere it
    /// cannot be resumed from — App Store's own Continue button, in App Store's own
    /// window. The install then sat parked while the update landed behind it, and the
    /// button we had left on screen still meant "quit this app", so pressing it later
    /// terminated an app that had finished updating (measured 2026-08-29).
    @ObservationIgnored private var quitAnswers: [String: QuitPromptAnswer] = [:]
    /// App ids the user agreed to quit (via the confirm affordance) for an
    /// incremental App Store update — App Store is not guaranteed to reopen what it
    /// quit (see `AppStoreQuitPolicy`), so we relaunch them ourselves once the new
    /// build is in place.
    /// Why a row is expecting to be reopened.
    ///
    /// The distinction only decides what to do with an app that is **still
    /// running** when the install returns: `userAskedToQuit` means a quit was
    /// explicitly agreed to and is merely late, so it can be handed to the
    /// terminate observer on its own. `storeMayCloseIt` needs the install to have
    /// succeeded before it earns the same treatment — otherwise a failed or
    /// cancelled update relaunches an app the user closed themselves.
    ///
    /// It is *not* a proxy for "did anything close the app": `userAskedToQuit` is
    /// reachable only through the App Store AX sheet, which the default strategy
    /// never raises. Gating the relay on it alone left every `mas` update unable
    /// to bring a running app back.
    enum ReopenReason: Sendable, Equatable {
        /// The user answered a quit-to-install prompt, so a quit is expected.
        case userAskedToQuit
        /// An App Store install started with the app running. The store's daemon
        /// may close it to swap the bundle — or the install may fail and close
        /// nothing at all.
        case storeMayCloseIt
    }
    @ObservationIgnored private var reopenAfterQuit: [String: ReopenReason] = [:]
    /// id → the exact hold-back text this model last wrote into `installNotes`,
    /// so a later restart that goes through can retract its own note and nothing
    /// else.
    ///
    /// `installNotes` is shared with `backupCurrent`, which uses it to say "this
    /// update was applied without a rollback point". Clearing the whole entry on
    /// every restart retracted that warning too — and since `autoRestartAfterUpdate`
    /// defaults on, that meant a running app's backup warning was never readable
    /// by anyone.
    ///
    /// The text, not a `Set` of ids. A set is a second copy of a fact that three
    /// other places already change: `install`, `performInstall` and `installAll`
    /// all clear `installNotes` without knowing this exists, so a member left
    /// behind by any of them would later authorise the very blanket clear this
    /// was added to prevent. Comparing against what we wrote cannot drift,
    /// because whoever overwrote the note also invalidated the comparison.
    @ObservationIgnored private var restartHoldBackNotes: [String: String] = [:]
    /// id → the "it wouldn't quit" text this model last wrote into `installNotes`,
    /// under exactly the discipline `restartHoldBackNotes` documents above.
    ///
    /// Written by `restart`'s `.stillRunning` bail, which until now said nothing to
    /// the user at all: the spinner ran the full 30s `AppRestarter` allows for a
    /// graceful quit, the button came back unchanged, and the only trace was an
    /// `os_log` line. Measured on Eudic (欧路词典) 2026-09-01 — its login sheet was
    /// up, so AppKit refused the quit — and the two clicks 52 seconds apart in that
    /// user's log are what a silent bail buys you.
    ///
    /// Not registered in `inFlightNotes` for the same reason the hold-back text
    /// isn't: the row already has the new build on disk, so it reads `.upToDate`
    /// for the whole time this note is up and the settle rule would take it down on
    /// the next rescan with nothing changed. What ends this one is the app finally
    /// quitting, which `settleQuitHandoffs` observes directly — or a rollback
    /// landing while the app is still up, after which its "the new version is
    /// already installed" is no longer true (`rollback`).
    @ObservationIgnored private var restartWontQuitNotes: [String: String] = [:]
    /// id → the app whose "hasn't finished opening" note (kept in
    /// `restartWontQuitNotes`) retracts itself once it has (`settleOpenPromptNotes`).
    @ObservationIgnored private var openPromptNoteApps: [String: InstalledApp] = [:]
    /// id → the post-relaunch watch `scheduleRelaunchRecheck` started. Kept only
    /// so a later restart or bundle change of the row can cancel it.
    @ObservationIgnored private var relaunchRechecks: [String: Task<Void, Never>] = [:]
    /// id → the "went back to an older build after the restart" note on screen
    /// and the note it covered, in `BusyNote`'s shape and for its reason: the
    /// note it lands on can be `backupCurrent`'s "no rollback point" warning from
    /// the install just before the auto-restart. Registered in `inFlightNotes`
    /// too, so it is retracted once the row settles (`.upToDate`: the app's
    /// updater moved on past ours, or the user reinstalled), and what it
    /// covered is put back then (`pruneRetractedNotes`).
    ///
    /// The settle rule alone is not enough for this one: a check round publishes
    /// rows it scanned before the revert, so the row can read `.upToDate` while
    /// the older build is on disk. Retraction therefore re-reads the bundle and
    /// asks Core whether the revert is still there (`RelaunchRecheck
    /// .revertStillOnDisk`), against the reading taken before the quit.
    @ObservationIgnored private var relaunchRevertNotes: [String: RelaunchRevertNote] = [:]
    private struct RelaunchRevertNote {
        let busy: BusyNote
        /// The bundle as read before the quit, and where it lives.
        let expected: RelaunchRecheck.Reading
        let bundle: URL
    }
    /// id → the "App Store can't replace this while it's open" text this model wrote
    /// into `installNotes`, so the install can retract exactly its own note when it
    /// finishes. Same discipline as `restartHoldBackNotes`, and for the same reason:
    /// `installNotes` has other writers, and a parallel `Set` of ids would drift.
    @ObservationIgnored private var appStoreQuitNotes: [String: String] = [:]
    /// id → the red "its updater didn't apply the update" line
    /// `relaunchStagedUpdate` wrote into `installErrors`, with the version it was
    /// measured against. Retracted by `retractLandedRelaunchFailures` when the
    /// bundle moves past that version, and by the next Relaunch attempt; see
    /// `StagedRelaunchFailure` for why the generic settle rule is kept off it.
    @ObservationIgnored private var stagedRelaunchFailures: [String: StagedRelaunchFailure] = [:]
    /// id → the red line a failed `rollback` wrote into `installErrors`, with the
    /// installed version it failed on. Held out of the `.upToDate` settle rule —
    /// the state a restore over the newest version starts from and, failing,
    /// stays in — so the line stays until the row is acted on again, the app is
    /// gone, or its version moves (`UpdatePolicy.settledRowIDs`).
    @ObservationIgnored private var failedRestores: [String: UpdatePolicy.FailedRestore] = [:]
    @ObservationIgnored private var restoreWarnings: [String: (text: String, build: String)] = [:]
    /// The notes this model wrote to describe an action still in progress *whose
    /// row will tell us when it ended* — the self-updater hand-off, the re-opened
    /// installer, and the App Store quit prompt — keyed by id, holding the exact
    /// text. `pruneRetractedNotes` retracts whatever is left of these once the row
    /// settles under them.
    ///
    /// Membership is the whole design, so it is worth saying what is out and why.
    /// `restartHoldBackNotes`' text is not registered here: that row already has
    /// the new build on disk, so it reads `.upToDate` for as long as the note is
    /// up, and "settled" would fire on the first rescan while nothing about the
    /// standoff had changed. A note whose row cannot report the end of the thing
    /// it describes does not belong in this dictionary.
    ///
    /// Overlaps `appStoreQuitNotes` rather than replacing it, because that one
    /// retracts at a *moment* (the install returning) and this one on a *verdict*,
    /// and the moment does not generalise: the hand-off note is written from
    /// inside `performInstall`, whose exit is precisely when the user starts
    /// needing to read it. Folding them together would have made that install's
    /// own `defer` erase the sentence it had just put there.
    ///
    /// Not cleared at that retraction site: an entry whose note somebody else has
    /// already taken down can never be acted on again, and the housekeeping pass
    /// in `pruneRetractedNotes` drops it on the next rebuild of the list.
    @ObservationIgnored private var inFlightNotes: [String: String] = [:]
    /// Only foreground handoffs carry advice that depends on a migration.
    /// Keep the original registration, including the exact localized text,
    /// so a refresh doesn't retract a replacement note from another writer.
    @ObservationIgnored private var selfUpdaterHandoffs: [String: (note: String, migration: String?, bundleID: String?)] = [:]
    /// id → the build version the running instance launched with, for display.
    private var runningVersionByID: [String: String] = [:]
    /// id → the marketing version the running (pre-self-update) build corresponds to,
    /// recovered from `prefs.marketingByBuild` when we scanned that build before the
    /// swap. Lets the restart line read "1.8.x (build)" instead of a bare build for
    /// apps that updated through their own updater (no rollback backup to draw on).
    private var recoveredRestartMarketing: [String: String] = [:]
    /// When the last full networked check finished — shown in the header so the
    /// user can judge how fresh the results are.
    private(set) var lastCheck: Date?
    /// A full round has finished since launch. `lastCheck` cannot say this: it is
    /// restored from the last session. Until it is true the rows hold no answer
    /// from this launch, and the popover says it is checking (`PopoverListContent`).
    private(set) var answeredThisLaunch = false
    /// result.id → the rollback backup we can offer, refreshed from the
    /// on-disk backup store whenever the list changes.
    private(set) var rollbackBackups: [String: BackupStore.Backup] = [:]
    /// The same backups as comparable pairs. A display version can omit the build
    /// or fall back to "previous", which would hide the Rollback row.
    private(set) var backupSides: [String: VersionSide] = [:]
    private var backupsWithDifferentBuilds: Set<String> = []
    /// The name of the backup disk we are configured for but cannot see right now,
    /// or nil when the store is fully readable.
    ///
    /// Exists because an unreachable disk degrades the read paths to "show what is
    /// on this Mac" — the right behaviour, but indistinguishable on screen from
    /// having no backups. A user who moved fifty rollback points to a stick and
    /// then unplugged it sees the Rollback section shrink to whatever was taken
    /// since, with nothing saying why. Naming the disk turns a vanished list into
    /// a plugged-out cable.
    private(set) var offlineBackupDisk: String?
    /// Bundle *paths* of apps with at least one live process right now. Kept current
    /// by `armRunningAppsMonitor` (KVO on `NSWorkspace.runningApplications`), so a
    /// row's running dot lights up/clears the moment the user opens or quits the
    /// app — no refresh needed. Keyed by path, NOT bundle id: the same app can be installed twice
    /// (e.g. two Android Studio versions side by side) sharing one bundle id, and
    /// only the install whose bundle is actually executing should light up.
    private(set) var runningAppPaths: Set<String> = []
    /// The identifiers behind the same processes, read in the same pass. Carries
    /// the running answer for bundles no path can match — see
    /// `InstallEnvironment.runningBundleIDs`.
    private(set) var runningBundleIDs: Set<String> = []

    /// Whether *this exact install* currently has a running process — drives the
    /// green "live" dot in the menu and workbench. Matched on the bundle path so a
    /// second copy of the same app (same bundle id, different path) doesn't falsely
    /// light up when only the other copy is open.
    func isRunning(_ result: UpdateResult) -> Bool {
        UpdatePolicy.isRunning(result, environment: policyEnvironment)
    }

    func backupVersion(_ id: String) -> String? { rollbackBackups[id].map { $0.version ?? "previous" } }

    /// Whether a rollback may start on this row now — what `rollback` checks, and
    /// what both windows disable their Roll back entry on, so the click is never a
    /// silent no-op.
    ///
    /// Not during a Relaunch: `relaunchStagedUpdate` marks the row `relaunching`,
    /// not `installing`, and copies the live bundle into a rollback point before
    /// it quits the app. A restore swapping the bundle under that copy leaves a
    /// torn backup whose manifest (computed from the copy) still verifies, and the
    /// quit that follows lets the app's updater swap its staged build over the
    /// restore. The install lock does not keep them apart: it is refcounted within
    /// this process, so both claims succeed.
    ///
    /// Stricter than the Relaunch and Restart guards on purpose: those refuse
    /// only while `bundleChanges` says the bundle is being replaced, but this also
    /// refuses during a check-only `installing` stage (Check Again, the channel
    /// and Full Disk Access rechecks). `installing[id]` is one slot with one
    /// owner — `rollback` writes `.installing` into it, and the recheck's own exit
    /// would then clear it mid-restore, dropping the spinner and releasing the
    /// row to a second action while the swap is still running.
    ///
    /// Not refused while a quit hand-off is armed (`quitHandoffs`): no operation
    /// holds the row then, and it looks idle. The relay waits out the
    /// rollback's `bundleChanges` claim before it launches instead
    /// (`waitOutBundleChange`).
    func canRollback(_ id: String) -> Bool {
        installDisplay.rows[id] == nil && !relaunching.contains(id) && bundleChanges[id] == nil
            && !automaticQuitHolds.contains(id)
    }

    /// Which operation may be replacing a row's bundle right now.
    enum BundleChange { case install, rollback }

    /// id → the operation that may be replacing that row's bundle, for as long as
    /// the operation is ours to run: `performInstall` up to its post-install
    /// disposition (the auto-restart there is the install's own, run after the
    /// swap) or its earlier return, and `rollback` from its guard to its return.
    ///
    /// That is not always the whole span in which the bundle can change. Known
    /// gaps, where the claim has ended but a swap may still come:
    ///   * `.installer` (pkg): `performInstall` returns
    ///     `.handedOffToSystemInstaller` once Installer.app is open, and the swap
    ///     happens whenever the user drives that window — nothing here observes it.
    ///   * App Store (AX route): when the progress poll gives up (the
    ///     `appstore-ax: … timed out` paths) the install throws and the claim ends,
    ///     while the store may still be installing. UNVERIFIED — not observed; it
    ///     follows from the store working independently of our poll.
    ///   * A `.queued` row waiting at a download gate has no claim yet.
    ///
    /// Its own table rather than `installing`, because `installing[id] = .checking`
    /// is also held by rechecks that never touch the bundle (Check Again, the
    /// channel, unignore and Full Disk Access rechecks), and the install path
    /// starts with that same stage — the stage cannot tell the two apart. Refusing
    /// a Relaunch on `installing` made a banner tap during Check Again do nothing.
    ///
    /// Keyed claims (`token`) so a late `end` from one operation cannot erase a
    /// later operation's claim on the same row. Observed (unlike the note tables)
    /// because `canRollback` reads it and both windows disable on that.
    ///
    /// Also what a quit hand-off's relay waits on before it launches the app
    /// (`waitOutBundleChange`), so the gaps above are gaps for that too.
    private var bundleChanges: [String: (token: Int, kind: BundleChange)] = [:]
    @ObservationIgnored private var bundleChangeTokens = 0
    /// A "wasn't relaunched: it's being updated / rolled back" note
    /// `refuseWhileBundleChanges` put up, and the note it covered.
    ///
    /// `installNotes` holds one note per row, and the one a refusal lands on can
    /// be load-bearing: `backupCurrent`'s "No rollback point…" / "Couldn't back
    /// up…", the App Store "click Continue" prompt, the "didn't quit — a window
    /// is waiting" note while its hand-off is armed. Overwriting and then
    /// retracting would lose it for good, so the covered note is put back — unless
    /// the store that owned it has retracted it while it was hidden, in which case
    /// what it described is over and it stays down.
    private struct BusyNote {
        let text: String
        let prior: String?
        /// `prior` was registered with a store that retracts it on its own
        /// (`ownsNote`) when it was covered.
        let priorOwned: Bool
        /// `prior` was registered in `inFlightNotes`. `pruneRetractedNotes` drops
        /// a registration whose text is not on screen, so it is re-registered on
        /// restore and the settle rule gets to judge it again.
        let priorInFlight: Bool
    }
    /// id → the refusal note on screen and what it covered; retracted when that
    /// bundle change ends (`retractBusyNote`).
    @ObservationIgnored private var bundleBusyNotes: [String: BusyNote] = [:]

    /// Whether `text` is the note one of the self-retracting stores wrote for
    /// this row and still means to retract.
    private func ownsNote(_ id: String, _ text: String) -> Bool {
        restartHoldBackNotes[id] == text || restartWontQuitNotes[id] == text
            || appStoreQuitNotes[id] == text
    }

    /// Take the refusal note down if it is still what the row shows, and put back
    /// what it covered (see `BusyNote`). If someone replaced the refusal text in
    /// between, theirs stands and nothing is restored — that writer would have
    /// replaced the covered note just the same.
    private func retractBusyNote(_ id: String) {
        guard let busy = bundleBusyNotes.removeValue(forKey: id),
              installNotes[id] == busy.text else { return }
        restoreCoveredNote(busy, id)
    }

    /// Put back what `busy` covered, by the rule `retractBusyNote` describes.
    /// The caller has checked that `busy.text` is still what the row shows.
    private func restoreCoveredNote(_ busy: BusyNote, _ id: String) {
        guard let prior = busy.prior,
              !(busy.priorOwned && !ownsNote(id, prior)) else {
            installNotes[id] = nil
            return
        }
        installNotes[id] = prior
        if busy.priorInFlight { inFlightNotes[id] = prior }
    }

    private func beginBundleChange(_ id: String, _ kind: BundleChange) -> Int {
        adGuardInstallerWatches.removeValue(forKey: id)?.task?.cancel()
        relaunchRechecks.removeValue(forKey: id)?.cancel()
        quitHandoffs[id]?.recheckFrom = nil
        bundleChangeTokens += 1
        bundleChanges[id] = (bundleChangeTokens, kind)
        return bundleChangeTokens
    }

    /// Idempotent: a second call with the same token, or one whose claim was
    /// replaced, does nothing.
    private func endBundleChange(_ id: String, token: Int) {
        guard bundleChanges[id]?.token == token else { return }
        bundleChanges[id] = nil
        retractBusyNote(id)
    }

    /// Refuse a Relaunch or Restart of a row whose bundle is being replaced, and
    /// say so on the row. Reached from row buttons (`.pendingBatchRestart` ranks
    /// above `.installing`, so "Relaunch now" stays up during a rollback), from a
    /// banner tap and from Update All's relaunch loops — none of which may quit
    /// the app mid-swap, and none of which may end in a click that does nothing.
    /// Returns true when it refused.
    private func refuseWhileBundleChanges(_ result: UpdateResult, logPrefix: String) -> Bool {
        guard let change = bundleChanges[result.id]?.kind else { return false }
        let note: String
        switch change {
        case .install:
            Log.app.notice("\(logPrefix, privacy: .public): \(result.app.name, privacy: .public) is being updated right now — not relaunching it")
            note = String(localized: "\(result.app.name) wasn’t relaunched: an update to it is being installed right now. Try again once that finishes.")
        case .rollback:
            Log.app.notice("\(logPrefix, privacy: .public): \(result.app.name, privacy: .public) is being rolled back right now — not relaunching it")
            note = String(localized: "\(result.app.name) wasn’t relaunched: it is being restored right now. Try again once that finishes.")
        }
        let id = result.id
        if let mine = bundleBusyNotes[id], installNotes[id] == mine.text {
            // A repeat refusal while ours is up: keep what the first one covered.
            bundleBusyNotes[id] = BusyNote(
                text: note, prior: mine.prior,
                priorOwned: mine.priorOwned, priorInFlight: mine.priorInFlight)
        } else {
            let prior = installNotes[id]
            bundleBusyNotes[id] = BusyNote(
                text: note, prior: prior,
                priorOwned: prior.map { ownsNote(id, $0) } ?? false,
                priorInFlight: prior != nil && inFlightNotes[id] == prior)
        }
        installNotes[id] = note
        return true
    }

    /// Whether restoring this row's backup would change anything — the workbench's
    /// filter for offering Rollback at all. Decided in Core; see
    /// `BackupStore.rollbackIsDistinct`.
    func rollbackIsDistinct(_ result: UpdateResult) -> Bool {
        guard let backup = backupSides[result.id] else { return false }
        return backupsWithDifferentBuilds.contains(result.id) || BackupStore.rollbackIsDistinct(
            installed: result.app.versionSide, backup: backup)
    }

    /// The "from" side of a restart line, as the user should read it. `lsappinfo`
    /// only exposes the running process's *build* (e.g. "3965"), so a bare restart
    /// line reads as a mystery number with its marketing version "lost". We recover
    /// the marketing version from one of two records and pair the two as
    /// "26.609.71450 (3965)", matching the on-disk "to" side's shape:
    ///   1. the rollback backup we wrote right before swapping (our own installs), or
    ///   2. the `marketingByBuild` history captured when we scanned that build before
    ///      it was swapped out (apps that updated through their *own* updater).
    /// Both survive our relaunches. Falls back to the bare build when neither has the
    /// marketing version on record (the app updated while we weren't running). nil
    /// when the app isn't lagging a newer on-disk build.
    func restartFromVersion(_ id: String) -> String? {
        restartFromSide(id)?.text(withBuild: true)
    }

    /// The same running side, still in parts, so the line can be formatted against
    /// the on-disk side rather than in isolation — see `UpdateResult.relaunchLine`.
    /// The marketing version is left nil when it adds nothing (nothing recovered it,
    /// or it is the build over again), which is exactly the case where the target's
    /// build has to stay for the two sides to be comparable at all.
    func restartFromSide(_ id: String) -> UpdateResult.VersionSide? {
        RestartLine.fromSide(
            runningBuild: runningVersionByID[id],
            backup: backupSides[id],
            recoveredMarketing: recoveredRestartMarketing[id])
    }

    /// The update line's two ends when the process still running is older than the
    /// bundle on disk — the running version, not the one on disk, on the left. Nil
    /// when the row's ordinary on-disk line stands. See `UpdateResult.runningUpdateLine`.
    func runningUpdateLine(_ result: UpdateResult, latest: String) -> (from: String, to: String)? {
        result.runningUpdateLine(latest: latest, running: restartFromSide(result.id))
    }

    /// The raw staged self-update for a row, if its own updater has downloaded a
    /// newer build than what's on disk (regardless of whether it's the latest).
    func stagedSelfUpdate(_ id: String) -> StagedSelfUpdate? { pendingSelfUpdate[id] }

    /// The staged self-update to surface as **Relaunch** — but only when the staged
    /// build is actually the version the app's channel now offers. Apps download
    /// releases one at a time, so a staged build can already trail a newer release;
    /// relaunching to it would still leave the user a download behind. In that case
    /// we return nil so the row falls back to the normal **Update** (a direct jump
    /// to the latest) instead of a Relaunch that doesn't get you current. "Relaunch"
    /// thus means exactly: the latest is already downloaded, just restart — zero
    /// extra download.
    func actionableStaged(_ result: UpdateResult) -> StagedSelfUpdate? {
        UpdatePolicy.actionableStaged(result, staged: pendingSelfUpdate[result.id])
    }

    /// The vendor's advertised version when it's strictly *older* than what's
    /// installed — surfaced (only under "Show all") as a muted, action-less note.
    /// This is usually benign: you're ahead via a beta channel, a pulled release,
    /// or a lagging probe — never a prompt to downgrade. The rule itself lives in
    /// `UpdatePolicy` so it can be tested; see it for what settles the comparison.
    func downgradeNote(_ result: UpdateResult) -> String? {
        UpdatePolicy.laggingRemoteVersion(result)
    }

    /// The one version-line fact the row should explain, read by both windows. The
    /// precedence lives in Core so a relaunch and a lagging-feed note cannot
    /// silently swap places in a view with no test target (#210) — and so the two
    /// windows can't each grow their own ladder with different coverage (#289: the
    /// workbench used to run two, neither with a downgrade or pending-batch-restart
    /// branch, so a row's version line could disagree with its own action button).
    func versionLineState(for result: UpdateResult) -> RowVersionLineState {
        RowVersionLine.state(
            staged: actionableStaged(result),
            // Same condition as the `hasArmedSelfInstaller` rung in `RowAction.state`.
            armedWithUnknownVersion: armedSelfInstallers.contains(result.id) && result.hasUpdate,
            pendingBatchRestartMarketing: pendingBatchRestart[result.id],
            restartFrom: needsRestart.contains(result.id) ? restartFromSide(result.id) : nil,
            downgradeVersion: downgradeNote(result),
            interrupted: interruptedInstall(for: result))
    }

    /// Bring JetBrains Toolbox forward — the action for every Toolbox-managed row,
    /// in both windows. On the model rather than duplicated per view, for the same
    /// reason `rowState` is: one row, one behaviour.
    func openToolbox() {
        if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.jetbrains.toolbox") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// Open TestFlight on this row's app — the action for every TestFlight row, in
    /// both windows and in the row menu. On the model for the same reason
    /// `openToolbox` is: one row, one behaviour.
    ///
    /// The app's id is read from TestFlight's store at the moment of the click, so
    /// it is never a stale copy, and the read is bounded like every other read of
    /// that store. A prompt still up, or an app the store has no id for, falls back
    /// to opening TestFlight on its list, which is what this always did.
    func openTestFlight(for result: UpdateResult) {
        let bundleID = result.app.bundleID
        // Without Full Disk Access the read cannot succeed and would only post a
        // system notice, and with detection off it is a read the user turned off;
        // either way the list is where it would have landed anyway.
        guard mayReadTestFlightStore else {
            Log.app.info("TestFlight: not reading the store for an app id (detection=\(self.prefs.testFlightDetection.rawValue, privacy: .public)) — opening its list")
            openTestFlight()
            return
        }
        Task {
            let page = await Self.firstResult(
                of: Task.detached(priority: .userInitiated) {
                    await TestFlightInventory.loadOffPool()
                        .frontier(forBundleID: bundleID)?.appPageURL
                },
                within: .seconds(2))
            if let url = page ?? nil {
                Log.app.info("TestFlight: opening \(url.absoluteString, privacy: .public)")
                NSWorkspace.shared.open(url)
            } else {
                Log.app.info("TestFlight: no app id for \(bundleID ?? "?", privacy: .public) — opening its list")
                openTestFlight()
            }
        }
    }

    /// Bring TestFlight forward on its list — the fallback for
    /// `openTestFlight(for:)` when there is no app page to open.
    func openTestFlight() {
        if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.TestFlight") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// The single answer both the popover and the workbench render.
    ///
    /// `ui = f(state)`: the two surfaces used to each carry their own ladder of
    /// `if`/`else if`, in different orders and with different coverage, so the same
    /// row could read differently in the two windows — and did (see
    /// `RowActionState`). They now ask this and decide only how to *draw* the
    /// answer, never what the answer is.
    ///
    /// Presentation may still differ where it is a deliberate product decision: the
    /// workbench does not one-click a major upgrade, because the licence-boundary
    /// warning that makes that safe lives in the popover. What it may not do is
    /// render a state as nothing.
    func rowState(for result: UpdateResult) -> RowActionState {
        // The assembly is `RowActionFacts.assemble` in Core, where it can be
        // tested; this is the wiring that hands it the tables. It resolves the
        // route only for a row with an update on offer, and that read is the
        // memo's — see `memoisedRoute(for:)`.
        RowAction.state(for: RowActionFacts.assemble(
            for: result,
            tables: rowStateTables(for: result.id),
            isIgnored: prefs.isIgnored(result.app),
            isVersionSkipped: prefs.isVersionSkipped(
                result.app, version: result.remote?.versionSide),
            orphanedStoreSibling: orphanedStoreCopies[result.id],
            route: memoisedRoute(for: result)))
    }

    /// `rowRoute(for:)`, kept per row until something it read changes.
    ///
    /// Every row with an update on offer reads its route on repaint. Resolving one rebuilds
    /// `policyEnvironment` several times and, for a pkg row with a package
    /// downloaded, stats it. None of that changes on a tick.
    ///
    /// What invalidates it is whatever the resolution itself read: it runs
    /// under `withObservationTracking`, so a change to any observed property it
    /// touched — this model's, `prefs`', `AppleDeveloperSession`'s — drops every
    /// kept route, and `results` is read on purpose so a rescan does too. Not
    /// tracked, the one thing that is not observed: whether a staged package is
    /// still on disk. That is re-asked whenever the memo is dropped, at the
    /// latest at the next staging sweep after a rescan (it rewrites `results`,
    /// then `pruneStagedPackages` drops a swept entry). Between two drops a
    /// swept package's row keeps its Install; clicking it reaches
    /// `openStagedPackage`, which forgets the entry, and that write drops the
    /// memo and puts the row back to Update.
    ///
    /// A row reading a kept route registered none of those reads with the view
    /// asking, so `routeMemoEpoch` is what repaints it: read here, bumped when
    /// the memo is dropped. Until that bump lands a repaint resolves afresh
    /// rather than reading a stale route — the drop itself is synchronous.
    private func memoisedRoute(for result: UpdateResult) -> UpdateRoute {
        _ = routeMemoEpoch
        return routeMemo.route(for: result.id) { generation in
            withObservationTracking {
                _ = results
                return rowRoute(for: result)
            } onChange: { [weak self, routeMemo] in
                guard routeMemo.invalidate(generation: generation) else { return }
                Task { @MainActor in self?.routeMemoEpoch &+= 1 }
            }
        }
    }
    @ObservationIgnored private let routeMemo = RowRouteMemo()
    private var routeMemoEpoch = 0

    /// Only consult this row’s progress when assembling its action facts.
    ///
    /// `.live` rather than the plain initialiser, which defaults every table:
    /// this is the one place completeness matters, so a ninth table has to
    /// break here rather than go quiet. Same rule as `RowActions.live`.
    private func rowStateTables(for id: String) -> RowStateTables {
        RowStateTables.live(
            installing: installDisplay.rows[id].map { [id: $0.stage] } ?? [:],
            needsRestart: needsRestart,
            pendingBatchRestart: pendingBatchRestart,
            pendingSelfUpdate: pendingSelfUpdate,
            armedSelfInstallers: armedSelfInstallers,
            relaunching: relaunching,
            awaitingQuitConfirm: awaitingQuitConfirm,
            justUpdated: justUpdated,
            interrupted: interruptedByPath)
    }

    /// How an available update would be applied. Resolved here rather than in each
    /// view so both windows agree on whether a row is one-click at all — the
    /// invariant that matters, since one window offering Update while the other
    /// does not is the same row telling two stories.
    ///
    /// The decision itself is `UpdateRoute.resolve(_:)` in Core (issue #261) — this
    /// is only the wiring that fills `RouteInputs`. `rowState(for:)` reaches it
    /// through `memoisedRoute(for:)`, and only for a row with an update on offer,
    /// so building `RouteInputs` — which calls `canAutoInstall` /
    /// `requiresInstaller` / `defersToSelfUpdater` unconditionally and, when
    /// `requiresInstaller` is true, reads `stagedPackage(for:)` too — happens once
    /// per such row until an input changes, not once per repaint. See
    /// `RowActionFacts.route`'s doc comment, and the note below on what changed
    /// inside that boundary.
    private func rowRoute(for result: UpdateResult) -> UpdateRoute {
        let defers = defersToSelfUpdater(result)
        if defers, UpdatePolicy.releasePageForDeferral(result) != nil { return .detectionOnly }
        // `requiresInstaller` is read twice below (the gate, and the installer
        // rung itself); computed once here rather than reasked. This does NOT
        // narrow when `stagedPackage(for:)` runs — with the ladder collapsed into
        // one struct, it runs whenever `requiresInstaller` is true, including rows
        // that go on to resolve as `.majorUpgrade`, `.selfUpdater`, `.toolbox` or
        // `.testFlight`, none of which reached it in the old short-circuiting
        // `if`/`else if` chain. It stays cheap for a different reason:
        // `stagedPackage(for:)` guards on the `stagedPackages[result.id]`
        // dictionary lookup FIRST, and that is nil for nearly every row (a staged
        // package is rare), so the `fileExists` stat behind it is skipped before
        // it runs, not because this call site is skipped.
        let requiresInstaller = requiresInstaller(result)
        return UpdateRoute.resolve(RouteInputs(
            isToolboxManaged: result.remote?.sourceName == "Toolbox" || result.app.isToolboxManaged,
            isTestFlight: result.remote?.sourceName == "TestFlight",
            defersToSelfUpdater: defers,
            isMajorUpgrade: UpdatePolicy.installConfirmation(for: result) != nil,
            canAutoInstall: canAutoInstall(result),
            requiresInstaller: requiresInstaller,
            stagedFileName: requiresInstaller ? stagedPackage(for: result)?.url.lastPathComponent : nil,
            hasAppStoreAvailability: result.remote?.appStore != nil,
            appStoreManagedHere: result.app.isiOSAppOnMac && appStoreStrategyIsFullDownload,
            appStoreGate: AppStoreGate.resolve(result.remote?.appStore),
            appleSignInNeed: isXcodeRow(result) ? AppleDeveloperSession.shared.signInNeed : nil))
    }

    /// A pending update the user hasn't ignored or skipped — what the badge counts
    /// and what "Update All" acts on.
    func isActionableUpdate(_ result: UpdateResult) -> Bool {
        UpdatePolicy.isActionableUpdate(
            result,
            isIgnored: prefs.isIgnored(result.app),
            isVersionSkipped: { prefs.isVersionSkipped(result.app, version: $0) },
            isOrphanedStoreCopy: orphanedStoreCopies[result.id] != nil)
    }

    /// Rows whose store update lands on another copy, with that copy — see
    /// `AppStoreLeftoverCopy.orphans`. Memoized like `elevationPaths`: counting
    /// asks this once per row per render, and only a write to `results` can
    /// change the answer.
    private var orphanedStoreCopies: [String: InstalledApp] {
        if let cache = orphanedStoreCopiesCache { return cache }
        let value = AppStoreLeftoverCopy.orphans(in: results)
        orphanedStoreCopiesCache = value
        return value
    }
    @ObservationIgnored private var orphanedStoreCopiesCache: [String: InstalledApp]?

    var updateCount: Int { results.filter(isActionableUpdate).count }

    /// A row the popover lists as still having something for the user to do: a
    /// pending update, or a relaunch that finishes one already on disk.
    ///
    /// The badge counts these, not `updateCount`. The version-comparison half of
    /// `needsRestart` is only reached under `if !result.hasUpdate` (a row with
    /// something newer to install shows Update instead), so counting updates alone
    /// put the menu bar at "no updates" while the list underneath it showed apps
    /// running old code with a Relaunch button each. `computeRestartInfo` carries a
    /// landed package forward "to keep the badge lit"; this is what makes that true.
    /// (Only that half: `packageRestartPending` decides on launch TIME and never
    /// reads `hasUpdate`, so a landed pkg CAN coexist with a pending update. It
    /// costs nothing here — this is an OR — but it is why the two are not the
    /// mutually exclusive pair the first version of this comment claimed.)
    ///
    /// The three relaunch terms are gated on the user's verdict, which
    /// `isActionableUpdate` applies for itself and they do not carry: an ignored
    /// row stays in `results` with `remote: nil` and renders as a muted "Ignored"
    /// tag with no button at all (`RowAction.state` puts the ignore rung ahead
    /// of both relaunch rungs, for both windows). Counting one would light the badge with nothing
    /// on the other end of the click, forever — the same "hidden in the app, still
    /// nagging" shape `UpdatePolicy.nudgeableStaged` exists to prevent, which is
    /// also why the staged term goes through `nudgeableStaged` rather than raw
    /// `actionableStaged` (it applies the skipped-version verdict too).
    ///
    /// An uninstalled app cannot strand the badge even though
    /// `reconcilePackageRestarts` carries a `packageRestartPending` entry across a
    /// blind pass indefinitely: the count filters `results`, and a deleted app has
    /// no row there.
    func needsAction(_ result: UpdateResult) -> Bool {
        let id = result.id
        return UpdatePolicy.needsAction(
            result,
            isIgnored: prefs.isIgnored(result.app),
            isVersionSkipped: { prefs.isVersionSkipped(result.app, version: $0) },
            isOrphanedStoreCopy: orphanedStoreCopies[id] != nil,
            needsRestart: needsRestart.contains(id),
            hasPendingBatchRestart: pendingBatchRestart[id] != nil,
            staged: pendingSelfUpdate[id])
    }

    /// Warm `AppIconCache` for the rows a scan just published, so the first
    /// popover or workbench open draws from the cache instead of reading each
    /// icon in `body`. Rows the popover shows by default go first, the rest in
    /// `results` order; the whole list fits the cache, so the order only matters
    /// when the popover opens before the ~0.3 s pass finishes.
    private func prefetchRowIcons() {
        var pending: [String] = []
        var rest: [String] = []
        for result in results {
            if needsAction(result) { pending.append(result.app.path.path) }
            else { rest.append(result.app.path.path) }
        }
        AppIconCache.prefetch(pending + rest)
    }

    /// How many rows `needsAction` marks — the badge's number, and the popover's
    /// "N updates available". A relaunch-pending row counts as an update here: its
    /// new version is an update that happens to be downloaded already. Keeping it
    /// out is what made the badge and the header disagree with the list in the
    /// first place. `updateCount` still answers the narrower "how many are left to
    /// install", which is what the diagnostic log wants.
    var actionCount: Int { results.filter(needsAction).count }

    /// What is in flight across the whole list right now. The whole-list actions
    /// below all gate on this one value rather than re-listing the flags, which is
    /// what let them disagree about the mid-refresh gap (#253).
    var listActivity: ListActivity {
        ListActivity(
            isRefreshing: isRefreshing,
            isScanning: isScanning,
            isChecking: isChecking,
            isInstallingAll: isInstallingAll,
            isStartingInstallAll: isStartingInstallAll,
            rowInstallCount: installDisplay.rows.count)
    }

    /// A full networked refresh rewrites the whole result list. Keep it out of
    /// the way while installs are mutating individual rows and replacing bundles.
    var canRefresh: Bool { listActivity.canRefresh }

    /// The count shown on the menu-bar badge. A full refresh briefly blanks every
    /// row to `.unknown` (so `actionCount` dips to 0) before the check repopulates
    /// it — which made the badge flicker to the "no updates" icon and back. While a
    /// scan/check is in flight we hold the last settled count instead; otherwise we
    /// track `actionCount` live (so ignoring/skipping an app updates it at once).
    ///
    /// Plus the command-line tools a click updates and the outdated Homebrew
    /// packages, each while its switch in Settings › Notifications is on
    /// (`BadgeReadout.total`). Neither of those lists blanks mid-check, so only the
    /// apps' part is held.
    var badgeCount: Int {
        BadgeReadout.total(
            apps: BadgeReadout.count(
                live: actionCount, held: heldBadgeCount,
                isScanning: isScanning, isChecking: isChecking),
            commandLineTools: cliTools.offered.count, homebrew: brewOutdatedFormulae.count,
            countsCommandLineTools: prefs.notifyOnCLIToolUpdates,
            countsHomebrew: prefs.notifyOnHomebrewUpdates)
    }
    @ObservationIgnored private var heldBadgeCount = 0

    /// Command-line tools that are not Homebrew's (Claude Code, …). See `CLIToolsModel`.
    let cliTools = CLIToolsModel()
    let remoteLinux = RemoteLinuxWorkbenchModel()

    // MARK: - Homebrew formulae (CLI tools)
    //
    // A standalone surface that mirrors a bare terminal `brew upgrade`, scoped to
    // `--formula`. GUI casks stay per-app via `HomebrewCaskSource`; formulae aren't
    // apps (no bundle, no channel, no changelog), so they live here and can never
    // collide with — or double-count against — the app rows above.
    private let brewFormulaService = BrewFormulaService()
    /// Outdated CLI formulae from the last `brew outdated --formula` read.
    private var brewPackageOutdated: [BrewOutdatedFormula] = []
    private(set) var brewOutdatedFormulae: [BrewOutdatedFormula] {
        get {
            let hidden = brewHiddenCaskNames
            return brewPackageOutdated.filter { $0.kind != .cask || !hidden.contains($0.name) }
        }
        set { brewPackageOutdated = newValue }
    }
    /// Every top-level (`brew leaves`) formula, outdated or current — the workbench
    /// Brew tree's formula half, so it shows all you manage like the Apps tree does.
    private var brewPackageInventory: [BrewInstalledFormula] = []
    private(set) var brewInventoryPrefix: String?
    private(set) var brewFormulae: [BrewInstalledFormula] {
        get {
            let hidden = brewHiddenCaskNames
            return brewPackageInventory.filter {
                $0.kind != .cask || $0.missingAppPath != nil || !hidden.contains($0.name)
            }
        }
        set { brewPackageInventory = newValue }
    }
    /// The app casks a brew run must leave alone now: listed only because their
    /// apps found no source, and one of those apps is no longer at Homebrew's
    /// record on disk. Read at the run, not from the scan.
    private func brewAppCasksChangedOnDisk() -> Set<String> {
        Set(brewAppCasks.filter { !BrewAppCask.onDiskAtRecord($0) }.map(\.row.name))
    }

    /// Official casks whose apps have rows, from the last brew read. Each is a
    /// package row only while those rows found no update source.
    private var brewAppCasks: [BrewAppCask] = [] {
        didSet { cachedHiddenCasks = nil }
    }

    @ObservationIgnored private var cachedHiddenCasks: (checked: Bool, ignored: Set<String>, names: Set<String>)?

    /// The cask package rows to leave out: those an app row updates through
    /// Homebrew, and the app casks whose apps have an update route of their own
    /// (or have not been checked yet) — `BrewAppCask.unclaimed`.
    private var brewHiddenCaskNames: Set<String> {
        // Read the observed inputs even on a cache hit: each view that uses the
        // package inventory must still be invalidated when ownership changes.
        let rows = results
        let casks = brewAppCasks
        let checked = answeredThisLaunch
        let ignored = prefs.ignoredKeys
        if let cachedHiddenCasks, cachedHiddenCasks.checked == checked, cachedHiddenCasks.ignored == ignored {
            return cachedHiddenCasks.names
        }
        let unclaimed = BrewAppCask.unclaimed(casks, rows: rows, checked: checked, isIgnored: prefs.isIgnored)
        let claimed = rows.compactMap { row in
            row.remote?.sourceName == "Homebrew" ? row.remote?.sourceIdentifier : nil
        }
        let suites = Set(casks.filter(\.isSuite).map(\.row.name))
        let names = Set(claimed).union(casks.map(\.row.name).filter { !unclaimed.contains($0) }).subtracting(suites)
        cachedHiddenCasks = (checked, ignored, names)
        return names
    }
    /// Installed third-party-tap formulae/casks brew wouldn't read from their tap
    /// (e.g. the tap isn't trusted). No read above can say whether they're outdated,
    /// and brew's own listings drop them silently — see `BrewUncheckedPackage`.
    private(set) var brewUnchecked: [BrewUncheckedPackage] = []
    /// Installed casks Homebrew deprecated or disabled — see `BrewCaskLifecycle`.
    private(set) var brewCaskLifecycles: [BrewCaskLifecycle] = []
    /// The latest check failed; the existing versions and actions remain usable.
    private(set) var brewReadError: String?
    /// What nodejs.org, nodejs/Release and php.net say about the installed
    /// Node.js and Homebrew PHP (`RuntimeSecurityReport`), for the formula pane
    /// and the npm packages' Node fact. Re-read with each brew read.
    private(set) var runtimeSecurity = RuntimeSecurityReport()
    /// Bumped per brew read; a report from an earlier read is dropped.
    private var runtimeSecurityGeneration = 0

    /// A HEAD install's upstream check, as the user last asked for it.
    enum HeadCheckState: Equatable {
        case checking
        /// What upstream answered, for the version this answer was about — a
        /// rebuilt HEAD (a new `HEAD-<commit>`) is a different question.
        case answered(BrewHeadCheckResult, version: String, at: Date)
    }

    /// By formula name. Only ever filled by `checkHeadUpstream`, which the user
    /// starts: nothing here asks upstream on its own (see `BrewHeadInstall`).
    private(set) var headChecks: [String: HeadCheckState] = [:]

    /// The answer for this install's current version, if one was asked for.
    func headCheck(for head: BrewHeadInstall) -> HeadCheckState? {
        switch headChecks[head.name] {
        case .checking: .checking
        case .answered(let result, let version, let at) where version == head.version:
            .answered(result, version: version, at: at)
        default: nil
        }
    }

    /// Whether the detail pane offers "Check Upstream" for it: a git upstream
    /// always (no token involved), a GitHub one only with a token — anonymous
    /// requests share 60 an hour with every other GitHub check — and never for
    /// a keg that names no commit, or an svn/hg/… upstream.
    func canCheckHeadUpstream(_ head: BrewHeadInstall) -> Bool {
        guard head.commit != nil else { return false }
        switch head.upstream {
        case .github: return hasGitHubToken
        case .git: return true
        case .other: return false
        }
    }

    func checkHeadUpstream(_ head: BrewHeadInstall) async {
        guard canCheckHeadUpstream(head), headChecks[head.name] != .checking else { return }
        headChecks[head.name] = .checking
        let result = await BrewHeadCheck.check(head)
        headChecks[head.name] = .answered(result, version: head.version, at: Date())
        Log.app.info("brew HEAD check \(head.name, privacy: .public) \(head.version, privacy: .public): \(String(describing: result), privacy: .public)")
    }

    /// The deprecated or disabled cask that installed this app, matched on the
    /// path brew recorded for the cask's `app` artifact. Any row, whichever source
    /// checks the app.
    func brewCaskLifecycle(for result: UpdateResult) -> BrewCaskLifecycle? {
        let path = result.app.path.standardizedFileURL.path
        return brewCaskLifecycles.first { $0.appPaths.contains(path) }
    }

    func brewCaskLifecycle(for package: BrewUncheckedPackage) -> BrewCaskLifecycle? {
        guard package.kind == .cask else { return nil }
        return brewCaskLifecycles.first { $0.matchesUncheckedPackage(package) }
    }

    /// Cask notices that need their own row in the Workbench Homebrew group.
    var brewStandaloneCaskLifecycles: [BrewCaskLifecycle] {
        brewStandaloneCaskLifecycles(for: brewFormulae)
    }

    func brewStandaloneCaskLifecycles(for packages: [BrewInstalledFormula]) -> [BrewCaskLifecycle] {
        guard !brewCaskLifecycles.isEmpty else { return [] }
        // A warning without an app artifact cannot overlap an application row.
        var appPaths = Set<String>()
        if brewCaskLifecycles.contains(where: { !$0.appPaths.isEmpty }) {
            appPaths = Set(results.lazy.filter { !self.prefs.isIgnored($0.app) }
                .map { $0.app.path.standardizedFileURL.path })
        }
        return BrewCaskLifecycle.standaloneWarnings(
            brewCaskLifecycles, packageRows: packages, uncheckedRows: brewUnchecked, appPaths: appPaths)
    }
    /// Whether Homebrew is installed at all (cached once — install state doesn't
    /// change mid-session). Lets the menu reserve the brew row's space from the very
    /// first paint for brew users, so the async `brew outdated` result lands in place
    /// instead of inserting a row and shifting clicks.
    let brewInstalled = BrewFormulaService.isAvailable
    /// Flips true once the first `brew outdated` check returns. Until then the menu
    /// shows a "checking" placeholder of the same height as the real row.
    private(set) var brewChecked = false
    /// True while `brew upgrade --formula` is running.
    private(set) var brewUpgrading = false
    /// Last brew-upgrade failure, surfaced under the row; cleared on the next run.
    private(set) var brewUpgradeError: String?
    /// Streamed tail of the running upgrade, shown as a one-line progress note.
    private(set) var brewUpgradeNote: String?
    /// Bulk-upgrade progress: how many of the targeted formulae have finished
    /// pouring, and how many were targeted. Both 0 when no bulk run is active.
    /// Drives the "x/n" readout (popover footer + workbench header) so the bulk
    /// run shows real progress, not just a spinner.
    private(set) var brewUpgradeDone = 0
    private(set) var brewUpgradeTotal = 0
    /// Formula names with a per-row `brew upgrade` in flight (drives the row spinner).
    private(set) var upgradingFormulae: Set<String> = []
    /// Per-formula upgrade failures, keyed by formula name; cleared on the next run.
    private(set) var formulaUpgradeErrors: [String: String] = [:]
    /// Live tail of a per-formula `brew upgrade`'s output (the "Downloading… / Pouring"
    /// line), keyed by formula name — so the row shows real progress instead of a bare
    /// spinner. Cleared when the upgrade finishes.
    private(set) var formulaUpgradeNotes: [String: String] = [:]
    /// The Cancel of each brew upgrade we run — a formula row's, and Upgrade
    /// All's — keyed by its job id (`formulaJobID`, `upgradeAllJobID`)
    /// (`InstallCancelState`): live while it waits out a background
    /// `brew update` and while brew downloads ahead
    /// (`BrewFormulaService.upgrade(formula:)`, `upgradeAll(casks:)`), greyed
    /// once the upgrade itself started (its `InstallCommit`). Cleared when the
    /// run ends.
    private(set) var brewCancels: [String: InstallCancelState] = [:] {
        didSet { smoothBrewCancelRows() }
    }
    /// `brewCancels` as the rows draw them (`InstallRowSmoothing`): an
    /// accepted cancel says "Cancelling…" only once it has lasted
    /// `InstallRowSmoothing.cancellingDelay`, as a tool row's does.
    private(set) var brewCancelRows = InstallRowSmoothing<String>.Output()
    @ObservationIgnored private var brewCancelSmoothing = InstallRowSmoothing<String>()
    @ObservationIgnored private var brewCancelWake: Task<Void, Never>?

    /// A newer Homebrew release to offer `brew update` for, at the top of the
    /// workbench Brew tree. nil = show nothing — including when the user disabled
    /// auto-update or their config couldn't be read (`HomebrewSelfUpdateCheck`).
    private(set) var homebrewSelfUpdate: HomebrewSelfUpdate?
    /// The user's shell-exported `HOMEBREW_*` variables from the same check, passed
    /// to the `brew update` it offers.
    private var homebrewUpdateEnvironment: [String: String] = [:]
    /// Bumped by every check; a check only applies its outcome if it is still the
    /// latest one started. See `checkHomebrewSelfUpdate`.
    private var homebrewCheckGeneration = 0
    /// The same for `readBrewFormulae`. Its reads no longer overlap (`brewLane`
    /// runs one at a time), so this only guards a read against one started
    /// after it — kept as the floor under that rule.
    private var brewRefreshGeneration = 0

    /// What the UI's triggers go to: a view says what happened
    /// (`refreshes.handle(.popoverOpen)`) and each lane decides for itself. A new
    /// thing to refresh is a new lane added here, with its own policy.
    @ObservationIgnored private(set) lazy var refreshes: RefreshLanes = {
        let lanes = RefreshLanes()
        lanes.add(appsLane)
        lanes.add(brewLane)
        lanes.add(homebrewSelfUpdateLane)
        lanes.add(cliTools.lane)
        lanes.add(remoteLinux.lane)
        return lanes
    }()
    /// The brew package list. One read at a time: an open of the popover, the
    /// workbench's open and every focus, a background tick and each brew action
    /// all ask for one, and each read is 9 `brew` runs (`installedLeaves`: `leaves`,
    /// `list --formula --versions`; `installedReport`: `list --formula --full-name`,
    /// `info --json=v2 --installed`, `list --formula --versions` again, `formulae`,
    /// `casks`; `outdated`; `outdatedCasks`), 10 when brew could not load some
    /// package from its tap (`tap-info`, to say why; a homebrew/core orphan alone
    /// does not need it). CPU, user+sys from `/usr/bin/time -l`, each of those
    /// commands run alone (`HOMEBREW_NO_AUTO_UPDATE=1`) three times on 2026-10-18,
    /// Homebrew 7.0.9 on an M3 Max: the 9 runs sum to 2.85–3.00 s (`list --formula
    /// --versions` counted twice), each of them 0.11–0.73 s; `tap-info` alone is
    /// 1.71–1.82 s, so a 10-run read is 4.56–4.82 s. That is CPU, not wall time:
    /// the commands overlap, and wall time depends on load. Seven popover opens in
    /// five seconds spawned ~69 `brew` children (observed 2026-10-14, not
    /// re-measured). A trigger during a read is decided after it, so a re-read
    /// after an upgrade still reads the upgraded state.
    @ObservationIgnored private(set) lazy var brewLane = RefreshLane(
        "brew",
        decide: { [weak self] trigger in self?.brewDecision(trigger) ?? .skip(because: "model gone") },
        work: { [weak self] in await self?.readBrewFormulae() })
    /// The app list: a full round (`refresh(intent:)`, a disk scan and every
    /// app's networked check) or a network-free rescan (`refreshLocal`), decided
    /// by `AppsRefreshPolicy` and never two at once. Every trigger goes through
    /// here; both functions are private so nothing can go round it. Three steps
    /// of our own flows call them directly, on purpose: the post-batch sweep
    /// after Update All and the drain of a deferred rescan once installs settle
    /// (`performLocalRescan`, guard-free by design — queued behind a round, a
    /// finished row would sit at 100% for its length), and a notification's
    /// Relaunch, which re-reads disk before deciding (`restart(byID:)`).
    @ObservationIgnored private(set) lazy var appsLane = RefreshLane<AppsRefreshPlan>(
        "apps",
        decide: { [weak self] trigger in
            guard let self else { return .skip(because: "model gone") }
            return AppsRefreshPolicy.decide(
                trigger, hasResults: !self.results.isEmpty, owesTestFlightRead: self.owesTestFlightRead)
        },
        merge: { $0.merged(with: $1) },
        work: { [weak self] plan in
            guard let self else { return }
            switch plan {
            case .full(let intent): await self.refresh(intent: intent)
            // Unattended: the watcher's and the backstops' path, which defers to
            // an install in flight and clears what it can meanwhile.
            case .local(unattended: true): await self.backgroundLocalRescan()
            case .local(unattended: false): await self.refreshLocal(unattended: false)
            }
        })
    private enum HomebrewSelfUpdateRefresh: Sendable {
        case full
        case installedVersion
    }

    private static let brewFormulaUpgradeAction = "brew formula upgrade"

    /// Whether Homebrew itself has an update to offer (`checkHomebrewSelfUpdate`).
    @ObservationIgnored private lazy var homebrewSelfUpdateLane = RefreshLane(
        "homebrew-self-update",
        decide: { [weak self] trigger in self?.homebrewSelfUpdateDecision(trigger) ?? .skip(because: "model gone") },
        merge: { current, next in current == .full ? current : next },
        work: { [weak self] refresh in
            switch refresh {
            case .full: await self?.checkHomebrewSelfUpdate()
            case .installedVersion: await self?.refreshInstalledHomebrewVersion()
            }
        })
    /// True while `brew update` is running.
    private(set) var homebrewUpdating = false
    /// Streamed tail of the running `brew update`.
    private(set) var homebrewUpdateNote: String?
    /// Last `brew update` failure (or a run that left Homebrew behind); cleared on the next run.
    private(set) var homebrewUpdateError: String?
    /// The background schedule's `brew update` (`backgroundRefreshHomebrew`).
    /// Made on first use: its seams reach back into this model.
    @ObservationIgnored private var homebrewBackgroundUpdate: HomebrewBackgroundUpdate?
    /// A background `brew update` under way, which our own brew runs wait out
    /// (`afterBackgroundHomebrewUpdate`).
    @ObservationIgnored private var backgroundHomebrewUpdateTask: Task<HomebrewBackgroundUpdate.Outcome, Never>?
    /// Homebrew's release list, fetched when its self-update row is first selected
    /// and kept for the session, as `CLIToolsModel.releaseNotes` keeps a tool's.
    @ObservationIgnored private var homebrewReleaseNotesCache: Changelog?

    /// Lazily-fetched release notes per formula, loaded only when a formula is
    /// selected in the workbench — so a long outdated list never burns the GitHub
    /// rate limit up front. Version-keyed (see `FormulaReleaseStore`): the version a
    /// formula's notes are wanted for can move under a running session, and the
    /// entry left from the previous one must read as a miss rather than be served
    /// against the new version.
    private var formulaReleases = FormulaReleaseStore()
    private let formulaReleaseService = BrewFormulaReleaseService()

    func formulaReleaseState(for package: BrewInstalledFormula, version: String) -> FormulaReleaseStore.State? {
        formulaReleases.state(name: package.key, version: version)
    }

    private let sparkleInstaller = SparkleInstaller()
    private let homebrewInstaller = HomebrewInstaller()
    private let packageInstaller = PackageInstaller()
    private let packageRunner = HelperPackageRunner.live
    private let vendorInstaller = VendorInstaller()
    /// Drives the privileged helper (root daemon) that runs `mas` without a
    /// password prompt; `masInstaller` routes its mas calls through it. The same
    /// client backs the Settings "Enable…" UI and the `canAutoInstall` gate.
    let helperClient = PrivilegedHelperClient()
    @ObservationIgnored private lazy var masInstaller = MASInstaller(runner: HelperShellRunner(
        requireApproval: { [weak helperClient = self.helperClient] in
            guard let helperClient else { throw CancellationError() }
            return try await helperClient.requireApprovalForInstall()
        }))
    /// Names the build a root-run Sparkle installer staged (#588). See
    /// `computeSelfUpdateStaging`.
    private let stagedVersionReader = HelperStagedVersionReader.live
    private let appStoreAXInstaller = AppStoreAXInstaller()

    /// Drives the App Management drag-to-authorize panel (vendored PermissionFlow)
    /// when an install is blocked by the privacy gate. Lazy so we only spin up the
    /// panel/window-tracking machinery the first time we actually hit a denial.
    @ObservationIgnored private lazy var permissionFlow = PermissionFlow.makeController()
    /// During a batch, a stale App Management preflight can make several parallel
    /// installs fail together. Show the permission guide once for that wave
    /// (`OncePerBatchPrompt`).
    @ObservationIgnored private var appManagementPermissionPrompt = OncePerBatchPrompt()
    /// Same for the App Store helper: a batch of App Store updates all fail on the
    /// same unusable helper, and three identical dialogs would be worse than none.
    @ObservationIgnored private var helperApprovalPrompt = OncePerBatchPrompt()

    /// User settings (token, concurrency, ignore list, backups…). Read live on
    /// each refresh so a change made in the Settings window takes effect next check.
    let prefs: Preferences

    /// A Settings section another window wants to deep-link to — set by onboarding's
    /// "Set Up GitHub…" before it opens Settings. `SettingsView` consumes and clears
    /// it on appear/change, so the window lands on that tab instead of General.
    var requestedSettingsSection: SettingsView.Section?
    /// And which card on that page, when the link was about one setting rather
    /// than the page it lives on (`SettingsAnchor`). Cleared by the page that acts
    /// on it, not here — `requestedSettingsSection` is cleared by `SettingsView`
    /// once the page is selected, which is earlier than this one can be honoured.
    var requestedSettingsAnchor: SettingsAnchor?

    /// An app the workbench should jump to — set by the menu-bar row's "Changelog"
    /// item (the result `id`, i.e. the app path) before it opens the workbench.
    /// `WorkbenchWindowView` consumes and clears it on appear/change, selecting that
    /// app in the sidebar instead of defaulting to the first row.
    var requestedWorkbenchAppID: String?
    /// The same kind of request for the Brew tree's unchecked packages — set by the
    /// popover's "not checked" tip. `WorkbenchWindowView` consumes and clears it,
    /// expanding the Brew tree and scrolling to and highlighting those rows.
    var requestedWorkbenchBrewUnchecked = false
    /// The same kind of request for the CLI tab — set by clicking the popover's
    /// "Other tools" row. The workbench consumes and clears it, switching to that
    /// tab with the "Other tools" level open.
    var requestedWorkbenchCLITools = false
    /// The same for the popover's Homebrew row: the CLI tab with the Homebrew
    /// group open. With one request for both rows, a click on Homebrew's landed on
    /// another tool's row with Homebrew's packages hidden (review, #1008).
    var requestedWorkbenchHomebrew = false
    /// A suite member's parent package row, with a tap-qualified name where
    /// applicable. Consumed by the workbench after that row is available.
    var requestedWorkbenchHomebrewCask: String?
    /// The same for a row on the popover's tool groups' page: the tag of the
    /// copy the workbench selects, which opens its level and scrolls to it.
    var requestedWorkbenchCLITool: String?

    /// Whether a GitHub token resolved (explicit, env, or `gh` login) under the
    /// credentials in use now — the latest `resolvedGitHubToken`, which a round,
    /// a recheck's miss, or a change in Settings (`gitHubCredentialsChanged`)
    /// writes. Drives the aggregate rate-limit banner: false + several
    /// rate-limited rows ⇒ nudge the user to add a token. False until the first
    /// resolve (the banner also requires rate-limit errors, which only exist
    /// after a check).
    private(set) var hasGitHubToken = false {
        didSet { syncCLIToolsGitHubBudget() }
    }

    /// Whether GitHub requests go out with our token now
    /// (`GitHubRateLimitGate.Credential.inUse`): once GitHub rejected it, the
    /// anonymous budget is the one being spent and the one whose pause counts.
    /// (A round's start tries the token again while `gitHubTokenRejected` stays
    /// up; until the round says, this keeps to the budget the last one spent.)
    var gitHubRequestsCarryToken: Bool {
        GitHubRateLimitGate.Credential.inUse(
            tokenResolved: hasGitHubToken, tokenRejected: gitHubTokenRejected) == .token
    }

    /// Which budget uv, bun and mise would spend — ours or the anonymous one —
    /// and how long each is closed, for the CLI rows' one-click.
    private func syncCLIToolsGitHubBudget() {
        cliTools.updatersGetOurToken = gitHubRequestsCarryToken
        cliTools.gitHubPause = gitHubPause
    }

    /// Until when each GitHub API budget is closed (`GitHubRateLimitGate`): no
    /// request on it goes out before then, a retry included. Read from the gate
    /// whenever it changes (`watchGitHubGate`), and dropped at its time.
    private(set) var gitHubPause: [GitHubRateLimitGate.Credential: Date] = [:]
    /// Which of the closed budgets are closed for a secondary limit rather than
    /// a spent one: the banner says GitHub is throttling for those, and only
    /// names a spent budget when it really is spent (`closures()`).
    private(set) var gitHubThrottled: Set<GitHubRateLimitGate.Credential> = []
    /// The pause on the budget the app's GitHub rows spend: the token's while
    /// requests carry it (`gitHubRequestsCarryToken`), else the anonymous one.
    /// Nil when that budget is open.
    ///
    /// Not the later of both budgets. An answer can be credited to the other one
    /// (`GitHubRateLimitGate.answered`), and taking the later deadline would
    /// then hold every retry for that hour while the token has room — including
    /// the retry a user runs right after adding one. A row retried against a
    /// budget that cannot answer fails exactly as its check did; the banner is
    /// where both budgets are named and timed.
    var gitHubPausedUntil: Date? {
        gitHubPause[gitHubRequestsCarryToken ? .token : .anonymous]
    }
    @ObservationIgnored private var gitHubPauseExpiry: Task<Void, Never>?

    /// Follow the gate for as long as the model lives: each time a budget
    /// closes or reopens, read until when, and wake again at that time.
    private func watchGitHubGate() {
        guard let gate = GitHubRateLimitGate.active else { return }
        Task { @MainActor [weak self] in
            await self?.readGitHubPause(from: gate)
            for await _ in gate.changes {
                guard let self else { return }
                await self.readGitHubPause(from: gate)
            }
        }
    }

    private func readGitHubPause(from gate: GitHubRateLimitGate.Store) async {
        let closures = await gate.closures()
        gitHubPause = closures.mapValues(\.until)
        gitHubThrottled = Set(closures.filter {
            if case .secondary = $0.value.reason { return true }
            return false
        }.keys)
        syncCLIToolsGitHubBudget()
        gitHubPauseExpiry?.cancel()
        guard let next = gitHubPause.values.min() else { return }
        gitHubPauseExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 1))
            guard !Task.isCancelled, let self else { return }
            await self.readGitHubPause(from: gate)
        }
    }

    /// GitHub rejected the token (`401`) this round, or the last one: the
    /// round carries on without it (`GitHubCredentials`). Drives the popover's
    /// "GitHub rejected your token" banner and Settings › GitHub's token area.
    /// Kept through a round's start, which tries the token again, so the banner
    /// does not blink off and on with every refresh while the token stays
    /// rejected; a round that ends without a rejection clears it, and so does a
    /// change in Settings.
    private(set) var gitHubTokenRejected = false {
        didSet { syncCLIToolsGitHubBudget() }
    }

    /// How many times the GitHub credentials changed in Settings — the observable
    /// face of `GitHubCredentials.generation`, which views cannot watch. The
    /// budget card keys on it: the change lands in an `onChange`, after the page
    /// already drew, and the card would otherwise show the old token's windows
    /// until its next 5-second tick.
    private(set) var gitHubCredentialChanges = 0

    /// The most recent GitHub token resolution: the token (nil when none was
    /// found) and the explicit Settings value it was resolved under.
    ///
    /// Per-app rechecks reuse this rather than resolving again. With no explicit
    /// token and no env var — the zero-config `gh` login case, which is the common
    /// one — `GitHubToken.resolve` shells out to `gh auth token`, and one Update
    /// click runs two rechecks (the pre-install guard and the post-install
    /// re-read): two subprocesses per click for an answer the full check a minute
    /// earlier already had (issue #226).
    ///
    /// Invalidation is by comparison, not by event: a recheck reuses the entry only
    /// while `explicit` still equals what Settings holds, so a token pasted or
    /// cleared there takes effect on the very next recheck, and every full refresh
    /// re-resolves regardless and overwrites this (unless the credentials changed
    /// while it ran — see `gitHubCredentialsChanged`). The one change this cannot see
    /// is the `gh` CLI's own login moving underneath us — `gh auth login` after
    /// launch reaches the next full check, not the next install; until then a
    /// recheck runs unauthenticated, exactly as a full check would have before the
    /// login. Not read by the UI; the banner reads `hasGitHubToken`.
    ///
    /// `usesCLI` is compared the same way: turning the GitHub CLI's sign-in off in
    /// Settings must not leave a recheck sending the `gh` token resolved before.
    private struct ResolvedGitHubToken {
        let generation: Int
        let explicit: String?
        let usesCLI: Bool
        let token: String?
    }
    @ObservationIgnored private var resolvedGitHubToken: ResolvedGitHubToken? {
        didSet { hasGitHubToken = resolvedGitHubToken?.token != nil }
    }

    /// Background auto-check loop; nil when the frequency is "manual".
    private var scheduler: Task<Void, Never>?
    /// Whether this run has already posted the "automatic update checks
    /// suspended" notification (`CheckSchedule.announcesDeferral`). In memory
    /// only: once per app run.
    @ObservationIgnored private var announcedCheckDeferral = false

    /// Held while the auto-check loop is armed so macOS App Nap can't suspend it.
    /// Without this, a menu-bar (accessory) app with no open window gets napped when
    /// idle and its `Task.sleep` ticks are throttled/stalled — so the periodic check
    /// never fires and the icon sits on its zero-badge state until you click the
    /// menu (which wakes the app and forces a refresh). `…AllowingIdleSystemSleep`
    /// defeats App Nap but still lets the Mac sleep normally when idle.
    @ObservationIgnored private var napAssertion: (any NSObjectProtocol)?

    /// Watches the app install dirs so a *background* self-update (Chrome's
    /// Keystone, a Sparkle/Squirrel app, brew) flips the Restart badge promptly,
    /// without waiting for a menu open or the next networked check. Both this and
    /// the periodic backstop below are network-free — they just trigger
    /// `refreshLocal` (disk rescan + restart/staging recompute).
    @ObservationIgnored private var appDirWatcher: AppDirectoryWatcher?
    /// The watcher on TestFlight's own store, and the store state it has already
    /// reacted to. The bookkeeping is the watcher's own on purpose: it answers "have
    /// I already re-read this store", which nothing else in here needs, and keeping it
    /// local means no other read path has to remember to update it.
    @ObservationIgnored private var testFlightStoreWatcher: AppDirectoryWatcher?
    @ObservationIgnored private var lastStoreStampWatched: Date?
    @ObservationIgnored private var testFlightStoreSettling = false

    /// The local-signal poll: how often, and the task running it.
    ///
    /// Both reads are local sqlite — TestFlight's store and Notification Center's —
    /// measured together at about 15 ms, so this costs roughly 22 seconds of CPU a day
    /// and no network at all. The hourly sync it feeds already spends ~40 s of CPU and
    /// ~17 MB, so the poll is cheaper than the thing it makes punctual.
    @ObservationIgnored private let testFlightPollInterval: Duration = .seconds(60)
    @ObservationIgnored private var testFlightPollTimer: Task<Void, Never>?
    /// Watches the preference files behind `ChannelBinding` so flipping a channel
    /// toggle inside the vendor app itself (Surge's "Include beta builds",
    /// Tailscale's Unstable switch) re-checks that row promptly. Separate from
    /// `appDirWatcher` because it watches different roots and runs a different,
    /// much narrower pass — see `ChannelBinding.preferenceWatchPaths`.
    @ObservationIgnored private var channelPrefsWatcher: AppDirectoryWatcher?
    /// Slow backstop in case an FS event is missed (a dir we don't watch, a
    /// coalesced burst we never saw). Re-derives restart state on a lazy cadence.
    @ObservationIgnored private var localRescanTimer: Task<Void, Never>?
    private let localRescanInterval: Duration = .seconds(180)  // 3 min
    /// Coalesce background-triggered rescans: a flurry of FS events plus a timer
    /// tick shouldn't stack up redundant scans on top of each other.
    @ObservationIgnored private var localRescanRunning = false
    /// Set when a background rescan (FS watcher / backstop) was requested but skipped
    /// because an install was in flight — `refreshLocal` would have dropped it anyway
    /// (and a rescan mid-install could churn a spinner row). We remember it and drain
    /// it the moment installs settle, so an app that self-updates *externally* while
    /// we're installing something else (Chrome's Keystone applying a new build during
    /// an "Update All") clears its stale "update available" row at once, instead of
    /// lingering until the next slow backstop tick.
    @ObservationIgnored private var localRescanDeferred = false

    /// `NSWorkspace` launch/terminate observers, the *backup* source for
    /// `runningBundleIDs` (see `armRunningAppsMonitor`). Retained for the app's
    /// lifetime (the single model never deallocates), so they stay registered
    /// without explicit teardown.
    @ObservationIgnored private var runningAppObservers: [NSObjectProtocol] = []
    /// KVO on `NSWorkspace.runningApplications` — the primary source. Held because
    /// an `NSKeyValueObservation` unregisters itself when it is released, so
    /// dropping this handle would silently switch the running dot back to the
    /// unreliable notifications and nothing would look broken until an app's dot
    /// went stale.
    @ObservationIgnored private var runningAppsObservation: NSKeyValueObservation?
    /// Symlink-resolved bundle path per running process, remembered across
    /// running-apps events so `refreshRunningApps` resolves only the bundle
    /// that just appeared instead of every running one (see the type's doc for
    /// the measurement). Not observed: it is a memo, `runningAppPaths` is the fact.
    @ObservationIgnored private var runningBundlePaths = RunningBundlePathCache()
    /// Coalesces the terminate+launch burst a manual app restart emits into a single
    /// restart-info recompute (see `handleRunningAppsChange`). Cancel-and-reschedule,
    /// so a flurry of process events collapses to one `lsappinfo` read.
    @ObservationIgnored private var restartRecheckTask: Task<Void, Never>?

    /// Everything DuoUpdater did, as events: every request it made on its own —
    /// version checks, changelog fetches, the cask catalog, its own self-update —
    /// and every app update it downloaded and installed.
    ///
    /// The download ledger used to be its own `traffic.json`. It is one store now,
    /// so the two accounts of one install cannot drift; the legacy file is read
    /// once at launch and then left untouched as the user's own copy.
    private let eventStore = EventStore.shared

    /// What the Requests tab draws: the answer to the query it is currently
    /// showing, not a lifetime total. Derived in Core (see ``RequestLogSummary``)
    /// rather than in the view, because every figure on it is a rule and
    /// `App/Sources` has no test target.
    private(set) var requestSummary: RequestLogSummary = .empty
    /// The matching rows, newest first, capped at ``requestLogLimit``.
    private(set) var requestLog: [DuoEvent] = []
    /// Everything the store is holding, filter or no filter — the footprint line,
    /// which is about the file on disk and not about the question being asked.
    private(set) var retainedEventCount = 0
    /// The retention floor — the oldest event of kind `"request"` the store
    /// still holds, unfiltered by whatever query the pane is showing. `nil`
    /// means the store holds no request events at all.
    ///
    /// Set from the same `coverage(kind:)` call as ``retainedEventCount`` so
    /// the two can never disagree about which sweep of the store they
    /// describe (#460).
    private(set) var retainedEventFloor: Date?
    /// Whether the log has been read at least once.
    ///
    /// Not the same as "the log is empty", and the window has to tell them
    /// apart: before the first read both look identical, so a cold open painted
    /// "Nothing recorded yet" for a frame and then replaced it with two hundred
    /// rows.
    private(set) var requestLogLoaded = false
    private(set) var eventStoreBytes: Int64 = 0

    /// How many matching rows the window will draw.
    ///
    /// A cap rather than the whole match set: an unfiltered log on a machine that
    /// has been running for months is tens of thousands of rows, and the honest
    /// thing is to show the newest screenful-and-then-some and say so in the
    /// status bar — which is what makes the count beside it meaningful.
    static let requestLogLimit = 500

    /// Snapshot of per-app traffic for the UI, refreshed after each recorded
    /// download. Sorted heaviest-app-first by the store.
    private(set) var trafficStats: [AppTrafficStat] = []

    /// Diagnostics' detection-recipe list: the last `RecipeHealth` snapshot, nil
    /// until first read. Held here rather than in the page's own state so coming
    /// back to the page draws the list it showed last time at once, instead of a
    /// "Reading recipe health…" spinner that the whole list then replaces —
    /// which moved everything under it on every visit.
    private(set) var recipeHealth: [RecipeHealth.Entry]?

    func reloadRecipeHealth() async {
        let snapshot = await RecipeHealth.shared.snapshot()
        if snapshot != recipeHealth { recipeHealth = snapshot }
    }

    /// Updates that didn't happen, newest first, for Diagnostics' Recent failures.
    /// Read from the event store, so a failure is still there after the row's
    /// red line has been cleared by a retry, a rescan or a relaunch.
    private(set) var recentFailures: [DuoEvent] = []

    func reloadRecentFailures() async {
        recentFailures = await eventStore.events(EventQuery(kind: "failure", limit: 20)).reversed()
    }

    /// The failure the report window is showing. Set by `openFailureReport`.
    var failureReportDraft: DuoEvent?

    /// Rows whose error is the app's own translated copy of a message the user
    /// can fix themselves (not enough space), which Core's English check cannot
    /// recognise. Holds the message, so a later, different error on the row is
    /// judged on its own.
    private var userFixableErrors: [String: String] = [:]

    /// The recorded failure a row's error may offer to report: one that was
    /// kept, is not something the user can fix on their own Mac, and has not
    /// been offered before for this app, version and error.
    func reportableFailure(for result: UpdateResult) -> DuoEvent? {
        guard prefs.offerFailureReports,
              let message = installErrors[result.id],
              message != AppleDeveloperSession.expiredMessage,
              userFixableErrors[result.id] != message,
              !InstallFailureReport.isUserFixable(message),
              let event = recentFailures.first(where: {
                  $0.failure?.appID == result.app.id && $0.failure?.message == message
              }),
              let failure = event.failure,
              !prefs.askedFailureReports.contains(InstallFailureReport.promptKey(for: failure))
        else { return nil }
        return event
    }

    /// Show the report form for `event`. Counts as having asked, so the row's
    /// link does not come back for the same failure.
    func openFailureReport(_ event: DuoEvent) {
        if let failure = event.failure {
            prefs.markFailureReportAsked(InstallFailureReport.promptKey(for: failure))
        }
        failureReportDraft = event
    }

    /// Keep a failure the row is showing, so it can be reported later. Local
    /// only, like every event: nothing is sent anywhere.
    private func recordFailure(
        _ result: UpdateResult, stage: InstallFailureEvent.Stage, message: String, diagnostic: String? = nil
    ) async {
        await eventStore.append(DuoEvent(payload: .failure(InstallFailureEvent(
            appID: result.app.id,
            appName: result.app.name,
            bundleID: result.app.bundleID,
            fromVersion: result.app.shortVersion,
            toVersion: result.remote?.displayVersion,
            sourceName: result.remote?.sourceName,
            stage: stage,
            message: message,
            diagnostic: diagnostic))))
        await eventStore.flush()
        await reloadRecentFailures()
    }

    /// The aggregate the Traffic window's header reads — grand total, month
    /// buckets, per-source split. Recomputed with the snapshot rather than in the
    /// view, which would redo the whole pass on every redraw.
    private(set) var trafficSummary: TrafficSummary = .empty

    /// `trafficStats` split into apps still installed and entries whose recorded
    /// path no longer resolves. Held rather than derived in the view because the
    /// split stats each path on disk — one filesystem hit per app, which a redraw
    /// must not repeat.
    private(set) var trafficPresent: [AppTrafficStat] = []
    private(set) var trafficRemoved: [AppTrafficStat] = []
    /// Grand total bytes downloaded across every app.
    private(set) var trafficTotalBytes: Int64 = 0

    /// Per-app release history, built up over time from each check's results and
    /// persisted across runs. Only releases that arrive with a trustworthy vendor
    /// timestamp (Sparkle/GitHub/Alcove, plus any VendorProbe recipe carrying a
    /// `publishedAtPattern`) are logged.
    private let releaseTimelineStore = ReleaseTimelineStore()
    /// Snapshot of the release timelines for the UI, most-recently-released app
    /// first. Refreshed after each check records new releases.
    private(set) var releaseTimelines: [AppReleaseTimeline] = []

    @MainActor
    private func syncDockBadge() {
        AppDockBadge.sync(count: badgeCount)
    }

    // MARK: - "We updated ourselves while you weren't looking"

    /// The version DuoUpdater silently updated itself to since the user last saw
    /// release notes, or nil. Drives the bright sparkles beside the menu's version.
    ///
    /// Computed once at launch rather than on every read: the running version
    /// cannot change inside a process, and the record is cleared the moment the
    /// user opens the notes, so a stored value is the honest model.
    private(set) var silentSelfUpdate: String?

    /// The version this build reports. One place, so the menu, the notes window
    /// and the record can never disagree about what "running" means.
    static var runningSelfVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Resolve the unread-release state at launch. Seeds the record silently for a fresh
    /// install or a rollback (see `SelfUpdateNotice`), and otherwise leaves it
    /// alone — the record is what keeps the sparkles bright until it is read, so
    /// it must NOT be cleared here.
    func resolveSilentSelfUpdate() {
        let running = Self.runningSelfVersion
        if SelfUpdateNotice.shouldSeedSilently(running: running, lastSeen: prefs.lastSeenSelfVersion) {
            prefs.lastSeenSelfVersion = running
            silentSelfUpdate = nil
            return
        }
        silentSelfUpdate = SelfUpdateNotice.announcement(
            running: running, lastSeen: prefs.lastSeenSelfVersion)
        if let silentSelfUpdate {
            Log.app.notice(
                "self-update noticed: now \(silentSelfUpdate, privacy: .public), last seen \(self.prefs.lastSeenSelfVersion ?? "—", privacy: .public)")
        }
    }

    /// The user has seen the notes: stop announcing this version.
    func markSelfUpdateSeen() {
        prefs.lastSeenSelfVersion = Self.runningSelfVersion
        silentSelfUpdate = nil
    }

    /// Call from a window's `.onAppear`: keep the badge current and bring the
    /// first surfaced window to the front.
    func windowAppeared() {
        syncDockBadge()
        AppDockBadge.syncSoon(count: badgeCount)
        if NSApp.keyWindow == nil && NSApp.mainWindow == nil {
            NSApp.activate(ignoringOtherApps: true)
        }
        // The user coming back to DuoUpdater is one of the two moments we use to
        // notice a `ChannelBinding` app's channel toggle flipped in the vendor
        // app itself (see `recheckChannelSwitches`) — free unless something
        // actually changed.
        Task { await recheckChannelSwitches(trigger: "window-appeared") }
    }

    /// Call from a window's `.onDisappear`. Kept for symmetric lifecycle sites: the
    /// activation policy now follows `Preferences.hideDockIcon` (see `DockIcon`)
    /// rather than the window lifecycle, so there is nothing to undo here.
    func windowDisappeared() {
    }

    /// Bring an already-open (or just-opened) SwiftUI `Window` scene to the visual
    /// front. `openWindow(id:)` re-keys a window but, on macOS 26/27, does NOT
    /// raise its z-order above a sibling window of the same app — and when the
    /// window is *already open behind* another, its view never re-runs `.onAppear`,
    /// so the lifecycle-based ordering never fires. So every Settings open site
    /// calls this right after `openWindow` to force the order regardless of state.
    ///
    /// Matches on the SwiftUI window identifier, whose rawValue embeds the scene id
    /// (e.g. "settings-AppWindow-1"). Runs on the next runloop so the window exists
    /// for a fresh open, and after `windowAppeared`'s `activate` so our order wins.
    ///
    /// Then it **asks the window server whether that actually worked, and asks
    /// again if it did not**, which is the whole of this change. Ordering a window
    /// front is a request, and one assertion is not enough — from the popover's row
    /// menu with the Dock icon hidden (`.accessory`, the default), the first
    /// assertion left the window not in front every single time. Four consecutive
    /// opens, logged from the shipped app:
    ///
    ///     surface[1] workbench visible=true key=true front=false  policy=accessory
    ///     surface[2] workbench visible=true key=true front=true   policy=accessory
    ///
    /// `visible=true key=true front=false` is the shape of the bug: the window is
    /// open, and it is even this app's key window, and it is still not the frontmost
    /// window on screen. AppKit's own state cannot see that — `isVisible` and
    /// `isKeyWindow` both say yes — which is why this asks CoreGraphics instead. The
    /// second attempt, ~110 ms later, was in front on all four. The version that
    /// asserted once and returned failed all four, and to the user that is a menu
    /// item that does nothing.
    ///
    /// Three costs worth knowing before tuning any of the numbers. A window that is
    /// in front on the first look still needs `settledChecks` confirmations, so the
    /// cheapest path is three window-list reads over ~0.2 s — not one, and not free.
    /// A window that never gets there is chased for the full 1.2 s. And once it HAS
    /// been in front, the budget shortens to `holdAfterFront`, because past that
    /// point every re-assertion is as likely to be fighting the user who moved on as
    /// it is to be fixing the popover pushing our window back down.
    ///
    /// One loop at a time, across every scene: opening Settings and then the
    /// workbench within the same second used to leave two loops each insisting on a
    /// different window, trading places until both expired.
    func surfaceWindow(sceneID: String) {
        // Reaching the front once is not the same as being there when the user
        // looks. Logged from the shipped app, five consecutive opens all reported
        // `front on attempt 2` — and the user still saw the window fail to appear on
        // some of them. What the one-shot check cannot see is what happens *after*
        // it returns: the popover dismisses, the app stops being active, and the
        // window it just ordered up goes back down behind whatever was in front.
        //
        // So this holds the order rather than asserting it: keep checking until the
        // window has been in front for `settledChecks` checks in a row, re-asserting
        // whenever it is not, and give up at the deadline either way.
        // A monotonic clock, not `Date`: a wall-clock step (an NTP correction on a
        // machine that just woke, which is exactly when a menu-bar app gets clicked)
        // would either end the loop on its first tick or keep it re-ordering the
        // window for the length of the step.
        var deadline = ContinuousClock.now.advanced(by: .milliseconds(1200))
        let holdAfterFront = Duration.milliseconds(400)
        let settledChecks = 3          // ~0.3 s of staying put
        var attempts = 0
        var consecutiveFront = 0
        var everFront = false

        surfaceGeneration &+= 1
        let generation = surfaceGeneration

        func tick() {
            // Superseded by a later surface request — for this scene or another one.
            guard generation == surfaceGeneration else { return }
            attempts += 1
            guard let window = NSApp.windows.first(where: {
                ($0.identifier?.rawValue.contains(sceneID) ?? false) && $0.isVisible
            }) else {
                // Not visible *yet* is a state to wait through rather than give up
                // on: `openWindow` took 150–480 ms to return in the traces.
                if ContinuousClock.now < deadline { retry() } else {
                    Log.app.notice("surface: \(sceneID, privacy: .public) never became visible")
                }
                return
            }
            let front = Self.isFrontmostOnScreen(window)
            if front {
                if !everFront {
                    everFront = true
                    // It arrived. From here we are only guarding against being
                    // pushed back down, which happens within a few hundred ms; a
                    // full second of insisting past that just takes the front away
                    // from a user who has already moved to another app.
                    deadline = min(deadline, .now.advanced(by: holdAfterFront))
                }
                consecutiveFront += 1
                if consecutiveFront >= settledChecks {
                    // `isFrontmostOnScreen` answers true when it cannot read the
                    // window list at all, which is the right way to stop spinning
                    // and the wrong thing to call "settled": this log line is the
                    // only evidence this code leaves, and it must not claim a window
                    // is in front when nothing was able to look.
                    Log.app.notice("""
                        surface: \(sceneID, privacy: .public) \
                        \(Self.canReadWindowList() ? "settled in front" : "stopped — window list unreadable") \
                        after \(attempts, privacy: .public) checks
                        """)
                    return
                }
            } else if everFront, !NSApp.isActive {
                // The window arrived, the user saw it, and then activated something
                // else. That is not the popover pushing our window down — it is the
                // user, and the front belongs to whoever they just switched to.
                // Without this the loop drags them back for the rest of its budget:
                // reported from use, "if you switch away quickly it pulls you back".
                //
                // Safe as the stopping rule only because the popover now takes
                // activation when it opens (see MenuContentView), so we stay active
                // through its dismissal — the moment this guard exists to survive.
                Log.app.notice("""
                    surface: \(sceneID, privacy: .public) stopped after \
                    \(attempts, privacy: .public) checks — the user activated another app
                    """)
                return
            } else {
                // Either it never got there, or it got there and was pushed back
                // while we are still the active app — the second is the case the
                // one-shot version could not see.
                if consecutiveFront > 0 { consecutiveFront = 0 }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
            if ContinuousClock.now < deadline {
                retry()
            } else {
                Log.app.notice("""
                    surface: \(sceneID, privacy: .public) gave up after \
                    \(attempts, privacy: .public) checks, everFront=\(everFront, privacy: .public)
                    """)
            }
        }
        func retry() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick) }
        DispatchQueue.main.async(execute: tick)
    }

    /// Which surfacing loop is the live one. Bumped by every `surfaceWindow` call
    /// so an older loop — for this scene or a different one — stops on its next
    /// tick instead of fighting the newer request for the front.
    @ObservationIgnored private var surfaceGeneration = 0

    /// Whether the window server answered at all. Separates "this window is in
    /// front" from "nothing could be read", which `isFrontmostOnScreen` deliberately
    /// collapses so the caller stops retrying.
    private static func canReadWindowList() -> Bool {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                   kCGNullWindowID) as? [[String: Any]] != nil
    }

    /// Whether the window server has this window in front of every other ordinary
    /// on-screen window. The rule itself is `WindowOrder.isFrontmost`, in Core where
    /// it can be tested; this only reads the list.
    private static func isFrontmostOnScreen(_ window: NSWindow) -> Bool {
        // `.optionOnScreenOnly`, NOT `.optionAll`: only the on-screen list is
        // ordered front-to-back. Measured with Claude frontmost —
        //   .optionAll         : Excel > Messages > Finder > Zed > Claude > …
        //   .optionOnScreenOnly: Claude > Excel > App Store > …
        // — so reading `.optionAll` as a z-order is reading a list that isn't one,
        // and this check would answer about window creation order instead. A window
        // that is not on screen is simply absent from the list, which is the right
        // answer here: not visible is not in front.
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]]
        else { return true }   // can't tell → don't spin
        let windows = raw.map {
            WindowInfo(
                number: $0[kCGWindowNumber as String] as? Int ?? -1,
                layer: $0[kCGWindowLayer as String] as? Int ?? -1,
                isOnScreen: $0[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
        return WindowOrder.isFrontmost(window.windowNumber, in: windows)
    }

    // MARK: - Accessibility trust polling

    @ObservationIgnored private var trustPollTask: Task<Void, Never>?
    @ObservationIgnored private var trustPollers = 0
    @ObservationIgnored private var trustObserver: NSObjectProtocol?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    /// Set while a drag-panel is up, so the moment we detect the corresponding grant we
    /// can dismiss that now-pointless panel. All three are detectable — Accessibility via
    /// `AXIsProcessTrusted()`, App Management via the `TCCAccessPreflight` SPI, Full
    /// Disk Access by opening files only it opens (`FullDiskAccessProbe`).
    @ObservationIgnored private var awaitingAccessibilityGrant = false
    @ObservationIgnored private var awaitingAppManagementGrant = false
    @ObservationIgnored private var awaitingFullDiskAccessGrant = false

    /// Refresh the mirrored permission states once, and auto-dismiss a drag-panel whose
    /// grant just landed. Cheap: `AXIsProcessTrusted()`, a `TCCAccessPreflight` call, and
    /// four file opens — measured 2026-09-10 at about 20–70 µs for the four, granted or
    /// refused. It also reads `SMAppService.status`, which the "Cheap" above used to
    /// leave out — once, and off the main thread: the query lands after this returns
    /// (`refreshHelperStatus()`). The Welcome and Settings panes poll this every
    /// 1.5 s, but pass `queryingHelper: false` once the helper is enabled (see
    /// `beginTrustPolling()`).
    ///
    /// Caveat we can't engineer around for *Accessibility*: TCC reflects a *grant* to a
    /// running process live, but a *revocation* is cached — `AXIsProcessTrusted()` keeps
    /// returning true for a process that has already used Accessibility until it
    /// relaunches. So that flips false→true on its own but true→false only after a
    /// restart. (App Management goes through `tccd` each call, so it tracks both ways
    /// better.) The distributed-notification hook below catches changes promptly.
    func refreshPermissionStatus(queryingHelper: Bool = true) {
        let trusted = AppStoreAXInstaller.isTrusted
        accessibilityTrusted = trusted
        if trusted, awaitingAccessibilityGrant {
            awaitingAccessibilityGrant = false
            permissionFlow.closePanel(returnToPreviousApp: true)
        }

        let appMgmt = TCCPreflight.appManagementStatus()
        appManagementStatus = appMgmt
        if appMgmt == .granted, awaitingAppManagementGrant {
            awaitingAppManagementGrant = false
            permissionFlow.closePanel(returnToPreviousApp: true)
        }

        let fullDisk = TCCPreflight.fullDiskAccessStatus()
        let couldReadTestFlight = TCCPreflight.admitsOtherAppsData(fullDiskAccess: fullDiskAccessStatus)
        fullDiskAccessStatus = fullDisk
        if fullDisk == .granted, awaitingFullDiskAccessGrant {
            awaitingFullDiskAccessGrant = false
            permissionFlow.closePanel(returnToPreviousApp: true)
        }
        // Turned on or off while DuoUpdater runs, which it sees now that the status
        // comes from opening files rather than a preflight frozen at launch. The
        // TestFlight rows are answered again right away instead of at the next
        // refresh: granted, they can be read; revoked, they must stop claiming what
        // nothing can confirm.
        if TCCPreflight.admitsOtherAppsData(fullDiskAccess: fullDisk) != couldReadTestFlight {
            Task { await recheckTestFlightRows() }
            // And, on a grant, the other rows a turned-away read left stale —
            // Clash Mi’s, CotEditor’s and Open Screen Sharing’s channels — whose lock goes away
            // with this very change.
            if TCCPreflight.admitsOtherAppsData(fullDiskAccess: fullDisk) {
                Task { await recheckRowsFullDiskAccessTurnedAway() }
            }
        }

        // The menu also calls this on appearance, so App Store rows see approval
        // without opening Settings. Callers that act on the result immediately
        // await `refreshHelperStatus()` themselves.
        if queryingHelper { Task { await refreshHelperStatus() } }

        logPermissionsOnce()
    }

    /// The helper half of `refreshPermissionStatus()`, with the `SMAppService` query off
    /// the main thread (see `PrivilegedHelperClient.refreshStatusOffMain`).
    func refreshHelperStatus(checkPackage: Bool = false) async {
        await helperClient.refreshStatusOffMain()
        let justEnabled = helperEnabled && !helperWasEnabledOnRefresh
        helperWasEnabledOnRefresh = helperEnabled
        if !helperEnabled {
            packageHelperAvailable = false
        } else if checkPackage || !packageHelperAvailable {
            let available = await packageRunner.isAvailable()
            packageHelperAvailable = helperEnabled && available
        }
        // A row showing "→ ?" because only root can read its staged build can
        // name it now (#588) — the "?" popover's "Turn On Helper…" leads here.
        if justEnabled, helperEnabled, !armedSelfInstallers.isEmpty {
            await computeSelfUpdateStaging()
        }
    }

    /// Track AX trust while a permission-aware window (Welcome, Settings) is open, so a
    /// freshly-granted toggle reflects without a relaunch. Two signals: macOS's TCC
    /// change notification (`com.apple.accessibility.api`, fires the instant the user
    /// flips the switch) plus a slow poll as a backstop. Ref-counted; pair with `end`.
    func beginTrustPolling() {
        trustPollers += 1
        refreshPermissionStatus()
        if trustObserver == nil {
            trustObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.accessibility.api"),
                object: nil, queue: .main
            ) { [weak self] _ in
                // TCC can lag the notification slightly — re-check now and once more shortly.
                Task { @MainActor in
                    self?.refreshPermissionStatus()
                    try? await Task.sleep(for: .milliseconds(500))
                    self?.refreshPermissionStatus()
                }
            }
        }
        // Coming back to DuoUpdater from System Settings is when a helper switched
        // off in Login Items shows up, since the poll below stops asking about the
        // helper once it is enabled.
        if activationObserver == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refreshPermissionStatus() }
            }
        }
        guard trustPollTask == nil else { return }
        trustPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                // The helper only while it waits for approval. Each status read
                // is an XPC round trip to `smd`, which asks
                // `backgroundtaskmanagementd` for the item's disposition; a
                // Settings window left open behind other windows kept that going
                // every 1.5 s for hours (2026-10-16, 38 a minute for two hours).
                // During a short approval recheck, the client already has a
                // bounded status query scheduled.
                let settled = (self.helperEnabled && self.helperWasEnabledOnRefresh)
                    || self.helperClient.isConfirmingApproval
                self.refreshPermissionStatus(queryingHelper: !settled)
            }
        }
    }

    func endTrustPolling() {
        trustPollers = max(0, trustPollers - 1)
        if trustPollers == 0 {
            trustPollTask?.cancel()
            trustPollTask = nil
            if let trustObserver {
                DistributedNotificationCenter.default().removeObserver(trustObserver)
                self.trustObserver = nil
            }
            if let activationObserver {
                NotificationCenter.default.removeObserver(activationObserver)
                self.activationObserver = nil
            }
        }
    }

    /// True when the user is on the incremental App Store route, AX isn't granted, and
    /// at least one actionable App Store update is waiting on it — i.e. a setup nudge
    /// is genuinely warranted (vs. nagging users who don't use that route).
    var needsAccessibilitySetup: Bool {
        guard prefs.appStoreUpdateStrategy == .incremental, !accessibilityTrusted,
              !AppStoreGate.requiresStoreHandoff() else { return false }
        return results.contains {
            isActionableUpdate($0) && $0.remote?.appStore?.trackID != nil
        }
    }

    /// Whether a round has read the TestFlight container yet this launch. With Full
    /// Disk Access the scheduler's tick reads it too
    /// (`RefreshIntent.readsTestFlight(fullDiskAccess:)`); when that cannot be
    /// asked, the first time the user opens the menu or the workbench we read it
    /// once (`owesTestFlightRead`).
    private(set) var testFlightReadThisSession = false

    /// Whether anything may read TestFlight's store right now: only when the user
    /// has TestFlight detection on at all (`TestFlightDetection.readsStore`), and
    /// only with Full Disk Access, since without it the read cannot succeed and each
    /// attempt posts a system notice (`TCCPreflight.admitsOtherAppsData`). Asked
    /// live rather than from `fullDiskAccessStatus`, which is only kept fresh while
    /// a window shows it.
    ///
    /// The setting is asked FIRST, and not only for tidiness: off means the read was
    /// never attempted, so a Mac that also lacks the grant must not be told the
    /// permission is what is missing (`TestFlightUnboundedReason`).
    /// The same question for a trigger the user did not aim at DuoUpdater — a timer, or
    /// TestFlight being opened for its own reasons.
    ///
    /// `mayReadTestFlightStore` admits the `.unknown` Full Disk Access case, and that is
    /// right for a refresh someone asked for. It is wrong here: reading the container
    /// with nothing known about the grant is what raises macOS's "access data from other
    /// apps" prompt, and `RefreshIntent` already states the rule — "a silent check must
    /// never surface [it] unprompted". Deferring to `.scheduled` rather than restating
    /// the test keeps one rule instead of two that can drift.
    private var unattendedMayReadTestFlightStore: Bool {
        prefs.testFlightDetection.readsStoreUnattended(
            fullDiskAccess: TCCPreflight.fullDiskAccessStatus())
    }

    private var mayReadTestFlightStore: Bool {
        prefs.testFlightDetection.readsStore
            && TCCPreflight.admitsOtherAppsData(fullDiskAccess: TCCPreflight.fullDiskAccessStatus())
    }

    /// Whether opening the menu or the workbench should run the full refresh that
    /// reads TestFlight. Not without the grant: there is nothing that refresh could
    /// read, and every open would otherwise be a full networked check.
    var owesTestFlightRead: Bool { !testFlightReadThisSession && mayReadTestFlightStore }

    init(prefs: Preferences = .shared) {
        // Before anything here can ask GitHub: every request to its API passes
        // the rate-limit gate from now on (`GitHubRateLimitGate`).
        GitHubRateLimitGate.activate()
        self.prefs = prefs
        Task { await installSpace.refresh() }
        defer { watchGitHubGate() }
        // A `duo unignore` from another process (KVO in `Preferences`) has to
        // re-check what it just made visible: the copy was never checked while
        // ignored, so its row would otherwise come back with no verdict.
        prefs.onExternallyUnignored = { [weak self] keys in
            Task { @MainActor in await self?.recheckExternallyUnignored(keys) }
        }
        // Restore when we last checked so the scheduler can pick up where it left
        // off across relaunches instead of restarting the interval from zero.
        self.lastCheck = prefs.lastCheckDate
        // Restore installer packages downloaded before this launch, so a relaunch
        // doesn't turn a finished download back into an "Update" that re-fetches it.
        loadStagedPackages()
        // Register the notification delegate + actionable categories (this also
        // requests notification permission once).
        NotificationController.shared.register(model: self)
        // Load any previously recorded traffic so the stats view isn't empty on
        // launch before the first install of this session.
        Task {
            // Move `traffic.json` into the event store, once. Safe on every
            // launch: it records that it ran, and every migrated event takes an id
            // derived from its own content, so even a forced repeat replaces its
            // own rows rather than doubling a lifetime total. The source file is
            // never touched.
            await eventStore.importLegacyTraffic()
            await refreshTrafficStats()
        }
        // Delete partial downloads kept for resuming once they age out — now, for
        // whatever an earlier run or `duo` left, and on a timer from here on.
        ResumableDownloadStore.startSweeping()
        // Stale `$TMPDIR` scratch no install journal accounts for, and disk
        // images still attached under it: now, and once a day from here on.
        InstallScratchSweep.startSweeping()
        // Arm the background auto-check loop at launch — not on first menu open —
        // so a menu-bar app that's never clicked still checks on schedule.
        reschedule()
        // Watch the app dirs (+ a slow backstop) so a background self-update —
        // Chrome's Keystone staging a new build, a Sparkle app swapping itself —
        // flips the Restart badge without waiting for a menu open or networked check.
        armLocalRescan()
        // Watch TestFlight's own store, so opening TestFlight by hand updates the
        // beta rows. On a Mac that no longer gets "Ready to Test" pushes that is the
        // only fast signal there is — see `TestFlightStoreWatch`.
        armTestFlightStoreWatch()
        // Ask the local signals — the announcements especially — on their own cadence
        // instead of only after a networked check.
        armTestFlightLocalPoll()
        // Ask Apple whether the Xcode route's sign-in still holds, now and hourly,
        // so an ended session shows on the row before anyone clicks Update.
        armAppleSessionCheck()
        // While Apple usually publishes Xcode, ask the index every five minutes
        // instead of waiting for the next scheduled check.
        armXcodeReleaseWatch()
        // Track which apps are running so each row can show a live "running" dot,
        // kept current by KVO on `NSWorkspace.runningApplications`.
        armRunningAppsMonitor()
        // Did we swap ourselves out from under the user since they last read the
        // notes? Resolved once here: the running version can't change inside a
        // process, and doing it at launch means the banner is right the first time
        // the menu opens rather than after some later event.
        resolveSilentSelfUpdate()
        // Find command-line tool installs now, locally and without the network, so
        // the popover's first open already knows whether to reserve the
        // command-line tools row — the role `brewInstalled` plays for the brew
        // row. The networked check runs on the background schedule, or when the
        // popover opens.
        Task { await cliTools.scanInstalls() }
        // Every landed check, whichever path asked, may have something new to say.
        cliTools.onReport = { [weak self] in self?.notifyNewCLIToolUpdates() }
        // Who runs each tool's binary, for the running dot and the "still on the
        // old version" line: every few seconds while a window of ours is on
        // screen, once a minute otherwise (`CLIToolsModel.watchProcesses`).
        cliTools.onStaleProcesses = { [weak self] newly, changed, cleared in
            self?.notifyStaleCLIProcesses(newly, changed, cleared)
        }
        // A session left on an old copy re-checks only on the user's schedule.
        cliTools.checkInterval = { [weak self] in self?.prefs.checkFrequency.interval }
        cliTools.watchProcesses(isVisible: { Self.anyWindowOnScreen() })
        // A window of ours coming out from under another one: no open or focus
        // says so, and its marks are drawn only from a read made while a
        // window was on screen (`CLIToolsModel.liveUsage`).
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow, window.occlusionState.contains(.visible),
                  !String(describing: type(of: window)).contains("StatusBar") else { return }
            MainActor.assumeIsolated { self?.cliTools.wakeProcessWatch() }
        }
        // A rejection is reported from whichever request met it; the banner hears
        // of it on the main actor, unless the credentials changed in between.
        GitHubCredentials.shared.onRejected { [weak self] generation in
            Task { @MainActor in
                guard GitHubCredentials.shared.generation == generation else { return }
                self?.gitHubTokenRejected = true
            }
        }
    }

    /// The explicit GitHub token preference as the resolver should see it: nil when
    /// the field is empty, the raw saved value otherwise.
    private func explicitGitHubToken() -> String? {
        prefs.githubToken.isEmpty ? nil : prefs.githubToken
    }

    /// Resolve a GitHub token off the main actor, but don't let a wedged `gh auth
    /// token` hold the whole refresh hostage forever. Falling back to nil just means
    /// the check runs unauthenticated this cycle.
    private static func resolveGitHubToken(
        explicit: String?, timeout: Duration = GitHubToken.cliDeadline
    ) async -> String? {
        // Logged so a resolve is visible in `log stream`: without an explicit or env
        // token each one is a `gh auth token` subprocess, and this line is how to
        // count them per action. One per full check; none per Update click, and
        // none per menu-bar open — everything else goes through
        // `githubTokenForRecheck`, which only reaches here on a miss.
        Log.app.info("GitHub token: resolving (explicit=\(explicit != nil, privacy: .public))")
        // A settings value or an env var answers here, with no subprocess, no hop
        // and no deadline. Racing those was a regression: the hop has to be
        // ADMITTED to a Dispatch queue, and on a loaded machine admission alone
        // can outlast the deadline — which turns a token the user pasted into
        // "continuing without a token". See `GitHubToken.preresolved`.
        if let cheap = GitHubToken.preresolved(explicit: explicit) { return cheap }
        // Only `gh auth token` is left, awaited through `ChildProcess`. The detached
        // task is what `firstResult` races the deadline against, and it is not
        // cancelled when the deadline wins, so `gh` finishes into a discarded
        // result — as it did when the wait was an uncancellable Dispatch hop.
        let loader = Task.detached(priority: .utility) {
            await GitHubToken.resolve(explicit: explicit)
        }
        if let token = await firstResult(of: loader, within: timeout) {
            return token
        }
        Log.app.error("GitHub token resolve timed out — continuing without a token")
        return nil
    }

    /// A token for a request made outside the full round, and the credentials
    /// generation it belongs to.
    ///
    /// The requests carrying it must run under that generation
    /// (`GitHubCredentials.$pinnedGeneration`), as the round's do: a change in
    /// Settings can land while they are in flight, and the token they carry is
    /// still the old one. Unpinned, a 401 to the old token would be recorded as a
    /// rejection of the new credentials — stripping the new token and telling the
    /// user it was rejected — and the old token's budget would reach the card
    /// again (review, #1064).
    struct GitHubTokenForRecheck {
        let token: String?
        let generation: Int
    }

    /// The token for a per-app recheck: the most recent resolution, unless the
    /// explicit Settings value has changed since — then a fresh resolve, remembered
    /// in turn. See `resolvedGitHubToken` for what this can and cannot notice.
    ///
    /// The generation is read with the settings, in the same main-actor step, so
    /// it names the credentials the token was resolved from even when a change
    /// lands during the resolve.
    private func githubTokenForRecheck() async -> GitHubTokenForRecheck {
        let explicit = explicitGitHubToken()
        let usesCLI = prefs.useGitHubCLIToken
        let generation = GitHubCredentials.shared.generation
        if let cached = resolvedGitHubToken, cached.generation == generation,
           cached.explicit == explicit, cached.usesCLI == usesCLI {
            return GitHubTokenForRecheck(token: cached.token, generation: generation)
        }
        let token = await Self.resolveGitHubToken(explicit: explicit)
        // Not remembered when the credentials changed during the resolve: the
        // change's own resolve owns `resolvedGitHubToken`, and `hasGitHubToken`
        // with it.
        if GitHubCredentials.shared.generation == generation {
            resolvedGitHubToken = ResolvedGitHubToken(generation: generation, explicit: explicit, usesCLI: usesCLI, token: token)
        }
        return GitHubTokenForRecheck(token: token, generation: generation)
    }

    /// The one place a change to the GitHub credentials reaches the model: the
    /// Settings token saved or cleared, or the "Use the GitHub CLI’s sign-in"
    /// switch flipped (`GitHubSettingsPage` calls this for all three).
    ///
    /// Resolves again at once, so `hasGitHubToken` — and the banner that reads
    /// it — follows the new setting now rather than at the next full round. A
    /// round already in flight is left alone: it keeps the token it started with
    /// and, finishing after this, does not write its stale resolution over this
    /// one (it checks the generation first).
    func gitHubCredentialsChanged() {
        GitHubCredentials.shared.changed()
        gitHubCredentialChanges += 1
        gitHubTokenRejected = false
        let generation = GitHubCredentials.shared.generation
        let explicit = explicitGitHubToken()
        let usesCLI = prefs.useGitHubCLIToken
        Task { [weak self] in
            let token = await Self.resolveGitHubToken(explicit: explicit)
            // A later change started its own resolve, which owns the answer.
            guard let self, GitHubCredentials.shared.generation == generation else { return }
            self.resolvedGitHubToken = ResolvedGitHubToken(generation: generation, explicit: explicit, usesCLI: usesCLI, token: token)
        }
    }

    /// The ordered source stack, rebuilt per check so it picks up a token change
    /// and the App Store source re-reads the signed-in storefront region.
    private func makeSources(token: String?) async -> [any UpdateSource] {
        let credentials = alcoveCredentials()
        // First use reads the persisted source caches. Keep it off the UI actor.
        return await Task.detached(priority: .userInitiated) {
            SourceStack.make(
                githubToken: token, alcove: credentials,
                channelStore: ResolvedChannelStore.shared,
                echoedFields: EchoedFieldStore.shared)
        }.value
    }

    /// Alcove's licensed-update credentials, or nil if either secret is missing
    /// (then the public vendor probe handles Alcove, lagging).
    private func alcoveCredentials() -> AlcoveUpdateSource.Credentials? {
        let key = prefs.alcoveLicenseKey
        let instance = prefs.alcoveInstanceID
        guard !key.isEmpty, !instance.isEmpty else { return nil }
        return AlcoveUpdateSource.Credentials(licenseKey: key, instanceID: instance)
    }

    /// Pull the latest per-app traffic snapshot out of the store onto the main
    /// actor for the UI.
    private func refreshTrafficStats() async {
        let snapshot = await eventStore.appTrafficStats()
        let total = snapshot.reduce(Int64(0)) { $0 + $1.totalBytes }
        trafficStats = snapshot
        trafficTotalBytes = total
        trafficSummary = TrafficSummary(stats: snapshot)
        let partition = TrafficPartition(stats: snapshot)
        trafficPresent = partition.present
        trafficRemoved = partition.removed
    }

    /// Re-read the event store for the Network Activity panel.
    ///
    /// Pulled on demand rather than kept live: the store is written from a
    /// delegate queue on every request, and a panel that refreshed on each of them
    /// would rebuild its rollups a hundred times during one sweep to show numbers
    /// Re-run the log query and the figures above it, together.
    ///
    /// One call for both so they cannot disagree: the strip is the answer to the
    /// query the list is showing, and two separately-timed refreshes would let
    /// them describe different questions for a frame.
    func reloadRequestLog(_ query: RequestQuery) async {
        // Anything still buffered belongs on screen: the last check's requests
        // are exactly what someone opening this window wants to see, and they
        // would otherwise wait out the coalescing timer.
        await eventStore.flush()
        requestSummary = await eventStore.requestSummary(query)
        requestLog = await eventStore.requestLog(query, limit: Self.requestLogLimit)
        // `kind: "request"` matters: install events live in the same table and
        // are never pruned, so an unfiltered count would report the retained
        // request window as the whole install history.
        //
        // One call for both fields, not two: `retainedEventFloor` is the
        // retention floor the status bar and range menu warn against, and a
        // second, separately-timed call could describe a different sweep of
        // the store than `retainedEventCount` did (#460).
        let coverage = await eventStore.coverage(kind: "request")
        retainedEventCount = coverage.count
        retainedEventFloor = coverage.oldest
        eventStoreBytes = await eventStore.databaseBytes()
        requestLogLoaded = true
    }

    /// Cheap probe for "has the log changed", including from `duo` in another
    /// process. See ``EventStore/changeToken()``.
    func requestChangeToken() async -> String {
        await eventStore.changeToken()
    }

    /// The matching rows exactly as stored, one JSON object per line.
    func exportRequestLog(_ query: RequestQuery) async -> String {
        // `exportJSON`, not `json`. This one is a file the user is about to hand
        // to someone, and it claims to be the shape `duo events` emits — so it
        // has to abbreviate the home directory the way that command does.
        await eventStore.requestRows(query, limit: 100_000)
            .map(\.exportJSON).joined(separator: "\n") + "\n"
    }

    /// Discard every recorded request and every running total.
    ///
    /// The install ledger survives: ``EventStore/reset(includingInstalls:)``
    /// defaults to keeping it, because it is not diagnostics — it is the answer
    /// to what keeping this machine updated has cost, and the Downloads tab is
    /// still showing it.
    func resetRequestLog(_ query: RequestQuery) async {
        await eventStore.reset()
        await reloadRequestLog(query)
    }

    /// Re-read the traffic log from disk. The window calls this on appear: an app
    /// deleted or renamed since the last recorded download moves between the
    /// present and removed groups, and nothing else would notice.
    func reloadTrafficStats() async {
        await refreshTrafficStats()
    }

    /// Record the bytes one install transferred, keyed to its app, then refresh
    /// the UI snapshot. `bytes <= 0` (e.g. an install that did no measured
    /// download) is ignored by the store.
    /// A staged package records its advertised destination. An install that
    /// was read back records the observed destination, even if the target was
    /// missed.
    private func recordTraffic(
        _ result: UpdateResult, outcome: InstallCoordinator.Outcome, applied: Bool?,
        from: VersionSide, toVersion: String?, toBuild: String?
    ) async {
        // Into the event store, not `traffic.json`. One writer: the legacy file is
        // left exactly as it was, as the user's own copy of a history this build
        // has taken over, and is read once at launch to import it. A non-positive
        // byte count is refused by the store, not here — that is a rule about the
        // ledger and belongs where something executes it.
        await eventStore.append(DuoEvent(payload: .install(InstallEvent(
            appID: result.app.id,
            appName: result.app.name,
            bundleID: result.app.bundleID,
            fromVersion: from.marketing,
            toVersion: toVersion,
            fromBuild: from.build,
            toBuild: toBuild,
            sourceName: result.remote?.sourceName,
            bytes: outcome.bytesDownloaded,
            downloadKind: outcome.usedDelta ? .delta : .full,
            applied: applied, automatic: AutomaticInstall.active ? true : nil))))
        await eventStore.flush()
        await refreshTrafficStats()
    }

    private static func readInstallBundle(_ app: InstalledApp) async -> InstalledApp? {
        await offCooperativePool {
            AppScanner(toolbox: ToolboxInventory(managedPaths: []),
                       testflight: TestFlightInventory(macRows: [], accessible: false))
                .scan(bundlesAt: [app.path]).first { $0.id == app.id }
        }
    }

    /// Log every release in `checked` that arrived with a trustworthy vendor
    /// date into the release timeline, then refresh the UI snapshot. The store
    /// dedupes by (app, version, vendor date), so re-checks are cheap; only a genuinely new
    /// release or changed display metadata writes the timeline file. Results
    /// with neither a `publishedAt` nor a `vendorDay` (vendor probes, MAS,
    /// Homebrew) use the observation path below rather than this path.
    private func recordReleaseTimeline(for checked: [UpdateResult]) async {
        for result in checked {
            guard let remote = result.remote else { continue }
            // The latest release (when it carries a date, at either the minute
            // or the day tier — see `ReleaseEvent`'s three-tier doc)…
            if remote.publishedAt != nil || remote.vendorDay != nil {
                await releaseTimelineStore.record(
                    appID: result.app.id,
                    appName: result.app.name,
                    bundleID: result.app.bundleID,
                    version: remote.publisherVersion ?? remote.displayVersion,
                    sourceName: remote.sourceName,
                    publishedAt: remote.publishedAt,
                    vendorDay: remote.vendorDay
                )
            }
            // …plus any prior releases the source surfaced (Sparkle appcast items,
            // a GitHub releases list), so an app's history backfills in one shot.
            // The store dedupes on version + vendor date, and the latest release's
            // date comes from the same feed item as its entry here, so the overlap
            // is free.
            for entry in remote.releaseHistory {
                await releaseTimelineStore.record(
                    appID: result.app.id,
                    appName: result.app.name,
                    bundleID: result.app.bundleID,
                    version: entry.version,
                    sourceName: remote.sourceName,
                    publishedAt: entry.publishedAt,
                    vendorDay: entry.vendorDay
                )
            }
            // Detection-only sources (a vendor probe, a Homebrew cask, the App
            // Store) report a version but no date at all. We can't know when they
            // shipped, only that a version *change* happened between two checks —
            // so track the reported version and, on a change, log an estimated
            // window. Build-aware, so a vendor that ships many builds under one
            // marketing name records one event per RELEASE rather than one for the
            // whole name. Amp published ten builds as "1.0" in a day; keyed on the
            // marketing string the timeline logged exactly one of them.
            //
            // Events written by earlier builds keep their marketing-only key and
            // are deliberately not rewritten: the history they under-counted
            // cannot be recovered, and re-deriving it would invent dates.
            if remote.publishedAt == nil, remote.vendorDay == nil, remote.releaseHistory.isEmpty,
               case let side = remote.versionSide, !side.isEmpty,
               case let v = remote.publisherVersion ?? side.text(withBuild: true), !v.isEmpty {
                await releaseTimelineStore.observeForChange(
                    appID: result.app.id,
                    appName: result.app.name,
                    bundleID: result.app.bundleID,
                    version: v,
                    sourceName: remote.sourceName
                )
            }
        }
        // One write for the whole check. The store batches every `record` /
        // `observeForChange` above into dirty flags precisely so a 100-app check
        // doesn't turn into 100 full-file atomic rewrites.
        //
        // `flush` reports whether it actually rewrote the timelines, which is the
        // signal to use rather than whether any `record` returned true: a duplicate
        // version that only refreshed an app's name or bundle id is a real change to
        // show and both recording calls correctly report it as "added nothing".
        // Snapshotting unconditionally would sort every timeline and reassign an
        // `@Observable` property on every idle check, redrawing the Release Log for
        // no reason.
        let timelinesChanged = await releaseTimelineStore.flush()
        if timelinesChanged || releaseTimelines.isEmpty {
            releaseTimelines = await releaseTimelineStore.snapshot()
        }
    }

    /// Per-app load state for a recipe-backed changelog, keyed by
    /// bundle/channel/target-version. The workbench reads this to render
    /// reactively; it never drives the fetch from a view's `.task`, so switching
    /// apps can't cancel an in-flight load.
    private(set) var changelogState: [ChangelogCacheKey: ChangelogLoadState] = [:]
    /// The live load task per changelog key, owned by the model (NOT the view).
    /// Because it lives here, navigating away from an app mid-fetch doesn't cancel
    /// it — the fetch finishes in the background and caches, so coming back is
    /// instant instead of restarting from scratch.
    @ObservationIgnored private var changelogTasks: [ChangelogCacheKey: Task<Void, Never>] = [:]

    /// Keys whose notes have been fetched over the network *this session*, as
    /// opposed to painted from the cross-launch disk cache.
    ///
    /// The disk cache is keyed by the version the notes are being shown for, and
    /// `prewarmChangelogs` treats a hit as final because a released version's notes
    /// are immutable. They are — but the entry under that key need not be the
    /// notes for that version at all. CleanShot's 5.0 was offered by the appcast
    /// six minutes before the vendor published its notes, so the fetch stored the
    /// 4.8.10-and-older page under the key `5.0`, and from then on: prewarm hit the
    /// disk and marked the state `.loaded`. The pane showed "5.0" over 4.8.10's
    /// notes, permanently, with nothing to re-read it. This set is what makes a
    /// disk hit provisional until the network has confirmed it once.
    ///
    /// It only works while somebody asks. `ensureChangelogLoading` is called from
    /// the changelog pane's `.onAppear` in BOTH states it can be in — `.loaded` as
    /// well as `.loading` (`WorkbenchWindowView`). It was `.loading` alone until
    /// 2026-09-19, which is a state a prewarmed key never reaches: the debt was
    /// recorded and never collected, and CleanShot 5.0.1 repeated 5.0's failure
    /// three weeks later.
    @ObservationIgnored private var changelogRevalidated: Set<ChangelogCacheKey> = []

    /// The current state of an app's changelog, if it's recipe-backed. `nil` means
    /// the app has no recipe (the workbench then renders inline/structured/web
    /// notes directly, with no fetch involved).
    func changelogState(for result: UpdateResult) -> ChangelogLoadState? {
        guard let key = changelogKey(for: result) else { return nil }
        return changelogState[key] ?? .loading
    }

    /// The hand-authored changelog recipe to use for THIS result, or nil. Recipes
    /// are keyed by bundle id, but a recipe targets a vendor's *official-site*
    /// distribution; when the same bundle id is also installed from the Mac App
    /// Store, that copy is a separate distribution whose notes come from the store's
    /// own "What's New" (`releaseNotesHTML` / the store page). WeChat is the live
    /// case: the official-site copy and the App Store copy share
    /// `com.tencent.xinWeChat`, but the official site's per-version page doesn't
    /// describe the App Store build. Core gates on the installed copy as well as
    /// the remote answer, so a failed store lookup cannot select vendor notes.
    private func applicableRecipe(for result: UpdateResult) -> ChangelogRecipe? {
        ChangelogRecipeSelection.recipe(for: result)
    }

    /// The version whose notes this row is about: the offered update if there is
    /// one, else the installed build.
    ///
    /// One definition rather than four copies, because the recipe LOOKUP now reads
    /// it too. A vendor can fork its notes across two pages that share a bundle id
    /// and a channel (Raycast v1/v2), and the version is what picks between them —
    /// so if the lookup judged a different version than the one being fetched and
    /// cached, we would fetch one train's page and file it under the other's key.
    private func changelogTargetVersion(for result: UpdateResult) -> String? {
        ChangelogRecipeSelection.targetVersion(for: result)
    }

    /// Kick off a background load for an app's recipe-backed changelog if one isn't
    /// already loaded or in flight. Idempotent and non-blocking: the task runs off
    /// the main actor's critical path (it only `await`s the network) and survives
    /// the user navigating to another app, so the result is ready on return.
    /// Re-tries a previous `.failed`.
    func ensureChangelogLoading(for result: UpdateResult) {
        guard let bundleID = result.app.bundleID,
              let recipe = applicableRecipe(for: result) else { return }
        let targetVersion = changelogTargetVersion(for: result)
        let feedPage = ChangelogRecipeSelection.feedPage(for: result, recipe: recipe)
        let key = ChangelogCacheKey(
            bundleID: bundleID, channel: result.effectiveReleaseChannel, version: targetVersion,
            feedPage: feedPage)
        // A `.loaded` that was only ever painted from the disk cache is not done:
        // it still owes one network read, because the entry filed under this
        // version's key may have been fetched before the vendor published that
        // version's notes (see `changelogRevalidated`). Confirmed once, it is done.
        var alreadyPainted = false
        switch changelogState[key] {
        case .loading: return                        // in flight
        case .loaded:
            if changelogRevalidated.contains(key) { return }
            alreadyPainted = true                    // keep it on screen while re-reading
        case .failed, .deferred, .none: break        // (re)start
        }
        if !alreadyPainted { changelogState[key] = .loading }
        // The version whose notes to show: the offered update if any, else the
        // installed build. Templated recipes (Thunderbird) fetch exactly that
        // version's page so the rendered notes match what the user sees.
        //
        // Stale-while-revalidate: if the cross-launch disk cache already holds this
        // version's notes, paint them instantly, then revalidate from the network
        // and swap in any change. A released version's notes are immutable, so the
        // cached value is correct to show outright; the revalidation just catches a
        // post-publish edit and keeps the very latest list current.
        changelogTasks[key] = Task { [weak self] in
            if let cached = await ChangelogService.diskCached(
                recipe, version: targetVersion, feedPage: feedPage) {
                if Task.isCancelled { return }
                guard let self else { return }
                self.changelogState[key] = .loaded(cached)
            }
            // Attributed like a check is: release notes are fetched *for* an
            // app, and the log's app column is the only thing that says which.
            let fresh = await RequestAttribution.withApp(result.app.id) {
                await ChangelogService.load(recipe, version: targetVersion, feedPage: feedPage)
            }
            // A concurrent invalidate (app updated on disk) cancels this task and
            // clears the key; bail rather than resurrect stale notes or clobber the
            // task slot a fresh load may have installed.
            if Task.isCancelled { return }
            guard let self else { return }
            self.changelogTasks[key] = nil
            if let fresh {
                // Only a fetch that came back confirms the cached notes. Marking the
                // key on the attempt would pin whatever is on screen for the rest of
                // the session the first time the network is down — which is this
                // change's own bug, reintroduced for the offline case.
                //
                // And only a fetch that came back with THIS version's notes on it.
                // A vendor's feed can lead their changelog page by minutes (see
                // `Changelog.carries(version:)`), and a fetch made inside that
                // window discharges a debt it never paid: the page it brought back
                // is the previous release's, so the key stays owing and the next
                // open reads again — throttled to once per `ChangelogCache` TTL,
                // which is where a repeated open lands anyway. With no target
                // version there is nothing to owe: such a load is never disk-cached
                // in the first place (`ChangelogService.diskKey`).
                if targetVersion.map(fresh.carries(version:)) ?? true {
                    self.changelogRevalidated.insert(key)
                }
                self.changelogState[key] = .loaded(fresh)
            } else if case .loaded = self.changelogState[key] {
                // Network revalidation failed but we already painted cached notes —
                // keep them rather than dropping to the web-view fallback.
            } else {
                self.changelogState[key] = .failed
            }
        }
    }

    private func changelogKey(for result: UpdateResult) -> ChangelogCacheKey? {
        guard let bundleID = result.app.bundleID,
              let recipe = applicableRecipe(for: result)
        else { return nil }
        return ChangelogCacheKey(
            bundleID: bundleID,
            channel: result.effectiveReleaseChannel,
            version: changelogTargetVersion(for: result),
            feedPage: ChangelogRecipeSelection.feedPage(for: result, recipe: recipe))
    }

    /// Drop one app's cached changelog across both layers — the session-wide
    /// parsed cache here *and* the network-level `ChangelogCache` — and cancel any
    /// in-flight load. Called after an app updates to a new version on disk: the
    /// notes the user saw were for the old release, and the model cache has no TTL
    /// of its own, so without this they'd persist until the next manual refresh.
    /// The next `ensureChangelogLoading` re-fetches fresh notes for the new build.
    func invalidateChangelog(forBundleID bundleID: String?) {
        guard let bundleID else { return }
        for key in changelogTasks.keys.filter({ $0.bundleID == bundleID }) {
            changelogTasks[key]?.cancel()
            changelogTasks[key] = nil
        }
        for key in changelogState.keys.filter({ $0.bundleID == bundleID }) {
            changelogState[key] = nil
        }
        changelogRevalidated = changelogRevalidated.filter { $0.bundleID != bundleID }
        // Clear the network cache for every channel variant (Stable & ESR share this
        // bundle id but have different sources; Warp's three channels share one
        // endpoint but get distinct recipe-fragmented cache slots), since we don't
        // know here which channel's notes were cached.
        let recipes = ChangelogRecipeRegistry.recipes(forBundleID: bundleID)
        if !recipes.isEmpty {
            Task { for recipe in recipes { await ChangelogService.invalidateMemoryCache(for: recipe) } }
        }
    }

    /// Pre-warm every recipe-backed app's changelog right after a check, so opening
    /// one paints instantly with no loading flash. The key insight is that the
    /// workbench renders the *in-memory* `changelogState`; the disk cache alone
    /// isn't enough, because the view still has to round-trip to disk on first
    /// appear (showing the spinner meanwhile). So this fills `changelogState`
    /// directly — disk-first, going to the network when disk has nothing for this
    /// version, or has an entry that asks to be read again.
    ///
    /// Because a released version's notes are immutable, a disk hit that carries its
    /// own version needs no network at all; steady-state this touches the wire for
    /// genuinely new releases and for the entries `ChangelogDiskCache` hands back
    /// with `needsReread` — a page that had not published the version it is filed
    /// under, once it has had `provisionalWindow` to catch up. That second class is
    /// a minority of the cache but not a rounding error (its own doc comment sizes
    /// it), so the periodic check is a cheap changelog pre-warm rather than a free
    /// one. A re-read is painted on top of the disk copy, never instead of it, so a
    /// machine with no network still gets the notes it had. Runs for every
    /// recipe-backed app, not just those with updates, since the user browses notes
    /// for up-to-date apps too. A prewarm that has nothing to paint and cannot
    /// fetch settles the key on `.failed`, not absent — the code below says why a
    /// missing key would strand the pane on a spinner nobody re-triggers, and what
    /// the only retry is. (The sentence here used to claim the opposite; it
    /// predates this paragraph, which is the one place a reader looks first.)
    /// Bounds how many changelog prewarms hit the network at once (a cold cache would
    /// otherwise fire one fetch per recipe-backed installed app simultaneously).
    private static let prewarmNetworkGate = AsyncSemaphore(value: 4)

    private func prewarmChangelogs(for results: [UpdateResult]) {
        // Prefetching is discretionary: on a path in Low Data Mode or an expensive
        // one (#898) the prewarm paints what is on disk and fetches nothing — no
        // notes, no images. A key with nothing on disk settles on `.deferred`,
        // which the pane loads on open (`ChangelogLoadState.unpainted(mayFetch:)`
        // has why neither `.failed` nor an unset key works).
        let mayFetch = NetworkMonitor.shared.path.allowsDiscretionaryTraffic
        for result in results {
            guard let key = changelogKey(for: result),
                  let recipe = applicableRecipe(for: result) else { continue }
            // Don't clobber an entry that's already loaded, loading, or being viewed.
            if changelogState[key] != nil { continue }
            let targetVersion = changelogTargetVersion(for: result)
            let feedPage = key.feedPage
            changelogState[key] = .loading
            changelogTasks[key] = Task { [weak self] in
                let hit = await ChangelogService.diskHit(
                    recipe, version: targetVersion, feedPage: feedPage)
                var changelog = hit?.changelog
                var fetched = false
                // Nothing on disk, or an entry whose page never carried this
                // version and has had `provisionalWindow` to catch up. The second
                // case still PAINTS what is on disk — the fetch is on top of it, so
                // a machine that is offline keeps the notes it had rather than
                // dropping to the web-view fallback.
                if mayFetch, changelog == nil || hit?.needsReread == true {
                    // Cap concurrent network prewarms: a cold cache would otherwise
                    // fan out one fetch per recipe-backed app at once. Disk hits that
                    // owe nothing skip the gate; only genuine network fetches queue
                    // through it.
                    let fresh = await Self.prewarmNetworkGate.withPermitUnlessCancelled {
                        await RequestAttribution.withApp(result.app.id) {
                            await ChangelogService.load(
                                recipe, version: targetVersion, feedPage: feedPage)
                        }
                    }
                    if let fresh {
                        changelog = fresh
                        fetched = true
                    }
                }
                if Task.isCancelled { return }
                guard let self else { return }
                self.changelogTasks[key] = nil
                // A disk hit is provisional; only a fetch that came back with this
                // version's notes on it discharges the debt (as in
                // `ensureChangelogLoading` above). A failed one — or one that came
                // back from a page the vendor has not updated yet — leaves the key
                // owing a read, and the open path will take it.
                if fetched, let changelog,
                   targetVersion.map(changelog.carries(version:)) ?? true {
                    self.changelogRevalidated.insert(key)
                }
                if let changelog {
                    self.changelogState[key] = .loaded(changelog)
                    if mayFetch { self.prewarmImages(in: changelog, for: result.app.id) }
                } else {
                    // Network miss during pre-warm: settle on `.failed` so the pane
                    // shows the web-view fallback rather than stranding on the spinner.
                    // (`changelogState(for:)` maps a *missing* key back to `.loading`,
                    // and the view's `.onAppear` fires once per appearance — so clearing
                    // the key would leave an in-flight-looking spinner that never
                    // re-triggers a fetch. The next refresh of either kind drops
                    // `.failed` entries before re-prewarming — see `performRefresh` —
                    // which is the only retry a failed prewarm gets.) A prewarm that
                    // was not allowed to fetch settles on `.deferred` instead.
                    self.changelogState[key] = .unpainted(mayFetch: mayFetch)
                }
            }
        }
    }

    /// Warm the changelog image cache for every illustration in `changelog`, so a
    /// prewarmed entry's pictures (WeChat embeds feature screenshots) are on screen
    /// the instant the user opens it, not streamed in on appear. Fetches the bytes
    /// (disk-first via `ImageStore`) and decodes into the main-actor memory cache.
    /// Skips URLs already decoded in memory; cheap and idempotent.
    private func prewarmImages(in changelog: Changelog, for appID: String?) {
        let urls = changelog.entries
            .flatMap(\.content)
            .compactMap { block -> URL? in
                if case let .image(url) = block { return url }
                return nil
            }
        for url in urls where ImageMemoryCache.shared.image(for: url) == nil {
            // Detached so the NSImage decode in `store` runs off the main actor —
            // prewarming several full-res WeChat screenshots shouldn't hitch the UI.
            Task.detached(priority: .utility) {
                guard let data = await ImageStore.shared.data(for: url, appID: appID)
                else { return }
                ImageMemoryCache.shared.store(data, for: url)
            }
        }
    }

    /// Scan the disk, then check every app for updates.
    /// The one in-flight full refresh, if any. For the whole app lifecycle there
    /// is **at most one concurrent refresh**: overlapping callers (first menu
    /// open, the manual button, a background tick) coalesce onto this task rather
    /// than racing. Two interleaved refreshes used to stomp each other on the
    /// main actor — one resets `results` to `.unknown` while the other is mid
    /// network check — which is exactly how an "up to date" snapshot could clobber
    /// a check that had found updates.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// What the in-flight `refreshTask` was started for. A user-present caller that
    /// coalesces onto a silent scheduled refresh would otherwise return with neither
    /// of its consequences delivered — TestFlight tags never applied, release notes
    /// left as they were — so `refresh` checks this and runs one user-present
    /// follow-up (`RefreshIntent.owesFollowUp`).
    @ObservationIgnored private var refreshTaskIntent: RefreshIntent?
    /// Whether the in-flight round could read TestFlight's store when it began —
    /// nil until it has asked. `recheckTestFlightRows` waits only for a round that
    /// began on the other side of a Full Disk Access change.
    @ObservationIgnored private var refreshTaskMayReadTestFlight: Bool?

    /// The Toolbox inventory to use for a scan: the real one (reads `state.json`)
    /// when JetBrains Toolbox is actually installed, an EMPTY one when it isn't.
    ///
    /// Toolbox's `state.json` outlives an uninstall — uninstallers (AppCleaner et al.)
    /// remove the `.app` and its Preferences but not the shared
    /// `~/Library/Application Support/JetBrains` dir — so a stale `state.json` would
    /// keep tagging the IDEs as Toolbox-managed, leaving a dead "Toolbox" button and
    /// blocking our own update path. Anchoring management on the `.app` actually
    /// resolving means: Toolbox gone → not managed → the JetBrains IDEs fall back to
    /// the Vendor source (one-click DMG). Safe to call off the main actor.
    nonisolated static func toolboxInventory() -> ToolboxInventory {
        let installed = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: "com.jetbrains.toolbox") != nil
        return installed ? ToolboxInventory() : ToolboxInventory(managedPaths: [])
    }

    /// Single-flight entry point. If a refresh is already running, await it and
    /// return instead of starting a second one.
    ///
    /// `intent` says who asked, and `RefreshIntent` spells out what follows from
    /// it: a refresh the user is present for (menu/window open, the manual button,
    /// a re-check after a permission grant) may take the TestFlight read that
    /// triggers the "access data from other apps" TCC prompt, and starts the
    /// release notes over; the manual button alone also asks TestFlight to sync;
    /// the silent scheduler's tick does none of it — it reads TestFlight only when
    /// Full Disk Access makes that read silent — so a cold launch never prompts
    /// unprompted and an hourly check never blanks the notes being read.
    private func refresh(intent: RefreshIntent) async {
        if let existing = refreshTask {
            // A user-present caller that lands on a scheduled refresh would otherwise
            // return with neither of its consequences delivered — TestFlight tags
            // missing until the next refresh, notes untouched. Note the in-flight
            // intent *before* awaiting, since the owning call clears `refreshTask` /
            // `refreshTaskIntent` once it returns.
            let needFollowUp = refreshTaskIntent.map(intent.owesFollowUp(afterCoalescingOnto:)) ?? false
            Log.app.info("refresh: already in flight — coalescing onto it")
            await existing.value
            // Run one fresh refresh of the caller's own kind. No intent owes a
            // follow-up to its own kind (`owesFollowUp`), so this cannot land back
            // here against itself and loop. (`reapplyTestFlightWhenGranted` also
            // folds in, so no duplicate prompt.) It is also what makes "refresh"
            // mean fresh notes when the click landed mid-tick — the scheduled pass
            // that just finished left them alone, and this one restarts them — and
            // what makes the button sync TestFlight when the click landed on a pass
            // the menu's opening had started, which syncs nothing.
            if needFollowUp {
                Log.app.info("refresh: coalesced onto a pass that does less — running a \(String(describing: intent), privacy: .public) follow-up")
                await refresh(intent: intent)
            }
            return
        }
        guard canRefresh else {
            Log.app.info("refresh: skipped — install/check already in flight")
            return
        }
        // Only this path ever assigns `refreshTask`; coalescing callers above just
        // await it. Clear ownership *inside* the task — before `task.value` resolves
        // — so a user-present caller that coalesced onto a scheduled refresh resumes
        // to find `refreshTask` already nil. Clearing it out here, after the await,
        // let that caller recurse on the follow-up branch above forever — the 0.1.8
        // ANR, `docs/engine-notes/app-list-model.md` §4.1.
        let task = Task {
            await self.performRefresh(intent: intent)
            self.refreshTask = nil
            self.refreshTaskIntent = nil
            self.refreshTaskMayReadTestFlight = nil
        }
        refreshTask = task
        refreshTaskIntent = intent
        await task.value
    }

    /// Race a detached task against a timeout. Returns the task's value if it
    /// finishes within `timeout`, otherwise `nil` — and crucially the task keeps
    /// running, so the caller can still await it later.
    ///
    /// We deliberately do NOT use `withTaskGroup`: it won't return until *every*
    /// child finishes, and the child that does `await task.value` can't be
    /// cancelled out of a blocked `open()`, so the group would join on it and
    /// defeat the timeout entirely (the bug this replaces). Instead we resume a
    /// continuation from whichever of {loader, timeout} fires first, with a
    /// once-only guard, and simply abandon the loser.
    private static func firstResult<T: Sendable>(
        of task: Task<T, Never>, within timeout: Duration
    ) async -> T? {
        let gate = RaceGate()
        return await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            Task {
                let value = await task.value
                if await gate.claim() { cont.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if await gate.claim() { cont.resume(returning: nil) }
            }
        }
    }

    /// When the TestFlight read was blocked by the TCC prompt, keep awaiting the
    /// detached loader — the blocked `open()` returns the instant the user answers.
    /// If they granted access, re-run the check so TestFlight tagging appears with
    /// no manual refresh. Denial (or a missing DB) leaves `accessible == false`, so
    /// we don't loop. `refresh()` is single-flight, so overlapping re-applies fold
    /// into one.
    @ObservationIgnored private var testFlightReapplyPending = false
    private func reapplyTestFlightWhenGranted(_ loader: Task<TestFlightInventory, Never>) {
        // One waiter at a time: repeated menu-opens while the prompt is up shouldn't
        // stack N re-checks that all fire when the user finally clicks Allow.
        guard !testFlightReapplyPending else { return }
        testFlightReapplyPending = true
        Task { [weak self] in
            let late = await loader.value
            guard let self else { return }
            self.testFlightReapplyPending = false
            guard late.accessible else { return }  // Don't Allow / missing DB → don't loop
            Log.scan.info("TestFlight: access granted after prompt — re-checking")
            await self.appsLane.handle(.afterAction("TestFlight access granted"))
        }
    }

    /// Whether a TestFlight-only recheck is running, and whether another is owed
    /// once it ends: a permission that flips twice while one runs must end on the
    /// last answer, not the first.
    @ObservationIgnored private var testFlightRecheckRunning = false
    @ObservationIgnored private var testFlightRecheckOwed = false

    /// Answer the TestFlight rows again, and only them, after Full Disk Access
    /// changed while DuoUpdater runs: granted, they are read now instead of at the
    /// next refresh; revoked, they stop claiming what nothing can confirm.
    ///
    /// Reads TestFlight's store and Notification Center's. A newer beta may also
    /// ask TestFlight's API whether that exact build is compatible with this Mac.
    ///
    /// A round in flight is waited for only when it began on the other side of the
    /// change: it answers these rows from the old state, and its write-back would
    /// put that answer over anything done first. A round that began after the
    /// change, or has not yet asked, reads the new state itself, and its write-back
    /// keeps rows that moved under it (`CheckRoundWriteBack`) — so waiting on it
    /// only held the answer back by a whole networked check (measured once,
    /// `docs/engine-notes/app-list-model.md` §4.3).
    private func recheckTestFlightRows() async {
        guard !testFlightRecheckRunning else {
            testFlightRecheckOwed = true
            return
        }
        testFlightRecheckRunning = true
        defer { testFlightRecheckRunning = false }
        repeat {
            testFlightRecheckOwed = false
            if let running = refreshTask,
               let began = refreshTaskMayReadTestFlight,
               began != mayReadTestFlightStore {
                await running.value
            }
            await recheckTestFlightRowsOnce()
        } while testFlightRecheckOwed
    }

    private func recheckTestFlightRowsOnce() async {
        let apps = results.map(\.app).filter { prefs.deservesCheck($0) }
        // Taken BEFORE the read, and before the empty-list return below. Before the
        // read because if the store moves while we are reading it we want the older
        // date recorded, so the file watcher reacts once more rather than swallowing
        // that change. Before the return because a Mac with every app ignored would
        // otherwise never record anything, and each later event would re-run the whole
        // 15-second settle loop to reach the same early return.
        let stampBeingRead = TestFlightRefresh.storeStamp()
        guard !apps.isEmpty else {
            lastStoreStampWatched = stampBeingRead
            return
        }
        let mayRead = mayReadTestFlightStore
        let unread = TestFlightInventory(macRows: [], accessible: false)
        var inventory = mayRead
            ? await Self.firstResult(
                of: Task.detached(priority: .userInitiated) { await TestFlightInventory.loadOffPool() },
                within: .seconds(2)) ?? unread
            : unread
        // Caught TestFlight between its two catalogue requests: wait for the second
        // to land rather than answer the beta rows from a store that has not been
        // told which builds exist (`TestFlightInventory.isRebuilding`). Nothing else
        // would bring this back — the watcher does not hear the write that finishes
        // the rebuild (`TestFlightInventory.awaitingRebuild`).
        if inventory.accessible, inventory.isRebuilding {
            Log.app.notice("TestFlight store is mid-rebuild — waiting for it before answering the beta rows")
            inventory = await TestFlightInventory.awaitingRebuild(inventory) {
                // Stop reading the moment reading is no longer wanted — detection
                // switched off, or the grant withdrawn — rather than for the rest of
                // the wait. Nil ends the wait with the rows left alone.
                guard self.mayReadTestFlightStore else { return nil }
                return await Self.firstResult(
                    of: Task.detached(priority: .userInitiated) { await TestFlightInventory.loadOffPool() },
                    within: .seconds(2))
            }
            // Still half built: leave the rows, and leave the watcher's bookkeeping
            // unrecorded so the next write it does hear is reacted to.
            if inventory.accessible, inventory.isRebuilding {
                Log.app.notice("TestFlight store still mid-rebuild after the wait — rows left as they are")
                return
            }
        }
        // The single writer of the watcher's bookkeeping. Every path that reads the
        // store lands here — our own sync's follow-up, a permission flip, the setting
        // changing, the watcher itself — so "have we already read this store state" has
        // one answer rather than one per caller.
        //
        // Doing it here rather than in the watcher closes a race the `ourSyncInFlight`
        // guard cannot: our own sync cold-launches TestFlight too, so the watcher's
        // 8s debounce expires around the same moment the sync task clears, and which
        // of the two wins is timing. With this, the sync's own re-check records the
        // state and the watcher then has nothing newer to react to.
        if inventory.accessible { lastStoreStampWatched = stampBeingRead }
        // Granted, but the store did not open in time or at all: leave the rows as
        // they are. Answering them from `unread` would replace verdicts that were
        // right a moment ago with "can't tell", and nothing here would read again;
        // the next round does.
        if mayRead, !inventory.accessible {
            Log.app.notice("permissions: Full Disk Access granted while running, but TestFlight's store did not open — rows left for the next round")
            return
        }
        // Tagging first, as after a sync: a wrapped iPhone/iPad app is recognized
        // from the store itself (#456).
        let targets = (inventory.accessible
            ? AppScanner.applyingTestFlightInventory(inventory, to: apps) : apps)
            .filter(\.isTestFlightApp)
        guard !targets.isEmpty else { return }
        let announcements: TestFlightAnnouncements? = mayRead
            ? await Self.firstResult(
                of: Task.detached(priority: .userInitiated) { await TestFlightAnnouncements.loadOffPool() },
                within: .seconds(2))
            : nil
        let signedIn: Bool? = mayRead ? await AppStoreSignIn.current() : nil
        // No other update sources: the TestFlight branch owns its version and
        // device-compatibility check without consulting the stable store track.
        let checker = UpdateChecker(
            sources: [],
            maxConcurrency: prefs.maxConcurrency,
            brewFallback: prefs.brewFallback,
            testflight: inventory,
            announcements: announcements,
            appStoreSignedIn: signedIn,
            channelStore: ResolvedChannelStore.shared)
        let rechecked = await checker.check(targets)
        if inventory.accessible { testFlightReadThisSession = true }
        results = sorted(TestFlightRefresh.merging(results, resynced: rechecked))
        // Named by what changed the answer, not by one of the two things that can:
        // this runs for a Full Disk Access switch and for the detection setting, and
        // a line that always said "Full Disk Access" would misreport half of them.
        Log.app.notice("TestFlight rows re-checked while running: \(rechecked.count, privacy: .public) (store readable=\(mayRead, privacy: .public), detection=\(self.prefs.testFlightDetection.rawValue, privacy: .public))")
    }

    /// The same, after the user changed what DuoUpdater does about TestFlight in
    /// Settings (`TestFlightDetection`). The rows on screen were answered under the
    /// old setting, and nothing else would revisit them until the next round — so
    /// turning detection off would leave verdicts standing that nothing will ever
    /// refresh, and turning it on would leave "checking is off" on rows that can now
    /// be answered.
    ///
    /// Deliberately the same path as the permission changing, and it needs no
    /// argument of its own: both change the answer to `mayReadTestFlightStore`,
    /// which is the only question `recheckTestFlightRows` asks.
    ///
    /// Turning it OFF also retires what a read turned away earlier this launch
    /// recorded. Those refusals outlive the round that made them, and the menu's
    /// Full Disk Access explanation is built from them — so without this, switching
    /// detection off and opening the menu puts up a modal asking for a permission
    /// that would now change nothing, naming a question mark the row no longer
    /// shows.
    func testFlightDetectionChanged() {
        if !prefs.testFlightDetection.readsStore {
            FullDiskAccessNeeds.shared.retire(.testFlight)
        }
        Task { await recheckTestFlightRows() }
    }

    /// What earlier rounds in this process already spent a TestFlight sync on
    /// (#539). Per-process by design — see `TestFlightSyncPolicy.Ledger`, which
    /// explains why the durable half of the question is TestFlight's own write-ahead
    /// log date rather than anything we persist.
    @ObservationIgnored private var testFlightSyncLedger = TestFlightSyncPolicy.Ledger()

    /// The sync running right now, automatic or the button's — **one for the app**,
    /// not one per round.
    ///
    /// An automatic sync outlives the round that started it, so without a gate that
    /// both paths share, a round beginning moments later would read a store nothing
    /// has written yet and start a second hidden TestFlight against the same
    /// evidence, and a click would start a third beside them. `Ledger.begin` covers
    /// the floor's arithmetic; this covers the overlap. The button *joins* whatever
    /// is here; an automatic round steps aside for it.
    @ObservationIgnored private var testFlightSyncTask: Task<TestFlightRefresh.Outcome, Never>?

    /// Start a sync the user did not ask for, **without holding the round**.
    ///
    /// The button's sync is awaited because the user is watching for that answer, and
    /// it is started before the scan so it overlaps one. An automatic one is neither:
    /// it is decided from the check's own output, so awaiting it would add its whole
    /// wait — up to `TestFlightRefresh.defaultDeadline` — to the moment every app's
    /// verdict is published, TestFlight rows and everything else alike. Instead the
    /// round publishes on time and the beta rows correct themselves afterwards
    /// through `recheckTestFlightRows`, the same path a Full Disk Access grant
    /// mid-session already uses.
    private func startAutomaticTestFlightSync(for evidence: [TestFlightSyncPolicy.Evidence]) {
        let expectingBetas = results.contains(where: \.app.isTestFlightApp)
        let started = Task.detached(priority: .utility) {
            await TestFlightRefresh().run(expectingBetas: expectingBetas)
        }
        testFlightSyncTask = started
        testFlightSyncLedger.begin(at: .now)
        Task { @MainActor [weak self] in
            // Bounded, and the bound is not `run`'s own: `run` is bounded internally
            // by `defaultDeadline`, and the launch it awaits first is bounded too
            // (`AppRestarter.launchTimeout`, 60 s) — but those are two bounds in
            // series, not one, and neither covers everything `run` does between
            // them. A gate left closed by an attempt that never returns would
            // silently retire automatic syncs for the rest of the session, so the
            // whole thing gets one outer bound. Comfortably past the deadline, so
            // this only ever catches a stuck attempt and never a slow store.
            let outcome = await Self.firstResult(
                of: started, within: TestFlightRefresh.defaultDeadline + .seconds(30))
            guard let self else { return }
            if self.testFlightSyncTask == started { self.testFlightSyncTask = nil }
            guard let outcome else {
                Log.app.error("TestFlight sync: the attempt never returned — automatic syncs stay armed")
                return
            }
            self.testFlightSyncLedger.finish(evidence, ran: outcome.testFlightRan, at: .now)
            Log.app.notice("TestFlight sync: \(String(describing: outcome), privacy: .public) (automatic)")
            guard outcome.storeChanged else { return }
            // Let any round in flight publish FIRST. Launching TestFlight rebuilds
            // its store, and for a few seconds the tester query answers nothing
            // (#518; `docs/engine-notes/app-list-model.md` §4.2). A round that read
            // the store inside that window is carrying "not testing this beta" for
            // every row and has no post-sync re-check of its own, since the gate
            // above kept it from starting one. Repairing before it publishes loses
            // the repair:
            // `CheckRoundWriteBack.publishing(changedSince:)` protects rows that
            // differ from the round's baseline, and a repair that restores a row to
            // exactly its baseline value is not a difference.
            //
            // Awaited here rather than inside `recheckTestFlightRows`, which is shared
            // with the Full Disk Access path and is reached from callers that must not
            // wait on a round. This task is never the round itself — the round starts
            // it and moves on — so there is nothing to deadlock against.
            if let round = self.refreshTask { await round.value }
            await self.recheckTestFlightRows()
        }
    }

    /// One log line for why a round is about to start a hidden TestFlight. Names the
    /// apps for `staleStore`, because "the store is behind" without saying behind
    /// what is the kind of line that reads as noise the next time someone is
    /// debugging this.
    private static func describe(_ reason: TestFlightSyncPolicy.Reason) -> String {
        switch reason {
        case .staleStore(let evidence):
            let named = evidence.map { "\($0.bundleID) @\($0.installedBuild)" }.joined(separator: ", ")
            return "the store cannot bound \(evidence.count) row(s): \(named)"
        case .floor:
            return "nothing has written the store in \(Int(TestFlightSyncPolicy.floorInterval / 3600))h"
        }
    }

    @ObservationIgnored private var didRecoverSwaps = false
    /// The launch recovery `recoverInterruptedSwapsOnce` started, which
    /// `install` awaits: its journal processing ejects images and deletes
    /// scratch directories an install of the same app would also use.
    @ObservationIgnored private var launchRecovery: Task<Void, Never>?

    /// The watch `processOrphanedInstallsOnceTheirChildExits` runs, nil when none.
    @ObservationIgnored private var orphanWatch: Task<Void, Never>?

    /// Launch processing leaves alone an install whose process is gone but
    /// whose brew still runs (`InstallJournal.hasOrphanedChild`): the app is
    /// brew's until it exits. Checked every 5 s; once no such child runs, the
    /// journal is processed again — only it and the rollback-point sweep, not
    /// the swap-leftover sweep, which must not run beside this session's own
    /// swaps — so an app that brew left cut off gets its Restore row now, not
    /// at the next launch. A held install lock (another process) waits for the
    /// next tick.
    private func processOrphanedInstallsOnceTheirChildExits() {
        guard orphanWatch == nil else { return }
        orphanWatch = Task.detached(priority: .utility) { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                guard !InstallJournal.hasOrphanedChild() else { continue }
                guard await InstallJournal.processLeftovers() != nil else { continue }
                _ = await InstallCoordinator.sweepSettledInstallRollbackPoints()
                guard let promoted = await InstallCoordinator.sweepPendingBackups() else { continue }
                if promoted > 0 { await self?.refreshBackupIndex() }
                break
            }
            await MainActor.run {
                self?.orphanWatch = nil
                self?.refreshInterruptedInstalls()
            }
        }
    }

    /// Run the interrupted-swap recovery sweep once per session, off the main thread.
    ///
    /// `/Applications` is where the privileged, non-atomic whole-bundle swap can
    /// leave an orphan — user-writable locations take the atomic path. The input
    /// method directories are here for a different leftover: those installs
    /// exchange the bundle's `Contents` in place, and an exchange interrupted
    /// between its two renames leaves `<App>.app` with no `Contents` at all, which
    /// is an input method macOS can no longer load. Sweeping only `/Applications`
    /// would have left exactly that state unrecoverable, because a rotation's
    /// leftovers sit INSIDE the bundle rather than beside it.
    ///
    /// "Once" means once it has actually run. The flag is set before the task so a
    /// second refresh cannot start a second sweep beside the first, and cleared
    /// again if any root was skipped because another process held the install
    /// lock — a deferred sweep has recovered nothing, and latching on it would
    /// leave a genuine leftover from an earlier crash sitting there until the next
    /// launch.
    private func recoverInterruptedSwapsOnce() {
        guard !didRecoverSwaps else { return }
        didRecoverSwaps = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true),
            home.appendingPathComponent("Library/Input Methods", isDirectory: true),
        ]
        // The sweep's own blocking half (`SecStaticCode…` on every orphan it
        // finds — the exact call #351 measured) hops inside
        // `InPlaceSwap.recoverInterruptedSwaps`, which is async now that it takes
        // the install lock. Nothing to do here but await it.
        launchRecovery = Task.detached(priority: .utility) { [weak self] in
            var swept = true
            for root in roots {
                // Every root is attempted; one deferral must not skip the rest.
                if await InPlaceSwap.recoverInterruptedSwaps(in: root) == false { swept = false }
            }
            // What an install killed mid-way left (`InstallJournal`): its scratch
            // directories and disk images cleaned up, its app classified. Before
            // the rollback sweep, which keeps the points of the apps it found cut
            // off. Retried with the rest when another process held the lock.
            if await InstallJournal.processLeftovers() == nil { swept = false }
            // Install rollback points whose app reads again (see
            // `sweepSettledInstallRollbackPoints`), retried with the rest when
            // another process held the lock.
            if await InstallCoordinator.sweepSettledInstallRollbackPoints() == nil { swept = false }
            // Install backups left pending by a process that died: the copy of
            // an app that changed since is that app's backup now (see
            // `sweepPendingBackups`). Retried with the rest.
            switch await InstallCoordinator.sweepPendingBackups() {
            case nil: swept = false
            case let promoted?: if promoted > 0 { await self?.refreshBackupIndex() }
            }
            await MainActor.run { self?.refreshInterruptedInstalls() }
            // An install of the last session whose brew outlived it is left
            // for its brew to finish; look again once it has.
            if InstallJournal.hasOrphanedChild() { await MainActor.run { self?.processOrphanedInstallsOnceTheirChildExits() } }
            guard !swept else { return }
            await MainActor.run { self?.didRecoverSwaps = false }
        }
    }

    private func performRefresh(intent: RefreshIntent) async {
        // Start one common, optional catalog check independently of the
        // installed applications, SSH hosts and command-line inventory.
        prefs.catalogUpdates.refreshIfDue(enabled: prefs.automaticCLICatalog)
        // Without Full Disk Access no read of TestFlight's store can succeed, and on
        // macOS 27 each attempt costs the user a "Data Access Blocked" notice — so
        // none is attempted: not the store, not the sync that exists to feed it, not
        // the notices that only ever qualify what it says. With it the read is
        // silent, so even the scheduler's tick takes it. Asked once, here, so the
        // whole round agrees (`RefreshIntent.readsTestFlight(fullDiskAccess:)`).
        //
        // And none at all when the user has TestFlight detection off: that is the
        // whole meaning of the setting, and it is asked here so every consequence
        // below — the store, the sync, the announcements, the refusal the menu would
        // explain — falls out of one answer rather than three sites remembering.
        let detection = prefs.testFlightDetection
        let fullDiskAccess = TCCPreflight.fullDiskAccessStatus()
        let mayReadTestFlight = detection.readsStore
            && TCCPreflight.admitsOtherAppsData(fullDiskAccess: fullDiskAccess)
        refreshTaskMayReadTestFlight = mayReadTestFlight
        let allowTestFlight = detection.readsStore && intent.readsTestFlight(fullDiskAccess: fullDiskAccess)
        Log.app.info("refresh: start (scan + network check, intent=\(String(describing: intent), privacy: .public), testflight=\(allowTestFlight, privacy: .public), mayReadTestFlight=\(mayReadTestFlight, privacy: .public), detection=\(detection.rawValue, privacy: .public))")
        isRefreshing = true
        defer { isRefreshing = false }
        await installSpace.refresh(reclaimingDownloads: true)
        // This round re-asks every row, so the retry the last one scheduled has
        // nothing left to do (#899).
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        // Once per session, before the scan: recover any app left at
        // `<App>.app.duoupdater-old` by a privileged swap that died mid-rename (a
        // power loss / force-quit on the non-admin install path). Restoring it here
        // means the about-to-run scan sees a working app rather than a missing one.
        recoverInterruptedSwapsOnce()
        // A full check rewrites every row from scratch, and only runs when nothing is
        // installing (`canRefresh`), so there is no click to protect: drop any frozen
        // order outright rather than pinning the new list to an old layout. Also the
        // backstop that guarantees a freeze can never outlive its round.
        pinnedOrder = [:]
        pinnedSourceGroups = [:]
        // Snapshot the current count before we blank the rows below, so the menu-bar
        // badge holds it steady through the scan/check instead of flickering to 0.
        heldBadgeCount = actionCount
        // Release notes. A user-present refresh starts them over — expire the
        // network-level cache so the next read reaches the vendor, drop every entry
        // and in-flight load so the prewarm below re-reads them, and forget which
        // entries the network had confirmed (`changelogRevalidated`): that memo
        // described states that no longer exist, and a disk hit painted after the
        // user asked for fresh notes owes its confirmation again. The scheduled
        // tick does none of that (it did once, hourly — #228,
        // `docs/engine-notes/app-list-model.md` §4.4); it drops only
        // `.failed` entries, so a prewarm that lost the network gets retried on the
        // next tick (nothing else retries one: `prewarmChangelogs` skips keys with a
        // state, and the pane renders `.failed` as the web fallback without asking
        // for a reload). `.loaded` and `.loading` survive untouched, and a new
        // version discovered by the check lives under a new key anyway.
        if intent.restartsChangelogs {
            await ChangelogCache.shared.invalidateAll()
            changelogRevalidated = []
            // Same gate, same reason: the user asked, so give them a live answer.
            // `.scheduled` never reaches here, so the periodic sweep keeps its
            // cache. The full wipe belongs on THIS path only: the per-row recheck
            // invalidates just its own rows. Both ways of getting that wrong have
            // happened — `docs/engine-notes/app-store-page-cache.md` §4.
            await AppStorePageCache.shared.invalidateAll()
            // Setapp's catalogue keeps a six-hour TTL for scheduled checks. A
            // user-present refresh is a live answer request, so it asks Setapp
            // again instead of waiting the TTL out (`SetappCatalogSource`'s
            // per-row `invalidateMemo` covers the single-app recheck).
            await SetappCatalog.revalidate()
        }
        for (key, state) in changelogState
        where intent.dropsChangelogEntry(failed: state.owesPrewarm) {
            changelogTasks[key]?.cancel()
            changelogTasks[key] = nil
            changelogState[key] = nil
        }
        isScanning = true
        // The Toolbox inventory and the on-disk scan are local and fast. The
        // TestFlight inventory is a TCC-gated read — another app's sandbox
        // container — that can sit on the "access data from other apps" prompt. So
        // we DON'T let it gate the visible list: scan and show apps immediately with
        // no TestFlight data, then fold its tags in once the read lands (or hand it
        // to the re-apply path if the prompt is still up). A TestFlight install may
        // briefly show as a MAS app until then; the re-tag below corrects it.
        let toolbox = await Task.detached(priority: .userInitiated) { Self.toolboxInventory() }.value

        // Start the TCC-gated TestFlight read OFF the critical path. Skipped by a
        // round that may not take it — every round without Full Disk Access, and the
        // scheduler's tick when the grant cannot be asked about, since that must
        // never surface the prompt unprompted; managed-app tagging then carries over
        // from the last round that read it. TestFlight verdicts carry over only in
        // the tick that skipped the read by rule; a round without the grant answers
        // them again, and they say they cannot tell (`ScanRowAssembly.roundPlan`,
        // below).
        let tfLoader: Task<TestFlightInventory, Never>? =
            allowTestFlight ? Task.detached(priority: .utility) { await TestFlightInventory.loadOffPool(qos: .utility) } : nil
        if allowTestFlight { testFlightReadThisSession = true }

        // The refresh button is the one intent that asks TestFlight to sync
        // unconditionally — in a hidden instance of our own; see `TestFlightRefresh`.
        // A round of any intent can still earn one further down, from what the check
        // saw (`TestFlightSyncPolicy`). Started here,
        // before the scan, and awaited only after the network check, because its
        // wait is long and unrelated to everything else here: a store that never
        // moves holds it for the whole `TestFlightRefresh.defaultDeadline`. Awaited
        // up front, that is how long the button would spin before the scan began.
        //
        // But it does not start TestFlight until the read above has returned.
        // Starting TestFlight rebuilds that store, and for a few seconds it names no
        // beta as being tested; a read that lands in that window says "not testing"
        // for every beta (#518 — `docs/engine-notes/app-list-model.md` §4.2 has the
        // measurement, and what the race looked like before this wait). Bounded
        // like the round's own wait on that read, so a read that never returns
        // cannot hold the sync, and with it the round, hostage.
        //
        // One sync at a time for the whole app, not one per round. An automatic sync
        // outlives the round that started it (it is deliberately not awaited), so a
        // click landing seconds later would otherwise start a SECOND hidden
        // TestFlight beside it — two instances launched with
        // `createsNewApplicationInstance`, writing one Core Data store, each one's
        // settle detection watching the other's writes. The button joins the running
        // attempt instead: it is the same operation against the same store, so
        // waiting on it gives the user the same answer sooner than a fresh launch
        // would.
        let testFlightSync: Task<TestFlightRefresh.Outcome, Never>?
        if intent.refreshesTestFlight, mayReadTestFlight {
            if let inFlight = testFlightSyncTask {
                Log.app.notice("TestFlight sync: joining the attempt already running")
                testFlightSync = inFlight
            } else {
                // The previous round's rows: this sync starts before the scan.
                let expectingBetas = results.contains(where: \.app.isTestFlightApp)
                let started = Task.detached(priority: .utility) { [tfLoader] in
                    if let tfLoader { _ = await Self.firstResult(of: tfLoader, within: .seconds(2)) }
                    return await TestFlightRefresh().run(expectingBetas: expectingBetas)
                }
                testFlightSyncTask = started
                testFlightSync = started
                // Bounded for the reason `startAutomaticTestFlightSync` is: `run`
                // bounds its polling and `AppRestarter.launchTimeout` bounds the
                // launch it awaits first, but those are bounds in series rather than
                // one bound over the attempt, and a gate left closed by an attempt
                // that never returns would silently switch automatic syncs off for
                // the whole session. The round below still awaits `started` itself —
                // this only frees the gate.
                Task { @MainActor [weak self] in
                    _ = await Self.firstResult(
                        of: started, within: TestFlightRefresh.defaultDeadline + .seconds(30))
                    if self?.testFlightSyncTask == started { self?.testFlightSyncTask = nil }
                }
            }
        } else {
            testFlightSync = nil
        }

        // First scan with no TestFlight data → the list appears instantly, with no
        // wait on the prompt.
        let initialTF = TestFlightInventory(macRows: [], accessible: false)
        // User-added scan folders (Settings → Folders). Captured on the main actor
        // before hopping off it, since `prefs` is `@MainActor`-isolated.
        let extraScan = prefs.customScanLocations
        // Start token resolution early and off-main so a slow `gh` CLI overlaps the
        // local scan instead of freezing the UI or delaying the whole refresh later.
        let explicitToken = explicitGitHubToken()
        let usesCLI = prefs.useGitHubCLIToken
        var credentialGeneration = GitHubCredentials.shared.generation
        async let githubToken = Self.resolveGitHubToken(explicit: explicitToken)
        // The rows' filesystem facts are observed in the same hop, for the list
        // the scan just found — see `pathFacts` for why not on the main actor.
        let (scanned, scannedPathFacts) = await Task.detached(priority: .userInitiated) {
            let apps = AppScanner(extraLocations: extraScan, toolbox: toolbox, testflight: initialTF).scan()
            return (apps, InstallPathFacts.observing(apps.map(\.path)))
        }.value
        var found = scanned
        // The store was turned away above, before the scan knew which apps it would
        // have answered; now it does, so the menu can name them.
        // Only when the grant is what stopped it. With detection off no read was
        // wanted, and recording a refusal would have the menu offer Full Disk Access
        // for a read that would still not happen once it was given.
        if !mayReadTestFlight, detection.readsStore {
            FullDiskAccessNeeds.shared.recordRefusal(
                .testFlight, for: found.filter(\.isTestFlightApp).map { $0.bundleID ?? $0.id })
        }
        // Cold start (no rows yet): show plain `.unknown` rows while the check runs.
        // But when we already have results — e.g. the menu bar populated them and
        // the user just opened the workbench — DON'T blank them to `.unknown`, which
        // would make every update arrow vanish from the sidebar until the network
        // check lands a few seconds later. Carry the prior status/remote forward
        // (re-evaluated against the fresh on-disk version) so the list stays put and
        // the menu bar's data shows immediately; the check then overwrites it.
        // Cold start has no prior row to carry, but the store still knows what was
        // proven about these copies, so a Beta row is a Beta row from the first
        // paint rather than only after the first check lands. `Snapshot` is one
        // file read for the whole list — take it once, out here, never per app
        // (`docs/engine-notes/app-list-model.md` §4.7 records the draft that did).
        let proofs = ResolvedChannelStore.Snapshot()
        seedPathFacts(scannedPathFacts)
        results = results.isEmpty
            ? ScanRowAssembly.unchecked(found, proofs: proofs)
            : sorted(mergeScanned(found, proofs: proofs))
        prefetchRowIcons()
        lastScan = .now
        isScanning = false

        // Resolve TestFlight without blocking the list just shown. If it lands in
        // time, re-tag so TestFlight installs route correctly in this same pass; if
        // the prompt is still up, hand the still-running read to the re-apply path,
        // which re-checks the instant the user clicks Allow. Local reads are
        // milliseconds, so a timeout here means "the prompt is up".
        var testflight = initialTF
        if let tfLoader {
            if let loaded = await Self.firstResult(of: tfLoader, within: .seconds(2)), loaded.accessible {
                testflight = loaded
                let scanned = found
                let retagged = testflight
                found = await Task.detached(priority: .userInitiated) {
                    AppScanner.applyingTestFlightInventory(retagged, to: scanned)
                }.value
                results = sorted(mergeScanned(found))
            } else {
                Log.scan.info("TestFlight: read pending (TCC prompt unanswered) — proceeding without it")
                reapplyTestFlightWhenGranted(tfLoader)
            }
        }

        // The round's snapshot is accurate as of right here: the scan has been
        // published and TestFlight retagging (if any) has landed. The check below
        // takes minutes, during which the list does NOT hold still — a row install,
        // an app's own updater, a staged relaunch, a quit-handoff swap, a channel
        // switch. Whatever differs from this baseline when the round publishes
        // changed underneath it and must not be reverted to the snapshot (#255).
        let roundBaseline = results
        isChecking = true
        // A new round sends the token again, even one GitHub rejected last round.
        GitHubCredentials.shared.beginRound()
        // Remember what resolved, and under which Settings value, so the per-app
        // rechecks that follow this round's rows reuse it instead of asking `gh`
        // again (see `resolvedGitHubToken`). Unless the credentials changed since
        // this round read them: `gitHubCredentialsChanged` has resolved the new
        // ones, and this round only goes on checking with the old.
        let token = await githubToken
        if GitHubCredentials.shared.generation == credentialGeneration {
            // A full check resolves gh again, so it can observe an account
            // switch or logout that happened outside Settings.
            if let previous = resolvedGitHubToken, previous.generation == credentialGeneration,
               previous.token != token {
                GitHubCredentials.shared.changed()
                credentialGeneration = GitHubCredentials.shared.generation
                gitHubCredentialChanges += 1
            }
            resolvedGitHubToken = ResolvedGitHubToken(generation: credentialGeneration, explicit: explicitToken, usesCLI: usesCLI, token: token)
        }
        // Second witness for TestFlight rows, read off-main and bounded. It lives in
        // Notification Center's container — a different store behind a different
        // permission from TestFlight's own — so it is a separate way to be denied,
        // and nil here simply turns the witness off and leaves every verdict as it
        // was. Bounded for the same reason the TestFlight read above is: a read that
        // has not returned is a prompt that is still up, and the refresh must not
        // wait on it.
        // Not read at all when TestFlight's store may not be: it only ever qualifies
        // what that store says, and it sits in another app's container too.
        let announcements: TestFlightAnnouncements? = mayReadTestFlight
            ? await Self.firstResult(
                of: Task.detached(priority: .userInitiated) { await TestFlightAnnouncements.loadOffPool() },
                within: .seconds(2))
            : nil
        // Whether this Mac is signed in to the App Store (`AppStoreSignIn`), read only
        // by a round that may read TestFlight's store at all: signing out of
        // TestFlight leaves that store looking signed in until TestFlight next runs,
        // and this is what says otherwise. nil when it cannot be read.
        let appStoreSignedIn: Bool? = allowTestFlight ? await AppStoreSignIn.current() : nil
        let checker = UpdateChecker(
            sources: await makeSources(token: token),
            maxConcurrency: prefs.maxConcurrency,
            brewFallback: prefs.brewFallback,
            toolbox: ToolboxSource(inventory: toolbox),
            testflight: testflight,
            announcements: announcements,
            appStoreSignedIn: appStoreSignedIn,
            channelStore: ResolvedChannelStore.shared)
        // Ignored apps are not asked after. Nothing would be said about the answer,
        // so the request is pure cost — and against an unauthenticated GitHub hour
        // it is cost that crowds out the apps the user does watch.
        //
        // They stay in the list as rows, but with no remote at all rather than the
        // one they were last checked with: `mergeScanned` would otherwise carry the
        // old remote forward and keep re-deriving a verdict from it, so "Show all"
        // would show a frozen "3.2 → 3.3" that nothing is refreshing any more —
        // worse than saying nothing, because it reads as current.
        let checkable = found.filter { prefs.deservesCheck($0) }
        let ignored = found.filter { !prefs.deservesCheck($0) }
        Log.app.info(
            "refresh: checking \(checkable.count, privacy: .public) apps, skipping \(ignored.count, privacy: .public) ignored")
        // Ignored rows are never checked, so nothing downstream will ever put a
        // proven channel back on them — rebuilding them bare is not a blank that
        // the next check repairs, it is permanent until the user un-ignores. And
        // they are not inert: `prewarmChangelogs` below runs over `checked`
        // unfiltered, so a UTM Beta row that lost its channel here would go and
        // cache the FINAL track's changelog against itself.
        //
        // Read from the store, not from the row we were just holding: on the path
        // that actually matters — the app was already ignored when DuoUpdater
        // launched — there is no prior row to read, because nothing ever checked
        // it. The store is the only thing that survives a restart.
        // A round that skips TestFlight's store by rule keeps the TestFlight rows it
        // already has, instead of re-deriving them from an empty one; a round that
        // cannot read it at all re-derives them, and they say they cannot tell
        // (`RefreshIntent.keepsTestFlightVerdicts`).
        //
        // A round that read the store mid-rebuild keeps them too: that store has not
        // been told which builds exist, so an available beta would read as up to date
        // (`TestFlightInventory.isRebuilding`). Unlike the tick's case, something does
        // try to refresh these — the shared re-check below, which waits the rebuild
        // out. A store that stays half built past its wait leaves them as they are.
        let plan = ScanRowAssembly.roundPlan(
            checkable,
            // Never with detection off, for the same reason as a known-missing grant:
            // a kept verdict is one nothing will ever refresh.
            keepsTestFlightRows: detection.readsStore
                && (intent.keepsTestFlightVerdicts(fullDiskAccess: fullDiskAccess)
                    || (testflight.accessible && testflight.isRebuilding)),
            // Placeholders too: a cold launch's rows have no verdict yet, and one
            // answered from this store would be kept by every round after it.
            keepsPlaceholders: detection.readsStore && testflight.accessible && testflight.isRebuilding,
            onScreen: roundBaseline)
        if testflight.accessible, testflight.isRebuilding {
            Log.app.notice("refresh: TestFlight store is mid-rebuild — beta rows kept, answered after this round")
            // After the round publishes, for the reason `startAutomaticTestFlightSync`
            // gives: a repair landing first is undone by the publish.
            Task { @MainActor [weak self] in
                if let round = self?.refreshTask { await round.value }
                await self?.recheckTestFlightRows()
            }
        }
        // Under the generation the token was resolved in, which is what its
        // requests carry even after a change in Settings: what GitHub says to
        // them is not about the credentials in use then (`GitHubRateBudget.Store`).
        var checkedRows = await GitHubCredentials.$pinnedGeneration.withValue(credentialGeneration) {
            await checker.check(plan.check)
        } + plan.carried
        // The TestFlight rows above were answered from the store as it stood when
        // this round began. If the sync changed it, answer them again from the new
        // one — and only them, since nothing else reads that store. Tagging is
        // re-applied first because a wrapped iPhone/iPad app is recognized from the
        // store itself (#456), so a beta the sync just told us about is not yet a
        // TestFlight row in `checkable`. Not `recheckMany`: it decides whether to
        // read the store from the rows' tags and a scan taken without it, and
        // exactly those betas carry neither yet. The
        // re-read is bounded like the first one, for the same reason — a read that
        // has not returned is a prompt that is still up.
        // A round that was not given a sync up front can still earn one from what the
        // check just saw — the store is provably behind for some row, or nothing has
        // written it in `TestFlightSyncPolicy.floorInterval` (#539). It cannot be
        // started early, because its evidence IS the check's output; and it is
        // deliberately not awaited here, so it cannot delay this round's rows.
        //
        // Only for `.keepFresh`. This is the one thing that starts an app the user
        // did not start, so it is the one thing behind its own choice (#547) — the
        // Refresh button still syncs on `.whenAsked`, because that is the user
        // asking.
        if testFlightSync == nil, detection.syncsUnasked, allowTestFlight,
           testflight.accessible, testFlightSyncTask == nil {
            let evidence = TestFlightSyncPolicy.evidence(
                in: checkable, inventory: testflight, announcements: announcements)
            if let reason = TestFlightSyncPolicy.reason(
                evidence: evidence,
                storeStamp: TestFlightRefresh.storeStamp(),
                ledger: testFlightSyncLedger,
                now: .now
            ) {
                // "due", not "starting one": `run` returns before spawning anything
                // when there is no account to fetch for or no TestFlight to launch,
                // and a line claiming a hidden TestFlight was started is exactly the
                // diagnostic someone would read to decide whether that happens.
                Log.app.notice("TestFlight sync: due — \(Self.describe(reason), privacy: .public)")
                startAutomaticTestFlightSync(for: evidence)
            }
        }
        if let testFlightSync {
            let outcome = await testFlightSync.value
            Log.app.notice("TestFlight sync: \(String(describing: outcome), privacy: .public)")
            let synced = outcome.storeChanged
                ? await Self.firstResult(
                    of: Task.detached(priority: .userInitiated) { await TestFlightInventory.loadOffPool() },
                    within: .seconds(2))
                : nil
            if let synced, synced.accessible, synced.isRebuilding {
                // The sync ran out its deadline with TestFlight still waiting on its
                // second request. Answering from this store is the defect the wait in
                // `TestFlightRefresh.run` exists to prevent, so the round keeps what it
                // had and the shared path waits for the rebuild once the round has
                // published (the same ordering `startAutomaticTestFlightSync` uses).
                Log.app.notice("TestFlight sync: the store is still mid-rebuild — beta rows answered after this round")
                Task { @MainActor [weak self] in
                    if let round = self?.refreshTask { await round.value }
                    await self?.recheckTestFlightRows()
                }
            }
            if let synced, synced.accessible, !synced.isRebuilding {
                let targets = AppScanner.applyingTestFlightInventory(synced, to: checkable)
                    .filter(\.isTestFlightApp)
                let syncedAnnouncements = await Self.firstResult(
                    of: Task.detached(priority: .userInitiated) { await TestFlightAnnouncements.loadOffPool() },
                    within: .seconds(2))
                let resync = UpdateChecker(
                    sources: await makeSources(token: token),
                    maxConcurrency: prefs.maxConcurrency,
                    brewFallback: prefs.brewFallback,
                    toolbox: ToolboxSource(inventory: toolbox),
                    testflight: synced,
                    announcements: syncedAnnouncements,
                    appStoreSignedIn: appStoreSignedIn,
                    channelStore: ResolvedChannelStore.shared)
                let rechecked = await GitHubCredentials.$pinnedGeneration.withValue(credentialGeneration) {
                    await resync.check(targets)
                }
                Log.app.notice("TestFlight sync: re-checked \(rechecked.count, privacy: .public) TestFlight rows against the synced store")
                checkedRows = TestFlightRefresh.merging(checkedRows, resynced: rechecked)
            }
        }
        // Read after the check, not before: the round just flushed whatever it
        // proved, and a copy that was un-ignored and re-ignored between passes
        // should pick that up. A second read of a small file, once per round.
        let provenNow = ResolvedChannelStore.Snapshot()
        let checked = checkedRows + ScanRowAssembly.unchecked(ignored, proofs: provenNow)
        publishCheckRound(checked, baseline: roundBaseline)
        let automaticSetappUpdates = SetappAutomation.automaticUpdateCandidates(
            in: results,
            ignoredApps: ignored,
            hasStoredSkip: prefs.hasSkippedVersion,
            isVersionSkipped: { result in
                prefs.isVersionSkipped(result.app, version: result.remote?.versionSide)
            })
        await startSetappBackgroundUpdatesIfNeeded(
            for: automaticSetappUpdates.filter(isActionableUpdate))
        // Pre-warm the disk changelog cache for anything pending, so opening its
        // notes is instant (and a no-op network-wise for versions already cached).
        prewarmChangelogs(for: checked)
        // Log any newly-seen releases (those carrying a real vendor timestamp)
        // into the persistent release timeline.
        await recordReleaseTimeline(for: checked)
        // Reconcile the running set once per completed round. The live monitor is
        // KVO on `runningApplications` (`docs/engine-notes/app-list-model.md` §2),
        // but this round just spent minutes on the network, and every verdict below
        // reads `isRunning` — `computeRestartInfo` decides which rows say
        // "Relaunch", `defersToSelfUpdater` decides whether an app is handed to its
        // own updater. A floor under the live path costs one snapshot and a
        // memoized resolve per round (`RunningBundlePathCache` has the numbers).
        //
        // Through the full handler, not a bare `refreshRunningApps()`. A bare
        // refresh would *absorb* whatever the live path missed — the set would
        // quietly become correct, and the next real event, diffing against the
        // already-corrected set, would see nothing changed and skip the channel
        // recheck that the missed quit was supposed to trigger. Reconciling through
        // the handler means a change this call discovers is still reacted to. Its
        // restart branch is inert here (`isChecking` is still true) and
        // `computeRestartInfo` runs immediately below anyway.
        handleRunningAppsChange()
        await computeRestartInfo()
        await computeSelfUpdateStaging()
        if prefs.pruneOrphanBackups {
            // Deletes whole bundle copies: Dispatch, not a detached task, which
            // would still hold a cooperative thread for all of it.
            _ = await offCooperativePool(qos: .utility) { BackupStore.pruneOrphans() }
        }
        // Not behind `pruneOrphanBackups`, deliberately. That setting governs
        // retention — whether a backup whose app is gone is still worth keeping —
        // and this removes things that are not backups at all: a `.staging-` dir
        // from a save that was cut off, and key directories with no sidecar,
        // which no read path can see and no other cleanup would ever touch. There
        // is no rollback point to lose here, only bytes nobody can spend.
        let inFlight = await BackupTransferQueue.shared.protectedKeys
        await Task.detached(priority: .utility) {
            BackupStore.sweepStaleScratch(excluding: inFlight)
        }.value
        await refreshBackupIndex()
        isChecking = false
        // A rescan asked for while the round ran (a post-relaunch revert note's,
        // say) left `localRescanDeferred` set; run it now rather than leave the
        // round's pre-revert rows up until the 180 s backstop. A no-op when
        // nothing was deferred — the retry path does the same.
        await drainDeferredLocalRescan()
        // Whether this round's token was rejected; one that was not clears the
        // banner the last round left up.
        gitHubTokenRejected = GitHubCredentials.shared.isRejected
        recordCheckOutcomes(checked)
        scheduleAutomaticRetry(afterRound: checked, intent: intent)
        lastCheck = .now
        answeredThisLaunch = true
        prefs.lastCheckDate = lastCheck  // persist so the scheduler survives relaunches
        // Ready before Diagnostics is opened, so even the first visit after launch
        // draws the list rather than a spinner the list then replaces.
        await reloadRecipeHealth()
        // Announce anything newly pending — keyed off a persisted baseline, so it
        // fires no matter which refresh path got here first (background or manual).
        notifyNewUpdates()
        announceAppleSessionExpiryIfNeeded()
        // Force-push (not plain `sync`) so every check re-asserts the badge even when the
        // count is unchanged — otherwise a wiped badge (e.g. after a Dock restart) never
        // comes back, since re-setting the same value is a no-op the Dock skips.
        AppDockBadge.syncSoon(count: badgeCount)
        Log.app.info("refresh done: \(self.updateCount, privacy: .public) updates, \(self.needsRestart.count, privacy: .public) need restart")
    }

    /// Snapshots of what the pure `UpdatePolicy` decides on — the preferences and
    /// the live model state it must never reach for itself. Read on the main
    /// actor, passed by value, so the policy stays side-effect-free and testable.
    private var policySettings: UpdateSettings {
        UpdateSettings(
            appStoreUpdateStrategy: prefs.appStoreUpdateStrategy,
            vendorInstallPolicy: prefs.vendorInstallPolicy,
            declinedElevationKeys: prefs.declinedElevationKeys,
            allowsDigestOnlyInstalls: prefs.allowsDigestOnlyInstalls)
    }
    /// Whether App Store updates take the mas route. Read by the row views: a
    /// wrapped iPhone/iPad app is a store redirect there and a one-click on the
    /// incremental route, and "`canAutoInstall` is false" alone does not say which
    /// (a declined elevation reaches the same branch).
    var appStoreStrategyIsFullDownload: Bool { prefs.appStoreUpdateStrategy == .full }

    func installNote(for result: UpdateResult) -> String? {
        if helperClient.isConfirmingApproval, appStoreStrategyIsFullDownload,
           result.remote?.appStore != nil, canAutoInstall(result) {
            return String(localized: "Confirming helper approval…")
        }
        if let note = installNotes[result.id], Self.noteApplies(note, to: result) {
            return deskPortGuidance(note, for: result) ?? AutomaticUpdateReasonText.manualGuidance(note)
        }
        return stagedPackageNote(for: result)
    }

    // A note can outlive its offer or the installed version at this path.
    // Keep the record. Only a complete warning for this app is conditional.
    private static func noteApplies(_ note: String, to result: UpdateResult) -> Bool {
        guard AutomaticUpdateReasonText.manualUpdateReasons[note] != nil else { return true }
        return result.hasUpdate && result.remote != nil
            && OneClickGateRegistry.manualVersionGate(for: result.app, offering: result.remote)?.reason == note
    }

    private var policyEnvironment: InstallEnvironment {
        InstallEnvironment(
            isHelperEnabled: helperEnabled || helperClient.isConfirmingApproval,
            runningAppPaths: runningAppPaths,
            stagedSelfUpdates: pendingSelfUpdate,
            elevationRequiredPaths: pathFacts.elevationRequiredPaths,
            runningBundleIDs: runningBundleIDs,
            runtimeKeys: pathFacts.runtimeKeys,
            inputMethods: pathFacts.inputMethods,
            packageInstallerAvailable: packageHelperAvailable)
    }

    /// The filesystem facts every row's policy questions are answered from — which
    /// installs need an administrator prompt to replace, each install's comparable
    /// (`realpath`-resolved) path, and which installs are input methods — observed
    /// off the main actor when the list is produced, and only looked up after that.
    ///
    /// Why they must never be asked from a read: `policyEnvironment` is built fresh
    /// by every `isRunning` / `canAutoInstall` / `requiresInstaller` query, and the
    /// popover and the sidebar ask those PER ROW, on the main actor, again on every
    /// download tick. The unmemoized elevation set, the keyed memo that replaced it,
    /// and the profiles behind both: `docs/engine-notes/app-list-model.md` §4.5.
    ///
    /// Why they are no longer a lazy memo: the memo was cleared by `results.didSet`
    /// and rebuilt by the next read — and the next read after a write is a view
    /// body. With the menu closed nothing reads, so a write made in the background
    /// left both rebuilds to the first body of the next open: profiled, the menu
    /// header's `canUpdateAll` paid them before the open's own rescan had even
    /// run. §4.5 has that profile.
    ///
    /// **Staleness.** Every write to `results` re-observes (`reobservePathFacts`),
    /// so these are never older than the list's last write — the same bound the
    /// memo had — except for the moment the re-observation is in flight, when
    /// the previous observation keeps answering for the installs it covers. An
    /// answer can only differ across that moment for an install whose permissions
    /// or symlinks changed without its path changing, and the refresh replaces it
    /// as soon as it lands (and invalidates the views that read it, which is why
    /// this one is observed). An install the previous observation never saw — one
    /// that just appeared — is observed synchronously in `didSet`, because
    /// `elevationRequiredPaths` is a set and cannot tell "does not need an
    /// administrator" from "never asked". That is one app per new install, not
    /// the list; the full list is seeded off-main by `performRefresh`'s scan.
    private var pathFacts = InstallPathFacts()

    /// The off-main re-observation in flight, if any, and whether `results` was
    /// written while it ran — its answer is then for a list that no longer
    /// exists, so it is thrown away and the observation re-run for the current one.
    @ObservationIgnored private var pathFactsRefresh: Task<Void, Never>?
    @ObservationIgnored private var pathFactsRefreshOwed = false

    /// Called from `results.didSet`: observe any install the facts have never
    /// seen, here and now (see `pathFacts` for why that cannot wait), then
    /// re-observe the whole list off the main actor.
    private func reobservePathFacts() {
        let paths = results.map(\.app.path)
        let unobserved = pathFacts.unobserved(in: paths)
        if !unobserved.isEmpty { pathFacts.observe(unobserved) }
        guard pathFactsRefresh == nil else {
            pathFactsRefreshOwed = true
            return
        }
        pathFactsRefresh = Task { [weak self] in
            let fresh = await Task.detached(priority: .utility) {
                InstallPathFacts.observing(paths)
            }.value
            guard let self else { return }
            self.pathFactsRefresh = nil
            if self.pathFactsRefreshOwed {
                self.pathFactsRefreshOwed = false
                self.reobservePathFacts()
            } else if fresh != self.pathFacts {
                self.pathFacts = fresh
            }
        }
    }

    /// Seed `pathFacts` with an observation taken off the main actor for the list
    /// about to be written, so the write's `didSet` finds every install already
    /// observed. Unchanged facts are not re-assigned: `pathFacts` is observed, and
    /// an equal assignment would still invalidate every row that reads it.
    private func seedPathFacts(_ observed: InstallPathFacts) {
        if observed != pathFacts { pathFacts = observed }
    }

    /// True when this update installs seamlessly in place (Sparkle EdDSA, or a
    /// drag-to-Applications Homebrew cask). Excludes `pkg` casks, which need the
    /// system installer — see `requiresInstaller`.
    ///
    /// A Homebrew result only ever reaches us when the app was *actually*
    /// installed via Homebrew (the source gates on the local Caskroom), so
    /// `brew install --cask --force` here updates through the app's real
    /// channel — no cross-channel mixing.
    func canAutoInstall(_ result: UpdateResult) -> Bool {
        UpdatePolicy.canAutoInstall(result, settings: policySettings, environment: policyEnvironment)
    }

    /// The detail pane's caption for an app whose only one-click proof is the file
    /// hash GitHub publishes (`InstallTrust.publishedDigestOnly`): what its update
    /// is checked against, or why it is not offered. Nil for every other app, and
    /// while nothing is on offer (`UpdatePolicy.digestOnlyOffer`). The "may ask …
    /// again" wording is TN3127's: an ad-hoc signature's designated requirement is
    /// tied to that one build, so macOS "can't reliably track the identity of the
    /// code" across updates.
    func digestOnlyNote(for result: UpdateResult) -> String? {
        // A MyGo app is checked against its developer's own update signature
        // (`InstallTrust.myGoSignatureOnly`), not a GitHub hash, and is not behind
        // the setting: its own words, and never the "turned off" state.
        if result.remote?.installTrust == .myGoSignatureOnly || result.remote?.installTrust == .nshSignatureOnly {
            switch UpdatePolicy.digestOnlyOffer(result, settings: policySettings) {
            case nil, .turnedOff?:
                return nil
            case .noPublishedDigest?:
                return String(localized: "This app has no developer signature, and its update feed signs no file for this release, so it can’t be updated in one click.")
            case .offered?:
                return String(localized: "This app has no developer signature, so only its developer’s update signature is checked. macOS may ask you to grant its privacy permissions (like Screen Recording or Accessibility) again after each update.")
            }
        }
        switch UpdatePolicy.digestOnlyOffer(result, settings: policySettings) {
        case nil:
            return nil
        case .turnedOff?:
            return String(localized: "This app has no developer signature, so it isn’t updated in one click unless you allow it in Settings — checked only against the file hash GitHub publishes.")
        case .noPublishedDigest?:
            return String(localized: "This app has no developer signature, and GitHub publishes no file hash for this release, so it can’t be updated in one click.")
        case .offered?:
            return String(localized: "This app has no developer signature, so only the file hash GitHub publishes is checked. macOS may ask you to grant its privacy permissions (like Screen Recording or Accessibility) again after each update.")
        }
    }

    /// Whether `digestOnlyNote` is the "turned off" one, which the pane follows
    /// with a way to the setting.
    func digestOnlyIsTurnedOff(for result: UpdateResult) -> Bool {
        UpdatePolicy.digestOnlyOffer(result, settings: policySettings) == .turnedOff
    }

    /// A row updated through the Apple Developer sign-in (`.xcode` route).
    func isXcodeRow(_ result: UpdateResult) -> Bool {
        result.remote?.sourceName == "Xcode Releases"
    }

    // Keep the stored English text for failure reporting.
    private func deskPortGuidance(_ message: String, for result: UpdateResult) -> String? {
        AutomaticUpdateReasonText.installGuidance(message, appName: result.app.name, bundleID: result.app.bundleID)
    }

    /// Rollback rows show stored failures only. The update row can also
    /// explain a sign-in action when there is no stored failure.
    func storedInstallErrorText(for result: UpdateResult) -> String? {
        guard let error = installErrors[result.id] else { return nil }
        return deskPortGuidance(error, for: result) ?? error
    }

    /// The red line under a row's name: its install error, else — on an Xcode
    /// row offering Sign In… because Apple ended the session — that. Keyed on
    /// the row's own route, so the line and the button appear together: an
    /// up-to-date, ignored or skipped Xcode row stays quiet. Not stored in
    /// `installErrors`, which the many paths that clear it would wipe while the
    /// session is still expired; this reads the session itself, so the line
    /// goes away exactly when signing in brings the Update button back.
    func installErrorText(for result: UpdateResult) -> String? {
        if let error = storedInstallErrorText(for: result) { return error }
        guard isXcodeRow(result), isActionableUpdate(result),
              rowRoute(for: result) == .appleSignIn(.expired)
        else { return nil }
        return AppleDeveloperSession.expiredMessage
    }

    /// The Xcode row's "Sign In…": sign in, and nothing more — the row goes back
    /// to Update and the user clicks it when they choose.
    func signInToAppleDeveloper() {
        Task { _ = await AppleDeveloperSignInWindow().present() }
    }

    /// True when this update is a `pkg` (a `pkg` cask, or a vendor pkg): we
    /// download the official package and open it in the system installer (which
    /// prompts for admin itself).
    ///
    /// For Vendor we key strictly on a `.pkg` install spec — NOT on
    /// `requiresManualInstaller`, which a *detection-only* vendor recipe also
    /// sets (meaning "send the user to download by hand"). Conflating the two
    /// made detection-only apps (LM Studio, Chrome, …) wrongly show an installer
    /// button pointed at their version-check endpoint.
    func requiresInstaller(_ result: UpdateResult) -> Bool {
        UpdatePolicy.requiresInstaller(result, environment: policyEnvironment)
    }

    /// Whether, per the user's `vendorInstallPolicy`, this update should be handed
    /// to the app's OWN updater rather than installed over by us right now. True for
    /// running self-updating apps when the policy is `.deferWhenRunning`. A
    /// not-running app (nothing to disturb) or the `.alwaysOverwrite` policy installs
    /// in place as usual. Detection-only vendor apps (no installable spec) already
    /// just "Open" their update path, so they're excluded here.
    func defersToSelfUpdater(_ result: UpdateResult) -> Bool {
        UpdatePolicy.defersToSelfUpdater(result, settings: policySettings, environment: policyEnvironment)
    }

    /// Hand a running self-updating app off to its own update path instead of
    /// swapping the bundle under it: open an app-scheme deep link (Chrome's
    /// `chrome://settings/help` makes Keystone check+download) when the recipe
    /// carries one, otherwise just bring the app forward so its built-in updater
    /// (MAU, a daemon, Sparkle) applies the update on its own schedule.
    func openSelfUpdater(_ result: UpdateResult, activating: Bool = true) {
        installErrors[result.id] = nil
        if let releasePage = UpdatePolicy.releasePageForDeferral(result) {
            if activating { NSWorkspace.shared.open(releasePage) }
            return
        }
        if let url = result.remote?.pageURL, let scheme = url.scheme,
           scheme != "http", scheme != "https" {
            NSWorkspace.shared.open(
                [url], withApplicationAt: result.app.path,
                configuration: NSWorkspace.OpenConfiguration())
            let note = String(localized: "Opened \(result.app.name) — its own updater is applying the update.")
            installNotes[result.id] = note
            inFlightNotes[result.id] = note
        } else {
            // Detached from this call so a slow LaunchServices activation doesn't
            // block the main actor (see `AppRestarter.launchApp`); the note below
            // is what the user actually waits on, and it lands immediately either way.
            let path = result.app.path
            Task { await AppRestarter.launchApp(path, activates: activating) }
            let migration = result.nativeUpdaterRequirementReason
            let note = migration ?? String(localized: "\(result.app.name) is running — brought it to the front so its own updater applies the update. Quit it (or switch to “Always replace” in Settings) to install directly.")
            installNotes[result.id] = note
            inFlightNotes[result.id] = note
            selfUpdaterHandoffs[result.id] = (note, migration, result.app.bundleID)
        }
        Log.app.info("defer-to-self-updater: \(result.app.name, privacy: .public)")
    }

    /// A cheap, network-free rescan to run whenever the menu opens. Re-reads each
    /// app from disk and re-evaluates it against the remote we already fetched, so
    /// we notice an app that updated itself in the background (its own Sparkle/
    /// Squirrel/Keystone updater, or brew) — the on-disk version jumps ahead while
    /// the running process stays old. That flips its row to up-to-date AND lets
    /// `computeRestartInfo` surface a Restart badge. No network: the full update
    /// check still runs on first open and on the manual refresh.
    /// `unattended` says the trigger was a timer or FSEvents rather than something
    /// the user aimed at us. It decides which TestFlight gate the scan uses — see
    /// `unattendedMayReadTestFlightStore` — because this one function serves both
    /// callers and `mayReadTestFlightStore` admits `.unknown`, which is right only
    /// for a refresh someone asked for. No default: every caller states it, so a
    /// new unattended trigger can't silently fall through to the attended gate.
    private func refreshLocal(unattended: Bool) async {
        // Don't churn the list while an install is in flight: this rebuilds and
        // re-sorts `results` wholesale, which would reorder/replace the row under
        // an active spinner. Installs key by id and finish fine, but the visible
        // row shouldn't shuffle mid-install. (`installAll` calls `performLocalRescan`
        // directly in its post-batch sweep — installs done, nothing to churn.)
        // Say WHY when we skip: silent guards make "the list didn't update"
        // indistinguishable from "the watcher never fired" (the dead-stream
        // incident, `docs/engine-notes/app-list-model.md` §4.6). Debug level: one
        // line per skipped rescan, off unless someone is looking.
        guard !results.isEmpty, !isChecking, installing.isEmpty, !isInstallingAll else {
            let reason = results.isEmpty ? "no results yet"
                : isChecking ? "a check is running"
                : isInstallingAll ? "batch install in flight"
                : "install in flight (\(installing.count))"
            Log.app.debug("local rescan: skipped — \(reason, privacy: .public)")
            return
        }
        await performLocalRescan(unattended: unattended)
    }

    /// The guard-free body of `refreshLocal`: re-scan disk, re-derive every row's
    /// status against its cached remote (network-free), and refresh the
    /// restart/staging/backup flags. Callers that have already ensured no install is
    /// mid-flight — `refreshLocal` (behind its guard) and `installAll`'s post-batch
    /// sweep — go through here so an app that self-updated externally is re-evaluated
    /// and clears, not just the restart badge.
    private func performLocalRescan(unattended: Bool) async {
        localRescanDeferred = false
        // Re-derive which apps are running. `armRunningAppsMonitor` keeps this live
        // off KVO on `runningApplications` (`docs/engine-notes/app-list-model.md`
        // §2) — but a rescan re-reads everything else from disk anyway, and this
        // set is one snapshot plus a memoized resolve (`RunningBundlePathCache`).
        // Keeping it is a floor under the live path, not a substitute for it.
        refreshRunningApps()
        let extraScan = prefs.customScanLocations
        // The scanner's default reads TestFlight's store — not when that read
        // cannot succeed, and not when nobody asked for this rescan. A timer or an
        // FSEvents change reaching the ATTENDED gate would open another app's
        // container with nothing known about the grant, which is the read that
        // raises macOS's "access data from other apps" prompt (`TestFlightDetection`
        // states the rule; the store watcher and the local poll already use
        // `unattendedMayReadTestFlightStore`). `installAll`'s sweep and the
        // menu/workbench opens and focus refreshes keep the attended gate: the user
        // is there. The workbench's own 180s backstop timer is not — it fires
        // whether or not anyone's looking — so it passes `unattended: true`.
        let readsTestFlight = unattended ? unattendedMayReadTestFlightStore : mayReadTestFlightStore
        // The merge and the sort ride the same hop as the scan, against a snapshot
        // of everything they read here. Both are pure over those inputs, and on
        // the main actor they were a visible share of the first popover and
        // workbench opens (a localized name compare per sort comparison, a
        // proofs-file read and decode, a carried-forward row per app).
        let prior = results
        let priorGeneration = resultsGeneration
        let restart = needsRestart, staged = pendingSelfUpdate
        let armed = armedSelfInstallers, pinned = pinnedOrder
        let sort = prefs.appSortOrder
        // The whole closure off the cooperative pool, not just the TestFlight
        // read: `AppScanner.scan()` is synchronous to the bottom and bounded the
        // same way (see `BoundedBlockingWork`), so a detached task here parks a
        // cooperative thread for as long as the app-data gate goes unanswered.
        let ((found, rows), owned) = await InstallTable.scan({ installTable }) {
            await offCooperativePool(qos: .userInitiated) {
                let found = AppScanner(
                    extraLocations: extraScan,
                    testflight: readsTestFlight
                        ? TestFlightInventory() : TestFlightInventory(macRows: [], accessible: false)
                ).scan()
                let merged = ScanRowAssembly.merged(
                    found, prior: prior, proofs: ResolvedChannelStore.Snapshot())
                return (found, RowOrder.sorted(
                    merged, needsRestart: restart, stagedSelfUpdates: staged,
                    armedSelfInstallers: armed, pinnedOrder: pinned, sort: sort))
            }
        }
        // The scan takes long enough for any of those to move under it — a check
        // round publishing, a row refreshed, an install starting and freezing the
        // order. The rows are applied only if none did; otherwise they are merged
        // and sorted again here against the current state, which is exactly what
        // this line did before the hop existed.
        //
        // Either way, a row an install owned while the scan ran keeps the row it
        // has now (`InstallOwnership`): the scan may have read its bundle before
        // or during the swap, and the install writes its own row once it has
        // re-checked. Re-merged, that read put the old version back with a live
        // Update — a row clicked on its own whose install lands during Update
        // All's closing rescan.
        if resultsGeneration == priorGeneration, needsRestart == restart,
           pendingSelfUpdate == staged, armedSelfInstallers == armed, pinnedOrder == pinned,
           prefs.appSortOrder == sort {
            results = owned.isEmpty ? rows
                : sorted(InstallOwnership.applying(rows, keeping: owned, from: results))
        } else {
            results = sorted(InstallOwnership.applying(mergeScanned(found), keeping: owned, from: results))
        }
        prefetchRowIcons()
        await computeRestartInfo()
        await computeSelfUpdateStaging()
        await refreshBackupIndex()
        syncDockBadge()
        await repairStaleXcodeCopyNames()
    }

    /// A side-by-side Xcode copy keeps the name it was installed under, and an
    /// in-place update keeps the path: `Xcode-27.2-beta-3.app` that updated to
    /// the 27.2 release still says "beta 3" in Finder and in the download
    /// centre. Rename the copies **DuoUpdater itself named** and carry their
    /// preferences across; a name somebody chose is never touched
    /// (`XcodeSideBySideInstaller.staleName`).
    ///
    /// After a rescan, not during an install: the rename changes the row's id
    /// (the path), and an install's reopen/relaunch logic is holding the old
    /// one.
    ///
    /// The folders are read directly rather than through `results`: a copy
    /// holding the same build as another is folded by
    /// `AppScanner.dedupeIdenticalInstalls`, and the one that loses is exactly
    /// the stale-named one (`Xcode-27.2-beta-3.app` beside `Xcode.app` after the
    /// beta was updated to the release), so the list never mentions it.
    private func repairStaleXcodeCopyNames() async {
        guard !isRepairingXcodeNames else { return }
        isRepairingXcodeNames = true
        defer { isRepairingXcodeNames = false }
        var renamed = false
        let folders = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: NSHomeDirectory() + "/Applications", isDirectory: true),
        ]
        for folder in folders {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)) ?? []
            for path in entries where path.pathExtension == "app"
                && path.lastPathComponent.hasPrefix("Xcode-") {
                guard let bundle = Bundle(url: path),
                      bundle.bundleIdentifier == AppScanner.xcodeBundleID,
                      let version = bundle.object(
                          forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                      let destination = XcodeSideBySideInstaller.staleName(
                          installedAt: path, version: version)
                else { continue }
                // Nothing runs from a bundle being renamed, and nothing is
                // overwritten.
                guard !runningAppPaths.contains(UpdatePolicy.runtimeBundlePath(path)) else { continue }
                guard !FileManager.default.fileExists(atPath: destination.path) else {
                    Log.install.notice(
                        "rename: \(path.lastPathComponent, privacy: .public) left as it is — \(destination.lastPathComponent, privacy: .public) already exists")
                    continue
                }
                do {
                    try FileManager.default.moveItem(at: path, to: destination)
                    prefs.migrateInstallPreferences(
                        fromPath: path.path, toPath: destination.path,
                        bundleID: AppScanner.xcodeBundleID, among: results)
                    Log.install.notice(
                        "rename: \(path.lastPathComponent, privacy: .public) → \(destination.lastPathComponent, privacy: .public)")
                    renamed = true
                } catch {
                    Log.install.error(
                        "rename failed: \(path.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        if renamed { await performLocalRescan(unattended: false) }
    }

    /// Re-read a single app from disk and re-derive its row plus the restart/staging
    /// flags — the per-app equivalent of `refreshLocal`, but WITHOUT its
    /// `installing.isEmpty` guard. The wholesale `refreshLocal` deliberately no-ops
    /// while any install is in flight (so it doesn't churn the list under an active
    /// spinner), which means a quit-to-apply action that lands *during* an "Update
    /// All" batch would otherwise have its refresh silently dropped — stranding a
    /// stale "1.x → 1.y / Relaunch" row that never clears (the app is already current
    /// on disk and running the new build, but the row never got re-read). Only the
    /// touched row is replaced here, so the concurrently-installing app's spinner row
    /// is left intact.
    private func refreshRow(_ result: UpdateResult) async {
        // A nil recheck means the re-scan found no readable bundle at this
        // row's own path right now — gone, unparseable, or resolved to a
        // different identity, and it cannot say which (`PreInstallDecision
        // .unreadable`). This function and the three others that only paint a
        // row (`recheckAfterUnignore`, `recheckChannelSwitches`, `retry`) all
        // keep the existing row on nil rather than dropping it: removing rows
        // is the next full scan's job, and dropping this one on what may be a
        // transient read would make the app blink out of the list.
        //
        // The two recomputes below still run on nil, even though the row
        // itself doesn't change: they're whole-set sweeps, not row-scoped, so
        // "this one row was unreadable just now" says nothing about whether
        // they still have work to do. `relaunchStagedUpdate` calls this right
        // after a vendor updater has been rewriting the bundle — exactly when
        // a transient unreadable is most likely — and its own comment counts
        // on `computeSelfUpdateStaging`'s departed-id sweep to clear the
        // staged flag and reminder banner once the swap has landed.
        guard let updated = await recheck(result) else {
            await computeRestartInfo()
            await computeSelfUpdateStaging()
            return
        }
        replaceRow(updated)
        await computeRestartInfo()
        await computeSelfUpdateStaging()
    }

    // MARK: - Homebrew formulae (CLI tools)

    /// When to re-read the brew package list (`brewLane`). A read is local (no
    /// implicit `brew update`) but costs 9–10 `brew` runs (`brewLane`).
    private func brewDecision(_ trigger: RefreshTrigger) -> RefreshDecision<Void> {
        BrewRefreshPolicy.decide(
            trigger, sinceLastRead: brewLane.sinceLastPass,
            ourBrewRunGoing: brewUpgrading || homebrewUpdating || !upgradingFormulae.isEmpty,
            brewIsIdle: brewIsIdle)
    }

    private func clearBrewInventory() {
        brewInventoryPrefix = nil
        brewOutdatedFormulae = []
        brewFormulae = []
        brewUnchecked = []
        brewCaskLifecycles = []
        brewAppCasks = []
        brewReadError = nil
    }

    /// `brewLane`'s read-only pass. Failed reads retain their previous answers;
    /// successful empty results clear them. A failure never disables Update.
    private func readBrewFormulae() async {
        // Beside the read, not after it: the feeds may wait on the network, and
        // nvm's node has notices with no Homebrew at all. The feeds ask each
        // source each time, conditionally (`RuntimeSecurityFeeds`). Only the
        // latest read's report lands: an older one scanned the installs before
        // an upgrade, and the coalesced asks let it finish after a newer one.
        runtimeSecurityGeneration += 1
        let securityGeneration = runtimeSecurityGeneration
        Task {
            let report = await RuntimeSecurityFeeds.shared.report()
            if securityGeneration == runtimeSecurityGeneration { runtimeSecurity = report }
        }
        brewRefreshGeneration += 1
        let generation = brewRefreshGeneration
        guard let (prefix, service) = BrewFormulaService.selectedInstallation() else {
            clearBrewInventory()
            brewChecked = true
            return
        }
        let clock = ContinuousClock()
        let started = clock.now
        let previousPrefix = brewInventoryPrefix
        // Paint a first inventory quickly. A refresh keeps the old tree up until
        // all reads land together, so opening the window does not remove badges.
        brewReadsInFlight += 1
        defer { brewReadsInFlight -= 1 }
        var readErrors: [String] = []
        var leaves: [BrewInstalledFormula]?
        do {
            leaves = try await service.installedLeaves()
        } catch {
            readErrors.append("brew leaves: \(error.localizedDescription)")
        }
        let leavesRead = clock.now - started
        if generation == brewRefreshGeneration, brewPackageInventory.isEmpty, let leaves,
           prefix == BrewFormulaService.selectedPrefix {
            if previousPrefix != prefix { clearBrewInventory() }
            brewFormulae = leaves
            brewInventoryPrefix = prefix
        }

        // Phase 2 — the slower `brew outdated` read: learn which leaves have an
        // upgrade, then re-stamp the already-shown list so badges appear in place
        // (updates floating to the top). `brewChecked` flips only here, since until
        // outdated returns we don't actually know the update state — and only for
        // the latest read, which is the one whose results get applied.
        defer { if generation == brewRefreshGeneration { brewChecked = true } }
        // Independent of `outdated()` — four local reads, started now so they
        // overlap it rather than queueing behind it.
        // The person's own scan folders give an app a row too (`caskFacts`).
        let extraFolders = prefs.customScanPaths
        async let report = service.installedReport(extraFolders: extraFolders)
        var outdated: [BrewOutdatedFormula]?
        do {
            outdated = try await service.outdated()
        } catch {
            readErrors.append("brew outdated --formula: \(error.localizedDescription)")
        }
        var outdatedCasks: [BrewOutdatedFormula]?
        do {
            outdatedCasks = try await service.outdatedCasks(extraFolders: extraFolders)
        } catch {
            readErrors.append("brew outdated --cask: \(error.localizedDescription)")
        }
        let installed = await report
        readErrors += installed.readErrors
        // Only the latest refresh may publish data or failures. An older pass can
        // finish after a newer one, including after Homebrew was uninstalled.
        guard generation == brewRefreshGeneration else { return }
        guard prefix == BrewFormulaService.selectedPrefix else {
            clearBrewInventory()
            Task { await brewLane.handle(.afterAction("Homebrew installation changed")) }
            return
        }
        let previous = BrewReadMerge(
            inventory: brewPackageInventory, outdated: brewPackageOutdated,
            unchecked: brewUnchecked, caskLifecycles: brewCaskLifecycles, appCasks: brewAppCasks)
        let merged = previous.merging(
            leaves: leaves, formulaUpdates: outdated, caskUpdates: outdatedCasks, report: installed,
            retainingPrevious: previousPrefix == prefix)
        brewInventoryPrefix = prefix
        brewFormulae = merged.inventory
        brewOutdatedFormulae = merged.outdated
        brewUnchecked = merged.unchecked
        brewCaskLifecycles = merged.caskLifecycles
        brewAppCasks = merged.appCasks
        brewReadError = readErrors.isEmpty ? nil : readErrors.joined(separator: "\n")
        let total = clock.now - started
        Log.app.notice("brew read: \(Log.seconds(total), privacy: .public) — leaves \(Log.seconds(leavesRead), privacy: .public), \(merged.inventory.count, privacy: .public) packages, \(merged.outdated.count, privacy: .public) outdated, \(merged.unchecked.count, privacy: .public) unchecked, \(readErrors.count, privacy: .public) read failures")
        if let brewReadError { Log.app.info("brew check failed: \(brewReadError, privacy: .public)") }
        // A partial first pass is not a complete announcement baseline. Nor can
        // retained old offers be announced as newly checked during a failure.
        if readErrors.isEmpty { notifyNewHomebrewUpdates() }
        prewarmFormulaReleases()
    }

    /// Warm formula release notes after a brew refresh so selecting an outdated
    /// formula paints instantly instead of spinning on a `brew info` + GitHub fetch.
    /// Rate-limit-aware: a disk-cached version loads for free (no Process, no API
    /// call), but an UNcached formula is fetched up front only when a GitHub token is
    /// present. Without a token the service stays deliberately lazy (on-select) so a
    /// screenful of outdated formulae can't burn the 60/hr unauthenticated budget —
    /// the disk cache still makes every re-select and relaunch instant.
    /// CPython's uncached archives are also left to the on-select path.
    private func prewarmFormulaReleases() {
        // Cheap synchronous skip for what we already hold at this exact version.
        // NOT the authoritative guard — that is the `claim` below, and it has to
        // stay there so we never hold a slot we might not fill. This only keeps
        // a refresh from spawning a task and a disk read per formula for work
        // that is already done: `readBrewFormulae` runs on every menu-bar
        // open, not just after an upgrade.
        let pending = brewFormulae.filter { formula in
            formula.kind == .formula && formula.hasUpdate && formulaReleases.state(
                name: formula.name,
                version: formula.availableVersion ?? formula.installedVersion) == nil
        }
        // Decided BEFORE the token, which is the point: resolving one is a
        // `gh auth token` subprocess in the zero-config case, and this runs on
        // every menu-bar open for every brew user. Nothing to warm must cost
        // nothing — it used to cost a subprocess with zero outdated formulae.
        guard !pending.isEmpty else { return }
        // One task for the whole pass, through the recheck cache: the resolution is
        // shared by every formula below (a per-formula resolve would be N
        // subprocesses), and a later pass reuses what this one recorded.
        let tokenTask = Task { [weak self] in await self?.githubTokenForRecheck() }
        for formula in pending {
            let version = formula.availableVersion ?? formula.installedVersion
            Task { [weak self] in
                guard let self else { return }
                // Decide whether we will load BEFORE claiming, never the other way
                // round. An earlier revision claimed the slot up front and released
                // it again on the no-token/uncached path; that briefly-held claim
                // was enough to turn away the detail pane's `.task(id:)` — which
                // fires once per version and had no reason to fire again — leaving
                // an open pane spinning on an entry nobody would ever fill.
                let cached = await self.formulaReleaseService.cached(
                    for: formula.name, version: version)
                guard let resolved = await tokenTask.value else { return }
                let token = resolved.token
                // No token and not on disk: stay deliberately lazy/on-select so a
                // screenful of outdated formulae can't burn the 60/hr
                // unauthenticated budget. Claiming nothing leaves the on-select
                // path free to do its job.
                guard cached != nil || (token != nil
                    && BrewFormulaReleaseService.prefetchesUncachedNotes(for: formula.name))
                else { return }
                // A fetch up front is prefetching: not on a path in Low Data Mode
                // or an expensive one (#898). Claiming nothing leaves selecting the
                // formula — which the user asked for — to load it.
                guard cached != nil || NetworkMonitor.shared.path.allowsDiscretionaryTraffic
                else { return }
                // Claiming is what serializes us against a concurrent
                // `ensureFormulaReleaseLoading` (the user selecting this same
                // formula): exactly one of the two wins the slot and fetches, and
                // the loser simply drops out. Whichever order they arrive in, the
                // `brew info` + GitHub work happens once.
                guard self.formulaReleases.claim(name: formula.name, version: version) else { return }
                if let cached {
                    self.formulaReleases.finish(name: formula.name, version: version, release: cached)
                    return
                }
                // A token means we have budget, so fetch up front. We can't delegate
                // to `ensureFormulaReleaseLoading` — its own guard would reject the
                // slot we just claimed — so do the load it would do.
                let release = await GitHubCredentials.$pinnedGeneration.withValue(resolved.generation) {
                    await self.formulaReleaseService.release(
                        for: formula.name, version: version, token: token)
                }
                self.formulaReleases.finish(name: formula.name, version: version, release: release)
            }
        }
    }

    /// When to re-decide whether to offer a Homebrew update. A check reads the
    /// user's login shell and `brew config` (about a second together) and, only
    /// if an update may be offered, the latest release (cached for hours) — so
    /// it runs when the workbench opens, not on every popover open.
    private func homebrewSelfUpdateDecision(_ trigger: RefreshTrigger) -> RefreshDecision<HomebrewSelfUpdateRefresh> {
        switch trigger {
        case .workbenchOpen:
            guard brewInstalled else { return .skip(because: "no Homebrew") }
            guard !homebrewUpdating else { return .skip(because: "brew update is running; it re-checks when it ends") }
            return .run(.full, because: "the workbench shows the offer")
        case .popoverOpen:
            return .skip(because: "the popover does not show the offer")
        case .workbenchFocus:
            return .skip(because: "decided when the workbench opens")
        case .backgroundTick:
            return .skip(because: "re-checked only after a brew update that ran")
        case .afterAction(Self.brewFormulaUpgradeAction):
            return .run(.installedVersion, because: "brew can auto-update before a formula upgrade")
        case .afterAction:
            return .run(.full, because: "brew update moves Homebrew itself")
        case .manual:
            guard brewInstalled else { return .skip(because: "no Homebrew") }
            guard !homebrewUpdating else { return .skip(because: "brew update is running; it re-checks when it ends") }
            return .run(.full, because: "the refresh button")
        case .diskChanged, .backstopTick:
            return .skip(because: "decided on the workbench's open and after brew update")
        }
    }

    private func refreshInstalledHomebrewVersion() async {
        homebrewCheckGeneration += 1
        let generation = homebrewCheckGeneration
        guard let offered = homebrewSelfUpdate,
              let installed = await brewFormulaService.installedHomebrewVersion(),
              generation == homebrewCheckGeneration,
              installed != offered.installed
        else { return }
        homebrewSelfUpdate = HomebrewSelfUpdatePolicy.update(installed: installed, latestTag: offered.latest)
        homebrewUpdateError = nil
    }

    private func checkHomebrewSelfUpdate() async {
        homebrewCheckGeneration += 1
        let generation = homebrewCheckGeneration
        // `run` asks for the token only once the config says an update may be
        // offered, so the pin is the generation read before it starts, and a token
        // resolved under a later one (a change in Settings meanwhile) is not sent
        // under it (`GitHubTokenForRecheck`).
        let credentialGeneration = GitHubCredentials.shared.generation
        let outcome = await GitHubCredentials.$pinnedGeneration.withValue(credentialGeneration) {
            await HomebrewSelfUpdateCheck.run {
                let resolved = await self.githubTokenForRecheck()
                return resolved.generation == credentialGeneration ? resolved.token : nil
            }
        }
        // A check started before a `brew update` read the old `brew config`; if it
        // lands after the update's own re-check it would put the stale offer back.
        guard generation == homebrewCheckGeneration else { return }
        // An error describes the attempt at THIS offer. Once the offer changes (or
        // goes away) it no longer applies, and would otherwise sit on the next
        // release's row in place of its version line.
        if outcome.update != homebrewSelfUpdate { homebrewUpdateError = nil }
        homebrewSelfUpdate = outcome.update
        homebrewUpdateEnvironment = outcome.environment
    }

    /// The Homebrew half of a background tick: `brew update` when the user's
    /// Homebrew settings say it is due (`HomebrewBackgroundUpdate`), then the
    /// package list re-read, as a popover open reads it. Silent: no progress line,
    /// no error under the row — those belong to the button the user pressed.
    private func backgroundRefreshHomebrew(interval: TimeInterval?) async {
        guard brewInstalled else { return }
        // A `brew update` can take a minute; the round's banner waits for the
        // read after it (`isRoundInFlight`).
        brewReadsInFlight += 1
        defer { brewReadsInFlight -= 1 }
        let updater = homebrewBackgroundUpdate ?? makeHomebrewBackgroundUpdate()
        homebrewBackgroundUpdate = updater
        let task = Task { await updater.runIfDue(interval: interval) }
        backgroundHomebrewUpdateTask = task
        let outcome = await task.value
        if backgroundHomebrewUpdateTask == task { backgroundHomebrewUpdateTask = nil }
        switch outcome {
        case .updated: Log.app.info("brew background update: ran")
        case .failed(let message): Log.app.notice("brew background update failed: \(message, privacy: .public)")
        default: Log.app.debug("brew background update: \(String(describing: outcome), privacy: .public)")
        }
        // `brew update` updates Homebrew itself too, so an offer on the workbench
        // may now be for the version already installed.
        if outcome == .updated, homebrewSelfUpdate != nil {
            await homebrewSelfUpdateLane.handle(.afterAction("background brew update"))
        }
        await brewLane.handle(.backgroundTick(interval: interval))
    }

    /// None of our own brew runs is under way. brew takes one global lock, and an
    /// app row's cask install (`brew install --cask`) runs brew too.
    private var brewIsIdle: Bool {
        !brewUpgrading && !homebrewUpdating && upgradingFormulae.isEmpty
            && installing.isEmpty && !isInstallingAll
    }

    private func makeHomebrewBackgroundUpdate() -> HomebrewBackgroundUpdate {
        let service = brewFormulaService
        let key = HomebrewBackgroundUpdate.lastRunKey
        return HomebrewBackgroundUpdate(.init(
            environment: { await LoginShellEnvironment.resolveHomebrewVariables() },
            config: { await HomebrewConfig.read(environment: $0) },
            idle: { [weak self] in await MainActor.run { self?.brewIsIdle ?? false } },
            update: { try await service.updateHomebrew(environment: $0) { _ in } },
            // UserDefaults rather than `Preferences`: the seams are read off the
            // main actor, and this is not a setting anyone sees.
            lastRun: { UserDefaults.standard.object(forKey: key) as? Date },
            setLastRun: { UserDefaults.standard.set($0, forKey: key) }))
    }

    /// Wait out a background `brew update` already running before one of our own
    /// brew runs starts: it would fail on brew's lock. One not yet started sees
    /// the caller's flag and stands down (`brewIsIdle`). A cancel ends the wait
    /// at once — a formula row's Cancel during it — and leaves the update, which
    /// is not the row's, to run.
    private func afterBackgroundHomebrewUpdate() async {
        guard let task = backgroundHomebrewUpdateTask else { return }
        let wait = BackgroundUpdateWait()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                wait.park(continuation)
                Task { _ = await task.value; wait.end() }
            }
        } onCancel: {
            wait.end()
        }
    }

    /// Run `brew update` for the offered release, then re-check and re-read the
    /// Brew tree (an update refreshes the package lists, so new upgrades can appear).
    func updateHomebrew() async {
        guard homebrewSelfUpdate != nil, !homebrewUpdating else { return }
        homebrewUpdating = true
        homebrewUpdateError = nil
        let jobID = Self.homebrewUpdateJobID
        // Run once: inside the Cancel when it is taken back while it waits
        // (`CLIRunQueue`), otherwise when it is done.
        let end = { [self] in homebrewUpdating = false; homebrewUpdateNote = nil; brewCancels[jobID] = nil }
        // Behind another click's run it waits "Queued", and can be taken back
        // until its turn. `brew update` itself has no Cancel.
        if cliTools.runQueue.running != nil {
            homebrewUpdateNote = String(localized: "Queued")
            brewCancels[jobID] = .available
        }
        let ran = await cliTools.runQueue.perform(.homebrewUpdate, whenCancelled: end) {
            self.brewCancels[jobID] = nil
            // Read again at its turn: a background `brew update` or a check
            // while it waited may have taken the offer away.
            guard let offered = self.homebrewSelfUpdate else { return }
            self.homebrewUpdateNote = String(localized: "Starting…")
            await self.afterBackgroundHomebrewUpdate()
            do {
                try await self.brewFormulaService.updateHomebrew(
                    environment: self.homebrewUpdateEnvironment
                ) { [weak self] line in
                    Task { @MainActor in self?.homebrewUpdateNote = line }
                }
            } catch {
                self.homebrewUpdateError = error.localizedDescription
                return
            }
            await self.homebrewSelfUpdateLane.handle(.afterAction("brew update"))
            // A successful `brew update` that still leaves the same release on offer
            // (e.g. a mirror remote that lags GitHub) would otherwise look like a button
            // that does nothing.
            if let still = self.homebrewSelfUpdate, still.latest == offered.latest {
                self.homebrewUpdateError = String(localized: "brew update finished, but Homebrew is still \(still.installed).")
            }
            await self.brewLane.handle(.afterAction("brew update"))
        }
        if ran { end() }
    }

    /// Run `brew upgrade --formula` (the bulk action, mirroring a bare terminal
    /// `brew upgrade` but formula-scoped) and refresh the list when it finishes.
    func upgradeBrewFormulae() async {
        guard !brewUpgrading else { return }
        guard let prefix = brewInventoryPrefix, prefix == BrewFormulaService.selectedPrefix else {
            await brewLane.handle(.afterAction("Homebrew installation changed"))
            return
        }
        brewUpgrading = true
        brewUpgradeError = nil
        let jobID = Self.upgradeAllJobID
        // Live from the click: until its turn (`CLIRunQueue`) it takes Upgrade
        // All out of the queue; after, it cancels brew's downloads.
        brewCancels[jobID] = .available
        // Run once: inside the Cancel when it is taken back while it waits,
        // otherwise when it is done.
        let end = { [self] in
            brewUpgrading = false; brewUpgradeNote = nil; brewUpgradeDone = 0; brewUpgradeTotal = 0
            brewCancels[jobID] = nil
        }
        if cliTools.runQueue.running != nil { brewUpgradeNote = String(localized: "Queued") }
        if await cliTools.runQueue.perform(.upgradeAll, whenCancelled: end, {
            await self.runUpgradeAll(prefix: prefix)
        }) {
            end()
        }
    }

    /// Upgrade All's turn.
    private func runUpgradeAll(prefix: String) async {
        guard brewInventoryPrefix == prefix else { return }
        brewUpgradeNote = String(localized: "Starting…")
        // Snapshot the target set so dependency formulae brew pulls in (which also
        // emit a 🍺 line) don't inflate the count past the user-visible total.
        // Keyed as the rows are: a formula and a cask may share a name.
        let targets = Set(brewOutdatedFormulae.map { BrewInstalledFormula.key(kind: $0.kind, name: $0.name) })
        // Cask tokens are upgraded by name in a second pass — never a bare
        // `brew upgrade --cask`, which would reach GUI casks this surface doesn't own.
        let listedCasks = brewOutdatedFormulae.filter { $0.kind == .cask }.map(\.name)
        // Taken at its turn, not at the click: a formula's own upgrade queued
        // ahead of it may have upgraded some already.
        guard !targets.isEmpty else { return }
        brewUpgradeTotal = targets.count
        brewUpgradeDone = 0
        let jobID = Self.upgradeAllJobID
        let onOutput: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in
                self?.brewUpgradeNote = line
                // One 🍺 Cellar line per poured formula — count only the targeted
                // ones, clamped so it never reads past the total. Casks don't emit
                // a Cellar line, so they're counted separately below.
                if let name = BrewFormulaService.pouredFormula(fromLine: line), targets.contains(name),
                   let self, self.brewUpgradeDone < self.brewUpgradeTotal {
                    self.brewUpgradeDone += 1
                }
            }
        }
        // A job of its own, as a formula row's upgrade (`upgradeBrewFormula`).
        let (failure, cancelStopped) = await InstallJobs.run(jobID, phaseChanged: { [weak self] _ in
            Task { @MainActor in self?.followBrewPhase(jobID) }
        }) { @MainActor [weak self] () -> ((any Error)?, Bool) in
            guard let self else { return (nil, false) }
            await self.afterBackgroundHomebrewUpdate()
            guard self.brewInventoryPrefix == prefix,
                  let (selected, service) = BrewFormulaService.selectedInstallation(), selected == prefix
            else { return (nil, false) }
            // Read at the run, after any wait above: an app cask listed through
            // `BrewAppCask.unclaimed` whose app changed on disk since the last
            // scan is left out (`BrewAppCask.onDiskAtRecord`).
            let changed = self.brewAppCasksChangedOnDisk()
            let caskTokens = listedCasks.filter { !changed.contains($0) }
            // A run answers for every cask it lists, as a row's own Upgrade does
            // for its row: an earlier run's "changed on disk" is not this one's.
            for name in listedCasks {
                self.formulaUpgradeErrors[BrewInstalledFormula.key(kind: .cask, name: name)] = nil
            }
            if caskTokens.count < listedCasks.count {
                Log.app.notice("brew upgrade (all): left out \(listedCasks.count - caskTokens.count) cask(s) whose app changed on disk since the last check")
                self.brewUpgradeTotal -= listedCasks.count - caskTokens.count
                for name in listedCasks where changed.contains(name) {
                    self.formulaUpgradeErrors[BrewInstalledFormula.key(kind: .cask, name: name)] =
                        BrewAppCaskChangedOnDisk().errorDescription
                }
            }
            var failure: (any Error)?
            do {
                let upgradedCasks = try await service.upgradeAll(
                    casks: caskTokens, password: BrewSudoPasswordPanel.prompt, onOutput: onOutput)
                self.brewUpgradeTotal -= caskTokens.count - upgradedCasks
                self.brewUpgradeDone = min(self.brewUpgradeDone + upgradedCasks, self.brewUpgradeTotal)
            } catch {
                failure = error
            }
            return (failure, InstallJobs.cancelStoppedSomething(jobID))
        }
        // The dry run can auto-update Homebrew even if installation fails or is cancelled.
        await homebrewSelfUpdateLane.handle(.afterAction(Self.brewFormulaUpgradeAction))
        // Stopped before the package upgrade started: no package re-read.
        if cancelStopped {
            Log.app.notice("brew upgrade (all): cancelled before the upgrade started")
            return
        }
        if let failure {
            brewUpgradeError = failure.localizedDescription
        }
        // Re-read even when brew failed: a failed run still upgrades what it can.
        // brew carries on past a formula that fails, and a post-install failure
        // fails the run after the new keg is poured — skipping this left every
        // upgraded formula counted as outdated (2026-10-11).
        await brewLane.handle(.afterAction("brew upgrade"))
        await cliTools.lane.handle(.afterAction("brew upgrade"))
    }

    /// Upgrade a single formula (`brew upgrade --formula <name>`), or an
    /// app-less cask (`brew upgrade --cask <token>`) — the per-row action in the
    /// workbench Brew list — then re-read the outdated set. `name` is the row's
    /// `BrewInstalledFormula.key`, which every run, note and error is keyed by.
    func upgradeBrewFormula(named name: String) async {
        guard !upgradingFormulae.contains(name),
              brewFormulae.contains(where: { $0.key == name && $0.canUpgrade }) else { return }
        guard let prefix = brewInventoryPrefix, prefix == BrewFormulaService.selectedPrefix else {
            await brewLane.handle(.afterAction("Homebrew installation changed"))
            return
        }
        upgradingFormulae.insert(name)
        formulaUpgradeErrors[name] = nil
        let jobID = Self.formulaJobID(name)
        // Live from the click: until its turn (`CLIRunQueue`) it takes the
        // upgrade out of the queue; after, it cancels brew's downloads.
        brewCancels[jobID] = .available
        // Run once: inside the Cancel when it is taken back while it waits,
        // otherwise when it is done.
        let end = { [self] in
            upgradingFormulae.remove(name)
            formulaUpgradeNotes[name] = nil
            brewCancels[jobID] = nil
        }
        // Its line until its run writes one: "Queued", then "Starting…" from
        // its turn on (`BrewRowSnapshot.Formula.line`).
        formulaUpgradeNotes[name] = nil
        let ran = await cliTools.runQueue.perform(.upgradeFormula(name), whenCancelled: end) {
            // Read again at its turn: an Upgrade All queued ahead of it may have
            // upgraded it already.
            guard self.brewInventoryPrefix == prefix,
                  self.brewFormulae.contains(where: { $0.key == name && $0.canUpgrade }) else { return }
            self.formulaUpgradeNotes[name] = String(localized: "Starting…")
            await self.runFormulaUpgrade(name, prefix: prefix)
        }
        if ran { end() }
    }

    /// One formula's upgrade, at its turn.
    private func runFormulaUpgrade(_ name: String, prefix: String) async {
        let jobID = Self.formulaJobID(name)
        // A job of its own (`InstallJobs.run`), so the row's Cancel reaches the
        // wait for a background `brew update` and brew's downloads ahead of the
        // upgrade, and the upgrade's `InstallCommit` greys it.
        let (failure, cancelStopped, wasFormula) = await InstallJobs.run(jobID, phaseChanged: { [weak self] _ in
            Task { @MainActor in self?.followBrewPhase(jobID) }
        }) { @MainActor [weak self] () -> ((any Error)?, Bool, Bool) in
            guard let self else { return (nil, false, false) }
            await self.afterBackgroundHomebrewUpdate()
            guard self.brewInventoryPrefix == prefix,
                  let (selected, service) = BrewFormulaService.selectedInstallation(), selected == prefix,
                  let row = self.brewFormulae.first(where: { $0.key == name && $0.canUpgrade })
            else { return (nil, false, false) }
            var failure: (any Error)?
            // Map brew's noisy raw output to a clean phase word; ignore lines we
            // don't recognize so the label stays stable instead of flickering
            // through dependency chatter ("✔ Bottle graphite2 …").
            let onOutput: @Sendable (String) -> Void = { [weak self] line in
                guard let phase = Self.brewUpgradePhase(from: line) else { return }
                Task { @MainActor in self?.formulaUpgradeNotes[name] = phase }
            }
            do {
                if row.kind == .cask {
                    if self.brewAppCasksChangedOnDisk().contains(row.name) {
                        Log.app.notice("brew upgrade \(row.name, privacy: .public): skipped — its app changed on disk since the last check")
                        return (BrewAppCaskChangedOnDisk(), false, false)
                    }
                    try await service.upgrade(
                        cask: row.name, password: BrewSudoPasswordPanel.prompt, onOutput: onOutput)
                } else {
                    try await service.upgrade(formula: name, onOutput: onOutput)
                }
            } catch {
                failure = error
            }
            // Asked while the job is still registered: it is forgotten when it ends.
            return (failure, InstallJobs.cancelStoppedSomething(jobID), row.kind == .formula)
        }
        if wasFormula {
            await homebrewSelfUpdateLane.handle(.afterAction(Self.brewFormulaUpgradeAction))
        }
        // Stopped before the upgrade started: nothing installed changed, so no
        // error and no re-read. (brew's auto-update before the dry run may have
        // moved the package lists; the next background read picks that up.)
        if cancelStopped {
            Log.app.notice("brew upgrade \(name, privacy: .public): cancelled before the upgrade started")
            return
        }
        if let failure {
            formulaUpgradeErrors[name] = failure.localizedDescription
            // A formula can already be linked when its post-install step fails.
            if !wasFormula { return }
        }
        await brewLane.handle(.afterAction("brew upgrade \(name)"))
        if wasFormula { await cliTools.lane.handle(.afterAction("brew upgrade \(name)")) }
    }

    /// The registry's ids for our brew runs (`BrewRowRuns`).
    nonisolated static func formulaJobID(_ name: String) -> String { BrewRowRuns.formulaJobID(name) }
    nonisolated static let upgradeAllJobID = BrewRowRuns.upgradeAllJobID
    nonisolated static let homebrewUpdateJobID = BrewRowRuns.homebrewUpdateJobID

    /// A brew run's Cancel — a formula row's, Upgrade All's, or `brew update`'s
    /// while it waits. One still waiting its turn leaves the queue
    /// (`CLIRunQueue`); one running goes through the registry
    /// (`InstallJobs.cancel`), which refuses once the upgrade itself started —
    /// no error then (§5.8), the row says it is already finishing. Cancelled is
    /// not failed: no red line, no re-read.
    func cancelBrewUpgrade(_ jobID: String) {
        guard brewCancels[jobID] == .available else { return }
        // Still waiting its turn: out of the queue, its row cleared by the
        // run's `whenCancelled`.
        if let run = Self.queuedRun(ofJob: jobID), cliTools.runQueue.cancel(run) {
            Log.app.notice("\(jobID, privacy: .public): cancelled while it waited its turn")
            return
        }
        brewCancels[jobID] = InstallCancelState.after(InstallJobs.cancel(jobID))
    }

    /// The brew runs the popover's Homebrew row stands for (`BrewRowRuns`).
    var brewRowJobIDs: [String] {
        BrewRowRuns.jobIDs(upgradingAll: brewUpgrading, formulae: upgradingFormulae)
    }

    /// The popover Homebrew row's Cancel: each run it stands for that can
    /// still be cancelled is (`cancelBrewUpgrade`).
    func cancelBrewRow() {
        let cancellable = BrewRowRuns.cancellable(brewRowJobIDs, in: brewCancels)
        Log.app.notice("Homebrew row: cancel, \(cancellable.count, privacy: .public) of \(self.brewRowJobIDs.count, privacy: .public) runs still cancellable")
        for jobID in cancellable { cancelBrewUpgrade(jobID) }
    }

    /// The queue's name for the brew run a Cancel's job id belongs to.
    nonisolated static func queuedRun(ofJob jobID: String) -> CLIRun? {
        if jobID == upgradeAllJobID { return .upgradeAll }
        if jobID == homebrewUpdateJobID { return .homebrewUpdate }
        let prefix = formulaJobID("")
        guard jobID.hasPrefix(prefix) else { return nil }
        return .upgradeFormula(String(jobID.dropFirst(prefix.count)))
    }

    /// Where the brew run `run` is (`CLIRunPhase`): idle unless `claimed`,
    /// queued while it waits its turn (`CLIRunQueue`), running from its turn
    /// on. The one place the Homebrew rows ask the queue.
    private func brewRunPhase(claimed: Bool, _ run: CLIRun) -> CLIRunPhase {
        guard claimed else { return .idle }
        return cliTools.runQueue.isWaiting(run) ? .queued : .running
    }

    /// One brew run's facts, as `BrewRowSnapshot` holds them. Its Cancel only
    /// while it is claimed: an idle one reads nothing of `brewCancelRows`.
    private func brewRun(_ jobID: String, _ phase: CLIRunPhase) -> BrewRowSnapshot.Run {
        let claimed = phase != .idle
        return .live(id: jobID, phase: phase,
                     cancel: claimed ? brewCancelRows.cancels[jobID] : nil,
                     cancelPending: claimed && brewCancelRows.cancelPending.contains(jobID))
    }

    private var upgradeAllPhase: CLIRunPhase { brewRunPhase(claimed: brewUpgrading, .upgradeAll) }

    /// One formula's facts. Idle, it reads neither `brewCancelRows` nor
    /// `formulaUpgradeNotes`, which change with every line of any upgrade.
    private func brewFormula(_ name: String, hasUpdate: Bool) -> BrewRowSnapshot.Formula {
        let phase = brewRunPhase(claimed: upgradingFormulae.contains(name), .upgradeFormula(name))
        return .live(name: name, hasUpdate: hasUpdate, run: brewRun(Self.formulaJobID(name), phase),
                     note: phase != .idle ? formulaUpgradeNotes[name] : nil,
                     error: formulaUpgradeErrors[name])
    }

    /// What `formula`'s sidebar row and detail header draw
    /// (`BrewRowSnapshot.Formula.row`): its own facts, and Upgrade All's phase.
    func brewFormulaRow(_ formula: BrewInstalledFormula) -> BrewFormulaRow {
        brewFormula(formula.key, hasUpdate: formula.canUpgrade).row(upgradeAll: upgradeAllPhase)
    }

    struct BrewBatchCounts {
        let listed: Int
        let eligible: Int
        fileprivate let eligibleKeys: Set<String>
        private let unlistedKeys: Set<String>
        private let targets: [BrewOutdatedFormula]

        var unlisted: Int { unlistedKeys.count }

        var unlistedTargets: [BrewOutdatedFormula] {
            var remaining = unlistedKeys
            return targets.filter { target in
                let key = BrewInstalledFormula.key(kind: target.kind, name: target.name)
                return remaining.remove(key) != nil
            }
        }

        fileprivate init(packages: [BrewInstalledFormula], targets: [BrewOutdatedFormula]) {
            let listedUpdates = packages.filter(\.hasListedUpdate)
            self.targets = targets
            eligibleKeys = Set(targets.map { BrewInstalledFormula.key(kind: $0.kind, name: $0.name) })
            listed = listedUpdates.count
            eligible = targets.count
            unlistedKeys = eligibleKeys.subtracting(listedUpdates.map(\.key))
        }
    }

    /// Counts used by the Workbench summary without observing run progress.
    var brewBatchCounts: BrewBatchCounts {
        BrewBatchCounts(packages: brewFormulae, targets: brewOutdatedFormulae)
    }

    /// What the popover's Homebrew row and the workbench's Upgrade All draw
    /// from (`BrewRowSnapshot`).
    var brewRowSnapshot: BrewRowSnapshot {
        let packages = brewFormulae
        let counts = BrewBatchCounts(packages: packages, targets: brewOutdatedFormulae)
        let deprecatedPackages = packages.filter { $0.lifecycle != nil }
        let deprecatedCaskTokens = Set(deprecatedPackages.lazy.filter { $0.kind == .cask }
            .map { ($0.name as NSString).lastPathComponent })
        let deprecatedUnchecked = Set(brewUnchecked.compactMap { brewCaskLifecycle(for: $0)?.token })
        let deprecated = deprecatedPackages.count
            + deprecatedUnchecked.subtracting(deprecatedCaskTokens).count
            + brewStandaloneCaskLifecycles(for: packages).count
        return .live(
            upgradeAll: brewRun(Self.upgradeAllJobID, upgradeAllPhase),
            upgradeAllDone: brewUpgradeDone, upgradeAllTotal: brewUpgradeTotal, upgradeAllError: brewUpgradeError,
            // The popover row's: those with an upgrade of their own claimed.
            formulae: upgradingFormulae.sorted().map { name in
                brewFormula(name, hasUpdate: counts.eligibleKeys.contains(name))
            },
            installed: brewInstalled, checked: brewChecked,
            outdated: counts.eligible, listedOutdated: counts.listed,
            unlistedOutdated: counts.unlisted,
            hasMissingPathUpdate: packages.contains { $0.hasUpdate && $0.missingAppPath != nil },
            unchecked: brewUnchecked.count, deprecated: deprecated,
            readError: brewReadError)
    }

    /// `brew update`'s Cancel beside its row's progress, while it waits its
    /// turn; it has none once it runs.
    var homebrewUpdateCancel: BrewRowSnapshot.GroupCancel? {
        brewRun(Self.homebrewUpdateJobID, brewRunPhase(claimed: homebrewUpdating, .homebrewUpdate)).ownCancel
    }

    /// The Cancel moves with the job: greyed once the upgrade started.
    private func followBrewPhase(_ jobID: String) {
        guard let state = brewCancels[jobID] else { return }
        brewCancels[jobID] = state.following(InstallJobs.phase(of: jobID))
    }

    private func smoothBrewCancelRows() {
        let rows = brewCancelSmoothing.update(stages: [:], cancels: brewCancels, now: .now)
        if rows != brewCancelRows { brewCancelRows = rows }
        brewCancelWake?.cancel()
        brewCancelWake = rows.nextWake.map { due in
            Task { @MainActor [weak self] in
                // cancel-ok: one-shot; a superseded wake is cancelled on purpose.
                try? await Task.sleep(until: due, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.smoothBrewCancelRows()
            }
        }
    }

    /// Classify a raw `brew upgrade` output line into a friendly phase, or nil when
    /// it's chatter we'd rather not surface. brew prints download percentages with
    /// carriage returns (not newlines), so a numeric progress bar isn't reliably
    /// available — the phase is the stable signal.
    nonisolated static func brewUpgradePhase(from line: String) -> String? {
        let l = line.lowercased()
        if l.contains("pouring") || l.contains("installing") { return String(localized: "Installing…") }
        if l.contains("downloading") || l.contains("fetching") || l.contains("bottle") { return String(localized: "Downloading…") }
        if l.contains("cleaning") || l.contains("cleanup") { return String(localized: "Cleaning up…") }
        return nil
    }

    /// The releases `update` would bring (`HomebrewReleaseNotes.relevant`). The
    /// fetched list is reused until it lacks the release on offer — a newer
    /// Homebrew found by a later check re-fetches it — or `force` (Try Again).
    func homebrewReleaseNotes(for update: HomebrewSelfUpdate, force: Bool) async throws -> Changelog? {
        if !force, let cached = homebrewReleaseNotesCache,
           cached.entries.contains(where: { $0.version == update.latest }) {
            return HomebrewReleaseNotes.relevant(cached, for: update)
        }
        let changelog = try await HomebrewReleaseNotes.fetch(force: force)
        homebrewReleaseNotesCache = changelog
        return HomebrewReleaseNotes.relevant(changelog, for: update)
    }

    /// Fetch a formula's release notes once, on first selection. Idempotent for a
    /// given version: a loaded/loading entry for that same version is left alone, so
    /// reselecting renders the cache instantly. A DIFFERENT version re-fetches — the
    /// caller must pass the version it is about to render, or the pane shows notes
    /// for a version it is no longer displaying.
    func ensureFormulaReleaseLoading(for package: BrewInstalledFormula, version: String) {
        guard formulaReleases.claim(name: package.key, version: version) else { return }
        Task {
            // Through the cache, like the prewarm pass: selecting formula after
            // formula used to resolve a token — a subprocess — every single time.
            let resolved = await githubTokenForRecheck()
            let release = await GitHubCredentials.$pinnedGeneration.withValue(resolved.generation) {
                await formulaReleaseService.release(for: package.name, version: version, token: resolved.token,
                                                    kind: package.kind)
            }
            formulaReleases.finish(name: package.key, version: version, release: release)
        }
    }

    /// Merge a fresh disk scan onto the current rows. The assembly itself is in
    /// `ScanRowAssembly` so it can be tested; this is the wiring that hands it
    /// the rows currently on screen.
    private func mergeScanned(
        _ found: [InstalledApp],
        proofs: ResolvedChannelStore.Snapshot = ResolvedChannelStore.Snapshot()
    ) -> [UpdateResult] {
        ScanRowAssembly.merged(found, prior: results, proofs: proofs)
    }

    /// Update one app's install stage, coalescing download progress to whole
    /// percent. A `URLSession` download fires `didWriteData` dozens of times per
    /// second; each write would otherwise mutate `installing` and re-render every
    /// row (the dictionary invalidates as a whole). Skipping same-percent ticks
    /// cuts that churn by ~50× and removes the visible jitter when several apps
    /// download at once.
    private func setStage(_ id: String, _ stage: InstallStage) {
        // Both rules — never resurrect a finished install, and skip a tick that
        // does not move the whole percent — are `InstallProgressCoalescing` in
        // Core, where they are executed.
        guard let folded = InstallProgressCoalescing.fold(
            current: installing[id], incoming: stage) else { return }
        installing[id] = folded
    }

    /// Flash an "Updated ✓" confirmation on a just-completed row, then let it go.
    /// The row keeps showing in `visible` while its id is here; after a short beat we
    /// drop it, at which point the (now up-to-date) app filters out of the list
    /// normally. Idempotent re-entry restarts the window.
    ///
    /// Restarting it is what the cancellation below buys. Without it a second call
    /// left the FIRST call's timer running, so the window ended at the earlier
    /// deadline — a row updated twice inside two seconds (an App Store hand-off
    /// landing on top of our own install) could flash its confirmation for a few
    /// milliseconds and vanish, and the row-order freeze lifted early with it.
    private func markJustUpdated(_ id: String) {
        justUpdated.insert(id)
        justUpdatedTimers[id]?.cancel()
        justUpdatedTimers[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            // A replacement window is already running; it owns the clearing.
            guard !Task.isCancelled, let self else { return }
            self.justUpdatedTimers[id] = nil
            self.justUpdated.remove(id)
            // Usually the last thing to clear after an install, so this is where the
            // frozen order normally lifts.
            self.releaseRowOrder()
        }
    }

    /// The app is updated, but a login-item agent of it (Secretive's SSH agent)
    /// is gone or still the old code — what `duo install` warns about. A banner
    /// as well as the row: the row of an app that is now current drops out of
    /// the menu two seconds later. Posted in a batch too, unlike the success
    /// banners `notify` gates: this is a problem the batch summary would hide.
    ///
    /// The row note is unregistered, like `backupCurrent`'s: it describes the
    /// install that just finished, so it stays until the next action on the
    /// row. It goes under a note already there rather than over it — that one
    /// is `backupCurrent`'s, about the same install.
    private func reportAgentsNotRestarted(_ agentBundleIDs: [String], of updated: UpdateResult) {
        let agents = ListFormatter.localizedString(
            byJoining: agentBundleIDs.map(LoginItemAgentRestart.displayName(forAgentBundleID:)))
        let app = updated.app.name
        Log.install.error("install done, but login-item agents not back on the new bundle: \(app, privacy: .public) — \(agentBundleIDs.joined(separator: ", "), privacy: .public)")
        let note = String(localized: "\(agents) didn’t come back after the update. Open \(app), or log out and back in, to start it.")
        installNotes[updated.id] = [installNotes[updated.id], note].compactMap { $0 }.joined(separator: "\n")
        UpdateNotifier.agentsNotRestarted(app: app, body: note, rowID: updated.id)
    }

    /// The in-flight "Updated ✓" window per row id, so re-entry can restart it.
    /// Entries remove themselves when the window ends.
    @ObservationIgnored private var justUpdatedTimers: [String: Task<Void, Never>] = [:]

    /// Replace only the one-click Update action. A major upgrade still needs
    /// its confirmation, and a staged self-update still owns Relaunch.
    func nestedInstallRetryAction(for result: UpdateResult) -> (enabled: Bool, perform: () -> Void)? {
        guard let target = nestedInstallRetries[result.id], target.matches(result) else { return nil }
        return (canRetryNestedInstall(result), {
            Task { await self.retryNestedInstall(result, expected: target) }
        })
    }

    func canRetryNestedInstall(_ result: UpdateResult) -> Bool {
        guard let target = nestedInstallRetries[result.id], target.matches(result),
              !isRefreshing, !isScanning, !isChecking, !isInstallingAll,
              installing[result.id] == nil,
              let current = results.first(where: target.matches)
        else { return false }
        return rowState(for: current) == .updateAvailable(.autoInstall)
    }

    @discardableResult
    func retryNestedInstall(_ result: UpdateResult, expected: NestedInstallRetry? = nil) async -> InstallAttemptOutcome {
        guard canRetryNestedInstall(result), let target = nestedInstallRetries[result.id],
              expected.map({ target.matches($0) }) ?? true,
              let current = results.first(where: target.matches) else { return .notInstalled }
        return await install(current, nestedRetry: target)
    }

    /// Capture the copy when the row is claimed, before the queue, recheck
    /// or download can suspend. A retry keeps the original claim's identity.
    private struct InstallClaim: Sendable {
        let run: InstallRowRuns.Claim
        let target: NestedInstallRetry?
        let isRetry: Bool

        init(_ run: InstallRowRuns.Claim, result: UpdateResult, retry: NestedInstallRetry? = nil) {
            self.run = run
            target = retry ?? NestedInstallRetry(result)
            isRetry = retry != nil
        }
    }

    /// Install an update, routing to the right installer for its source. `notify`
    /// is false for the batch path so "Update All" posts one summary banner
    /// instead of one per app. Returns `.installed` only when a bundle was actually
    /// installed — not when the app turned out already-current, an early-out/error
    /// path was taken (`.notInstalled`), or a `.pkg` was handed to macOS's
    /// Installer (`.handedOffToSystemInstaller`, which is neither) — so the batch
    /// summary count is exact.
    ///
    /// The per-app "updated"/"ready to restart" banners are NOT gated on
    /// `prefs.notifyOnUpdates`: that setting governs unsolicited *background*
    /// discovery alerts, whereas these are direct feedback for an install the user
    /// just clicked. The batch path opts out via `notify: false` instead.
    ///
    /// `deferBookkeeping` (batch only) skips the shared post-install sweep —
    /// restart info (`lsappinfo`), self-update staging, backup index — which is
    /// independent of *which* app just installed. Run per app inside a sequential
    /// "Update All", each finished row would sit at 100% while that sweep (an
    /// `lsappinfo` call that can stall right after we relaunch apps) blocked the
    /// next install from starting. `installAll` runs it once after the whole batch.
    @discardableResult
    func install(_ result: UpdateResult, notify: Bool = true, deferBookkeeping: Bool = false,
                 backUpOnce: Bool = false, nestedRetry: NestedInstallRetry? = nil) async -> InstallAttemptOutcome {
        let id = result.id
        if AutomaticInstall.active && stoppingAutomaticUpdatesForQuit {
            return .deferred(reason: "Automatic updates are paused.")
        }
        // Re-entrancy / cross-path guard (matches `retry`): the popover "Update
        // anyway" button and the major-upgrade badge aren't disabled while an install
        // is in flight, so a double-click — or a manual click racing "Update All" for
        // the same app — could otherwise launch two concurrent installs (two
        // downloads, two in-place swaps, two notifications). Claim the id *before* any
        // await so whoever sets `.queued` first wins and the loser installs nothing.
        // `installAll` pre-claims all its targets, so a manual click on a queued batch
        // row no-ops here and the row keeps its spinner instead of a live button.
        guard installing[id] == nil else {
            return AutomaticInstall.active
                ? .deferred(reason: "Automatic update deferred: another installation is already in progress.")
                : .notInstalled
        }
        // Re-initiating clears a prior attempt's error/note right away, so a re-clicked
        // row shows a clean "Queued" spinner — not last failure's red error text
        // sitting beside it. (Otherwise the error only clears later in `performInstall`,
        // once this row's turn at the gate comes up — long after the re-click if it's
        // queued behind another install, as an App Store row is behind the single-slot
        // store gate.)
        installErrors[id] = nil
        installNotes[id] = nil
        installing[id] = .queued
        // The row's previous run may still be wrapping up after it freed the
        // row: this run queues behind it with a Cancel of its own, not the
        // previous run's left-over one (`InstallRowRuns`).
        // Live from here, through an Xcode row's sign-in check too: a click
        // before the job registers is answered "not found" for a claimed
        // row, which `runInstall` turns into a cancel before it starts.
        let claim = InstallClaim(rowRuns.claim(id), result: result, retry: nestedRetry)
        let automatic = AutomaticInstall.active
        if automatic {
            cancelAutomaticRow = { [weak self] in
                guard let self, rowRuns.isLatest(id, claim.run) else { return }
                cancelInstall(result, stopBeforeRetry: true)
            }
        }
        defer { if automatic { cancelAutomaticRow = nil } }
        installCancels[id] = .available
        guard isXcodeRow(result) else {
            return await runInstall(result, claim: claim, notify: notify, deferBookkeeping: deferBookkeeping,
                                    backUpOnce: backUpOnce)
        }
        // Ask Apple before the rollback copy of a ~4 GB bundle and the download,
        // not after. Expired → the row turns to "Sign In…" and nothing starts.
        // Inconclusive (offline, a proxy) goes ahead: the download is the real test.
        let session = AppleDeveloperSession.shared
        await session.check()
        guard session.signInNeed == nil else {
            installing[id] = nil
            if rowRuns.isLatest(id, claim.run) { installCancels[id] = nil }
            return .notInstalled
        }
        let outcome = await runInstall(result, claim: claim, notify: notify, deferBookkeeping: deferBookkeeping,
                                    backUpOnce: backUpOnce)
        // Expired mid-download: the row already says so and offers Sign In…,
        // so the downloader's copy of that message would only repeat it.
        if session.signInNeed != nil, installErrors[id] == AppleDeveloperSession.expiredMessage {
            installErrors[id] = nil
        }
        return outcome
    }

    /// Gate-wait, then install a row whose `installing[id] == .queued` claim the
    /// caller has ALREADY made — `install` for a single click, `installAll` for a
    /// batch it pre-queued. Splitting the claim from the work lets the batch mark
    /// every target `.queued` up front (so each shows a queued spinner at once and
    /// the re-entrancy guard blocks a manual click) while the gates here still pace
    /// the actual installs.
    private func runInstall(
        _ result: UpdateResult, claim: InstallClaim, notify: Bool, deferBookkeeping: Bool,
        backUpOnce: Bool = false
    ) async -> InstallAttemptOutcome {
        let id = result.id
        // A job of its own (`InstallJobs.run`): the row's Cancel and Cancel All
        // reach it through the registry, which refuses once it is committing —
        // and so does a cancel of the caller, so a stopped batch cannot cut a
        // committing install's wrap-up short. The registry tells the row when
        // to grey its Cancel; the hop can trail the install, which is what the
        // `.tooLate` answer is for.
        // The row's previous run may still be wrapping up after it freed the
        // row: wait for it. The claim (`install`, `installAll`) already made
        // this run's Cancel its own.
        await rowRuns.enter(id, claim.run)
        defer { rowRuns.leave(id, claim.run) }
        // Cancelled between Update All starting it and this task running,
        // before there was a job to cancel (`InstallCancelState.after`), or
        // while it waited for the previous run.
        if installCancels[id] == .cancelling {
            installCancels[id] = nil
            installing[id] = nil
            return .cancelled(result.app, at: .queued)
        }
        if installCancels[id] == nil { installCancels[id] = .available }
        let outcome = await InstallJobs.run(id, phaseChanged: { [weak self] _ in
            Task { @MainActor in self?.followInstallPhase(id) }
        }) { @MainActor [self] in
            await self.runInstallJob(
                result, notify: notify, deferBookkeeping: deferBookkeeping, backUpOnce: backUpOnce,
                claim: claim)
        }
        // A next run waiting for this one owns the row's Cancel by now.
        if rowRuns.isLatest(id, claim.run) { installCancels[id] = nil }
        // The install's own journal entry is settled by now: one that left the
        // app cut off is an interrupted install from here, and a reinstall that
        // repaired one cleared it.
        refreshInterruptedInstalls()
        return outcome
    }

    /// The row's Cancel moves with its job: greyed once a commit starts, live
    /// again if that commit did not land.
    private func followInstallPhase(_ id: String) {
        guard let state = installCancels[id] else { return }
        installCancels[id] = state.following(InstallJobs.phase(of: id))
    }

    /// `runInstall`'s body, run as the row's job.
    private func runInstallJob(
        _ result: UpdateResult, notify: Bool, deferBookkeeping: Bool, backUpOnce: Bool,
        claim: InstallClaim
    ) async -> InstallAttemptOutcome {
        let id = result.id
        // Hold the list still for the duration — this row's rank is about to change
        // under whoever is clicking down the list. Every exit below clears
        // `installing[id]` first, so the release check here sees the settled state.
        pinRowOrder()
        defer { releaseRowOrder() }
        // The row was marked `.queued` by the caller before this suspension
        // point, so the UI already shows the wait and the re-entrancy guard
        // already rejects re-clicks; here we just park until a slot frees (the
        // semaphore is FIFO).
        //
        // The actual concurrency authority — the download permit (held only
        // while fetching bytes) and the apply permit (held while
        // extracting/verifying/swapping) — is taken inside `performInstall`,
        // around the phases that need it, NOT here: holding both for the whole
        // install would couple the two stages again, so a slot would sit idle
        // on the network while its install swaps. This function only holds the
        // per-host / App Store gate below, for the whole install.
        //
        // Per-host sub-cap: several apps that download from the *same* host (GitHub
        // releases, one vendor CDN) would otherwise split that host's bandwidth and
        // are the most likely to trip its rate limiter / WAF. Acquired *before* the
        // download permit so a saturated host parks here without burning a download
        // slot (which would starve apps on other, idle hosts).
        //
        // App Store rows are special-cased to a dedicated single-slot gate instead:
        // they drive the one App Store UI (AX/mas), so two at once would fight over
        // it — and `MacAppStoreSource` gives them `apps.apple.com` as a `downloadURL`
        // host, which would otherwise let two share the per-host cap of 2. Homebrew
        // *does* carry a real `downloadURL` host (the cask's source CDN), so it still
        // takes a host gate as a coarse limiter even though brew fetches the bytes.
        let isAppStore = result.remote?.sourceName == "App Store"
        let gate: AsyncSemaphore? = isAppStore
            ? Self.appStoreInstallGate
            : result.remote?.downloadURL?.host.map { hostInstallGate(for: $0, appID: result.id) }
        // `waitOrCancel`: a row cancelled while queued leaves the queue at once,
        // throwing with no slot taken, rather than when another install frees one.
        var gateHeld = true
        do { try await gate?.waitOrCancel() } catch { gateHeld = false }
        // A queued item cancelled while waiting — e.g. "Update All" was stopped
        // before this row's turn came up — releases its slots and clears its claim
        // without installing. (`installAll`'s cleanup also sweeps any claim that never
        // reached here at all.)
        if Task.isCancelled {
            installing[id] = nil
            if gateHeld { await gate?.signal() }
            return .cancelled(result.app, at: .queued)
        }
        // What the host gate protects is a HOST'S BANDWIDTH, so it belongs to the
        // download phase and nothing after it — see
        // `docs/engine-notes/app-list-model.md` §1 for the earlier design (held for
        // the whole install) this replaced and why splitting the permits only paid
        // off once the gate's scope narrowed to the fetch. `performInstall` hands it
        // back the moment its fetch ends; the handle makes that idempotent so the
        // release below still covers every path that never got that far (an
        // early-out, a throw, a cancel).
        //
        // The App Store gate is NOT handed over: it exists to keep two installs off
        // the single store UI (AX/mas), which spans the whole install, not the fetch.
        let hostGate = GateHandle(gate)
        // Not before the launch recovery is through: it cleans up after an
        // install a killed run left, which can share this one's scratch
        // directory and disk image names. Started here if no refresh has yet.
        recoverInterruptedSwapsOnce()
        await launchRecovery?.value
        // Machine-wide exclusion, taken here rather than around the whole batch:
        // a row parked on the host gate must not hold it. See `ProcessInstallLock`'s
        // own doc comment for why it's reference-counted per process rather than
        // per claim, and `InstallLock`'s for why a claim is refused rather than
        // queued when another process already holds it.
        do {
            try await ProcessInstallLock.shared.claim()
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            installing[id] = nil
            await hostGate.release()
            if AutomaticInstall.active, let failure = error as? InstallLock.Failure,
               case .heldByAnother = failure {
                Log.install.notice("automatic install deferred by the machine install lock: \(result.app.name, privacy: .public)")
                installNotes[id] = reason
                return .deferred(reason: reason)
            }
            Log.install.error("install blocked by the machine install lock: \(result.app.name, privacy: .public)")
            installErrors[id] = reason
            return .notInstalled
        }
        // An earlier install of this app still running — an orphaned brew from a
        // killed run, or `duo` — is not raced (`InstallJournal.standing`).
        if case .stillRunning(let pid) = InstallJournal.standing(of: result.app.path) {
            Log.install.notice("install refused: \(result.app.name, privacy: .public) — an earlier install of it is still running (pid \(pid, privacy: .public))")
            let reason = String(localized: "An earlier update of \(result.app.name) is still running (process \(Int(pid))). Try again once it has finished.")
            installing[id] = nil
            await ProcessInstallLock.shared.release()
            await hostGate.release()
            if AutomaticInstall.active {
                installNotes[id] = reason
                return .deferred(reason: reason)
            }
            installErrors[id] = reason
            return .notInstalled
        }
        // Written under the lock and before anything of the app's is touched,
        // removed however the install ends — so the next launch can clean up
        // after one this process was killed in the middle of (`InstallJournal`).
        let journal = await InstallJournal.begin(
            app: result.app,
            route: InstallCoordinator.route(for: result, requiresInstaller: requiresInstaller(result)),
            target: result.remote?.versionSide)
        // Set by `performInstall` when the coordinator says the install landed:
        // what the journal is told, since the old path cannot say it for a
        // cask renamed in its new version (`Recording.finish(succeeded:)`).
        var applied = false
        var failureDiagnostic: String?
        let outcome = await InstallJournal.recording(journal) {
            await performInstall(
                result, notify: notify, deferBookkeeping: deferBookkeeping,
                releaseAfterDownload: isAppStore ? nil : hostGate, backUpOnce: backUpOnce,
                claim: claim, journal: journal, applied: &applied, failureDiagnostic: &failureDiagnostic)
        }
        // After `performInstall`'s rollback-point settle, which reads it.
        await journal?.finish(succeeded: applied)
        await ProcessInstallLock.shared.release()
        await hostGate.release()
        // An expired Apple session is not kept: `install` takes that line down
        // again, since the row offers Sign In… instead.
        if outcome == .notInstalled, let message = installErrors[id],
           message != AppleDeveloperSession.expiredMessage {
            await recordFailure(result, stage: .install, message: message, diagnostic: failureDiagnostic)
        }
        // If something self-updated externally while this install ran, its rescan was
        // deferred — drain it now that the install is done (no-op in a batch, which
        // drains once at the end of `installAll`, and when nothing was deferred).
        await drainDeferredLocalRescan()
        return outcome
    }

    /// A semaphore permit that can be handed to a callee to release early, while the
    /// owner keeps a release of its own for the paths the callee never reaches.
    /// Releasing twice is a no-op, so both sides can call it unconditionally —
    /// without that, "release at the end of the download" and "release when the
    /// install returns" would double-signal and inflate the pool.
    ///
    /// Main-actor isolated: it's handed between two main-actor functions, so the
    /// `released` flip needs no locking.
    @MainActor
    final class GateHandle {
        private var gate: AsyncSemaphore?
        init(_ gate: AsyncSemaphore?) { self.gate = gate }
        func release() async {
            guard let gate else { return }
            self.gate = nil
            await gate.signal()
        }
    }

    @discardableResult
    private func performInstall(
        _ result: UpdateResult, notify: Bool, deferBookkeeping: Bool,
        releaseAfterDownload: GateHandle? = nil, backUpOnce: Bool = false,
        claim: InstallClaim, journal: InstallJournal.Recording?,
        applied: inout Bool, failureDiagnostic: inout String?
    ) async -> InstallAttemptOutcome {
        let id = result.id
        let nestedRetry = claim.isRetry ? claim.target : nil
        // The span in which this install may replace the bundle (`bundleChanges`).
        // Ended early, right before the post-install disposition, so the
        // install's own auto-restart there is not refused as a restart mid-swap;
        // the `defer` (declared below the App Store one) covers every return
        // before that.
        let bundleClaim = beginBundleChange(id, .install)
        installErrors[id] = nil
        installNotes[id] = nil
        // Retract the "App Store is waiting on you" note on every exit — the prompt
        // it describes is gone once this returns, whichever way it returns. Matched
        // on the text we wrote so a note someone else put there in the meantime
        // (`backupCurrent`'s missing-rollback-point warning) stands.
        defer {
            if let mine = appStoreQuitNotes.removeValue(forKey: id),
               installNotes[id] == mine {
                installNotes[id] = nil
            }
        }
        // Declared after the App Store `defer`, so it runs before it. The order is
        // not what keeps a covered App Store prompt off the row — `ownsNote` is:
        // run this way, `retractBusyNote` restores the prompt and the App Store
        // `defer` then retracts it; run the other way, the App Store `defer` drops
        // its registration first and `retractBusyNote` sees the prompt is no
        // longer owned and clears the row. Same result either way, with no
        // suspension between the two. The order only lets the prompt leave by its
        // own retraction path.
        defer { endBundleChange(id, token: bundleClaim) }
        Log.install.info("install start: \(result.app.name, privacy: .public) \(result.app.shortVersion ?? "?", privacy: .public) → \(result.remote?.displayVersion ?? "?", privacy: .public) via \(result.remote?.sourceName ?? "?", privacy: .public)")

        // Defensive re-check: the app may already be current — e.g. a manual
        // pkg install we couldn't observe, or it was updated by its own updater
        // since the last scan. Re-read it from disk and re-query before we
        // download or replace anything.
        installing[id] = .checking
        // Held across the shadowing below. The offer the click landed on is the
        // only thing that separates a re-check which walks BACKWARDS from one that
        // legitimately finds the app current, and after the next line the older
        // value is gone. See `PreInstallDecision.answerRegressed`.
        let offered = result
        let confirmed = await recheckMany([result], installOffer: result).first
        // Where a cancel stops this install, for its outcome: re-checking until
        // the backup starts, then whatever `perform` last reported.
        let stages = InstallStageTracker(.checking)
        // A re-check cut short by the cancel answers "could not confirm", which
        // would be filed as a failure; it is a cancel, and nothing has started.
        if Task.isCancelled {
            installing[id] = nil
            return .cancelled(offered.app, at: stages.stage)
        }
        // Only `.updateAvailable` installs. The other endings all stop here, but
        // they are NOT the same ending, and this used to report them as if they
        // were: a source that timed out while you clicked Update was logged as
        // "already current on disk", which reads as a fact about the bundle and
        // sends the next person to the wrong place. See `PreInstallGate`.
        let decision = PreInstallGate.decision(offered: offered, confirmed: confirmed)
        // `.unreadable` has nothing to shadow `result` with — the re-check found
        // no readable bundle at this row's own path at all (gone, unparseable, or
        // resolved to a different identity; see `PreInstallDecision.unreadable`)
        // — so it is handled here, before the shadow below, and it never reaches
        // `replaceRow`: there is nothing to write into the row. `decision ==
        // .unreadable` exactly when `confirmed == nil` (see
        // `PreInstallGate.decision(offered:confirmed:)`), so this unwraps
        // `confirmed` for the rest of the function at the same time.
        guard decision != .unreadable, let result = confirmed else {
            Log.install.error(
                "install aborted: \(offered.app.name, privacy: .public) — the pre-install re-check found no readable bundle at \(offered.app.path.path, privacy: .public)")
            // No path here, unlike the log line just above and the CLI's own
            // wording (`Install.reconsider`'s `.unreadable`): the row already
            // says which app this is, and a full filesystem path pushed the
            // only actionable half of this sentence (the "may have been
            // uninstalled" diagnosis) past the popover's one-line clamp —
            // measured for en/fr/es, the path starts around character 32-41,
            // so the user saw the path and not the diagnosis.
            installErrors[id] = String(
                localized: "No readable bundle was found right now — it may have been uninstalled, or its Info.plist could not be parsed.")
            await computeRestartInfo()
            installing[id] = nil
            return .notInstalled
        }
        // Show a changed offer (including any new license confirmation)
        // without authorizing it. Never overwrite a concurrent refresh.
        let canPublish = nestedRetry?.canPublish(
            result, over: results, refreshing: isRefreshing || isScanning || isChecking) ?? true
        if canPublish { publishPreInstallCheck(result, offered: offered, decision: decision) }
        if let nestedRetry, decision == .proceed {
            refreshRunningApps()
            guard canPublish, nestedRetry.stillOnDisk(), nestedRetry.matches(result),
                  isActionableUpdate(result), rowRoute(for: result) == .autoInstall
            else {
                installing[id] = nil
                installNotes[id] = String(localized: "Check the current update before trying again.")
                return .notInstalled
            }
        }
        if decision != .proceed {
            switch decision {
            case .alreadyCurrent:
                Log.install.info(
                    "install skipped: \(result.app.name, privacy: .public) already current on disk")
            case .managedElsewhere:
                Log.install.info(
                    "install skipped: \(result.app.name, privacy: .public) is managed elsewhere — nothing to install here")
            case .cannotConfirm(let message):
                // Not a verdict about the app: we never found out. Retryable, and
                // said so, rather than filed as "nothing to do".
                Log.install.error(
                    "install aborted: \(result.app.name, privacy: .public) — the pre-install re-check could not confirm an update: \(message ?? "no source covers this app", privacy: .public)")
            case .answerRegressed:
                // Both versions in the log line, because the pair IS the finding:
                // either number alone reads as an ordinary check.
                let was = offered.remote?.displayVersion ?? "?"
                let now = result.remote?.displayVersion ?? "?"
                Log.install.error(
                    "install aborted: \(result.app.name, privacy: .public) — the pre-install re-check walked backwards (offered \(was, privacy: .public), re-check answered \(now, privacy: .public)); keeping the offer on the row")
                // Said on the row too, not just in the log. Everything else on this
                // path either leaves an error status behind (`cannotConfirm`) or is
                // genuinely nothing to report; this one would otherwise be a click
                // that produced no visible effect at all. Short on purpose: the
                // popover clamps this note to one line and hands the full string to
                // the tooltip, so the two version numbers have to survive the clamp
                // and everything else has to go.
                let reason = String(localized: "The update source answered \(was), then \(now) — nothing was installed.")
                installErrors[id] = reason
                AutomaticUpdateFailurePolicy.attempt?.record(
                    AutomaticUpdateFailurePolicy.PreflightFailure.answerRegressed(reason))
            case .unreadable:
                break  // unreachable: guarded above, before `result` was bound
            case .proceed:
                break  // unreachable: guarded above
            }
            // Unchanged for every ending: the bundle on disk may still be newer than
            // the running process (a manual install, a self-updater), so the restart
            // state is recomputed either way.
            await computeRestartInfo()
            installing[id] = nil
            return .notInstalled
        }

        if requiresInstaller(result), result.remote?.vendorInstallerApp == nil {
            await refreshHelperStatus(checkPackage: true)
        }
        if AutomaticInstall.active {
            automaticInstallVersions[id] = (
                from: result.app.versionSide.text(withBuild: true),
                to: Self.automaticOfferVersion(result.remote) ?? "", attemptedOffer: result.remote)
            await Self.recordConfirmedAutomaticOffer?(result)
            guard automaticUpdatesAllowed, canAutoInstall(result),
                  UpdatePolicy.installConfirmation(for: result) == nil,
                  AutomaticInstall.supports(InstallCoordinator.route(for: result, requiresInstaller: requiresInstaller(result)),
                                            packageInstallerAvailable: packageHelperAvailable),
                  isActionableUpdate(result)
            else {
                installing[id] = nil
                return .deferred(reason: "Automatic update eligibility changed before installation.")
            }
            if needsAdministratorForAutomaticUpdate(result) {
                installing[id] = nil
                return .deferred(reason: "Updating it needs administrator authorization.")
            }
            do { try await AutomaticInstall.checkAsync(result.app) }
            catch {
                installNotes[id] = error.localizedDescription
                installing[id] = nil
                return .deferred(reason: error.localizedDescription)
            }
        }

        // Install policy: a running self-updating app is handed to its own
        // updater rather than swapped under it — unless the user chose to always
        // overwrite. (Re-checked here, not just in the UI, so any caller honors it.)
        // Re-derive the live running set first: `runningAppPaths` is updated by the
        // running-apps monitor, whose events aren't delivered while this menu-bar
        // app is App-Napped — so a quit that happened during a nap can
        // leave the set stale and make `isRunning` (and thus this defer) lie. This is
        // a consequential decision, so take a fresh `runningApplications` snapshot
        // for it. (`refreshRunningApps` memoizes each path's *resolved form* through
        // `RunningBundlePathCache`, but membership always comes from the live
        // snapshot and a path that has left it is dropped — so what this call is
        // here for is exactly what it still does.)
        refreshRunningApps()
        let wasRunningBeforeInstall = isRunning(result)
        // Which processes, not just whether: the store can quit and relaunch the
        // app mid-install, and only a survivor needs a restart (see
        // `PostInstallDisposition.preInstallProcessStillRunning`).
        let preInstallPIDs = AppRestarter.runningInstances(of: result.app).map(\.processIdentifier)
        let inputMethodRequest = InputMethodHandoff.Request(for: result, observed: preInstallPIDs) { [weak self] in
            guard let self else { return false }
            return nestedRetry == nil && self.prefs.autoRestartAfterUpdate && self.canAutoInstall(result)
        }
        defer {
            if inputMethodRequest?.needsManualRecovery == true, !applied {
                let note = String(localized: "The input method could not be restored. Check it in Keyboard settings.")
                if let error = installErrors[id] {
                    installErrors[id] = error + "\n" + note
                } else {
                    installNotes[id] = note
                }
                UpdateNotifier.agentsNotRestarted(app: result.app.name, body: note, rowID: id)
            }
        }
        if defersToSelfUpdater(result) {
            let migration = result.nativeUpdaterRequirementReason
            let detail = migration ?? "running, policy=deferWhenRunning"
            Log.install.info("install deferred to self-updater: \(result.app.name, privacy: .public) (\(detail, privacy: .public))")
            // Don't pull the app forward when this deferral came from Update All.
            // A single row's Open is something the user just asked for, so the
            // foreground is what they want; a batch can hit this branch for every
            // remaining self-updating app in turn — most easily by switching the
            // policy mid-batch — and activating each one would fight the user for
            // focus repeatedly.
            installing[id] = nil
            if AutomaticInstall.active {
                let reason = migration ?? (UpdatePolicy.releasePageForDeferral(result) != nil
                    ? "Automatic update deferred: the app is running."
                    : "Automatic update deferred: the app is running its own updater.")
                installNotes[id] = reason
                return .deferred(reason: reason)
            }
            openSelfUpdater(result, activating: !deferBookkeeping)
            return .notInstalled
        }

        // Refuse blocked processes before clearing staging or replacing the
        // rollback point. An automatic plan can still quit the app before apply.
        if let refused = InstallCoordinator.processRefusal(
            for: result,
            route: InstallCoordinator.route(for: result, requiresInstaller: requiresInstaller(result)), inputMethodRequest: inputMethodRequest) {
            if let nested = refused as? NestedAppRunningError {
                Log.install.notice("install refused: \(result.app.name, privacy: .public) — \(nested.blockers.map { "\($0.name) pid \($0.pid)" }.joined(separator: ", "), privacy: .public) running from inside it")
            } else {
                Log.install.notice("install refused: \(result.app.name, privacy: .public) — \(refused.localizedDescription, privacy: .public)")
            }
            installing[id] = nil
            if AutomaticInstall.active {
                let reason = refused.localizedDescription
                installNotes[id] = reason
                return .deferred(reason: reason)
            }
            installErrors[id] = refused.errorDescription
            if refused is NestedAppRunningError { nestedInstallRetries[id] = claim.target?.afterRefusal(result) }
            return .notInstalled
        }

        // The app's own updater may already have this release in flight. Ours would
        // be a second copy of the same bytes, and for a Sparkle app it is worse than
        // wasteful: whichever finishes second overwrites the first, so the app can
        // settle on the OLDER build if the other side's transfer lands second. See
        // `SelfUpdaterStaging.staged`'s and `UpdatePolicy.stagedBlocksInstall`'s doc
        // comments for the incident this guards against, and for why the check below
        // asks for ANY staged build (`requireNewerThanInstalled: false`), not just a
        // newer one: a staged build older than ours still gets applied on the next
        // quit, undoing whatever we install in the meantime.
        //
        // Deliberately NOT gated on `vendorInstallPolicy`: this isn't a preference
        // about who should apply updates, it's an unconditional "those bytes are
        // already coming". `.alwaysOverwrite` still means we install rather than
        // hand off — it just doesn't mean racing a transfer already underway.
        //
        // Unconditional in the other direction too: a manual click yields the same
        // way, because the alternative is the user paying twice for one update. The
        // note says so, and the next check installs normally once the transfer has
        // either landed (row goes current) or gone stale (detector stops matching).
        //
        // Except a Sparkle staging that is not the latest: that one is cleared and
        // our install goes ahead (`UpdatePolicy.clearsStagedBuild`). A clearance
        // that cannot confirm every step yields exactly as before.
        var blockingStaged = UpdatePolicy.stagedBlocksInstall(
            result,
            staged: SelfUpdaterStaging.staged(
                for: result.app, requireNewerThanInstalled: false))
        if nestedRetry == nil, !AutomaticInstall.active, let staged = blockingStaged, UpdatePolicy.clearsStagedBuild(result, staged: staged) {
            let outcome = await StagedBuildClearance.clear(for: result.app, staged: staged)
            switch outcome {
            case .cleared:
                Log.install.notice("cleared stale staged self-update: \(result.app.name, privacy: .public) had \(staged.version, privacy: .public) staged, installing \(result.remote?.displayVersion ?? "?", privacy: .public)")
                blockingStaged = nil
            case .notCleared(let reason, touchedInstaller: false):
                Log.install.error("could not clear staged self-update: \(result.app.name, privacy: .public) — \(reason, privacy: .public); yielding")
            case .notCleared(let reason, touchedInstaller: true):
                // Part of the installer is gone, so the yield note below ("will
                // apply it when you quit it") may no longer be true. What is true
                // either way: a quit and reopen leaves no installer armed, and the
                // next Update goes through.
                Log.install.error("partly cleared staged self-update: \(result.app.name, privacy: .public) — \(reason, privacy: .public)")
                let note = String(localized: "Couldn’t fully stop \(result.app.name)’s own updater — quit and reopen it, then update.")
                installNotes[id] = note
                inFlightNotes[id] = note
                if !deferBookkeeping { await computeSelfUpdateStaging() }
                installing[id] = nil
                return .notInstalled
            }
        }
        if let staged = blockingStaged {
            let appliesOnLaunch = staged.appliesOn == .launch
            Log.install.info("install yielded to staged self-update: \(result.app.name, privacy: .public) has \(staged.version, privacy: .public) waiting for a \(appliesOnLaunch ? "launch" : "quit", privacy: .public)")
            let note = appliesOnLaunch
                ? String(localized: "\(result.app.name) has already downloaded \(result.stagedRelaunchLine(staged).to) and will apply it the next time you open it — installing now would be undone.")
                : String(localized: "\(result.app.name) has already downloaded \(result.stagedRelaunchLine(staged).to) and will apply it when you quit it — installing now would be undone.")
            installNotes[id] = note
            inFlightNotes[id] = note
            // This gate just read staging off disk; the row's own copy of it
            // (`pendingSelfUpdate`) may predate it. Nothing else re-reads staging
            // when a vendor stages on its own — measured on TinyWeb 2026-09-22,
            // which staged 27.1.3 two seconds after relaunching into 27.0.3,
            // one second after our last sweep — so without this the row keeps
            // offering the Update it just refused, and every click is a no-op.
            // Re-sweeping turns it into the Relaunch the note is talking about
            // when the staged build is the latest; one older than what is
            // installed stays out of the sweep (Relaunch would be a downgrade).
            // A batch sweeps once after its loop instead.
            if !deferBookkeeping { await computeSelfUpdateStaging() }
            installing[id] = nil
            return AutomaticInstall.active ? .deferred(reason: note) : .notInstalled
        }

        // An installer parked on this app's quit whose staged build was deleted
        // from under it (ChatGPT, 2026-10-06 and 2026-10-11). It can apply
        // nothing, so it is no collision — but our install's quit would wake it,
        // and while it stays parked the app's own Sparkle never stages again.
        // Removed first; one that will not go yields, like a partial clearance.
        // See `SelfUpdaterStaging.sparkleInstallerOrphaned`.
        let orphanedInstaller = SelfUpdaterStaging.sparkleInstallerOrphaned(for: result.app)
        if nestedRetry != nil, orphanedInstaller {
            installNotes[id] = String(localized: "Check the current update before trying again.")
            installing[id] = nil
            return .notInstalled
        }
        if AutomaticInstall.active, orphanedInstaller {
            installNotes[id] = "Automatic update deferred: the app’s own installer is active."
            installing[id] = nil
            return .deferred(reason: "Automatic update deferred: the app’s own installer is active.")
        }
        var clearedOrphanedInstaller = false
        if UpdatePolicy.armedInstallerBlocksInstall(
            result, armed: orphanedInstaller) {
            switch await SparkleStagingClearance.clearOrphanedInstaller(for: result.app) {
            case .cleared:
                clearedOrphanedInstaller = true
            case .notCleared:
                // Still true whatever was removed: quitting the app ends the
                // installer (it fails and exits), and the next Update goes through.
                let note = String(localized: "Couldn’t fully stop \(result.app.name)’s own updater — quit and reopen it, then update.")
                installNotes[id] = note
                inFlightNotes[id] = note
                if !deferBookkeeping { await computeSelfUpdateStaging() }
                installing[id] = nil
                return .notInstalled
            }
        }

        // Skipped once the orphan is cleared: its progress agent can outlive
        // `Autoupdate` by a moment (on the mini it exited on its own just after),
        // and seen alone, with no same-user `Autoupdate` left, it reads as the
        // root-installer case below — yielding on the very install this cleared.
        //
        // Same collision with the version unknown: an installer is parked on this
        // app's quit, and what it staged cannot be read (typically root staging
        // under /var/root). Measured
        // on Tailscale 2026-09-13: its vendor .pkg's preinstall quits the app, the
        // parked installer swaps its own copy in mid-install, and PackageKit writes
        // into that bundle. See `sparkleInstallerArmedWithUnreadableStaging`.
        if !clearedOrphanedInstaller, UpdatePolicy.armedInstallerBlocksInstall(
            result,
            armed: SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging(for: result.app)) {
            Log.install.info("install yielded to armed self-updater: \(result.app.name, privacy: .public) has an installer parked on its quit (staged build unreadable)")
            let note = String(localized: "\(result.app.name) has already downloaded an update and will apply it when you quit it — installing now would collide with it.")
            installNotes[id] = note
            inFlightNotes[id] = note
            // Same staleness as the branch above; the sweep records the armed
            // installer so the row offers its version-less Relaunch.
            if !deferBookkeeping { await computeSelfUpdateStaging() }
            installing[id] = nil
            return AutomaticInstall.active ? .deferred(reason: note) : .notInstalled
        }

        if let inFlight = SelfUpdaterStaging.inFlightDownload(for: result.app) {
            Log.install.info("install yielded to in-flight self-update: \(result.app.name, privacy: .public) (\(inFlight.bytes, privacy: .public) bytes staged in \(inFlight.directory.lastPathComponent, privacy: .public))")
            let note = String(localized: "\(result.app.name) is downloading this update itself — left it to finish rather than fetching the same bytes twice.")
            installNotes[id] = note
            inFlightNotes[id] = note
            installing[id] = nil
            return AutomaticInstall.active ? .deferred(reason: note) : .notInstalled
        }

        // Back up the current bundle first (when enabled) so this update can be
        // rolled back — every route, App Store included: the store only ever
        // offers an app's current version, so without a copy of our own that
        // update is the one that cannot be undone.
        // Which routes are worth a rollback point is `InstallCoordinator`'s call,
        // shared so `duo install` cannot quietly skip the safety net the app
        // provides — it did, until a real install through the CLI showed the
        // backup timestamp hadn't moved.
        let backupRoute = InstallCoordinator.route(
            for: result, requiresInstaller: requiresInstaller(result))
        if backupRoute == .appStore, AppStoreGate.requiresStoreHandoff() {
            installing[id] = nil
            return .notInstalled
        }
        // Another store copy of this product is already at the target: the store
        // has nothing to install, and would write whatever it does install there,
        // not here. Before the backup, because backing up a copy nothing is about
        // to touch is 98 MB per click for AndroMeld. See `AppStoreLeftoverCopy`.
        if backupRoute == .appStore, let sibling = await appStoreSiblingAtTarget(result) {
            Log.install.error("install skipped: \(result.app.name, privacy: .public) at \(result.app.path.path, privacy: .public) — the App Store copy at \(sibling.path.path, privacy: .public) is already \(sibling.shortVersion ?? "?", privacy: .public)")
            installErrors[id] = appStoreLeftoverMessage(result.app, sibling: sibling)
            installing[id] = nil
            return .notInstalled
        }
        // Register cleanup before taking a copy so an automatic deferral also
        // releases its pending-backup claim.
        defer {
            await InstallCoordinator.settleInstallRollbackPoint(
                for: result.app, journal: journal, succeeded: applied)
            // The backup this attempt took waited in the pending slot, and
            // the user's earlier one stayed the way back; it takes that slot
            // only now, and only if the app changed — a cancel or a failure
            // leaves the earlier one, and the copy for a retry to reuse.
            if await InstallCoordinator.settlePendingBackup(for: result.app) == .promoted {
                startOwedBackupTransfer()
                await refreshBackupIndex()
            }
        }
        // `backUpOnce`: the major-upgrade confirmation's "Back Up & Update", for a
        // user who keeps backups off but wants a rollback point for this one update.
        // Without either, install protection can take a temporary copy.
        // Over an earlier install that was cut off both copy nothing: the
        // bundle is the damaged one, and a copy of it would replace the good
        // one the user would restore from (`InstallCoordinator.backUp`).
        if result.remote?.vendorInstallerApp == nil,
           !(backupRoute == .appStore && appStoreRouteWillNotInstall(result)) {
            let takingUserBackup = (prefs.keepBackups || backUpOnce)
                && InstallCoordinator.wantsBackup(backupRoute)
            if takingUserBackup {
                stages.enter(.backingUp)
                installing[id] = .backingUp
                let backup = await backupCurrent(result, route: backupRoute)
                if inputMethodRequest != nil, !InputMethodHandoff.backupPermitsInstall(backup, for: result.app), !Task.isCancelled {
                    installing[id] = nil
                    installNotes[id] = nil
                    installErrors[id] = String(localized: "Update stopped because the input method could not be fully backed up.")
                    return .notInstalled
                }
                if AutomaticInstall.active, !AutomaticInstall.backupPermitsInstall(backup) {
                    installNotes[id] = "Automatic update deferred: a complete backup could not be created."
                    installing[id] = nil
                    return .deferred(reason: "Automatic update deferred: a complete backup could not be created.")
                }
            } else if InstallCoordinator.wantsInstallRollbackPoint(
                backupRoute, takingUserBackup: takingUserBackup, protectionEnabled: prefs.installProtection) {
                stages.enter(.backingUp)
                installing[id] = .temporaryBackup
                await InstallCoordinator.takeInstallRollbackPoint(result.app, route: backupRoute)
            }
        }
        // Cancelled during the copy (which then kept nothing) or just after it
        // (a finished backup is kept): nothing is fetched.
        if Task.isCancelled {
            installing[id] = nil
            return .cancelled(result.app, at: stages.stage)
        }

        do {
            // Everything except the App Store is fetched and applied by
            // `InstallCoordinator`, which owns the permit discipline (see there
            // for why the apply permit is handed back the moment the swap lands,
            // before any restart bookkeeping). It shares this class's permit
            // pool, so the App Store branch below still competes for the same
            // budget — a category exempt from it makes the number meaningless.
            //
            // The flag+defer below covers the ERROR path only: a throw between
            // acquisition and the explicit release still hands the permit back.
            // Paths that never acquire it leave the flag false so the release
            // no-ops.
            // Same flag+defer for the download permit, used by the branches that
            // can't take it with `withDownloadPermit` because their fetch isn't a
            // single expression — today that's App Store, whose store-daemon call
            // is spread across the region-locked/AX/mas routes with early-outs of
            // its own. Every install type consumes a permit for the bytes it
            // causes to be fetched, including the ones another process fetches on
            // our behalf: the permits are a budget for this machine's network, and
            // a category exempt from it makes the number meaningless.
            var downloadPermitHeld = false
            defer { if downloadPermitHeld { Self.installPermits.signalDownload() } }
            let route = InstallCoordinator.route(
                for: result, requiresInstaller: requiresInstaller(result))
            let verifiesTarget = [.vendor, .sparkle, .installer].contains(route)
            let namespace = result.remote?.buildNamespace ?? .bundle
            let advertisedVersion = result.remote?.versionSide ?? VersionSide()
            let advertisedLabel = result.remote?.displayVersion
            // Login-item agents the recipe restarts after the swap that did not
            // come back (`LoginItemAgentRestart`); said once the swap is read back.
            var agentsNotRestarted: [String] = []
            var needsManualRecovery = false
            let verifiedInstall: (applied: Bool?, version: VersionSide?, app: InstalledApp?)?
            let beforeInstall: VersionSide

            switch route {
            case .installer, .homebrew, .vendor, .sparkle, .xcode:
                // A cask's install is `brew install --cask` (`HomebrewInstaller`),
                // which would fail on brew's lock under a background `brew update`
                // that has already started; one not yet started sees this row in
                // `installing` and stands down (`brewIsIdle`).
                if route == .homebrew { await afterBackgroundHomebrewUpdate() }
                // A missing cask token used to reset the spinner and return
                // false here; the coordinator throws instead, which the catch
                // below settles the same way (and now says why).
                if AutomaticInstall.active && !automaticUpdatesAllowed { throw AutomaticInstall.Deferred("Automatic updates are paused.") }
                let installerRelaunch = result.app.bundleID == AdGuardInstallerRelaunch.bundleID
                    ? AdGuardInstallerRelaunch.Capture() : nil
                defer { forgetAdGuardCapture(installerRelaunch, rowID: id) }
                if verifiesTarget {
                    // The bundle can self-update during the preflight or backup.
                    // Read both version fields using the scanner used after install.
                    let app = await Self.readInstallBundle(result.app)
                    beforeInstall = VersionSide(marketing: app?.shortVersion,
                                                build: app?.buildVersion(in: namespace))
                    if AutomaticInstall.active {
                        automaticInstallVersions[id]?.from = beforeInstall.text(withBuild: true)
                    }
                } else {
                    beforeInstall = VersionSide(marketing: result.app.shortVersion,
                        build: InstalledBuild.read(at: result.app.path) ?? result.app.buildVersion)
                }
                let outcome = try await AutomaticUpdateFailurePolicy.capturing {
                    try await Self.installCoordinator.perform(
                        result, route: route,
                        // Every scanned app, not just this one — `SelfUpdaterStash`
                        // asks whether any OTHER installed copy claims the same
                        // updater cache directory. Same expression the staging sweep
                        // uses for the same reason (`computeSelfUpdateStaging`).
                        installedPopulation: results.map(\.app),
                        // Read now, after the re-check: the row's offer may predate
                        // the user turning this off.
                        digestOnlyAllowed: prefs.allowsDigestOnlyInstalls,
                        inputMethodRequest: inputMethodRequest,
                        allowsNativeRelaunch: { [weak self] in
                            guard let self else { return false }
                            return nestedRetry == nil && self.prefs.autoRestartAfterUpdate && self.canAutoInstall(result)
                        },
                        // Xcode asks before it quits a running copy — the row turns
                        // into the same Relaunch control the App Store route raises,
                        // and `confirmQuit`'s `reopenAfterQuit` reopens it after.
                        quitPrompt: QuitPromptChannel(
                            request: { [weak self] appName in
                                Task { @MainActor in self?.requestQuit(id: id, appName: appName) }
                            },
                            answer: { [weak self] in
                                await MainActor.run { self?.quitAnswer(id: id) ?? .pending }
                            },
                            withdraw: { [weak self] in
                                Task { @MainActor in self?.withdrawQuit(id: id) }
                            }),
                        brewPassword: AutomaticInstall.active ? nil : BrewSudoPasswordPanel.prompt,
                        progress: AutomaticUpdateFailurePolicy.recordingProgress(
                            stages.recording { stage in Task { @MainActor in self.setStage(id, stage) } }),
                        releaseAfterDownload: AutomaticUpdateFailurePolicy.afterDownload {
                            await releaseAfterDownload?.release()
                        },
                        beforeInstallerOpen: {
                            await self.retireStagedPackage(for: id)
                            if let installerRelaunch {
                                await self.captureAdGuardInstallerRelaunch(
                                    result, targetBuild: result.remote?.versionSide.build, into: installerRelaunch)
                            }
                        },
                        packageExecutor: route == .installer && canUsePackageHelper(result)
                            ? packageRunner.executor(bundleIdentifier: result.app.bundleID) : nil)
                }
                // The App Store branch below has no `applied` to report and
                // leaves this false, so there the disk still decides (whether a
                // store update can move an app to another path: not checked).
                applied = outcome.applied
                agentsNotRestarted = outcome.agentsNotRestarted
                if let name = outcome.appNotRestored {
                    needsManualRecovery = true
                    if isInstallingAll { batchManualRecovery.insert(id) }
                    let note = inputMethodRequest?.needsManualRecovery == true
                        ? String(localized: "The input method could not be restored. Check it in Keyboard settings.")
                        : String(localized: "The update finished. Reopen \(name) manually.")
                    installNotes[id] = [installNotes[id], note].compactMap { $0 }.joined(separator: "\n")
                    UpdateNotifier.agentsNotRestarted(app: result.app.name, body: note, rowID: id)
                }
                recordEffectiveHost(result, finalHost: outcome.finalHost)
                // Homebrew and Xcode keep the coordinator's accounting.
                if !verifiesTarget {
                    let toBuild = InstalledBuild.recorded(applied: outcome.applied,
                        onDisk: { InstalledBuild.read(at: result.app.path) },
                        declared: namespace == .bundle ? advertisedVersion.build : nil)
                    await recordTraffic(result, outcome: outcome, applied: outcome.applied,
                                        from: beforeInstall, toVersion: advertisedLabel, toBuild: toBuild)
                }
                if let packageURL = outcome.stagedPackageURL {
                    if verifiesTarget {
                        await recordTraffic(result, outcome: outcome, applied: false,
                                            from: beforeInstall, toVersion: advertisedLabel,
                                            toBuild: advertisedVersion.build)
                    }
                    // pkg casks: the actual install happens in macOS's installer
                    // under the user's control, so we don't mark it up to date —
                    // a later rescan will. Remember what we handed over so the row
                    // can offer "Install" — a re-open of this exact file — instead
                    // of "Update", which would download the same hundreds of
                    // megabytes again. If they dismiss the window the package is
                    // still on disk and still the right version. Reported as a
                    // hand-off, not as an install: this used to return `true`, which
                    // "Update All" counted, so a batch of two vendor-pkg apps
                    // announced "2 apps were updated" with both Installer windows
                    // still open and neither bundle replaced. It is not a failure
                    // either — the row carries no error and keeps the staged package.
                    recordStagedPackage(
                        result, packageURL: packageURL, fingerprint: outcome.stagedPackageFingerprint)
                    watchAdGuardInstaller(installerRelaunch, rowID: id, package: packageURL)
                    installing[id] = nil
                    return .handedOffToSystemInstaller
                }
                if verifiesTarget {
                    // Read and persist the actual result before another network check.
                    let installed = await Self.readInstallBundle(result.app)
                    let version = installed.map {
                        VersionSide(marketing: $0.shortVersion, build: $0.buildVersion(in: namespace))
                    }
                    let applied = outcome.applied
                        ? installed.flatMap { UpdateChecker.reachedInstallTarget(installed: $0, remote: result.remote) }
                        : false
                    verifiedInstall = (applied, version, installed)
                    await recordTraffic(result, outcome: outcome, applied: applied,
                                        from: beforeInstall,
                                        toVersion: version == nil ? advertisedLabel : version?.marketing,
                                        toBuild: version == nil ? advertisedVersion.build : version?.build)
                } else {
                    verifiedInstall = nil
                }
            case .appStore:
                verifiedInstall = nil
                beforeInstall = VersionSide()
                // On the mas route a wrapped iPhone/iPad app can only be updated by
                // the App Store app itself: mas has no Mac-store entry for it and
                // errors "No apps found for ADAM ID". `canAutoInstall` already keeps
                // these out of the one-click and Install-All there, but guard here
                // too so any other caller redirects rather than firing a doomed
                // install. The AX route handles them and is not redirected.
                //
                // Region-locked apps are excluded from the redirect on BOTH routes:
                // their product page reads "App Not Available", so sending anyone
                // there is a dead end. They belong to the `isRegionMismatch` branch
                // below, which drives App Store's Updates list instead — the one
                // place an installed region-locked app can still update. (Before this
                // ordering, a wrapped region-locked app on the mas route got the dead
                // deep link; the branch below was unreachable for it.)
                if result.app.isiOSAppOnMac,
                   prefs.appStoreUpdateStrategy == .full,
                   result.remote?.appStore?.isRegionMismatch != true {
                    installing[id] = nil
                    if let url = result.remote?.appStore?.deepLink { NSWorkspace.shared.open(url) }
                    return .notInstalled
                }
                // Reset the spinner on this early-out too (see Homebrew above) so a
                // missing adamID can't wedge every future install for this app.
                guard let adamID = result.remote?.appStore?.trackID else {
                    installing[id] = nil
                    return .notInstalled
                }
                // Arm the reopen before anything can quit the app. On this route
                // the store terminates a running app to replace its bundle, and
                // whether it brings it back depends on how: storedownloadd did not
                // (including through `mas`, which raises no sheet of ours), while
                // appstoreagent did after a Continue in App Store's own sheet.
                // `AppStoreQuitPolicy` carries the evidence and the reason the
                // signal is "was it running", not "did they click".
                if AppStoreQuitPolicy.armsReopen(
                    route: route, wasRunningBeforeInstall: wasRunningBeforeInstall) {
                    reopenAfterQuit[id] = .storeMayCloseIt
                    // Say what is about to happen, because nothing else will.
                    //
                    // The store cannot replace a running bundle, so it raises
                    // "<app> cannot be open during installation" and waits — with no
                    // timeout on our side and none on `mas` either. That prompt is a
                    // small panel inside App Store's own window, which may be showing
                    // some unrelated product page; App Store bounces its Dock icon a
                    // few times and stops; and we are an accessory app with no Dock
                    // icon to bounce. So the whole machine can sit on a prompt nobody
                    // knows exists, holding a download permit and the install gate.
                    //
                    // No timeout is needed to say this, and no Accessibility grant:
                    // the same predicate that arms the reopen — App Store route, app
                    // running — is the one that predicts the prompt, and it is known
                    // here, before anything has started.
                    let note = String(localized: "App Store can't replace \(result.app.name) while it's open. If this looks stuck, switch to App Store and click Continue — it waits until you do. \(result.app.name) reopens when the update lands.")
                    installNotes[id] = note
                    appStoreQuitNotes[id] = note
                    inFlightNotes[id] = note
                }
                // The store's own stages are not tracked: a cancel once the
                // permit below is held is named as during the download, which
                // the store's fetch is.
                stages.enter(.downloading(fraction: 0))
                installing[id] = .downloading(fraction: 0)
                // Both routes download through the App Store daemon, so we never see
                // those bytes — intentionally not recorded (we only count measured).
                // We still take a download permit for them: the bytes are fetched by
                // another process but over the same connection as everything else, so
                // leaving this route outside the budget would let an App Store update
                // run alongside a full complement of our own downloads. The store's
                // fetch and install are one opaque call, so the permit spans both —
                // like Homebrew's fused upgrade, and unlike the archive routes, which
                // hand the slot back the moment the bytes are down.
                // Cancelled while queued: throws holding no permit, so the flag
                // stays false and the guard below takes the exit.
                do {
                    try await Self.installPermits.waitForDownloadOrCancel()
                    downloadPermitHeld = true
                } catch {}
                guard !Task.isCancelled else {
                    // Cancelled while parked on the permit: nothing started. The
                    // defer above hands it back if it was taken.
                    reopenAfterQuit[id] = nil
                    installing[id] = nil
                    return .cancelled(result.app, at: .queued)
                }
                // Pre-flight before we drive the store: the row may have gone current
                // since the install-time re-check ran — the App Store's own background
                // updater can land the update while this row waits its turn at the
                // single-slot store gate. It gates BOTH routes below. On the
                // region-locked one it is not just an optimization: that route matches
                // the app's row in the Updates list by name and presses its button, and
                // a row whose update has already landed has moved to "Updated Recently"
                // with a button that reads **Open** — pressing it launches the app
                // (#328), and there is no version change for `driveToCompletion` to
                // see, so it spends its ~24s idle budget and reports a failure.
                //
                // Fail-safe by construction: the on-disk check gates the skip, so a
                // flaky or silently-empty `mas outdated` (it has been unreliable across
                // macOS releases) can NEVER suppress a genuinely-behind update. `mas`
                // may only VETO the skip by listing the app as outdated (`!= true`);
                // "not outdated" and "couldn't check" (nil) both defer to the on-disk
                // verdict. And because that on-disk gate is evaluated first, `mas
                // outdated` runs only in the already-current case — never slowing a real
                // update, and never firing for a user without mas (nil → skip on disk).
                // Pairs: `displayVersion` against a marketing-only disk read
                // is equal every time for a vendor that freezes its marketing
                // string, so "already current" was decided by two strings that
                // could not differ. The `mas outdated` veto below is what kept
                // this one honest; the pair is what makes it true on its own.
                let onDiskNow = Self.readVersionSide(result.app.path)
                if AppStoreInstallPreflight.bundleAlreadyAt(
                       target: result.remote?.versionSide, onDisk: onDiskNow),
                   await masInstaller.outdatedContains(adamID: adamID) != true {
                    Log.install.notice("App Store: \(result.app.name, privacy: .public) already current (on-disk \(onDiskNow.text(withBuild: true), privacy: .public) ≥ target \(result.remote?.versionSide.text(withBuild: true) ?? "?", privacy: .public), not listed outdated by mas (or it could not check)) — skipping install before download")
                    await refreshRow(result)
                    reopenAfterQuit[id] = nil
                    installing[id] = nil
                    return .notInstalled
                }
                // The Store route runs outside InstallCoordinator. A direct copy
                // can replace a receipt-bearing app at the same version while
                // the row waits for a permit or for the Store query above.
                if let gate = OneClickGateRegistry.withholding(result.app, offering: result.remote, fresh: true) {
                    Log.install.notice("App Store install skipped: \(gate.reason, privacy: .public)")
                    reopenAfterQuit[id] = nil
                    await refreshRow(result)
                    installing[id] = nil
                    return .notInstalled
                }
                if result.remote?.appStore?.isRegionMismatch == true {
                    // Region-locked app (listed in a storefront other than the signed-in
                    // account's). mas can't fetch it (wrong storefront) and its product
                    // page is "App Not Available" — but an *already-installed* one still
                    // appears in App Store's Updates list and updates fine from there.
                    // So this is AX-only (via `showUpdatesPage`), regardless of the
                    // full/incremental preference, and there's no mas fallback. If the
                    // store hasn't surfaced the update into the list yet, the installer
                    // throws `.notInUpdatesList`, shown as a "try again later" hint.
                    guard AppStoreAXInstaller.isTrusted else {
                        reopenAfterQuit[id] = nil
                        installing[id] = nil
                        installErrors[id] = AppStoreAXInstaller.AXError.notTrusted.errorDescription
                        presentAccessibilityPermissionFlow()
                        return .notInstalled
                    }
                    try await appStoreAXInstaller.update(
                        trackID: adamID,
                        appPath: result.app.path,
                        bundleID: result.app.bundleID,
                        appName: result.app.name,
                        storeName: result.remote?.appStore?.storeName,
                        currentShortVersion: result.app.shortVersion,
                        // Re-checked at press time: the store's background updater
                        // can land the update while we navigate to the list, which
                        // flips the row's button to Open (#328).
                        targetVersion: result.remote?.versionSide,
                        viaUpdatesList: true
                    ) { stage in
                        Task { @MainActor in self.setStage(id, stage) }
                    } requestQuit: { [weak self] appName in
                        Task { @MainActor in self?.requestQuit(id: id, appName: appName) }
                    } quitAnswer: { [weak self] in
                        await MainActor.run { self?.quitAnswer(id: id) ?? .pending }
                    } withdrawQuit: { [weak self] in
                        Task { @MainActor in self?.withdrawQuit(id: id) }
                    }
                } else {
                    switch prefs.appStoreUpdateStrategy {
                    case .full:
                        try await masInstaller.install(adamID: adamID) { stage in
                            Task { @MainActor in self.setStage(id, stage) }
                        }
                    case .incremental where AppStoreAXInstaller.isTrusted:
                        try await appStoreAXInstaller.update(
                            trackID: adamID,
                            appPath: result.app.path,
                            bundleID: result.app.bundleID,
                            appName: result.app.name,
                            storeName: result.remote?.appStore?.storeName,
                            currentShortVersion: result.app.shortVersion,
                            // nil on purpose: a settled product-page button no-ops,
                            // and the pre-flight above (with its `mas outdated` veto)
                            // already decided this drive. Re-checking the target here
                            // would override that veto.
                            targetVersion: nil
                        ) { stage in
                            Task { @MainActor in self.setStage(id, stage) }
                        } requestQuit: { [weak self] appName in
                            Task { @MainActor in self?.requestQuit(id: id, appName: appName) }
                        } quitAnswer: { [weak self] in
                            await MainActor.run { self?.quitAnswer(id: id) ?? .pending }
                        } withdrawQuit: { [weak self] in
                            Task { @MainActor in self?.withdrawQuit(id: id) }
                        }
                    // Not for a wrapped iPhone/iPad app: mas cannot install one at
                    // all, so falling back to it would trade a fixable permission
                    // prompt for a guaranteed "No apps found for ADAM ID". Those fall
                    // to the case below, which asks for the grant the AX route needs.
                    case .incremental where MASInstaller.isAvailable && !result.app.isiOSAppOnMac:
                        // Incremental is selected but Accessibility isn't granted (the
                        // user declined the opt-in prompt, or revoked it later). There's
                        // no "denied" callback from the TCC flow, so we resolve it here,
                        // at use time: don't fail the update — fall back to the full (mas)
                        // route this once, and guide the user to grant Accessibility (once
                        // per session, so we don't nag) so the next update can go
                        // incremental. We deliberately leave the *setting* on incremental:
                        // it self-heals to the delta route as soon as access is granted.
                        Log.install.notice("App Store incremental without Accessibility — using mas this time: \(result.app.name, privacy: .public)")
                        guideAccessibilityOncePerSession()
                        try await masInstaller.install(adamID: adamID) { stage in
                            Task { @MainActor in self.setStage(id, stage) }
                        }
                    case .incremental:
                        // Incremental, no Accessibility, and no mas to fall back to — we
                        // can't update at all. Surface the need and guide to the grant;
                        // the row's retry picks up once access is granted.
                        reopenAfterQuit[id] = nil
                        installing[id] = nil
                        installErrors[id] = AppStoreAXInstaller.AXError.notTrusted.errorDescription
                        presentAccessibilityPermissionFlow()
                        return .notInstalled
                    }
                }
                // The store is done fetching and installing: release before the
                // restart bookkeeping below, same as the archive routes.
                Self.installPermits.signalDownload()
                downloadPermitHeld = false
            }
            // An App Store update that closed a running app: bring it back. Not
            // only the ones the user OK'd through our own prompt — the store quits
            // the app on this route however consent was given, so the arming above
            // keys off "was it running", not "did they click Relaunch". Reopened in
            // the background (see `reopenIfQuitForUpdate`): App Store has been
            // pulled to the front by then, and whatever the user moved on to
            // shouldn't be interrupted. Apps that weren't running never enter
            // `reopenAfterQuit`, so this only reopens what was closed. Done before
            // the recheck so the running-version probe sees the relaunched process.
            reopenIfQuitForUpdate(result, installSucceeded: true)

            // Re-read from disk to reflect the new version, then recompute the
            // Restart flag by comparing each running instance's launch version
            // to what's now on disk. In-place installs (Homebrew) leave the old
            // process running stale code; Sparkle relaunches, so it won't show.
            let installScan = verifiedInstall.map { $0.app.map { [$0] } ?? [] }
            guard let updated = await recheck(result, scanned: installScan) else {
                // No readable bundle at this path right after we just installed
                // into it — gone, unparseable, or resolved to a different
                // identity (`PreInstallDecision.unreadable`). Unlike the
                // display-only sites (`refreshRow` and friends), keep the old
                // result out of this decision. A stale row cannot tell us what
                // is on disk, so skip the success dispositions below.
                Log.install.error(
                    "install done, but could not read back: \(result.app.name, privacy: .public) at \(result.app.path.path, privacy: .public)")
                installErrors[id] = String(
                    localized: "\(result.app.name) could not be read back at its path after the install.")
                // Parity with the rollback arm (`rollback`'s own recheck-nil
                // branch): the bytes on disk changed even though we can't read
                // them back, so the same three whole-set sweeps still have
                // work to do — most importantly `refreshBackupIndex`, since
                // `backupCurrent` just ran and this is exactly the situation
                // where the user most wants the Rollback affordance to appear.
                // Deferred in a batch like the success path above, so each
                // row's failure doesn't hold the next install behind a
                // per-app `lsappinfo`/staging/backup pass.
                if !deferBookkeeping {
                    await computeRestartInfo()
                    await computeSelfUpdateStaging()
                    await refreshBackupIndex()
                }
                installing[id] = nil
                relaunching.remove(id)
                return .notInstalled
            }
            // The bundle was replaced in place (same path); drop its cached icon so
            // the row re-reads the new one instead of showing the old until restart.
            AppIconCache.invalidate(updated.app.path.path)
            // The version on disk just changed, so the changelog the workbench has
            // cached describes the *old* release — expire it (both layers) so the
            // next detail-window open re-fetches notes for the build we just landed.
            invalidateChangelog(forBundleID: updated.app.bundleID)
            replaceRow(updated)
            // In a batch, this shared sweep is deferred to once after the loop (see
            // `installAll`) so each row clears at 100% immediately instead of holding
            // the next install behind a per-app `lsappinfo`/staging/backup pass.
            if !deferBookkeeping {
                await computeRestartInfo()
                await computeSelfUpdateStaging()
                await refreshBackupIndex()
            }

            if let verifiedInstall {
                let applied = verifiedInstall.applied
                let observedVersion = verifiedInstall.version?.text(withBuild: true) ?? "?"
                if applied != true {
                    let onDisk = observedVersion
                    let target = Self.automaticOfferVersion(result.remote) ?? "?"
                    Log.install.error("install could not confirm target: \(updated.app.name, privacy: .public) reads \(onDisk, privacy: .public) after installing \(target, privacy: .public)")
                    if applied == false {
                        installErrors[id] = String(localized: "The update for \(updated.app.name) did not reach \(target). The installed version is \(onDisk).")
                    } else {
                        installErrors[id] = String(localized: "Could not verify the installed version of \(updated.app.name) after the update.")
                    }
                    reopenIfQuitForUpdate(result, installSucceeded: false)
                    installing[id] = nil
                    relaunching.remove(id)
                    return .notInstalled
                }
                if AutomaticInstall.active {
                    automaticInstallVersions[id]?.to = observedVersion
                }
            }
            if route == .homebrew,
               updated.app.shortVersion == result.app.shortVersion,
               updated.app.buildVersion == result.app.buildVersion,
               isActionableUpdate(updated) {
                let onDisk = updated.app.shortVersion ?? updated.app.buildVersion ?? "?"
                let target = result.remote?.displayVersion ?? result.remote?.shortVersion ?? "?"
                Log.install.error("install applied nothing: \(updated.app.name, privacy: .public) still \(onDisk, privacy: .public) on disk after installing \(target, privacy: .public)")
                installErrors[id] = String(localized: "The install finished without an error, but \(updated.app.name) on disk is still \(onDisk) — what was downloaded wasn't \(target).")
                reopenIfQuitForUpdate(result, installSucceeded: false)
                installing[id] = nil
                relaunching.remove(id)
                return .notInstalled
            }
            // The App Store half of the check above, which cannot use it: this
            // route may land late, so an unchanged row alone proves nothing. A
            // sibling store copy now at the target does — that is where it landed.
            if route == .appStore,
               updated.app.shortVersion == result.app.shortVersion,
               updated.app.buildVersion == result.app.buildVersion,
               // Not `isActionableUpdate`: `replaceRow` above already put
               // `updated` in `results`, where the sibling makes it an orphan,
               // which that check excludes — the very case this arm is for.
               updated.hasUpdate,
               let sibling = await appStoreSiblingAtTarget(result) {
                Log.install.error("install landed elsewhere: \(updated.app.name, privacy: .public) still \(updated.app.shortVersion ?? "?", privacy: .public) at \(updated.app.path.path, privacy: .public); the App Store updated \(sibling.path.path, privacy: .public) to \(sibling.shortVersion ?? "?", privacy: .public)")
                installErrors[id] = appStoreLeftoverMessage(result.app, sibling: sibling)
                installing[id] = nil
                relaunching.remove(id)
                return .notInstalled
            }

            // Tell the user it landed. If the app was running, its live process
            // is still on the old code (so it's in needsRestart) — point them at
            // the Restart action. Otherwise the in-place swap is already fully in
            // effect and there's nothing left to do.
            let version = updated.app.shortVersion
            // `kill(pid, 0)` asks the kernel, not a cached running-apps list. Probed
            // once, so the decision and the log line below read the same answer.
            let survivingPreInstallPIDs = preInstallPIDs.filter { kill($0, 0) == 0 || errno == EPERM }
            let preInstallProcessStillRunning = PostInstallDisposition.preInstallProcessStillRunning(
                wasRunningBeforeInstall: wasRunningBeforeInstall,
                preInstallPIDs: preInstallPIDs,
                isAlive: { survivingPreInstallPIDs.contains($0) })
            trackSameBuildRestart(from: result.app, updated: updated,
                                  survivingPIDs: survivingPreInstallPIDs, deferBookkeeping: deferBookkeeping)
            let disposition = PostInstallDisposition.resolve(
                defersBookkeeping: deferBookkeeping,
                preInstallProcessStillRunning: preInstallProcessStillRunning,
                needsRestartAfterRescan: needsRestart.contains(updated.id)
            )
            // `.notice`, not `.info`: `.info` is not persisted, and this is the line
            // that says why a row did or did not offer a relaunch after the fact.
            Log.install.notice("install disposition: \(updated.app.name, privacy: .public) via \(String(describing: route), privacy: .public) — batch=\(deferBookkeeping, privacy: .public) wasRunning=\(wasRunningBeforeInstall, privacy: .public) prePIDs=\(String(describing: preInstallPIDs), privacy: .public) surviving=\(String(describing: survivingPreInstallPIDs), privacy: .public) stillRunning=\(preInstallProcessStillRunning, privacy: .public) needsRestart=\(self.needsRestart.contains(updated.id), privacy: .public) → \(String(describing: disposition), privacy: .public)")
            // The swap is done and re-read; what follows is disposition, including
            // the auto-restart below, which must not be refused as a restart
            // during this install's own bundle change.
            endBundleChange(id, token: bundleClaim)
            if !agentsNotRestarted.isEmpty { reportAgentsNotRestarted(agentsNotRestarted, of: updated) }
            switch disposition {
            case .awaitingBatchRestart:
                let from = result.app.shortVersion ?? result.app.buildVersion ?? "?"
                pendingBatchRestart[updated.id] = from
                Log.install.notice("install done: \(updated.app.name, privacy: .public) now \(version ?? "?", privacy: .public) on disk, waiting for batch restart")

            case .awaitingRestart:
                Log.install.notice("install done: \(updated.app.name, privacy: .public) now \(version ?? "?", privacy: .public) on disk, awaiting restart")
                if notify { UpdateNotifier.readyToRestart(app: updated.app.name, version: version, appID: updated.app.bundleID) }
                // Finish the job the user started: a one-click Update shouldn't leave
                // a second "Relaunch" click dangling. Auto-relaunch unless the user
                // opted out. In a batch we skip here and let `installAll` restart the
                // whole set once at the end (so parallel installs don't quit apps out
                // from under each other mid-run). `restart()` is graceful — it honors
                // save prompts and leaves the badge if the app won't quit.
                if nestedRetry == nil, !needsManualRecovery, !AutomaticInstall.active, prefs.autoRestartAfterUpdate, !deferBookkeeping {
                    await restart(updated)
                }
            case .complete:
                Log.install.notice("install done: \(updated.app.name, privacy: .public) now \(version ?? "?", privacy: .public)")
                if notify { UpdateNotifier.updated(app: updated.app.name, version: version) }
                // The swap is fully in effect and nothing is left to do, so this row is
                // about to filter out of the list. Hold it briefly with an "Updated ✓"
                // confirmation (see `visible` and `RowAction.state`) so completion is legible
                // instead of the row just disappearing mid-progress.
                markJustUpdated(id)
            }
        } catch is CancellationError {
            // The install was cancelled — a stopped batch, or the row's own
            // task torn down. A cancellation isn't a failure: settle the row
            // silently instead of the red "cancelled" error the generic catch
            // would leave. All permits are already back in their pools (the
            // `with*` helpers release on throw; the flag+defer covers the
            // apply side). Only a cancel before the commit point gets here: past
            // it, the route's commit runs to its end and returns.
            // The fifth arm/consume site, and the one the earlier sweep missed:
            // this returns before the trailing `reopenIfQuitForUpdate`, so a
            // cancelled App Store install would leave its entry behind for some
            // later install of the same row to consume.
            reopenAfterQuit[id] = nil
            installing[id] = nil
            relaunching.remove(id)
            return .cancelled(result.app, at: stages.stage)
        } catch let deferred as AutomaticInstall.Deferred {
            Log.install.notice("automatic install deferred: \(result.app.name, privacy: .public): \(deferred.reason, privacy: .public)")
            installErrors[id] = nil
            installNotes[id] = deferred.reason
            reopenAfterQuit[id] = nil
            installing[id] = nil
            relaunching.remove(id)
            return .deferred(reason: deferred.reason)
        } catch let error as AppManagementRequiredError {
            // The swap was blocked by the App Management privacy gate. There's no
            // API to request it, so guide the user to the right Settings pane with
            // the drag-to-authorize panel; the install can be retried once granted.
            Log.install.error("install blocked by App Management: \(result.app.name, privacy: .public)")
            installErrors[id] = error.errorDescription
            if !AutomaticInstall.active { presentAppManagementPermissionFlowForInstallFailure(batchRun: deferBookkeeping) }
        } catch is AuthorizationDeclinedError {
            // The user dismissed the administrator panel. Nothing failed and nothing
            // was touched, so this leaves no red error — it records the refusal
            // against this install PATH, which drops the row to "Open" (via
            // `UpdatePolicy.elevationDeclined`) instead of re-raising that panel on
            // every future release. "Ask for administrator access" in the row's
            // context menu is the way back.
            Log.install.notice("install: administrator access declined for \(result.app.name, privacy: .public) — no longer offering a one-click for this copy")
            installErrors[id] = nil
            prefs.setElevationDeclined(true, result.app)
        } catch let error as MASInstaller.MASError where error.isHelperApproval {
            // The App Store route needs the background helper and it isn't usable.
            // Left as a red note this dead-ends a normal user: the fix lives in a
            // System Settings pane they have no reason to know about, and DuoUpdater's
            // own Diagnostics page hides its Enable button once macOS *claims* the
            // item is enabled. So prompt directly, the same way an App Management
            // failure floats its authorize panel.
            Log.install.error("install blocked by helper approval: \(result.app.name, privacy: .public)")
            installErrors[id] = error.errorDescription
            failureDiagnostic = error.diagnostic
            await presentHelperApprovalFlowForInstallFailure(batchRun: deferBookkeeping)
        } catch {
            // A failed *App Store* install whose bundle is ALREADY at the target
            // version isn't a real failure — it's a no-op reinstall the store tooling
            // rejected. The canonical case: the row went stale because the app updated
            // out of band (an App Store background update, or the user updating it in
            // App Store) after we listed it — or the store updated it mid-install,
            // racing our own attempt. `mas install --force` then re-downloads the
            // current build and macOS's installer refuses to "upgrade" it over the same
            // version ("installer: The upgrade failed", exit 1); the AX route dead-ends
            // the same way (the offer button reads "Open", the press no-ops, we time
            // out). Surfacing that alarming red error for an app that's actually current
            // is wrong, so re-check the row instead — it settles to up-to-date and drops
            // out of the list. The `!isNewer(target, onDisk)` guard keeps a genuine
            // failure (bundle still behind the target) on the normal error path below.
            if result.remote?.sourceName == "App Store",
               let target = result.remote?.versionSide, !target.isEmpty,
               case let onDisk = Self.readVersionSide(result.app.path), !onDisk.isEmpty,
               // Pairs. Unlike the pre-flight skip above there is NO `mas outdated`
               // veto behind this one, so a marketing-only comparison quietly
               // reclassified a genuinely-failed install as "already current",
               // swallowed the error and cleared the row.
               !VersionComparator.isNewer(target, than: onDisk) {
                Log.install.notice("install: \(result.app.name, privacy: .public) reported a failure but is already at \(onDisk.text(withBuild: true), privacy: .public) on disk (target \(target.text(withBuild: true), privacy: .public)) — treating as already-current, clearing the stale row")
                // `false`: OUR install threw and applied nothing. Something else
                // brought the bundle up to date, and whatever that was is not
                // waiting on a quit from us. An app still running here is one
                // nobody has asked to close, so arming a relay would relaunch it
                // whenever the user next quits it themselves. An app that is
                // already down still gets reopened — that path ignores this flag.
                reopenIfQuitForUpdate(result, installSucceeded: false)
                relaunching.remove(id)
                await refreshRow(result)  // re-scan + re-check → up-to-date, error-free
                installing[id] = nil       // clear the spinner last, matching the skip path
                return .notInstalled
            }
            Log.install.error("install failed: \(result.app.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            // A brew copy refused another source's build for its signature: that
            // repeats on every attempt, so keep the copy on Homebrew from now on.
            // The error stays on the row so the user sees why; the next check
            // answers it from Homebrew (`UpdateChecker`).
            if BrewFallbackPolicy.isFallbackInstall(result), BrewFallbackPolicy.isSigningRefusal(error) {
                let refusal = BrewFallbackPolicy.SigningRefusal(
                    team: await BrewFallbackPolicy.signingStamp(of: result.app), refusing: result.remote)
                prefs.recordBrewFallbackSigningRefusal(for: result.app, refusal: refusal)
                Log.install.notice("brew fallback: \(result.app.name, privacy: .public) kept on Homebrew — \(result.remote?.sourceName ?? "?", privacy: .public) build refused for its signature")
            }
            if let short = error as? DiskSpaceGuard.InsufficientSpace {
                let free = ByteCountFormatter.string(fromByteCount: short.free, countStyle: .file)
                let needed = ByteCountFormatter.string(fromByteCount: short.needed, countStyle: .file)
                installErrors[id] = String(localized: "Not enough free space on this Mac to install this update: \(free) free, \(needed) needed. Nothing was changed.")
                userFixableErrors[id] = installErrors[id]
            } else {
                installErrors[id] = error.localizedDescription
                if error is NestedAppRunningError, !AutomaticInstall.active {
                    nestedInstallRetries[id] = claim.target?.afterRefusal(result)
                }
                failureDiagnostic = (error as? MASInstaller.MASError)?.diagnostic
            }
        }
        // If an AX App Store update quit the app but then threw before the swap
        // landed (e.g. timed out, or App Store raised an unexpected sheet), Continue
        // already closed it, and the store's own relaunch has only been seen after
        // an update it completed — so reopen it ourselves here too,
        // not only on the success path above. Idempotent: the success path removed
        // it from `reopenAfterQuit`, so this no-ops there.
        reopenIfQuitForUpdate(result, installSucceeded: false)
        // Read the outcome BEFORE dropping the spinner. `installing[id]` is what
        // holds this row out of `pruneSettledInstallErrors`, so once it is nil the
        // error is something a background rescan is allowed to delete — and this
        // return value is what `installAll` counts as a success. Nothing can
        // interleave between the two lines today (main actor, no suspension
        // point), but a return value that silently depends on that is one `await`
        // away from reporting a failed install as installed.
        let failed = installErrors[id] != nil
        installing[id] = nil
        // Drop the "Relaunching…" indicator a confirmed App Store quit raised, on
        // every exit (success or error) so a failed/cancelled install can't strand it.
        relaunching.remove(id)
        // `.installed` only if we reached the install path without throwing.
        return failed ? .notInstalled : .installed
    }

    /// True when the row's install error is the mas receipt-import dead end — mas
    /// can't finish it (a macOS/CommerceKit limitation), so the row offers a manual
    /// jump to the App Store's Updates page instead of just showing the red note.
    func showsAppStoreUpdatesFallback(_ id: String) -> Bool {
        installErrors[id]?.contains(MASInstaller.MASError.appStoreUpdatesHint) == true
    }

    /// True when the row failed because the App Store helper isn't usable, so the row
    /// offers a direct way in instead of naming a Settings pane the user has to hunt
    /// for. The dialog already fired once for this wave; this is what's left on the
    /// row afterwards, and what a user who dismissed it can still act on.
    func showsHelperApprovalFallback(_ id: String) -> Bool {
        installErrors[id]?.contains(MASInstaller.MASError.helperApprovalHint) == true
    }

    /// The helper needs attention before an update can be sent.
    func showsHelperRestartFallback(_ id: String) -> Bool {
        installErrors[id]?.contains(MASInstaller.MASError.helperRestartHint) == true
    }

    /// Restart the stranded daemon (administrator prompt), then clear the row's
    /// error so the retry is a plain "Update" again rather than a red line the
    /// user has to reason about. Leaves the error in place if they dismiss the
    /// prompt — nothing changed, so the row shouldn't claim otherwise.
    func restartAppStoreHelper(_ id: String) async {
        // One authorization panel at a time, however many times the row is
        // pressed: a second press while the first is up stacks another prompt and
        // kickstarts the daemon twice.
        guard !restartingHelper else { return }
        restartingHelper = true
        defer { restartingHelper = false }
        guard await helperClient.restartDaemon() else { return }
        installErrors[id] = nil
    }

    /// True while the helper-restart authorization panel is up, so the row's
    /// button can disable itself instead of queueing prompts.
    private(set) var restartingHelper = false

    /// Rebuild the helper's registration and, if it still isn't enabled, open the
    /// Login Items pane. Same two steps as the dialog, minus the dialog.
    func enableAppStoreHelper() {
        Task {
            await helperClient.reregister()
            if !helperClient.isEnabled { helperClient.openLoginItems() }
        }
    }

    /// Open the App Store's Updates list, where the user can finish an update mas
    /// couldn't. User-initiated (no focus steal from us).
    func openAppStoreUpdatesPage() {
        if let url = URL(string: "macappstore://showUpdatesPage") { NSWorkspace.shared.open(url) }
    }

    /// Flag apps whose running instance launched with an older build than
    /// what's now on disk — reliably, by reading the live launch version from
    /// LaunchServices (`lsappinfo`), which is cached at launch and so differs
    /// from the on-disk Info.plist after an update. Covers our own installs,
    /// the app's own updater, and brew — across app restarts.
    /// Resolved bundle path → the launch dates of every running copy at that path.
    /// Keyed by path (not bundle id) for the same reason `runningBuildVersions` is:
    /// two channels can share a bundle id, and only the exact path that's running is
    /// stale. `NSWorkspace.runningApplications` is a cheap main-thread read.
    private func runningLaunchDatesByPath() -> [String: [Date]] {
        var map: [String: [Date]] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let url = app.bundleURL else { continue }
            let key = url.resolvingSymlinksInPath().path
            // `launchDate` is documented nilable (AppKit didn't observe the launch).
            // Treat unknown as the distant past — i.e. as a copy that predates any
            // hand-off — so a running copy we can't date biases toward OFFERING a
            // restart rather than silently deciding it's fresh and dropping the entry.
            // A spurious restart PROMPT is harmless (the user chooses); missing a
            // genuinely-stale process is the failure this feature exists to prevent.
            map[key, default: []].append(app.launchDate ?? .distantPast)
        }
        return map
    }

    /// Turn "a package we handed off has landed and left a stale copy running" into a
    /// Restart affordance + a one-time notification — the pkg counterpart of the
    /// in-place routes' `awaitingRestart` disposition, which the `.installer` route
    /// can't reach because its install finishes asynchronously in macOS's Installer.
    ///
    /// Driven by launch time, not version comparison (see `PackageRestartState`), so
    /// it works even for apps whose reported version never moves, and so a vendor pkg
    /// that relaunches the app itself produces no spurious prompt. Scoped to packages
    /// WE staged, so an unrelated background self-update never trips it.
    ///
    /// Rebuilds `packageRestartPending` from scratch each pass; the caller unions it
    /// into `needsRestart`. Must run before `computeRestartInfo` finalizes that set.
    private func reconcilePackageRestarts() {
        // The decision is `PackageRestartReconciler` in Core, where its
        // one-line rules — decide nothing from a blind pass, carry a lit badge
        // through a momentary old read, release the notify-once guard only on a
        // real resolution — are executed. This is the effects half.
        // One dictionary, used for the decision AND for the announcements below.
        // Looking the app up a second way would put "recorded as notified" and
        // "actually notified" on two different sources: `outcome.notified` is
        // assigned unconditionally, so a lookup that missed would leave the id in
        // the notify-once guard with no banner ever posted — silent, and
        // permanent. The old code could not diverge because both lived in one
        // branch holding one `app`.
        let onDisk = Dictionary(results.map { ($0.id, $0.app) }, uniquingKeysWith: { a, _ in a })
        let outcome = PackageRestartReconciler.reconcile(
            staged: stagedPackages.mapValues {
                StagedPackageFacts(versionSide: $0.versionSide, stagedAt: $0.stagedAt)
            },
            onDisk: onDisk,
            launchDates: runningLaunchDatesByPath(),
            previouslyPending: packageRestartPending,
            previouslyNotified: notifiedPackageRestart)

        packageRestartPending = outcome.pending
        notifiedPackageRestart = outcome.notified
        for id in outcome.settled { stagedPackages[id] = nil }

        for id in outcome.toNotify {
            // `toNotify` only ever holds ids the reconciler resolved through
            // `onDisk`, so a miss here is impossible rather than merely unlikely.
            // Logged instead of skipped silently: the guard is already set, so a
            // swallowed announcement never comes back.
            guard let app = onDisk[id] else {
                Log.install.error("no row for a package restart to announce: \(id, privacy: .public)")
                continue
            }
            let version = app.shortVersion
            // Badge always; banner only if the user keeps update notifications on
            // — the pkg lands out of a rescan, not a click, so this is an
            // unsolicited background event like the "new update" nudge.
            if prefs.notifyOnUpdates {
                UpdateNotifier.readyToRestart(
                    app: app.name, version: version, appID: app.bundleID)
            }
            Log.install.info("package landed, awaiting restart: \(app.name, privacy: .public) \(version ?? "?", privacy: .public)")
        }

        if !outcome.settled.isEmpty {
            persistStagedPackages()
        }
    }


    /// The restart happened (or the app was already gone), so a landed pkg has
    /// nothing left to restart: drop its pending state, the one-time-notify guard,
    /// and the now-pointless staged download entry.
    private func settlePackageRestart(_ id: String) {
        packageRestartPending.remove(id)
        notifiedPackageRestart.remove(id)
        if stagedPackages[id] != nil {
            stagedPackages[id] = nil
            persistStagedPackages()
        }
    }

    private func trackSameBuildRestart(
        from installed: InstalledApp, updated: UpdateResult, survivingPIDs: [pid_t], deferBookkeeping: Bool
    ) {
        guard updated.app.buildVersion == installed.buildVersion,
              let from = Self.versionWhenBuildIsFixed(installed),
              let to = Self.versionWhenBuildIsFixed(updated.app),
              from != to, !survivingPIDs.isEmpty else { return }
        let previous = sameBuildRunningVersions[updated.id, default: [:]]
        let tracked = Dictionary(uniqueKeysWithValues: survivingPIDs.map { ($0, previous[$0] ?? from) })
        sameBuildRunningVersions[updated.id] = tracked
        if !deferBookkeeping, !updated.hasUpdate, tracked.values.contains(where: { $0 != to }) {
            needsRestart.insert(updated.id)
        }
    }

    private static func versionWhenBuildIsFixed(_ app: InstalledApp) -> String? {
        switch app.bundleID {
        case FeishuBuild.bundleID, DBXBuild.bundleID: return app.vendorBuildVersion
        case "com.depthpicture.PixPin": return app.shortVersion
        default: return nil
        }
    }

    // Keep PID evidence across a transient failure to read the product version.
    // Relaunching or quitting still clears it, even on an unreadable scan.
    private func sameBuildRestartState(
        _ result: UpdateResult, runningPIDs: Set<pid_t>
    ) -> (survivors: [pid_t: String], needsRestart: Bool) {
        let live = (sameBuildRunningVersions[result.id] ?? [:]).filter { runningPIDs.contains($0.key) }
        guard !live.isEmpty, !result.hasUpdate else { return (live, false) }
        guard let version = Self.versionWhenBuildIsFixed(result.app) else {
            return (live, needsRestart.contains(result.id))
        }
        return (live, live.values.contains { $0 != version })
    }

    private func computeRestartInfo() async {
        reconcilePackageRestarts()
        let running = await Self.runningBuildVersions()
        var ids: Set<String> = []
        var versions: [String: String] = [:]
        var recovered: [String: String] = [:]
        var liveSameBuildVersions: [String: [pid_t: String]] = [:]
        let history = prefs.marketingByBuild
        // Rebuilt from scratch each scan, then persisted — so it stays pruned to
        // builds that currently matter (the on-disk build of every install, plus any
        // still-running pre-update build) and never accumulates dead entries.
        var freshHistory: [String: String] = [:]
        for result in results {
            // Match on the resolved bundle path, not bundle id: a row whose exact
            // .app isn't running must not pick up a channel sibling's running
            // version (Android Studio Preview vs Stable share one bundle id).
            // `running` (below) is keyed with `UpdatePolicy.runtimeBundlePath`, not
            // bare `resolvingSymlinksInPath()` — this has to match it exactly, or a
            // path that legitimately carries a `.duoupdater-staged-`/`-old`/`-new`
            // component would look up under the wrong key. For every path without
            // one of those components `runtimeBundlePath` returns the identical
            // resolved string, so this is a no-op change for the paths `AppScanner`
            // can currently produce (it skips hidden entries and requires
            // `pathExtension == "app"`, so those components never reach here today).
            let runKey = UpdatePolicy.runtimeBundlePath(result.app.path)
            if sameBuildRunningVersions[result.id] != nil {
                let runningPIDs = Set(AppRestarter.runningInstances(of: result.app).map(\.processIdentifier))
                let state = sameBuildRestartState(result, runningPIDs: runningPIDs)
                if !state.survivors.isEmpty { liveSameBuildVersions[result.id] = state.survivors }
                if state.needsRestart { ids.insert(result.id) }
            }
            // Remember the marketing version this on-disk build carries, so that
            // AFTER a future self-update — when only the build survives in the running
            // process (via `lsappinfo`) — we can still name the version it launched
            // with. Keyed by build, so the new build's entry never clobbers the old.
            if let diskBuild = result.app.buildVersion, let marketing = result.app.shortVersion {
                freshHistory[Preferences.marketingByBuildKey(path: runKey, build: diskBuild)] = marketing
            }
            // Both sides of the comparison below have to come from the SAME field.
            // `running` is `lsappinfo`, which can only ever report `CFBundleVersion`;
            // for the handful of apps where `AppScanner` stores a DIFFERENT build in
            // `buildVersion` (Xcode's `ProductBuildVersion`, 豆包输入法's
            // `Wave Build Version Number`), the disk side is a foreign namespace and
            // the comparison is meaningless. 豆包输入法 showed exactly that: disk
            // `90602` against a running `CFBundleVersion` of `1` read as newer, so a
            // freshly-launched, perfectly current input method wore a permanent
            // Restart badge and a "0.9.6 (1) → 0.9.6 (90602)" line.
            //
            // Skipping is the honest answer, not a lost feature: an app in this set
            // has a `CFBundleVersion` that `lsappinfo` and the scan would BOTH have to
            // read for the check to mean anything, and where they differ the
            // disk-vs-running signal is blind either way. Landed packages still reach
            // `packageRestartPending` below, which decides on launch TIME instead —
            // the same escape hatch frozen-version apps like WeChat DevTools use.
            if AppScanner.buildVersionIsOverridden(bundleID: result.app.bundleID) { continue }
            guard let runVersion = running[runKey],
                  let disk = result.app.buildVersion ?? result.app.shortVersion,
                  VersionComparator.isNewer(disk, than: runVersion) else { continue }
            // Always record the lagging running version — even for a row that
            // also has a newer update pending — so the update row can show it as
            // "current". The Restart badge, though, only makes sense when there's
            // nothing newer to install: an update-available row shows Update and
            // installing it re-triggers the restart prompt afterward.
            versions[result.id] = runVersion
            // Recover the running build's marketing version from a scan taken before
            // the swap, and keep that entry alive in the pruned history until the
            // restart is resolved. Absent only when we never scanned the old build
            // (the app updated while we weren't running) — then the line falls back
            // to the bare build in `restartFromVersion`.
            let runHistoryKey = Preferences.marketingByBuildKey(path: runKey, build: runVersion)
            if let runMarketing = history[runHistoryKey] {
                recovered[result.id] = runMarketing
                freshHistory[runHistoryKey] = runMarketing
            }
            if !result.hasUpdate { ids.insert(result.id) }
        }
        // Fold in the launch-time signal for landed packages the version pass above
        // can't see (frozen-version apps). `pruneStagedPackages` deliberately skips
        // a row that's in this set, so the entry survives to keep the badge lit.
        sameBuildRunningVersions = liveSameBuildVersions
        needsRestart = ids.union(packageRestartPending)
        runningVersionByID = versions
        recoveredRestartMarketing = recovered
        // Guard against an empty/partial pass wiping the persisted history before a
        // real scan has populated `results`.
        if !results.isEmpty, freshHistory != history {
            prefs.setMarketingByBuild(freshHistory)
        }
        // Re-sort: a row that just flipped to needs-restart should move up into
        // the actionable tier rather than stay wherever it last sorted.
        results = sorted(results)
    }

    /// Flag apps whose own updater has downloaded and staged a newer build (the
    /// "Relaunch to update" state) that hasn't been swapped in yet — Squirrel's
    /// ShipIt cache, plus vendors with their own staging layout (Spotify). Reads
    /// each candidate's staging area off-main — mostly filesystem work (a
    /// plist/json parse per candidate), plus one LaunchServices query for the
    /// parked Sparkle installers, which is why it does not belong on the main
    /// actor.
    private func computeSelfUpdateStaging(isRecheck: Bool = false) async {
        guard !Task.isCancelled else { return }
        stagingRecheckTask?.cancel()
        stagingRecheckTask = nil
        let clock = ContinuousClock()
        let sweep = stagingRecheck.begin(retry: isRecheck, at: clock.now)
        defer {
            if stagingRecheck.isCurrent(sweep) { scheduleStagingRecheck() }
        }
        let rowsGeneration = resultsGeneration
        let retryIDs = isRecheck ? stagingRecheck.unsettledIDs : nil
        let isCandidate: (InstalledApp) -> Bool = { app in
            SelfUpdaterStaging.mayHaveStaging(app) && (retryIDs?.contains(app.id) ?? true)
        }
        let apps = results.map(\.app).filter(isCandidate)
        var (staged, armed, unsettled) = await Task.detached(priority: .utility) {
            // A fresh, shared liveness query for each sweep, including retries.
            let parked = SelfUpdaterStaging.liveParkedSparkleInstallers()
            var staged: [String: StagedSelfUpdate] = [:]
            var armed: Set<String> = []
            var unsettled: Set<String> = []
            for app in apps {
                let read = SelfUpdaterStaging.displayObservation(
                    for: app, parkedInstallerBundleURLs: parked)
                // This pass did not rescan installed bundles. If the bundle on
                // disk moved, let its next regular refresh replace the row
                // before offering to apply another build.
                if isRecheck, (read.staged != nil || read.armed || read.needsRecheck),
                   !VersionComparator.isSame(StagedRelaunch.diskVersionSide(app.path), as: app.versionSide) {
                    continue
                }
                if let update = read.staged { staged[app.id] = update }
                if read.armed { armed.insert(app.id) }
                if read.needsRecheck { unsettled.insert(app.id) }
            }
            return (staged, armed, unsettled)
        }.value
        guard !Task.isCancelled, stagingRecheck.isCurrent(sweep) else { return }

        // The helper only names builds for the display. Install and relaunch
        // gates still re-read the live state themselves.
        var rootVersions: [String: SelfUpdaterStaging.RootStagedVersions] = [:]
        for app in apps where armed.contains(app.id) {
            guard let bundleID = app.bundleID else { continue }
            rootVersions[app.id] = await stagedVersionReader.read(bundleID: bundleID)
            guard !Task.isCancelled, stagingRecheck.isCurrent(sweep) else { return }
        }
        // Other refreshes can replace a row while this sweep reads. Reordering
        // or changing only the remote offer is fine, but an installed snapshot
        // that moved under the read must not publish old staging.
        guard rowsGeneration == resultsGeneration
                || Set(apps) == Set(results.map(\.app).filter(isCandidate))
        else { return }
        for result in results where armed.contains(result.id) {
            if let rootStaged = SelfUpdaterStaging.rootStagedUpdate(
                for: result, armed: true, read: rootVersions[result.id]) {
                staged[result.id] = rootStaged
                armed.remove(result.id)
                unsettled.remove(result.id)
            }
        }
        if let retryIDs {
            var currentStaging = pendingSelfUpdate
            for id in retryIDs { currentStaging[id] = staged[id] }
            pendingSelfUpdate = currentStaging
            armedSelfInstallers = armedSelfInstallers.subtracting(retryIDs).union(armed)
        } else {
            pendingSelfUpdate = staged
            armedSelfInstallers = armed
        }
        stagingRecheck.complete(sweep, unsettled: unsettled, at: clock.now)
        if !armed.isEmpty {
            let names = results.filter { armed.contains($0.id) }.map(\.app.name).joined(separator: ", ")
            Log.app.info("self-update armed, staging unreadable (relaunch pending): \(names, privacy: .public)")
        }
        // A short reread is for the row and its notification. The regular
        // refresh owns handoffs and downloaded installer packages.
        if !isRecheck {
            await reconcileStagedQuitHandoffs(sweep: sweep)
            guard !Task.isCancelled, stagingRecheck.isCurrent(sweep) else { return }
        }
        // Dismiss delivered "Relaunch to apply it" banners for every row that is not
        // currently offering a Relaunch. The standing question ("who should have a
        // banner right now?"), NOT the transition one ("who left the set since last
        // pass?").
        //
        // The transition form could never fire for the case it was written for. Its
        // "previously" set was re-derived from `results` at the top of this function,
        // and every caller re-reads disk before getting here — `performLocalRescan`
        // rescans wholesale, `refreshRow` rechecks the one row. So by the time it was
        // computed, an applied row's on-disk version had already caught up with the
        // staged build, `actionableStaged` returned nil (it refuses a staged build
        // that isn't newer than what's installed), and the id was missing from BOTH
        // sets — `subtracting` yielded nothing. Relaunching Amp left "Amp downloaded
        // 1.0 (131) on its own. Relaunch to apply it." sitting in Notification Center
        // under the "Now running 1.0." confirmation, because the applied case is
        // exactly the case where the two reads move together. Asking the standing
        // question has no such window, and also covers a build the app applied while
        // we weren't running.
        //
        // The banner goes; the ledger entry stays. The only other thing that can put
        // an id here is the staging read coming back empty, and that read is a live
        // process query (the parked Sparkle updater has to be enumerable) plus an
        // unsynchronised plist read. One blind pass must not be able to forget that
        // this build was already announced: `performLocalRescan` runs this on a
        // 180-second backstop, so forgetting would re-announce the same build faster
        // than the five-minute timer the ledger exists to delete. Withdrawing a banner
        // that was never posted costs nothing; re-posting one the user already
        // dismissed does.
        let nowActionable = Set(results.compactMap { actionableStaged($0) != nil ? $0.id : nil })
        UpdateNotifier.clearSelfDownloaded(
            appIDs: results.map(\.id).filter { !nowActionable.contains($0) })
        if !nowActionable.isEmpty {
            let names = results.filter { nowActionable.contains($0.id) }
                .map { "\($0.app.name)→\(pendingSelfUpdate[$0.id]!.version)" }.joined(separator: ", ")
            Log.app.info("self-update staged (relaunch pending): \(names, privacy: .public)")
        }
        // Move any actionable-staged or armed row into the actionable tier (rank 0).
        results = sorted(results)
        // Announce whatever is newly staged. Nothing here re-announces a build the
        // user has already been told about, so running this every pass is quiet.
        notifyStagedRelaunches()
        // The regular bookkeeping pass can also retire installer packages.
        if !isRecheck { pruneStagedPackages() }
    }

    private func scheduleStagingRecheck() {
        guard let deadline = stagingRecheck.deadline else { return }
        stagingRecheckTask = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            guard !Task.isCancelled, let self else { return }
            // The sweep owns the next wait. Clearing this before it starts
            // keeps it from canceling itself at the top of the read.
            self.stagingRecheckTask = nil
            Log.app.debug("self-update staging recheck")
            await self.computeSelfUpdateStaging(isRecheck: true)
        }
    }

    private func reconcileStagedQuitHandoffs(sweep: StagingRecheck.Sweep) async {
        // Drop armed staged-swap hand-offs whose staging is gone or now points at a
        // different version: each such marker is bound to the exact build it was
        // armed for, and must not outlive it. (A hand-off already relaying removed
        // its marker synchronously in `settleQuitHandoffs`, so this can't cancel one
        // in flight.) The other landings aren't derived from `pendingSelfUpdate` at
        // all — their build is already on disk, or is App Store's to deliver — so
        // this sweep must not touch them; only the age check retires those.
        // Drop only when the staging is GONE; when it merely MOVED, re-target.
        // Dropping on any difference conflated the two, so a vendor shipping
        // another build inside the marker's ten-minute life destroyed it — and
        // the marker exists precisely to reopen an app that would otherwise stay
        // closed after the swap. See `RelaunchLanding.retargeted`.
        //
        // Gone can also mean LANDED: the installer clears its staging once the
        // swap is in, so read disk for those markers and let one that has landed
        // relay as `.applied`. Read before touching the map, so the rewrite below
        // stays one synchronous step; a marker armed during the read gets no disk
        // reading and is judged as before.
        var landedDisk: [String: VersionSide] = [:]
        for (id, handoff) in quitHandoffs where pendingSelfUpdate[id] == nil {
            if case .stagedSwap = handoff.landing {
                landedDisk[id] = await Self.readVersionSideOffMain(handoff.result.app.path)
                guard !Task.isCancelled, stagingRecheck.isCurrent(sweep) else { return }
            }
        }
        var becameApplied = false
        quitHandoffs = quitHandoffs.compactMapValues { handoff in
            guard let landing = handoff.landing.retargeted(
                nowStaged: pendingSelfUpdate[handoff.result.id]?.versionSide,
                disk: landedDisk[handoff.result.id],
                appRunning: !AppRestarter.runningInstances(of: handoff.result.app).isEmpty)
            else { return nil }
            if landing == handoff.landing { return handoff }
            if landing == .applied {
                becameApplied = true
                Log.app.notice("relaunch-handoff: \(handoff.result.app.name, privacy: .public) — staging cleared and the swap is on disk; relaunching once it is gone")
            }
            return QuitHandoff(
                result: handoff.result, landing: landing,
                activates: handoff.activates, armedAt: handoff.armedAt)
        }
        // Its terminate event may already have come and gone while the marker
        // still waited on the staging, so settle now rather than on the next one.
        if becameApplied { settleQuitHandoffs() }
    }

    // MARK: - Staged installer packages

    /// An installer package already downloaded for this row and handed to macOS's
    /// installer. `version` is its display label; `versionSide` identifies the build
    /// it installs, so a newer release invalidates it rather than silently re-opening
    /// a stale installer.
    struct StagedPackage: Sendable, Equatable {
        let version: String
        /// The comparable pair. Everything asking "is this the version on offer"
        /// or "has it landed" uses this. It is copied from the source rather than
        /// rebuilt from `version`, because `version` is marketing-first DISPLAY:
        /// for a `versionIsBuild` source it contains a build string, and putting
        /// that into `marketing` would compare two different namespaces.
        let versionSide: VersionSide
        let url: URL
        let fingerprint: Data?
        /// When the package was handed to macOS's installer. Used to tell a copy
        /// running the OLD code (launched before this) from one the vendor's own
        /// installer relaunched afterwards — see `PackageRestartState`.
        let stagedAt: Date
    }

    /// Restore the persisted staged packages, dropping anything whose file is gone
    /// (`PackageInstaller` sweeps its work directories after a day). Called once at
    /// launch; the per-version check happens later, in `stagedPackage(for:)`, since
    /// it needs the current check results.
    private func loadStagedPackages() {
        var restored: [String: StagedPackage] = [:]
        for (id, fields) in prefs.stagedPackages {
            guard
                let version = fields[Preferences.stagedPackageVersionField],
                let path = fields[Preferences.stagedPackagePathField],
                FileManager.default.fileExists(atPath: path)
            else { continue }
            // Missing on entries staged before the field existed → distant past, so
            // no already-running copy is ever judged "older than the hand-off".
            let stagedAt = fields[Preferences.stagedPackageStagedAtField]
                .flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
                ?? .distantPast
            // New entries persist the source's marketing half explicitly, using
            // an empty string for "the source reported none". A missing field is a
            // pre-migration entry whose `version` historically served as marketing;
            // preserve that comparison rather than invalidating an in-flight pkg.
            let marketing: String?
            if let stored = fields[Preferences.stagedPackageMarketingField] {
                marketing = stored.isEmpty ? nil : stored
            } else {
                marketing = version
            }
            let fingerprint: Data?
            if let stored = fields[Preferences.stagedPackageFingerprintField] {
                guard let decoded = Data(base64Encoded: stored), decoded.count == SHA256.Digest.byteCount
                else { continue }
                fingerprint = decoded
            } else {
                fingerprint = nil
            }
            restored[id] = StagedPackage(
                version: version,
                versionSide: VersionSide(
                    marketing: marketing,
                    build: fields[Preferences.stagedPackageBuildField]),
                url: URL(fileURLWithPath: path), fingerprint: fingerprint, stagedAt: stagedAt)
        }
        stagedPackages = restored
        persistStagedPackages()
    }

    private func recordStagedPackage(_ result: UpdateResult, packageURL: URL, fingerprint: Data?) {
        guard let remote = result.remote, let version = remote.displayVersion else { return }
        stagedPackages[result.id] = StagedPackage(
            version: version, versionSide: remote.versionSide,
            url: packageURL, fingerprint: fingerprint, stagedAt: Date())
        persistStagedPackages()
        Log.install.info("package staged: \(result.app.name, privacy: .public) \(version, privacy: .public) → \(packageURL.lastPathComponent, privacy: .public)")
    }

    private func captureAdGuardInstallerRelaunch(
        _ result: UpdateResult, targetBuild: String?, into capture: AdGuardInstallerRelaunch.Capture
    ) {
        guard prefs.autoRestartAfterUpdate, result.app.bundleID == AdGuardInstallerRelaunch.bundleID
        else { return }
        guard let handoff = AdGuardInstallerRelaunch(
            app: result.app, targetBuild: targetBuild,
            originalPIDs: Set(AppRestarter.runningInstances(of: result.app).map(\.processIdentifier)),
            startedAt: Date()), let log = AdGuardInstallerRelaunch.InstallerLog()
        else { return }

        // Publish before the open yields so a vendor launch during handoff can
        // invalidate this capture even if that process has already exited.
        let id = UUID()
        capture.id = id
        adGuardInstallerWatches.removeValue(forKey: result.id)?.task?.cancel()
        adGuardInstallerWatches[result.id] = AdGuardInstallerWatch(id: id, handoff: handoff, log: log)
    }

    private func forgetAdGuardCapture(_ capture: AdGuardInstallerRelaunch.Capture?, rowID: String) {
        guard let id = capture?.id, let watch = adGuardInstallerWatches[rowID],
              watch.id == id, watch.task == nil
        else { return }
        adGuardInstallerWatches[rowID] = nil
    }

    /// Keep this in memory. An installer left open across a DuoUpdater restart
    /// does not carry a request to open an app in the next session.
    private func watchAdGuardInstaller(
        _ capture: AdGuardInstallerRelaunch.Capture?, rowID: String, package: URL
    ) {
        guard let watchID = capture?.id, let watch = adGuardInstallerWatches[rowID],
              watch.id == watchID else { return }
        let handoff = watch.handoff
        let log = watch.log
        let app = handoff.app
        let task = Task { @MainActor [weak self] in
            var installerClosedAt: ContinuousClock.Instant?
            var installedIdentity: AdGuardInstallerRelaunch.BundleIdentity?
            defer {
                if self?.adGuardInstallerWatches[rowID]?.id == watchID {
                    self?.adGuardInstallerWatches[rowID] = nil
                }
            }
            await handoff.run(
                enabled: { self?.prefs.autoRestartAfterUpdate == true },
                runningPIDs: { Set(AppRestarter.runningInstances(of: app).map(\.processIdentifier)) },
                installed: {
                    installedIdentity = await handoff.installedBundleIdentity(package: package, log: log)
                    return installedIdentity != nil
                },
                pause: {
                    do { try await Task.sleep(for: .seconds(1)) }
                    catch { return false }
                    // The user might leave Installer's confirmation open.
                    // After Installer exits, allow the receipt to settle and
                    // then forget this attempt if there is still no success.
                    let now = ContinuousClock.now
                    if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer")
                        .contains(where: { !$0.isTerminated }) {
                        installerClosedAt = nil
                    } else if installerClosedAt == nil {
                        installerClosedAt = now
                    }
                    return installerClosedAt.map { now - $0 < .seconds(10) } ?? true
                },
                reopen: {
                    guard let identity = await handoff.verifiedBundleIdentity(),
                          identity == installedIdentity,
                          !Task.isCancelled, self?.prefs.autoRestartAfterUpdate == true,
                          self?.adGuardInstallerWatches[rowID]?.id == watchID,
                          AppRestarter.runningInstances(of: app).isEmpty,
                          AdGuardInstallerRelaunch.BundleIdentity(app.path) == identity
                    else { return }
                    self?.adGuardInstallerWatches[rowID] = nil
                    Log.install.notice("AdGuard package finished; reopening after Installer")
                    await AppRestarter.launchApp(app.path, activates: false)
                })
        }
        adGuardInstallerWatches[rowID]?.task = task
    }

    private func stopWatchingAdGuardInstallerIfLaunched(path: URL, pid: pid_t) {
        let matched = adGuardInstallerWatches.filter { _, watch in
            !watch.handoff.originalPIDs.contains(pid)
                && UpdatePolicy.runtimeBundlePath(watch.handoff.app.path)
                    == UpdatePolicy.runtimeBundlePath(path)
        }
        for id in matched.keys {
            adGuardInstallerWatches.removeValue(forKey: id)?.task?.cancel()
        }
    }

    /// The package staged for this row is about to be superseded: a newer one has
    /// been downloaded, has passed the gate, and is one statement away from being
    /// opened. Close the old Installer window so the two don't pile up (a pkg update
    /// waits on the user, so an ignored one stays on screen indefinitely), and only
    /// then delete its download — while the window is open, Installer is still
    /// reading the file.
    ///
    /// Runs *before* the new package is opened, not after: an AX press that lands
    /// while Installer is opening a document reads blank `AXDocument`s at best, and
    /// at worst joins the race a macOS 26.6 Installer died in (`_volumeAppeared:`
    /// messaging a dead object a second after we opened a third package into it).
    ///
    /// Everything here is best-effort. Without Accessibility trust, or when the
    /// window is busy installing, we leave both the window and the file alone and
    /// the 24-hour sweep reclaims the disk.
    private func retireStagedPackage(for id: String) async {
        guard let superseded = stagedPackages[id] else { return }
        guard await InstallerWindowCloser.closeWindow(showing: superseded.url) else { return }
        guard PackageInstaller.discardWorkDirectory(containing: superseded.url) else { return }
        // The download is gone, so nothing may offer to re-open it; the caller
        // records the replacement the moment its open returns.
        if stagedPackages[id]?.url == superseded.url {
            stagedPackages[id] = nil
            persistStagedPackages()
        }
    }

    /// Throw away the package downloaded for this row, at the user's request: the
    /// row goes back to **Update**, and the next install starts from scratch.
    ///
    /// The counterpart to `retireStagedPackage`, and deliberately not the same
    /// function. That one runs on OUR schedule, one statement before a newer
    /// package is opened, so it bails when it can't close the Installer window
    /// first — pulling the file out from under a window Installer is reading
    /// would be worse than leaving both alone. This one runs because someone
    /// asked, and must not leave the row still offering an Install they've said
    /// they don't want: closing the window and reclaiming the disk are both
    /// best-effort (no Accessibility trust, or a window mid-install, and the
    /// 24-hour sweep gets the file instead), but forgetting the entry is not
    /// conditional on either.
    ///
    /// Not offered while `packageRestartPending` holds the entry: there the
    /// package has already LANDED and the entry is what keeps the Restart badge
    /// lit, so discarding it would drop a prompt the user still needs. The
    /// caller gates on `canDiscardStagedPackage`.
    func discardStagedPackage(_ result: UpdateResult) async {
        guard let staged = stagedPackages[result.id] else { return }
        adGuardInstallerWatches.removeValue(forKey: result.id)?.task?.cancel()
        // Reclaiming the disk is conditional on the window actually closing, and
        // that is not belt-and-braces: `discardWorkDirectory` is a recursive
        // delete whose own contract says the caller MUST have confirmed the
        // Installer window is closed, because pulling the file out from under an
        // open window breaks the install in progress. `closeWindow` returns false
        // without Accessibility trust — which is optional in this app, so for a
        // user who never granted it that was the DEFAULT path, not a race — and
        // also when the window is mid-install or a SecurityAgent prompt is up.
        // The row's menu item stays live throughout an install (`packageRestartPending`
        // only fills once the new version has landed), so "mid-install" is
        // reachable by an ordinary click.
        //
        // Leaving the file is the safe half of the trade and costs nothing: the
        // 24-hour sweep reclaims it. Forgetting the entry below stays
        // unconditional — the user asked, and the row must not go on offering an
        // Install they have said they don't want. The error goes with it for the
        // same reason: the user is abandoning the update this row was attempting,
        // and a lingering red error for an attempt they just called off is not
        // informative, it's noise. Nothing else would ever clear it either — the
        // row is `.updateAvailable` by construction here (`stagedPackage(for:)`
        // requires a remote version on offer), and `pruneSettledInstallErrors`
        // only settles `.upToDate` rows — so without this it would survive every
        // rescan until the user starts another install on this row.
        if await InstallerWindowCloser.closeWindow(showing: staged.url) {
            _ = PackageInstaller.discardWorkDirectory(containing: staged.url)
        }
        // Re-check before forgetting anything: closing the window is a detached
        // AX conversation that can take seconds, and this model is @MainActor, so
        // an install already in flight for this row can reach
        // `recordStagedPackage` while we are suspended. Clearing unconditionally
        // would throw away the entry for a package that was just downloaded —
        // the row would fall back to "Update" and pull the same hundreds of
        // megabytes again, which is the exact waste staging exists to prevent —
        // and would wipe that install's progress note on the way past. Same
        // re-check, for the same reason, as `retireStagedPackage` above.
        guard stagedPackages[result.id]?.url == staged.url else {
            // Said out loud rather than returning in silence: from the user's
            // side their Discard did nothing and the row still offers Install,
            // and without this line there is no way to tell that from a bug.
            Log.install.info("package discard superseded mid-close: \(result.app.name, privacy: .public) — a newer package was staged while the Installer window was closing, and it is kept")
            return
        }
        stagedPackages[result.id] = nil
        persistStagedPackages()
        installNotes[result.id] = nil
        inFlightNotes[result.id] = nil
        installErrors[result.id] = nil
        Log.install.info("package discarded by user: \(result.app.name, privacy: .public) \(staged.version, privacy: .public)")
    }

    /// Whether the row should offer to discard its downloaded package: there is
    /// one, it is still the version on offer, and it isn't the entry holding a
    /// pending Restart open (see `discardStagedPackage`).
    func canDiscardStagedPackage(_ result: UpdateResult) -> Bool {
        stagedPackage(for: result) != nil && !packageRestartPending.contains(result.id)
    }

    /// One line for the row saying what the prominent **Install** button will
    /// actually do — which until now was stated only in a `.help()` tooltip.
    ///
    /// The button reads like the start of the operation; the operation has in
    /// fact half happened, and two people in a row read the row as stuck and
    /// closed the installer expecting the update to restart. Nothing was broken
    /// either time. Saying it on the row is the fix.
    func stagedPackageNote(for result: UpdateResult) -> String? {
        guard let staged = stagedPackage(for: result) else { return nil }
        // Not under a Relaunch. The app's own updater has an update parked on its
        // quit, the row offers Relaunch rather than Install, and a line telling the
        // user to press Install points at a button that is not there — one that
        // would collide with that updater if it were. Reachable on a pkg-route app
        // whose Sparkle installs as root (Tailscale): a package we downloaded and
        // the user cancelled, then the app arms its own update. Asked only once a
        // package is known to exist, so the ladder runs for those rows alone.
        if case .relaunchToApplyStaged = rowState(for: result) { return nil }
        if result.remote?.vendorInstallerApp != nil {
            return installerHandoffHelp(for: result, stagedFileName: staged.url.lastPathComponent)
        }
        if canUsePackageHelper(result) {
            return String(localized: "Download and install \(result.app.name) \(staged.version)")
        }
        if result.remote?.homebrewManualInstaller != nil {
            return String(localized: "\(staged.version) is prepared — Install verifies and opens its installer. Finish the update there.")
        }
        return String(localized: "\(staged.version) is downloaded — Install re-opens it in macOS’s installer, nothing is downloaded again.")
    }

    private func persistStagedPackages() {
        prefs.setStagedPackages(stagedPackages.mapValues {
            var fields = [
                Preferences.stagedPackageVersionField: $0.version,
                Preferences.stagedPackagePathField: $0.url.path,
                Preferences.stagedPackageStagedAtField:
                    String($0.stagedAt.timeIntervalSince1970),
                // Presence distinguishes a new entry whose source has no
                // marketing version (empty) from a legacy entry (missing).
                Preferences.stagedPackageMarketingField:
                    $0.versionSide.marketing ?? "",
            ]
            fields[Preferences.stagedPackageBuildField] = $0.versionSide.build
            fields[Preferences.stagedPackageFingerprintField] = $0.fingerprint?.base64EncodedString()
            return fields
        })
    }

    /// The downloaded package for this row, if it's still usable: the file is on disk,
    /// it installs exactly the version currently on offer, AND that version has not
    /// already landed. A newer release makes the old package wrong, not merely stale,
    /// so the row falls back to "Update"; a landed one would otherwise keep telling an
    /// up-to-date row that Install re-opens the package it just installed, because the
    /// entry deliberately outlives the install. Both halves live in
    /// `StagedPackageReuse`, which spells out why.
    func stagedPackage(for result: UpdateResult) -> StagedPackage? {
        guard
            let staged = stagedPackages[result.id],
            // Pairs, not marketing strings: a stale package from an earlier build
            // of a frozen-marketing app compared equal to the current offer and was
            // re-opened as if it installed it.
            StagedPackageReuse.isReusable(
                staged: staged.versionSide, offered: result.remote?.versionSide,
                onDisk: result.app.versionSide,
                buildIsDerived: AppScanner.buildVersionIsOverridden(bundleID: result.app.bundleID)),
            FileManager.default.fileExists(atPath: staged.url.path)
        else { return nil }
        return staged
    }

    /// Drop staged packages that are no longer usable — the file was swept, or the
    /// row moved on (installed, or a newer version now on offer). Runs with the
    /// other post-rescan bookkeeping so a swept package doesn't leave an "Install"
    /// button that can't do anything.
    private func pruneStagedPackages() {
        guard !stagedPackages.isEmpty else { return }
        // The rules are `StagedPackagePrune` in Core, which shares its "has this
        // landed" test with `PackageRestartState` rather than keeping a second
        // copy of the expression here.
        let keep = StagedPackagePrune.keep(
            staged: stagedPackages.mapValues {
                StagedPackageFacts(versionSide: $0.versionSide, stagedAt: $0.stagedAt)
            },
            onDisk: Dictionary(results.map { ($0.id, $0.app) }, uniquingKeysWith: { a, _ in a }),
            offered: Dictionary(
                // `!side.isEmpty` is defensive, not required: `VersionComparator
                // .isSame` returns false when there is nothing comparable, so an
                // empty side reaches the same answer either way. Kept because it
                // says what an empty side means here; do not read it as a
                // precondition Core relies on.
                results.compactMap { r -> (String, VersionSide)? in
                    guard let side = r.remote?.versionSide, !side.isEmpty else { return nil }
                    return (r.id, side)
                },
                uniquingKeysWith: { a, _ in a }),
            pending: packageRestartPending,
            downloadExists: { [stagedPackages] id in
                guard let url = stagedPackages[id]?.url else { return false }
                return FileManager.default.fileExists(atPath: url.path)
            })

        guard keep.count != stagedPackages.count else { return }
        stagedPackages = stagedPackages.filter { keep.contains($0.key) }
        persistStagedPackages()
    }

    /// Resume a package row. An available helper uses the normal install job so
    /// its source recheck, locks, backup and post-install bookkeeping all apply.
    /// Without the helper, re-open the existing download in macOS Installer.
    func openStagedPackage(_ result: UpdateResult) async {
        guard let staged = stagedPackage(for: result) else {
            // Swept since the row last asked. Forget it now, as the next
            // `pruneStagedPackages` would (it keeps a pending entry whatever its
            // file): the row's route is memoised (`memoisedRoute`) and does not
            // watch the disk, so without this write its Install would stay, and
            // do nothing, until something else the route reads changed.
            if let entry = stagedPackages[result.id], !packageRestartPending.contains(result.id),
               !FileManager.default.fileExists(atPath: entry.url.path) {
                stagedPackages[result.id] = nil
                persistStagedPackages()
            }
            return
        }
        await refreshHelperStatus(checkPackage: true)
        if canUsePackageHelper(result) || result.remote?.homebrewManualInstaller != nil {
            // Staged entries from earlier versions pin a version and a path,
            // not the original download proof. Reacquire through the normal
            // source gates before giving root a protected copy.
            await install(result)
            return
        }
        installErrors[result.id] = nil
        do {
            if let installer = result.remote?.vendorInstallerApp {
                guard let fingerprint = staged.fingerprint else {
                    stagedPackages[result.id] = nil
                    persistStagedPackages()
                    return
                }
                try await installer.open(staged.url, result: result, expectedProof: fingerprint)
            } else {
                let capture = AdGuardInstallerRelaunch.Capture()
                defer { forgetAdGuardCapture(capture, rowID: result.id) }
                try await packageInstaller.reopen(
                    package: staged.url, installedApp: result.app.path, expectedFingerprint: staged.fingerprint,
                    beforeOpen: {
                        await self.captureAdGuardInstallerRelaunch(
                            result, targetBuild: staged.versionSide.build, into: capture)
                    })
                watchAdGuardInstaller(capture, rowID: result.id, package: staged.url)
            }
            let note = String(localized: "Opened the installer for \(result.app.name) \(staged.version) — finish it there.")
            installNotes[result.id] = note
            inFlightNotes[result.id] = note
            Log.install.info("package re-opened: \(result.app.name, privacy: .public) \(staged.version, privacy: .public)")
        } catch {
            // The local copy is unusable (swept, truncated, or it no longer passes the
            // signature gate). Forget it so the row goes back to a clean "Update".
            stagedPackages[result.id] = nil
            persistStagedPackages()
            installErrors[result.id] = error.localizedDescription
            Log.install.error("package re-open failed: \(result.app.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A staged self-update worth announcing: the staged build is the latest *and*
    /// the user hasn't hidden the app or that version. `actionableStaged` answers
    /// only the first half — see `nudgeableStaged` for why the second half has to
    /// be applied here.
    private func nudgeableStaged(_ result: UpdateResult) -> StagedSelfUpdate? {
        UpdatePolicy.nudgeableStaged(
            result,
            staged: pendingSelfUpdate[result.id],
            isIgnored: prefs.isIgnored(result.app),
            isVersionSkipped: { prefs.isVersionSkipped(result.app, version: $0) })
    }

    /// Announce staged relaunches — once per (app, staged build), not once per
    /// staging pass.
    ///
    /// This used to be a timer that re-posted a banner for every staged build every
    /// five minutes, for as long as it stayed staged. The stable notification
    /// identifier kept Notification Center to one entry per app, but each repost
    /// still alerted, so an app the user wasn't ready to relaunch nagged twelve
    /// times an hour and never stopped. The ledger replaces the repetition with a
    /// persisted (app → announced version) pair, so the reminder resurfaces exactly
    /// when there is something new to say: a *different* build gets staged. See
    /// `StagedNudgeLedger` for why the key is the version rather than the app.
    ///
    /// Runs from `computeSelfUpdateStaging`, which is the only place
    /// `pendingSelfUpdate` changes, so every path that can newly stage something
    /// (scheduled check, manual refresh, post-install rescan) announces it.
    private func notifyStagedRelaunches() {
        guard prefs.notifyOnUpdates else { return }
        var ledger = StagedNudgeLedger(prefs.notifiedStagedVersions)
        // Guard against an empty/partial pass wiping the ledger before a real scan
        // has populated `results` — that would re-announce everything already staged.
        if !results.isEmpty {
            ledger.prune(liveKeys: Set(results.map { prefs.key(for: $0.app) }))
        }
        for result in results {
            // Only nudge "relaunch to apply X" when X is actually the latest — a
            // staged build that trails a newer release goes through the normal
            // updates-available path instead — and only when the user hasn't
            // ignored the app or skipped that version.
            guard let staged = nudgeableStaged(result) else { continue }
            let key = prefs.key(for: result.app)
            // `buildIdentity`, NOT `staged.version`: the latter is a marketing
            // string an app may leave unchanged across many builds, and keying the
            // ledger on it announces the first of them and silently swallows every
            // one after — Amp shipped ten builds as "1.0" in a day. See
            // `StagedSelfUpdate.buildIdentity`. Entries persisted by an older build
            // hold a marketing version, so the first pass after this ships may
            // re-announce one staged build per app; it self-heals on that write.
            guard ledger.isNew(key: key, version: staged.buildIdentity) else { continue }
            ledger.record(key: key, version: staged.buildIdentity)
            Log.app.info("notify: \(result.app.name, privacy: .public) staged \(staged.version, privacy: .public) — relaunch nudge")
            UpdateNotifier.selfDownloaded(
                app: result.app.name, version: result.stagedRelaunchLine(staged).to, appID: result.id)
        }
        // Only on a real change: this runs on every local rescan (the directory
        // watcher and its 180s backstop), and the neighbouring bookkeeping passes
        // guard their writes the same way.
        if ledger.entries != prefs.notifiedStagedVersions {
            prefs.setNotifiedStagedVersions(ledger.entries)
        }
    }

    /// Withdraw a "relaunch to apply it" nudge: the delivered banner AND the ledger
    /// entry that suppresses a repeat, together — so un-hiding the app can announce
    /// the staged build again instead of being silenced by the record of a banner
    /// that no longer exists.
    ///
    /// Exactly one caller, deliberately: ignoring an app. That is the one place where
    /// the row stops being announceable because the *user* said so, where the hiding
    /// is keyed on the app rather than on a version string, and where the undo
    /// (`toggleIgnore`'s other branch) re-announces synchronously.
    ///
    /// The other places that clear this banner keep their entry, each for its own
    /// reason: the staging sweep in `computeSelfUpdateStaging` (a blind staging read
    /// must not be able to re-announce) and `skipThisVersion` (the skip gate matches
    /// version strings exactly, so the entry covers a mismatch). Hiding an app from
    /// the CLI — `duo ignore` / `duo skip`, which arrive through `Preferences`'s KVO
    /// reload — keeps its entry too: un-hiding then brings back the row and the
    /// badge without a banner, which is the quiet direction to be wrong in.
    private func withdrawStagedNudge(_ result: UpdateResult) {
        UpdateNotifier.clearSelfDownloaded(appID: result.id)
        var ledger = StagedNudgeLedger(prefs.notifiedStagedVersions)
        ledger.forget(key: prefs.key(for: result.app))
        if ledger.entries != prefs.notifiedStagedVersions {
            prefs.setNotifiedStagedVersions(ledger.entries)
        }
    }

    /// Relaunch the app named by a notification's Relaunch action.
    ///
    /// A delivered banner can outlive the condition that posted it: between the
    /// nudge and the tap the user may have applied the update another way (the
    /// app's own "Relaunch to update", a manual quit/reopen) or updated it
    /// manually. Acting on that stale banner would needlessly quit a now-current
    /// app. So we re-read disk first (`refreshLocal` recomputes `pendingSelfUpdate`
    /// and `needsRestart` from the fresh on-disk version, and clears the banner if
    /// it's been applied), then only restart if it's *still* pending.
    func restart(byID id: String) async {
        await refreshLocal(unattended: false)
        guard let result = results.first(where: { $0.id == id }) else {
            UpdateNotifier.clearSelfDownloaded(appID: id)  // gone from the scan — drop the banner
            return
        }
        if actionableStaged(result) != nil {
            await relaunchStagedUpdate(result)   // staged IS latest: let ShipIt apply it
        } else if needsRestart.contains(id) {
            await restart(result)                // our/brew install: we reopen
        } else {
            // No longer actionable — applied since the banner was posted, or a newer
            // release now makes the staged build trail (handled via the Update path).
            // Either way clear the stale banner and don't relaunch to an old build.
            UpdateNotifier.clearSelfDownloaded(appID: id)
            Log.app.info("restart(byID): \(result.app.name, privacy: .public) no longer actionable-staged — stale banner cleared")
        }
    }

    /// Map of symlink-resolved bundle path → the build version each running app
    /// launched with, parsed from `lsappinfo list` (one call for all running apps).
    ///
    /// Keyed by *path*, not bundle id, on purpose: channel siblings like Android
    /// Studio Preview and Stable share one bundle id (`com.google.android.studio`),
    /// so a bundle-id map would let a *non-running* Preview inherit the running
    /// Stable's version — and since Preview's build is higher, falsely flag Preview
    /// as needing a restart, then strand the Restart click trying to quit Stable.
    ///
    /// Runs entirely off the main actor: `lsappinfo` talks to `coreservicesd`
    /// and can be slow or hang — most acutely right after we terminate and
    /// relaunch a batch of apps during an install. Blocking `@MainActor` here
    /// froze the whole UI (spin report) and stranded the half-restarted app.
    nonisolated private static func runningBuildVersions() async -> [String: String] {
        // Awaited through `ChildProcess`, so no thread waits for as long as
        // `coreservicesd` takes. stderr is discarded, and drained, so it cannot
        // fill and wedge the stdout read.
        //
        // Timeout backstop so a wedged lsappinfo can't hang us indefinitely:
        // SIGTERM at 5 s, SIGKILL at 8 s if it's ignored.
        //
        // Runs to completion if the caller is cancelled, though it is only a read.
        // `restartRecheckTask` is cancelled by the next launch/quit event, and the
        // cancelled pass carries on with whatever this returns: an empty map would
        // clear every Restart badge and write the marketing-version history
        // without the running builds, and the replacement pass then returns early
        // on the emptied set. The Dispatch hop this replaced could not be
        // cancelled, so the old pass always wrote real data.
        guard let outcome = try? await ChildProcess.run(
            "/usr/bin/lsappinfo", ["list"],
            standardError: .discard,
            deadline: .init(terminateAfter: .seconds(5), killAfter: .seconds(8)),
            onCancel: .runToCompletion),
              let text = String(data: outcome.standardOutput, encoding: .utf8)
        else { return [:] }

        // What the text MEANS — including skipping `(exited-with-subordinates)`
        // tombstones LaunchServices keeps for an app whose own process quit but
        // left a spawned helper/daemon running (#473) — is a pure function in
        // Core (`LSAppInfoParser`), so it can be asserted against fixed text
        // instead of a live process list. This function only owns invoking the
        // tool and its timeout/kill backstop.
        return LSAppInfoParser.runningBuildVersions(from: text)
    }

    /// Take down a note one of the restart paths wrote — and only if it is still
    /// the text on screen. Shared by the two stores that follow the discipline
    /// `restartHoldBackNotes` documents: if someone replaced the note in between
    /// (`backupCurrent`'s "applied without a rollback point", say), theirs stands.
    private func retractRestartNote(_ id: String, from store: inout [String: String]) {
        guard let mine = store.removeValue(forKey: id), installNotes[id] == mine else { return }
        installNotes[id] = nil
    }

    /// The note for a Relaunch that found the app held at macOS's first-open
    /// prompt (`.awaitingOpenConfirmation`, both paths). Hedged as `duo
    /// restart`'s line is: a launch slower than the re-check reads the same.
    static func awaitingOpenConfirmationNote(_ name: String) -> String {
        String(localized: "\(name) hasn’t finished opening. If macOS is asking whether to open it, click Open, then click Relaunch again. Nothing was changed.")
    }

    /// Put up `awaitingOpenConfirmationNote` and keep it only while it is true.
    ///
    /// Written into `restartWontQuitNotes`, so everything that retracts the
    /// "didn't quit" note retracts this one too (the next Relaunch click, a
    /// rollback, an install). On top of that it goes once every instance has
    /// finished launching — the user clicked Open — or none is left (Cancel):
    /// checked on each workspace launch/terminate event
    /// (`handleRunningAppsChange`) and, because it is not verified that the
    /// launch event fires again when a held app is let through, by a 1 s poll
    /// for up to `StagedRelaunch.quitHandoffMaxAge`.
    private func showAwaitingOpenConfirmation(_ result: UpdateResult) {
        let note = Self.awaitingOpenConfirmationNote(result.app.name)
        installNotes[result.id] = note
        restartWontQuitNotes[result.id] = note
        openPromptNoteApps[result.id] = result.app
        let id = result.id
        Task { @MainActor [weak self] in
            for _ in 0..<Int(StagedRelaunch.quitHandoffMaxAge) {
                // cancel-ok: an unstructured poll nobody cancels; it ends when the note goes.
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.openPromptNoteApps[id] != nil else { return }
                self.settleOpenPromptNotes()
            }
        }
    }

    /// Retract each `showAwaitingOpenConfirmation` note whose app has finished
    /// launching or quit; forget one somebody else already took down.
    private func settleOpenPromptNotes() {
        for (id, app) in openPromptNoteApps {
            guard restartWontQuitNotes[id] == Self.awaitingOpenConfirmationNote(app.name) else {
                openPromptNoteApps[id] = nil
                continue
            }
            guard AppRestarter.runningInstances(of: app).allSatisfy(\.isFinishedLaunching) else { continue }
            openPromptNoteApps[id] = nil
            retractRestartNote(id, from: &restartWontQuitNotes)
        }
    }

    /// Quit the stale running instance and relaunch it so the new version takes
    /// effect. Graceful only — if it won't quit (unsaved work), we leave it and
    /// keep the Restart prompt for the user to retry. An app that isn't running
    /// at all never reaches here — it has no `needsRestart` entry (the swap is
    /// already fully in effect on disk), so updating it never starts it up.
    ///
    /// The quit/wait/relaunch mechanism itself lives in `AppRestarter` (shared
    /// with `duo restart`); this keeps only the UI-facing state around it — the
    /// in-flight spinner and the badge that clears once it's done.
    func restart(_ result: UpdateResult) async {
        guard let bundleID = result.app.bundleID else { return }
        // Block re-entry and show the in-flight spinner (the `relaunching`
        // indicator replaces the button): the quit→wait→reopen takes a beat, and
        // without feedback the click reads as "nothing happened" even though it
        // worked. A second click would otherwise fire a second quit.
        guard !relaunching.contains(result.id) else { return }
        // Not while an install or rollback may be replacing the bundle: this quits
        // and reopens the app, mid-swap. Reachable from the row — a row waiting on
        // Update All's restart ranks `.pendingBatchRestart` above `.installing`,
        // so "Relaunch now" stays up during a rollback — and from a banner tap and
        // Update All's own restart loop. The install's auto-restart runs after its
        // bundle change has ended, so it is not refused here.
        if refuseWhileBundleChanges(result, logPrefix: "restart") { return }
        relaunching.insert(result.id)
        relayRelaunchHolds.remove(result.id)  // ours now, not a relay's
        pinRowOrder()
        defer {
            relaunching.remove(result.id)
            releaseRowOrder()
            // A `.stillRunning` bail armed a hand-off; a quit that landed while
            // this row was still `relaunching` was skipped by the settle, as in
            // `relaunchStagedUpdate`.
            if quitHandoffs[result.id] != nil { settleQuitHandoffs() }
        }
        Log.app.info("restart: \(result.app.name, privacy: .public) [\(bundleID, privacy: .public)]")
        // Sampled before the quit — once the instances are gone, so is the answer —
        // so a hand-off armed below can put the app back where it was. `AppRestarter`
        // samples this itself for the quit it completes; this copy is only for the
        // quit it gives up on.
        let wasFrontmost = AppRestarter.isFrontmost(AppRestarter.runningInstances(of: result.app))
        // A fresh attempt supersedes whatever a previous bail left armed. This has
        // to happen BEFORE the standoff below can return: a stale marker left by
        // an earlier bail fires on the very quit the hold-back note asks the user
        // to perform, relaunching the app straight into the installer we were
        // trying not to disturb.
        quitHandoffs[result.id] = nil
        // …and supersedes what that bail put on screen. The note names a quit the
        // user was asked to unblock; this click IS them coming back to it, so it
        // must not still be sitting there while the retry runs.
        retractRestartNote(result.id, from: &restartWontQuitNotes)
        // Is anyone else waiting for this app to quit? Sparkle parks an installer
        // on exactly that signal, so a restart meant to put OUR build into effect
        // can instead apply THEIRS — see `RestartStandoff` for the timeline. Only
        // a staged build that differs from what is on disk is a problem; matching
        // builds make whoever writes second harmless. The `hasSparkleUpdater`
        // guard keeps every other app off the filesystem work entirely.
        // One LaunchServices query for both readings below.
        let parked = result.app.hasSparkleUpdater
            ? SelfUpdaterStaging.liveParkedSparkleInstallers() : []
        let staged = result.app.hasSparkleUpdater
            ? SelfUpdaterStaging.sparkleStagedBundle(
                for: result.app, parkedInstallerBundleURLs: parked) : nil
        // Parked, but staged where we cannot read — the root-installer case. With
        // no version to agree on, the standoff holds back (its bias, and the
        // collision measured on Tailscale is exactly a quit landing on it).
        let armed = staged == nil && result.app.hasSparkleUpdater
            && SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging(
                for: result.app, parkedInstallerBundleURLs: parked)
        // Both fields off the same read of the bundle as it stands NOW. The batch
        // path calls this with a `result` snapshotted before any install ran, so
        // anything taken from `result.app` here is a version or two behind.
        let onDisk = Self.readBundleVersions(result.app.path)
        let heldBackNote: String?
        switch RestartStandoff.decide(
            staged: staged,
            onDiskShortVersion: onDisk.short,
            onDiskBuildVersion: onDisk.build,
            armedWithUnreadableStaging: armed) {
        case .proceed:
            heldBackNote = nil
        case .holdBack(let stagedVersion):
            Log.app.notice(
                "restart held back: \(result.app.name, privacy: .public) — its own updater has \(stagedVersion, privacy: .public) staged and is waiting for the quit")
            // Deliberately says "the version on disk" rather than "the version
            // just installed": this is also reached from the Restart button on a
            // row that updated itself, where we installed nothing.
            heldBackNote = String(localized: "\(result.app.name) has its own update (\(stagedVersion)) downloaded and waiting for the app to quit. Relaunching from here would install that one over the version now on disk, so it wasn't relaunched — quit \(result.app.name) yourself when you're ready to take theirs.")
        case .holdBackVersionUnknown:
            Log.app.notice(
                "restart held back: \(result.app.name, privacy: .public) — its own updater has an update staged (version unreadable) and is waiting for the quit")
            heldBackNote = String(localized: "\(result.app.name) has its own update downloaded and waiting for the app to quit. Relaunching from here would install that one over the version now on disk, so it wasn't relaunched — quit \(result.app.name) yourself when you're ready to take theirs.")
        }
        if let note = heldBackNote {
            installNotes[result.id] = note
            restartHoldBackNotes[result.id] = note
            // Deliberately NOT registered in `inFlightNotes`. A row offering a
            // restart has the new build on disk already, so its verdict is
            // normally `.upToDate` the whole time this note is up — the settle
            // rule would take the explanation down on the next rescan while the
            // standoff it describes had not changed at all. The condition that
            // actually ends this one is the staged build going away, and the only
            // reading of that we trust is the one three lines above, taken fresh
            // off the bundle. So this note keeps its own retraction and nothing
            // guesses on its behalf.
            return
        }
        // The standoff is over (or never existed): retract our own explanation if
        // it is still the one showing, and nothing else. If someone replaced the
        // note in between — `backupCurrent`'s "no rollback point", say — theirs
        // stands.
        retractRestartNote(result.id, from: &restartHoldBackNotes)
        // For the recheck after the relaunch (`RelaunchRecheck`), both taken while
        // the app still runs: the bundle we mean to put into effect, and any
        // installer parked on this quit — found now or not at all.
        let beforeQuit = RelaunchRecheck.read(result.app.path)
        let installerAtQuit = await ParkedInstallerProbe.find(
            for: result.app, staged: pendingSelfUpdate[result.id], system: Self.recheckInstallerSystem)
        switch await AppRestarter.restart(result.app) {
        case .noBundleID, .notRunning:
            needsRestart.remove(result.id)
            pendingBatchRestart[result.id] = nil
            settlePackageRestart(result.id)
        case .stillRunning(let holdup):
            // Still up (likely a save prompt) — leave the badge, and hand the quit
            // off to the terminate observer. The new build is already on disk (the
            // install finished long before this), so the only thing left is the
            // quit: if the user answers that prompt in the next few minutes we
            // relaunch then, instead of leaving them with an app that quietly
            // stayed closed and a badge that cleared itself on the way out.
            quitHandoffs[result.id] = QuitHandoff(
                result: result, landing: .applied,
                // Re-sample, the way the staged path does: `wasFrontmost` was taken
                // with our own popover in front (the user had just clicked Restart in
                // it), so on its own it says "background" for every menu-initiated
                // restart. By now the app is holding its quit dialog up, which usually
                // means it holds the front spot — and that is where it should return.
                activates: wasFrontmost
                    || AppRestarter.isFrontmost(AppRestarter.runningInstances(of: result.app)),
                armedAt: Date(),
                recheckFrom: beforeQuit, recheckInstaller: installerAtQuit)
            Log.app.notice("relaunch-handoff: armed for \(result.app.name, privacy: .public) (won't quit — relaunch if it does)")
            // Say so. Without this the row is indistinguishable from a click that
            // did nothing: 30 seconds of spinner, then the same button back. The
            // sentence has to send the user to the app rather than back to this
            // button, because nothing here can clear the thing that is blocking
            // the quit — AppKit refuses to honour it while a modal window or sheet
            // is up, and that window is the app's, not ours. "A window waiting for
            // you" rather than "unsaved work": the case in hand was Eudic's login
            // sheet, which has nothing to save. With no window of its own on
            // screen there is nothing to switch to: it declined the quit and kept
            // running in the menu bar (Witsy 3.5.1, 2026-10-26), so send the user
            // to its menu instead (`QuitHoldup`, `duo restart`'s line too).
            let note = holdup == .nothingOnScreen
                ? String(localized: "\(result.app.name) didn’t quit, and no window of it is on screen — it may keep running in the menu bar. Quit it from its menu there, or click Relaunch again. Nothing was changed and the new version is already installed.")
                : String(localized: "\(result.app.name) didn’t quit — it has a window waiting for you (a save prompt, a sign-in sheet, a dialog). Switch to it, deal with that window, then quit it or click Relaunch again. Nothing was changed and the new version is already installed.")
            installNotes[result.id] = note
            restartWontQuitNotes[result.id] = note
        case .awaitingOpenConfirmation:
            // Held at macOS's first-open prompt, likely: nothing was quit. Keep
            // the badge and arm no hand-off — once the user clicks Open the app
            // launches normally, and a hand-off would only fire if it quit, which
            // here means the user chose Cancel at that prompt and does not want
            // it reopened. The note goes once the app has finished launching
            // (`showAwaitingOpenConfirmation`).
            showAwaitingOpenConfirmation(result)
        case .relaunched(let relaunched):
            needsRestart.remove(result.id)
            pendingBatchRestart[result.id] = nil
            runningVersionByID[result.id] = nil
            settlePackageRestart(result.id)
            Log.app.info("restart: \(result.app.name, privacy: .public) relaunched=\(relaunched, privacy: .public)")
            if relaunched {
                // `onDisk.short`, not `result.app.shortVersion`: the batch path
                // hands this function a row snapshotted before any install ran,
                // so the snapshot names the version we just replaced.
                UpdateNotifier.restarted(
                    app: result.app.name, version: onDisk.short ?? result.app.shortVersion,
                    appID: result.app.bundleID)
            }
            // Whether or not the reopen worked, the quit happened, and the quit is
            // what a parked installer acts on.
            scheduleRelaunchRecheck(result, expected: beforeQuit, installer: installerAtQuit)
        case .nestedOnly(let relaunched):
            // The app itself was never running — only a stranded nested app (e.g.
            // Surge's Dashboard) needed clearing — so the update still applies the
            // moment the app is next opened by hand. Clear the same state
            // `.relaunched` does, but never post `.restarted`: the app is not
            // running, so "Now running X" would be a false notification.
            needsRestart.remove(result.id)
            pendingBatchRestart[result.id] = nil
            runningVersionByID[result.id] = nil
            settlePackageRestart(result.id)
            Log.app.info("restart: \(result.app.name, privacy: .public) was not running itself — nested app(s) cleared, relaunched=\(relaunched, privacy: .public)")
        }
    }

    /// Watch the bundle for a minute after `restart` relaunched it, and say so on
    /// the row if the app's own updater put an older build back over ours — the
    /// ChatGPT/Sparkle collision in `RelaunchRecheck`'s doc, which `RestartStandoff`
    /// cannot see when the installer only appears after the quit (Sparkle 1).
    /// Nothing is reinstalled: a second install would only race the same updater.
    /// A newer restart, install or rollback of the row cancels the watch
    /// (`beginBundleChange`), so a rollback is never reported as a revert; a
    /// restore or install by another process (`duo backups restore`) ends it
    /// silently through the install lock (`RelaunchRecheck.System`).
    ///
    /// Reached also for rows we did not install — a self-updated row's Restart,
    /// Update All restarting a target whose install failed — so the note names
    /// "the version that was on disk before the restart", never "the version
    /// just installed". It names the app's own updater only when Core found
    /// evidence for it (`byOwnUpdater`).
    private func scheduleRelaunchRecheck(
        _ result: UpdateResult, expected: RelaunchRecheck.Reading?, installer: ParkedInstallerProbe?
    ) {
        relaunchRechecks.removeValue(forKey: result.id)?.cancel()
        guard let expected else { return }
        let app = result.app
        let id = result.id
        relaunchRechecks[id] = Task { [weak self] in
            let verdict = await RelaunchRecheck.watch(
                expected: expected, installer: installer,
                system: .live(bundle: app.path, installer: Self.recheckInstallerSystem))
            guard let self, !Task.isCancelled else { return }
            let ours = expected.side.text(withBuild: true)
            switch verdict {
            case .held:
                Log.app.notice("relaunch recheck: \(app.name, privacy: .public) held \(ours, privacy: .public)")
            case .unknown:
                Log.app.notice("relaunch recheck: \(app.name, privacy: .public) — no verdict for \(ours, privacy: .public) within the window (installer still running, bundle unreadable, or another process held the install lock)")
            case .reverted(let theirs, let swapped, let byOwnUpdater):
                let version = theirs.text(withBuild: true)
                Log.app.notice("relaunch recheck: \(app.name, privacy: .public) went back from \(ours, privacy: .public) to \(version, privacy: .public) after the relaunch (bundle swapped=\(swapped, privacy: .public), own updater=\(byOwnUpdater, privacy: .public)) — not reinstalling")
                let note = byOwnUpdater
                    ? String(localized: "\(app.name)’s own updater replaced the version that was on disk before the restart with \(version). DuoUpdater won’t reinstall over it automatically — click Update if you want the newer version back.")
                    : String(localized: "\(app.name) is back on \(version) after the restart — something replaced the version that was on disk before it. DuoUpdater won’t reinstall over it automatically; click Update to get \(ours) again.")
                // Covers, not replaces, what the row was showing — `BusyNote`'s
                // rule, including a repeat over our own earlier revert note.
                let busy: BusyNote
                if let mine = relaunchRevertNotes[id]?.busy, installNotes[id] == mine.text {
                    busy = BusyNote(
                        text: note, prior: mine.prior,
                        priorOwned: mine.priorOwned, priorInFlight: mine.priorInFlight)
                } else {
                    let prior = installNotes[id]
                    busy = BusyNote(
                        text: note, prior: prior,
                        priorOwned: prior.map { ownsNote(id, $0) } ?? false,
                        priorInFlight: prior != nil && inFlightNotes[id] == prior)
                }
                relaunchRevertNotes[id] = RelaunchRevertNote(busy: busy, expected: expected, bundle: app.path)
                installNotes[id] = note
                inFlightNotes[id] = note
                // Deferred first: `refreshLocal` returns without a trace during a
                // check round or an install, and then nothing re-reads this row
                // until the 180 s backstop. The flag is drained when either ends
                // (`drainDeferredLocalRescan`); a rescan that does run clears it.
                localRescanDeferred = true
                await refreshLocal(unattended: true)
            }
        }
    }

    /// The installer probe for the restart path and its recheck: every
    /// `launchctl` call cut off at the deadline `runningBuildVersions` gives
    /// `lsappinfo` (SIGTERM 5 s, SIGKILL 8 s), because `restart` now waits on it
    /// before every quit. A timeout reads as no installer seen. The staged
    /// Relaunch keeps `.live`.
    nonisolated private static let recheckInstallerSystem = ParkedInstallerProbe.System.live(
        launchctlDeadline: .init(terminateAfter: .seconds(5), killAfter: .seconds(8)))

    /// Apply a self-updater-staged build (the ShipIt "Relaunch to update" state).
    ///
    /// Crucially different from `restart`: for a swap-on-quit updater we must
    /// **not** reopen the app before the swap has landed. Those swap the bundle
    /// after the quit, and a reopen from us races that. For ShipIt it failed
    /// outright: `restart`'s immediate `NSWorkspace.open` put the app back up
    /// and ShipIt — a Squirrel.Mac build with the running-instances check —
    /// aborted with "App Still Running Error" every time (the bug behind
    /// "Relaunch did nothing, then the row flipped to Update"). Sparkle 2 waits
    /// only on the instance it registered (`StagedUpdater`), so a reopen there
    /// would leave the old build running while its swap goes ahead — read from
    /// Sparkle's source, not observed. UNVERIFIED: what an older Squirrel build
    /// without the running-instances check does on a reopen.
    ///
    /// So here we quit, poll disk to confirm the swap landed, and do not reopen
    /// while waiting. The updater may relaunch the app itself, but not always (a
    /// ShipIt staged with `launchAfterInstallation=false` does not), so when the
    /// wait ends — landed or timed out — the app is reopened here if it is still
    /// closed. Not after a reappearance: it was just seen running. Spotify is the
    /// exception to that order: its updater applies on the next launch, so this
    /// reopens it right after the quit (`StagedApplyTrigger.launch`).
    ///
    /// We never optimistically clear the staged flag: the trailing `refreshLocal` re-derives it from the real on-disk
    /// version, so a swap that didn't land stays "Relaunch" instead of falling back
    /// to our (colliding) Update.
    func relaunchStagedUpdate(_ result: UpdateResult) async {
        guard result.app.bundleID != nil else { return }
        // Block re-entry: a slow swap must not be re-triggered by repeated clicks.
        guard !relaunching.contains(result.id) else {
            Log.app.notice("relaunch-staged: \(result.app.name, privacy: .public) already in flight — ignoring repeat")
            return
        }
        // Nor while an install or rollback may be replacing the bundle. A banner
        // tap (`restart(byID:)`) and the Update All flush reach here directly, and
        // a Relaunch would copy a bundle the other operation is replacing, then
        // quit the app so its updater swaps over that operation's result. The
        // reverse is `canRollback`. Not on `installing` alone: a check-only stage
        // (Check Again) holds it too, and the Relaunch is safe then.
        if refuseWhileBundleChanges(result, logPrefix: "relaunch-staged") { return }
        relaunching.insert(result.id)
        relayRelaunchHolds.remove(result.id)  // ours now, not a relay's
        // This attempt supersedes whatever window the last one left pending.
        installerWindowPendingIds.remove(result.id)
        pinRowOrder()
        defer {
            // The copy taken below waited in the pending slot; it is the
            // backup now only if the app changed (`settlePendingBackup`).
            // Before the transfer below, which then carries it to the disk.
            if await InstallCoordinator.settlePendingBackup(for: result.app) == .promoted {
                await refreshBackupIndex()
            }
            relaunching.remove(result.id)
            releaseRowOrder()
            // A `.wontQuit` bail armed a hand-off, and the app may have quit while
            // this row was still `relaunching` (the trailing `refreshRow`):
            // `settleQuitHandoffs` skips a relaunching row, and that terminate
            // event was the only one coming. ChatGPT on the mini 2026-10-18 quit
            // 0.3 s after the bail, inside that refresh.
            if quitHandoffs[result.id] != nil { settleQuitHandoffs() }
            // Anything owed to the backup disk was held back at the
            // `backupCurrent` call below; start it only once nothing is using
            // an installer window. See `startOwedBackupTransferIfIdle`.
            if !installerWindowPendingIds.contains(result.id) { startOwedBackupTransferIfIdle() }
        }
        // A fresh attempt supersedes whatever a previous bail left armed — and the
        // note that bail wrote, which has to go with the marker rather than after
        // it. Besides this line, only a fresh `restart` (which drops the marker
        // too), a rollback landing (where the sentence has become false) and
        // `settleQuitHandoffs` retract that note, and the last iterates
        // `quitHandoffs` — so dropping the marker alone strands the sentence for
        // the path described next: the row would still say "it didn't quit — deal
        // with that window" after this relaunch had quit it and ShipIt had
        // swapped. Reachable because the two buttons live on one row: a
        // `.stillRunning` bail here leaves the note up, and the moment the app's
        // own updater stages a build (`actionableStaged`) the row switches from
        // Relaunch-to-restart to Relaunch-to-apply, which is this function.
        quitHandoffs[result.id] = nil
        retractRestartNote(result.id, from: &restartWontQuitNotes)
        // And the red line a previous attempt's timeout left — only if it is still
        // ours. This attempt either lands, says so again, or ends somewhere else.
        if let prior = stagedRelaunchFailures.removeValue(forKey: result.id),
           installErrors[result.id] == prior.message {
            installErrors[result.id] = nil
        }
        var running = AppRestarter.runningInstances(of: result.app)
        guard !running.isEmpty else {
            // Not running: the staged swap applies on the app's own next quit (or,
            // for a swap-on-launch updater, its next open), not on demand from us.
            // Leave the badge; a later check clears it once the app itself applies
            // the update.
            Log.app.notice("relaunch-staged: \(result.app.name, privacy: .public) not running — its updater applies it on its own")
            return
        }
        // Held at macOS's first-open prompt (`OpenConfirmationHold`): not quit,
        // so no rollback copy either — checked before it. Nothing is handed off:
        // approved, the app launches normally and its staging waits for the next
        // Relaunch. Not a red line — its updater did not fail at anything.
        if await OpenConfirmationHold.isHeld(running) {
            Log.app.notice("relaunch-staged: \(result.app.name, privacy: .public) is held at macOS's first-open prompt — not quitting it")
            showAwaitingOpenConfirmation(result)
            return
        }

        // The same rule `install` enforces, and for the same reason: a helper
        // running from inside the bundle on its own would keep running the old
        // code after the swap (VMPal's VM processes; see `NestedAppGuard`). A
        // Relaunch is a quit, and the app's own updater swaps on that quit, so
        // this is exactly the swap the install path refuses. Checked before the
        // rollback copy, which is this path's expensive part, and before the
        // quit: an app that insists on its own update flow answers an external
        // quit with a silent refusal instead — VMPal 0.113, 2026-11-02, answers
        // `applicationShouldTerminate:` with `NSTerminateCancel` while its
        // "0.114 is ready to install" window is up, so the click did nothing at
        // all and the console said so (`replyToApplicationShouldTerminate:NO`).
        if let refusal = NestedAppGuard.refusal(
            result.app.path, appName: result.app.name, processes: NestedAppGuard.liveProcesses) {
            let message = refusal.errorDescription(nextStep: .relaunch)
            Log.app.notice("relaunch-staged: refused \(result.app.name, privacy: .public) — \(refusal.blockers.map { "\($0.name) pid \($0.pid)" }.joined(separator: ", "), privacy: .public) running from inside it")
            installErrors[result.id] = message
            stagedRelaunchFailures[result.id] = StagedRelaunchFailure(
                message: message, old: result.app.versionSide,
                buildIsDerived: AppScanner.buildVersionIsOverridden(bundleID: result.app.bundleID))
            return
        }

        // A rollback point, as `install` takes before every route — here, while the
        // bundle on disk is still the build that is running, because the quit below
        // is what lets the app's updater replace it. Without one, an update applied
        // through Relaunch never reached the Rollback list or the bundle diff.
        // `relaunching` is already set, so the row keeps its spinner and repeat
        // clicks stay out for the whole copy. `running` is re-read after it; nil
        // means the user quit the app during the copy and has taken over.
        guard let afterBackup = await takeRollbackPointBeforeStagedRelaunch(result, running: running) else {
            // The app quit during the copy (or the bundle moved past the copied
            // version), so its own updater is starting now — the worst possible
            // moment to begin moving hundreds of MB.
            installerWindowPendingIds.insert(result.id)
            await refreshRow(result)
            return
        }
        running = afterBackup
        let wasFrontmost = AppRestarter.isFrontmost(running)
        // The PAIR, not `shortVersion ?? buildVersion` — see `StagedRelaunch.quitAndAwait`.
        let old = result.app.versionSide
        // The quit, the wait and the fallback reopen are `StagedRelaunch`'s, shared
        // with `duo restart`. What stays here is the row's own state around it.
        let ending = await StagedRelaunch.quitAndAwait(
            result.app, staged: pendingSelfUpdate[result.id], old: old,
            wasFrontmost: wasFrontmost, system: .live(for: result.app))
        let outcome = ending.outcome
        let applied = outcome == .applied
        if outcome == .preparingUpdate {
            let note = String(localized: "The update isn’t ready to install yet. Try Relaunch again shortly.")
            installNotes[result.id] = note
            restartWontQuitNotes[result.id] = note
            inFlightNotes[result.id] = note
        }
        if outcome == .wontQuit {
            // Giving up on *waiting* must not give up on the *hand-off*: if the user
            // answers that prompt a minute from now, the quit completes, ShipIt
            // swaps — and an app staged with launchAfterInstallation=false
            // stays closed with nobody to relaunch it. Arm the terminate
            // observer to finish the job (`settleQuitHandoffs`).
            if let staged = pendingSelfUpdate[result.id] {
                quitHandoffs[result.id] = QuitHandoff(
                    result: result,
                    landing: .staged(staged),
                    // Its quit dialog is up right now, which usually means it
                    // holds the front spot even if it didn't when we started.
                    activates: wasFrontmost
                        || AppRestarter.isFrontmost(AppRestarter.runningInstances(of: result.app)),
                    armedAt: Date())
                Log.app.notice("relaunch-handoff: armed for \(result.app.name, privacy: .public) → \(staged.version, privacy: .public) (relaunch if it quits and the swap lands)")
            } else {
                // `.stagedSwap` is bound to a version, and an installer whose
                // staging we cannot read gives none. Its own quit still applies
                // the update; nobody reopens the app afterwards.
                Log.app.notice("relaunch-handoff: not armed for \(result.app.name, privacy: .public) — staged version unknown")
                // Nothing will tell us when that quit happens, so there is no
                // later moment we can call safe. Leave what is owed for the
                // next relaunch or install to drain.
                installerWindowPendingIds.insert(result.id)
            }
            // Say it. Without this the row is indistinguishable from a click that
            // did nothing: a minute of spinner, then the same button back. Measured
            // on VMPal 2026-11-02 — its own "0.114 is ready to install" window was
            // up and its delegate answered `NSTerminateCancel`, so the app stayed
            // running and the row said nothing. The sentence has to send the user
            // to the app, because nothing here can clear what is holding the quit
            // up. Written into `restartWontQuitNotes` exactly as the restart path's
            // is, so the next Relaunch click, a finished hand-off, a rollback and an
            // install all retract it.
            let note = ending.holdup == .nothingOnScreen
                ? String(localized: "\(result.app.name) didn’t quit, and no window of it is on screen — it may keep running in the menu bar. Quit it from its menu there, or click Relaunch again. Nothing was changed; the update is still downloaded and waiting.")
                : String(localized: "\(result.app.name) didn’t quit — it has a window waiting for you (a save or update prompt). Switch to it, deal with that window, then quit it or click Relaunch again. Nothing was changed; the update is still downloaded and waiting.")
            installNotes[result.id] = note
            restartWontQuitNotes[result.id] = note
        }
        let failureMessage: String? = switch outcome {
        // `.awaitingOpenConfirmation` is decided above, before the backup;
        // `quitAndAwait` never returns it.
        case .applied, .wontQuit, .awaitingOpenConfirmation, .preparingUpdate: nil
        case .swapDidNotLand:
            String(localized: "\(result.app.name) quit, but its own updater didn’t apply the update in time.")
        case .restartedWithoutUpdate:
            // Neutral about who reopened it: all we saw is that it runs again on
            // the old bundle.
            String(localized: "\(result.app.name) restarted without applying the update.")
        }
        if let message = failureMessage {
            // The user clicked, their app closed, and nothing got newer — say so,
            // the way a failed install does. Written BEFORE the refresh below, so
            // a swap that lands in the gap is retracted by that same refresh
            // (`retractLandedRelaunchFailures`) rather than shown as a failure.
            //
            // `installErrors` only adds the red line: the row's button still comes
            // from `RowAction.state`, which never reads it, so a row whose staging
            // is still there keeps offering Relaunch — not an Update that would
            // collide with the parked updater.
            installErrors[result.id] = message
            stagedRelaunchFailures[result.id] = StagedRelaunchFailure(
                message: message, old: old,
                buildIsDerived: AppScanner.buildVersionIsOverridden(bundleID: result.app.bundleID))
        }
        // Re-read disk: clears the staged flag + reminder banner if the swap landed
        // (via `computeSelfUpdateStaging`'s departed-id sweep), keeps "Relaunch" if
        // it didn't. Never optimistic, never an Update fallback. Use the per-app
        // `refreshRow`, not `refreshLocal`: the latter no-ops while an "Update All"
        // batch is still installing, which would strand this row stale (it's current
        // on disk but the row never gets re-read).
        await refreshRow(result)
        // After the refresh, not before: a swap that landed in the gap has been
        // retracted by it, and that is not a failure worth reporting.
        if let message = failureMessage, stagedRelaunchFailures[result.id]?.message == message {
            await recordFailure(result, stage: .relaunch, message: message)
        }
        if applied {
            let version = await Self.readShortVersionOffMain(result.app.path)
            UpdateNotifier.restarted(app: result.app.name, version: version, appID: result.app.bundleID)
        }
    }

    /// Pick up any armed quit hand-off whose app has now actually terminated —
    /// the user answered the quit dialog after we gave up waiting on it. Runs on
    /// every NSWorkspace launch/terminate event; a no-op unless a hand-off is
    /// armed, which is rare and short-lived.
    ///
    /// The marker is taken out of the map *synchronously, before any await*: it
    /// must fire at most once, and `computeSelfUpdateStaging`'s sweep (which
    /// drops markers once the staging disappears) must not be able to cancel a
    /// relay that is already under way.
    private func settleQuitHandoffs() {
        guard !quitHandoffs.isEmpty else { return }
        for (id, handoff) in quitHandoffs {
            guard !relaunching.contains(id),
                  AppRestarter.runningInstances(of: handoff.result.app).isEmpty
            else { continue }
            quitHandoffs[id] = nil
            // The app is gone, so the note asking the user to unblock its quit has
            // nothing left to describe. Before the expiry check, not after: an
            // expired marker means we won't relaunch it, not that the sentence
            // about a window blocking the quit is still true.
            retractRestartNote(id, from: &restartWontQuitNotes)
            guard Date().timeIntervalSince(handoff.armedAt) < Self.quitHandoffMaxAge else {
                // Too long since the bail: this quit is the user closing the app,
                // not a late answer to that dialog. ShipIt still swaps — we just
                // don't bring the app back unasked.
                Log.app.notice("relaunch-handoff: \(handoff.result.app.name, privacy: .public) marker expired — not relaunching")
                continue
            }
            let quitAt = Date()
            settlingQuitHandoffs.insert(id)
            Task { @MainActor [weak self] in await self?.relayQuitHandoff(handoff, quitAt: quitAt) }
        }
    }

    /// Finish a quit we asked for and stopped waiting on: the app has now
    /// terminated, so whatever was going to swap the bundle is (or shortly will
    /// be) doing it. Wait for that landing, then launch the app — the step nobody
    /// else takes here, whether it's a ShipIt staged with
    /// `launchAfterInstallation=false` or an App Store update that closed the app
    /// and may not reopen it (see `AppStoreQuitPolicy`).
    ///
    /// The cardinal rule from `relaunchStagedUpdate` holds for every landing that
    /// waits: never open the app before the swap has landed. A ShipIt with the
    /// running-instances check aborts with "App Still Running" (App Store parks
    /// its sheet the same way); Sparkle 2 would swap with the reopened old build
    /// still running (read from its source, not observed); what an older Squirrel
    /// without that check does is UNVERIFIED (`StagedUpdater`).
    ///
    /// Nor while a rollback or install of ours holds the row's `bundleChanges`
    /// claim (`waitOutBundleChange`). The marker outlives the attempt that armed
    /// it, and nothing on the row is busy meanwhile, so the user can start either
    /// one before answering the app's dialog. What happens once the claim ends
    /// depends on the landing, exactly as it would have without the wait:
    ///   * `.applied` and `.stagedOnLaunch` launch on whatever is on disk — after
    ///     a rollback, the restored build.
    ///   * `.stagedSwap` and `.appStoreSwap` still wait up to ~180 s for their
    ///     landing. After a rollback that can go two ways, and neither is caught
    ///     here. The app's own updater may swap its staged build over the restored
    ///     one on this quit, which is reported as landed (the vendor undoing a
    ///     rollback is not new). Or the restore leaves disk short of the staged
    ///     build: `.stagedSwap` then leaves the app quit with nothing on the row
    ///     — before this wait, the landing could instead be read mid-restore and
    ///     the app launched into it — and `.appStoreSwap` launches it anyway.
    /// The wait is bounded from the quit (`quitHandoffBundleChangePatience`); an
    /// app it gives up on stays quit with a note saying why. After any wait the
    /// app is launched in the background: every claim starts from a click in
    /// DuoUpdater (a row, Update All, or its notification), so the user has moved
    /// on from the front spot sampled when the Relaunch bailed.
    private func relayQuitHandoff(_ handoff: QuitHandoff, quitAt: Date) async {
        let app = handoff.result.app
        let id = handoff.result.id
        // Registered before the defer below, so it runs after it, and it also
        // covers every early return before that one: the transfer the gate held
        // back starts only once this relay is done with the installer window.
        defer {
            settlingQuitHandoffs.remove(id)
            startOwedBackupTransferIfIdle()
        }
        let bundleChangeDeadline = quitAt.addingTimeInterval(Self.quitHandoffBundleChangePatience)
        // Waited out before taking the row, so the row keeps showing the rollback
        // or install (`.relaunching` ranks above `.installing` in `RowAction`).
        var waitedOnBundleChange = false
        guard await waitOutBundleChange(
            handoff, until: bundleChangeDeadline, waited: &waitedOnBundleChange) else { return }
        // Reuse the row spinner + re-entry block for the duration of the relay.
        guard !relaunching.contains(id) else { return }
        relaunching.insert(id)
        relayRelaunchHolds.insert(id)
        pinRowOrder()
        // Only an entry this relay still owns: an install's exit may have dropped
        // it, and another relaunch put its own there since (`relayRelaunchHolds`).
        defer {
            if relayRelaunchHolds.remove(id) != nil { relaunching.remove(id) }
            releaseRowOrder()
            // Here rather than at the end of the body: every early return would
            // skip that, and the body runs while this id is still in
            // `relaunching`, so the idle check could never pass from there.
            startOwedBackupTransferIfIdle()
        }
        // `.applied` has nothing to wait for; `.stagedOnLaunch` waits after the launch.
        var landed = !handoff.landing.waitsForDisk && !handoff.landing.landsAfterLaunch
        if handoff.landing.waitsForDisk {
            Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) quit after the prompt — waiting for the swap to land")
            for _ in 0..<900 {  // same patience as `relaunchStagedUpdate`'s swap wait (~180s)
                try? await Task.sleep(for: .milliseconds(200))
                guard AppRestarter.runningInstances(of: app).isEmpty else {
                    // Back up without us — the updater relaunched it itself, or the
                    // user reopened it. Either way our job is done; re-read the row.
                    Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) reappeared on its own — standing down")
                    await refreshRow(handoff.result)
                    return
                }
                if handoff.landing.isSatisfied(byDisk: await Self.readVersionSideOffMain(app.path)) {
                    landed = true
                    break
                }
            }
        }
        guard landed || handoff.landing.launchesWithoutLanding
                || handoff.landing.landsAfterLaunch else {
            // The swap never landed (or disk never reached the version this marker
            // was armed for). Launching now could race a still-working updater, and
            // the marker's promise was specifically "that staged build" — so leave
            // the app quit, exactly as if the user had closed it. (An App Store
            // hand-off doesn't come here: we closed that app ourselves, so it gets
            // reopened regardless — see `Landing.launchesWithoutLanding`.)
            Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) swap never landed — leaving it quit")
            await refreshRow(handoff.result)
            return
        }
        // One beat of grace: if this vendor's updater *does* relaunch after
        // installing, its open lands right after the swap — don't double-launch.
        try? await Task.sleep(for: .milliseconds(500))
        // Again right before the launch. Holding `relaunching` does not keep an
        // install out: `install` and Update All's targets do not check it, and an
        // install's exits remove it.
        guard await waitOutBundleChange(
            handoff, until: bundleChangeDeadline, waited: &waitedOnBundleChange) else { return }
        // Take the row back if that install's exit dropped it, so it does not look
        // idle (`canRollback`) through the launch and its retries. If another
        // relaunch has taken the row since, it is handling the app: stand down.
        guard relayRelaunchHolds.contains(id) else {
            Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) — another relaunch took the row meanwhile; standing down")
            return
        }
        relaunching.insert(id)
        guard AppRestarter.runningInstances(of: app).isEmpty else {
            await refreshRow(handoff.result)
            return
        }
        if handoff.landing.landsAfterLaunch {
            await AppRestarter.awaitBundleProcessesGone(app)
        }
        Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) relaunching (landed=\(landed, privacy: .public))")
        let relaunched = await AppRestarter.relaunchAfterSwap(
            app, activates: handoff.activates && !waitedOnBundleChange)
        // `restart`'s hand-off: the user's quit is the same signal a parked
        // installer acts on. Not after waiting out a bundle change of ours — the
        // reading taken before the quit no longer describes the bundle.
        if handoff.landing == .applied, !waitedOnBundleChange, let from = handoff.recheckFrom {
            scheduleRelaunchRecheck(handoff.result, expected: from, installer: handoff.recheckInstaller)
        }
        if handoff.landing.landsAfterLaunch && relaunched {
            // Our launch is what applies it (Spotify); the swap follows within
            // seconds. Same ceiling as `relaunchStagedUpdate`'s post-launch wait.
            for _ in 0..<150 {
                try? await Task.sleep(for: .milliseconds(200))
                if handoff.landing.isSatisfied(byDisk: await Self.readVersionSideOffMain(app.path)) {
                    landed = true
                    break
                }
            }
            Log.app.notice("relaunch-handoff: \(app.name, privacy: .public) launched to apply — landed=\(landed, privacy: .public)")
        }
        if landed && !waitedOnBundleChange {
            // The update this hand-off was armed for is on disk after all, so a red
            // "timed out" note left by the attempt that gave up is no longer true.
            // Not after waiting out a rollback or install: that cleared the row's
            // error when it started, so what is there now is its own failure.
            // That only keeps the line on a row that is not settled — a failed
            // install whose row still offers the update, say. On an `.upToDate`
            // row (a failed rollback under an `.applied` hand-off) the settle rule
            // takes it down on the next row write anyway, including the
            // `refreshRow` just below (`pruneSettledInstallErrors`).
            installErrors[handoff.result.id] = nil
        }
        await refreshRow(handoff.result)
        if landed && relaunched {
            let version = await Self.readShortVersionOffMain(app.path)
            UpdateNotifier.restarted(app: app.name, version: version, appID: app.bundleID)
        }
    }

    /// Wait until no rollback or install holds this row's `bundleChanges` claim.
    /// Returns false when `deadline` passed first: the app stays quit, and the row
    /// says so.
    ///
    /// That keeps the relay from launching the app while an operation of ours
    /// holds the claim — not while the bundle is being replaced by anything at
    /// all. The claim's own gaps (`bundleChanges`: a pkg handed to Installer.app,
    /// an App Store install that timed out) are gaps here, and `duo backups
    /// restore` run from the CLI swaps the bundle in another process, where no
    /// claim of this model's exists.
    ///
    /// Polled, like the relay's other waits, rather than resumed from
    /// `endBundleChange`. `waited` is set once it has had to wait, and never reset.
    private func waitOutBundleChange(
        _ handoff: QuitHandoff, until deadline: Date, waited: inout Bool
    ) async -> Bool {
        let id = handoff.result.id
        guard let kind = bundleChanges[id]?.kind else { return true }
        waited = true
        Log.app.notice("relaunch-handoff: \(handoff.result.app.name, privacy: .public) — a \(String(describing: kind), privacy: .public) is replacing its bundle; waiting for it before relaunching")
        while bundleChanges[id] != nil {
            guard Date() < deadline else {
                Log.app.notice("relaunch-handoff: \(handoff.result.app.name, privacy: .public) — still being changed \(Int(Self.quitHandoffBundleChangePatience), privacy: .public)s after it quit; leaving it quit")
                // Not `refreshRow`: the operation holding the claim re-reads the
                // row when it ends. Unregistered, like `backupCurrent`'s note: it
                // describes something that happened, so it stays until the next
                // action on the row replaces it. A refusal note it covers is not
                // put back over it (`retractBusyNote` sees different text).
                installNotes[id] = String(localized: "\(handoff.result.app.name) wasn’t reopened after it quit: an update or restore of it was still in progress. Open it yourself when you’re ready.")
                return false
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        Log.app.notice("relaunch-handoff: \(handoff.result.app.name, privacy: .public) — the \(String(describing: kind), privacy: .public) finished; carrying on")
        return true
    }

    /// `readShortVersion` off the main actor. The staged-relaunch poll calls it
    /// five times a second against a bundle the vendor's updater is actively
    /// replacing — a synchronous read of a file mid-swap on a busy disk is
    /// exactly the kind of small stall that adds up to a visible hitch.
    nonisolated private static func readShortVersionOffMain(_ bundle: URL) async -> String? {
        await Task.detached(priority: .utility) { readShortVersion(bundle) }.value
    }

    /// The comparable pair, read off the main thread. Change-detectors use this.
    nonisolated private static func readVersionSideOffMain(_ bundle: URL) async -> VersionSide {
        await Task.detached(priority: .utility) { readVersionSide(bundle) }.value
    }

    /// Read a bundle's `CFBundleShortVersionString` straight off disk.
    ///
    /// **Display only.** Every change-DETECTOR reads `readVersionSide` instead:
    /// discarding the build half is what made four separate landing checks answer
    /// "nothing changed" for an app that ships many builds under one marketing
    /// version. `readBundleVersions` below already returns both from one read, so
    /// dropping one was never a saving.
    nonisolated private static func readShortVersion(_ bundle: URL) -> String? {
        readBundleVersions(bundle).short
    }

    /// Both version fields as a comparable pair — what anything asking "has this
    /// changed / has the swap landed" must use.
    nonisolated private static func readVersionSide(_ bundle: URL) -> VersionSide {
        let both = readBundleVersions(bundle)
        return VersionSide(marketing: both.short, build: both.build)
    }

    /// Both version fields, from **one** read of the bundle.
    ///
    /// Kept together on purpose. `RestartStandoff` compares each field it can
    /// against what the app's own updater has staged, so the two must describe
    /// the same moment: pairing a freshly-read short version with a
    /// `buildVersion` carried over from the pre-install scan made "Update All"
    /// hold back on apps with nothing staged against them, because the marketing
    /// string matched and the stale build did not.
    nonisolated private static func readBundleVersions(
        _ bundle: URL
    ) -> (short: String?, build: String?) {
        let info = BundleLayout.infoPlistURL(for: bundle)
        guard let data = try? Data(contentsOf: info),
              let dict = (try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil)) as? [String: Any]
        else { return (nil, nil) }
        return (VersionSide.plistVersionField(dict["CFBundleShortVersionString"]),
                VersionSide.plistVersionField(dict["CFBundleVersion"]))
    }

    /// Open System Settings → Privacy & Security → App Management and float the
    /// drag-to-authorize panel, prompting the user to drag **DuoUpdater itself**
    /// into the list (the permission is granted to the app doing the replacing,
    /// not the target). App Management exposes no *public* status API, but the private
    /// `TCCAccessPreflight` SPI lets us read it (see `appManagementStatus`), so we can
    /// now auto-dismiss this panel the moment the grant lands — same as Accessibility.
    /// Also callable directly (e.g. from a menu item) so it isn't gated on a failure.
    func presentAppManagementPermissionFlow(sourceFrameInScreen: CGRect? = nil) {
        // This pane takes over the panel; swap which grant we're watching to auto-close.
        awaitingAccessibilityGrant = false
        awaitingAppManagementGrant = true
        awaitingFullDiskAccessGrant = false
        permissionFlow.authorize(
            pane: .appManagement,
            suggestedAppURLs: [Bundle.main.bundleURL],
            sourceFrameInScreen: sourceFrameInScreen ?? Self.permissionFlowLaunchFrame()
        )
    }

    /// The same drag-to-authorize panel, on Full Disk Access — what lets DuoUpdater
    /// read TestFlight's store (`mayReadTestFlightStore`). Only ever opened from a
    /// button the user pressed: nothing asks for this on its own.
    func presentFullDiskAccessPermissionFlow(sourceFrameInScreen: CGRect? = nil) {
        awaitingAccessibilityGrant = false
        awaitingAppManagementGrant = false
        awaitingFullDiskAccessGrant = true
        permissionFlow.authorize(
            pane: .fullDiskAccess,
            suggestedAppURLs: [Bundle.main.bundleURL],
            sourceFrameInScreen: sourceFrameInScreen ?? Self.permissionFlowLaunchFrame()
        )
    }

    /// The one place DuoUpdater brings up Full Disk Access on its own — macOS has
    /// no prompt for it. Called when the menu opens, after that open's check, so it
    /// only appears while the user is looking. It names only apps a read actually
    /// turned away (`FullDiskAccessNeeds`), and `FullDiskAccessGuidance` decides
    /// whether to ask (missing, something was turned away, at most twice). A user
    /// still in the Welcome window is left to its card; ignored apps, and apps no
    /// longer on this Mac, are not reasons.
    ///
    /// No once-per-launch guard on top: the stored state already stops a repeat
    /// about the same apps, and a menu-bar app can run for weeks — a guard here
    /// would hold the second ask, for an app that turned up since, until a relaunch.
    func offerFullDiskAccessIfNeeded() {
        guard UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") else { return }
        let refused = FullDiskAccessNeeds.shared.refused()
        guard !refused.isEmpty else { return }
        let key: (InstalledApp) -> String = { $0.bundleID ?? $0.id }
        let deserving = results.map(\.app).filter { prefs.deservesCheck($0) }
        var lines: [String] = []
        var ids: Set<String> = []
        for need in FullDiskAccessNeed.allCases {
            let apps = deserving.filter { $0.wasRefused(need, in: refused) }
            guard !apps.isEmpty else { continue }
            ids.formUnion(apps.map(key))
            lines.append("• " + Self.fullDiskAccessReason(need, apps: apps))
        }
        guard FullDiskAccessGuidance.shouldAsk(
            fullDiskAccess: TCCPreflight.fullDiskAccessStatus(), needing: ids,
            state: prefs.fullDiskAccessGuidance)
        else { return }
        prefs.fullDiskAccessGuidance = FullDiskAccessGuidance.recordingAsk(
            prefs.fullDiskAccessGuidance, needing: ids)
        Log.app.notice("permissions: explaining Full Disk Access (\(self.prefs.fullDiskAccessGuidance.timesAsked, privacy: .public) of \(FullDiskAccessGuidance.maximumAsks, privacy: .public)) for \(ids.count, privacy: .public) app(s)")

        let reasons = lines.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = String(localized: "Full Disk Access lets DuoUpdater check these apps")
        alert.informativeText = String(localized: "Some of your apps keep what DuoUpdater needs to check them where macOS only lets it look with Full Disk Access. Nothing read there leaves your Mac.\n\n\(reasons)\n\nYou can grant it later in DuoUpdater’s Settings → Diagnostics, or in System Settings → Privacy & Security → Full Disk Access.")
        alert.addButton(withTitle: String(localized: "Grant…"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            presentFullDiskAccessPermissionFlow()
        }
    }

    /// One line per kind of read, for the explanation above. A switch, so a read
    /// added to `FullDiskAccessNeed` cannot reach the dialog without saying what it
    /// is for and what the user loses without it.
    private static func fullDiskAccessReason(_ need: FullDiskAccessNeed, apps: [InstalledApp]) -> String {
        switch need {
        case .testFlight:
            let names = ListFormatter.localizedString(byJoining: apps.map(\.name).sorted())
            return String(localized: "TestFlight betas (\(names)): DuoUpdater reads the builds TestFlight offers you. Without it, their rows show a question mark.")
        case .clashMiChannel:
            return String(localized: "Clash Mi: DuoUpdater reads its update channel. Without it, Clash Mi is checked against its stable releases even if you chose prereleases.")
        case .cotEditorChannel:
            return String(localized: "CotEditor: DuoUpdater reads its update channel. Without it, CotEditor is checked against its stable releases even if you chose prereleases.")
        case .openScreenSharingChannel:
            return String(localized: "Open Screen Sharing: DuoUpdater reads its update track. Without it, Open Screen Sharing is checked against its stable releases even if you chose nightly.")
        }
    }

    /// The reads turned away for this row's app that could change what the row
    /// says (`FullDiskAccessNeed.mayAffect`) — what its name line marks
    /// (`FullDiskAccessMark`). Empty with the grant, and for any app no read was
    /// turned away for. The channel is the copy's own (`app.releaseChannel`),
    /// not the row's effective one: the question is whether the installed build
    /// already says it is a prerelease.
    func fullDiskAccessNeedsAffecting(_ result: UpdateResult) -> [FullDiskAccessNeed] {
        guard fullDiskAccessMissing else { return [] }
        let refused = FullDiskAccessNeeds.shared.refused()
        return FullDiskAccessNeed.allCases.filter {
            result.app.wasRefused($0, in: refused)
                && $0.mayAffect(releaseChannel: result.app.releaseChannel)
        }
    }

    /// After Full Disk Access arrives while DuoUpdater runs, check again the rows
    /// whose lock just went away (`FullDiskAccessNeeds.rowsToRecheckOnGrant`): their
    /// verdict was computed without the read. Waits for a round in flight, which may
    /// still answer from before the grant; networked, like any per-row recheck, and
    /// the rows show as checking meanwhile.
    private func recheckRowsFullDiskAccessTurnedAway() async {
        if let running = refreshTask { await running.value }
        let targets = FullDiskAccessNeeds.rowsToRecheckOnGrant(
            FullDiskAccessNeeds.shared.refused(), rows: results.filter { $0.app.usesDirectUpdateChannel })
            .filter { installing[$0.id] == nil && prefs.deservesCheck($0.app) }
        guard !targets.isEmpty else { return }
        for target in targets { installing[target.id] = .checking }
        let updated = await recheckMany(targets)
        for target in targets where installing[target.id] == .checking {
            installing[target.id] = nil
        }
        for row in updated { replaceRow(row) }
        Log.app.notice("permissions: Full Disk Access granted while running — re-checked \(updated.count, privacy: .public) row(s) a turned-away read had left stale")
    }

    /// Guide the user out of a blocked App Store install: try registration first,
    /// then offer Login Items if it still needs approval.
    ///
    /// Shown at most once per batch, like the App Management flow — an "Update All"
    /// across three App Store apps must not stack three identical dialogs.
    /// `batchRun`: the failed install is one of the batch's own runs
    /// (`deferBookkeeping`). A row clicked by hand while a batch runs is not,
    /// and its failure asks whatever the batch has shown.
    private func presentHelperApprovalFlowForInstallFailure(batchRun: Bool) async {
        guard helperApprovalPrompt.shouldPresent(batchRun: batchRun) else { return }
        await helperClient.reregister()
        // Repaired silently — the record was stale, not unapproved. Nothing to ask;
        // the row keeps its error and the retry is one click away.
        guard !helperClient.isEnabled else {
            Log.install.notice("helper registration repaired without user action")
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Turn on DuoUpdater's background helper")
        alert.informativeText = String(localized: """
            App Store updates install through a background item that macOS asks you to \
            approve once. Switch DuoUpdater on under Login Items & Extensions, then run \
            the update again — after that it stays on and never asks for your password.
            """)
        alert.addButton(withTitle: String(localized: "Open Login Items"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            helperClient.openLoginItems()
        }
    }

    /// Once per batch, for the batch's own runs only — see
    /// `presentHelperApprovalFlowForInstallFailure`.
    private func presentAppManagementPermissionFlowForInstallFailure(batchRun: Bool) {
        guard appManagementPermissionPrompt.shouldPresent(batchRun: batchRun) else { return }
        presentAppManagementPermissionFlow()
    }

    /// Open System Settings → Privacy & Security → Accessibility and float the same
    /// drag-to-authorize panel, prompting the user to drag **DuoUpdater itself** into
    /// the list. Needed only for the incremental (AX-driven) App Store update route,
    /// which presses App Store.app's Update button via the Accessibility API. Like
    /// App Management, there's no after-the-fact status we trust, so the user simply
    /// retries the update once granted.
    func presentAccessibilityPermissionFlow(sourceFrameInScreen: CGRect? = nil) {
        // Watch for the grant so `refreshPermissionStatus()` can auto-dismiss the panel.
        // The Welcome/Settings window that floated this is still open, so its trust
        // polling + TCC-change observer are live to detect the grant and trigger the close.
        awaitingAccessibilityGrant = true
        awaitingAppManagementGrant = false
        awaitingFullDiskAccessGrant = false
        permissionFlow.authorize(
            pane: .accessibility,
            suggestedAppURLs: [Bundle.main.bundleURL],
            sourceFrameInScreen: sourceFrameInScreen ?? Self.permissionFlowLaunchFrame()
        )
    }

    /// Set once we've floated the Accessibility panel during a mas-fallback this run,
    /// so a user who's content with the full route isn't nagged on every update.
    @ObservationIgnored private var didGuideAccessibilityThisSession = false

    /// Float the Accessibility panel at most once per launch — used on the mas
    /// fallback path, where the update still succeeds and the prompt is only a nudge
    /// toward the cheaper incremental route.
    private func guideAccessibilityOncePerSession() {
        guard !didGuideAccessibilityThisSession else { return }
        didGuideAccessibilityThisSession = true
        presentAccessibilityPermissionFlow()
    }

    /// Awaited by the AX installer when App Store asks to quit a running app to
    /// finish installing. Records the prompt state and suspends until the user acts
    /// via `confirmQuit(_:proceed:)`.
    ///
    /// The suspension is deliberately untimed (waiting on the user must not burn the
    /// installer's poll budget), which makes it the one place an install can sit for
    /// hours — holding the App Store gate, a download permit and, through
    /// `installing`, the whole background check cadence. So it must never be a purely
    /// in-menu prompt: post a banner too, with a Relaunch action that answers it
    /// without the user having to open the popover and find the row.
    /// Put the quit-to-install question on screen. Returns immediately: the answer
    /// is read back through `quitAnswer(id:)`, so the installer keeps polling — and
    /// keeps seeing the world — while the user decides.
    private func requestQuit(id: String, appName: String) {
        UpdateNotifier.needsQuitConfirmation(app: appName, rowID: id)
        awaitingQuitConfirm[id] = appName
        quitAnswers[id] = .pending
    }

    /// What the user has said so far about quitting this app.
    private func quitAnswer(id: String) -> QuitPromptAnswer {
        quitAnswers[id] ?? .pending
    }

    /// Take the question back down — the install no longer needs an answer, because
    /// it got one elsewhere or the swap already happened. Leaving it up would strand
    /// a button whose action has become wrong rather than merely useless.
    private func withdrawQuit(id: String) {
        awaitingQuitConfirm[id] = nil
        quitAnswers[id] = nil
        UpdateNotifier.clearQuitConfirmation(rowID: id)
    }

    /// Resolve a pending quit-to-install prompt: `proceed` true presses the App Store
    /// sheet's Continue (the app quits and the update lands), false presses Cancel.
    /// Wired to the per-row "Relaunch to finish update" affordance and to the banner's
    /// Relaunch action.
    func confirmQuit(_ id: String, proceed: Bool) {
        // Nothing is waiting on an answer — a stale banner tapped after the install
        // already settled. Bail before touching `reopenAfterQuit`/`relaunching`,
        // which nothing would then clear.
        guard quitAnswers[id] != nil else {
            UpdateNotifier.clearQuitConfirmation(rowID: id)
            return
        }
        awaitingQuitConfirm[id] = nil
        UpdateNotifier.clearQuitConfirmation(rowID: id)
        // Quitting the app is what lets App Store swap it, and it is not guaranteed to
        // reopen it afterwards (see `AppStoreQuitPolicy`); remember to do that
        // ourselves once the install lands. Show the
        // "Relaunching…" indicator meanwhile (cleared when the install settles in
        // `installApp`). Armed on the answer, not on the quit — the installer may find
        // the update already landed and skip the quit entirely, and reopening an app
        // that was never closed is a no-op.
        if proceed {
            reopenAfterQuit[id] = .userAskedToQuit
            relaunching.insert(id)
            relayRelaunchHolds.remove(id)  // this install's now, not a relay's
        }
        quitAnswers[id] = proceed ? .proceed : .declined
        Log.install.info("confirmQuit: \(id, privacy: .public) proceed=\(proceed)")
    }

    /// Reopen an app we quit for an incremental App Store update (App Store is not
    /// guaranteed to reopen it; see `AppStoreQuitPolicy`). Idempotent — the set membership
    /// guards against a double reopen — so it's safe to call on both the success
    /// and the error/timeout exit of `install`, ensuring a quit-but-failed update
    /// never strands the user's app closed. Apps that weren't running were never
    /// inserted into `reopenAfterQuit`, so this only reopens what we closed.
    ///
    /// Reopened in the background: by the time this runs the user has been through
    /// the App Store sheet and the install, with App Store itself pulled to the
    /// front — whatever they've moved on to shouldn't be interrupted by their app
    /// popping back up. It's still there, just not in front.
    ///
    /// An app that is *still running* when this fires never got the quit it was
    /// asked for: it outlasted the installer's ~12s terminate wait and then the whole
    /// post-Continue poll budget, so we're here on the failure path with the app still
    /// up — as `AXError.appStillOpen`, which asks the user for that quit by name. Reopening a running app is a no-op, and consuming the entry
    /// here is what made the late answer an orphan: the user dismisses the prompt
    /// minutes later, the app finally quits, App Store swaps — and by then nothing
    /// remembers that this app is only closed because we asked it to be. So hand it
    /// to the terminate observer instead of dropping it (see `QuitHandoff`).
    private func reopenIfQuitForUpdate(_ result: UpdateResult, installSucceeded: Bool) {
        let id = result.id
        guard let reason = reopenAfterQuit.removeValue(forKey: id) else { return }
        // Every exit below logs at `.notice`: whether we or the store brought an app
        // back, and whether a hand-off was armed over a process the store had already
        // relaunched, is otherwise unrecoverable after the fact (`.info` is not
        // persisted, and the open itself used to leave no trace at all).
        let runningPIDs = AppRestarter.runningInstances(of: result.app).map(\.processIdentifier)
        if !runningPIDs.isEmpty {
            // Still up. Whether to hand this to the terminate observer turns on
            // whether a quit is actually coming — not on who asked for one.
            //
            // Gating on `userAskedToQuit` alone looked equivalent and was not:
            // that reason is only ever set by the App Store AX sheet, and the
            // strategy preference coerces every non-region-locked update onto
            // `mas`, which raises no sheet of ours. So the arm was `storeMayCloseIt` in
            // the shipping configuration, this dropped it, and a running app that
            // `storedownloadd` terminated a few seconds after the install
            // returned stayed closed with nothing recorded — the exact failure
            // `AppStoreQuitPolicy` was written to end.
            //
            // A finished install means the store's swap has landed or is landing,
            // so the quit is expected. A failed or cancelled one closed nothing,
            // and arming there is how a cancelled update relaunched an app the
            // user had closed themselves ten minutes later.
            guard reason == .userAskedToQuit || installSucceeded else {
                Log.install.notice("reopen-after-quit: \(result.app.name, privacy: .public) not reopening — running=\(String(describing: runningPIDs), privacy: .public), reason=\(String(describing: reason), privacy: .public), install did not succeed")
                return
            }
            // Only armable against a known pre-install version — that's what tells
            // the relay the store's swap has landed. Without one, fall through to
            // today's behaviour rather than guess at a landing.
            if !result.app.versionSide.isEmpty {
                quitHandoffs[id] = QuitHandoff(
                    result: result, landing: .appStoreSwap(past: result.app.versionSide),
                    activates: false, armedAt: Date())
                Log.install.notice("relaunch-handoff: armed for \(result.app.name, privacy: .public) (still up past the App Store quit — reopen once it goes down) running=\(String(describing: runningPIDs), privacy: .public) reason=\(String(describing: reason), privacy: .public)")
                return
            }
        }
        let name = result.app.name
        Log.install.notice("reopen-after-quit: opening \(name, privacy: .public) — running=\(String(describing: runningPIDs), privacy: .public) reason=\(String(describing: reason), privacy: .public) installSucceeded=\(installSucceeded, privacy: .public)")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(
            at: result.app.path, configuration: config, completionHandler: { app, error in
                if let error {
                    Log.install.notice("reopen-after-quit: open of \(name, privacy: .public) failed — \(error.localizedDescription, privacy: .public)")
                } else {
                    Log.install.notice("reopen-after-quit: open of \(name, privacy: .public) returned pid \(app?.processIdentifier ?? -1, privacy: .public)")
                }
            })
    }

    /// A small launch rect at the center of the window the user is currently
    /// looking at, used as the origin for the drag panel's fly-to-Settings
    /// animation. Returns `nil` when no app window is available (e.g. the call
    /// came from a background failure path with nothing frontmost), in which
    /// case the panel simply snaps under System Settings without the fly-in.
    /// Kept deliberately small and non-empty: `FloatingDropPanel` skips the
    /// animation for an empty source rect and scales the launch size up from the
    /// card's minimum, so the card flies in compact rather than window-sized.
    private static func permissionFlowLaunchFrame() -> CGRect? {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return nil }
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        return CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2)
    }

    // MARK: - Backups & rollback

    /// Copy the app's current bundle into the backup store before we replace it,
    /// so the update can be undone. Best-effort: a failed backup logs and proceeds
    /// (the user opted into the update; a missing safety net mustn't block it).
    /// True when the `.appStore` route is going to hand off or bail without
    /// installing anything, decided from state we already have here.
    ///
    /// Used for one thing only: skipping the rollback point. The early-outs
    /// themselves stay in the route below, which is where they belong — this
    /// predicts them because the backup runs *first*, and a store bundle is the
    /// most expensive copy we take (DingTalk is 1441 MB, Word 2750 MB; the clone
    /// is cheap but the manifest SHA-256s every byte, measured at 8.7s for Word).
    /// Paying that and then bailing also leaves a rollback point whose stored
    /// version is the one still installed, so the row offers to "roll back" to
    /// where it already is.
    ///
    /// Deliberately a *prediction*, not the guard itself: if the two ever drift
    /// the cost is a wasted backup, never a wrong install. The `mas outdated`
    /// pre-flight is not mirrored here — it costs a subprocess, which is the
    /// thing this is trying to avoid spending.
    /// Another App Store copy of `result`'s product already at its target, read
    /// fresh from disk — see `AppStoreLeftoverCopy`. Candidates are the rows that
    /// share the bundle id plus whatever Launch Services knows, since a copy the
    /// store created during this click is not a row yet.
    private func appStoreSiblingAtTarget(_ result: UpdateResult) async -> InstalledApp? {
        guard result.app.isMASApp, let bundleID = result.app.bundleID,
              let target = result.remote?.shortVersion else { return nil }
        let own = result.app.path.resolvingSymlinksInPath().path
        var seen: Set<String> = [own]
        let candidates = (results.filter { $0.app.bundleID == bundleID }.map(\.app.path)
            + NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID))
            .filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
        guard !candidates.isEmpty else { return nil }
        let others = await Task.detached(priority: .userInitiated) {
            AppScanner(toolbox: ToolboxInventory(managedPaths: []),
                       testflight: TestFlightInventory(macRows: [], accessible: false))
                .scan(bundlesAt: candidates)
        }.value
        return AppStoreLeftoverCopy.sibling(of: result.app, target: target, among: others)
    }

    /// Leads with THIS copy's file name. Both copies show the same app name
    /// (AndDrive.app's Info.plist already says "AndroMeld"), so the file name is
    /// the only thing that tells the user which one to trash — and the popover
    /// clamps this to one line (see the `.unreadable` note in `performInstall`),
    /// so it has to come first. File names, not paths, for the same clamp.
    private func appStoreLeftoverMessage(_ app: InstalledApp, sibling: InstalledApp) -> String {
        let leftover = app.path.lastPathComponent
        let updated = sibling.path.lastPathComponent
        return String(localized: "\(leftover) is left over; the App Store updates \(updated). Move this one to the Trash.")
    }

    private func appStoreRouteWillNotInstall(_ result: UpdateResult) -> Bool {
        // On the mas route these are store-managed by the App Store app itself and
        // we only open a deep link, so there is nothing to roll back from. The AX
        // route installs them like any other store app — and does take a backup,
        // which is why this cannot stay an unconditional true: `BackupStore` would
        // otherwise never have been asked to read a wrapped bundle.
        if result.app.isiOSAppOnMac, prefs.appStoreUpdateStrategy == .full { return true }
        // Nothing to install against.
        if result.remote?.appStore?.trackID == nil { return true }
        // Region-locked apps are AX-only, and the AX route needs the grant first.
        if result.remote?.appStore?.isRegionMismatch == true,
           !AppStoreAXInstaller.isTrusted { return true }
        return false
    }

    /// Kick the transfer queue for anything owed to the backup disk.
    ///
    /// Split out of `backupCurrent` because a staged relaunch must not run it
    /// yet: the seconds right after that quit belong to the app's own installer,
    /// and on macOS 27 they are the only seconds it gets (see
    /// `relaunchStagedUpdate`). Moving a few hundred MB to an external disk in
    /// that window is work we would be adding to the busiest moment of someone
    /// else's install. Measured 2026-09-19: the transfer's `recorded`/`moved`
    /// steps landed 8-9 s after ShipIt had already been killed, i.e. squarely
    /// across its window.
    private func startOwedBackupTransfer() {
        guard prefs.backupDestination.kind == .external else { return }
        Task.detached(priority: .utility) {
            await BackupTransferQueue.shared.resumePending()
            await BackupTransferQueue.shared.drain()
        }
    }

    /// Start that transfer only once no installer window is open or pending.
    ///
    /// "The relaunch returned" is not the same as "the window has passed", and
    /// two of the three ways out of `relaunchStagedUpdate` prove it:
    ///
    ///  • **A batch still walking rows.** `batchRelaunchInFlight`, not
    ///    `relaunching`: the Update All loop awaits one row at a time, so a
    ///    finished row's `defer` runs while the set is momentarily empty and
    ///    the next row has yet to be inserted. And `drain()` is global —
    ///    `resumePending()` reads every owed key from the sidecars, so it is
    ///    not scoped to the app whose window just closed. Without the flag,
    ///    app A's transfer lands inside app B's window.
    ///  • **A quit hand-off still armed.** The `.wontQuit` path ends the wait
    ///    *before* the app has quit (a save prompt is up). Its installer's
    ///    window is in the future, not the past; `relayQuitHandoff` starts the
    ///    transfer once that hand-off settles. Until its relay returns the id
    ///    sits in `settlingQuitHandoffs`, not `quitHandoffs`.
    ///
    ///  • **A window pending from an earlier row.** `installerWindowPendingIds`
    ///    — standing down because the app quit on its own mid-backup (its
    ///    updater is starting right now), or ending the wait on an app that
    ///    never quit and whose staging we could not read, so nothing will ever
    ///    tell us when its quit comes. Both outlive the call that set them,
    ///    which a local could not.
    private func startOwedBackupTransferIfIdle() {
        guard !batchRelaunchInFlight, relaunching.isEmpty, quitHandoffs.isEmpty,
              settlingQuitHandoffs.isEmpty, installerWindowPendingIds.isEmpty
        else { return }
        startOwedBackupTransfer()
    }

    /// - Parameter transferNow: whether to start moving what is owed to the
    ///   backup disk before returning. False holds it back for the caller to
    ///   start later; see `startOwedBackupTransfer`.
    @discardableResult
    private func backupCurrent(
        _ result: UpdateResult, route: InstallCoordinator.Route, transferNow: Bool = true
    ) async -> InstallCoordinator.BackupOutcome {
        // Low space on this Mac is decided inside `BackupStore.save` — every
        // backup lands on the boot volume first, wherever the store points —
        // and comes back as `.insufficientSpace`, for the CLI as much as here.
        let outcome = await InstallCoordinator.backUp(result.app, route: route)
        // Anything that landed is owed to the disk. Draining reads what is owed
        // from the sidecars rather than from this call, so a backup taken while
        // the disk was away is picked up here too.
        // Not after a cancel either: nothing landed, and the install is stopping.
        // Nor after a skip over an earlier install, which copied nothing.
        if transferNow, outcome != .failed, outcome != .cancelled,
           !Self.isSkippedForEarlierInstall(outcome) {
            startOwedBackupTransfer()
        }
        if case .savedWithoutRuntimeState(let omitted) = outcome {
            Log.install.notice("backup: \(result.app.name, privacy: .public) stored without \(omitted, privacy: .public) runtime file(s)")
        }
        if case .savedWithoutUserData(let missing) = outcome {
            installNotes[result.id] = String(localized: "\(result.app.name) was backed up, but some of its input method data could not be copied (\(missing)).")
        }
        if case .unreadable(let path) = outcome {
            Log.install.notice("backup skipped: \(result.app.name, privacy: .public) — \(path, privacy: .public) unreadable")
            installNotes[result.id] = Self.backupUnreadableNote
        }
        if outcome == .insufficientSpace {
            Log.install.notice("backup skipped: \(result.app.name, privacy: .public) — this Mac is low on space")
            installNotes[result.id] = Self.backupLowSpaceNote
        }
        // Said, not silent: a Relaunch goes on without the copy either way, and
        // the user should know why there is none (and whether the earlier one
        // is still there) — what `duo restart` prints in the same case.
        if case .skippedForEarlierInstall(let standing) = outcome,
           let note = EarlierInstallBackupNote.text(
               standing, hasWayBack: InstallJournal.wayBack(for: result.app.path) != nil) {
            installNotes[result.id] = note
        }
        if outcome == .failed {
            Log.install.error("backup failed: \(result.app.name, privacy: .public) — no complete rollback point was created")
            // Tell the user their safety net is gone for this update, rather than
            // discovering it only when they later try to roll back and find nothing.
            installNotes[result.id] = Self.backupFailedNote
        }
        return outcome
    }

    private static func isSkippedForEarlierInstall(_ outcome: InstallCoordinator.BackupOutcome) -> Bool {
        if case .skippedForEarlierInstall = outcome { return true }
        return false
    }

    /// `backupCurrent`'s two notes, named so a later attempt can take down the
    /// one an earlier attempt left. `install` clears every note when it starts;
    /// a Relaunch cannot (the row carries notes it does not own — see
    /// `restartHoldBackNotes`), so it retracts exactly these texts and nothing else.
    private static var backupUnreadableNote: String {
        String(localized: "No restore point: parts of this app aren’t readable by you (common for apps installed by a .pkg, which are often root-owned).")
    }
    private static var backupLowSpaceNote: String {
        String(localized: "No restore point: this Mac is low on space, so this update will be applied without a backup.")
    }
    private static var backupFailedNote: String {
        String(localized: "Couldn’t back up the current version — this update will be applied without a restore point.")
    }

    /// Take the rollback point a Relaunch owes the user before it quits the app
    /// for the app's own updater. The sequence is `StagedRelaunchBackup.take`,
    /// shared with `duo restart`; what stays here is the row's notes around it.
    ///
    /// Returns the instances the quit must act on, re-read AFTER the copy: the
    /// copy can take seconds, and which window is in front — or whether the app
    /// is still up at all — is a question about then, not about the click.
    /// Returns nil when the user quit the app while the copy ran; the caller
    /// stands down instead of quitting whatever is running now.
    private func takeRollbackPointBeforeStagedRelaunch(
        _ result: UpdateResult, running: [NSRunningApplication]
    ) async -> [NSRunningApplication]? {
        let taken = await StagedRelaunchBackup.take(
            result.app, keepBackups: prefs.keepBackups, old: result.app.versionSide,
            runningBefore: Set(running.map(\.processIdentifier)),
            system: .live(for: result.app, backUp: { @MainActor [weak self] in
                guard let self else { return .failed }
                // This attempt's outcome replaces whatever an earlier one said.
                for note in [Self.backupUnreadableNote, Self.backupLowSpaceNote, Self.backupFailedNote]
                    + EarlierInstallBackupNote.all
                where self.installNotes[result.id] == note {
                    self.installNotes[result.id] = nil
                }
                return await self.backupCurrent(result, route: .sparkle, transferNow: false)
            }))
        switch taken {
        case .skipped:
            return running
        case .lockRefused:
            installNotes[result.id] = Self.backupFailedNote
            return running
        case .attempted:
            await refreshBackupIndex()
            return AppRestarter.runningInstances(of: result.app)
        case .standDown(let discarded):
            if discarded { installNotes[result.id] = Self.backupFailedNote }
            await refreshBackupIndex()
            return nil
        }
    }

    /// Settings' "Clean Up Now" button: prunes orphaned backups regardless of the
    /// auto-prune preference, and refreshes the on-screen backup index so any
    /// rollback affordance that pointed at a just-removed orphan disappears.
    /// Returns the bytes freed, for the confirmation the button shows.
    // MARK: - Backup destination

    /// Whether the configured backup disk can be written to right now.
    func backupAvailability() -> BackupStore.Availability { BackupStore.availability() }

    /// Whether a specific disk — not necessarily the active one — can be written
    /// to right now. The disk picker uses this to show each known disk's own
    /// state, independent of which one backups are currently going to.
    func backupAvailability(for destination: BackupDestination) -> BackupStore.Availability {
        BackupStore.availability(destination)
    }

    /// What each readable store is holding, named for display. Walks every
    /// store, so off-main.
    /// Which stores can be read right now. Existence and a marker read per
    /// disk, so it answers immediately — deliberately separate from measuring
    /// them, which does not.
    func backupStores() async -> [BackupStore.Store] {
        await Task.detached(priority: .utility) { BackupStore.reachableStores() }.value
    }

    /// What one store is holding.
    ///
    /// Split off from ``backupStores()`` because this walks every backup in it:
    /// measured at 5.4 seconds for the 49 GB store on a USB disk, against 5
    /// milliseconds for an empty one on the boot volume. A caller that waits for
    /// this before drawing anything shows an empty card for those five seconds,
    /// which is what the Backups page used to do.
    ///
    /// One store at a time, rather than a dictionary of all of them, for the
    /// other half of the same point: answering them together means the 5
    /// millisecond one is not shown until the 5 second one is done, and both
    /// rows sit on "…" for as long as the slowest disk takes.
    /// Free and total bytes of the volume a store sits on, or nil when that
    /// volume cannot be asked — a disk that is away, most often.
    func backupVolumeSpace(of store: BackupStore.Store) async -> BackupVolumeSpace? {
        let root = store.root
        return await Task.detached(priority: .utility) {
            BackupDestinationProbe.volumeSpace(at: root)
                .map { BackupVolumeSpace(free: $0.free, total: $0.total) }
        }.value
    }

    func backupStoreBytes(of store: BackupStore.Store) async -> Int64 {
        let root = store.root
        let bytes = await Task.detached(priority: .utility) {
            BackupStore.storeSize(of: root)
        }.value
        lastStoreBytes[store.id] = bytes
        return bytes
    }

    /// The backups settings card as it last stood, so that reopening it does not
    /// start from nothing. See ``BackupCardSnapshot``.
    var lastBackupCardSnapshot: BackupCardSnapshot?

    /// Every disk icon resolved so far this run, for a page being built — which
    /// cannot await anything.
    func knownBackupDiskAppearances() -> [String: BackupDiskAppearance] { diskAppearances }

    /// What each store measured the last time anyone asked, so that opening the
    /// settings page a second time shows its figures at once instead of "…".
    ///
    /// Walking the store on the USB disk here takes **1.8 s** for 49.58 GB, and
    /// the walk happens every time the page opens; the local store takes under
    /// a millisecond. Kept for the life of the app rather than written down,
    /// because a number remembered across launches is a number that can be wrong
    /// about a disk somebody changed while the app was not running — whereas
    /// within one run every write to a store goes through this process.
    ///
    /// It is a head start, not an answer: the caller shows this and measures
    /// anyway, replacing it when the walk lands.
    func lastKnownBackupStoreBytes() -> [String: Int64] { lastStoreBytes }

    private var lastStoreBytes: [String: Int64] = [:]

    /// Disks plugged in right now that already hold a backup store, whether or
    /// not this Mac was ever configured to use them — for the disk picker to
    /// offer alongside the known ones. Read-only: adopting one is a separate,
    /// explicit step (`useBackupDisk(at:)`).
    func discoverBackupStores() async -> [BackupStoreDiscovery.Found] {
        await BackupStoreDiscovery.scanMountedVolumes()
    }

    /// Disks and shares plugged in right now that could take a store but do not
    /// carry one — what the picker offers when someone is choosing somewhere new,
    /// so that naming a disk does not mean finding its folder in a file panel.
    ///
    /// `configuredPaths` are the destinations this Mac already has rows for; a
    /// disk holding one of them is not somewhere new.
    /// What is mounted, as a list of paths — the mount table, which is a read of
    /// what the kernel already knows and never a trip to any of the disks on it.
    /// 0.037 ms here against six volumes, which is what makes it usable as the
    /// signal for "has anything been plugged in or unplugged".
    func mountedVolumePaths() async -> [String] {
        await offCooperativePool(qos: .utility) {
            (FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
                .map(\.path)
        }
    }

    /// Whether a disk offered in the picker would actually take a backup. A
    /// create-and-remove, off the cooperative pool because a share that has gone
    /// away blocks the thread that asks.
    func backupVolumeIsWritable(_ volume: URL) async -> Bool {
        await offCooperativePool(qos: .userInitiated) { BackupDestinationProbe.canWrite(at: volume) }
    }

    func candidateBackupVolumes(
        excluding configuredPaths: [String]
    ) async -> [BackupStoreDiscovery.Candidate] {
        await BackupStoreDiscovery.scanCandidateVolumes(excludingStoresAt: configuredPaths)
    }

    /// A disk's own appearance for the destination picker: the real, full-colour
    /// icon macOS shows for that specific volume — a USB installer stick and a
    /// Time Machine-branded SSD read as themselves, not as two identical grey
    /// drive glyphs — plus the volume kind, for the one case a real icon can't
    /// help: a disk that isn't plugged in right now has nothing to ask.
    ///
    /// `entries` pairs each row's cache key (a destination's `identity`, or a
    /// discovered store's marker identity) with the path to probe when there is
    /// a live volume to probe. The icon is cached to a small PNG under
    /// `DuoStateDirectory.base`, keyed by that same identity rather than by
    /// volume, so a disk keeps its face while it is unplugged — which is the
    /// normal state for a disk in this list, not an edge case.
    ///
    /// Off the main thread: resolving a volume and reading/writing the icon
    /// cache both touch the filesystem, and this page polls every second.
    func backupDiskAppearances(
        for entries: [(cacheKey: String, path: String?)]
    ) async -> [String: BackupDiskAppearance] {
        // Asked once per disk per run of the app. `icon(forFile:)` is free
        // (0.02–0.07 ms), but turning what it returns into something that can
        // cross back from a detached task costs 28–38 ms of PNG encoding per
        // disk, for 300–650 KB apiece — and the page opens and closes far more
        // often than a disk changes its face.
        //
        // A disk that resolved to *no* icon is not remembered, so one that was
        // unplugged and produced nothing is asked again once it is back.
        let wanted = entries.filter { diskAppearances[$0.cacheKey]?.icon == nil }
        if !wanted.isEmpty {
            // Only `Data` crosses back from the detached task — `NSImage` isn't
            // `Sendable` (see `BackupDiskAppearance`'s own doc comment), so it is
            // decoded here, back on the main actor, from bytes that are.
            let raw = await Task.detached(priority: .utility) {
                () -> [String: (png: Data?, kind: BackupVolumeKind)] in
                var out: [String: (png: Data?, kind: BackupVolumeKind)] = [:]
                for entry in wanted {
                    out[entry.cacheKey] = Self.diskAppearanceData(
                        cacheKey: entry.cacheKey, path: entry.path)
                }
                return out
            }.value
            for (key, value) in raw {
                let icon = value.png.flatMap(NSImage.init(data:))
                icon?.size = NSSize(width: 32, height: 32)
                diskAppearances[key] = BackupDiskAppearance(icon: icon, kind: value.kind)
            }
        }
        return diskAppearances
    }

    private var diskAppearances: [String: BackupDiskAppearance] = [:]

    private nonisolated static func diskAppearanceData(
        cacheKey: String, path: String?
    ) -> (png: Data?, kind: BackupVolumeKind) {
        let cacheFile = iconCacheURL(for: cacheKey)
        if let path {
            let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [
                .volumeURLKey, .volumeIsInternalKey, .volumeIsLocalKey,
            ])
            if let volume = values?.volume {
                let png = pngData(for: NSWorkspace.shared.icon(forFile: volume.path))
                cachePNGIfNeeded(png, at: cacheFile)
                return (
                    png,
                    // `volumeIsRemovable` is not a usable test for "external" —
                    // measured false for an external USB SSD. `volumeIsInternal`
                    // is what actually distinguishes the boot disk from a plugged-in
                    // one, and `volumeIsLocal` catches a network share that is
                    // neither.
                    values?.volumeIsInternal == true ? .internalDisk
                        : values?.volumeIsLocal == false ? .network : .external)
            }
        }
        // Not mounted right now: read back whatever was cached the last time it
        // was, and guess "external" for the kind — the overwhelmingly likely
        // answer, and unmeasurable for a disk that isn't there.
        return ((try? Data(contentsOf: cacheFile)), .external)
    }

    /// The icon at the size it is actually drawn at, rather than at the size
    /// macOS keeps it.
    ///
    /// A volume icon carries every representation up to 512 pt. Encoding all of
    /// it took 27–38 ms and produced 300–650 KB, for something shown in an 18 pt
    /// row; drawing it once into 64 px — enough for that row at @3x — takes
    /// 0.12–0.14 ms and produces 2.7–4.7 KB. Measured on this Mac's boot volume,
    /// a USB stick and a USB SSD.
    private nonisolated static func pngData(for icon: NSImage, side: Int = 64) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(
            in: NSRect(x: 0, y: 0, width: side, height: side),
            from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Write `png` to `cacheFile` only the first time it is seen. A stale icon
    /// (the disk was reformatted, or renamed with a new custom icon) is not a
    /// correctness problem worth chasing; fetching one from LaunchServices on
    /// every row of every poll would be.
    /// Written when there is nothing there, or when what is there is a different
    /// size from what we now make.
    ///
    /// The second clause is not about the icon changing — it is how the
    /// full-resolution PNGs written before ``pngData(for:side:)`` existed get
    /// replaced, four files and 2.1 MB of them on this Mac. Two encodings of the
    /// same icon at the same size come out byte-identical in length, so in the
    /// settled case this still writes nothing.
    private nonisolated static func cachePNGIfNeeded(_ png: Data?, at cacheFile: URL) {
        guard let png else { return }
        let existing = (try? FileManager.default.attributesOfItem(
            atPath: cacheFile.path)[.size] as? Int) ?? nil
        guard existing != png.count else { return }
        try? FileManager.default.createDirectory(
            at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: cacheFile, options: .atomic)
    }

    /// Hashed rather than the raw key: an `identity` is already filesystem-safe,
    /// but the fallback key for a destination with none is a path, which is not.
    private nonisolated static func iconCacheURL(for cacheKey: String) -> URL {
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return DuoStateDirectory.base
            .appendingPathComponent("DuoUpdater/BackupDiskIcons", isDirectory: true)
            .appendingPathComponent("\(hex).png")
    }

    /// How many backups are still waiting to move.
    func pendingBackupTransfers() async -> Int {
        await Task.detached(priority: .utility) { BackupStore.pendingTransferKeys().count }.value
    }

    /// A cheap number that changes whenever a backup appears or disappears in
    /// any readable store — one directory listing per store, no sidecars read
    /// and nothing walked for size.
    ///
    /// The settings page needs something to poll, and "how much is owed to the
    /// disk" is not it: with backups kept on this Mac nothing is ever owed, so
    /// that number sits at zero forever and the sizes beside it stay frozen at
    /// whatever was true when the page opened. Installing an update with the
    /// page open then left "On this Mac" reading Zero KB with a backup already
    /// on disk — the exact symptom the polling was added to prevent, arrived at
    /// from the other side.
    func backupStoreChangeCount() async -> Int {
        await Task.detached(priority: .utility) {
            BackupStore.reachableStores().reduce(0) { $0 + BackupStore.storedKeyCount(in: $1) }
        }.value
    }

    /// What is owed to the destination right now, and how many bytes of it are
    /// sitting in the outbox — the numbers a confirmation names before a
    /// multi-gigabyte move starts.
    ///
    /// Meaningful only once the destination is already external:
    /// `pendingTransferKeys()` reports nothing for a local one, by design. Every
    /// caller here reads this right after `useBackupDisk`/`useBackupDisk(at:)`,
    /// which switch the pointer but never drain — so the count already reflects
    /// the disk about to receive these backups, and nothing has been queued yet.
    func pendingOutboxSnapshot() async -> (keys: [String], bytes: Int64) {
        await Task.detached(priority: .utility) {
            let keys = BackupStore.pendingTransferKeys()
            let bytes = BackupStore.sizesByStore()
                .first { $0.store.location == .outbox }?.bytes ?? 0
            return (keys, bytes)
        }.value
    }

    /// Adopt `url` as the backup disk: probe it, mark it, persist it, and point
    /// new backups there. Throws so the page can show why a folder was refused
    /// rather than silently doing nothing.
    ///
    /// Does **not** drain — see ``beginDrainingBackups()``. It used to, and that
    /// is exactly the bug this shape replaced: picking a folder started moving
    /// every backup already on this Mac before anyone had said to. The caller
    /// checks ``pendingOutboxSnapshot()`` and decides whether to drain, hold, or
    /// (since only the pointer moved) revert.
    func useBackupDisk(at url: URL) async throws -> BackupDestinationProbe.Report {
        let (destination, report) = try await Task.detached(priority: .userInitiated) {
            try BackupDestinationProbe.adopt(directory: url)
        }.value
        prefs.backupDestination = destination
        await refreshBackupIndex()
        return report
    }

    /// Switch back to a disk already adopted once. No probe and no marker write:
    /// it was verified when it was chosen, and re-verifying would mean failing
    /// here for a disk that is merely unplugged — which is a state this feature
    /// is built to sit in, not an error.
    ///
    /// Does not drain — see ``useBackupDisk(at:)``.
    func useBackupDisk(_ destination: BackupDestination) async {
        prefs.backupDestination = destination
        await refreshBackupIndex()
    }

    /// Start moving what is owed, without waiting for it.
    ///
    /// Choosing a disk is instantaneous — a preference and a reconfigured store.
    /// Draining what is already owed is not: it packs whole app bundles, so a
    /// library with a few gigabytes in it takes minutes. Awaiting it here made
    /// the caller's "busy" state cover both, which greyed out every row of the
    /// settings card for the whole transfer with nothing on screen saying why,
    /// and no way back to "on this Mac". The queue reports its own progress and
    /// survives the page being closed; the switch is finished when it returns.
    ///
    /// Public rather than folded into `useBackupDisk`/`useBackupDisk(at:)`
    /// themselves: whether to call this at all is now a decision that belongs to
    /// whoever just showed — or skipped — a confirmation about what is owed.
    func beginDrainingBackups() {
        Task { await syncBackupsNow() }
    }

    /// Mark `keys` as staying here, so they stop being owed to whatever
    /// destination is now configured.
    ///
    /// Used right after a disk switch when the "move backups?" confirmation said
    /// to leave them: `keys` is the exact list the sheet was built with, captured
    /// before the user could answer, not a fresh read at button-press time — a
    /// backup saved while the sheet was open belongs to the new destination, not
    /// to a decision made before it existed.
    func holdBackupsOnThisMac(keys: [String]) async {
        await Task.detached(priority: .utility) { BackupStore.holdOnThisMac(keys: keys) }.value
        await refreshBackupIndex()
    }

    /// Undo a disk switch the user backed out of — "Cancel" on the move-backups
    /// sheet. Nothing was queued or copied between the switch and this call
    /// (see ``useBackupDisk(_:)``'s doc comment), so putting the preference back
    /// is the whole of undoing it.
    func revertBackupDestination(to previous: BackupDestination) async {
        prefs.backupDestination = previous
        await refreshBackupIndex()
    }

    /// How many backups are being kept here on purpose rather than owed to a
    /// disk.
    func heldBackupCount() async -> Int {
        await Task.detached(priority: .utility) { BackupStore.heldOnThisMacKeys().count }.value
    }

    /// "Copy Now" on a store that is holding some backups back has to mean what
    /// it says: release the hold before draining, or the button would silently
    /// skip exactly the backups someone pressed it to move.
    func releaseHeldBackupsAndSync() async {
        await Task.detached(priority: .utility) { BackupStore.releaseHold() }.value
        await syncBackupsNow()
    }

    /// Go back to keeping backups on this Mac. Copies already on the disk are
    /// left where they are — they are still perfectly good rollback points, and
    /// deleting someone's backups because they changed a setting would be its own
    /// kind of wrong.
    func useLocalBackups() async {
        prefs.backupDestination = .local
        await refreshBackupIndex()
    }

    /// What the transfer queue is doing right now, for a progress line.
    func backupTransferState() async -> BackupTransferQueue.State {
        await BackupTransferQueue.shared.state
    }

    /// How much of the copy in flight has reached the disk. One `stat` behind a
    /// `readMeta`, asked once a second while the settings page is watching.
    func backupTransferBytes() async -> Int64? {
        await BackupTransferQueue.shared.inFlightBytes
    }

    /// Move everything that is owed, now. Also the launch path, which is why it
    /// sweeps: a run that was killed mid-transfer left its scratch behind, and
    /// the next launch is the first moment anything can be sure that work is not
    /// still going on somewhere.
    func syncBackupsNow() async {
        let inFlight = await BackupTransferQueue.shared.protectedKeys
        await Task.detached(priority: .utility) {
            BackupStore.sweepStaleScratch(excluding: inFlight)
        }.value
        await BackupTransferQueue.shared.resumePending()
        await BackupTransferQueue.shared.drain()
        await refreshBackupIndex()
    }

    /// Every stored backup, measured, for the delete sheet. Off the main actor:
    /// sizing walks each bundle.
    func backupListing() async -> [BackupStore.Listing] {
        await Task.detached(priority: .utility) { BackupStore.cleanupListing() }.value
    }

    /// How far a delete from the Clean Up sheet has got, while one is running.
    /// On the model rather than the page: the sheet closes as soon as Delete is
    /// pressed, and the deletion — 1.4–1.5 s per large bundle, measured below —
    /// carries on after the page itself may have been left and come back to.
    /// Without it the page had no way to say anything was happening, and Clean
    /// Up reopened onto a store already half gone.
    var backupDeletion: (done: Int, total: Int)?

    /// Delete exactly the backups the user ticked, then re-read the index so the
    /// rows lose their rollback affordance and the total is honest again.
    func deleteBackups(rows: [BackupStore.Listing]) async -> Bool {
        let selected = rows.filter { $0.purpose == .userBackup }
        guard backupDeletion == nil, !selected.isEmpty else { return false }
        backupDeletion = (0, selected.count)
        let withheld = Set(selected.filter { !$0.isPending }.map(\.key))
        await BackupTransferQueue.shared.withhold(withheld)
        var allRemoved = true
        for row in selected {
            if !(await BackupStore.removeCleanupCopy(row)) { allRemoved = false }
            backupDeletion?.done += 1
        }
        await BackupTransferQueue.shared.release(withheld)
        backupDeletion = nil
        await refreshBackupIndex()
        return allRemoved
    }


    /// Re-read which apps have a rollback backup on disk (one directory scan),
    /// mapping it onto the current rows.
    func refreshBackupIndex() async {
        // An install's copy whose hand-off finished since — Installer clicked
        // through, an app's own updater swapping after a Relaunch — becomes the
        // backup here, before the index reads it: nothing else would settle it
        // before the next launch. A directory listing when nothing is pending.
        // Starts no transfer: this runs inside a Relaunch, right before the
        // quit, and the seconds after it are the app's own installer's (see
        // `startOwedBackupTransfer`). The promoted copy is owed in its sidecar,
        // and the next transfer picks it up.
        await InstallCoordinator.sweepPendingBackups()
        // Each row's key resolves symlinks in its path and hashes it, which on the
        // main actor was the largest part of a rescan in a cold-start profile. So
        // the keys are derived in the same hop, keyed by what they are derived
        // from rather than by row: `results` can be replaced during the hop, and a
        // row that arrived since is simply keyed on the main actor below.
        let versions = Dictionary(results.map {
            (BackupKeySource(bundleID: $0.app.bundleID, path: $0.app.path), $0.app.versionSide)
        }, uniquingKeysWith: { first, _ in first })
        let scan = await Task.detached(priority: .utility) {
            // Both in the same hop off the main actor: they read the same two
            // directories, and asking separately would let the list and the
            // "disk isn't there" note disagree about a disk unplugged between them.
            let map = BackupStore.allBackups()
            let keys = Dictionary(uniqueKeysWithValues: versions.keys.map {
                ($0, BackupStore.keyCandidates(bundleID: $0.bundleID, path: $0.path))
            })
            let changedBuilds = Set(keys.compactMap { source, candidates -> BackupKeySource? in
                guard let installed = versions[source],
                      let backup = candidates.lazy.compactMap({ map[$0] }).first,
                      !BackupStore.rollbackIsDistinct(installed: installed, backup: backup.versionSide),
                      BackupStore.rollbackBuildDiffers(installedAt: source.path, backup: backup)
                else { return nil }
                return source
            })
            return (map: map, state: BackupStore.availability(), keys: keys, changedBuilds: changedBuilds)
        }.value
        let map = scan.map
        offlineBackupDisk = scan.state.unreachableDiskName
        var byID: [String: BackupStore.Backup] = [:]
        var sides: [String: VersionSide] = [:]
        var changedBuilds: Set<String> = []
        for result in results {
            let source = BackupKeySource(bundleID: result.app.bundleID, path: result.app.path)
            if scan.changedBuilds.contains(source) { changedBuilds.insert(result.id) }
            for key in scan.keys[source]
                ?? BackupStore.keyCandidates(bundleID: source.bundleID, path: source.path) {
                guard let backup = map[key] else { continue }
                byID[result.id] = backup
                sides[result.id] = backup.versionSide
                break
            }
        }
        rollbackBackups = byID
        backupSides = sides
        backupsWithDifferentBuilds = changedBuilds
    }

    /// The two inputs of `BackupStore.keyCandidates`, as a dictionary key.
    private struct BackupKeySource: Hashable, Sendable {
        let bundleID: String?
        let path: URL
    }

    func restoreHandoff(_ result: UpdateResult) -> InputMethodHandoff.Request? {
        InputMethodHandoff.Request(
            restoring: result, observed: AppRestarter.runningInstances(of: result.app).map(\.processIdentifier)
        ) { [weak self] in
            self?.prefs.autoRestartAfterUpdate == true
        }
    }

    /// Restore the previous version from its backup, swapping it back over the
    /// installed bundle. Mirrors `install`'s shape: a per-row spinner, an error
    /// surfaced on the row, and a restart prompt if the running process is now
    /// ahead of what's on disk.
    func rollback(_ result: UpdateResult, matching selectedBackup: BackupStore.Backup? = nil) async {
        let id = result.id
        guard canRollback(id) else {
            Log.install.notice("rollback: \(result.app.name, privacy: .public) is busy (installing=\(self.installing[id] != nil, privacy: .public), relaunching=\(self.relaunching.contains(id), privacy: .public), bundleChange=\(self.bundleChanges[id] != nil, privacy: .public)) — ignoring")
            return
        }
        // Claimed before the first suspension, released on every return.
        let bundleClaim = beginBundleChange(id, .rollback)
        defer { endBundleChange(id, token: bundleClaim) }
        // A restore clears an interrupted install of the app (`BackupStore`).
        defer { refreshInterruptedInstalls() }
        let target = result.app.path
        let key = selectedBackup?.key
            ?? BackupStore.keyCandidates(bundleID: result.app.bundleID, path: target)
                .first { BackupStore.backup(forKey: $0) != nil }
            ?? BackupStore.key(bundleID: result.app.bundleID, path: target)
        // Read while the backup is still addressable by key, for the note below.
        let wasFromAppStore = (selectedBackup ?? BackupStore.backup(forKey: key))?.fromAppStore == true
        installErrors[id] = nil
        installing[id] = .installing
        // Same reason as an install: this row's rank is about to change (it stops
        // being up to date, or picks up a Restart badge) under whoever is clicking.
        pinRowOrder()
        defer { releaseRowOrder() }
        let handoff = restoreHandoff(result)
        defer {
            if handoff?.needsManualRecovery == true {
                let note = String(localized: "The input method could not be restored. Check it in Keyboard settings.")
                if let error = installErrors[id] {
                    let message = error + "\n" + note
                    installErrors[id] = message
                    failedRestores[id] = .init(message: message, failedOn: result.app.versionSide)
                } else {
                    installNotes[id] = note
                }
                UpdateNotifier.agentsNotRestarted(app: result.app.name, body: note, rowID: id)
            }
        }
        Log.install.info("rollback start: \(result.app.name, privacy: .public)")
        // A rollback replaces a bundle and reads the backup store, so it takes
        // the same machine-wide claim an install does. Without it, `duo backups
        // restore` and this could swap the same app at once — the CLI would
        // stand aside for an install and then walk straight into a rollback.
        do {
            try await ProcessInstallLock.shared.claim()
        } catch {
            Log.install.error("rollback blocked by the machine install lock: \(result.app.name, privacy: .public)")
            let message = (error as? LocalizedError)?.errorDescription
                ?? String(describing: error)
            installErrors[id] = message
            failedRestores[id] = .init(message: message, failedOn: result.app.versionSide)
            installing[id] = nil
            return
        }
        do {
            // Awaited, off this actor: `BackupStore.restore` is nonisolated, its
            // `ditto` and swap go through `ChildProcess`, and it hops its own
            // `SecStaticCode…` check. See `BackupStore.restore`.
            // The reporting variant, not the plain one: an input method's
            // dictionary and settings live outside its bundle, so a rollback can
            // succeed at the only thing it returns (a version) and still have
            // left the user with a downgraded input method reading data the newer
            // version wrote. That used to be a log line. See
            // `BackupStore.UserDataOutcome`.
            let outcome = try await BackupStore.restoreReportingUserData(
                forKey: key, over: target, matching: selectedBackup, handoff: handoff)
            let restored = outcome.version
            // The swap has landed; everything below is bookkeeping and needs no
            // exclusion, so hand the claim back rather than holding it through a
            // rescan (same reasoning as the apply permit in `performInstall`).
            await ProcessInstallLock.shared.release()
            // A restart that bailed on a quit dialog said "the new version is
            // already installed", which the swap just made false. Its hand-off stays
            // armed: if the app quits now, it comes back on the restored build
            // (`relayQuitHandoff`). A refusal note covering it does not bring it
            // back: the store no longer owns it (`retractBusyNote`).
            retractRestartNote(id, from: &restartWontQuitNotes)
            AppIconCache.invalidate(target.path)
            guard let updated = await recheck(result) else {
                // See the post-install recheck in `performInstall` for why this
                // does not fall back to the pre-rollback `result`.
                Log.install.error(
                    "rollback done, but could not read back: \(result.app.name, privacy: .public) at \(result.app.path.path, privacy: .public)")
                installErrors[id] = String(
                    localized: "\(result.app.name) could not be read back at its path after the restore.")
                await computeRestartInfo()
                await computeSelfUpdateStaging()
                await refreshBackupIndex()
                installing[id] = nil
                return
            }
            replaceRow(updated)
            await computeRestartInfo()
            await computeSelfUpdateStaging()
            await refreshBackupIndex()
            installing[id] = nil
            // Missing data takes precedence over a warning about future updates.
            // Keep these notes on the settled row. Both the App Store and Doubao
            // can fetch a new update after the restore, even with no cached copy.
            if let note = userDataRestoreNote(outcome.userData, appName: updated.app.name) {
                installNotes[id] = note
            } else if wasFromAppStore {
                installNotes[id] = String(
                    localized: "Restored, but \(updated.app.name) updates through the App Store — it will offer this update again, and re-install it on its own if automatic app updates are on.")
            } else if case .restored = outcome.userData, let build = outcome.inputMethodBuild,
                      updated.app.bundleID == AppScanner.doubaoImeBundleID, updated.app.buildVersion == build,
                      showsRestoredDoubaoBuild(build, for: id) {
                let note = String(
                    localized: "Restored. To keep this version, turn off automatic updates in \(updated.app.name) under Update and Feedback.")
                restoreWarnings[id] = (note, build)
                installNotes[id] = note
            }
            Log.install.info("rollback done: \(updated.app.name, privacy: .public) → \(restored ?? "?", privacy: .public)")
            if needsRestart.contains(updated.id) {
                UpdateNotifier.readyToRestart(app: updated.app.name, version: restored, appID: updated.app.bundleID)
            }
        } catch {
            await ProcessInstallLock.shared.release()
            if selectedBackup != nil { await refreshBackupIndex() }
            Log.install.error("rollback failed: \(result.app.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            installErrors[id] = error.localizedDescription
            failedRestores[id] = .init(message: error.localizedDescription, failedOn: result.app.versionSide)
            installing[id] = nil
        }
    }

    // MARK: - Batch update

    /// Keep batch installs parallel without letting a large update wave saturate
    /// the network, Homebrew, and privileged swap prompts all at once. This is
    /// the batch task group's *spawn* bound; the permits below bound how many
    /// installs actually *run* — including manual clicks that land while a
    /// batch is in progress.
    private static let maxParallelInstalls = 3

    /// The two resources an install consumes at different stages, each with its
    /// own permit:
    ///  - **download (4)** — held only while fetching the update's bytes. The
    ///    network is the high-latency, shared resource, so it gets the most
    ///    slots; but not more — every download host is already sub-capped at 2
    ///    (below), and four simultaneous transfers is plenty for a background
    ///    updater on a home uplink.
    ///  - **apply (2)** — held while extracting, verifying, and swapping the
    ///    bundle. That's disk + privileged work, and the swap is the operation
    ///    that can stack App Management auth prompts. Tightened from the old
    ///    single gate's 3 because applies now actually *fill* their slots — the
    ///    download stage no longer competes for the same permits — and they're
    ///    short (seconds) next to downloads (minutes), so 2 doesn't hold up a
    ///    wave.
    /// Splitting the single gate means a slot never sits idle on the network
    /// while its install extracts and swaps, and vice versa: the download
    /// permit is released before the apply one is taken, so the two stages
    /// pipeline across apps. Every install (manual or batch) draws from this
    /// one pool, so a wave of clicks can't all fire at once.
    private static let installPermits = InstallPermits(downloads: 4, applies: 2)

    /// Every route but the App Store runs through here, sharing the pool above
    /// so the store's fetch still competes for the same budget. The CLI builds
    /// its own with its own pool — the cross-process exclusion is
    /// ``InstallLock``, not these permits.
    private static let installCoordinator = InstallCoordinator(
        permits: installPermits, xcodeDownloader: WebKitXcodeDownloader())

    /// App Store installs serialize to one at a time, regardless of how many rows
    /// the user clicks. They don't fetch bytes we control — they drive the single
    /// App Store UI via AX/mas — so two at once would fight over the same window
    /// (and `MacAppStoreSource` gives them `apps.apple.com` as a `downloadURL` host,
    /// which would otherwise let two share the per-host cap of 2). This dedicated
    /// gate replaces the host gate for App Store rows.
    private static let appStoreInstallGate = AsyncSemaphore(value: 1)

    /// How many concurrent installs may download from a single host. Lower than the
    /// global cap on purpose: same-host downloads compete for that host's bandwidth
    /// and are the ones that trip its rate limiter / WAF.
    private static let maxPerHostInstalls = 2

    /// The storage this per-host gate keys off. `static` because its
    /// predecessor `effectiveHostByApp` was — this move is behaviour-
    /// preserving, not a new design choice. That leaves an asymmetry with
    /// `hostInstallGates` twelve lines down, which is an *instance* property:
    /// learned hosts are process-wide, the gates keyed by them are not. A
    /// second `AppListModel` would share learned hosts but build its own
    /// semaphores from them, doubling `maxPerHostInstalls`'s effective cap per
    /// host — invisible today only because exactly one `AppListModel` is ever
    /// constructed (`DuoUpdaterApp.swift`'s `@State private var model =
    /// AppListModel()`).
    ///
    /// The decision logic itself — which host to key on, and the rationale for
    /// keying by app rather than by feed host — lives in `EffectiveInstallHost`
    /// (Core), where it now runs under `EffectiveInstallHostTests` instead of
    /// only compiling.
    private static var effectiveInstallHost = EffectiveInstallHost()

    /// Remember which host actually served this app's bytes, so its gate keys on
    /// that from its next download on.
    private func recordEffectiveHost(_ result: UpdateResult, finalHost: String?) {
        Self.effectiveInstallHost.learn(
            appID: result.id, feedHost: result.remote?.downloadURL?.host,
            servedBy: finalHost)
    }

    /// One semaphore per download host, created on demand. Main-actor isolated, so
    /// the lookup/insert needs no extra locking. Entries are never evicted — the set
    /// of hosts is tiny and bounded by the installed-app catalog.
    private var hostInstallGates: [String: AsyncSemaphore] = [:]

    private func hostInstallGate(for host: String, appID: String) -> AsyncSemaphore {
        let effective = Self.effectiveInstallHost.host(forApp: appID, feedHost: host)
        if let gate = hostInstallGates[effective] { return gate }
        let gate = AsyncSemaphore(value: Self.maxPerHostInstalls)
        hostInstallGates[effective] = gate
        return gate
    }

    /// Pending updates "Update All" should act on: in-place installs only, no
    /// confirmation gates, and no row that's already busy. Snapshotted up front
    /// so the re-sorting each install triggers can't reshuffle what we iterate.
    private func installAllTargets() -> [UpdateResult] {
        results.filter(isInstallAllTarget)
    }

    private func isInstallAllTarget(_ result: UpdateResult) -> Bool {
        isActionableUpdate(result)
            // `requiresInstaller` too, not just `canAutoInstall`: a vendor `.pkg`
            // (ToDesk, AweSun) sets `requiresManualInstaller`, which excludes it
            // from `canAutoInstall` — so those apps used to be silently absent
            // from "Update All" and could only be updated one row at a time. The
            // download is unattended like any other; only the final hand-off to
            // the system installer needs the user, and `installAll` runs those
            // last (see its phase ordering).
            && result.remote?.vendorInstallerApp == nil
            && (canAutoInstall(result) || requiresInstaller(result))
            && !defersToSelfUpdater(result)
            && UpdatePolicy.installConfirmation(for: result) == nil
            // The row offers Relaunch, not Update (`RowAction.state`), and
            // `runInstall` would refuse it after queueing it anyway. The
            // versioned staged case is already out via `canAutoInstall`.
            && !armedSelfInstallers.contains(result.id)
            // The row offers Restore or Reinstall (`.interruptedInstall`),
            // which is the user's to click; nothing restores by itself.
            && interruptedByPath[result.id] == nil
            && installDisplay.rows[result.id] == nil
            // Xcode joins only with a valid Apple Developer session and with
            // no copy of it running: the archive is fetched through that
            // session, and the installer refuses a running Xcode instead of
            // quitting it. It still runs last and alone (serial, by size) —
            // a multi-gigabyte download and a swap of the toolchain they
            // build with.
            && UpdatePolicy.joinsUpdateAll(
                result, environment: policyEnvironment,
                appleSignIn: isXcodeRow(result) ? AppleDeveloperSession.shared.signInNeed : nil)
    }

    /// Only independent archive/appcast installs run in parallel, and only once
    /// App Management is known granted.
    ///
    /// The switch below is reached ONLY by results `installAllTargets()` already
    /// passed through `canAutoInstall(result) || requiresInstaller(result)` — so
    /// a source `UpdatePolicy` has no case for at all (Toolbox, TestFlight:
    /// always `default: false` on both) never reaches `targets` to
    /// begin with, let alone this function. It isn't mis-scheduled here; it's
    /// simply not a candidate. Xcode Releases is one-click but is kept out of
    /// `installAllTargets()` by name. `requiresInstaller` results are peeled off first
    /// by the guard above (a Vendor/GitHub/Electron `.pkg`, a signed Sparkle
    /// `.pkg`, a Homebrew cask needing the manual installer) — those go through
    /// the system installer, the batch's phase 3, never this switch.
    ///
    /// What can still reach `default: false` here, given the above, is exactly
    /// two sources: Homebrew (shells out to the `brew` CLI, one shared process
    /// per invocation) and App Store (drives `mas` or App Store.app's own UI
    /// automation) — both share a system-level resource a second simultaneous
    /// install would contend with, so they stay serial. Sparkle/Vendor/GitHub/
    /// Electron are independent in-place archive swaps (`InPlaceSwap`) with no
    /// such shared resource, so they run in the bounded parallel window —
    /// Electron joined this list in #192's follow-up: it goes through the exact
    /// same `VendorInstaller`+`InPlaceSwap` pipeline as Vendor/GitHub, so by
    /// this function's own criterion it belongs here, not in `default`. (Whether
    /// parallelizing could race an electron-builder app's own self-updater is a
    /// question this switch was never answering: `defersToSelfUpdater` already
    /// excluded a running one from `targets`, and `UpdatePolicy
    /// .stagedBlocksInstall` is enforced inside `runInstall` itself, which the
    /// parallel and serial paths both call — identically either way.)
    private func canBatchInstallInParallel(_ result: UpdateResult) -> Bool {
        guard !requiresInstaller(result) else { return false }
        guard appManagementStatus == .granted else { return false }
        switch result.remote?.sourceName {
        case "Sparkle", "Vendor", "GitHub", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName:
            return true
        default:
            return false
        }
    }

    private func installInParallel(
        _ targets: [UpdateResult], claims: [String: InstallClaim], limit: Int, queue: InstallBatchQueue
    ) async -> InstallBatchSummary {
        var summary = InstallBatchSummary()
        guard !targets.isEmpty, limit > 0 else { return summary }
        await withTaskGroup(of: InstallAttemptOutcome.self) { group in
            var next = 0
            var inFlight = 0

            func addNext() -> Bool {
                while next < targets.count {
                    let target = targets[next]
                    next += 1
                    // Off the queue already: its row's Cancel, or Cancel All.
                    guard let claim = claims[target.id], queue.start(target.id) else { continue }
                    group.addTask {
                        // `runInstall`, not `install`: the batch already claimed this
                        // target `.queued` up front, so going through `install`'s guard
                        // would reject it as "already in flight".
                        await self.runInstall(target, claim: claim, notify: false, deferBookkeeping: true)
                    }
                    return true
                }
                return false
            }

            while inFlight < limit, addNext() {
                inFlight += 1
            }
            while let outcome = await group.next() {
                summary.record(outcome)
                inFlight -= 1
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if addNext() {
                    inFlight += 1
                }
            }
        }
        return summary
    }

    private func hitAppManagementGate(_ result: UpdateResult) -> Bool {
        installErrors[result.id]?.contains("App Management permission") == true
    }

    /// Install every pending update we can apply without a confirmation gate —
    /// skipping major upgrades (license-boundary warning), Toolbox / TestFlight
    /// (managed elsewhere), and anything ignored or version-skipped. Independent
    /// Sparkle/Vendor/GitHub swaps may run with a bounded parallel window; App Store
    /// and Homebrew entries run serially because they share global tools/UI
    /// automation; vendor `.pkg` updates run last, since they end in a system
    /// installer window that interrupts the user. The shared restart/staging/backup
    /// sweep runs once after the whole batch has settled.
    func installAll() async {
        // Say WHY, like `refresh` and `refreshLocal` do. A notification banner's
        // "Update All" routes straight here, so a tap that lands while a check or a
        // refresh is running is otherwise a banner that dismisses with nothing
        // installed and nothing logged. Asked twice: here, so a second tap while
        // this one waits below is answered at once, and again after the wait.
        guard listActivity.canInstallAll else {
            Log.app.info("update all: skipped — \(String(describing: self.listActivity), privacy: .public)")
            return
        }
        // The filter below reads `helperEnabled`, which `refreshPermissionStatus()`
        // no longer updates before returning. Awaited here, ahead of the second
        // guard, so nothing suspends between that guard and `isInstallingAll =
        // true`. The header greys the button for the wait.
        isStartingInstallAll = true
        guard await installSpace.refresh(reclaimingDownloads: true) else {
            isStartingInstallAll = false
            Log.install.notice("update all: deferred — below the free-space floor")
            return
        }
        let helperWait = ContinuousClock.now
        await refreshHelperStatus()
        isStartingInstallAll = false
        Log.app.info("update all: helper status read in \(String(describing: ContinuousClock.now - helperWait), privacy: .public)")
        guard listActivity.canInstallAll else {
            Log.app.info("update all: skipped — \(String(describing: self.listActivity), privacy: .public)")
            return
        }
        refreshPermissionStatus()
        // The filter below consults `defersToSelfUpdater`, which reads the running
        // set. That set is only maintained by NSWorkspace launch/terminate
        // notifications, which this menu-bar app misses while App-Napped — so a
        // stale "still running" under `.deferWhenRunning` would drop an app from the
        // batch here, before it ever reaches the live re-check in `performInstall`,
        // and the result would be no install and no diagnostic. Refresh first so the
        // pre-filter and the per-install decision are made on the same facts.
        refreshRunningApps()
        let targets = installAllTargets()
        guard !targets.isEmpty else { return }
        isInstallingAll = true
        defer { batchManualRecovery.removeAll() }
        appManagementPermissionPrompt.reset()
        helperApprovalPrompt.reset()
        // Claim every target `.queued` up front so each row shows a queued spinner
        // immediately — not a still-clickable "Update" button that would otherwise let
        // a manual tap race the batch — for the whole queue, not just the few currently
        // running. `runInstall` (below) skips the per-call claim since we made it here;
        // the gates still pace the actual work. Anything we claim but never run (a
        // cancelled batch, or serial targets after an App Management gate breaks the
        // loop) is released in the `defer` so no row is left with a phantom spinner.
        // Each target's claim on its row (`InstallRowRuns`).
        var claims: [String: InstallClaim] = [:]
        for target in targets {
            installErrors[target.id] = nil  // clear a prior attempt's error up front (see `install`)
            installNotes[target.id] = nil
            installing[target.id] = .queued
            installCancels[target.id] = .available
            claims[target.id] = InstallClaim(rowRuns.claim(target.id), result: target)
        }
        let queue = InstallBatchQueue(targets.map(\.id))
        batchQueue = queue
        batchClaims = claims.mapValues(\.run)
        defer {
            isInstallingAll = false
            isCancellingAll = false
            cancelAllPhase = nil
            batchQueue = nil
            batchClaims = [:]
            appManagementPermissionPrompt.reset()
            // Not a row its own Cancel released and a click queued again
            // since: that click's claim is the row's latest now.
            for target in targets where installing[target.id] == .queued
                && claims[target.id].map({ rowRuns.isLatest(target.id, $0.run) }) == true {
                installing[target.id] = nil
                installCancels[target.id] = nil
            }
            // The batch is the LAST thing to clear `isInstallingAll`, so every
            // `releaseRowOrder` inside it — each `runInstall`'s, each restart's — was
            // still gated by this flag and no-opped. Without a release here the frozen
            // order outlives the batch: a batch of running apps never calls
            // `markJustUpdated` at all (they settle as `.awaitingBatchRestart`), so the
            // two-second confirmation, the usual release point, never exists either.
            releaseRowOrder()
        }

        // Three phases, in this order:
        //   1. parallel  — independent in-place swaps, bounded window
        //   2. serial    — Homebrew / App Store: share global tools and UI automation
        //   3. installer — vendor `.pkg`: hands off to the system installer, which
        //                  opens a window and asks for an admin password
        // Phase 3 goes last so every unattended update is already done before
        // anything interrupts the user. Note the hand-off is fire-and-forget: we
        // can't observe the system installer finishing, so two pkg updates in one
        // batch open two Installer windows back to back rather than queueing.
        // Within each phase, sort smallest download first: a 400 MB update
        // shouldn't occupy a slot while nine 20 MB ones queue behind it. Unknown
        // sizes sort neutrally (see `InstallBatchOrdering`).
        let parallelTargets = InstallBatchOrdering.sortByDownloadSize(targets.filter(canBatchInstallInParallel))
        let rest = targets.filter { !canBatchInstallInParallel($0) }
        let serialTargets = InstallBatchOrdering.sortByDownloadSize(rest.filter { !requiresInstaller($0) })
        let installerTargets = InstallBatchOrdering.sortByDownloadSize(rest.filter(requiresInstaller))
        let limit = min(Self.maxParallelInstalls, parallelTargets.count)
        Log.app.info("update all: \(targets.count, privacy: .public) apps, parallel=\(parallelTargets.count, privacy: .public), serial=\(serialTargets.count, privacy: .public), installer=\(installerTargets.count, privacy: .public), parallelism=\(limit, privacy: .public)")
        // Count only the installs that actually happened — `runInstall` reports
        // `.notInstalled` for already-current/early-out/error and
        // `.handedOffToSystemInstaller` for a `.pkg` whose Installer window the user
        // has yet to drive — so the summary banner is exact. Cancelled ones are
        // counted apart, with the targets a cancel kept from starting at all.
        var summary = await installInParallel(parallelTargets, claims: claims, limit: limit, queue: queue)
        for target in serialTargets + installerTargets {
            if Task.isCancelled || queue.isCancelled { break }
            // Off the queue already: its row's Cancel.
            guard queue.start(target.id) else { continue }
            // `runInstall`, not `install`: the target is already claimed above.
            guard let claim = claims[target.id] else { continue }
            summary.record(await runInstall(target, claim: claim, notify: false, deferBookkeeping: true))
            if hitAppManagementGate(target) {
                Log.app.info("update all: stopping serial batch after App Management gate")
                break
            }
        }
        // The shared post-install sweep, run once for the whole batch rather than
        // per app (`deferBookkeeping: true` above): each pass is independent of which
        // app just installed, and running it inline made every finished row linger at
        // 100% while the next install waited on it (most visibly the `lsappinfo`
        // restart probe, which can stall right after a wave of relaunches). A full
        // local rescan (not just the restart/staging/backup flags) so an app that
        // self-updated *externally* while the batch ran — Chrome's Keystone applying a
        // new build during the "Update All" — is re-evaluated and clears, instead of
        // keeping its stale "update available" row until the next backstop tick. Safe
        // here: every install in the batch has finished. A row install clicked on its
        // own may still run, or land while this reads the disk: its row keeps what
        // its install wrote (`InstallOwnership`), not this scan's read of it.
        await performLocalRescan(unattended: false)
        await installSpace.refresh()
        // The authoritative process-version sweep inside `performLocalRescan` has
        // now converted these provisional states into `needsRestart` (or proved the
        // app stopped meanwhile). From here the normal Restart state owns the row.
        pendingBatchRestart.removeAll()
        // Auto-restart the apps this batch just updated and left awaiting a restart,
        // so "Update All" doesn't leave a pile of "Relaunch" buttons (the per-app
        // path defers to here in a batch). Only the apps we actually touched — not
        // a pre-existing badge from some background self-update — and graceful, the
        // same as the single-app flow. Done after the shared sweep above so
        // `needsRestart` is current.
        if prefs.autoRestartAfterUpdate {
            for target in targets where needsRestart.contains(target.id) && !batchManualRecovery.contains(target.id) {
                if Task.isCancelled { break }
                await restart(target)
            }
            // Also flush any apps that already staged a self-update and are only
            // waiting on a relaunch (the "Relaunch" rows, e.g. Claude's ShipIt).
            // These are never install targets — `installAllTargets` requires
            // `hasUpdate`, and a staged row has none — so they'd otherwise sit
            // untouched after "Update All". Relaunching them can't collide with the
            // batch: the installs are done, and the app's own updater does the swap
            // (on quit, or for Spotify on the reopen `relaunchStagedUpdate` does).
            // Scoped to the same `autoRestartAfterUpdate` opt-in as the restart
            // loop above, since it quits running apps. Ignored apps and skipped
            // staged versions are left alone (`batchRelaunchesStaged`). `results`
            // is iterated as it stood when this loop began, so each `result` is
            // that snapshot even after earlier relaunches rescan their rows; only
            // `pendingSelfUpdate` and the prefs are read live per row.
            // Held for the whole walk: see `batchRelaunchInFlight`.
            batchRelaunchInFlight = true
            for result in results where !batchManualRecovery.contains(result.id) && UpdatePolicy.batchRelaunchesStaged(
                result,
                staged: pendingSelfUpdate[result.id],
                isIgnored: prefs.isIgnored(result.app),
                isVersionSkipped: { prefs.isVersionSkipped(result.app, version: $0) }) {
                // Nothing new after Cancel All: these relaunches are no
                // install's wrap-up.
                if Task.isCancelled || queue.isCancelled { break }
                await relaunchStagedUpdate(result)
            }
            batchRelaunchInFlight = false
            startOwedBackupTransferIfIdle()
        }
        // Cancel All took every target it had not started off the queue, and a
        // row's Cancel took its own; a cancel of the batch's task leaves them on
        // it, never started.
        summary.recordCancelledBeforeStart(
            Task.isCancelled ? targets.count - summary.attempted : queue.cancelledBeforeStart)
        // Nothing updated, nothing to announce: a cancel posts no banner.
        if prefs.notifyOnUpdates && summary.updated > 0 {
            UpdateNotifier.batchUpdated(count: summary.updated, cancelled: summary.cancelled)
        }
    }

    /// Whether to show the batch button: no refresh, scan, check or batch in
    /// flight (row installs do not hide it), and more than one app
    /// it would act on. Both halves live in `ListActivity.canOfferUpdateAll`.
    var canUpdateAll: Bool {
        listActivity.canOfferUpdateAll(targetCount: installAllTargets().count)
    }

    /// Re-derive `installDisplay` from the install tables, and wake again when a
    /// stage that is waiting for its turn, or a "Cancelling…", is due.
    private func smoothInstallRows() {
        let rows = installRowSmoothing.update(
            stages: installing, cancels: installCancels, now: .now)
        installDisplay.apply(rows)
        if isCancellingAll {
            let phase = rows.cancelAllPhase(holding: cancelAllPhase)
            if phase != cancelAllPhase { cancelAllPhase = phase }
        }
        installRowWake?.cancel()
        installRowWake = rows.nextWake.map { due in
            Task { @MainActor [weak self] in
                // cancel-ok: a superseded wake is cancelled on purpose; the next
                // table change has already re-derived the rows.
                try? await Task.sleep(until: due, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.smoothInstallRows()
            }
        }
    }

    /// A row's Cancel. A target "Update All" has not started leaves its queue
    /// at once; a running install is cancelled through the registry
    /// (`InstallJobs.cancel`), which refuses once it is committing. Refused is
    /// no error (§5.8): the registry logs it, and the row says the install is
    /// already finishing. A job that ended meanwhile needs nothing.
    func cancelInstall(_ result: UpdateResult, stopBeforeRetry: Bool = false) {
        let id = result.id
        guard stopBeforeRetry || installCancels[id] == .available else { return }
        switch rowRuns.cancel(id, queue: batchQueue) {
        case .tookOffTheQueue:
            _ = InstallAttemptOutcome.cancelled(result.app, at: .queued)
            installing[id] = nil
            installCancels[id] = nil
        case .stopsBeforeItStarts:
            // Waiting for the previous run's tail: no job of its own yet, and
            // the registry's is the previous run's.
            installCancels[id] = .cancelling
        case .registeredJob:
            let answer = InstallJobs.cancel(id, stopBeforeRetry: stopBeforeRetry)
            installCancels[id] = InstallCancelState.after(answer, claimed: installing[id] != nil)
        }
    }

    /// "Cancel All" while "Update All" runs: the targets it has not started are
    /// taken off its queue, the ones preparing are cancelled, and the ones
    /// committing finish (`InstallBatchQueue.cancelAll`).
    func cancelInstallAll() {
        guard isInstallingAll, !isCancellingAll, let queue = batchQueue else { return }
        // A target whose row was clicked again since is left to that click; one
        // queued behind its row's earlier run has no job yet, and the
        // registered one is that earlier run's wrap-up, which must not be cut.
        let (reclaimed, behind) = rowRuns.batchCancel(batchClaims)
        let (removed, answers, spared) = queue.cancelAll(sparing: behind.union(reclaimed))
        for id in spared where behind.contains(id) && installCancels[id] == .available {
            installCancels[id] = .cancelling
        }
        Log.app.info("update all: cancel all — \(removed.count, privacy: .public) not started, \(answers.count, privacy: .public) started")
        for id in removed {
            if let target = results.first(where: { $0.id == id }) {
                _ = InstallAttemptOutcome.cancelled(target.app, at: .queued)
            }
            if installing[id] == .queued { installing[id] = nil }
            installCancels[id] = nil
        }
        // A committing one's Cancel is greyed already and stays so; one whose
        // grey had not landed yet says it is finishing.
        for (id, answer) in answers where installCancels[id] == .available {
            installCancels[id] = InstallCancelState.after(answer, claimed: installing[id] != nil)
        }
        // Set only now, with every table above as Cancel All leaves it: each
        // write there re-derives the rows, and a title taken from a halfway
        // state — two queued targets, one removed — would read "Finishing…"
        // and be held once the second went (`cancelAllPhase(holding:)`). Said
        // at once, whether or not a table above changed.
        isCancellingAll = true
        smoothInstallRows()
    }

    // MARK: - Interrupted installs

    /// Re-read the installs an earlier run cut off, and give the rows of the
    /// apps they left gone the icon of the copy they would be restored from.
    private func refreshInterruptedInstalls() {
        let now = InstallJournal.interruptedInstalls()
        guard now != interruptedInstalls else { return }
        interruptedInstalls = now
        var byPath: [String: Bool] = [:]
        for item in now {
            let hasWayBack = item.restoreFrom != nil
            for path in [item.appPath.path, item.appPath.standardizedFileURL.path] {
                byPath[path] = (byPath[path] ?? false) || hasWayBack
            }
            if let source = item.iconSource, source != item.appPath {
                AppIconCache.standIn(for: item.appPath.path, from: source.path)
            }
        }
        interruptedByPath = byPath
    }

    private func userDataRestoreNote(_ outcome: BackupStore.UserDataOutcome, appName: String) -> String? {
        switch outcome {
        case .notApplicable, .restored:
            return nil
        case .noSnapshot:
            return String(localized: "\(appName) is back at the earlier version, but its dictionary and settings are not — this restore point has no copy of them.")
        case .failed:
            return String(localized: "\(appName) is back at the earlier version, but restoring its dictionary and settings failed — they are still what the newer version left.")
        case .partial(let restored, let missing):
            return String(localized: "\(appName) is back at the earlier version. Input method data locations restored: \(restored). Could not restore: \(missing).")
        }
    }

    /// The cut-off install of `result`'s app, when there is one.
    func interruptedInstall(for result: UpdateResult) -> InstallJournal.InterruptedInstall? {
        guard !interruptedInstalls.isEmpty else { return nil }
        let path = result.app.path.standardizedFileURL.path
        return interruptedInstalls.first { $0.appPath.standardizedFileURL.path == path }
    }

    /// Rows for the cut-off installs whose app the scan has none for — gone,
    /// or unreadable (`InterruptedInstallRows`). Both windows list them with
    /// the scanned rows; they are not in `results`, which every scan rewrites
    /// and every check and batch walks.
    var interruptedStandIns: [UpdateResult] {
        guard !interruptedInstalls.isEmpty else { return [] }
        return InterruptedInstallRows.standIns(interruptedInstalls, scanned: results)
    }

    /// An interrupted row's Restore. What is there now is looked at first
    /// (`InstallJournal.restoreInterrupted`): a `mas` install records no child
    /// to wait for, so the store may have finished writing the app since its
    /// verdict, and then there is nothing to restore — the row is refreshed.
    /// Otherwise the same restore `duo backups restore` runs, from the copy
    /// the journal points at; it clears the interrupted install.
    func restoreInterrupted(_ result: UpdateResult) async {
        let id = result.id
        guard canRollback(id) else {
            Log.install.notice("restore: \(result.app.name, privacy: .public) is busy — ignoring")
            return
        }
        let bundleClaim = beginBundleChange(id, .rollback)
        defer { endBundleChange(id, token: bundleClaim) }
        installErrors[id] = nil
        installNotes[id] = nil
        installing[id] = .installing
        pinRowOrder()
        defer { releaseRowOrder() }
        Log.install.info("restore interrupted: \(result.app.name, privacy: .public)")
        do {
            switch try await InstallJournal.restoreInterrupted(at: result.app.path) {
            case .restored(let outcome):
                Log.install.info("restore interrupted done: \(result.app.name, privacy: .public) → \(outcome.version ?? "?", privacy: .public)")
                AppIconCache.invalidate(result.app.path.path)
                installNotes[id] = userDataRestoreNote(outcome.userData, appName: result.app.name)
            case .noLongerInterrupted:
                Log.install.notice("restore interrupted: \(result.app.name, privacy: .public) reads again — nothing restored")
            case .stillRunning(let pid):
                installErrors[id] = String(localized: "An earlier update of \(result.app.name) is still running (process \(Int(pid))). Try again once it has finished.")
            case .deferred:
                installErrors[id] = InstallLock.Failure.heldByAnother(pid: nil).errorDescription
            case .noWayBack:
                // Nothing to restore from after all: the row turns to what it
                // offers without one once the list is read again below.
                Log.install.notice("restore interrupted: \(result.app.name, privacy: .public) has nothing to restore from")
            }
        } catch {
            Log.install.error("restore interrupted failed: \(result.app.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            installErrors[id] = error.localizedDescription
        }
        refreshInterruptedInstalls()
        installing[id] = nil
        // A gone app is not in `results` until a scan finds it again: now, or
        // once the installs running meanwhile are through (`refreshLocal`'s
        // rule, and its drain).
        if installing.isEmpty, !isInstallingAll, !isChecking {
            await performLocalRescan(unattended: false)
        } else {
            localRescanDeferred = true
        }
    }

    // MARK: - Ignore / skip

    /// Whether a row's menu offers the "When Homebrew has no update" choice:
    /// brew answered for it, or the copy already carries its own choice.
    func offersBrewFallbackChoice(_ result: UpdateResult) -> Bool {
        result.homebrewSourceIdentifier != nil || result.remote?.sourceName == "Homebrew"
            || prefs.brewFallback.override(for: InstallPreferenceKey.key(for: result.app)) != nil
    }

    /// The default also turns on for an official self-updating cask or Athas
    /// after the user has chosen its Beta channel.
    func brewFallbackChecksByDefault(for result: UpdateResult) -> Bool {
        prefs.brewFallback.checksOtherSourcesByDefault(
            selfUpdating: result.homebrewSelfUpdating,
            followsAppChannel: BrewFallbackPolicy.followsSelectedBeta(result.app, cask: result.homebrewSourceIdentifier))
    }

    func brewFallbackOverride(for result: UpdateResult) -> BrewFallbackPolicy.Override? {
        prefs.brewFallback.override(for: InstallPreferenceKey.key(for: result.app))
    }

    func setBrewFallbackOverride(_ choice: BrewFallbackPolicy.Override?, for result: UpdateResult) {
        guard prefs.brewFallback.takesChoice(
            choice, for: InstallPreferenceKey.key(for: result.app),
            rowWithheld: result.brewFallbackWithheldForSigning)
        else { return }
        prefs.setBrewFallbackOverride(choice, for: result.app)
        Task { await retry(result) }
    }

    /// The Settings default changed: re-check the brew rows that follow it, so
    /// they move to (or back from) another source now rather than next round.
    /// A self-updating cask's row checks other sources either way.
    func brewFallbackDefaultChanged() {
        let targets = results.filter {
            offersBrewFallbackChoice($0) && brewFallbackOverride(for: $0) == nil && !$0.homebrewSelfUpdating
                && installing[$0.id] == nil && prefs.deservesCheck($0.app)
        }
        guard !targets.isEmpty else { return }
        let checkedWith = prefs.brewFallbackByDefault
        Task {
            for target in targets { installing[target.id] = .checking }
            let updated = await recheckMany(targets)
            for target in targets where installing[target.id] == .checking {
                installing[target.id] = nil
            }
            for row in updated { replaceRow(row) }
            Log.app.notice("brew fallback default → \(checkedWith, privacy: .public): re-checked \(updated.count, privacy: .public) row(s)")
            // Flipped back while these rows were checking: that change skipped
            // them as busy, and they now hold answers for the old default.
            if prefs.brewFallbackByDefault != checkedWith { brewFallbackDefaultChanged() }
        }
    }

    /// Menu actions can outlive a rescan. Match the same copy, even if rows moved.
    func ignoreAndHide(_ result: UpdateResult) {
        guard let current = results.first(where: { $0.id == result.id }),
              current.app.bundleID == result.app.bundleID,
              interruptedInstall(for: current) == nil else { return }
        let alreadyIgnored = prefs.isIgnored(current.app)
        prefs.ignoreAndHide(current.app, among: results)
        if !alreadyIgnored { ignoreChanged(current, nowIgnored: true) }
    }

    /// Toggle whether this app is hidden from update checks entirely.
    func toggleIgnore(_ result: UpdateResult) {
        let nowIgnored = !prefs.isIgnored(result.app)
        prefs.setIgnored(nowIgnored, result.app)
        ignoreChanged(result, nowIgnored: nowIgnored)
    }

    private func ignoreChanged(_ result: UpdateResult, nowIgnored: Bool) {
        syncDockBadge()
        if nowIgnored {
            // A "Relaunch to apply it" banner already sitting in Notification Center
            // outlives the ignore on its own — clearing notifications isn't what
            // anyone does next after ignoring an app. Withdrawn, not just cleared,
            // so un-ignoring can announce it again.
            withdrawStagedNudge(result)
        } else {
            // Un-ignoring has to ask. While the app was ignored no refresh spent a
            // request on it, so its row carries no remote at all — without this it
            // would sit at the bare source hint until the next scheduled check, up
            // to an hour of a row that reads as broken right after the user asked
            // to see it again.
            Task { await recheckAfterUnignore(result) }
        }
        // Un-ignoring an app with a staged build brings its relaunch nudge back,
        // once — the ignore withdrew the ledger entry, so this is a real announce
        // rather than a no-op. (Ignoring posts nothing: `nudgeableStaged` gates on
        // it, and the withdrawal above has already run.)
        notifyStagedRelaunches()
        Log.app.info("\(nowIgnored ? "ignore" : "unignore", privacy: .public): \(result.app.name, privacy: .public)")
    }

    /// A `duo unignore` from another process made rows visible again: re-check
    /// the copies it names, exactly as the row's own un-ignore does. A key that
    /// matches no row names a copy installed while it was hidden, which no scan
    /// has listed yet — rescan first, then look again.
    private func recheckExternallyUnignored(_ keys: Set<String>) async {
        var affected = results.filter { keys.contains($0.id) || keys.contains(InstallPreferenceKey.key(for: $0.app)) }
        if affected.isEmpty {
            await performLocalRescan(unattended: false)
            affected = results.filter { keys.contains($0.id) || keys.contains(InstallPreferenceKey.key(for: $0.app)) }
        }
        for result in affected { await recheckAfterUnignore(result) }
    }

    /// Re-check one app the moment it stops being ignored, so the row it comes back
    /// to is a real verdict rather than the blank one an ignored app carries.
    private func recheckAfterUnignore(_ result: UpdateResult) async {
        guard installing[result.id] == nil else { return }
        installing[result.id] = .checking
        // See `refreshRow`'s comment: a nil recheck keeps the existing row
        // rather than dropping it.
        guard let updated = await recheck(result) else {
            installing[result.id] = nil
            Log.app.info(
                "unignore re-check: \(result.app.name, privacy: .public) — no readable bundle found; row kept")
            return
        }
        installing[result.id] = nil
        replaceRow(updated)
        syncDockBadge()
        Log.app.info(
            "unignore re-check: \(updated.app.name, privacy: .public) → \(String(describing: updated.status), privacy: .public)")
    }

    /// Whether this row is demoted to "Open" purely because the user dismissed its
    /// administrator prompt — the only state the context-menu item below can undo.
    func isElevationDeclined(_ result: UpdateResult) -> Bool {
        UpdatePolicy.elevationDeclined(result, settings: policySettings, environment: policyEnvironment)
    }

    /// Retire a declined administrator prompt, so the row offers Update again and
    /// the next click re-asks. The way back out of the declined state: without it,
    /// one dismissed panel would permanently and silently downgrade the app to
    /// detection-only, with nothing in the UI saying why or how to undo it.
    func allowElevatedInstall(_ result: UpdateResult) {
        prefs.setElevationDeclined(false, result.app)
        installErrors[result.id] = nil
        Log.app.info("re-allowing administrator installs for \(result.app.name, privacy: .public)")
    }

    /// Decline the currently-offered version for this app; a newer one still shows.
    func skipThisVersion(_ result: UpdateResult) {
        // The PAIR, so the record says which build was declined. Recorded as the
        // marketing string alone, a skip on an app that ships many builds under
        // one name silenced every later build of it, permanently and across
        // restarts. See `VisibilityRules.skipKey`.
        let version = result.remote?.versionSide ?? VersionSide()
        guard !version.isEmpty else { return }
        prefs.skipVersion(version, result.app)
        syncDockBadge()
        // A "Relaunch to apply it" banner already in Notification Center is for the
        // version just declined (a banner only exists while the staged build is the
        // latest, i.e. this very version), so it must not outlive the skip.
        //
        // Cleared, NOT withdrawn — unlike ignoring. The skip is recorded against the
        // offered `remote.versionSide` (as `VisibilityRules.skipKey`, a
        // marketing+build pair — NOT the display string), while the gate that has to
        // hold afterwards (`VisibilityRules.isVersionSkipped`, through
        // `nudgeableStaged`) is asked about `staged.versionSide`. Two different
        // values, and `isVersionSkipped` compares their keys exactly where
        // `actionableStaged` compares versions. Where those keys differ — a build
        // the offer carried and the staged copy does not, "1.2" against "1.2.0" —
        // forgetting the ledger entry would let the very next staging pass post a
        // banner for the version the user just skipped. The entry is the belt behind
        // those braces. The cost is that un-skipping doesn't bring the banner back;
        // the row and the badge do.
        UpdateNotifier.clearSelfDownloaded(appID: result.id)
        Log.app.info("skip \(VisibilityRules.skipKey(version), privacy: .public): \(result.app.name, privacy: .public)")
    }

    // MARK: - Background scheduler

    /// One-time UI wiring, run when the menu first appears: hand the "show updates"
    /// action to the notification controller. The background loop itself is armed at
    /// launch (in `init`), not here, so the app checks on schedule even if its menu
    /// is never opened. Idempotent.
    private var started = false
    func start(showUpdates: @escaping @Sendable @MainActor () -> Void) {
        guard !started else { return }
        started = true
        NotificationController.shared.setOnShowUpdates(showUpdates)
    }

    /// Logged once, the first time we read permission state, so a "why didn't it
    /// install" can be traced to a missing grant. App Management comes from the private
    /// TCCAccessPreflight SPI (`.unknown` if that SPI ever goes away).
    @ObservationIgnored private var didLogPermissions = false
    private func logPermissionsOnce() {
        guard !didLogPermissions else { return }
        didLogPermissions = true
        Log.app.info("permissions: accessibility=\(self.accessibilityTrusted, privacy: .public) appManagement=\(String(describing: self.appManagementStatus), privacy: .public) fullDiskAccess=\(String(describing: self.fullDiskAccessStatus), privacy: .public)")
    }


    /// Drop the App Nap opt-out (if held). Called when switching to manual, where
    /// there's no loop to keep alive.
    private func releaseNapAssertion() {
        if let napAssertion {
            ProcessInfo.processInfo.endActivity(napAssertion)
            self.napAssertion = nil
        }
    }

    /// (Re)arm the background auto-check loop from the current frequency setting.
    /// Called at launch and whenever the user changes the frequency. A "manual"
    /// frequency tears the loop down entirely.
    ///
    /// The loop schedules each check *relative to `lastCheck`* (persisted across
    /// launches) and checks **before** sleeping, so a cold start whose last check is
    /// already overdue runs one right away instead of waiting a full interval.
    func reschedule() {
        scheduler?.cancel()
        guard let interval = prefs.checkFrequency.interval else {
            remoteLinux.stopBackgroundChecks()
            scheduler = nil
            releaseNapAssertion()  // manual mode → let the app nap freely
            Log.app.info("scheduler: manual — no background checks")
            return
        }
        // Keep the app out of App Nap while a periodic check is armed, so the loop's
        // sleeps actually fire when no window is open (see `napAssertion`).
        if napAssertion == nil {
            napAssertion = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Periodic update checks")
        }
        Log.app.info("scheduler: every \(Int(interval), privacy: .public)s (last check \(self.lastCheck.map { "\(Int(-$0.timeIntervalSinceNow))s ago" } ?? "never", privacy: .public))")
        scheduler = Task { [weak self] in
            var isFirstCheck = true
            while !Task.isCancelled {
                guard let self else { return }
                // The arithmetic — the launch floor, the due time, and the
                // run-now case for a cold launch with nothing in memory — is
                // `CheckSchedule.nextWait` in Core, where it is executed.
                let wait = CheckSchedule.nextWait(
                    now: .now, lastCheck: self.lastCheck, interval: interval,
                    isFirstCheck: isFirstCheck, hasResults: !self.results.isEmpty)
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled else { return }
                }
                // Skip this tick — without running it — when offline (lid closed,
                // no Wi-Fi) or busy (manual check / install in flight). Offline is
                // the important case: a check would fail every networked source,
                // litter the list with retry rows, and still reset `lastCheck` so
                // the next tick sleeps a full interval into a missed check. By
                // deferring we leave `lastCheck` untouched, stay overdue, and
                // re-evaluate on a short backoff — so the moment connectivity
                // returns the next tick (≤60s away) runs the check immediately.
                // A path in Low Data Mode or an expensive one (a hotspot) defers
                // the same way (#898): this check is discretionary work.
                let path = NetworkMonitor.shared.path
                let deferral = CheckSchedule.tickDeferral(path: path, canRefresh: self.canRefresh)
                if deferral == nil {
                    Log.app.info("scheduler: tick — running background check")
                    // Checks are running again: a "suspended" banner is no longer
                    // true. Not only this run's — one posted before a quit or a
                    // restart would otherwise outlive the run that could withdraw it.
                    // Withdrawing a banner that is not there is a no-op.
                    UpdateNotifier.clearChecksSuspended()
                    self.remoteLinux.backgroundCheck()
                    await self.backgroundRefresh(automaticallyInstall: true)
                    isFirstCheck = false
                } else {
                    let why = deferral ?? "busy"
                    Log.app.info("scheduler: tick deferred (\(why, privacy: .public)) — retrying in 60s")
                    // Said once per run, at the first tick that was due and did not
                    // run — the user's own interval is the debounce. Same switch as
                    // the updates banner: it is a background notice they did not ask for.
                    if CheckSchedule.announcesDeferral(
                        of: path.restriction, alreadyAnnounced: self.announcedCheckDeferral),
                       self.prefs.notifyOnUpdates, let reason = path.restriction {
                        self.announcedCheckDeferral = true
                        Log.app.info("scheduler: notified that checks are suspended (\(why, privacy: .public))")
                        UpdateNotifier.checksSuspended(reason)
                    }
                    // The only back-off on this path, and the condition that reaches it
                    // is decided elsewhere: `CheckSchedule.nextWait` returns 0 for a cold
                    // launch with an empty list, and a deferred tick leaves both
                    // `isFirstCheck` and `lastCheck` untouched — so the next call answers
                    // 0 again. Cold launch plus no network lands exactly here. Do not
                    // remove this sleep on the grounds that the wait above covers it.
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }

    private(set) var automaticPassIsInstalling = false
    private var stoppingAutomaticUpdatesForQuit = false
    private var cancelAutomaticRow: (() -> Void)?

    func stopAutomaticUpdatesForQuit() {
        stoppingAutomaticUpdatesForQuit = true
        cancelAutomaticRow?()
    }

    private var automaticUpdatesAllowed: Bool {
        prefs.automaticUpdates
            && prefs.checkFrequency.interval != nil
            && NetworkMonitor.shared.hasObservedPath
            && NetworkMonitor.shared.path.allowsDiscretionaryTraffic && !Task.isCancelled
    }

    /// Only ledger-backed holds on updates we would otherwise try automatically.
    /// Use the same capacity snapshot as the pass, without rechecking the disk.
    func currentAutomaticUpdateHolds(now: Date) -> [AutomaticUpdateHold] {
        guard prefs.automaticUpdates, prefs.checkFrequency.interval != nil else { return [] }
        let ledger = prefs.runningAppUpdateLedger
        let freeBytes = installSpace.capacity.freeBytes
        return results.compactMap { result in
            guard let version = Self.automaticOfferVersion(result.remote),
                  let reason = ledger.holdReason(for: prefs.key(for: result.app), version: version,
                                                 legacyVersion: result.remote?.displayVersion,
                                                 now: now, freeBytes: freeBytes),
                  isInstallAllTarget(result), prefs.automaticUpdateMode(result.app) != .never,
                  installsAutomatically(result) == true else { return nil }
            return AutomaticUpdateHold(id: result.id, name: result.app.name, fromVersion: result.app.shortVersion ?? "",
                                       toVersion: version, reason: reason.message)
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    // Attempt-local versions, refreshed by the pre-install recheck and the
    // successful disk readback. Only the automatic caller owns these entries.
    private var automaticInstallVersions: [String: (from: String, to: String, attemptedOffer: RemoteVersion?)] = [:]
    @TaskLocal private static var recordConfirmedAutomaticOffer: (@MainActor @Sendable (UpdateResult) async -> Void)?

    private static func automaticOfferVersion(_ remote: RemoteVersion?) -> String? {
        guard let remote else { return nil }
        guard let build = remote.version else { return remote.displayVersion }
        let marketing = remote.shortVersion.map {
            UpdateResult.droppingTrailingBuild($0, build: build, allowUnspaced: true)
        }
        return VersionSide(marketing: marketing, build: build).text(withBuild: true)
    }

    private func recordAutomaticInstallFailure(
        _ result: UpdateResult, failure: AutomaticUpdateFailurePolicy.Failure
    ) {
        let key = prefs.key(for: result.app)
        let now = Date()
        // A pre-install recheck may have replaced this pass's selected offer.
        // Use its actual attempted version when it is known. An early-out with
        // no attempted version stays attached to the originally selected offer;
        // it is not evidence that a newer version was attempted.
        let offer = automaticInstallVersions[result.id]?.attemptedOffer ?? result.remote
        let version = Self.automaticOfferVersion(offer) ?? ""
        _ = prefs.runningAppUpdateLedger.observe(key, version: version, legacyVersion: offer?.displayVersion, now: now)
        prefs.runningAppUpdateLedger.recordFailure(key, failure: failure, now: now)
    }

    private func recordAutomaticUpdate(_ result: UpdateResult, status: String, reason: String? = nil,
                                       versions: (from: String, to: String)? = nil,
                                       correlation: [String: String] = [:]) async {
        var payload: [String: String] = [
            "appID": result.id, "appName": result.app.name,
            "fromVersion": versions?.from ?? result.app.shortVersion ?? "",
            "toVersion": versions?.to ?? Self.automaticOfferVersion(result.remote) ?? "",
            "trigger": "automatic", "status": status, "reason": reason ?? ""
        ]
        payload.merge(correlation) { _, new in new }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        await eventStore.append(DuoEvent(payload: .unknown(kind: "automaticUpdate", json: json)))
        await eventStore.flush()
    }

    private func automaticallyInstallUpdates() async {
        await NestedAppGuard.$privilegedExecutablePath.withValue(HelperProcessIdentityReader.live.read) {
            await performAutomaticUpdates()
        }
    }

    private var canContinueAutomaticPass: Bool {
        !stoppingAutomaticUpdatesForQuit && automaticUpdatesAllowed
    }

    private func performAutomaticUpdates() async {
        guard canContinueAutomaticPass, canRefresh else { return }
        guard await installSpace.refresh(reclaimingDownloads: true) else {
            Log.install.notice("automatic updates: deferred — below the free-space floor")
            return
        }
        guard canContinueAutomaticPass, canRefresh else { return }
        await refreshHelperStatus(checkPackage: true)
        let diagnostics = AutomaticUpdateDiagnostics()
        // Retained history survives app restarts. New attempts link to the latest
        // incomplete attempt for the same installed copy and proposed version.
        let events = await eventStore.events(.init(kind: "automaticUpdate", limit: 10_000))
        // Decoded off the main actor, once per pass.
        let history = await Task.detached(priority: .utility) {
            AutomaticUpdateDiagnostics.History(events)
        }.value
        let targets = installAllTargets()
        // Forget only installs that caught up or are gone. One left out of
        // `targets` for any other reason (a failed check, a skipped version) keeps
        // its give-up and back-off, or a refused quit would be asked again.
        let caughtUp = Set(results.filter {
            if case .upToDate = $0.status { return true }
            return false
        }.map { prefs.key(for: $0.app) })
        prefs.runningAppUpdateLedger.retain(
            keys: Set(results.map { prefs.key(for: $0.app) }).subtracting(caughtUp))
        // The refresh lane serializes automatic passes. Keep the quit guard
        // armed through the gaps between rows and the final reopen/bookkeeping.
        defer { automaticPassIsInstalling = false }
        for result in targets {
            guard canContinueAutomaticPass else { break }
            let attemptID = UUID().uuidString
            let offered = Self.automaticOfferVersion(result.remote) ?? ""
            var previous = history.predecessor(appID: result.id, version: offered)
            var correlation = ["passID": diagnostics.passID, "attemptID": attemptID,
                "chainID": previous?["chainID"] ?? attemptID,
                "retryOf": previous?["attemptID"] ?? ""]
            let capture: @Sendable (AutomaticProcessDiagnostic) -> Void = {
                diagnostics.record($0, attemptID: attemptID)
            }
            let reason: String?
            // Set when the app is running and may be quit for this update: it is
            // quit only once the update is downloaded and verified, right before
            // the swap (`AutomaticInstall.quitBeforeApply`), and reopened below.
            var quitPlan: AutomaticQuit?
            if prefs.automaticUpdateMode(result.app) == .never {
                reason = "Excluded from automatic updates in Settings."
            } else if needsAdministratorForAutomaticUpdate(result) {
                reason = "Updating it needs administrator authorization."
            } else if installsAutomatically(result) != true {
                reason = "Requires an interactive or externally managed installation."
            } else {
                let resolve = NestedAppGuard.privilegedExecutablePath
                let processes = await offCooperativePool {
                    NestedAppGuard.$privilegedExecutablePath.withValue(resolve) {
                        NestedAppGuard.liveProcesses(includeUninspectable: true, diagnostic: capture)
                    }
                }
                let running = AutomaticInstall.runningMainProcesses(at: result.app.path, processes: processes)
                for process in running {
                    capture(.targetRunning(process, in: result.app.path, among: processes))
                }
                if running.isEmpty {
                    reason = closedAppBackoff(result)
                } else {
                    switch runningAppReadiness(result, processes: processes) {
                    case .wait(let why):
                        reason = why
                    case .ready:
                        reason = nil
                        quitPlan = AutomaticQuit()
                    }
                }
            }
            if let reason {
                // Said once per version and reason, not on every pass: a pending
                // update that waits for days would otherwise push everything
                // else out of the Events list and the retention window.
                if history.repeatsLastDeferral(appID: result.id, version: offered, reason: reason) {
                    diagnostics.discard(attemptID: attemptID)
                    continue
                }
                correlation["diagnosticIDs"] = diagnostics.references(for: attemptID)
                await recordAutomaticUpdate(result, status: "deferred", reason: reason, correlation: correlation)
                continue
            }
            guard canContinueAutomaticPass else { break }
            automaticPassIsInstalling = true
            await recordAutomaticUpdate(result, status: "started", correlation: correlation)
            automaticInstallVersions[result.id] = nil
            // An app this pass may quit is installed only while running apps may
            // still be updated: turning that switch off stops the install at its
            // next checkpoint, up to the commit, and a quit app is reopened below.
            let quitPath = quitPlan != nil
            let quitBeforeApply = quitPlan.map { plan in
                AutomaticInstall.QuitBeforeApply { @MainActor [weak self] in
                    guard let self else { throw AutomaticInstall.Deferred("Automatic updates are paused.") }
                    try await self.quitForSwap(result, plan: plan)
                }
            }
            let failureAttempt = AutomaticUpdateFailurePolicy.Attempt()
            let selectedCorrelation = correlation
            let outcome = await AutomaticUpdateFailurePolicy.$attempt.withValue(failureAttempt) {
                await AutomaticInstall.$diagnostic.withValue(capture) {
                    await AutomaticInstall.$active.withValue(true) {
                        await AutomaticInstall.$quitBeforeApply.withValue(quitBeforeApply) {
                            await AutomaticInstall.$permission.withValue({ @MainActor [weak self] in
                                guard let self else { return false }
                                return self.automaticUpdatesAllowed
                                    && (!quitPath || self.prefs.automaticUpdatesRunningApps)
                            }) {
                                let enabled = prefs.automaticUpdatesSnapshot
                                let scheduled = prefs.scheduledChecksSnapshot
                                let running = prefs.runningAppsSnapshot
                                let network = NetworkMonitor.shared.automaticTrafficSnapshot
                                return await AutomaticInstall.$commitPermission.withValue({
                                    enabled.allowed && scheduled.allowed && network.allowed
                                        && (!quitPath || running.allowed)
                                }) {
                                    // Follow KeepBackups; the one-off override is only for
                                    // an explicit “Back Up & Update” action.
                                    await Self.$recordConfirmedAutomaticOffer.withValue({ @MainActor [weak self] confirmed in
                                        guard let attempted = Self.automaticOfferVersion(confirmed.remote),
                                              attempted != offered else { return }
                                        let prior = history.predecessor(appID: confirmed.id, version: attempted)
                                        var confirmation = selectedCorrelation
                                        confirmation["offeredVersion"] = attempted
                                        confirmation["chainID"] = prior?["chainID"] ?? attemptID
                                        confirmation["retryOf"] = prior?["attemptID"] ?? ""
                                        await self?.recordAutomaticUpdate(confirmed, status: "offerConfirmed",
                                                                          correlation: confirmation)
                                    }) {
                                        await install(result, notify: false)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let event = AutomaticInstall.eventResult(outcome)
            if let plan = quitPlan, let nested = plan.nestedBundles {
                correlation["quitForUpdate"] = "true"
                // Opened again meanwhile — by the person, who came back — so the
                // swap was refused for it: not the app's failure, and nothing to
                // reopen (a reopen would only send it a stray reopen event).
                let reopenedByUser = outcome != .installed
                    && !AppRestarter.runningInstances(of: result.app).isEmpty
                let back = reopenedByUser
                    ? true : await AppRestarter.reopenAfterUpdate(result.app, nestedBundles: nested, hides: plan.hidden)
                automaticQuitHolds.remove(result.id)
                correlation["reopened"] = reopenedByUser ? "byUser" : (back ? "true" : "false")
                if outcome == .installed {
                    UpdateNotifier.quitAndUpdated(app: result.app.name, version: result.remote?.displayVersion,
                                                  reopened: back, appID: result.id)
                } else {
                    // Closed for nothing and not back: say so, or the person finds
                    // the app gone with only an Events row to explain it.
                    if !back { UpdateNotifier.quitAndNotReopened(app: result.app.name, appID: result.id) }
                    // Not when the user switched it off meanwhile or opened the app
                    // again: those stops are theirs, not the app's, and must not
                    // count toward giving up on it.
                    if !reopenedByUser && canContinueAutomaticPass && prefs.automaticUpdatesRunningApps {
                        switch outcome {
                        case .cancelled, .deferred:
                            // The app was already quit. A row cancellation must
                            // not let the next scan immediately quit it again.
                            // Deferred has no typed user/safety distinction.
                            // Keep the existing bounded post-quit safety backoff;
                            // a revoked live permission is excluded above.
                            prefs.runningAppUpdateLedger.recordFailure(prefs.key(for: result.app), now: Date())
                        default:
                            let reason = installErrors[result.id] ?? event.reason ?? "Automatic updates are paused."
                            if let failure = failureAttempt.failure(or: reason, appWasQuit: true) {
                                recordAutomaticInstallFailure(result, failure: failure)
                            }
                        }
                    }
                }
            } else if outcome == .notInstalled, let reason = installErrors[result.id], canContinueAutomaticPass {
                // Typed acquisition-only transient errors and space refusals
                // may recover on a later pass. Integrity, refusal, apply and unknown failures
                // pause this offer instead of downloading it every day. An
                // early-out without an error still is not an install failure.
                if let failure = failureAttempt.failure(or: reason) {
                    recordAutomaticInstallFailure(result, failure: failure)
                }
            }
            let versions = automaticInstallVersions.removeValue(forKey: result.id)
            correlation["diagnosticIDs"] = diagnostics.references(for: attemptID)
            // A recheck can advance the offer before the installer runs.
            let attempted = Self.automaticOfferVersion(versions?.attemptedOffer) ?? offered
            if attempted != offered {
                previous = history.predecessor(appID: result.id, version: attempted)
                correlation["offeredVersion"] = attempted
                correlation["chainID"] = previous?["chainID"] ?? attemptID
                correlation["retryOf"] = previous?["attemptID"] ?? ""
            }
            // A recovery only after a failed or cut-off attempt, not after waiting.
            if event.status == "installed", let previous, history.recovers(appID: result.id, version: attempted) {
                correlation["recoveredFrom"] = previous["attemptID"]
            }
            await recordAutomaticUpdate(result, status: event.status,
                reason: event.reason ?? installErrors[result.id] ?? installNotes[result.id],
                versions: versions.map { ($0.from, $0.to) }, correlation: correlation)
        }
        await installSpace.refresh()
        // Only a pass that found something to record writes one: an empty row
        // every few minutes pushed real activity out of the Events list.
        guard !diagnostics.isEmpty else { return }
        let summary = ["status": "diagnostics", "passID": diagnostics.passID,
            "diagnostics": diagnostics.json]
        if let data = try? JSONEncoder().encode(summary) {
            await eventStore.append(DuoEvent(payload: .unknown(kind: "automaticUpdate",
                json: String(decoding: data, as: UTF8.self))))
            await eventStore.flush()
        }
    }

    /// The route this app's update would take, for the Automatic Updates page:
    /// `.installer` also supports unattended work when its helper is ready. Nil before a
    /// check has said where its latest version comes from.
    func automaticUpdateRoute(_ result: UpdateResult) -> InstallCoordinator.Route? {
        guard result.remote != nil else { return nil }
        return InstallCoordinator.route(for: result, requiresInstaller: requiresInstaller(result))
    }

    private func canUsePackageHelper(_ result: UpdateResult) -> Bool {
        result.remote?.homebrewManualInstaller == nil
            && result.remote?.vendorInstallerApp == nil
            && packageHelperAvailable && PackageInstallTrust.teamIdentifier(for: result.app.bundleID) != nil
    }

    /// A temporary hold does not remove the user's future update preference.
    /// This is presentation only; unattended installation still uses its full guards.
    func canConfigureAutomaticUpdates(_ result: UpdateResult) -> Bool {
        let staged = actionableStaged(result) != nil
            && automaticUpdateRoute(result).map {
                AutomaticInstall.supports($0, packageInstallerAvailable: packageHelperAvailable)
            } == true
        return AutomaticUpdateChoices.canConfigure(remote: result.remote,
            installable: installsAutomatically(result), awaitingRelaunch: staged)
    }

    func automaticUpdateSetupHold(_ result: UpdateResult) -> String? {
        if actionableStaged(result) != nil {
            return String(localized: "\(result.app.name) already downloaded an update — relaunch to apply it")
        }
        return result.heldBySubscription.map {
            SubscriptionHoldWording.explanation($0, appName: result.app.name)
        }
    }

    /// Explain the actual route/guard for this installed copy, not its app name.
    /// Keep this read-only: an explanation never relaxes install eligibility.
    func manualAutomaticUpdateReason(_ result: UpdateResult) -> String {
        if let gate = OneClickGateRegistry.manualVersionGate(for: result.app, offering: result.remote),
           case .manualOnly = gate.requirement {
            return AutomaticUpdateReasonText.manualGuidance(gate.reason)
        }
        if result.app.bundleID == AppScanner.xcodeBundleID {
            return String(localized: "Xcode downloads use your Apple Developer account and require a manual update action.")
        }
        switch result.remote?.sourceName {
        case "Setapp":
            return setappBackgroundUpdateEnabled()
                ? String(localized: "Updated by Setapp in the background, not here")
                : String(localized: "Updated through Setapp, so not automatically")
        case "Toolbox":
            return String(localized: "Managed by JetBrains Toolbox — open Toolbox to update \(result.app.name)")
        case "TestFlight":
            return String(localized: "Managed by TestFlight — open TestFlight to update \(result.app.name)")
        case "Homebrew":
            return String(localized: "Updated through Homebrew, so not automatically")
        case "App Store":
            return String(localized: "Updated through the App Store, so not automatically")
        default: break
        }
        if !canUsePackageHelper(result), automaticUpdateRoute(result) == .installer || result.remote?.requiresManualInstaller == true
            || result.remote?.sparklePackageEnclosure == true
            || ["pkg", "mpkg"].contains(result.remote?.downloadURL?.pathExtension.lowercased() ?? "") {
            return String(localized: "Needs an installer, so not automatically")
        }
        if let reason = UpdatePolicy.manualDeskPortUpdateReason(result, environment: policyEnvironment) {
            return deskPortGuidance(reason, for: result) ?? reason
        }
        if needsAdministratorForAutomaticUpdate(result) {
            return String(localized: "Automatic update needs administrator authorization.")
        }
        if let gate = OneClickGateRegistry.withholding(result.app, offering: result.remote) {
            return AutomaticUpdateReasonText.manualGuidance(gate.reason)
        }
        if UpdatePolicy.withheldForMissingTeamIdentifier(result, settings: policySettings, environment: policyEnvironment) {
            return String(localized: "The installed copy has no developer identity that DuoUpdater can verify for this update. Install it manually from the developer.")
        }
        switch UpdatePolicy.digestOnlyOffer(result, settings: policySettings) {
        case .turnedOff?, .noPublishedDigest?:
            if let note = digestOnlyNote(for: result) { return note }
        default: break
        }
        if result.remote?.sourceName == "Sparkle", result.app.sparkleEdPublicKey?.isEmpty == false,
           result.remote?.edSignature == nil, result.remote?.downloadURL != nil {
            return String(localized: "The update feed gave no signature for this download, but the vendor signs this app’s updates. Refusing to install it unverified.")
        }
        return String(localized: "No supported installer is available for this update. Use the app’s updater or its official download page.")
    }

    /// Whether an unattended pass would install this app's update itself: the
    /// one test `automaticallyInstallUpdates` applies, shared so Settings and the
    /// setup guide never promise what the pass then refuses. Nil before a check.
    func installsAutomatically(_ result: UpdateResult) -> Bool? {
        // Xcode is known by its id before any check: its downloads go through an
        // Apple Developer session, never an unattended pass.
        if result.app.bundleID == AppScanner.xcodeBundleID { return false }
        guard let route = automaticUpdateRoute(result) else { return nil }
        // An install that needs an administrator is refused at the swap
        // (`InPlaceSwap.replace`), after the backup and the download: leave it out
        // here so the pass never quits, backs up or downloads for it.
        return AutomaticInstall.supports(route, packageInstallerAvailable: packageHelperAvailable) && canAutoInstall(result)
            && !needsAdministratorForAutomaticUpdate(result)
    }

    /// Whether replacing this install needs an administrator prompt, which an
    /// unattended pass never raises.
    private func needsAdministratorForAutomaticUpdate(_ result: UpdateResult) -> Bool {
        UpdatePolicy.requiresElevatedInstall(result, environment: policyEnvironment)
    }

    /// Why a closed app's update waits after earlier failed attempts, if it does:
    /// the same back-off and give-up as a running app's (`RunningAppAutoUpdate`).
    private func closedAppBackoff(_ result: UpdateResult) -> String? {
        let version = Self.automaticOfferVersion(result.remote) ?? ""
        let now = Date()
        let freeBytes = installSpace.capacity.freeBytes
        let entry = prefs.runningAppUpdateLedger.observe(
            prefs.key(for: result.app), version: version, legacyVersion: result.remote?.displayVersion,
            now: now, freeBytes: freeBytes)
        if case .wait(let reason) = RunningAppAutoUpdate.decide(
            entry: entry, now: now, freeBytes: freeBytes) {
            return reason.message
        }
        return nil
    }

    private enum RunningAppPreparation {
        case wait(String)
        /// May be quit once its update is ready to swap.
        case ready
    }

    /// What the quit before the swap did, for the reopen after the install.
    @MainActor private final class AutomaticQuit {
        /// Set once the app quit: the nested apps to reopen with it.
        var nestedBundles: [URL]?
        /// Every main instance was hidden; it is reopened hidden.
        var hidden = false
    }

    /// An allowed running app is kept current without an activity or delay gate.
    /// Failure back-off, independent services and competing installers still
    /// defer it. Asked at selection and again before the normal quit, so a
    /// permission change during download is respected. Never DuoUpdater itself,
    /// and never an app with only helpers left: there is nothing to reopen.
    private func runningAppReadiness(
        _ result: UpdateResult, processes: [NestedAppGuard.RunningProcess], confirmedOffer: RemoteVersion? = nil
    ) -> RunningAppPreparation {
        let running = "The app or one of its helpers is running."
        let instances = AppRestarter.allRunningInstances(of: result.app)
        if instances.isEmpty {
            let own = AutomaticInstall.runningMainProcesses(at: result.app.path, processes: processes)
            return .wait(own.isEmpty ? running : AutomaticInstall.backgroundProcessReason(own))
        }
        let offer = confirmedOffer ?? result.remote
        guard prefs.automaticUpdatesRunningApps,
              prefs.automaticUpdateMode(result.app) == .alsoWhenRunning,
              let bundleID = result.app.bundleID, bundleID != Bundle.main.bundleIdentifier,
              let version = Self.automaticOfferVersion(offer), !version.isEmpty
        else { return .wait(running) }
        let key = prefs.key(for: result.app)
        let now = Date()
        let freeBytes = installSpace.capacity.freeBytes
        let entry = prefs.runningAppUpdateLedger.observe(
            key, version: version, legacyVersion: offer?.displayVersion, now: now, freeBytes: freeBytes)
        if case .wait(let why) = RunningAppAutoUpdate.decide(
            entry: entry, now: now, freeBytes: freeBytes) {
            return .wait(why.message)
        }
        // The app's own Sparkle may have an update downloaded and an installer
        // waiting for exactly this quit (`RestartStandoff`): quitting would start
        // its swap alongside ours. Stricter than the manual Relaunch, which only
        // holds back when the staged build differs from the one on disk.
        if result.app.hasSparkleUpdater {
            let parked = SelfUpdaterStaging.liveParkedSparkleInstallers()
            if SelfUpdaterStaging.sparkleStagedBundle(for: result.app, parkedInstallerBundleURLs: parked) != nil
                || SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging(
                    for: result.app, parkedInstallerBundleURLs: parked) {
                return .wait("The app’s own updater has an update waiting for it to quit.")
            }
        }
        // Any self-updater's staged build (ShipIt, Spotify, Firefox…), asked
        // again here because the app keeps running through our download: one
        // staged meanwhile would be applied on the quit, racing our swap.
        if UpdatePolicy.stagedBlocksInstall(
            result, staged: SelfUpdaterStaging.staged(for: result.app, requireNewerThanInstalled: false)) != nil {
            return .wait("The app’s own updater has an update waiting for it to quit.")
        }
        // A Relaunch of this row, or an earlier automatic quit, owns it.
        guard !relaunching.contains(result.id), !automaticQuitHolds.contains(result.id) else { return .wait(running) }
        return .ready
    }

    /// Quit a running app right before its downloaded and verified update is
    /// swapped in (`AutomaticInstall.quitPlannedApp`, called by the Sparkle and
    /// vendor installers before the swap's commit), if it may still be quit.
    /// Throws `Deferred` to leave it up; the install then stops before the swap.
    private func quitForSwap(_ result: UpdateResult, plan: AutomaticQuit) async throws {
        let running = "The app or one of its helpers is running."
        // Quit by the person during the download: nothing to quit or reopen, and
        // the exchange's own checks still refuse a helper left running.
        guard !AppRestarter.allRunningInstances(of: result.app).isEmpty else { return }
        let resolve = NestedAppGuard.privilegedExecutablePath
        let capture = AutomaticInstall.diagnostic
        let processes = await offCooperativePool {
            NestedAppGuard.$privilegedExecutablePath.withValue(resolve) {
                NestedAppGuard.liveProcesses(includeUninspectable: true, diagnostic: capture)
            }
        }
        guard automaticUpdatesAllowed else { throw AutomaticInstall.Deferred("Automatic updates are paused.") }
        // The recheck ran inside install(), after this quit plan captured its
        // row. Never quit using an older row as proof of the attempted offer.
        guard let offer = automaticInstallVersions[result.id]?.attemptedOffer,
              let attemptedVersion = Self.automaticOfferVersion(offer) else {
            throw AutomaticInstall.Deferred("Automatic update eligibility changed before installation.")
        }
        if case .wait(let why) = runningAppReadiness(result, processes: processes, confirmedOffer: offer) {
            throw AutomaticInstall.Deferred(why)
        }
        let key = prefs.key(for: result.app)
        Log.app.notice("automatic update: quitting allowed \(result.app.name, privacy: .public) for \(attemptedVersion, privacy: .public)")
        // Held from the quit until the app is reopened (`automaticallyInstallUpdates`,
        // `reopenIfItQuitsLate`); see `automaticQuitHolds`.
        automaticQuitHolds.insert(result.id)
        let main = AppRestarter.runningInstances(of: result.app)
        let hidden = !main.isEmpty && main.allSatisfy(\.isHidden)
        let nestedBeforeQuit = AppRestarter.nestedRunningBundles(of: result.app)
        switch await AppRestarter.quitForUpdate(result.app) {
        case .cancelled:
            automaticQuitHolds.remove(result.id)
            throw CancellationError()
        case .quit(let nested):
            prefs.runningAppUpdateLedger.recordQuit(key, now: Date())
            plan.nestedBundles = nested
            plan.hidden = hidden
        case .stillRunning:
            prefs.runningAppUpdateLedger.recordQuit(key, now: Date())
            prefs.runningAppUpdateLedger.recordQuitRefused(key, now: Date())
            reopenIfItQuitsLate(result.app, id: result.id, nestedBundles: nestedBeforeQuit, hides: hidden)
            throw AutomaticInstall.Deferred(
                "The app did not quit, most likely to ask about unsaved work. It will not be asked again for this version.")
        case .notRunning:
            // Quit by the person meanwhile: nothing to reopen, and the swap goes on.
            automaticQuitHolds.remove(result.id)
        case .awaitingOpenConfirmation:
            automaticQuitHolds.remove(result.id)
            throw AutomaticInstall.Deferred(running)
        }
    }

    /// A quit the wait gave up on can still land: a slow app finishing at 35 s, or
    /// someone answering its save prompt. Then the app is closed and nothing
    /// installed, so put it back. Ninety seconds, not the manual Relaunch's longer
    /// hand-off: unattended, a later quit is more likely the person's own.
    /// Keeps `automaticQuitHolds` for `id` while it watches, so a quit of
    /// DuoUpdater waits for it too. Only this watch inserted it, so removing it
    /// at the end takes nobody else's.
    private func reopenIfItQuitsLate(_ app: InstalledApp, id: String, nestedBundles: [URL], hides: Bool) {
        Task { @MainActor in
            defer { automaticQuitHolds.remove(id) }
            // A nested app that answered the quit while its parent did not is
            // put back now; the parent keeps its prompt.
            if !AppRestarter.runningInstances(of: app).isEmpty {
                await AppRestarter.reopenQuitNestedApps(nestedBundles)
            }
            for _ in 0..<90 {
                // cancel-ok: an unstructured task nobody cancels, capped at 90 passes
                try? await Task.sleep(for: .seconds(1))
                guard AppRestarter.allRunningInstances(of: app).isEmpty else { continue }
                Log.app.notice("automatic update: \(app.name, privacy: .public) quit after the wait — reopening it")
                await AppRestarter.reopenAfterUpdate(app, nestedBundles: nestedBundles, hides: hides)
                return
            }
        }
    }

    /// A scheduled check. Notifications are emitted by `notifyNewUpdates` at the
    /// end of every refresh (manual or background), so this just runs the check —
    /// as `.scheduled`, which reads the TestFlight container only when Full Disk
    /// Access makes that read silent, so a silent check (notably the one a cold
    /// launch fires immediately) can't surface the "access data from other apps"
    /// prompt unprompted, and leaves the release notes the user may be reading in
    /// place (`RefreshIntent`).
    ///
    /// The command-line tools are checked on the same tick, beside the apps rather
    /// than after them, each tool on its own clock (`CLIToolsModel.backgroundCheck`).
    /// Before this they were checked only when the popover or the workbench opened.
    /// Homebrew too: its package list re-read, after a `brew update` when one is
    /// due (`backgroundRefreshHomebrew`).
    private func backgroundRefresh(automaticallyInstall: Bool = false) async {
        let interval = prefs.checkFrequency.interval
        let others = [
            Task { @MainActor in
                await self.cliTools.backgroundCheck(interval: interval) {
                    await self.githubTokenForRecheck().token != nil
                }
            },
            Task { @MainActor in await self.backgroundRefreshHomebrew(interval: interval) },
        ]
        if automaticallyInstall {
            await appsLane.handle(.backgroundTick(interval: interval), afterPass: { [weak self] in
                await self?.automaticallyInstallUpdates()
            })
        } else {
            await appsLane.handle(.backgroundTick(interval: interval))
        }
        for task in others { await task.value }
    }

    /// Arm the watcher on TestFlight's own store. Called once at launch, network-free,
    /// and it never starts anything — the cost of launching TestFlight is one the user
    /// already paid by opening it.
    ///
    /// `TestFlightStoreWatch` has what this can and cannot see, with the measurements.
    /// The short version: a cold launch of TestFlight is reported within the stream's
    /// latency, and nothing else about that store is reported at all.
    private func armTestFlightStoreWatch() {
        let dir = TestFlightInventory.defaultDatabaseURL.deletingLastPathComponent().path
        guard FileManager.default.fileExists(atPath: dir) else {
            // No TestFlight container: nothing to watch, and FSEvents on a path that
            // does not exist reports nothing even after it appears.
            Log.app.info("TestFlight store watch: no container at \(dir, privacy: .public) — not watching")
            return
        }
        // 8 seconds, and the number is load-bearing. Measured 2026-09-12 over two cold
        // launches: the events stop about a second in while the rewrite runs for
        // several more (6.6s, 144 KB, five stat changes, zero further events), and
        // #518 records ~6.9s in which the store answers for nobody. A debounce short
        // enough to fire inside that window would read exactly the state this watcher
        // exists to avoid publishing. `settleStoreStamp` below is the second guard.
        // ⚠️ Neither is enough on its own for the rebuild's last write: measured
        // 2026-09-15, a cold launch filled the store in at +20s, and this debounce plus
        // the settle had read it at +10s. `recheckTestFlightRowsOnce` waits that out
        // (`TestFlightInventory.isRebuilding`).
        let watcher = AppDirectoryWatcher(paths: [dir], debounce: 8) { [weak self] in
            Task { @MainActor in await self?.testFlightStoreChanged() }
        }
        testFlightStoreWatcher = watcher
        watcher.start()
        Log.app.info("TestFlight store watch: watching \(dir, privacy: .public)")
    }

    /// Someone other than us wrote TestFlight's store — almost always the user opening
    /// TestFlight. Re-read the beta rows from it, once it has stopped moving.
    private func testFlightStoreChanged() async {
        // Same reason as the poll: the user opened TestFlight, not DuoUpdater, so this
        // must not be what asks for Full Disk Access.
        guard unattendedMayReadTestFlightStore else { return }
        // One settle loop at a time. It awaits for up to 15s before anything records
        // the state it settled on, so without this a burst — launch, quit, relaunch —
        // puts two loops in flight that both pass `reacts` against the same stale
        // bookkeeping and both announce themselves in the log.
        guard !testFlightStoreSettling else { return }
        testFlightStoreSettling = true
        defer { testFlightStoreSettling = false }
        let stamp = await settleStoreStamp()
        guard TestFlightStoreWatch.reacts(
            stamp: stamp, lastRead: lastStoreStampWatched,
            ourSyncInFlight: testFlightSyncTask != nil)
        else { return }
        Log.app.notice("TestFlight store changed outside a sync — answering the beta rows again")
        await recheckTestFlightRows()
    }

    /// Wait for the store's write-ahead log date to stop moving, then return it.
    ///
    /// The debounce alone cannot decide this: FSEvents reports the *start* of the
    /// rewrite and then goes quiet while it continues (see `armTestFlightStoreWatch`),
    /// so a watcher that trusted its own silence would read a half-written store. Two
    /// equal readings a second apart, or 15 seconds, whichever comes first — the cap
    /// exists because a store nobody stops writing must not park this task forever.
    private func settleStoreStamp() async -> Date? {
        var previous = TestFlightRefresh.storeStamp()
        for _ in 0..<15 {
            try? await Task.sleep(for: .seconds(1))
            let now = TestFlightRefresh.storeStamp()
            if now == previous { return now }
            previous = now
        }
        return previous
    }

    /// Arm the poll that asks TestFlight's own two local stores whether a sync has
    /// become earnable, without waiting for the next networked round.
    ///
    /// The round already asks this, but only after a check — so on `Once a day` an
    /// announcement can sit unread for most of a day, and even at five minutes it waits
    /// for a check it has nothing to do with. `TestFlightSyncPolicy.pollReason` has why
    /// this deliberately answers only the evidence half and leaves the floor alone.
    private func armTestFlightLocalPoll() {
        testFlightPollTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.testFlightPollInterval ?? .seconds(60))
                guard !Task.isCancelled, let self else { return }
                await self.pollTestFlightLocalSignals()
            }
        }
    }

    /// How often the Apple Developer session is asked about (`AppleDeveloperSession
    /// .check()`): one small unfollowed request, and only while a session is held.
    @ObservationIgnored private let appleSessionCheckInterval: Duration = .seconds(3600)
    @ObservationIgnored private var appleSessionCheckTimer: Task<Void, Never>?
    /// This expiry has been announced; cleared once the session is good again, so
    /// each expiry is announced once, not hourly.
    @ObservationIgnored private var announcedAppleSessionExpiry = false

    private func armAppleSessionCheck() {
        appleSessionCheckTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await AppleDeveloperSession.shared.check()
                guard !Task.isCancelled, let self else { return }
                self.announceAppleSessionExpiryIfNeeded()
                try? await Task.sleep(for: self.appleSessionCheckInterval)
            }
        }
    }

    /// Banner when Apple has ended the session and an Xcode update is waiting on
    /// it. Also run after each full refresh, since the first check at launch
    /// comes before there are rows to find the update in. Only once the expiry is
    /// final (`hasExpiredForGood`): on 2026-10-08 the launch refresh ended during
    /// the 10 s a silent renewal took, and the banner it posted was wrong by the
    /// time the user opened Settings.
    private func announceAppleSessionExpiryIfNeeded() {
        let session = AppleDeveloperSession.shared
        guard session.status == .expired else {
            announcedAppleSessionExpiry = false
            return
        }
        guard session.hasExpiredForGood, !announcedAppleSessionExpiry, prefs.notifyOnUpdates,
              let pending = results.first(where: { isXcodeRow($0) && isActionableUpdate($0) && canAutoInstall($0) })
        else { return }
        announcedAppleSessionExpiry = true
        UpdateNotifier.appleSignInExpired(app: pending.app.name, version: pending.remote?.displayVersion)
    }

    @ObservationIgnored private var xcodeReleaseWatchTask: Task<Void, Never>?

    /// `XcodeReleaseWatcher`: a background check minutes after the xcodereleases
    /// index lists a new Xcode, on weekdays 09:30–16:00 Pacific, instead of at the
    /// next scheduled one.
    private func armXcodeReleaseWatch() {
        let environment = XcodeReleaseWatcher.Environment.live(
            gate: { @MainActor [weak self] in self?.xcodeReleaseWatchGate() ?? .off("shutting down") },
            check: { @MainActor [weak self] in await self?.runXcodeReleaseWatchCheck() ?? false },
            log: { message, notable in
                if notable {
                    Log.app.notice("\(message, privacy: .public)")
                } else {
                    Log.app.info("\(message, privacy: .public)")
                }
            })
        xcodeReleaseWatchTask = Task { await XcodeReleaseWatcher.run(environment) }
    }

    /// Only for an Xcode this check would answer from the index, and only when
    /// scheduled checks are slower than the watch — at five minutes they already
    /// ask the index as often.
    private func xcodeReleaseWatchGate() -> XcodeReleaseWatcher.Gate {
        guard let interval = prefs.checkFrequency.interval else { return .off("checks are manual") }
        guard interval > XcodeReleaseWatch.pollInterval else {
            return .off("scheduled checks already run every \(Int(interval / 60)) min")
        }
        guard results.map(\.app).contains(where: {
            $0.bundleID == XcodeReleasesSource.bundleID && !$0.isMASApp && prefs.deservesCheck($0)
        }) else { return .off("no Xcode outside the App Store") }
        let path = NetworkMonitor.shared.path
        guard path.isSatisfied else { return .offline }
        // Low Data Mode / an expensive path: the watch's poll and the check it
        // starts are both background traffic (#898).
        if let why = path.deferralReason { return .off(why) }
        return .on
    }

    /// The same check the scheduler runs, under the same conditions; false when
    /// it cannot start now, so the watch asks again at its next tick.
    private func runXcodeReleaseWatchCheck() async -> Bool {
        guard CheckSchedule.tickDeferral(
            path: NetworkMonitor.shared.path, canRefresh: canRefresh) == nil
        else { return false }
        await backgroundRefresh()
        return true
    }

    /// One pass of that poll. Reads only; it can start a sync but never a check.
    private func pollTestFlightLocalSignals() async {
        // The same three gates the round applies before it asks, for the same reasons:
        // starting a hidden TestFlight is the one thing behind its own setting (#547),
        // nothing reads that store without the grant, and one sync at a time for the
        // whole app.
        guard prefs.testFlightDetection.syncsUnasked, unattendedMayReadTestFlightStore,
              testFlightSyncTask == nil
        else { return }
        let apps = results.map(\.app).filter { prefs.deservesCheck($0) }
        guard apps.contains(where: \.isTestFlightApp) else { return }
        let unread = TestFlightInventory(macRows: [], accessible: false)
        let inventory = await Self.firstResult(
            of: Task.detached(priority: .utility) { TestFlightInventory() },
            within: .seconds(2)) ?? unread
        // Deliberately NOT recorded in `lastStoreStampWatched`: this read answers
        // "is a sync earnable", it does not answer the rows. Recording it would tell
        // the file watcher a store state had been consumed that no row has seen.
        guard inventory.accessible else { return }
        let announcements = await Self.firstResult(
            of: Task.detached(priority: .utility) { TestFlightAnnouncements() },
            within: .seconds(2))
        let evidence = TestFlightSyncPolicy.evidence(
            in: apps, inventory: inventory, announcements: announcements)
        guard let reason = TestFlightSyncPolicy.pollReason(
            evidence: evidence, storeStamp: TestFlightRefresh.storeStamp(),
            ledger: testFlightSyncLedger, now: .now)
        else { return }
        Log.app.notice("TestFlight sync: due (local poll) — \(Self.describe(reason), privacy: .public)")
        startAutomaticTestFlightSync(for: evidence)
    }

    /// Arm the filesystem watcher and the slow periodic backstop that keep the
    /// Restart badge current when an app updates itself in the background (e.g.
    /// Chrome's Keystone). Called once at launch. Both paths are network-free.
    private func armLocalRescan() {
        let home = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications").path
        var paths = ["/Applications"]  // covers /Applications/Utilities (subtree)
        if FileManager.default.fileExists(atPath: home) { paths.append(home) }
        // User-added scan folders too, so a background swap there flips the Restart
        // badge. Folders added after launch are picked up on the next relaunch; the
        // add action itself triggers an immediate rescan from Settings.
        for path in prefs.customScanPaths where FileManager.default.fileExists(atPath: path) {
            paths.append(path)
        }
        let watcher = AppDirectoryWatcher(paths: paths) { [weak self] in
            Task { @MainActor in await self?.appsLane.handle(.diskChanged) }
        }
        appDirWatcher = watcher
        watcher.start()
        Log.app.info("local rescan: watching \(paths.joined(separator: ", "), privacy: .public) + \(Int(self.localRescanInterval.components.seconds), privacy: .public)s backstop")

        // Second stream, different roots: the vendor preferences that hold a
        // `ChannelBinding` app's channel choice. A flip there changes which feed we
        // read but touches no app bundle, so `appDirWatcher` above is blind to it,
        // and the two events we relied on before both miss the ordinary case — see
        // `ChannelBinding.preferenceWatchPaths` for the Surge timeline that made
        // this necessary.
        //
        // A quarter-second debounce, well under the app watcher's 2s: a preference
        // flush is one rename, not a multi-second bundle swap, and the whole point
        // of this stream is to put the row into its checking state before the user
        // can act on a verdict their flip has just invalidated — every millisecond
        // of debounce is time that row spends live and wrong. Cutting it from the
        // original 1s is only safe now that `recheckChannelSwitches` supersedes its
        // own passes (see `docs/engine-notes/app-list-model.md` §3 for the settle
        // time that debounce used to be most of): a burst that fires several times
        // just cancels itself down to the last one, where before each extra event
        // was work we could not take back.
        let prefPaths = ChannelBinding.preferenceWatchPaths
        if !prefPaths.isEmpty {
            // File-level events: Surge's subscription window is an extended attribute
            // on its Application Support directory, which is itself a watched root,
            // and a directory-level stream reports nothing when a root's own
            // attributes change (measured 2026-10-17: `xattr -w` on the root, no
            // event; with file events, `ItemXattrMod | ItemIsDir`).
            let prefsWatcher = AppDirectoryWatcher(paths: prefPaths, debounce: 0.25, fileEvents: true) { [weak self] in
                Task { @MainActor in
                    await self?.recheckChannelSwitches(trigger: "prefs-watch")
                }
            }
            channelPrefsWatcher = prefsWatcher
            prefsWatcher.start()
            Log.app.info("channel prefs: watching \(prefPaths.joined(separator: ", "), privacy: .public)")
        }

        // Sleep is the one moment we KNOW the stream may have missed writes (a brew
        // upgrade or Keystone swap during sleep lands with no live event) — and it's
        // a plausible way for a stream to be left dead. Rebuild it on wake; the
        // re-arm rescans immediately, so anything swapped while asleep shows up at
        // once instead of waiting for the backstop.
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.app.debug("local rescan: re-arming FS watchers after wake")
            self?.appDirWatcher?.rearm()
            // Same treatment for the channel-preference stream: a toggle flipped
            // just before the machine slept lands with no live event.
            self?.channelPrefsWatcher?.rearm()
            // And TestFlight's store: opening TestFlight just before the lid closes is
            // exactly the write this stream is here for, and exactly the one sleep
            // eats. `rearm` rescans immediately, so a launch that happened while
            // asleep lands on wake instead of waiting for the hourly floor.
            self?.testFlightStoreWatcher?.rearm()
        }
        runningAppObservers.append(wakeObserver)

        localRescanTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.localRescanInterval ?? .seconds(180))
                guard !Task.isCancelled, let self else { return }
                await self.appsLane.handle(.backstopTick)
            }
        }
    }

    /// A background-triggered local rescan (FS watcher or backstop timer). Coalesces
    /// so overlapping triggers don't stack, and leans on `refreshLocal`'s own guards
    /// (skips while empty / checking / installing) to stay out of the way.
    private func backgroundLocalRescan() async {
        guard !localRescanRunning else { return }
        localRescanRunning = true
        defer { localRescanRunning = false }
        // An install is replacing bundles / mutating rows: a full rescan now would be
        // dropped by `refreshLocal`'s guard (and could churn a spinner row). Remember
        // the request and drain the full pass when the install settles (see `install` /
        // `installAll`). But an app that self-updated externally *while* an unrelated
        // install/batch runs — Chrome's Keystone swapping in a new build during a slow
        // App Store batch — shouldn't stay stale until the whole batch ends: clear it
        // now with a narrowed pass that touches only the settled (non-installing) rows.
        guard installing.isEmpty, !isInstallingAll else {
            localRescanDeferred = true
            await clearSettledExternalUpdates()
            return
        }
        Log.app.debug("local rescan: triggered (watcher or backstop)")
        await refreshLocal(unattended: true)
    }

    /// A narrowed local rescan run *while* an install is in flight: re-read disk and
    /// re-derive status against each row's cached remote, but replace only rows no
    /// install owned while it read (`InstallOwnership`: installing or queued at
    /// either end, or finished in between). This clears an app that self-updated
    /// externally mid-install — which the deferred full rescan would otherwise leave
    /// stale until the batch ends — without touching the installing rows, their
    /// spinners, or the global restart/staging/backup flags (the install flow owns
    /// those and recomputes them once it settles). Conservative by design: it only
    /// updates rows already on screen, so it never adds/removes rows mid-batch.
    private func clearSettledExternalUpdates() async {
        guard !results.isEmpty else { return }
        let extraScan = prefs.customScanLocations
        // Unattended, and this function's ONLY caller is `backgroundLocalRescan` —
        // a timer or an FSEvents change — so it takes the unattended gate. The
        // attended one admits `.unknown`, which here would open TestFlight's
        // container on a trigger nobody aimed at us.
        let readsTestFlight = unattendedMayReadTestFlightStore
        // Off the cooperative pool for the reason `refreshLocal` gives.
        // Not only the rows installing now are owned: one whose install
        // finished while the scan ran was read before its swap
        // (`InstallOwnership`).
        let (found, owned) = await InstallTable.scan({ installTable }) {
            await offCooperativePool(qos: .utility) {
                AppScanner(
                    extraLocations: extraScan,
                    testflight: readsTestFlight
                        ? TestFlightInventory() : TestFlightInventory(macRows: [], accessible: false)
                ).scan()
            }
        }
        let mergedByID = Dictionary(
            mergeScanned(found).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var next = results
        var changed = false
        for i in next.indices where !owned.contains(next[i].id) {
            guard let fresh = mergedByID[next[i].id],
                  fresh.status != next[i].status
                    // The PAIR, so an app that self-updated externally between
                    // builds under one marketing name is not left on screen with a
                    // stale `buildVersion` that later comparisons then trust.
                    || !VersionComparator.isSame(fresh.app.versionSide,
                                                 as: next[i].app.versionSide)
              else { continue }
            next[i] = fresh
            changed = true
        }
        guard changed else { return }
        Log.app.debug("local rescan (narrowed, mid-install): cleared settled external update(s)")
        results = sorted(next)
        syncDockBadge()
    }

    /// Run a local rescan that an in-flight install deferred (see
    /// `backgroundLocalRescan`), now that the bundles have settled — clearing any app
    /// that self-updated externally while we were installing. No-op when nothing was
    /// deferred, so a plain single install pays no extra scan.
    private func drainDeferredLocalRescan() async {
        guard localRescanDeferred, installing.isEmpty, !isInstallingAll else { return }
        await performLocalRescan(unattended: false)
    }

    /// Seed `runningAppPaths` from the current process list and keep it live.
    ///
    /// **The source of truth is KVO on `NSWorkspace.runningApplications`**, which
    /// AppKit's own header prescribes: "Instead of polling, use key-value observing
    /// to be notified of changes to this array property" (`NSRunningApplication.h`).
    /// The launch/terminate notifications are kept as a second, independent
    /// delivery path — they cost one no-op recompute each when both fire. See
    /// `docs/engine-notes/app-list-model.md` §2 for why (issue #247's measurement
    /// of where the notifications alone fell short).
    ///
    /// **What it does not change.** The property "will only change when the main
    /// run loop is run in a common mode" (same header) — exactly the condition the
    /// notifications already needed, and the reason a snapshot taken without a live
    /// run loop is stale either way.
    ///
    /// What one event costs, on the main thread: one `runningApplications`
    /// snapshot (~140 entries, ~130 with a bundle URL and ~105 of those distinct),
    /// a bundle-id set, and a `realpath` for each bundle path *not seen in the
    /// previous snapshot* — for most events, none; for a launch, the app and
    /// whatever XPC services came up with it. See `RunningBundlePathCache`'s own
    /// doc comment for what keeping that resolution buys and what it used to cost
    /// without it.
    private func armRunningAppsMonitor() {
        // Seed before observing rather than passing `.initial`: the seed must set
        // the baseline the first real change is diffed against, without running the
        // change handler's side effects (a channel pass over every bound app) at
        // launch.
        refreshRunningApps()
        // Not `[.new]`: the handler re-reads the property itself, and asking KVO to
        // carry a ~140-element array on every process event anywhere on the machine
        // buys nothing.
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            // The property mutates on the main run loop, but KVO delivers on
            // whatever thread stores the value; hop rather than assume.
            Task { @MainActor in self?.handleRunningAppsChange() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let launched = name == NSWorkspace.didLaunchApplicationNotification
                    ? notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication : nil
                let path = launched?.bundleURL
                let pid = launched?.processIdentifier
                Task { @MainActor in
                    if let path, let pid { self?.stopWatchingAdGuardInstallerIfLaunched(path: path, pid: pid) }
                    self?.handleRunningAppsChange()
                }
            }
            runningAppObservers.append(observer)
        }
    }

    /// Handle an app launch/terminate. Always refresh the running-dot set, and — when
    /// a Restart is pending — re-read the running builds to clear it.
    ///
    /// A manual quit+relaunch of a restart-pending app is the *one* update signal that
    /// never touches the .app on disk: its bundle was already swapped ahead of the
    /// still-running old process, so relaunching changes only which build is executing.
    /// The FS watcher sees no bundle write and no networked check fires, so this
    /// event is the only live one that marks it. Without recomputing here the
    /// "Relaunch" badge lingered until the 180s backstop (or the user reopening the
    /// popover) — the "I restarted it myself but it still shows Relaunch" report.
    private func handleRunningAppsChange() {
        // Both snapshots, so the channel gate below can tell which identifiers
        // actually appeared or disappeared. Taken here rather than inside
        // `refreshRunningApps` because the install paths call that one too, and
        // they have no event to gate.
        let before = runningBundleIDs
        refreshRunningApps()
        // Off by default (debug level), and the one thing that makes this monitor
        // debuggable at all: issue #247 was a *missing* event, which leaves no
        // trace anywhere. `log stream --debug --predicate 'subsystem == "..."'`
        // while opening and quitting an app answers "did the event reach us" in
        // one step, instead of another standalone observer process.
        if before != runningBundleIDs {
            let appeared = runningBundleIDs.subtracting(before).sorted()
            let left = before.subtracting(runningBundleIDs).sorted()
            Log.app.debug(
                "running apps: +[\(appeared.joined(separator: " "), privacy: .public)] -[\(left.joined(separator: " "), privacy: .public)]")
        }
        // Before the needs-restart early-out below: a quit hand-off fires exactly
        // on a terminate event, and usually with `needsRestart` empty.
        settleQuitHandoffs()
        settleOpenPromptNotes()
        // A `ChannelBinding` app launching or quitting is the other moment (besides
        // `windowAppeared`) we use to notice its channel toggle flipped in the
        // vendor app itself — the common "open Settings, flip the toggle, quit"
        // flow. Independent of the needs-restart early-out below: a channel switch
        // has nothing to do with a pending restart.
        //
        // Gated on the identifiers that actually changed. This fires for EVERY app
        // on the machine — every helper, every menu-bar utility, all day — and the
        // pass behind it reads one vendor preference per bound app (Surge's is a
        // plist read off disk). Nine of those on every launch/quit event on the
        // system is not what "free unless something changed" meant. The gate also
        // absorbs the duplicate when KVO and a notification both report one event:
        // whichever arrives second sees an unchanged set and does no work.
        if ChannelSwitchDetector.isWorthRechecking(
            runningBundleIDsChangedFrom: before, to: runningBundleIDs) {
            Task { await recheckChannelSwitches(trigger: "running-apps-change") }
        }
        // Nothing pending → nothing a relaunch could clear. A launch can't *create* a
        // needsRestart entry (that needs a newer on-disk build, which only a disk swap
        // produces — already covered by the FS watcher), so this stays a no-op on the
        // vast majority of app opens/quits. Defer to the install/check flows while
        // they're running: they recompute restart state themselves and emit their own
        // relaunch events (auto-restart), which we shouldn't race.
        guard !needsRestart.isEmpty, installing.isEmpty, !isInstallingAll, !isChecking else { return }
        // Coalesce the terminate+launch (plus helper-process) burst one restart emits
        // into a single read, and give the freshly-relaunched process a moment to
        // report its new build to `lsappinfo`.
        restartRecheckTask?.cancel()
        restartRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, !self.needsRestart.isEmpty,
                  self.installing.isEmpty, !self.isInstallingAll, !self.isChecking else { return }
            await self.computeRestartInfo()
        }
    }

    /// Recompute the set of running bundle paths from the live process list. We use
    /// each process's `bundleURL` (the .app it launched from), symlink-resolved to
    /// match how `AppScanner` records `InstalledApp.path` (it resolves symlinks too),
    /// so the comparison in `isRunning` lines up. The resolution is a `realpath`
    /// per bundle, so it goes through `runningBundlePaths`, which only pays it for
    /// paths that were not in the previous snapshot.
    private func refreshRunningApps() {
        // One snapshot, both readings: a second `runningApplications` call could
        // straddle an app launching or quitting and leave the two disagreeing.
        let running = NSWorkspace.shared.runningApplications
        runningAppPaths = runningBundlePaths.update(with: running.compactMap(\.bundleURL))
        runningBundleIDs = Set(running.compactMap(\.bundleIdentifier))
    }

    /// Post a "new updates available" banner for actionable updates the user hasn't
    /// been told about yet, diffed against a *persisted* (app key → notified
    /// version) baseline rather than the live in-memory list.
    ///
    /// Run at the end of every full refresh, so an update gets announced no matter
    /// which path discovers it first — the scheduled background check, or the manual
    /// `refresh()` that fires the first time the user opens the menu/workbench.
    /// Diffing against the in-memory `results` instead made that first manual refresh
    /// silently become the baseline, so any update it surfaced was seen but never
    /// notified (by the time the background check ran, it already had it in hand).
    private func notifyNewUpdates() {
        guard prefs.notifyOnUpdates else { return }
        // Self-staged builds (the app downloaded its own update) get their own
        // "relaunch to apply it" banner from `notifyStagedRelaunches`, on the staging
        // pass rather than here — so they ride along in this count only as much as
        // they always did via `isActionableUpdate`.
        let actionable = results.filter(isActionableUpdate)
        // Key by `key(for:)` to match how ignore/skip identify an app (survives the
        // app moving on disk). The ledger stores the offered version build-aware and
        // keeps a bounded list of them per app rather than only the last one; both
        // rules, and the measurements behind them, live in `NotifiedUpdateVersions`.
        var ledger = prefs.notifiedVersions

        // First run ever: adopt today's pending list as the baseline *silently*. The
        // user can already see it in the app; banners are for what shows up next.
        guard prefs.notificationBaselineSeeded else {
            for r in actionable { ledger.record(r.remote?.versionSide, under: prefs.key(for: r.app)) }
            prefs.setNotifiedVersions(ledger)
            prefs.notificationBaselineSeeded = true
            Log.app.info("notify: seeded baseline with \(actionable.count, privacy: .public) pending (no banner)")
            return
        }

        // Consult the legacy key too: a baseline recorded before the switch to
        // per-path keys lives under the old bundle-id key, and we don't want that
        // migration to re-announce everything once as "new". The same is true of a
        // baseline recorded before the key became build-aware, which
        // `wasAnnounced` handles by also accepting a stored marketing-only value.
        func wasNotified(_ r: UpdateResult) -> Bool {
            ledger.wasAnnounced(
                r.remote?.versionSide,
                under: [prefs.key(for: r.app), prefs.legacyKey(for: r.app)])
        }
        let newly = actionable.filter { !wasNotified($0) }

        // Record the current target version for every actionable app (so a later
        // refresh won't re-announce it), and drop entries for apps no longer present
        // in the scan to keep the map from growing without bound. Pruning first so an
        // app that left and came back in the same pass keeps the entry it just got.
        let liveKeys = Set(results.map { prefs.key(for: $0.app) })
        ledger.prune(liveKeys: liveKeys)
        for r in actionable { ledger.record(r.remote?.versionSide, under: prefs.key(for: r.app)) }
        prefs.setNotifiedVersions(ledger)

        guard !newly.isEmpty else { return }
        Log.app.info("notify: \(newly.count, privacy: .public) new updates")
        let starred = newly.filter { prefs.isWatched($0.app) }.map(\.app.name)
        let other = newly.filter { !prefs.isWatched($0.app) }.map(\.app.name)
        announce(.apps, other, prioritized: starred)
    }

    /// `notifyNewUpdates` for command-line tools: the installs a click updates
    /// (`CLIToolsModel.offered`, what the badge counts), each announced once per
    /// version, after a silent first baseline (`UpdateAnnouncementLedger`). Run
    /// whenever a check lands (`CLIToolsModel.onReport`).
    private func notifyNewCLIToolUpdates() {
        let offered = cliTools.offered.map {
            UpdateAnnouncementItem(key: $0.toolID.tag, name: $0.name ?? $0.kind.displayName,
                                   version: $0.latestVersion ?? "")
        }
        var ledger = prefs.cliToolAnnouncements
        // Every install the reports hold, offered or not: one that is gone is
        // forgotten. A check that failed leaves its installs here, unanswered.
        let newly = ledger.pass(
            enabled: prefs.notifyOnCLIToolUpdates, offered: offered,
            liveKeys: Set(cliTools.statuses.map(\.toolID.tag)))
        if ledger != prefs.cliToolAnnouncements { prefs.cliToolAnnouncements = ledger }
        announce(.commandLineTools, newly)
    }

    /// Processes left on a tool's old copy after it updated: said once per
    /// process, under the tools' own notification switch, and withdrawn once
    /// they are gone.
    ///
    /// `changed`: fewer left and none new (some exited, or the tool was put
    /// back on the version some of them run) — the banner's text is replaced
    /// quietly rather than announced again.
    private func notifyStaleCLIProcesses(_ newly: [CLIToolStatus], _ changed: [CLIToolStatus], _ cleared: [CLIToolID]) {
        UpdateNotifier.clearCLIStillRunning(tags: cleared.map(\.tag))
        guard prefs.notifyOnCLIToolUpdates else { return }
        for (status, quietly) in newly.map({ ($0, false) }) + changed.map({ ($0, true) }) {
            guard let usage = cliTools.usage[status.toolID],
                  let line = CLIToolWording.stillRunning(usage, of: status.kind) else { continue }
            Log.app.notice("cli-tools: \(status.kind.displayName, privacy: .public) at \(status.path, privacy: .public) — \(line, privacy: .public) (pids \(usage.stale.map(\.pid).description, privacy: .public))\(quietly ? " [text updated quietly, if still listed]" : "", privacy: .public)")
            // Posted only if the banner should still say exactly this when the
            // asynchronous check for a quiet update comes back.
            let pids = Set(usage.stale.map(\.pid)), id = status.toolID
            UpdateNotifier.cliStillRunning(
                tool: status.name ?? status.kind.displayName, line: line, tag: id.tag, quietly: quietly,
                stillWanted: { [weak self] in self?.cliTools.bannerProcesses(id) == pids })
        }
    }

    /// Whether one of the app's own windows — the popover, the workbench,
    /// Settings — is on screen. The status item's own window is always
    /// visible and does not count.
    static func anyWindowOnScreen() -> Bool {
        NSApp.windows.contains { window in
            window.isVisible && window.occlusionState.contains(.visible)
                && !String(describing: type(of: window)).contains("StatusBar")
        }
    }

    /// The same for Homebrew: formulae, and the casks that install no app
    /// (`brewOutdatedFormulae`; a cask's app is an app row already). Run after a
    /// read of brew's outdated list that succeeded.
    private func notifyNewHomebrewUpdates() {
        let offered = brewOutdatedFormulae.map {
            UpdateAnnouncementItem(key: "\($0.kind.rawValue):\($0.name)", name: $0.name, version: $0.currentVersion)
        }
        var ledger = prefs.homebrewAnnouncements
        // The ledger retains previous announcements; only a complete successful
        // check reaches this method. Failed reads never establish a new baseline.
        let newly = ledger.pass(enabled: prefs.notifyOnHomebrewUpdates, offered: offered, liveKeys: nil)
        if ledger != prefs.homebrewAnnouncements { prefs.homebrewAnnouncements = ledger }
        announce(.homebrew, newly)
    }

    private struct PendingAnnouncementNames {
        var prioritized: [String] = []
        var other: [String] = []

        var ordered: [String] { prioritized + other }
    }

    /// What has newly appeared since the last banner, per category, until the
    /// round settles (`announce`).
    @ObservationIgnored private var pendingAnnouncements: [UpdateBanner.Category: PendingAnnouncementNames] = [:]
    @ObservationIgnored private var announcementFlush: Task<Void, Never>?
    /// `readBrewFormulae` reads and background `brew update`s under way, so a
    /// banner waits for Homebrew's part of the round.
    @ObservationIgnored private var brewReadsInFlight = 0

    /// Hold `names` for the round's one banner. The apps, the command-line tools
    /// and Homebrew are checked side by side and land seconds apart — on a tick,
    /// and on an open of the popover alike — and a banner each would be three
    /// banners for one round. So the banner goes out once none of the three is
    /// still checking, or after five minutes whatever is still running.
    private func announce(_ category: UpdateBanner.Category, _ names: [String], prioritized: [String] = []) {
        guard !names.isEmpty || !prioritized.isEmpty else { return }
        pendingAnnouncements[category, default: PendingAnnouncementNames()].prioritized += prioritized
        pendingAnnouncements[category, default: PendingAnnouncementNames()].other += names
        guard announcementFlush == nil else { return }
        announcementFlush = Task { @MainActor [weak self] in
            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if !self.isRoundInFlight { break }
            }
            self?.postAnnouncements()
        }
    }

    /// Any of the three parts of a round still checking.
    private var isRoundInFlight: Bool {
        isRefreshing || isScanning || isChecking || cliTools.checking || brewReadsInFlight > 0
    }

    private func postAnnouncements() {
        announcementFlush = nil
        let pending = pendingAnnouncements
        pendingAnnouncements = [:]
        // The switches are read now, not when the names were held: one turned off
        // in between keeps its category out of this banner too.
        let parts = [
            UpdateBanner.Part(category: .apps, enabled: prefs.notifyOnUpdates,
                              newly: pending[.apps]?.ordered ?? [], pending: results.filter(isActionableUpdate).count),
            UpdateBanner.Part(category: .commandLineTools, enabled: prefs.notifyOnCLIToolUpdates,
                              newly: pending[.commandLineTools]?.ordered ?? [], pending: cliTools.offered.count),
            UpdateBanner.Part(category: .homebrew, enabled: prefs.notifyOnHomebrewUpdates,
                              newly: pending[.homebrew]?.ordered ?? [], pending: brewOutdatedFormulae.count),
        ]
        guard let banner = UpdateBanner.compose(parts) else { return }
        Log.app.info("notify: banner for \(banner.names.count, privacy: .public) new of \(banner.total, privacy: .public) pending")
        UpdateNotifier.updatesAvailable(total: banner.total, newItems: banner.names, appsOnly: banner.appsOnly)
    }

    // MARK: - Recheck

    /// Re-read one app from disk and re-check it across all sources. Cheap
    /// enough to run right before installing, as a guard against acting on a
    /// stale row.
    ///
    /// Returns `nil` when the re-scan found no readable bundle at this row's
    /// own path at all — see `PreInstallDecision.unreadable` for what that can
    /// mean and why it cannot say which. The caller must decide what nil means
    /// for its own ending; this used to paper over it with `?? result`, which
    /// silently reused the stale offer and cancelled out the identity guard
    /// `recheckMany` stands behind it for (#440).
    private func recheck(_ result: UpdateResult, scanned: [InstalledApp]? = nil) async -> UpdateResult? {
        await recheckMany([result], scanned: scanned).first
    }

    /// The batch form: one disk read and one `UpdateChecker` for the whole set,
    /// rather than `recheck` per row. `retryFailedChecks` can hand this a hundred
    /// rows after an outage, and per-row it would mean a hundred reads and a hundred
    /// GitHub-token resolves for one answer each.
    ///
    /// The read is scoped to the rows' own bundles (`AppScanner.scan(bundlesAt:)`),
    /// not a sweep of every location: a recheck is only ever asked about rows it
    /// already holds, and sweeping ~145 apps to re-read one was the bulk of an
    /// Update click's disk work — twice per click, before and after the install
    /// (issue #226). Anything a sweep would find that this cannot — an app installed
    /// since, a clone that would now dedupe differently, a row whose custom folder
    /// was removed in Settings — is the next full scan's job. The token comes from
    /// `githubTokenForRecheck` for the same reason.
    ///
    /// Rows that no longer scan (uninstalled between the failure and the retry)
    /// simply come back missing, which is why callers keep their own copy.
    private func recheckMany(
        _ targets: [UpdateResult], scanned readback: [InstalledApp]? = nil, installOffer: UpdateResult? = nil
    ) async -> [UpdateResult] {
        let ids = Set(targets.map(\.id))
        guard !ids.isEmpty else { return [] }
        let toolbox = await Task.detached(priority: .userInitiated) { Self.toolboxInventory() }.value
        let resolved = await githubTokenForRecheck()
        let githubToken = resolved.token
        let bundles = targets.map(\.app.path)
        // Scanned without TestFlight's store, which `ScanRowAssembly.recheck` reads
        // afterwards and only for a TestFlight row — so a post-install recheck
        // still never waits on that container's gate.
        let scanned: [InstalledApp]
        if let readback {
            scanned = readback
        } else {
            scanned = await Task.detached(priority: .userInitiated) {
                AppScanner(toolbox: toolbox, testflight: TestFlightInventory(macRows: [], accessible: false))
                    .scan(bundlesAt: bundles)
            }.value
        }
        // Identity is the resolved path, which is what a row already carries, so
        // this normally admits everything. Kept as the guard it always was: a bundle
        // that now resolves elsewhere reads as gone, not as a row under another id.
        let fresh = scanned.filter { ids.contains($0.id) }
        guard !fresh.isEmpty else { return [] }
        // A recheck is the user insisting, so it must not be answered out of the
        // App Store page cache — for an iOS-on-Mac listing that page is the only
        // version source, and its hour-long TTL would otherwise hand back the
        // same answer the user just told us they don't believe. `freshening:
        // true` scopes the drop to just `fresh`'s bundleIDs, not every App
        // Store app: this path also fires from `recheckChannelSwitches`
        // (FSEvents / running-app changes), so an unrelated app's channel flip
        // must not force a live re-scrape of every OTHER App Store app too —
        // see `AppStorePageCache.invalidateAll`'s doc comment for the incident
        // this replaced. The checker drops the memo for exactly the array it
        // is about to check — the apps `ScanRowAssembly.recheck` hands `check`,
        // passed once — so the invalidated set and the checked set can no longer
        // drift apart.
        let sources = await makeSources(token: githubToken)
        let maxConcurrency = prefs.maxConcurrency
        let brewFallback = prefs.brewFallback
        // Under the generation the token was resolved in, which is what these
        // sources send even after a change in Settings (`GitHubTokenForRecheck`).
        let (rows, kept) = await GitHubCredentials.$pinnedGeneration.withValue(resolved.generation) { await ScanRowAssembly.recheck(
            targets, scanned: fresh,
            mayRead: mayReadTestFlightStore,
            read: {
                await Self.firstResult(
                    of: Task.detached(priority: .userInitiated) { await TestFlightInventory.loadOffPool() },
                    within: .seconds(2))
            },
            proofs: ResolvedChannelStore.Snapshot(),
            check: { apps, testflight in
                // What qualifies that store's answer, read as
                // `recheckTestFlightRowsOnce` reads it, so a recheck cannot call a
                // beta current that a round would call unbounded. Neither is read
                // unless the store was.
                let announcements: TestFlightAnnouncements? = testflight.accessible
                    ? await Self.firstResult(
                        of: Task.detached(priority: .userInitiated) { await TestFlightAnnouncements.loadOffPool() },
                        within: .seconds(2))
                    : nil
                let signedIn: Bool? = testflight.accessible ? await AppStoreSignIn.current() : nil
                let checker = UpdateChecker(
                    sources: sources,
                    maxConcurrency: maxConcurrency,
                    brewFallback: brewFallback,
                    toolbox: ToolboxSource(inventory: toolbox),
                    testflight: testflight,
                    announcements: announcements,
                    appStoreSignedIn: signedIn,
                    channelStore: ResolvedChannelStore.shared)
                return await checker.checkingInstall(of: installOffer).check(apps, freshening: true)
            }) }
        // Said out loud, because nothing else will: the caller logs a kept row's
        // status next as if it were an answer, and on screen a kept row looks
        // exactly like a checked one.
        if !kept.isEmpty {
            Log.app.notice("recheck: TestFlight's store did not open or was mid-rebuild — kept \(kept.count, privacy: .public) TestFlight row(s) as they were: \(kept.map(\.app.name).joined(separator: ", "), privacy: .public)")
        }
        return rows
    }

    // MARK: - Failed checks

    /// Rows whose last check ended in `.error` — every source either missed or
    /// threw, so we do not know whether that app has an update.
    ///
    /// This has to be visible somewhere. A failed check used to be indistinguishable
    /// from a clean one: `.error` rows are filtered out of the popover unless "Show
    /// all" is on, and the header reads its text off `updateCount`, which counts
    /// only actionable updates — so a round where every networked source failed
    /// rendered as "127 apps · up to date". That is the worst possible way to be
    /// wrong: it is the same screen the user gets when everything really is fine.
    ///
    /// `NetworkMonitor` does not cover this. It defers the *scheduled* check while
    /// `NWPathMonitor` reports no path, but the failure that prompted this was a
    /// local proxy dropping connections with the interface up and satisfied — the
    /// path was fine, every request was not.
    /// How many *completed* rounds in a row each row has come back `.error`. Keyed
    /// by `UpdateResult.id` (the install path). In memory only — a fresh launch
    /// starts everyone at zero, which is the right bias: after a relaunch we have no
    /// evidence a failure is chronic and should say so once more.
    ///
    /// This is the ONLY place a chronic streak is tracked. `RowAction.state(for:)`
    /// — the ladder both the popover and the workbench draw a row from — has no
    /// notion of it and is not meant to: see `failedCheckResults` below and
    /// `CheckFailureRules` for why (issue #264).
    @ObservationIgnored private var consecutiveCheckFailures: [String: Int] = [:]

    /// Update the streaks from one completed round, and drop rows that are gone.
    /// Called only from `performRefresh` — deliberately NOT from `retryFailedChecks`,
    /// or a user clicking Retry a few times during an outage would mark the whole
    /// outage chronic and hide the very banner they were responding to.
    private func recordCheckOutcomes(_ checked: [UpdateResult]) {
        let next = CheckFailureRules.streaks(consecutiveCheckFailures, after: .round, checked: checked)
        let newlyChronic = next.filter {
            $0.value == CheckFailureRules.chronicThreshold
        }.keys.sorted()
        if !newlyChronic.isEmpty {
            Log.app.info(
                "check failures now chronic (hidden from the banner): \(newlyChronic.joined(separator: ", "), privacy: .public)")
        }
        consecutiveCheckFailures = next
    }

    /// Rows this many rounds deep stop driving the *aggregate* surfaces below —
    /// the banner, the header's "N not checked" line, and the bulk-retry target
    /// list. They do NOT stop being `.checkFailed` rows: `RowAction.state(for:)`
    /// never reads `consecutiveCheckFailures` (it has no parameter for it), so a
    /// chronic row keeps its own orange Failed badge — with its own per-row
    /// Retry, which re-checks only this app rather than every failed row the way
    /// the banner's Retry does — for as long as it keeps failing.
    ///
    /// That split is deliberate, not an oversight (issue #264): the banner is one
    /// global claim ("your checks are healthy") that becomes false advice once a
    /// failure is permanent — a vendor that retired its feed fails identically
    /// forever, and Alfred's appcast did exactly that for weeks. Left counted, it
    /// pins the banner up with a Retry that just re-runs the same 404, and stops
    /// the header from ever reading "up to date" again. A row's own badge makes
    /// no such claim; it states one fact about one app, and that fact stays true.
    /// Silencing it would blank the row in the workbench, which shows every
    /// result unconditionally (no "Show all" gate) — and a blank row there reads
    /// as "up to date", which is the specific failure mode `RowActionState`
    /// exists to rule out for every non-quiet state. See `CheckFailureRules`.
    var failedCheckResults: [UpdateResult] {
        results.filter {
            // Ignoring a failed row leaves its last answer in memory until
            // refresh. Neither Retry nor the banner's target list includes it.
            guard case .error = $0.status, !prefs.isIgnored($0.app) else { return false }
            return !CheckFailureRules.isChronic(
                consecutiveFailures: consecutiveCheckFailures[$0.id] ?? 0)
        }
    }

    var failedCheckCount: Int { failedCheckResults.count }

    /// The error text the most failed rows share, for the banner's subtitle. One
    /// cause usually explains the whole cluster ("Could not connect to the server."),
    /// and naming it is the difference between "something went wrong" and knowing
    /// to look at the network.
    var failedCheckSummary: String? {
        let texts = failedCheckResults.compactMap { result -> String? in
            if case .error(let message) = result.status { return message }
            return nil
        }
        return Dictionary(grouping: texts, by: { $0 })
            .max { $0.value.count < $1.value.count }?.key
    }

    /// True while `retryFailedChecks` is in flight, so the banner can show a spinner
    /// instead of an armed button.
    private(set) var isRetryingFailedChecks = false

    /// The one automatic retry a scheduled round with transient failures earns,
    /// while it waits out `CheckFailureRules.automaticRetryDelay` (#899). Cancelled
    /// by the next round starting; never re-armed by the retry itself.
    @ObservationIgnored private var automaticRetryTask: Task<Void, Never>?

    /// After a completed round: arm its automatic retry, if it earned one
    /// (`CheckFailureRules.automaticRetryTargets` decides which rows, if any).
    ///
    /// The retry goes through `retryFailedChecks`, never a refresh, so it cannot
    /// reach `recordCheckOutcomes` and advance a chronic streak. It inherits that
    /// method's busy/installing guards, and it is dropped if the path would defer a
    /// scheduled tick (offline, Low Data Mode, a hotspot)
    /// when it fires, rather than failing the same rows a second time. Dropped
    /// means dropped: the next round has those rows.
    private func scheduleAutomaticRetry(afterRound checked: [UpdateResult], intent: RefreshIntent) {
        let targets = CheckFailureRules.automaticRetryTargets(
            afterRound: checked, intent: intent, streaks: consecutiveCheckFailures)
        guard !targets.isEmpty else { return }
        let delay = CheckFailureRules.automaticRetryDelay
        Log.app.info("retry failed: \(targets.count, privacy: .public) rows failed transiently — one automatic retry in \(delay, privacy: .public)")
        automaticRetryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.automaticRetryTask = nil
            // The same gate as the scheduled tick: this retry is just as
            // unasked-for, so a hotspot or Low Data Mode drops it too.
            if let why = NetworkMonitor.shared.path.deferralReason {
                Log.app.info("retry failed: automatic retry dropped — \(why, privacy: .public)")
                return
            }
            await self.retryFailedChecks(only: targets)
        }
    }

    /// Re-check exactly the rows that failed, leaving every settled row alone.
    ///
    /// Deliberately not a plain `refresh()`: a full refresh blanks all ~130 rows to
    /// `.unknown` and re-asks every source, when the thing that needs re-asking is
    /// the handful that errored. Rows already busy with an install are skipped —
    /// their own flow re-checks them.
    func retryFailedChecks() async {
        await retryFailedChecks(only: nil)
    }

    /// `only`: the automatic retry's rows. Still intersected with the rows failing
    /// NOW, so a row that recovered or went chronic in between is not re-asked.
    private func retryFailedChecks(only ids: Set<String>?) async {
        guard !isRetryingFailedChecks, !isRefreshing, !isInstallingAll, installing.isEmpty else { return }
        // Same rule the full refresh applies: an ignored app is not asked after, so
        // retrying must not spend the request `performRefresh` refuses to spend.
        // Nor a row GitHub's rate limit stopped while the budget is still closed:
        // the gate would refuse it unsent, and asking only to be refused reads
        // as a Retry that does nothing.
        let paused = gitHubPausedUntil != nil
        let targets = failedCheckResults.filter {
            prefs.deservesCheck($0.app) && (ids?.contains($0.id) ?? true)
                && !(paused && $0.status.isRateLimitError)
        }
        guard !targets.isEmpty else { return }
        Log.app.info("retry failed: re-checking \(targets.count, privacy: .public) errored rows\(ids == nil ? "" : " (automatic)", privacy: .public)")

        // `isChecking`, NOT per-row `installing` claims. `installing` is the app's
        // global "something is in flight" predicate — `canRefresh`, `canUpdateAll`,
        // `refreshLocal` and `installAll` all read `installing.isEmpty` — so claiming
        // 120 rows after an outage would make Update All *vanish* from the header and
        // grey out Refresh for minutes with nothing on screen saying why (the header
        // spinner keys off `listActivity.isRoundInFlight`, which those claims never
        // set — but `isChecking` does, so the spinner runs for this too).
        // `isChecking` disables the same controls for the same duration, but it is
        // what a check in flight actually is, and it shows the spinner while it runs.
        // It also keeps the failed rows out of `visible`, which claims would have
        // popped in as ~120 spinner rows and resized the popover twice.
        isRetryingFailedChecks = true
        isChecking = true
        defer {
            isRetryingFailedChecks = false
            isChecking = false
        }
        let updated = await recheckMany(targets)
        for result in updated { replaceRow(result) }
        // A no-op, by rule: a retry is not a round (`CheckFailureRules.streaks`).
        consecutiveCheckFailures = CheckFailureRules.streaks(
            consecutiveCheckFailures, after: .retry, checked: updated)
        // A row can come back "already updated on disk, needs a restart"; without this
        // it gets no Restart badge until the next rescan.
        await computeRestartInfo()
        syncDockBadge()
        // `refreshLocal`/`backgroundLocalRescan` skip while `isChecking` and leave
        // `localRescanDeferred` set, exactly as they do during an install. Drain it
        // here for the same reason `install` does, rather than making an FS event
        // that landed mid-retry wait for the 180s backstop.
        await drainDeferredLocalRescan()
        Log.app.info(
            "retry failed: \(updated.count, privacy: .public) re-checked, \(self.failedCheckCount, privacy: .public) still failing")
    }

    // MARK: - Channel-switch recheck

    /// Bound-app id (lowercased bundle id) → fingerprint of the channel we last
    /// resolved for it (see `ChannelSwitchDetector`). Empty until the first call
    /// to `recheckChannelSwitches`; that first call seeds it rather than treating
    /// every bound app as having just "changed".
    @ObservationIgnored private var lastSeenChannelFingerprints: [String: String] = [:]
    /// Guards against overlapping passes — a bound app's launch and terminate
    /// notifications can arrive back to back — queuing duplicate rechecks.
    /// The channel-switch pass currently in flight, so a newer trigger can
    /// supersede it (see `recheckChannelSwitches`).
    @ObservationIgnored private var channelRecheckTask: Task<Void, Never>?

    /// The bound-app ids currently on screen. Main-actor (it reads `results`) but
    /// pure memory — the disk-touching half is `fingerprints(forBoundIDs:)`.
    private func onScreenBoundBundleIDs() -> [String] {
        results.compactMap { $0.app.watchedChannelID }
    }

    /// Resolve each bound app's channel and fingerprint it. Network-free, but NOT
    /// free: `ChannelBinding.resolve` reads another app's preferences, and Surge's
    /// resolver reads a plist off disk with `Data(contentsOf:)`. Every other
    /// `AppScanner`/resolver call site in this file is wrapped in `Task.detached`
    /// for exactly that reason, and this one is called from an event that fires on
    /// every app launch and quit on the machine — so it is `nonisolated` and runs
    /// off the main actor like its neighbours, rather than being the one exception.
    private nonisolated static func fingerprints(forBoundIDs ids: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for id in ids {
            out[id] = ChannelSwitchDetector.recheckFingerprint(bundleID: id)
        }
        return out
    }

    /// Re-check any `ChannelBinding` app (Tailscale, Fork, Surge, …) whose own
    /// channel toggle changed since we last looked — the fix for the bug where
    /// switching Tailscale's Settings from Unstable back to Stable left its row
    /// pinned to the old unstable target until the next scheduled check. The
    /// channel choice lives entirely in the vendor app's own private preference,
    /// so neither our FS watcher (it watches app *bundles*, not another app's
    /// prefs) nor a networked check re-derives it on its own — the row is
    /// otherwise stuck until the next scheduled check, up to an hour away.
    ///
    /// Resolves fresh and compares fingerprints (`ChannelSwitchDetector`) first —
    /// free, no network, no I/O beyond a handful of `CFPreferences`/plist reads —
    /// and only rechecks (a real scan + networked check, same path as
    /// `recheckAfterUnignore`/`retry`) the rows that actually flipped.
    ///
    /// Called from three sites, chosen after checking on this machine that a
    /// cross-process preference-change notification (`NSDistributedNotificationCenter`,
    /// the Darwin notify center) is not reliably delivered here — see the report
    /// alongside this change for the actual test and its output:
    /// `handleRunningAppsChange` (a bound app launching/quitting — the common
    /// "open Settings, flip the toggle, quit" flow), `windowAppeared` (the
    /// user comes back to DuoUpdater itself — the "leave the vendor app running"
    /// flow), and the preference-path watcher armed in `armLocalRescan`
    /// (`"prefs-watch"`) for the case those two both miss. Coalesced against
    /// overlapping calls.
    private func recheckChannelSwitches(trigger: String) async {
        guard !results.isEmpty else { return }
        // Latest wins: a pass already on the network was started from a choice the
        // user has since left, so its verdict is not merely late but wrong, and
        // letting it finish would write the superseded track into the row. Cancel it
        // and start over rather than queueing behind it or dropping the new trigger —
        // see `docs/engine-notes/app-list-model.md` §3 for what the dropped-trigger
        // design did instead, and why (issue #74).
        let previous = channelRecheckTask
        previous?.cancel()
        let task = Task { @MainActor [weak self] in
            // `Task.cancel()` only raises a flag: the superseded pass keeps running
            // (and holding `installing[id] = .checking` on its claimed rows) until its
            // `recheck` returns, so starting a new claim pass on top of it just skips
            // those same rows. See `docs/engine-notes/app-list-model.md` §3 for the
            // race that let a flip go un-rechecked by either pass, and how narrow it
            // turned out to be (issue #74).
            //
            // So wait the old pass out. It happens HERE, inside the new task, so that
            // `channelRecheckTask` below is still assigned synchronously: a third
            // trigger then cancels this task and chains behind it, instead of two
            // triggers both getting past a suspension point and running at once.
            _ = await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.runChannelSwitchRecheck(trigger: trigger)
        }
        channelRecheckTask = task
        await task.value
    }

    /// One pass of the above, as a cancellable unit.
    ///
    /// Fingerprints are booked per id, only once that id's recheck has actually
    /// finished (`ChannelSwitchDetector.booked`). A pass cancelled partway leaves
    /// the ids it never reached looking changed, so the pass that superseded it
    /// picks them up instead of inheriting a cache that claims they were handled.
    private func runChannelSwitchRecheck(trigger: String) async {
        let ids = onScreenBoundBundleIDs()
        guard !ids.isEmpty else { return }
        let current = await Task.detached(priority: .utility) {
            Self.fingerprints(forBoundIDs: ids)
        }.value
        guard !Task.isCancelled else { return }
        let (changed, _) = ChannelSwitchDetector.changes(
            current: current, lastSeen: lastSeenChannelFingerprints)
        guard !changed.isEmpty else {
            // Nothing flipped, but still seed first sightings and prune ids that
            // dropped out of the scan — the bookkeeping `changes` would have done.
            lastSeenChannelFingerprints = ChannelSwitchDetector.booked(
                current: current, lastSeen: lastSeenChannelFingerprints,
                changed: [], completed: [])
            return
        }

        let targets = results.filter {
            guard let id = $0.app.watchedChannelID else { return false }
            return changed.contains(id)
        }
        // Mark every target busy BEFORE the first network call, not one at a time as
        // we reach it. The row's action button is replaced by the checking state, so
        // this is what stops a click landing on a verdict the flip has already
        // invalidated — the window between the toggle and the new answer used to
        // measure ~2.4s (`docs/engine-notes/app-list-model.md` §3; not re-measured
        // since the debounce above was cut), and only the marked part of it is safe.
        var claimed: [UpdateResult] = []
        for result in targets where installing[result.id] == nil {
            installing[result.id] = .checking
            claimed.append(result)
        }
        // Whatever happens below — finished, cancelled, or thrown out of — no row is
        // left wearing a spinner that nothing is driving any more. Narrowly, though:
        // a row leaves `outstanding` the moment its own recheck lands, and the sweep
        // only clears one still wearing the `.checking` THIS pass put on it. Between
        // one row's recheck finishing and the next one's network call returning the
        // user can press Update on the finished row, and a blind
        // `installing[id] = nil` here would strip the stage off that install.
        var outstanding = Set(claimed.map(\.id))
        defer {
            for id in outstanding where installing[id] == .checking { installing[id] = nil }
        }

        var completed = Set<String>()
        for result in claimed {
            guard !Task.isCancelled else { break }
            let updated = await recheck(result)
            // The second check is not redundant with the first, and it must stay: a
            // cancellation that lands *during* the await poisons the answer rather than
            // merely dating it. `UpdateChecker.check` cancels its in-flight source fetches
            // and still returns a result for each, so what comes back here is an `.error`
            // row — "we don't know whether this app has an update" — not the verdict for
            // the channel the user just chose. Booking that would replace a good row with
            // a red one. Drop it instead; the id stays unbooked, so the superseding pass
            // re-claims it.
            guard !Task.isCancelled else { break }
            installing[result.id] = nil
            outstanding.remove(result.id)
            guard let updated else {
                // See `refreshRow`'s comment: a nil recheck keeps the existing
                // row rather than dropping it, and leaves this id unbooked so a
                // later fingerprint pass can retry it.
                continue
            }
            replaceRow(updated)
            if let id = result.app.bundleID?.lowercased() { completed.insert(id) }
            Log.app.info(
                "channel switch re-check (\(trigger, privacy: .public)): \(updated.app.name, privacy: .public) → \(String(describing: updated.status), privacy: .public)")
        }
        lastSeenChannelFingerprints = ChannelSwitchDetector.booked(
            current: current, lastSeen: lastSeenChannelFingerprints,
            changed: changed, completed: completed)
        // Unconditionally, even when cancelled: rows were replaced above, so the badge is
        // now out of step with them. Skipping it here left nothing to correct it — the
        // superseding pass compares against the fingerprints just booked, finds nothing
        // changed, and returns through a branch that never syncs either, so the badge
        // kept its pre-switch count until the next scheduled check.
        syncDockBadge()
    }

    /// Re-run the update check for one app. Two affordances share this, and
    /// deliberately so — they ask the same question and must answer it the same
    /// way: the retry on an `.error` row (a transient GitHub rate-limit, say), and
    /// "Check Again" in the row's context menu, which is how a user asks about one
    /// app without paying for a whole sweep.
    ///
    /// It re-derives the running set first, so it also corrects a row whose
    /// *running* state has gone stale. `armRunningAppsMonitor` keeps that set
    /// live off KVO on `runningApplications`, measured to catch what the
    /// launch/terminate notifications miss (issue #247) — but this call is a
    /// floor under that live path, not a substitute for it, the same reasoning
    /// `performRefresh` and `performLocalRescan` take it for. That recompute is
    /// whole-set and, since the resolutions are memoized, 0.095 ms; it happens
    /// before the network check rather than after, so the dot is right the
    /// moment the row starts checking instead of when the source answers.
    ///
    /// Reuses the install-stage spinner to show "Checking" on just that row, and
    /// bails if the row is already busy (installing or mid-recheck).
    func retry(_ result: UpdateResult) async {
        let id = result.id
        guard installing[id] == nil else { return }
        // The row's Retry is not offered while the budget is closed
        // (`RowActions.retryPausedUntil`); this holds for any other way in.
        if result.status.isRateLimitError, let until = gitHubPausedUntil {
            Log.app.notice("retry: \(result.app.name, privacy: .public) held back — GitHub API closed until \(until.formatted(.iso8601), privacy: .public)")
            return
        }
        Log.app.info("retry: re-checking \(result.app.name, privacy: .public)")
        refreshRunningApps()
        installing[id] = .checking
        // See `refreshRow`'s comment: a nil recheck keeps the existing row
        // rather than dropping it.
        guard let updated = await recheck(result) else {
            installing[id] = nil
            Log.app.info("retry done: \(result.app.name, privacy: .public) — no readable bundle found; row kept")
            return
        }
        installing[id] = nil
        replaceRow(updated)
        Log.app.info("retry done: \(updated.app.name, privacy: .public) → \(String(describing: updated.status), privacy: .public)")
    }

    private func publishPreInstallCheck(
        _ result: UpdateResult, offered: UpdateResult, decision: PreInstallDecision
    ) {
        // A regressed answer must NOT become the row. Writing it in replaces a
        // real "1.0.9 available" with "1.0.8, up to date", and an up-to-date row
        // filters out of the list entirely — which is exactly how a swallowed
        // click came to look like a finished one. Every other ending still
        // replaces the row: those are answers, and the row should show them.
        //
        // Only the REMOTE half is in doubt, though, so the disk read the re-check
        // just did is kept and the status recomputed from it. Dropping the whole
        // result would leave the row describing a bundle that may have moved under
        // it — if the app updated itself in the same window, the row would go on
        // offering a version it already has, on every click, until the next full
        // refresh rebuilt it.
        if decision == .answerRegressed, let offeredRemote = offered.remote {
            var row = result.carriedForward(
                onto: result.app, remote: offeredRemote,
                status: UpdateChecker.evaluate(installed: result.app, remote: offeredRemote),
                proven: result.provenChannel)
            // The re-check read the Team ID only if it found an update; the
            // offered row's reading holds while the copy is the same one.
            row.installedLacksTeamIdentifier = result.installedLacksTeamIdentifier
                || (offered.installedLacksTeamIdentifier
                    && offered.app.shortVersion == result.app.shortVersion
                    && offered.app.buildVersion == result.app.buildVersion)
            replaceRow(row, carryingOffer: true)
        } else {
            replaceRow(result)
        }
    }

    private func publishCheckRound(_ checked: [UpdateResult], baseline: [UpdateResult]) {
        let published = CheckRoundWriteBack.publishing(checked, changedSince: baseline, live: results)
        // A retry can finish during the sweep. Never learn from a discarded answer.
        for (answer, winner) in zip(checked, published) where answer == winner {
            checkedSourceGroups.record(answer)
        }
        results = sorted(published)
    }

    /// Replace a single row by id and re-sort.
    private func replaceRow(_ updated: UpdateResult, carryingOffer: Bool = false) {
        if let idx = results.firstIndex(where: { $0.id == updated.id }) {
            if !carryingOffer { checkedSourceGroups.record(updated) }
            results[idx] = updated
            results = sorted(results)
        }
    }

    /// Actionable rows first: apps updated-on-disk that still need a restart,
    /// then pending updates, then everything else — with the intra-tier order
    /// chosen by the user (`Preferences.appSortOrder`: name, or newest release).
    /// Needs-restart is the most urgent action (the update already landed and
    /// only a restart stands between the user and the new version), so it sorts
    /// ahead of pending updates rather than sinking below them.
    ///
    /// …except while the order is frozen (see `pinRowOrder`), when every row the
    /// user can already see keeps the slot it had, whatever its rank has become.
    /// The order is `RowOrder.sorted` in Core, where it is executed. This is the
    /// wiring that hands it the tables it ranks by.
    private func sorted(_ list: [UpdateResult]) -> [UpdateResult] {
        RowOrder.sorted(
            list, needsRestart: needsRestart,
            stagedSelfUpdates: pendingSelfUpdate,
            armedSelfInstallers: armedSelfInstallers, pinnedOrder: pinnedOrder,
            sort: prefs.appSortOrder)
    }

    /// Re-apply the current sort to the rows already on screen.
    ///
    /// The sort order is a reading preference, not a scan result, so changing it
    /// must not wait for the next check. The workbench calls this from its sort
    /// menu; a second window reading `results` sees the new order on the same
    /// write. While a round is frozen the pinned slots still win — the menu is
    /// not a reason to move a row out from under a click already aimed at it.
    func appSortOrderChanged() {
        let next = sorted(results)
        guard next != results else { return }
        results = next
    }


    // MARK: - Frozen row order
    //
    // The list re-sorts on every rank change, and a row's rank changes the moment
    // its install lands: it drops out of the pending tier, or picks up a Restart
    // badge and jumps to the top. Either way every row below it shifts by one —
    // under the pointer of someone who is working down the list clicking Update,
    // which is how you end up updating the app you did not mean to. A single
    // install fires that re-sort three times over (`replaceRow`,
    // `computeRestartInfo`, `computeSelfUpdateStaging`), and the mid-install
    // rescan that clears externally-updated apps can fire it at any moment on top.
    //
    // So while the user is acting on the list, freeze it: whatever happens to a
    // row's rank, it stays where they last saw it, finishing in place with its
    // "Installed ✓". When the round is over — nothing installing, queued,
    // relaunching, or holding its confirmation — the freeze lifts and the list
    // re-sorts *once*, which is when the finished rows drop to the bottom tier and
    // filter out as they always have. One reflow at the end instead of one per app.

    /// Row id → the slot it occupied when the order was frozen.
    @ObservationIgnored private var pinnedOrder: [String: Int] = [:]

    /// Row id → its update-source section when the order was frozen. Held for the
    /// same reason as `pinnedOrder`: a Homebrew copy updated through Sparkle goes
    /// from Sparkle's section to Homebrew's once it is up to date, and with the
    /// list grouped that moves it, and every row under it, while the user is
    /// still clicking. Observed, unlike `pinnedOrder`: the release can regroup
    /// rows without changing `results`, and the lists must redraw then.
    private var pinnedSourceGroups: [String: UpdateSourceGroup] = [:]

    // Session-only presentation state. The failed result itself keeps its
    // error and has no offer, download URL or installation authority.
    @ObservationIgnored private var checkedSourceGroups = CheckedSourceGroups()

    /// The section `row` is listed under when the apps list is grouped by update
    /// source: the one it had when the order was frozen, while it is.
    func sourceGroup(for row: UpdateResult) -> UpdateSourceGroup {
        pinnedSourceGroups[row.id] ?? checkedSourceGroups.group(for: row)
    }

    /// Freeze the current order, if it isn't already. Called wherever work starts
    /// on a row (install, restart, staged relaunch) — the first one freezes and the
    /// rest ride along, so a batch or a run of clicks shares one snapshot.
    private func pinRowOrder() {
        guard pinnedOrder.isEmpty else { return }
        // `uniquingKeysWith:`, not `uniqueKeysWithValues:` — matching how this file
        // builds every other id-keyed map. Duplicate ids should be impossible (the
        // scanner dedupes on resolved path), but a freeze is a cosmetic nicety and
        // must never be the thing that traps.
        pinnedOrder = Dictionary(
            results.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first })
        pinnedSourceGroups = Dictionary(
            results.map { ($0.id, sourceGroup(for: $0)) },
            uniquingKeysWith: { first, _ in first })
        // A freeze that failed to lift looks exactly like a freeze that never
        // engaged — from outside, both are "the list stopped re-sorting". Say when
        // it starts and when it ends, for the same reason `refreshLocal` says why it
        // skipped: without it, the two are indistinguishable in a live-log session.
        Log.app.debug("row order: frozen (\(self.pinnedOrder.count, privacy: .public) rows)")
    }

    /// Lift the freeze and re-sort once — but only when nothing is left in flight.
    /// Safe to call from every settle point; it no-ops until the last one.
    private func releaseRowOrder() {
        guard !pinnedOrder.isEmpty else { return }
        // The condition — and which reason gets logged — is `RowOrderFreeze` in
        // Core, where it is executed. A release term missing here produces a
        // permanently frozen list, which from outside is indistinguishable from
        // a freeze that never engaged.
        if let holding = RowOrderFreeze.holdReason(
            installCount: installing.count, isInstallingAll: isInstallingAll,
            relaunchCount: relaunching.count, justUpdatedCount: justUpdated.count) {
            Log.app.debug("row order: still frozen — \(holding, privacy: .public)")
            return
        }
        pinnedOrder = [:]
        pinnedSourceGroups = [:]
        results = sorted(results)
        Log.app.debug("row order: released — re-sorted")
    }
}

/// Once-only winner gate for `firstResult`: the first racer to `claim()` wins and
/// may resume the continuation; everyone after gets `false` and must do nothing.
/// Guarantees the checked continuation is resumed exactly once.
private actor RaceGate {
    private var claimed = false
    func claim() -> Bool {
        if claimed { return false }
        claimed = true
        return true
    }
}

/// How much room a store's volume has, as the Backups page draws it.
struct BackupVolumeSpace: Equatable, Sendable {
    let free: Int64
    let total: Int64
    var used: Int64 { max(total - free, 0) }
}

/// One wait for a background `brew update`, ended by the update or by the
/// waiter's cancel, whichever comes first (`afterBackgroundHomebrewUpdate`).
private final class BackgroundUpdateWait: @unchecked Sendable {
    private let lock = NSLock()
    private var ended = false
    private var waiter: CheckedContinuation<Void, Never>?

    func park(_ continuation: CheckedContinuation<Void, Never>) {
        let now: Bool = lock.withLock {
            if ended { return true }
            waiter = continuation
            return false
        }
        if now { continuation.resume() }
    }

    func end() {
        let resume: CheckedContinuation<Void, Never>? = lock.withLock {
            ended = true
            defer { waiter = nil }
            return waiter
        }
        resume?.resume()
    }
}

/// A package row's upgrade refused because its app changed on disk since the
/// last check (`AppListModel.brewAppCasksChangedOnDisk`).
private struct BrewAppCaskChangedOnDisk: LocalizedError {
    var errorDescription: String? {
        String(localized: "This app changed on disk since the last check. Check again first.")
    }
}
