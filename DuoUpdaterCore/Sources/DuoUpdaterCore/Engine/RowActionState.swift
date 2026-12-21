import Foundation

/// What one app row is currently asking of the user — the single answer both the
/// menu-bar popover and the workbench render.
///
/// The workbench is a magnified popover plus release notes, so the two must never
/// describe the same row differently. They used to each carry their own ladder of
/// `if`/`else if`, in different orders and with different coverage, and they had
/// already drifted apart in ways nothing could catch:
///
///  - the popover tested `awaitingQuitConfirm` FIRST and the install stage fifth;
///    the workbench tested the stage first and `awaitingQuitConfirm` third. Both
///    are true at once during an App Store install waiting for the user to quit the
///    app — so the same row showed a Relaunch prompt in one window and a progress
///    bar in the other.
///  - `justUpdated`, `ignored`, `versionSkipped`, `.error`, `.unknown` and the three
///    managed states had no workbench branch at all, so the workbench rendered
///    NOTHING for them. A row whose check had just failed looked exactly like a row
///    with nothing to do — in a window that offers an Update button for rows that
///    do have something to do, which makes "blank" read as "fine".
///
/// The ladder below is the popover's, which was the complete one. Order is
/// significant and is the whole content of this type: several of these conditions
/// are true simultaneously, and which one wins is the decision.
public enum RowActionState: Sendable, Equatable {
    /// An install needs the app quit and is asking the user to confirm. Carries the
    /// app name the prompt names.
    case awaitingQuitConfirm(String)
    /// A relaunch is in flight — the app's own updater or the store is swapping.
    case relaunching
    /// Installed by a batch that is holding relaunches until it finishes.
    case pendingBatchRestart
    /// Landed moments ago; a brief confirmation so the row does not just vanish.
    case justUpdated
    /// An install of ours is running on this row.
    case installing(InstallStage)
    /// An earlier update of this app was cut off and left it missing or broken
    /// (`InstallJournal.interruptedInstalls`). The row offers the way back
    /// instead of its update; nothing restores it by itself.
    case interruptedInstall(InterruptedInstallAction)
    /// The user hid this app from update checks. Never offers an action.
    case ignored
    /// The user skipped this specific version. Never offers an action.
    case versionSkipped
    /// The app's own updater already downloaded the latest and needs a relaunch.
    /// Carries the version it would relaunch into, so a view never has to go back
    /// to the model to write its own label.
    ///
    /// PRECONDITION on whoever fills `stagedRelaunchTarget`: only when the staged
    /// build IS the latest. A staged build that trails a newer release must fall
    /// through to Update (a direct jump), because relaunching into it would not get
    /// the user current — offering Relaunch there sends them to a stale version and
    /// calls it done. `AppListModel.actionableStaged` applies this; raw
    /// `pendingSelfUpdate` does not.
    ///
    /// `to` is nil when an installer is parked on the app's quit but its staged
    /// build could not be read — a Sparkle install running as root stages under
    /// `/var/root` (`SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging`).
    /// Relaunch is still the right offer, and `relaunchStagedUpdate` does not need
    /// the version: it waits for the disk to move past what was installed. The
    /// precondition above cannot be checked there, which is the cost of not
    /// knowing; the alternative, our Update, collides with that installer.
    case relaunchToApplyStaged(to: String?)
    /// The bundle on disk is newer than the running process.
    case restartToApply
    /// A newer version is available and actionable. The route says how.
    case updateAvailable(UpdateRoute)
    /// A source was tried and failed. Carries its message AND whether it was the
    /// rate limit, because both surfaces label those differently and neither may
    /// re-derive it from `UpdateStatus` — doing that is how the popover drifted
    /// back into having a second opinion. Retryable, and NOT the same as having
    /// nothing to do, which is how a blank row reads.
    ///
    /// Deliberately carries no notion of how many rounds in a row this row has
    /// failed. `AppListModel` tracks that streak (`consecutiveCheckFailures`) and
    /// uses it to drop a chronically-failing row from the *aggregate* surfaces —
    /// the failed-check banner, the header count, the bulk-retry target list —
    /// once a failure looks permanent (a retired vendor feed fails identically
    /// forever). That is a call about whether the WHOLE-LIST claim "your checks
    /// are healthy" still holds; it says nothing about whether THIS row's own
    /// fact ("this check failed") is still true, which it always is until a
    /// check actually succeeds. So this state stays exactly as retryable at
    /// round 30 as at round 1 — see `AppListModel.failedCheckResults` and
    /// `CheckFailureRules` for the full reasoning (issue #264).
    case checkFailed(message: String, rateLimited: Bool)
    /// No source covers this app. Nothing was tried; nothing to retry. Carries
    /// what to name instead of an action — a view used to re-derive this from
    /// `result.app.isMASApp` / `sparkleFeedURL` (issue #260), which is how the
    /// two windows could in principle have drifted even though today they share
    /// one `sourceHint(for:)` function; the priority between the two lived in a
    /// view either way.
    case noSourceCovers(hint: SourceHint)
    /// A source read the newest release and the vendor says it is not for this
    /// macOS — below its floor or above its ceiling. Not `.noSourceCovers` (a
    /// source did cover the app) and not `.checkFailed` (nothing to retry). Carries
    /// the refusal so both surfaces word it from the same facts (#634).
    case notForThisMacOS(OSWindowRefusal)
    /// An App Store copy another copy of the same product has replaced — typically
    /// a bundle the vendor renamed (AndroMeld: `AndDrive.app` stayed at 1.9.0 while
    /// the store updated `AndroMeld.app`). Its Update could only ever land on the
    /// other copy, so it offers none. Carries the copy that does get the updates
    /// and its version (`AppStoreLeftoverCopy`).
    case orphanedStoreCopy(updatedCopy: String, version: String)
    /// Checked and current within the user's subscription, with a newer release
    /// the subscription does not cover (`UpdateResult.heldBySubscription`, Surge
    /// only). Drawn where `.upToDate`'s checkmark goes: it is that verdict, with
    /// the one thing it is not offering.
    case subscriptionHold(SubscriptionHold)
    /// Something else owns this app's updates.
    case managedElsewhere(Manager)
    /// Checked, current, nothing pending. Carries which channel to keep naming —
    /// a store-managed or TestFlight app must never look like something we could
    /// update ourselves just because it happens to be current, so the marker
    /// persists instead of collapsing to a bare checkmark. Used to be the
    /// popover's own `result.app.isMASApp` / `isTestFlightApp` check (issue #260);
    /// the workbench had no branch for it at all and drew `EmptyView` for all three.
    case upToDate(channel: UpToDateChannel)

