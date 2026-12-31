import SwiftUI
import AppKit
import DuoUpdaterCore

/// The popover's row action — the trailing edge of every row in the menu bar.
///
/// Model-free by construction: it takes the shared `RowActionState`, the row, and
/// plain closures. That is what lets `RowStateGallery` draw every state without
/// an `AppListModel` (whose `init` registers notification permission, arms timers
/// and starts FS watchers — not things a screenshot tool should do).
///
/// This window keeps the richer affordances on purpose: a major upgrade opens a
/// licence-boundary explanation, a region-locked App Store row explains why. The
/// workbench points at this window for those instead of repeating them.
struct PopoverRowAction: View {
    let state: RowActionState
    let result: UpdateResult
    var actions: RowActions = .init()
    /// The version of the running process, when it differs from disk. Only feeds
    /// the Relaunch button's help text. Formatted like the version line beside
    /// it ("155.0.8059.80 (8059.80)"), not the bare `lsappinfo` build, which
    /// put a build next to a marketing version in the same sentence.
    var runningVersion: String?
    /// Whether the privileged helper is approved — only affects help text.
    var helperEnabled: Bool = true
    /// Whether "Keep a backup so updates can be rolled back" is on. Off, the
    /// major-upgrade confirmation also offers to back up for this update only.
    var keepBackups: Bool = true
    /// How much of the download readout fits. Measured by the ROW, which knows the
    /// name's width, and handed down — this view draws what it is told to.
    ///
    /// A closure, like `showsStageLabel` beside it, because measuring it is not
    /// free: it walks `DownloadReadout.allCases` and each candidate lays out the
    /// name, the channel tag and both version strings with AppKit — up to a dozen
    /// text measurements. Only `.installing(.downloading)` reads it, and a row is
    /// downloading for only a few seconds of its life. Passing the
    /// value made every row in the list pay, on every tick, for the one row that
    /// was downloading. Same lesson as `RowActionFacts.route`.
    var downloadReadout: () -> DownloadReadout = { .barAndPercent }
    /// Whether a stage word fits beside the spinner, same reasoning.
    var showsStageLabel: (InstallStage) -> Bool = { _ in true }
    /// Why a TestFlight row cannot bound its beta — decides which mark it carries
    /// and what that mark explains (`TestFlightUnboundedReason`).
    var testFlightUnboundedReason: TestFlightUnboundedReason = .storeSilent
    private var testFlightReason: TestFlightUnboundedReason {
        testFlightUnboundedReason.forStatus(result.status)
    }
    /// The running install's Cancel as the rows draw it
    /// (`AppListModel.installDisplay`), nil when the row's stage is no install of
    /// ours — a rollback, a re-check. The row budgets its width
    /// (`AppRow.cancelReserve`).
    var installCancel: InstallCancelState? = nil
    /// Its cancel was accepted, and "Cancelling…" is not due yet: the Cancel
    /// stays, greyed (`InstallRowSmoothing`).
    var installCancelPending = false

    /// Owned here rather than by the row: the licence-boundary warning belongs to
    /// this control, and nothing outside it reads the flag.
    @State private var showMajorWarning = false
    @State private var showRegionHint = false
    @State private var showChannelSwitch = false
    @State private var showMacCompatHint = false
    @State private var showNeedsNewerMacOSHint = false
    @State private var showOSWindowHint = false
    @State private var showSubscriptionHint = false
    @State private var showOrphanHint = false
    @State private var showTestFlightTip = false

    var body: some View {
        // Update and its Cancel take turns in this slot: the rest of a
        // double-click that swapped them is not a click on the other.
        slot.swallowsClicksAfterSwap(of: state.isInstallingSlot)
    }

    /// Everything this control decides beyond the state — the Cancel, Retry,
    /// the channel-switch hint, the confirmation's Back Up & Update, the App
    /// Store redirect, what a detection-only row opens — answered in Core for
    /// both windows (`RowActionControls`). This window's own differences are
    /// the `.popover` half of that answer, not `if`s here.
    private var controls: RowActionControls {
        RowActionControls.resolve(
            state,
            facts: .init(
                result: result, installCancel: installCancel,
                retryPausedUntil: actions.retryPausedUntil,
                keepBackups: keepBackups, helperEnabled: helperEnabled),
            surface: .popover)
    }

