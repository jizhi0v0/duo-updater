import SwiftUI
import DuoUpdaterCore

/// The word shown beside an install spinner. Shared: `AppRow` needs it to decide
/// whether the label fits beside the name, and both action views need it to draw.
/// What a row with no covering source says instead of an action. Shared, because
/// the two windows used to disagree: the popover named the source it knows about
/// ("App Store", "Sparkle") while the workbench always drew a bare em dash, so the
/// same state read as two different things depending on which window you opened.
///
/// Takes the `SourceHint` the state now carries rather than reading
/// `result.app.isMASApp` / `sparkleFeedURL` itself — that was the last place
/// either view still formed its own opinion about what to name (issue #260); the
/// priority between App Store and Sparkle now lives in `RowAction.state`.
func sourceHint(for hint: SourceHint) -> String {
    switch hint {
    case .none: return "—"
    case .appStore: return String(localized: "App Store")
    case .sparkle: return String(localized: "Sparkle")
    }
}

/// The words for an `.orphanedStoreCopy` row, shared by both surfaces for the
/// same reason as `OSWindowWording` below. Names both copies by FILE name: the
/// two show the same app name (the leftover's Info.plist already carries the new
/// one), so the file name is the only thing that tells them apart.
enum OrphanedCopyWording {
    static var title: String { String(localized: "Left-over copy") }

    static func help(updatedCopy: String) -> String {
        String(localized: "The App Store updates \(updatedCopy) instead — click for details")
    }

    static func explanation(
        leftover: String, installed: String, updatedCopy: String, version: String
    ) -> String {
        String(localized: "The App Store now updates \(updatedCopy) (\(version)), usually because the app was renamed. \(leftover) will stay at \(installed) — it can’t be updated, and you can move it to the Trash.")
    }
}

/// The panel an `.orphanedStoreCopy` badge opens — one view for both windows, so
/// clicking the warning explains the same thing wherever it is clicked.
struct OrphanedCopyPanel: View {
    let result: UpdateResult
    let updatedCopy: String
    let version: String
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(OrphanedCopyWording.title, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text(OrphanedCopyWording.explanation(
                leftover: result.app.path.lastPathComponent,
                installed: result.app.shortVersion ?? "?",
                updatedCopy: updatedCopy, version: version))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            // Reveal, not delete: removing an app is the user's call, and Finder
            // is where they can see both copies side by side before making it.
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([result.app.path])
                dismiss()
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 290)
    }
}

/// The words for a `.notForThisMacOS` row, shared by both surfaces so the popover
/// badge, its panel and the workbench label cannot describe one row two ways.
///
/// The floor reuses the App Store gate's wording (`AppStoreGate.needsNewerMacOS`):
/// it is the same condition — the vendor's newest release needs a newer macOS —
/// reached through a different source.
enum OSWindowWording {
    static func title(_ refusal: OSWindowRefusal) -> String {
        switch refusal.bound {
        case .floor: return String(localized: "Needs a newer macOS")
        case .ceiling: return String(localized: "Not for this macOS yet")
        }
    }

    static func help(_ refusal: OSWindowRefusal) -> String {
        switch refusal.bound {
        case .floor(let minimum):
            return String(localized: "Requires macOS \(minimum) or later — click for details")
        case .ceiling(let maximum):
            return String(localized: "Supported up to macOS \(maximum) — click for details")
        }
    }

    static func explanation(_ refusal: OSWindowRefusal, appName: String) -> String {
        let host = macOSDisplay(refusal.hostOS)
        switch refusal.bound {
        case .floor(let minimum):
            return String(localized: "\(appName) \(refusal.version) needs macOS \(minimum) or later, and this Mac runs macOS \(host). It can’t be installed until this Mac runs a newer macOS.")
        case .ceiling(let maximum):
            return String(localized: "\(appName) \(refusal.version) is supported only up to macOS \(maximum), and this Mac runs macOS \(host). DuoUpdater won’t offer it until the developer supports this version of macOS.")
        }
    }

    /// "27.0.0" → "27.0": `HostOS.numericVersion()` always carries a patch
    /// component for the comparator, and "macOS 27.0.0" is not how anyone writes
    /// it. A non-zero patch stays ("15.1.1").
    static func macOSDisplay(_ version: String) -> String {
        let parts = version.split(separator: ".")
        guard parts.count == 3, parts[2] == "0" else { return version }
        return parts.prefix(2).joined(separator: ".")
    }
}

/// What a `.subscriptionHold` lock opens, in both windows: the popover's lock and
/// the workbench's label are both buttons onto this one panel.
struct SubscriptionHoldPanel: View {
    let result: UpdateResult
    let hold: SubscriptionHold

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(SubscriptionHoldWording.title(hold), systemImage: "lock.fill")
                .font(.headline)
            Text(SubscriptionHoldWording.explanation(hold, appName: result.app.name))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if hold.recovery == .releaseWindow {
                Text("You can keep using the installed version (\(result.app.shortVersion ?? String(localized: "current"))) until then.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if hold.recovery == .setappAccount, let url = result.remote?.pageURL, url.scheme == "setapp" {
                Button("Open Setapp") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(width: 290)
    }
}

/// What a channel-switch hint opens, in both windows — the popover's amber mark
/// and the workbench's "Switches to stable" label, each beside the row's usual
/// Update button. A Homebrew update that puts the stable cask over a copy the user
/// replaced with a nightly or beta (`UpdateResult.replacesChannelWithStable`).
/// It explains and nothing more: the update stays the ordinary one, because brew's
/// own `brew upgrade` makes the same switch. The channel is spelled as the row's
/// tag spells it (`ChannelTag`).
struct ChannelSwitchPanel: View {
    let result: UpdateResult
    let channel: ReleaseChannel
    let actions: RowActions
    let dismiss: () -> Void

    /// The hint's tooltip, on both surfaces.
    static var help: String {
        String(localized: "Updating switches this copy to the stable build — click for details")
    }

    private var offered: String {
        guard let latest = result.remote?.displayVersion else { return "?" }
        return result.updateLineText(latest: latest).offered
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Switches to stable", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("This copy of \(result.app.name) comes from the \(channel.rawValue.uppercased()) channel. Updating to \(offered) through Homebrew installs the stable cask over it, so you leave the \(channel.rawValue.uppercased()) channel. Some apps keep separate settings for each channel.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text("To stay on \(channel.rawValue.uppercased()), get its updates from the vendor rather than from Homebrew. If “Keep a backup of the previous version” is on in [Settings](duoupdater-settings:backups), you can restore the version you have now.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { _ in
                    dismiss()
                    actions.openBackupSetting()
                    return .handled
                })
        }
        .padding(12)
        .frame(width: 290)
    }
}

/// The words for a `.subscriptionHold` row, shared by both windows.
enum SubscriptionHoldWording {
    static func title(_ hold: SubscriptionHold) -> String {
        hold.recovery == .setappAccount
            ? String(localized: "Setapp subscription isn’t active")
            : String(localized: "Not covered by your subscription")
    }

    static func explanation(_ hold: SubscriptionHold, appName: String) -> String {
        if hold.recovery == .setappAccount {
            if let before = hold.coveredBefore {
                let date = before.formatted(date: .abbreviated, time: .shortened)
                return String(localized: "\(appName) \(hold.version) isn’t offered: your Setapp subscription ended on \(date). Setapp stops delivering updates then, and its apps stop opening, so renew or sign in to Setapp to update.")
            }
            return String(localized: "\(appName) \(hold.version) isn’t offered: your Setapp subscription isn’t active. Open Setapp to renew or sign in, then check again.")
        }
        guard let before = hold.coveredBefore else {
            return String(localized: "\(appName) \(hold.version) isn’t offered: \(appName)’s subscription status couldn’t be read. Check for updates in \(appName).")
        }
        // A day is shown as the day the vendor named (midnight UTC), not as that
        // midnight in this Mac's zone.
        let date = hold.dayOnly
            ? before.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: TimeZone(identifier: "UTC")!))
            : before.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "\(appName) \(hold.version) isn’t offered: your subscription covers updates released before \(date), and a newer one won’t open. Renew it in \(appName) to update.")
    }
}