    public enum Manager: Sendable, Equatable {
        case appStore, toolbox, testFlight
        case homebrewSuite(String)
    }

    /// What an `.interruptedInstall` row offers.
    public enum InterruptedInstallAction: Sendable, Equatable {
        /// Put back the copy from before that update — the install rollback
        /// point, or the user's backup (`InstallJournal.wayBack`).
        case restore
        /// Nothing was kept to restore from: run the same update again, which
        /// installs the new version.
        case reinstall
        /// Nothing was kept, and no one-click update is on offer to run again.
        case noWayBack
    }

    /// Which channel a current row keeps naming instead of drawing a bare
    /// checkmark. `.none` is the ordinary case: nothing else claims this app, so
    /// a plain checkmark is accurate.
    public enum UpToDateChannel: Sendable, Equatable {
        case none, appStore, testFlight
    }

    /// Whether this state offers to install an update. The two surfaces MUST agree
    /// on this exactly — one window offering an Update button while the other does
    /// not, for the same row at the same moment, is the failure this type exists to
    /// make impossible.
    public var offersUpdate: Bool {
        if case .updateAvailable(let route) = self { return route.isInstallable }
        return false
    }

    /// Whether the row is reporting something the user should notice rather than
    /// simply having nothing to do. A surface may render these differently, but
    /// none of them may render as blank.
    public var needsExplanation: Bool {
        switch self {
        case .checkFailed, .noSourceCovers, .notForThisMacOS, .subscriptionHold, .orphanedStoreCopy, .ignored,
             .versionSkipped, .interruptedInstall:
            return true
        case .updateAvailable(let route):
            return !route.isInstallable
        case .awaitingQuitConfirm, .relaunching, .pendingBatchRestart, .justUpdated,
             .installing, .relaunchToApplyStaged, .restartToApply, .managedElsewhere,
             .upToDate:
            return false
        }
    }
}

/// What a `.noSourceCovers` row names instead of an action. Used to be a view
/// function (`sourceHint(for: UpdateResult)`) reading `result.app.isMASApp` /
/// `sparkleFeedURL` directly — sharing the function kept the two windows from
/// disagreeing, but the opinion was still formed in the view layer (issue #260).
public enum SourceHint: Sendable, Equatable {
    /// Nothing we know of covers this app.
    case none
    /// Installed from the Mac App Store — we just have no read on its update
    /// status from here.
    case appStore
    /// Ships a Sparkle feed we don't have a recipe for yet.
    case sparkle
}