    @ViewBuilder
    private var slot: some View {
        // `ui = f(state)`. The ladder deciding WHICH of these applies is
        // `RowAction.state`, shared with the workbench — this window used to carry
        // its own copy in a different order, which is how the two drifted apart.
        // This window keeps the richer affordances (a major upgrade's licence
        // warning, an App Store row's region explanation); what it no longer keeps
        // is a private opinion about what the row *is*.
        switch state {
        case .awaitingQuitConfirm(let appName):
            // An incremental App Store update finished downloading but the app is
            // running, so App Store is asking to quit it. We paused rather than
            // quitting the user's app mid-work — tapping this presses Continue (and
            // we reopen the app once the new build lands).
            quitToFinishButton(appName)

        case .relaunching:
            relaunchingIndicator

        case .pendingBatchRestart:
            pendingBatchRestartButton

        case .justUpdated:
            // Just landed and fully in effect — a brief confirmation so the row reads
            // as "done", not as a progress bar that vanished. It clears itself after a
            // couple of seconds, then the up-to-date row filters out.
            updatedIndicator

        case .installing(let stage):
            HStack(spacing: 4) {
                installProgress(stage)
                if let cancel = controls.cancel {
                    InstallCancelButton(
                        state: cancel, pending: installCancelPending, action: actions.cancelInstall)
                }
            }

        case .interruptedInstall(let action):
            interruptedTrailing(action)

        case .ignored:
            // Surfaced only under "Show all" — a muted tag with manage actions in
            // the context menu, so an ignored app never offers an Update button.
            ignoredTag

        case .versionSkipped:
            skippedTag

        case .relaunchToApplyStaged(let target):
            // The app's own updater already downloaded *the latest* and is waiting to
            // swap it in on the next quit ("Relaunch to update"). Offer the relaunch
            // — never our own Update — so we don't re-download the same bytes or
            // collide with the pending swap.
            relaunchToUpdateButton(target)

        case .restartToApply:
            // Restart is derived from disk-vs-running version, not the remote check,
            // which is why the shared ladder answers it before the status: that keeps
            // the button steady across a refresh's transient `.unknown`, instead of
            // briefly flashing the source hint ("—") until the check finishes.
            restartButton

        case .updateAvailable(let route):
            updateTrailing(route)

        case .checkFailed(let message, let rateLimited):
            errorBadge(message: message, rateLimited: rateLimited)

        case .noSourceCovers(let hint):
            Text(sourceHint(for: hint)).font(.caption2).foregroundStyle(.tertiary)

        case .notForThisMacOS(let refusal):
            // Same badge as the App Store's macOS gates: a vendor refusing this
            // macOS is the row's news, not a dash. The panel says which bound.
            Button { showOSWindowHint = true } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help(OSWindowWording.help(refusal))
            .popover(isPresented: $showOSWindowHint, arrowEdge: .bottom) {
                osWindowHintPopover(refusal)
            }

        case .subscriptionHold(let hold):
            // In the checkmark's place: the row is current for this subscription,
            // and the lock opens what it is not offering and why.
            Button { showSubscriptionHint = true } label: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help(SubscriptionHoldWording.title(hold))
            .popover(isPresented: $showSubscriptionHint, arrowEdge: .bottom) {
                subscriptionHintPopover(hold)
            }

        case .orphanedStoreCopy(let updatedCopy, let version):
            // Where Update used to be: this copy's update only ever lands on the
            // other one. The badge opens what happened and a way to the file.
            Button { showOrphanHint = true } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help(OrphanedCopyWording.help(updatedCopy: updatedCopy))
            .popover(isPresented: $showOrphanHint, arrowEdge: .bottom) {
                orphanHintPopover(updatedCopy: updatedCopy, version: version)
            }

        case .managedElsewhere(.appStore):
            appStoreManagedLabel

        case .managedElsewhere(.toolbox):
            toolboxButton

        case .managedElsewhere(.testFlight):
            testFlightUnboundedLabel

        case .managedElsewhere(.homebrewSuite(let cask)):
            HomebrewSuiteLink(cask: cask, compact: true) { actions.openHomebrewSuite(cask) }

        case .upToDate(let channel):
            // The channel comes from the state, not a fresh read of
            // `result.app.isMASApp` / `isTestFlightApp` — that used to be this
            // branch's own opinion (issue #260), formed independently of the
            // workbench's (which had no branch here at all and drew nothing).
            switch channel {
            case .appStore:
                // We checked it against the store and it's current — but keep
                // the "App Store" signal so a managed app never looks like an
                // app we can update ourselves (a bare ✅ reads the same as
                // Sparkle/brew). Same label as `.appStoreManaged`.
                appStoreManagedLabel
            case .testFlight:
                // Current on TestFlight — keep the channel tag rather than a
                // bare check, so it never reads like a self-updatable app.
                testFlightManagedLabel
            case .none:
                Image(systemName: "checkmark").foregroundStyle(.secondary).font(.caption)
            }
        }
    }