/// Tooltip for an `.appleSignIn` row's "Sign In…", shared by both windows.
func appleSignInHelp(_ need: AppleSignInNeed) -> String {
    switch need {
    case .expired:
        return String(localized: "Apple ended your Apple Developer sign-in. Sign in again to update Xcode — nothing is downloaded until you click Update.")
    case .notSignedIn:
        return String(localized: "Xcode betas and release candidates download through your Apple Developer account. Sign in to update Xcode from here.")
    }
}

func storeHandoffHelp(_ info: AppStoreAvailability?) -> String {
    if info?.isRegionMismatch == true {
        return String(localized: "Updates with mas may stall on macOS 27.4. Open the Updates tab in the App Store.")
    }
    return String(localized: "Updates with mas may stall on macOS 27.4. Update manually in the App Store.")
}

/// A region-locked product page is unavailable, but the Updates list can
/// still offer an update for an installed copy.
@MainActor
func openStoreForManualUpdate(_ info: AppStoreAvailability?) {
    let url = info?.isRegionMismatch == true ? URL(string: "macappstore://showUpdatesPage") : info?.deepLink
    if let url { NSWorkspace.shared.open(url) }
}

/// An App Store redirect's button title, shared by both windows: "App Store"
/// for a wrapped iPhone/iPad app, which goes to its product page, else "Update"
/// — what the store itself calls an installed app's pending update.
func appStoreRedirectTitle(_ redirect: AppStoreRedirect) -> String {
    switch redirect {
    case .iPhoneApp: return String(localized: "App Store")
    case .helperOff, .openStore: return String(localized: "Update")
    }
}

/// Why a row hands off to the App Store instead of installing in place, shared
/// by both windows. Approving the helper is the one lever the user actually
/// has, so it is named when that's what's missing — otherwise the button just
/// looks like something we decline to do, with nothing to act on.
func appStoreRedirectHelp(_ redirect: AppStoreRedirect, appName: String) -> String {
    switch redirect {
    case .iPhoneApp:
        return String(localized: "Update \(appName) in the App Store — iPhone/iPad apps can’t be updated from here")
    case .helperOff:
        return String(localized: "Opens \(appName) in the App Store. Turn on the background helper in Settings to install App Store updates in one click.")
    case .openStore:
        return String(localized: "Update \(appName) in the App Store")
    }
}

/// What a detection-only row's button does, in both windows.
@MainActor
func openDetectionOnly(_ affordance: DetectionOnlyAffordance, app: URL) {
    switch affordance {
    case .openPage(let url):
        NSWorkspace.shared.open(url)
    case .openInApp(let url):
        // Hand the deep link to this copy of the app, so it acts through its
        // own update channel — see `DetectionOnlyAffordance.openInApp`.
        NSWorkspace.shared.open(
            [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    case .openDeepLink(let url):
        // LaunchServices, not `withApplicationAt`: the scheme is registered by
        // the other app's agent, and handing the URL to the client by path only
        // activates it (measured on Setapp, 2026-11-03).
        //
        // Setapp is the one scheme where a background launch is worth more than
        // the page: the client's launch check installs what it finds when its own
        // "Install automatically" is on (measured, same day). If either switch
        // says no, open the page instead.
        if url.scheme == "setapp", setappBackgroundUpdateWillRun(),
           let client = SetappAutomation.clientURL() {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: client, configuration: configuration)
        } else {
            NSWorkspace.shared.open(url)
        }
    case .revealInFinder:
        NSWorkspace.shared.activateFileViewerSelecting([app])
    }
}

/// Whether a Setapp deep link will be run as a background update or just opened.
/// Both switches must agree: the user's preference in Settings, and Setapp's own
/// "Install automatically". When either says no, opening the page is the honest
/// offer — and the button says so.
func setappBackgroundUpdateEnabled() -> Bool {
    let enabled = (UserDefaults.standard.object(
        forKey: SetappAutomation.backgroundUpdatesPreference) as? Bool) ?? true
    return enabled && SetappAutomation.canUpdateInBackground(userEnabled: true)
}

/// Whether the client is running. A background LAUNCH is what runs the check
/// that installs; handed an already-running client, `openApplication` merely
/// activates it (or does nothing with activation off) — and the deep link is
/// discarded on that path. So a running client takes the page route instead.
func setappClientIsRunning() -> Bool {
    !NSRunningApplication.runningApplications(
        withBundleIdentifier: SetappAutomation.clientBundleIdentifier).isEmpty
}

/// Shared eligibility for the automatic trigger and the row action. The button
/// is always titled "Setapp"; its tooltip describes the action that will run.
func setappBackgroundUpdateWillRun() -> Bool {
    let enabled = (UserDefaults.standard.object(
        forKey: SetappAutomation.backgroundUpdatesPreference) as? Bool) ?? true
    return SetappAutomation.routesThroughBackground(
        userEnabled: enabled, clientRunning: setappClientIsRunning())
}

/// Once per completed check, after Setapp's catalogue has established an
/// actionable offer. Launching the client runs its own check and installer;
/// opening an already-running client does not request another check.
@MainActor
func startSetappBackgroundUpdatesIfNeeded(for results: [UpdateResult]) async {
    guard SetappAutomation.hasAvailableUpdate(in: results),
          setappBackgroundUpdateWillRun(),
          let client = SetappAutomation.clientURL() else { return }
    var targets: [URL: VersionSide] = [:]
    for result in SetappAutomation.availableUpdates(in: results) {
        if let version = result.remote?.versionSide { targets[result.app.path] = version }
    }
    SetappBackgroundUpdates.shared.start(client: client, targets: targets)
}

/// A detection-only button's tooltip, shared by both windows.
func detectionOnlyHelp(_ affordance: DetectionOnlyAffordance, result: UpdateResult) -> String {
    let appName = result.app.name
    switch affordance {
    case .openPage:
        if let reason = result.manualPackageReason { return reason }
        return OneClickGateRegistry.versionWarning(for: result.app, offering: result.remote)
            .map(AutomaticUpdateReasonText.manualGuidance)
            ?? String(localized: "Open the official download page")
    case .openInApp: return String(localized: "Open \(appName)’s built-in updater (it updates itself)")
    case .openDeepLink:
        return setappBackgroundUpdateWillRun()
            ? String(localized: "Starts Setapp in the background; it installs its own updates, which may update every outdated Setapp app.")
            : String(localized: "Open this app in Setapp")
    case .revealInFinder: return String(localized: "Reveal in Finder")
    }
}

/// The Cancel beside a running install's progress, where the row's Update
/// button stands — the Xcode download center's control
/// (`XcodeSettingsPage`): `xmark.circle.fill`, borderless. Live while the
/// install is queued or preparing; greyed once it is committing, with why on
/// hover — and the same after a click that came too late, which the pointer
/// is still on. Not drawn once a cancel was accepted: the progress says
/// "Cancelling…" instead (`installProgressLabel`).
struct InstallCancelButton: View {
    let state: InstallCancelState
    /// Accepted, with "Cancelling…" not shown on the row yet
    /// (`InstallRowSmoothing`): greyed, so a second click has nothing to do, and
    /// its help already says what is happening.
    var pending = false
    /// How many updates a click stops, for a Cancel that stands for several
    /// (`InstallRowSmoothing.Output.groupCancel`): its help says how many.
    var count = 1
    /// Every update a click stops waits behind the one its row names, which
    /// goes on (`GroupCancel.queuedOnly`): its help says it stops the queued.
    var queuedOnly = false
    let action: () -> Void

    /// Room kept between the glyph and the row's trailing edge. Rows end 12pt
    /// from their list's edge, and the overlay scroller takes 17pt there
    /// (`NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)`,
    /// read 2026-10-19), so a glyph flush with the edge sat against the
    /// scroller. A button reads fine there; a small grey disc read as touching.
    static let trailingInset: CGFloat = 5

    /// What the glyph takes in the row, inset included, for a row that budgets
    /// its width.
    static let width: CGFloat = 14 + trailingInset

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.borderless)
        .disabled(state != .available || pending)
        .help(help)
        // The glyph alone has the accessibility title "Close" (read from the
        // running app's AX tree, 2026-10-18).
        .accessibilityLabel(help)
        .padding(.trailing, Self.trailingInset)
    }

    private var help: String {
        if pending { return String(localized: "Cancelling…") }
        switch state {
        case .available where queuedOnly:
            return count > 1 ? String(localized: "Cancel \(count) queued updates") : String(localized: "Cancel queued update")
        case .available:
            return count > 1 ? String(localized: "Cancel \(count) updates") : String(localized: "Cancel update")
        // Rows draw none once accepted; Update All's header keeps its greyed
        // glyph while its copies are stopped (`CLIToolsModel.updateAllCancel`),
        // and a row standing for several while one is stopped beside one past
        // its commit (`GroupCancel`).
        case .cancelling: return String(localized: "Cancelling…")
        case .committing: return String(localized: "Installing — can’t cancel now")
        case .tooLate: return String(localized: "Already finishing — can’t cancel")
        }
    }
}