/// How an available update is applied — the branch taken once a row is known to
/// have an actionable update.
public enum UpdateRoute: Sendable, Equatable {
    /// JetBrains Toolbox owns the install; the action is "open Toolbox".
    case toolbox
    /// TestFlight installs it; the action is "open TestFlight".
    case testFlight
    /// A running self-updating app under the "defer while running" policy.
    case selfUpdater
    /// Crosses a major-version boundary: gated behind an explicit confirmation
    /// because it may need a new licence.
    case majorUpgrade
    /// We download and swap it ourselves.
    case autoInstall
    /// A vendor package handed to macOS's installer. Carries the file name when the
    /// package is already downloaded and only needs re-opening — `nil` means it has
    /// still to be fetched. Carried here rather than looked up by the view, so the
    /// rendering is a pure function of the state (which is what lets the gallery
    /// render every case without a model).
    case installer(stagedFileName: String?)
    /// Redirect to the App Store. `managedHere` is the wrapped iPhone/iPad case,
    /// where the store — not us — owns the download, and the button says so.
    /// `gate` says whether the listing is region-locked or Mac-incompatible, so a
    /// view never has to re-derive that from `AppStoreAvailability` itself — it
    /// used to (issue #260), which is how the workbench ended up collapsing both
    /// gates into one Label: the branch it switched on was `result.remote?.appStore`,
    /// not something the route carried.
    case appStore(managedHere: Bool, gate: AppStoreGate)
    /// Detected but not installable from here — no artifact, no route.
    case detectionOnly
    /// One-click, but only through an Apple Developer sign-in the app does not
    /// hold right now (the Xcode route). The action is "Sign In…", never an
    /// install: signing in brings the Update button back without starting one.
    case appleSignIn(AppleSignInNeed)

    /// Routes where pressing the control starts an install we perform.
    public var isInstallable: Bool {
        switch self {
        case .autoInstall, .installer:
            return true
        case .toolbox, .testFlight, .selfUpdater, .majorUpgrade, .appStore, .detectionOnly,
             .appleSignIn:
            return false
        }
    }
}

/// Why an `.appleSignIn` row cannot update yet.
public enum AppleSignInNeed: Sendable, Equatable {
    /// Never signed in, or signed out in Settings.
    case notSignedIn
    /// Was signed in; Apple has since ended the session.
    case expired
}

/// Whether an App Store listing an `.appStore` route points at can actually be
/// installed from here. `.none` outranks nothing — a view checks it before
/// deciding between a one-click button and an explanatory badge.
public enum AppStoreGate: Sendable, Equatable {
    // mas-cli/mas#1375: storedownloadd rejects mas on 27.4 beta. Leave
    // installation to the App Store on 27.4 until compatibility is verified.
    public static func requiresStoreHandoff(on version: String = HostOS.numericVersion()) -> Bool {
        version == "27.4" || version.hasPrefix("27.4.")
    }

    case storeOnly
    /// Nothing blocks it — a one-click install or redirect, per `managedHere`.
    case none
    /// Not listed in the signed-in account's storefront (`AppStoreAvailability.isRegionMismatch`).
    case region
    /// The latest build no longer runs on this Mac (`AppStoreAvailability.isLatestMacIncompatible`).
    case macIncompatible
    /// The latest build states a macOS floor this Mac does not meet
    /// (`AppStoreAvailability.latestMinimumMacOS`). Distinct from
    /// `.macIncompatible`: that gate is Apple's own "no longer runs on any
    /// Mac" verdict; this one is "runs on a Mac, just not one this old" — a
    /// question neither App Store install route (`mas`, nor the AX route
    /// driving the store's own product page) ever asked before (issue #546).
    /// Carries the numeric floor ("15.6") for the explanation panel to quote.
    case needsNewerMacOS(minimum: String)
}