    /// How an available update is offered here. The route comes from the model, so
    /// this window and the workbench cannot disagree about whether a row is
    /// one-click — they only differ in how much they explain, which is deliberate.
    @ViewBuilder
    private func updateTrailing(_ route: UpdateRoute) -> some View {
        switch route {
        case .toolbox:
            // Toolbox owns the install. Either Toolbox's own cache detected it, or
            // we borrowed a vendor probe to read the version reliably (Android
            // Studio previews — see `prefersVendorProbeOverToolbox`); either way the
            // action is "open Toolbox", never an in-place swap.
            toolboxButton
        case .testFlight:
            // Detected via TestFlight's cache — it installs, we just route.
            testFlightButton
        case .selfUpdater:
            // Running self-updating app + "defer while running" policy:
            // open its own update path instead of swapping under it.
            openSelfUpdaterButton
        case .majorUpgrade:
            majorUpgradeBadge
        case .autoInstall:
            withChannelSwitchHint { autoUpdateButton }
        case .installer(let stagedFileName):
            withChannelSwitchHint { installerButton(stagedFileName: stagedFileName) }
        case .appStore(_, let gate):
            if let info = result.remote?.appStore {
                appStoreTrailing(info, gate: gate)
            } else {
                // Unreachable: the route is `.appStore` only for a row with a
                // listing (`RouteInputs.hasAppStoreAvailability`).
                openButton(.resolve(pageURL: result.remote?.pageURL))
            }
        case .appleSignIn(let need):
            Button { actions.signInToAppleDeveloper() } label: { Text("Sign In…").rowButtonLabel() }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(appleSignInHelp(need))
        case .detectionOnly:
            if let reason = result.remote?.homebrewIncompatibility {
                CaskCompatibilityLabel(reason: reason).font(.caption2)
            } else if result.manualMajorUpgradePage != nil {
                majorUpgradeBadge
            } else if let affordance = controls.detectionOnly {
                if let offer = SogouNativeUpdate(result) {
                    SogouUpdateButton(offer: offer, name: result.app.name, start: actions.openSelfUpdater) {
                        openButton(affordance)
                    }.controlSize(.small)
                } else {
                    openButton(affordance)
                }
            }
        }
    }

    @ViewBuilder
    private func installProgress(_ stage: InstallStage) -> some View {
        // A cancelled download stops; the bar would only freeze.
        if case .fraction(let f) = controls.progress {
            downloadProgress(f)
        } else {
            stageProgress(stage)
                .help(installProgressHelp(stage, cancel: installCancel, appName: result.app.name))
        }
    }

    /// An interrupted row's way back, in the Update button's slot and shape.
    /// Restore is bordered as the workbench's Rollback list draws it;
    /// Reinstall runs the row's update again, so it is Update's prominent one.
    @ViewBuilder
    private func interruptedTrailing(_ action: RowActionState.InterruptedInstallAction) -> some View {
        switch action {
        case .restore:
            Button { actions.restoreInterrupted() } label: { Text("Restore").rowButtonLabel() }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(interruptedRestoreHelp(result.app.name))
        case .reinstall:
            Button { actions.install() } label: { Text("Reinstall").rowButtonLabel() }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .help(interruptedReinstallHelp(result.app.name))
        case .noWayBack:
            Text(interruptedRowLabel()).font(.caption2).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help(interruptedNoWayBackHelp(result.app.name))
        }
    }

    /// The download readout, as wide as the name can afford. Every variant ends
    /// on the row's trailing edge and carries the percentage where there's room
    /// for it — losing the bar costs nothing you can't read off the number, but
    /// losing the number leaves the row saying only "something is happening".
    @ViewBuilder
    private func downloadProgress(_ f: Double) -> some View {
        switch downloadReadout() {
        case .barAndPercent:
            HStack(spacing: 4) {
                ProgressView(value: f).frame(width: 50).controlSize(.small)
                percentLabel(f)
            }
            // Centre the bar+label as a tight group in the same minimum-width slot
            // the buttons use, so it lines up down the list. It has to be a
            // *minimum*: the bar plus the percentage is wider than 64pt, and a hard
            // width made the number overflow past the row's trailing edge. The
            // percentage's own fixed width keeps the row from reflowing as it
            // counts up.
            .frame(minWidth: 64, alignment: .center)
        case .ringAndPercent:
            HStack(spacing: 4) {
                ProgressRing(value: f)
                percentLabel(f)
            }
        case .ringOnly:
            // Only for a name long enough that even 32pt of digits would wrap it.
            ProgressRing(value: f)
                .help("Downloading \(result.app.name) — \(Int(f * 100))%")
        }
    }