extension View {
    /// Swallows pointer clicks on this slot for one double-click interval after
    /// `occupant` changes (`SlotSwapClickGuard`): wrap the slot where Update
    /// and its Cancel take turns, keyed on which one stands there, so the
    /// second click of a double-click on Update does not cancel what the first
    /// started, nor the reverse.
    ///
    /// The pointer only: it turns off hit-testing. AXPress goes through (on the
    /// dev Mac, 2026-10-20: Update, Cancel, Update, Cancel pressed by AXPress
    /// within 0.33 s all took), and Return or space on a focused button is
    /// meant to as well — a keystroke is never the tail of a double-click.
    /// The look is unchanged; the click the slot swallows is the rest of one
    /// already answered — the control it swapped in is that answer.
    func swallowsClicksAfterSwap<Occupant: Equatable & Sendable>(of occupant: Occupant) -> some View {
        modifier(SlotSwapClickGuardModifier(occupant: occupant))
    }
}

private struct SlotSwapClickGuardModifier<Occupant: Equatable & Sendable>: ViewModifier {
    let occupant: Occupant
    @State private var clickGuard = SlotSwapClickGuard<Occupant>()
    @State private var swallowing = false

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!swallowing)
            .overlay {
                // Takes the click, so it stops here rather than going on to
                // whatever is behind the slot.
                if swallowing {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: occupant, initial: true) { _, now in
                let clock = ContinuousClock.now
                clickGuard.observe(now, at: clock)
                swallowing = clickGuard.swallows(at: clock)
            }
            .task(id: clickGuard.swallowsUntil) {
                guard let until = clickGuard.swallowsUntil else { return }
                try? await Task.sleep(until: until, clock: .continuous)
                guard !Task.isCancelled else { return }
                swallowing = clickGuard.swallows(at: .now)
            }
    }
}

extension RowActionState {
    /// Whether an app row's slot holds a running install's progress and Cancel
    /// rather than its Update: the swap both windows' rows guard.
    var isInstallingSlot: Bool {
        if case .installing = self { true } else { false }
    }
}

private extension SlotSwapClickGuard {
    /// The system's double-click interval, read at each swap: it is a user
    /// setting (System Settings → Accessibility → Pointer Control →
    /// Double-click speed, per Apple's Mac User Guide).
    mutating func observe(_ occupant: Occupant, at now: Instant) {
        observe(occupant, now: now, interval: .milliseconds(Int(NSEvent.doubleClickInterval * 1000)))
    }
}

/// What an interrupted row's controls say, shared by both windows.
func interruptedRestoreHelp(_ appName: String) -> String {
    String(localized: "Its last update was interrupted. Restore \(appName) from the copy kept before that update.")
}

func interruptedReinstallHelp(_ appName: String) -> String {
    String(localized: "Its last update was interrupted, and no copy was kept from before it. Install \(appName)’s update again.")
}

func interruptedNoWayBackHelp(_ appName: String) -> String {
    String(localized: "The last update of \(appName) was interrupted, and no copy was kept from before it. Reinstall it from its vendor.")
}

/// Muted tag for an interrupted row with nothing to click.
func interruptedRowLabel() -> String {
    String(localized: "Interrupted (row status)", defaultValue: "Interrupted",
           comment: "Muted tag on a single row whose last update was cut off, with no copy to restore and no update to run again.")
}

/// The version line of an interrupted row: the version from before the update.
func interruptedVersionLine(_ oldVersion: String?) -> String {
    String(localized: "v\(oldVersion ?? "?") · Last update was interrupted")
}

/// Muted tag for a row hidden from update checks. A distinct catalog key from
/// `SettingsSection.label` (case `.ignored`) on purpose: that one is a **plural**
/// page heading ("Ignored" apps), and several languages translated it as such
/// (es "Ignoradas", fr "Ignorées", ru "Игнорируемые" — all plural). Sharing that
/// key here read as a plural describing the single app on this row. Shared
/// between this file and `PopoverRowAction`, same reasoning as `sourceHint`.
func ignoredRowLabel() -> String {
    String(localized: "Ignored (row status)", defaultValue: "Ignored",
           comment: "Muted tag on a single row for an app hidden from update checks. Keep this singular — it is not the plural Settings page heading of the same English word.")
}

/// Muted tag for a row whose offered version the user skipped. A distinct key
/// from the popover's original value, which carried a disambiguating
/// parenthetical sized for a tiny `.caption2` tag (fr: "Ignoré (version)") that
/// reads oddly once also drawn at the workbench's larger `.callout`.
func skippedRowLabel() -> String {
    String(localized: "Skipped (row status)", defaultValue: "Skipped",
           comment: "Muted tag on a single row for a version the user skipped — short, standalone, no parenthetical qualifier.")
}

/// The cask's own compatibility refusal, shared by both surfaces.
enum CaskCompatibilityWording {
    static func explanation(_ reason: CaskIncompatibility) -> String {
        switch reason {
        case .architecture(let required, let host):
            let names = required.map(CaskIncompatibility.architectureName).joined(separator: ", ")
            let hostName = CaskIncompatibility.architectureName(host)
            return String(localized: "This Homebrew release requires \(names); this Mac uses \(hostName).")
        case .macOS(let requirement, let host):
            let versions = requirement.versions.joined(separator: ", ")
            switch requirement.comparison {
            case .atLeast:
                return String(localized: "This Homebrew release requires macOS \(versions) or later; this Mac runs macOS \(host).")
            case .atMost:
                return String(localized: "This Homebrew release supports macOS \(versions) or earlier; this Mac runs macOS \(host).")
            case .exactly:
                return String(localized: "This Homebrew release supports macOS \(versions); this Mac runs macOS \(host).")
            }
        }
    }
}