extension AppStoreGate {
    /// Same precedence the popover's explanation used when both were somehow
    /// true for one listing, extended by one rung for `.needsNewerMacOS`:
    ///
    /// `.macIncompatible` outranks `.needsNewerMacOS` because it is the MORE
    /// general verdict — Apple stating the build no longer runs on a Mac AT
    /// ALL subsumes "doesn't run on THIS (old) Mac"; naming the more specific,
    /// less true reason first would be misleading. `.needsNewerMacOS` outranks
    /// `.region` because it is actionable in a way a region lock on an
    /// already-installed app usually isn't (there's a real ceiling — an OS
    /// upgrade — vs. waiting on a storefront to list it).
    ///
    /// `nil` (no App Store listing at all) resolves to `.none` — the caller
    /// only reaches this when there IS a listing
    /// (`RouteInputs.hasAppStoreAvailability`), so that branch is defensive
    /// rather than reachable.
    ///
    /// `osVersion` is a parameter rather than read from `ProcessInfo` inside
    /// this function — this repo's rule that a test must never ask the host
    /// what OS it's running (see CLAUDE.md) — so a test can pin an arbitrary
    /// "this Mac" without depending on where it happens to run.
    ///
    /// The comparison itself is `SignatureVerifier.canRun(minimumSystemVersion:on:)`
    /// — the SAME comparison gate 6 makes against a downloaded bundle's
    /// `LSMinimumSystemVersion` — never a second implementation. See
    /// `HostOS`'s doc comment: a detection-time gate and an install-time gate
    /// disagreeing by so much as a patch component produces the worst outcome
    /// available, an update offered forever that fails at the last step every
    /// time. It is handed the bare numeric string ("15.6"), not the whole
    /// sentence — `canRun` fails OPEN on a value whose first token isn't
    /// numeric, and "Requires macOS 15.6 or later." starts with "Requires".
    public static func resolve(
        _ info: AppStoreAvailability?, osVersion: String = HostOS.numericVersion()
    ) -> AppStoreGate {
        guard let info else { return .none }
        if info.isLatestMacIncompatible { return .macIncompatible }
        if let minimum = info.latestMinimumMacOS,
           !SignatureVerifier.canRun(minimumSystemVersion: minimum, on: osVersion) {
            return .needsNewerMacOS(minimum: minimum)
        }
        if requiresStoreHandoff(on: osVersion) { return .storeOnly }
        if info.isRegionMismatch { return .region }
        return .none
    }
}

/// Everything `UpdateRoute.resolve(_:)` reads about one row, gathered by the
/// caller so the decision itself stays pure and testable.
///
/// Moved out of `AppListModel.rowRoute(for:)` (issue #261): the App test target
/// compiles only the files it names, so this was the one rung of the two
/// row-state ladders that had genuinely been re-derived rather than moved when
/// `RowActionState` made that trip, and it was executed by nothing — only
/// hand-compared against the view it replaced. This struct is built on the
/// caller's side, only for a row with an update on offer (`RowActionFacts.assemble`
/// evaluates its route for those alone), and the caller memoises the answer per
/// row (`AppListModel.memoisedRoute`).
public struct RouteInputs {
    /// `remote?.sourceName == "Toolbox" || app.isToolboxManaged` — JetBrains
    /// Toolbox owns the install outright.
    public var isToolboxManaged: Bool
    /// `remote?.sourceName == "TestFlight"`.
    public var isTestFlight: Bool
    /// `UpdatePolicy.defersToSelfUpdater(...)` — a running self-updating app under
    /// the "defer while running" policy.
    public var defersToSelfUpdater: Bool
    /// `UpdatePolicy.installConfirmation(for:) != nil`.
    public var isMajorUpgrade: Bool
    /// `UpdatePolicy.canAutoInstall(...)`.
    public var canAutoInstall: Bool
    /// `UpdatePolicy.requiresInstaller(...)`.
    public var requiresInstaller: Bool
    /// The staged package's file name, when one is already on disk for this row.
    /// Only meaningful — and only worth the caller stat'ing disk for — when
    /// `requiresInstaller` is true.
    public var stagedFileName: String?
    /// `remote?.appStore != nil`.
    public var hasAppStoreAvailability: Bool
    /// `app.isiOSAppOnMac && <App Store strategy is "full download">`.
    public var appStoreManagedHere: Bool
    /// `AppStoreGate.resolve(remote?.appStore)` — only meaningful when
    /// `hasAppStoreAvailability` is true, same as `appStoreManagedHere`.
    public var appStoreGate: AppStoreGate
    /// Set only for a row whose one-click install needs the Apple Developer
    /// session (Xcode) while that session is missing or expired.
    public var appleSignInNeed: AppleSignInNeed?