    /// Fixed-width, right-aligned, monospaced digits: "2%" and "100%" both end at
    /// the same edge, so neither the bar nor the row moves as it counts up.
    /// "100%" at caption2 with monospaced digits measures 28.6pt, so the old 29pt
    /// slot left 0.4pt of slack and SwiftUI wrapped it to "100" over "%". 32pt
    /// gives it real room, and lineLimit+fixedSize make a wrap impossible however
    /// the metrics land.
    private func percentLabel(_ f: Double) -> some View {
        Text("\(Int(f * 100))%")
            .font(.caption2).foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: 32, alignment: .trailing)
    }

    /// The non-download stages: a spinner, named where the name column can spare
    /// the width. When it can't, the stage moves into the tooltip.
    @ViewBuilder
    private func stageProgress(_ stage: InstallStage) -> some View {
        if showsStageLabel(stage) {
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text(installProgressLabel(stage, cancel: installCancel))
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 64, alignment: .center)
        } else {
            ProgressView().controlSize(.small)
        }
    }


    /// The row's usual button, with — when the update puts the stable cask over a
    /// nightly or beta copy (`UpdateResult.replacesChannelWithStable`) — an amber
    /// hint before it that opens `ChannelSwitchPanel`. A reminder beside the
    /// button, never instead of it: brew's own `brew upgrade` makes the same
    /// switch, so the update stays one click and in Update All. Same shape as the
    /// App Store region hint.
    @ViewBuilder
    private func withChannelSwitchHint<Button: View>(@ViewBuilder _ button: () -> Button) -> some View {
        if let hint = controls.channelSwitch, hint.placement == .besideControl {
            HStack(spacing: 6) {
                SwiftUI.Button { showChannelSwitch = true } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.borderless)
                .help(ChannelSwitchPanel.help)
                .popover(isPresented: $showChannelSwitch, arrowEdge: .bottom) {
                    ChannelSwitchPanel(
                        result: result, channel: hint.channel, actions: actions,
                        dismiss: { showChannelSwitch = false })
                }
                button()
            }
        } else {
            button()
        }
    }

    private var autoUpdateButton: some View {
        Button(action: actions.nestedRetry?.perform ?? actions.install) {
            (actions.nestedRetry == nil ? Text("Update") : Text("Check and Retry")).rowButtonLabel()
        }
            .disabled(actions.nestedRetry?.enabled == false)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
    }

    /// Muted tag for an app the user has chosen to ignore — right-click to manage.
    /// `ignoredRowLabel()` (in `RowActionViews.swift`) is a catalog key distinct
    /// from the Settings page heading of the same English word — see its doc
    /// comment for why sharing that key here was wrong.
    private var ignoredTag: some View {
        Text(ignoredRowLabel()).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.7)
            .help("Hidden from update checks — right-click to stop ignoring")
    }

    /// Muted tag for an update whose offered version the user skipped.
    private var skippedTag: some View {
        Text(skippedRowLabel()).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.7)
            .help("You skipped this version — right-click to un-skip")
    }

    /// On disk it's current, but the running instance is older — offer a
    /// relaunch so the update actually takes effect.
    private var restartButton: some View {
        Button { actions.restart() } label: { Text("Relaunch").rowButtonLabel() }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(.orange)
            .help(restartHelp)
    }

    /// The bundle is current, but Update All is still busy with other apps and has
    /// not reached its deferred restart phase. Keep an explicit action available so
    /// a slow unrelated installer never makes this completed download look lost.
    private var pendingBatchRestartButton: some View {
        Button { actions.restart() } label: { Text("Relaunch now").rowButtonLabel() }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(.orange)
            .help("Installed \(result.app.shortVersion ?? String(localized: "the new version")) — waiting for Update All to finish before relaunching; click to relaunch now")
    }

    /// The app self-downloaded a newer build (Squirrel/ShipIt staged it); a
    /// relaunch swaps it in. Unlike `restartButton` this routes to
    /// `relaunchStagedUpdate`, which quits the app and lets *its own* ShipIt do the
    /// swap+relaunch (reopening it ourselves makes ShipIt abort). No extra download
    /// — the bytes are already staged on disk.
    ///
    /// `target` is nil when the staged build could not be read (a Sparkle install
    /// running as root) — same button, same action, the tooltip just cannot name it.
    private func relaunchToUpdateButton(_ target: String?) -> some View {
        Button { actions.relaunchStaged() } label: { Text("Relaunch").rowButtonLabel() }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(.orange)
            .help(target.map { target in
                String(localized: "\(result.app.name) already downloaded \(target) — relaunch to apply it (no extra download; a large app may take a minute to swap & reopen)")
            } ?? String(localized: "\(result.app.name) already downloaded an update — relaunch to apply it (no extra download; a large app may take a minute to swap & reopen)"))
    }

    /// An incremental App Store update is downloaded but the app is running, so the
    /// store wants to quit it to install. Tapping presses the store's Continue (via
    /// the AX installer's awaited `confirmQuit`); the app quits, the update lands,
    /// and we reopen it. Labelled "Relaunch" like every other quit-to-apply action.
    private func quitToFinishButton(_ appName: String) -> some View {
        Button { actions.confirmQuit() } label: { Text("Relaunch").rowButtonLabel() }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(.orange)
            .help("\(appName.isEmpty ? result.app.name : appName) must quit to finish updating — click to quit it, install, and reopen")
    }

    /// Shown while a staged relaunch is in flight: the app is quit and its own
    /// ShipIt is swapping the bundle. Matches the install spinner's footprint.
    ///
    /// A spinner rather than a disabled button on purpose: it both signals progress
    /// and, because it REPLACES the button, makes a second click impossible.
    private var relaunchingIndicator: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Relaunching…")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minWidth: 64, alignment: .center)
        .help("Quit \(result.app.name) — waiting for it to swap in the new version and reopen")
    }

    private var updatedIndicator: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Updated")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minWidth: 64, alignment: .center)
        .help("\(result.app.name) updated to \(result.app.shortVersion ?? String(localized: "the latest version"))")
    }

    private var restartHelp: String {
        let disk = result.app.shortVersion ?? String(localized: "the new version")
        if let running = runningVersion {
            return String(localized: "Running \(running) but \(disk) is installed — relaunch to apply it")
        }
        return String(localized: "You’re running an older version — relaunch to finish updating")
    }

    /// pkg cask: download the official installer and open it (system installer
    /// asks for admin). Not an in-place swap, so it's a plain bordered button.
    @ViewBuilder
    private func installerButton(stagedFileName: String?) -> some View {
        if let stagedFileName {
            // Already downloaded and handed to macOS's installer. Re-opening costs
            // nothing (and re-uses the installer window if it's still open), so don't
            // make the user pull hundreds of megabytes down a second time because
            // they dismissed it.
            Button { actions.openStagedPackage() } label: {
                if result.remote?.vendorInstallerApp != nil {
                    Text("Update").rowButtonLabel()
                } else {
                    Text("Install").rowButtonLabel()
                }
            }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(installerHandoffHelp(for: result, stagedFileName: stagedFileName))
        } else {
            Button { actions.install() } label: { Text("Update").rowButtonLabel() }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(installerHandoffHelp(for: result, stagedFileName: nil))
        }
    }

    /// Major version bumps may cross a paid app's license boundary. Like the
    /// region-lock case, we don't offer a one-click button — an amber badge
    /// opens a popover that explains the risk before any install.
    private var majorUpgradeBadge: some View {
        Button { showMajorWarning = true } label: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .buttonStyle(.borderless)
        .help("Major version upgrade — click before updating")
        .popover(isPresented: $showMajorWarning, arrowEdge: .bottom) {
            majorUpgradePopover
        }
    }

    // Not `private`: the licence-boundary warning, the region explanation and the
    // Mac-compat explanation are each already a self-contained view — the seam
    // #265 needed was already here, just locked behind `private`. `RowStateGallery`
    // (a separate target that compiles this file directly, see `App/project.yml`)
    // constructs a `PopoverRowAction` and reads these three off it to render the
    // panel's CONTENT on its own tile, without going through the `@State` flag /
    // `.popover(isPresented:)` machinery that only a live, on-screen anchor can
    // drive. Nothing about the popover's on-screen behavior changes: the flags
    // still start `false`, and both buttons here still call `actions.install()`.
    @ViewBuilder
    var majorUpgradePopover: some View {
        // A major upgrade can also be a channel switch (a nightly at 0.4.5, the
        // standard cask at 1.0.0). The hint that `withChannelSwitchHint` puts
        // beside an ordinary Update button has no place on this route, so its
        // panel goes above the confirmation instead — the reminder must not vanish
        // just because the version also crossed a major (review round 4, #1501).
        VStack(alignment: .leading, spacing: 0) {
            if let hint = controls.channelSwitch, hint.placement == .inConfirmation {
                ChannelSwitchPanel(
                    result: result, channel: hint.channel, actions: actions,
                    dismiss: { showMajorWarning = false })
                Divider()
            }
            if result.isVendorRewrite {
                vendorRewritePopover
            } else {
                licenseBoundaryPopover
            }
        }
    }

    /// The same confirmation for an update that replaces this app with the
    /// vendor's rewrite (`BundleIDMigration.isRewrite`). No license question
    /// here; what changes is the app itself. The install path is the ordinary
    /// one: the download replaces this copy in place, and a rollback point exists
    /// only when backups are on.
    /// The two versions the confirmations name, as the row's update line names
    /// them (`UpdateResult.updateLineText`).
    private var confirmationSides: (installed: String, offered: String) {
        guard let latest = result.remote?.displayVersion else {
            return (result.app.shortVersion ?? "?", "?")
        }
        return result.updateLineText(latest: latest)
    }

    private var vendorRewritePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Rewritten app", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("\(result.app.name) \(confirmationSides.installed) → \(confirmationSides.offered) replaces this app with the vendor’s rewrite. Features and settings may differ from the version you have now.")
                .font(.callout)
            Text("The new version replaces this copy. If “Keep a backup of the previous version” is on in [Settings](duoupdater-settings:backups), you can restore the version you have now.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .environment(\.openURL, openBackupSettingLink)
            majorUpgradeButtons
        }
        .padding(12)
        .frame(width: 290)
    }

    private var licenseBoundaryPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Major version upgrade", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("\(result.app.name) \(confirmationSides.installed) → \(confirmationSides.offered) is a major new version. If this is a commercial app, it may need a new license — with an expired subscription the update can drop into a limited/trial mode.")
                .font(.callout)
            if let page = result.manualMajorUpgradePage {
                Button("Open page") {
                    showMajorWarning = false
                    NSWorkspace.shared.open(page)
                }
                .controlSize(.small)
            } else {
                Text("Continue only if it’s free or your license covers the new version. The new version replaces this copy. If “Keep a backup of the previous version” is on in [Settings](duoupdater-settings:backups), you can restore the version you have now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .environment(\.openURL, openBackupSettingLink)
                majorUpgradeButtons
            }
        }
        .padding(12)
        .frame(width: 290)
    }

    /// "Update anyway", plus — with backups off — a way to keep a rollback point
    /// for this one update without turning the setting on and off again around it.
    private var majorUpgradeButtons: some View {
        HStack(spacing: 8) {
            Button("Update anyway") {
                showMajorWarning = false
                actions.install()
            }
            if controls.offersBackUpOnce {
                Button("Back Up & Update") {
                    showMajorWarning = false
                    actions.installBackingUpOnce()
                }
                .help("Keeps a backup of the version you have now, for this update only, so you can restore it. Backups stay off in Settings.")
            }
        }
        .controlSize(.small)
    }

    /// The captions' "Settings" link lands on the backup toggle itself.
    private var openBackupSettingLink: OpenURLAction {
        OpenURLAction { _ in
            showMajorWarning = false
            actions.openBackupSetting()
            return .handled
        }
    }

    /// Fallback for updates we can detect but not install in place (GitHub
    /// releases, self-updating apps like Chrome). Opens the official download /
    /// releases page in the browser so the user can grab it through the app's own
    /// channel, or hands an app's own deep link to the app; only reveals in Finder
    /// if there's no URL to open — in which case the button title says so too
    /// (see `DetectionOnlyAffordance`, #197).
    private func openButton(_ affordance: DetectionOnlyAffordance) -> some View {
        Button { openDetectionOnly(affordance, app: result.app.path) } label: { Text(openButtonTitle(affordance)).rowButtonLabel() }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help(detectionOnlyHelp(affordance, result: result))
    }

    /// The page cases' title is this host's own call (kept out of
    /// `DetectionOnlyAffordance` on purpose — see its doc comment): the popover
    /// says "Open" here, matching its other single-word action buttons.
    private func openButtonTitle(_ affordance: DetectionOnlyAffordance) -> String {
        switch affordance {
        case .openPage, .openInApp: return String(localized: "Open")
        case .openDeepLink: return "Setapp"
        case .revealInFinder: return DetectionOnlyAffordance.revealInFinderTitle
        }
    }

    /// Shown for a running self-updating app under the "defer while running"
    /// policy: open the app's own update path rather than installing over it.
    private var openSelfUpdaterButton: some View {
        Button { actions.openSelfUpdater() } label: { Text("Open").rowButtonLabel() }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help(result.nativeUpdaterRequirementReason.map(AutomaticUpdateReasonText.manualGuidance)
                  ?? String(localized: "\(result.app.name) is running — open it and let its own updater apply \(result.offeredDisplay ?? String(localized: "the update")). Quit it, or pick “Always replace” in Settings, to install directly."))
    }

    /// JetBrains Toolbox manages this app's updates. Toolbox registers no URL
    /// scheme, so there's no per-tool deep link — we just open the Toolbox window,
    /// where the user updates it through its own channel.
    private var toolboxButton: some View {
        Button { actions.openToolbox() } label: { Text("Toolbox").rowButtonLabel() }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help("Managed by JetBrains Toolbox — open Toolbox to update \(result.app.name)")
    }


    /// TestFlight manages this beta's updates, so the button opens TestFlight on
    /// this app's page (`Frontier.appPageURL`), where the user installs the update
    /// through its own channel.
    private var testFlightButton: some View {
        Button { actions.openTestFlight() } label: { Text("TestFlight").rowButtonLabel() }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help("Managed by TestFlight — open TestFlight to update \(result.app.name)")
    }


    /// App Store apps: when the app is in the signed-in region, a Get button
    /// deep-links to the product page; when it isn't, a globe badge opens a
    /// popover explaining the region lock (the store would just say "App Not
    /// Available").
    ///
    /// Which of the branches applies comes from `gate` — the route's own
    /// answer — not from re-reading `info.isLatestMacIncompatible` /
    /// `isRegionMismatch` here (issue #260). `info` is still read below, but only
    /// for its CONTENT: the deep link, the region names in the two sub-popovers.
    /// Never again to choose between them.
    ///
    /// An exhaustive `switch` on purpose, matching `RowActionViews`' own
    /// `switch gate` — this used to be an `if`/`else if` chain on `gate ==
    /// .value`, which is NOT exhaustiveness-checked: a fifth `AppStoreGate`
    /// case could be added and this function would silently fall through to
    /// the `.none` branch's redirect button, compiling and running with no
    /// error, for a gate nobody wrote a picture for. `RowActionViews.swift`'s
    /// `switch gate` already had the compiler's protection; this one didn't
    /// (found reviewing #552) — same reasoning `RowActions.live(...)`'s own
    /// doc comment gives for why a missing wire-up must be a compile error,
    /// not a quietly-wrong default.
    @ViewBuilder
    private func appStoreTrailing(_ info: AppStoreAvailability, gate: AppStoreGate) -> some View {
        switch gate {
        case .storeOnly:
            Button { openStoreForManualUpdate(info) } label: { Text("App Store").rowButtonLabel() }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(storeHandoffHelp(info))
        case .macIncompatible:
            // A newer build exists but Apple has marked it as no longer running on
            // Macs — installing it here is impossible, so flag it rather than
            // offering a "Get" the store would reject.
            Button { showMacCompatHint = true } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("The latest version no longer supports this Mac — click for details")
            .popover(isPresented: $showMacCompatHint, arrowEdge: .bottom) {
                macCompatHintPopover(info)
            }
        case .needsNewerMacOS(let minimum):
            // A newer build exists, but it states a macOS floor this Mac
            // doesn't meet — mas/the AX route would just fail at the last
            // step, so flag it rather than offering an "Update" that can't
            // succeed. Distinct badge from `.macIncompatible` above: that one
            // means "no Mac runs this any more", this one means "an OS
            // upgrade would fix it" (see `AppStoreGate.resolve`'s doc comment
            // for the precedence between the two).
            Button { showNeedsNewerMacOSHint = true } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Requires macOS \(minimum) or later — click for details")
            .popover(isPresented: $showNeedsNewerMacOSHint, arrowEdge: .bottom) {
                needsNewerMacOSHintPopover(info, minimum: minimum)
            }
        case .region:
            Button { showRegionHint = true } label: {
                Image(systemName: "globe.badge.chevron.backward")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Not available in your App Store region — click for details")
            .popover(isPresented: $showRegionHint, arrowEdge: .bottom) {
                regionHintPopover(info)
            }
        case .none:
            // `.iPhoneApp`: a wrapped iPhone/iPad app on the mas route — mas has no
            // Mac-store entry for it, so a one-click here would always fail. Send the
            // user to its product page, where an available update shows an "Update"
            // button. Conditioned on the route rather than inferred from it: this
            // branch is reached whenever `canAutoInstall` is false, which has causes
            // other than the strategy — a declined elevation most of all, and every
            // wrapped app qualifies for one (they sit in a root-owned
            // `/Applications`). Without the check, the button and its "can’t be
            // updated from here" help text would say that on a route where they can.
            //
            // Otherwise a redirect, not a one-click — the App Store route needs the
            // privileged helper approved (`UpdatePolicy.canAutoInstall`, case "App
            // Store"). But the row IS an installed app with a pending update, which
            // the store itself calls **Update**; "Get" reads as "not installed yet",
            // and no row that reaches here ever is. The help text carries the real
            // reason.
            if let redirect = controls.appStoreRedirect {
                Button { openInAppStore(info) } label: { Text(appStoreRedirectTitle(redirect)).rowButtonLabel() }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help(appStoreRedirectHelp(redirect, appName: result.app.name))
            }
        }
    }

    private func openInAppStore(_ info: AppStoreAvailability) {
        if let url = info.deepLink ?? result.remote?.pageURL {
            NSWorkspace.shared.open(url)
        }
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func regionHintPopover(_ info: AppStoreAvailability) -> some View {
        let here = info.homeRegion.map(Self.regionName) ?? String(localized: "your region")
        let there = Self.regionName(info.availableRegion)
        return VStack(alignment: .leading, spacing: 8) {
            Label("Region-locked", systemImage: "globe.badge.chevron.backward")
                .font(.headline)
            Text("\(result.app.name) isn’t in your App Store region (\(here)). It’s listed in \(there)\(result.offeredDisplay.map { String(localized: " — latest \($0)") } ?? "").")
                .font(.callout)
            // The region lock blocks a *fresh install* (the product page is "App Not
            // Available" under a \(here) account), but it does NOT block updating an
            // app you already have: an installed region-locked app still shows up in
            // App Store's own Updates list, and DuoUpdater can drive that update
            // entirely in the background. The catch is timing — the store surfaces
            // these into its Updates list on its own schedule.
            Text("You already have it installed, so it can still be updated — DuoUpdater drives the App Store’s Updates list in the background (a fresh install would need a \(there) account). It only works once the App Store has listed this update; if it hasn’t yet, try again later.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Update in background") {
                    showRegionHint = false
                    actions.install()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                Button("Open App Store") { openInAppStore(info) }
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func macCompatHintPopover(_ info: AppStoreAvailability) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Not supported on this Mac", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("\(result.app.name) is an iPhone/iPad app running on Apple Silicon. Its latest version\(result.offeredDisplay.map { " (\($0))" } ?? "") no longer supports Mac, so the App Store won't install it on this device.")
                .font(.callout)
            Text("You can keep using the installed version (\(result.app.shortVersion ?? String(localized: "current"))). Updating isn't possible until the developer ships a Mac-compatible build again — it's the vendor's choice, not a refresh problem.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open App Store anyway") { openInAppStore(info) }
                .controlSize(.small)
        }
        .padding(12)
        .frame(width: 290)
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func needsNewerMacOSHintPopover(_ info: AppStoreAvailability, minimum: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Needs a newer macOS", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("\(result.app.name)'s latest version\(result.offeredDisplay.map { " (\($0))" } ?? "") requires macOS \(minimum) or later. This Mac can't install it until it's upgraded.")
                .font(.callout)
            Text("You can keep using the installed version (\(result.app.shortVersion ?? String(localized: "current"))) until then.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open App Store anyway") { openInAppStore(info) }
                .controlSize(.small)
        }
        .padding(12)
        .frame(width: 290)
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func osWindowHintPopover(_ refusal: OSWindowRefusal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(OSWindowWording.title(refusal), systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text(OSWindowWording.explanation(refusal, appName: result.app.name))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text("You can keep using the installed version (\(result.app.shortVersion ?? String(localized: "current"))) until then.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 290)
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func subscriptionHintPopover(_ hold: SubscriptionHold) -> some View {
        SubscriptionHoldPanel(result: result, hold: hold)
    }

    // See the doc comment on `majorUpgradePopover` — same seam, same reasoning.
    func orphanHintPopover(updatedCopy: String, version: String) -> some View {
        OrphanedCopyPanel(
            result: result, updatedCopy: updatedCopy, version: version,
            dismiss: { showOrphanHint = false })
    }

    private static func regionName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    /// The "App Store" tag shown for any store-managed app — whether it's up to
    /// date or the lookup returned nothing. Either way, updates are the store's
    /// job, so the row never offers an action we can't perform.
    private var appStoreManagedLabel: some View {
        Image(nsImage: AppIconCache.appStore)
            .resizable()
            .frame(width: 16, height: 16)
            .help("Managed by the App Store — it handles this app's updates")
    }

    /// The TestFlight tag shown for a TestFlight app that is current. Updates are
    /// TestFlight's job, so the row shows the channel rather than an action we
    /// can't perform here.
    ///
    /// TestFlight's own icon, matching `appStoreManagedLabel` above — the two tags
    /// mean the same thing ("someone else owns this app's updates") and used to be
    /// drawn two different ways, one a glyph and one a word. Falls back to the word
    /// when TestFlight isn't installed and there is no icon to draw.
    @ViewBuilder
    private var testFlightManagedLabel: some View {
        if let icon = AppIconCache.testFlight {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 16, height: 16)
                // The picture carries the whole meaning here, and `.help` is only an
                // accessibility HINT (Apple's own wording for the modifier) — without
                // a label, VoiceOver reaches an unnamed image where the row used to
                // say "TestFlight" out loud.
                .accessibilityLabel("TestFlight")
                .help("Managed by TestFlight — it handles this beta's updates")
        } else {
            Text("TestFlight").font(.caption2).foregroundStyle(.tertiary)
                .help("Managed by TestFlight — it handles this beta's updates")
        }
    }

    /// `.managedElsewhere(.testFlight)`: TestFlight owns this beta, and its store
    /// could not bound it — no build on file for it, an installed build newer than
    /// anything on file, or a build TestFlight announced that the store has not
    /// caught up with (`UpdateChecker`'s TestFlight branch). It used to share the
    /// plain tag above, which read as "up to date" — exactly the claim this state
    /// exists to withhold — so it carries a question mark.
    @ViewBuilder
    private var testFlightUnboundedLabel: some View {
        Group {
            if let icon = AppIconCache.testFlight {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 16, height: 16)
            } else {
                Text("TestFlight").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .dimmedWhenOff(testFlightReason)
        .overlay(alignment: .bottomTrailing) {
            TestFlightUnboundedMark(reason: testFlightReason).offset(x: 4, y: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("TestFlight")
        .help(testFlightReason.rowHelp)
        // A tap, not a Button: see `TestFlightUnboundedMark` on why this mark stays
        // out of a borderless button.
        .contentShape(Rectangle())
        .onTapGesture { showTestFlightTip = true }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showTestFlightTip = true }
        .popover(isPresented: $showTestFlightTip, arrowEdge: .bottom) {
            TestFlightUnboundedTip(
                reason: testFlightReason, grant: actions.grantFullDiskAccess,
                openSetting: actions.openTestFlightSetting)
        }
    }

    /// A source was tried and failed — most often a transient GitHub rate-limit.
    /// Unlike `.unknown`'s dead "—", this state is retryable, so it's a button:
    /// one click re-checks just this app. The tooltip carries the failure reason.
    private func errorBadge(message: String, rateLimited: Bool) -> some View {
        HStack(spacing: 6) {
            // Name the failure inline so a wall of orange retry buttons isn't
            // indistinguishable — a rate-limit (the common no-token case) reads
            // differently from a one-off network error without needing a hover.
            let statusLabel = rateLimited
                ? String(localized: "Rate-limited")
                : String(localized: "Failed")
            Text(statusLabel)
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(rateLimited ? Color.orange : Color.secondary)
                .help(rateLimited ? RowActions.pausedHelp(actions.retryPausedUntil) ?? "" : "")
            // No Retry while GitHub's budget is closed: the gate would refuse
            // it unsent, a click that does nothing.
            if controls.offersRetry {
                Button { actions.retry() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(.orange)
                .help(message.isEmpty
                    ? String(localized: "Update check failed — click to retry")
                    : String(localized: "\(message) — click to retry"))
            }
        }
    }

    /// The floor on a trailing text button's LABEL, so the bezels down the list
    /// share a left edge as well as a right one.
    ///
    /// The slot is trailing-aligned (see `AppRow`), so buttons of different widths
    /// ended on one edge and started on many: in English "Update" is 58.5pt and
    /// "TestFlight" 71.8, in Chinese 更新 is 42.1 against the same untranslated
    /// 71.8 — a ragged column the eye reads as off-centre. "App Store" is the widest
    /// of the brand names that never translate, its label about 52.2pt at the small
    /// control size; 53 rounds that UP so it lands on the floor too, and all of them
    /// and every shorter label draw one 73pt bezel. Rounding down to 52 would leave
    /// App Store half a point wider than the rest. A floor, not a width: a longer
    /// translation still takes what it needs.
    static let buttonLabelMinWidth: CGFloat = 53
}

private extension View {
    /// See `PopoverRowAction.buttonLabelMinWidth`. On the label, not the button:
    /// a frame outside a bordered button widens the slot but not the bezel.
    func rowButtonLabel() -> some View {
        frame(minWidth: PopoverRowAction.buttonLabelMinWidth)
    }
}