struct CaskCompatibilityLabel: View {
    let reason: CaskIncompatibility
    var body: some View {
        Label("Not compatible", systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .lineLimit(1).minimumScaleFactor(0.7)
            .help(CaskCompatibilityWording.explanation(reason))
            .accessibilityLabel(CaskCompatibilityWording.explanation(reason))
    }
}

/// A suite member names its parent and links to the one place that updates it.
/// This label remains static while the package row runs or reports an error.
struct HomebrewSuiteLink: View {
    let cask: String
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(cask)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.right")
                    .font(.caption2)
            }
            .font(compact ? .caption : .callout)
            .frame(maxWidth: compact ? 130 : 220, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .help("Show \(cask) in Homebrew — updates are managed by the suite’s package row.")
        .accessibilityLabel("Show \(cask) in Homebrew")
    }
}

/// The row actions both windows can trigger, as plain closures.
///
/// The views below take these rather than an `AppListModel`, which is what makes
/// them renderable with no model at all — the property `RowStateGallery` relies on
/// to draw every `RowActionState` into a reference image. Defaults are no-ops, so a
/// gallery or preview supplies only what it wants to observe.
struct RowActions {
    /// Every action defaults to a no-op so a gallery or preview can supply only
    /// what it wants to observe. That convenience is also a trap for the two real
    /// windows: a construction site that omits one compiles fine and ships a button
    /// that does nothing. It has happened once already — the workbench's literal
    /// ended at `openToolbox`, so `openTestFlight` was silently dead — which is why
    /// `live(...)` exists. **The two windows must build their actions through it**,
    /// so adding an action breaks the build at both sites instead of going
    /// quiet at whichever one was forgotten.
    var install: () -> Void = {}
    var nestedRetry: (enabled: Bool, perform: () -> Void)?
    /// Install with a rollback point even though backups are off — the
    /// major-upgrade confirmation's "Back Up & Update". Leaves the setting off.
    var installBackingUpOnce: () -> Void = {}
    var openStagedPackage: () -> Void = {}
    var retry: () -> Void = {}
    /// Until when GitHub's API budget is closed (`AppListModel.gitHubPausedUntil`):
    /// a row that GitHub's rate limit stopped offers no Retry until then — the
    /// gate would refuse it unsent — and says when checking resumes.
    var retryPausedUntil: Date? = nil
    var restart: () -> Void = {}
    var relaunchStaged: () -> Void = {}
    var confirmQuit: () -> Void = {}
    var openSelfUpdater: () -> Void = {}
    var openToolbox: () -> Void = {}
    var openTestFlight: () -> Void = {}
    /// Reveal a suite's sole package row; this never starts an update.
    var openHomebrewSuite: (String) -> Void = { _ in }
    var grantFullDiskAccess: () -> Void = {}
    /// Deep-link to Settings → General, where TestFlight detection is. Only the
    /// "checking is off" tip offers it, and it is an action rather than a sentence
    /// pointing at a menu for the same reason `grantFullDiskAccess` is: the row is
    /// where the user is, and the way out of the state should be one click from
    /// there.
    var openTestFlightSetting: () -> Void = {}
    /// Deep-link to Settings → Backups, from the major-upgrade confirmation's
    /// mention of the backup setting.
    var openBackupSetting: () -> Void = {}
    /// Open the Apple Developer sign-in window for a row on the `.appleSignIn`
    /// route. Signing in only brings the Update button back; it starts nothing.
    var signInToAppleDeveloper: () -> Void = {}
    /// The Cancel beside a running install (`InstallCancelButton`).
    var cancelInstall: () -> Void = {}
    /// An interrupted row's Restore (`.interruptedInstall(.restore)`).
    var restoreInterrupted: () -> Void = {}

    /// The full set, with no defaults — for a real window, where a missing action
    /// is a dead control rather than a deliberate omission.
    static func live(
        install: @escaping () -> Void,
        nestedRetry: (enabled: Bool, perform: () -> Void)?,
        installBackingUpOnce: @escaping () -> Void,
        openStagedPackage: @escaping () -> Void,
        retry: @escaping () -> Void,
        restart: @escaping () -> Void,
        relaunchStaged: @escaping () -> Void,
        confirmQuit: @escaping () -> Void,
        openSelfUpdater: @escaping () -> Void,
        openToolbox: @escaping () -> Void,
        openTestFlight: @escaping () -> Void,
        openHomebrewSuite: @escaping (String) -> Void,
        grantFullDiskAccess: @escaping () -> Void,
        openTestFlightSetting: @escaping () -> Void,
        openBackupSetting: @escaping () -> Void,
        signInToAppleDeveloper: @escaping () -> Void,
        cancelInstall: @escaping () -> Void,
        restoreInterrupted: @escaping () -> Void,
        retryPausedUntil: Date?
    ) -> RowActions {
        RowActions(
            install: install, nestedRetry: nestedRetry, installBackingUpOnce: installBackingUpOnce,
            openStagedPackage: openStagedPackage, retry: retry,
            retryPausedUntil: retryPausedUntil,
            restart: restart, relaunchStaged: relaunchStaged, confirmQuit: confirmQuit,
            openSelfUpdater: openSelfUpdater, openToolbox: openToolbox,
            openTestFlight: openTestFlight, openHomebrewSuite: openHomebrewSuite,
            grantFullDiskAccess: grantFullDiskAccess,
            openTestFlightSetting: openTestFlightSetting,
            openBackupSetting: openBackupSetting,
            signInToAppleDeveloper: signInToAppleDeveloper,
            cancelInstall: cancelInstall, restoreInterrupted: restoreInterrupted)
    }
}

extension RowActions {
    /// What a rate-limited row says while GitHub's budget is closed.
    static func pausedHelp(_ until: Date?) -> String? {
        until.map {
            String(localized: "GitHub’s rate limit: checks resume at \($0.formatted(date: .omitted, time: .shortened))")
        }
    }
}

struct WorkbenchRowAction: View {
    let state: RowActionState
    let result: UpdateResult
    var actions: RowActions = .init()
    /// Whether the privileged helper is approved. Only affects an App Store row's
    /// help text; carried as an input so this view stays a pure function of what it
    /// is given (which is what lets `RowStateGallery` render every case with no
    /// model at all).
    var helperEnabled: Bool = true
    /// Why a TestFlight row cannot bound its beta — decides which mark it carries
    /// and what that mark explains (`TestFlightUnboundedReason`). An input for the
    /// same reason as `helperEnabled`.
    var testFlightUnboundedReason: TestFlightUnboundedReason = .storeSilent
    private var testFlightReason: TestFlightUnboundedReason {
        testFlightUnboundedReason.forStatus(result.status)
    }
    /// The running install's Cancel as the rows draw it
    /// (`AppListModel.installDisplay`), nil when the row's stage is no install of
    /// ours — a rollback, a re-check. An input for the same reason as
    /// `helperEnabled`.
    var installCancel: InstallCancelState? = nil
    /// Its cancel was accepted, and "Cancelling…" is not due yet: the Cancel
    /// stays, greyed (`InstallRowSmoothing`).
    var installCancelPending = false

    @State private var showTestFlightTip = false
    @State private var showOrphanHint = false
    @State private var showSubscriptionHint = false
    @State private var showChannelSwitch = false

    var body: some View {
        // Update and its Cancel take turns in this slot: the rest of a
        // double-click that swapped them is not a click on the other.
        slot.swallowsClicksAfterSwap(of: state.isInstallingSlot)
    }

    /// Everything this control decides beyond the state, answered in Core for
    /// both windows (`RowActionControls`) — the `.workbench` half of it. This
    /// window has no major-upgrade confirmation, so it never reads backups.
    private var controls: RowActionControls {
        RowActionControls.resolve(
            state,
            facts: .init(
                result: result, installCancel: installCancel,
                retryPausedUntil: actions.retryPausedUntil, helperEnabled: helperEnabled),
            surface: .workbench)
    }