    public init(
        isToolboxManaged: Bool,
        isTestFlight: Bool,
        defersToSelfUpdater: Bool,
        isMajorUpgrade: Bool,
        canAutoInstall: Bool,
        requiresInstaller: Bool,
        stagedFileName: String?,
        hasAppStoreAvailability: Bool,
        appStoreManagedHere: Bool,
        appStoreGate: AppStoreGate,
        appleSignInNeed: AppleSignInNeed? = nil
    ) {
        self.isToolboxManaged = isToolboxManaged
        self.isTestFlight = isTestFlight
        self.defersToSelfUpdater = defersToSelfUpdater
        self.isMajorUpgrade = isMajorUpgrade
        self.canAutoInstall = canAutoInstall
        self.requiresInstaller = requiresInstaller
        self.stagedFileName = stagedFileName
        self.hasAppStoreAvailability = hasAppStoreAvailability
        self.appStoreManagedHere = appStoreManagedHere
        self.appStoreGate = appStoreGate
        self.appleSignInNeed = appleSignInNeed
    }
}

extension UpdateRoute {
    /// How an available update would be applied — the ladder that used to live in
    /// `AppListModel.rowRoute(for:)`, moved verbatim. Order is significant and is
    /// the whole content of this function, the same way it is for
    /// `RowAction.state(for:)` above.
    ///
    /// Toolbox and TestFlight own their installs outright — the action is "open
    /// them", never an in-place swap — so they are checked first. The
    /// `.majorUpgrade` gate stays attached to the rung it guards, not hoisted
    /// out, and reads exactly `isMajorUpgrade && (canAutoInstall ||
    /// requiresInstaller)`: a major upgrade with neither an auto-install nor an
    /// installer path falls through instead, same as before.
    ///
    /// `.toolbox` / `.testFlight` / `.selfUpdater` deliberately outrank
    /// `.majorUpgrade` — a major upgrade on one of those routes still shows the
    /// redirect, not the licence-boundary warning. That is harmless: the redirect
    /// installs nothing here, so there is nothing for the warning to gate.
    /// Believed unreachable today (JetBrains ships calendar versions, and
    /// `UpdateResult.isMajorUpgrade` excludes those), but nothing stated the
    /// invariant before this, so it is pinned here regardless.
    public static func resolve(_ inputs: RouteInputs) -> UpdateRoute {
        if inputs.isToolboxManaged { return .toolbox }
        if inputs.isTestFlight { return .testFlight }
        if inputs.defersToSelfUpdater { return .selfUpdater }
        // Ahead of `.majorUpgrade`: confirming a licence boundary only to be told
        // to sign in would ask the user twice for one install.
        if let need = inputs.appleSignInNeed, inputs.canAutoInstall { return .appleSignIn(need) }
        if inputs.isMajorUpgrade && (inputs.canAutoInstall || inputs.requiresInstaller) {
            return .majorUpgrade
        }
        if inputs.canAutoInstall { return .autoInstall }
        if inputs.requiresInstaller {
            return .installer(stagedFileName: inputs.stagedFileName)
        }
        if inputs.hasAppStoreAvailability {
            return .appStore(managedHere: inputs.appStoreManagedHere, gate: inputs.appStoreGate)
        }
        return .detectionOnly
    }
}

/// Everything the ladder reads about one row, gathered by the caller so the
/// decision itself stays pure and testable.
/// The per-row state a UI layer keeps outside `UpdateResult`, keyed by row id.
///
/// Exists so that filling `RowActionFacts` — deciding which table answers which
/// fact, and under which key — is testable. That wiring used to sit in
/// `AppListModel`, where nothing executes it, and it is the kind of code that
/// fails by looking right: a fact fed from the neighbouring table, or looked up
/// under `bundleID` where the tables are keyed by install path, compiles and
/// renders a plausible row.
public struct RowStateTables: Sendable {
    public var installing: [String: InstallStage]
    public var needsRestart: Set<String>
    public var pendingBatchRestart: [String: String]
    public var pendingSelfUpdate: [String: StagedSelfUpdate]
    /// Rows whose app has an installer parked on its quit with no readable staged
    /// build — `SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging`.
    public var armedSelfInstallers: Set<String>
    public var relaunching: Set<String>
    public var awaitingQuitConfirm: [String: String]
    public var justUpdated: Set<String>
    /// Rows an earlier update cut off (`InstallJournal.interruptedInstalls`),
    /// each with whether there is a copy to restore from.
    public var interrupted: [String: Bool]