    @ViewBuilder
    private var slot: some View {
        // `ui = f(state)`. The ladder that decides WHICH of these applies lives in
        // `RowAction.state`, shared with the popover, so the two windows cannot
        // disagree about what a row is — they used to, most visibly during an App
        // Store install waiting on a quit (the popover showed the prompt, this
        // showed a progress bar).
        //
        // Every state has a branch. A row that draws nothing here must be a row
        // that genuinely has nothing to say (`upToDate`); "the surface had no case
        // for what this is" used to look identical to "all good", in a window whose
        // other rows carry an Update button.
        switch state {
        case .awaitingQuitConfirm(let appName):
            Button("Relaunch") { actions.confirmQuit() }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .help("\(appName.isEmpty ? result.app.name : appName) must quit to finish updating — click to quit it, install, and reopen")

        case .relaunching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Relaunching…").font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1)
            }

        case .pendingBatchRestart:
            Button("Relaunch now") { actions.restart() }
                .buttonStyle(.bordered)
                .tint(.orange)
                .help("The update is installed; Update All is waiting to relaunch apps until the batch finishes")

        case .justUpdated:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Updated").font(.callout).foregroundStyle(.secondary)
            }

        case .installing(let stage):
            HStack(spacing: 8) {
                installProgress(stage)
                    .help(installProgressHelp(stage, cancel: installCancel, appName: result.app.name))
                if let cancel = controls.cancel {
                    InstallCancelButton(
                        state: cancel, pending: installCancelPending, action: actions.cancelInstall)
                }
            }

        case .interruptedInstall(let action):
            interruptedAction(action)

        case .ignored:
            Text(ignoredRowLabel()).font(.callout).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help("Hidden from update checks — right-click to stop ignoring")

        case .versionSkipped:
            Text(skippedRowLabel()).font(.callout).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help("You skipped this version — right-click to un-skip")

        case .relaunchToApplyStaged(let target):
            // `target` is nil when the staged build could not be read — see
            // `RowActionState.relaunchToApplyStaged`.
            Button("Relaunch") { actions.relaunchStaged() }
                .buttonStyle(.bordered)
                .tint(.orange)
                .help(target.map { target in
                    String(localized: "\(result.app.name) already downloaded \(target) — relaunch to apply it")
                } ?? String(localized: "\(result.app.name) already downloaded an update — relaunch to apply it"))

        case .restartToApply:
            Button("Relaunch") { actions.restart() }
                .buttonStyle(.bordered)
                .tint(.orange)
                .help("Running an older build — relaunch to apply the installed update")

        case .updateAvailable(let route):
            updateAction(route)