    public init(
        installing: [String: InstallStage] = [:],
        needsRestart: Set<String> = [],
        pendingBatchRestart: [String: String] = [:],
        pendingSelfUpdate: [String: StagedSelfUpdate] = [:],
        armedSelfInstallers: Set<String> = [],
        relaunching: Set<String> = [],
        awaitingQuitConfirm: [String: String] = [:],
        justUpdated: Set<String> = [],
        interrupted: [String: Bool] = [:]
    ) {
        self.installing = installing
        self.needsRestart = needsRestart
        self.pendingBatchRestart = pendingBatchRestart
        self.pendingSelfUpdate = pendingSelfUpdate
        self.armedSelfInstallers = armedSelfInstallers
        self.relaunching = relaunching
        self.awaitingQuitConfirm = awaitingQuitConfirm
        self.justUpdated = justUpdated
        self.interrupted = interrupted
    }

    /// The same tables with **no defaults** — what a UI layer must use.
    ///
    /// Every parameter above has a default because the tests populate one table
    /// at a time on purpose, which is exactly the shape CLAUDE.md records for
    /// `RowActions`: eleven closures with empty defaults meant a forgotten one
    /// compiled and shipped a dead button. Here there is one production caller,
    /// so adding another table and forgetting to wire it would compile, render
    /// a plausible row, and be caught by nothing — not the gallery (which never
    /// goes through `assemble`), not `RowActionStateTests` (which builds facts
    /// directly), not the assembly suite (which populates partially by design).
    ///
    /// Calling this from the UI makes that omission a compile error at the one
    /// place it matters, the way `RowActions.live` does.
    public static func live(
        installing: [String: InstallStage],
        needsRestart: Set<String>,
        pendingBatchRestart: [String: String],
        pendingSelfUpdate: [String: StagedSelfUpdate],
        armedSelfInstallers: Set<String>,
        relaunching: Set<String>,
        awaitingQuitConfirm: [String: String],
        justUpdated: Set<String>,
        interrupted: [String: Bool]
    ) -> RowStateTables {
        RowStateTables(
            installing: installing, needsRestart: needsRestart,
            pendingBatchRestart: pendingBatchRestart,
            pendingSelfUpdate: pendingSelfUpdate,
            armedSelfInstallers: armedSelfInstallers, relaunching: relaunching,
            awaitingQuitConfirm: awaitingQuitConfirm, justUpdated: justUpdated,
            interrupted: interrupted)
    }
}

public struct RowActionFacts: Sendable, Equatable {
    public var status: UpdateStatus
    public var awaitingQuitConfirm: String?
    public var isRelaunching: Bool
    public var hasPendingBatchRestart: Bool
    public var justUpdated: Bool
    public var installStage: InstallStage?
    /// Non-nil when an earlier update cut this app off: whether there is a
    /// copy to restore from.
    public var interruptedHasWayBack: Bool?
    public var isIgnored: Bool
    public var isVersionSkipped: Bool
    public var stagedRelaunchTarget: String?
    /// An installer is parked on this app's quit but its staged build is
    /// unreadable, so there is no `stagedRelaunchTarget` to give. Read only when
    /// that is nil — a readable staged build names its version and wins — and only
    /// while an update is on offer (see the rung in `RowAction.state`).
    public var hasArmedSelfInstaller: Bool
    public var needsRestart: Bool
    /// `app.isMASApp` — read by the `.unknown` and `.upToDate` rungs to name the
    /// App Store as the source hint / kept channel, the same priority a view
    /// used to apply itself (issue #260).
    public var isMASApp: Bool
    /// `app.isTestFlightApp` — read by the `.upToDate` rung only; `.unknown`'s
    /// hint has no TestFlight case (see `SourceHint`).
    public var isTestFlightApp: Bool
    /// `app.sparkleFeedURL != nil` — read by the `.unknown` rung, second after
    /// `isMASApp`.
    public var hasSparkleFeed: Bool
    /// The copy that gets this row's store updates instead, when this row is an
    /// orphan (`AppStoreLeftoverCopy.orphans`): its file name and version. Read
    /// only by the `.updateAvailable` rung.
    public var orphanedStoreSibling: OrphanedStoreSibling?
    /// `UpdateResult.heldBySubscription`. Read only by the `.upToDate` rung.
    public var subscriptionHold: SubscriptionHold?
    /// How the update on offer would be applied; nil for a row with none. Only
    /// the rungs that need an update on offer read it — the interrupted row's
    /// Reinstall and `.updateAvailable` — and a nil there resolves to
    /// `.detectionOnly`, which installs nothing.
    ///
    /// A value, so the facts compare. It used to be an escaping `@autoclosure`
    /// that captured the model: resolving a route rebuilds an install
    /// environment several times and can stat the disk, and as a plain argument
    /// it ran for EVERY row on every repaint, including rows that leave the
    /// ladder at the quit prompt or the install stage. Both halves of that are
    /// still kept, elsewhere: `assemble` resolves it only for a row with an
    /// update on offer, and the caller memoises it per row
    /// (`AppListModel.memoisedRoute`, `RowRouteMemo`), so a repaint reads it.
    public var route: UpdateRoute?

    public init(
        status: UpdateStatus,
        awaitingQuitConfirm: String? = nil,
        isRelaunching: Bool = false,
        hasPendingBatchRestart: Bool = false,
        justUpdated: Bool = false,
        installStage: InstallStage? = nil,
        interruptedHasWayBack: Bool? = nil,
        isIgnored: Bool = false,
        isVersionSkipped: Bool = false,
        stagedRelaunchTarget: String? = nil,
        hasArmedSelfInstaller: Bool = false,
        needsRestart: Bool = false,
        isMASApp: Bool = false,
        isTestFlightApp: Bool = false,
        hasSparkleFeed: Bool = false,
        orphanedStoreSibling: OrphanedStoreSibling? = nil,
        subscriptionHold: SubscriptionHold? = nil,
        route: UpdateRoute? = nil
    ) {
        self.status = status
        self.awaitingQuitConfirm = awaitingQuitConfirm
        self.isRelaunching = isRelaunching
        self.hasPendingBatchRestart = hasPendingBatchRestart
        self.justUpdated = justUpdated
        self.installStage = installStage
        self.interruptedHasWayBack = interruptedHasWayBack
        self.isIgnored = isIgnored
        self.isVersionSkipped = isVersionSkipped
        self.stagedRelaunchTarget = stagedRelaunchTarget
        self.hasArmedSelfInstaller = hasArmedSelfInstaller
        self.needsRestart = needsRestart
        self.isMASApp = isMASApp
        self.isTestFlightApp = isTestFlightApp
        self.hasSparkleFeed = hasSparkleFeed
        self.orphanedStoreSibling = orphanedStoreSibling
        self.subscriptionHold = subscriptionHold
        self.route = route
    }

    public var hasUpdate: Bool {
        if case .updateAvailable = status { return true }
        return false
    }
}

public enum RowAction {
    /// The one ladder. Order is the decision — see the type's documentation.
    public static func state(for facts: RowActionFacts) -> RowActionState {
        if let appName = facts.awaitingQuitConfirm { return .awaitingQuitConfirm(appName) }
        if facts.isRelaunching { return .relaunching }
        if facts.hasPendingBatchRestart { return .pendingBatchRestart }
        if facts.justUpdated { return .justUpdated }
        if let stage = facts.installStage { return .installing(stage) }
        // Above the user's verdicts and every offer: the copy on disk is the
        // damaged one, and an ignored or skipped app is no less broken. A
        // reinstall is offered only where the update runs in one click.
        if let hasWayBack = facts.interruptedHasWayBack {
            if hasWayBack { return .interruptedInstall(.restore) }
            if facts.hasUpdate, facts.route == .autoInstall { return .interruptedInstall(.reinstall) }
            return .interruptedInstall(.noWayBack)
        }
        if facts.isIgnored { return .ignored }
        if facts.hasUpdate && facts.isVersionSkipped { return .versionSkipped }
        if let target = facts.stagedRelaunchTarget { return .relaunchToApplyStaged(to: target) }
        // Only with an update on offer. With nothing to version it, this rung has
        // no other way to know the parked installer carries anything we would
        // show — and `needsAction` (the popover's filter and the badge) counts a
        // row through its update, so a Relaunch on an up-to-date row would appear
        // in the workbench and nowhere else. It also retires the rung the moment a
        // landed swap turns the row current, before the next staging sweep has
        // noticed the installer is gone.
        if facts.hasArmedSelfInstaller && facts.hasUpdate { return .relaunchToApplyStaged(to: nil) }
        // Restart is derived from disk-vs-running version, not the remote check, so
        // it is answered here rather than inside the status switch: that keeps the
        // button steady across a refresh's transient `.unknown`, instead of briefly
        // flashing a source hint until the check lands.
        if facts.needsRestart && !facts.hasUpdate { return .restartToApply }

        switch facts.status {
        case .updateAvailable:
            // Before the route: an orphan has no route worth resolving, and the
            // store route it would resolve to is the one that cannot reach it.
            if let sibling = facts.orphanedStoreSibling {
                return .orphanedStoreCopy(updatedCopy: sibling.copy, version: sibling.version)
            }
            return .updateAvailable(facts.route ?? .detectionOnly)
        case .error(let message):
            return .checkFailed(message: message, rateLimited: facts.status.isRateLimitError)
        case .unknown:
            // Same priority a view used to apply itself in `sourceHint(for:)`:
            // App Store first, Sparkle second, else nothing to name.
            if facts.isMASApp { return .noSourceCovers(hint: .appStore) }
            if facts.hasSparkleFeed { return .noSourceCovers(hint: .sparkle) }
            return .noSourceCovers(hint: .none)
        case .outsideOSWindow(let refusal): return .notForThisMacOS(refusal)
        case .appStoreManaged: return .managedElsewhere(.appStore)
        case .toolboxManaged: return .managedElsewhere(.toolbox)
        case .homebrewSuiteManaged(let cask): return .managedElsewhere(.homebrewSuite(cask))
        case .testFlightManaged: return .managedElsewhere(.testFlight)
        case .testFlightIncompatible: return .managedElsewhere(.testFlight)
        case .upToDate:
            if let hold = facts.subscriptionHold { return .subscriptionHold(hold) }
            // Same priority the popover's `.upToDate` branch used to apply
            // itself: a store-managed app keeps the App Store marker even when
            // it also happens to run through TestFlight-style distribution.
            if facts.isMASApp { return .upToDate(channel: .appStore) }
            if facts.isTestFlightApp { return .upToDate(channel: .testFlight) }
            return .upToDate(channel: .none)
        }
    }
}