        case .checkFailed(let message, let rateLimited):
            // Was rendered as NOTHING here, which reads as "up to date" in a window
            // that shows an Update button whenever there is one. Same wording and
            // same Retry as the popover's badge, so the two agree.
            HStack(spacing: 8) {
                Text(rateLimited
                     ? String(localized: "Rate-limited")
                     : String(localized: "Failed"))
                    .font(.callout)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(rateLimited ? Color.orange : Color.secondary)
                    .help(rateLimited ? RowActions.pausedHelp(actions.retryPausedUntil) ?? "" : "")
                if controls.offersRetry {
                    Button { actions.retry() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .help(message.isEmpty
                          ? String(localized: "Update check failed — click to retry")
                          : String(localized: "\(message) — click to retry"))
                }
            }

        case .noSourceCovers(let hint):
            Text(sourceHint(for: hint)).font(.callout).foregroundStyle(.tertiary)
                .lineLimit(1)

        case .orphanedStoreCopy(let updatedCopy, let version):
            // Names the condition in words like `.notForThisMacOS` below, but is a
            // button: the popover's badge opens the explanation and Show in Finder,
            // and this window has to offer the same — the fix is in that panel.
            Button { showOrphanHint = true } label: {
                Label(OrphanedCopyWording.title, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .help(OrphanedCopyWording.help(updatedCopy: updatedCopy))
            .popover(isPresented: $showOrphanHint, arrowEdge: .bottom) {
                OrphanedCopyPanel(
                    result: result, updatedCopy: updatedCopy, version: version,
                    dismiss: { showOrphanHint = false })
            }

        case .subscriptionHold(let hold):
            // Where a current row's checkmark would be. A button, like
            // `.orphanedStoreCopy` above: it opens the panel the popover's lock does.
            Button { showSubscriptionHint = true } label: {
                Label(SubscriptionHoldWording.title(hold), systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .help(SubscriptionHoldWording.explanation(hold, appName: result.app.name))
            .popover(isPresented: $showSubscriptionHint, arrowEdge: .bottom) {
                SubscriptionHoldPanel(result: result, hold: hold)
            }

        case .notForThisMacOS(let refusal):
            // The popover's badge opens the explanation; this window names the
            // condition, like the App Store gates above.
            Label(OSWindowWording.title(refusal), systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.orange)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help(OSWindowWording.help(refusal))

        case .managedElsewhere(.appStore):
            appStoreManagedTile

        case .managedElsewhere(.toolbox):
            Button("Toolbox") { actions.openToolbox() }
                .buttonStyle(.bordered)
                .help("Managed by JetBrains Toolbox — open Toolbox to update \(result.app.name)")

        case .managedElsewhere(.testFlight):
            testFlightUnboundedTile

        case .managedElsewhere(.homebrewSuite(let cask)):
            HomebrewSuiteLink(cask: cask) { actions.openHomebrewSuite(cask) }

        case .upToDate(let channel):
            // Blank is deliberate for `.none` (`mayBeBlank` in the gallery says
            // so); a store-managed or TestFlight app keeps naming its channel so
            // it never reads like something we could update ourselves, matching
            // the popover's `.managedElsewhere` tiles rather than repeating them.
            switch channel {
            case .none: EmptyView()
            case .appStore: appStoreManagedTile
            case .testFlight: testFlightManagedTile
            }
        }
    }

    /// Shared between `.managedElsewhere(.appStore)` and a current row that keeps
    /// naming the App Store (`.upToDate(channel: .appStore)`) — same tile either
    /// way, since updates are the store's job in both.
    private var appStoreManagedTile: some View {
        Image(nsImage: AppIconCache.appStore)
            .resizable().frame(width: 16, height: 16)
            .help("Managed by the App Store — it handles this app's updates")
    }

    /// A current row that keeps naming TestFlight (`.upToDate(channel: .testFlight)`).
    /// `.managedElsewhere(.testFlight)` used to share it; `testFlightUnboundedTile`
    /// says why it no longer does.
    ///
    /// TestFlight's own icon, matching `appStoreManagedTile` above and the
    /// popover's tag for the same state; the word is the fallback for a Mac with
    /// no TestFlight installed, where there is no icon to draw.
    @ViewBuilder
    private var testFlightManagedTile: some View {
        if let icon = AppIconCache.testFlight {
            Image(nsImage: icon)
                .resizable().frame(width: 16, height: 16)
                // Same reasoning as the popover's tag: `.help` is a hint, not a
                // name, so the image needs its own label to stay audible.
                .accessibilityLabel("TestFlight")
                .help("Managed by TestFlight — it handles this beta's updates")
        } else {
            Text("TestFlight").font(.callout).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help("Managed by TestFlight — it handles this beta's updates")
        }
    }

    /// `.managedElsewhere(.testFlight)` — the popover's `testFlightUnboundedLabel`
    /// explains the state; this is the same mark at this surface's size.
    @ViewBuilder
    private var testFlightUnboundedTile: some View {
        Group {
            if let icon = AppIconCache.testFlight {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            } else {
                Text("TestFlight").font(.callout).foregroundStyle(.tertiary)
                    .lineLimit(1).minimumScaleFactor(0.7)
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

    /// The install action for an actionable update, mirroring the popover's routing
    /// for the one-click-safe cases. Major upgrades and region/compat-gated App Store
    /// apps are intentionally NOT one-click here — they keep their explanatory
    /// popover affordances in the menu bar — so we show a hint that points there.
    /// The row's usual button, with a "Switches to stable" label before it when
    /// the update puts the stable cask over a nightly or beta copy
    /// (`UpdateResult.replacesChannelWithStable`). The label is a button onto the
    /// panel the popover's hint opens, like `.orphanedStoreCopy`'s; the update
    /// button stays, because brew's own `brew upgrade` makes the same switch.
    @ViewBuilder
    private func withChannelSwitchHint<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let hint = controls.channelSwitch, hint.placement == .besideControl {
            HStack(spacing: 10) {
                Button { showChannelSwitch = true } label: {
                    Label("Switches to stable", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(.plain)
                .help(ChannelSwitchPanel.help)
                .popover(isPresented: $showChannelSwitch, arrowEdge: .bottom) {
                    ChannelSwitchPanel(
                        result: result, channel: hint.channel, actions: actions,
                        dismiss: { showChannelSwitch = false })
                }
                content()
            }
        } else {
            content()
        }
    }

    @ViewBuilder
    private func updateAction(_ route: UpdateRoute) -> some View {
        // The route was resolved by the model, not re-derived here, so this window
        // and the popover cannot disagree about whether a row is one-click.
        //
        // Presentation still differs on purpose for the two gated routes: a major
        // upgrade may cross a paid-licence boundary and an App Store row may be
        // region-locked, and the explanation that makes either safe to act on lives
        // in the popover. This window names the state and points there rather than
        // offering a bare button — which is NOT the same as rendering nothing, the
        // failure this whole type exists to remove.
        switch route {
        case .toolbox:
            Button("Toolbox") { actions.openToolbox() }
                .buttonStyle(.bordered)
                .help("Managed by JetBrains Toolbox — open Toolbox to update \(result.app.name)")

        case .testFlight:
            Button("TestFlight") { actions.openTestFlight() }
                .buttonStyle(.bordered)
                .help("Managed by TestFlight — open TestFlight to update \(result.app.name)")

        case .selfUpdater:
            // Running self-updating app + "defer while running" policy: open
            // its own update path rather than swapping the bundle under it.
            Button("Open") { actions.openSelfUpdater() }
                .buttonStyle(.bordered)
                .help(result.nativeUpdaterRequirementReason.map(AutomaticUpdateReasonText.manualGuidance)
                      ?? String(localized: "\(result.app.name) is running — open it so its own updater applies the update. Quit it, or pick “Always replace” in Settings, to install directly."))

        case .majorUpgrade:
            // License-boundary warning lives in the popover; don't one-click it here.
            // A channel switch that is also a major upgrade keeps its own label
            // beside this one (review round 4, #1501).
            withChannelSwitchHint {
                Label("Major update", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    // Same overflow protection its `.macIncompatible` /
                    // `.needsNewerMacOS` / `.region` siblings carry — it had none, and
                    // the catalog's longest translation of it is es "Actualización
                    // importante" (24 characters, drawn at `.callout`). UNMEASURED
                    // against a real row: this is the protection every sibling label
                    // has, not a fix for a width somebody measured overflowing.
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .help("Major version upgrade — review and install it from the menu-bar popover")
            }

        case .autoInstall:
            withChannelSwitchHint {
                if let retry = actions.nestedRetry {
                    Button("Check and Retry", action: retry.perform)
                        .buttonStyle(.borderedProminent)
                        .disabled(!retry.enabled)
                } else {
                    Button("Update \(result.offeredDisplay ?? "")") { actions.install() }
                        .buttonStyle(.borderedProminent)
                        .help("Download and install \(result.app.name) \(result.offeredDisplay ?? "")")
                }
            }

        case .installer(let stagedFileName):
            // Already downloaded → "Install" re-opens that exact package instead of
            // fetching it again. See `AppListModel.stagedPackage(for:)`.
            withChannelSwitchHint {
                if let stagedFileName {
                    Button(action: actions.openStagedPackage) {
                        if result.remote?.vendorInstallerApp != nil {
                            Text("Update")
                        } else {
                            Text("Install")
                        }
                    }
                        .buttonStyle(.bordered)
                        .help(installerHandoffHelp(for: result, stagedFileName: stagedFileName))
                } else {
                    Button("Update") { actions.install() }
                        .buttonStyle(.bordered)
                        .help(installerHandoffHelp(for: result, stagedFileName: nil))
                }
            }

        case .appStore(_, let gate):
            // Which of the three pictures below applies comes from the route's
            // `gate`, not from re-reading `result.remote?.appStore` here — that
            // used to be exactly how this branch decided (issue #260), which is
            // also why it used to collapse both gates into one identical Label:
            // nothing forced the two windows' branch conditions to agree, only
            // their content did. `info` below is read for display text only
            // (a deep link, a version number), never to choose a branch.
            let info = result.remote?.appStore
            switch gate {
            case .storeOnly:
                Button("App Store") { openStoreForManualUpdate(info) }
                    .buttonStyle(.bordered)
                    .help(storeHandoffHelp(info))
            case .macIncompatible:
                // The popover explains this in a popover of its own; this window
                // names the gate and stays out of the way. Same title the popover
                // uses for its explanation, so the two cannot describe the same
                // row differently.
                //
                // `.lineLimit(1).minimumScaleFactor(0.7)` added alongside
                // `.needsNewerMacOS` below (#546 review): this case's own
                // German translation ("Auf diesem Mac nicht unterstützt", 32
                // characters) had no overflow protection at all before —
                // CLAUDE.md's own recorded lesson about copying a popover
                // label into the workbench without it.
                Label("Not supported on this Mac", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .help("The latest version no longer supports this Mac — click for details")
            case .needsNewerMacOS(let minimum):
                // Same title/help the popover's badge uses, so the two windows
                // never describe the same row differently — see the doc
                // comment on the `.macIncompatible` case above.
                Label("Needs a newer macOS", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .help("Requires macOS \(minimum) or later — click for details")
            case .region:
                Label("Region-locked", systemImage: "globe.badge.chevron.backward")
                    .font(.callout).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .help("Not available in your App Store region — click for details")
            case .none:
                // A wrapped iPhone/iPad app on the mas route: mas has no Mac-store
                // entry for it, so this is a redirect rather than a one-click. A
                // Mac App Store app lands here when the privileged helper isn't
                // approved yet — still an installed app with a pending update, so
                // it says **Update** (what the store calls it), never "Get".
                if let redirect = controls.appStoreRedirect {
                    Button(appStoreRedirectTitle(redirect)) {
                        if let url = info?.deepLink ?? result.remote?.pageURL { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.bordered)
                    .help(appStoreRedirectHelp(redirect, appName: result.app.name))
                }
            }

        case .appleSignIn(let need):
            Button("Sign In…") { actions.signInToAppleDeveloper() }
                .buttonStyle(.bordered)
                .help(appleSignInHelp(need))

        case .detectionOnly:
            // No artifact, no vendorInstallerKind, no App Store route. Same
            // affordance as the popover's, opened the same way — an app's own deep
            // link goes to the app (`DetectionOnlyAffordance.openInApp`); this
            // window used to give it to a plain open. The title for a web page is
            // this host's own call (kept out of the shared type on purpose): "Open
            // page" here, distinct from the popover's "Open". A deep link is not a
            // page, so it says "Open", as the self-updater route's button does.
            if let reason = result.remote?.homebrewIncompatibility {
                CaskCompatibilityLabel(reason: reason).font(.callout)
            } else if let page = result.manualMajorUpgradePage {
                Button { NSWorkspace.shared.open(page) } label: {
                    Label("Major update", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(.bordered)
                .help("Open page")
            } else if let affordance = controls.detectionOnly {
                if let offer = SogouNativeUpdate(result) {
                    SogouUpdateButton(offer: offer, name: result.app.name, refresh: actions.retry) {
                        manualButton(affordance)
                    }
                } else {
                    manualButton(affordance)
                }
            }
        }
    }

    private func manualButton(_ affordance: DetectionOnlyAffordance) -> some View {
        Button(detectionOnlyTitle(affordance)) {
            openDetectionOnly(affordance, app: result.app.path)
        }
        .buttonStyle(.bordered)
        .help(detectionOnlyHelp(affordance, result: result))
    }

    private func detectionOnlyTitle(_ affordance: DetectionOnlyAffordance) -> String {
        switch affordance {
        case .openPage: return String(localized: "Open page")
        case .openInApp: return String(localized: "Open")
        case .openDeepLink:
            return setappBackgroundUpdateWillRun()
                ? String(localized: "Update via Setapp")
                : String(localized: "Open in Setapp")
        case .revealInFinder: return DetectionOnlyAffordance.revealInFinderTitle
        }
    }

    @ViewBuilder
    private func installProgress(_ stage: InstallStage) -> some View {
        HStack(spacing: 8) {
            if case .fraction(let f) = controls.progress {
                ProgressView(value: f).frame(width: 80).controlSize(.small)
                Text("\(Int(f * 100))%")
                    .font(.callout).foregroundStyle(.secondary)
                    .monospacedDigit().frame(width: 40, alignment: .trailing)
            } else {
                ProgressView().controlSize(.small)
                Text(installProgressLabel(stage, cancel: installCancel)).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// An interrupted row's way back, where its Update stands. Restore wears
    /// the Rollback list's button (`WorkbenchRollbackRow`); Reinstall is the
    /// row's own update run again, so it wears Update's.
    @ViewBuilder
    private func interruptedAction(_ action: RowActionState.InterruptedInstallAction) -> some View {
        switch action {
        case .restore:
            Button("Restore") { actions.restoreInterrupted() }
                .buttonStyle(.bordered)
                .help(interruptedRestoreHelp(result.app.name))
        case .reinstall:
            Button("Reinstall") { actions.install() }
                .buttonStyle(.borderedProminent)
                .help(interruptedReinstallHelp(result.app.name))
        case .noWayBack:
            Text(interruptedRowLabel()).font(.callout).foregroundStyle(.tertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .help(interruptedNoWayBackHelp(result.app.name))
        }
    }

}

/// The readouts a downloading row can wear, WIDEST FIRST — `AppRow` walks
/// `allCases` in order and takes the first one the app's name leaves room for, so
/// the declaration order is the algorithm. Reorder these and every downloading row
/// silently degrades to the narrowest option, with no compile error — and the
/// algorithm itself is in `AppRow`, which `DuoUpdaterAppTests` does not compile
/// (that target builds only the files `App/project.yml` names). What holds the
/// order is the gallery: tiles 35 and 36 draw `.ringAndPercent` and `.ringOnly`
/// (via `RowStateGalleryCases.popoverDownloadReadoutOverrides`), and
/// `RowStateGalleryCases.downloadReadoutOrderIsIntact()` fails the build outright
/// if this declaration order changes — because an image diff is a symptom, not an
/// assertion.
///
/// The widths are what the group actually lays out to: the indicator, the 4pt
/// HStack spacing, and the percentage's fixed 32pt slot.
///
/// Not private: the popover row action was extracted to its own file (so the
/// gallery can draw it), and this is a layout decision the ROW makes and hands down.
enum DownloadReadout: CaseIterable {
    case barAndPercent      // 86pt
    case ringAndPercent     // 51pt
    case ringOnly           // 15pt

    static let bar: CGFloat = 50
    static let ring: CGFloat = 15
    static let spinner: CGFloat = 16
    static let percent: CGFloat = 32

    var contentWidth: CGFloat {
        switch self {
        case .barAndPercent: Self.bar + 4 + Self.percent
        case .ringAndPercent: Self.ring + 4 + Self.percent
        case .ringOnly: Self.ring
        }
    }
}

/// A determinate progress ring, 15pt across — the compact stand-in for the
/// bar-plus-percentage readout on rows whose name needs the horizontal space.
///
/// Drawn rather than borrowed from `ProgressView(value:).progressViewStyle(.circular)`
/// so the diameter and the tint are ours to fix at the size the row can afford.
/// The floor on `trim` keeps a just-started download visibly a ring rather than
/// a bare grey circle.
struct ProgressRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, value)))
                .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 15, height: 15)
        .animation(.easeOut(duration: 0.2), value: value)
    }
}

/// The mark on a TestFlight row whose store could not bound it. One view for both
/// surfaces, so the popover and the workbench cannot drift into two different
/// marks for one state.
///
/// The symbols distinguish an unknown answer, checking switched off, and a
/// confirmed incompatible build (an orange warning).
/// A question mark means *asked, and could not be told* — the store was
/// read and had no answer, or the permission to read it is missing. With detection
/// off nothing was asked at all, and a question mark there reads as a failure the
/// user should go and fix, which is how someone ends up granting Full Disk Access
/// for a read that will still not happen (#547). That state gets a slash.
///
/// ⚠️ **The badge alone does not carry this.** It was a `minus.circle.fill` first,
/// and the person who asked for the setting misread the shipped build as a
/// question mark — at 9pt a dash inside a filled circle has very nearly the
/// silhouette of a "?", and telling the two states apart is the entire job. So the
/// glyph is a slash, which differs in direction rather than in fine detail, and
/// `dimmedWhenOff` mutes the icon under it: at this size the reliable signal is the
/// 16pt icon changing, not the 9pt badge. Neither half is decoration — a change
/// that drops one of them puts the state back where it was misread.
///
/// Not inside a button on purpose: `ImageRenderer` draws an SF Symbol in a
/// borderless button as a placeholder, and the gallery would then have to
/// list this state as unfaithful.
struct TestFlightUnboundedMark: View {
    var reason: TestFlightUnboundedReason = .storeSilent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(reason == .incompatibleBuild ? Color.orange : Color.secondary)
            .background(Circle().fill(.background).padding(1))
    }

    private var symbol: String {
        switch reason {
        case .checkingOff: return "slash.circle.fill"
        case .incompatibleBuild: return "exclamationmark.triangle.fill"
        case .noFullDiskAccess, .storeSilent: return "questionmark.circle.fill"
        }
    }
}

extension View {
    /// Mute a TestFlight row's icon when nothing is checking it — the other half of
    /// `TestFlightUnboundedMark`, applied to the mark's host rather than living
    /// inside it because it is the ICON that has to change, not the badge.
    ///
    /// Grayscale and half opacity: the same "this is switched off" idiom macOS uses
    /// for a disabled control, and a change big enough to read from across the row.
    /// Deliberately not applied to the other reasons — those rows ARE being
    /// checked, and dimming them would say the opposite of what is true.
    @ViewBuilder func dimmedWhenOff(_ reason: TestFlightUnboundedReason) -> some View {
        if reason == .checkingOff {
            self.grayscale(1).opacity(0.5)
        } else {
            self
        }
    }
}

extension TestFlightUnboundedReason {
    /// The row's own tooltip — the whole sentence, since a pointer never gets the
    /// tip that a tap opens. Three whole sentences rather than one assembled from
    /// parts, so each is a key the catalog carries and can be translated as a
    /// sentence.
    ///
    /// A `String(localized:)` rather than a `Text`: the gallery's tooltip check
    /// reflects the view tree for the string a `.help` carries, and this is the one
    /// `.help` in the app whose text is computed rather than written at the call
    /// site (`main.swift`'s `collectHelpTexts`).
    var rowHelp: String {
        switch self {
        case .checkingOff:
            return String(localized: "TestFlight checking is off, so DuoUpdater can’t say whether this beta is current")
        case .noFullDiskAccess:
            return String(localized: "DuoUpdater has no Full Disk Access to read the builds TestFlight offers you, so it can’t say whether this beta is current")
        case .storeSilent:
            return String(localized: "TestFlight hasn’t confirmed this Mac’s latest installable beta build, so we can’t say whether it’s current")
        case .incompatibleBuild:
            return String(localized: "TestFlight’s latest beta build can’t be installed on this Mac — click for details")
        }
    }
}

/// What tapping that mark opens, in both windows: why the row cannot say whether
/// the beta is current, and — when the reason is a missing Full Disk Access — the
/// way to grant it. Shared so the two windows cannot explain one state two ways.
/// A literal `Text` per case rather than a value built from parts, which could
/// resolve to `String` and skip localization.
///
/// The permission and checking-off reasons carry a way out, a different one each
/// time: a missing permission is granted, a switched-off setting is switched on.
/// Offering Grant… for the second would send the user to a permission that changes
/// nothing while the setting is off. `storeSilent` gets no button because there is
/// nothing to open — Refresh, which the sentence names, is already on screen.
struct TestFlightUnboundedTip: View {
    let reason: TestFlightUnboundedReason
    let grant: () -> Void
    var openSetting: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    private var fullDiskAccessMissing: Bool { reason == .noFullDiskAccess }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                switch reason {
                case .checkingOff:
                    Text("DuoUpdater isn’t checking TestFlight betas. Turn it on in Settings → General to see whether this beta is current.")
                case .noFullDiskAccess:
                    Text("Without Full Disk Access, DuoUpdater can’t read the builds TestFlight offers you, so it can’t say whether this beta is current.")
                case .storeSilent:
                    Text("TestFlight hasn’t confirmed the latest beta build available for this Mac. Refreshing asks TestFlight to check.")
                case .incompatibleBuild:
                    Text("TestFlight says this beta’s latest build isn’t compatible with this Mac.")
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            // Trailing, where macOS puts the action in a dialog or popover.
            if fullDiskAccessMissing {
                HStack {
                    Spacer()
                    Button("Grant…") {
                        dismiss()
                        grant()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else if reason == .checkingOff {
                HStack {
                    Spacer()
                    Button("Settings…") {
                        dismiss()
                        openSetting()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
    }
}

/// The name-line mark for a row whose answer may be missing something only Full
/// Disk Access could read (`AppListModel.fullDiskAccessNeedsAffecting`). Draws
/// nothing when there is no such read. Tapping it explains which read and offers
/// the grant; a tap rather than a Button for the same reason as
/// `TestFlightUnboundedMark`.
struct FullDiskAccessMark: View {
    let needs: [FullDiskAccessNeed]
    let grant: () -> Void
    var size: CGFloat = 11

    @State private var showTip = false

    /// The width it claims on the name line, for rows that budget their width
    /// before layout (the same job as `ChannelTag.measuredWidth`). Matches the
    /// `.frame` in `body`.
    static func width(size: CGFloat = 11) -> CGFloat { size + 2 }

    var body: some View {
        if !needs.isEmpty {
            Image(systemName: "lock.circle")
                .font(.system(size: size))
                .foregroundStyle(.secondary)
                .frame(width: Self.width(size: size))
                .contentShape(Rectangle())
                .onTapGesture { showTip = true }
                .help("Checked without Full Disk Access — click for why")
                .accessibilityLabel("Full Disk Access needed")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { showTip = true }
                .popover(isPresented: $showTip, arrowEdge: .bottom) {
                    FullDiskAccessTip(needs: needs, grant: grant)
                }
        }
    }
}

/// What that mark opens: one sentence per read turned away, and the grant.
struct FullDiskAccessTip: View {
    let needs: [FullDiskAccessNeed]
    let grant: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(needs, id: \.self) { need in
                Self.reason(need)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Grant…") {
                    dismiss()
                    grant()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
    }

    /// A switch, so a read added to `FullDiskAccessNeed` cannot reach this tip
    /// without saying what the missing grant costs.
    @ViewBuilder
    static func reason(_ need: FullDiskAccessNeed) -> some View {
        switch need {
        case .testFlight:
            Text("Without Full Disk Access, DuoUpdater can’t read the builds TestFlight offers you, so it can’t say whether this beta is current.")
        case .clashMiChannel:
            Text("Without Full Disk Access, DuoUpdater can’t see whether you chose prereleases in Clash Mi, so only its stable releases are offered.")
        case .cotEditorChannel:
            Text("Without Full Disk Access, DuoUpdater can’t see whether you chose prereleases in CotEditor, so only its stable releases are offered.")
        case .openScreenSharingChannel:
            Text("Without Full Disk Access, DuoUpdater can’t see whether you chose the nightly track in Open Screen Sharing, so only its stable releases are offered.")
        }
    }
}

/// Both windows watch one handoff. Closing a popover cannot cancel Sogou.
@MainActor @Observable
final class SogouHandoff {
    typealias Report = @MainActor @Sendable (SogouNativeUpdate.Progress) -> Void
    static let shared = SogouHandoff(available: { await $0.available() },
                                      perform: { try await $0.perform(progress: $1) })
    let available: (SogouNativeUpdate) async -> Bool
    private let perform: (SogouNativeUpdate, @escaping Report) async throws -> Bool

    init(available: @escaping (SogouNativeUpdate) async -> Bool,
         perform: @escaping (SogouNativeUpdate, @escaping Report) async throws -> Bool) {
        self.available = available
        self.perform = perform
    }

    private(set) var progress: SogouNativeUpdate.Progress?
    private(set) var failed: SogouNativeUpdate?

    func start(_ offer: SogouNativeUpdate, refresh: @escaping () -> Void) {
        guard progress == nil, failed != offer else { return }
        progress = .waiting
        Task {
            let completed = try? await perform(offer) { self.progress = $0 }
            progress = nil
            if completed == true { refresh() } else { failed = offer }
        }
    }
}

struct SogouUpdateButton<Manual: View>: View {
    let offer: SogouNativeUpdate
    let name: String
    let refresh: () -> Void
    @ViewBuilder let manual: () -> Manual
    @State private var verified: SogouNativeUpdate?
    @Environment(\.sogouHandoff) private var session
    private var handoff: SogouHandoff { session ?? .shared }

    var body: some View {
        Group {
            if let progress = handoff.progress {
                switch progress {
                case .downloading(let fraction):
                    let percent = Int(fraction * 100)
                    Text(verbatim: "\(percent)%").monospacedDigit()
                        .help("Downloading \(name) — \(percent)%")
                case .waiting:
                    ProgressView().controlSize(.small)
                case .installing:
                    ProgressView().controlSize(.small).help("Installing — can’t cancel now")
                }
            } else if verified == offer && handoff.failed != offer {
                Button("Update") { handoff.start(offer, refresh: refresh) }
                    .buttonStyle(.bordered)
                    .help("Open \(name)’s built-in updater (it updates itself)")
            } else {
                manual()
            }
        }
        .task(id: offer) {
            let available = await handoff.available(offer)
            if !Task.isCancelled { verified = available ? offer : nil }
        }
    }
}

extension EnvironmentValues {
    @Entry var sogouHandoff: SogouHandoff?
}