extension RowActionFacts {
    /// Fill the facts for one row from the tables a UI layer holds.
    ///
    /// Every table is looked up under `result.id`, which is the install PATH —
    /// two copies of one app share a bundle id and must not share a row's
    /// install stage or relaunch flag.
    ///
    /// `route` is evaluated only for a row with an update on offer — the only
    /// rows whose ladder reads it — and at most once. Resolving one is the
    /// expensive part of assembling facts (it rebuilds an `InstallEnvironment`,
    /// and stats the disk for pkg rows), and every other row, up-to-date ones
    /// most of all, is asked for on every repaint.
    /// `assemblingFactsResolvesTheRouteOnlyForAnUpdate` counts the calls.
    public static func assemble(
        for result: UpdateResult,
        tables: RowStateTables,
        isIgnored: Bool,
        isVersionSkipped: Bool,
        orphanedStoreSibling: InstalledApp? = nil,
        route: @autoclosure () -> UpdateRoute
    ) -> RowActionFacts {
        let hasUpdate: Bool
        if case .updateAvailable = result.status { hasUpdate = true } else { hasUpdate = false }
        let staged = UpdatePolicy.actionableStaged(
            result, staged: tables.pendingSelfUpdate[result.id])
        return RowActionFacts(
            status: result.status,
            awaitingQuitConfirm: tables.awaitingQuitConfirm[result.id],
            isRelaunching: tables.relaunching.contains(result.id),
            hasPendingBatchRestart: tables.pendingBatchRestart[result.id] != nil,
            justUpdated: tables.justUpdated.contains(result.id),
            installStage: tables.installing[result.id],
            interruptedHasWayBack: tables.interrupted[result.id],
            isIgnored: isIgnored,
            isVersionSkipped: isVersionSkipped,
            stagedRelaunchTarget: staged.map { result.stagedRelaunchLine($0).to },
            hasArmedSelfInstaller: tables.armedSelfInstallers.contains(result.id),
            needsRestart: tables.needsRestart.contains(result.id),
            isMASApp: result.app.isMASApp,
            isTestFlightApp: result.app.isTestFlightApp,
            hasSparkleFeed: result.app.sparkleFeedURL != nil,
            orphanedStoreSibling: orphanedStoreSibling.map {
                OrphanedStoreSibling(copy: $0.path.lastPathComponent, version: $0.shortVersion ?? "?")
            },
            subscriptionHold: result.heldBySubscription,
            route: hasUpdate ? route() : nil)
    }
}

/// The copy an orphaned App Store row's updates land on instead
/// (`RowActionFacts.orphanedStoreSibling`): its file name and version.
public struct OrphanedStoreSibling: Sendable, Equatable {
    public var copy: String
    public var version: String

    public init(copy: String, version: String) {
        self.copy = copy
        self.version = version
    }
}
