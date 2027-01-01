import SwiftUI
import QuartzCore
import AppKit
import DuoUpdaterCore

@main
struct DuoUpdaterApp: App {
    @State private var model = AppListModel()
    /// For `applicationShouldTerminate`: a quit waits for installs in flight
    /// (`QuitCoordinator`).
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(model: model)
                .modifier(MenuBarWindowHeight())
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        // First-run onboarding: grant the permissions DuoUpdater needs up front
        // instead of discovering them mid-update. Auto-opened once by `MenuBarLabel`;
        // re-openable from Settings → Permissions → "Run Setup Again…".
        Window("Welcome to DuoUpdater", id: WelcomeView.windowID) {
            WelcomeView(model: model)
        }
        .defaultSize(width: 560, height: 790)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)  // chromeless, setup-assistant feel

        // The unified workbench — opened from the popover, lives on its own so it
        // survives the popover dismissing. Holds release notes and Settings (via a
        // toolbar gear); download traffic moved to its own window. Shares the model.
        Window("DuoUpdater", id: WorkbenchWindowView.windowID) {
            WorkbenchWindowView(model: model)
        }
        .defaultSize(width: 900, height: 600)
        .windowResizability(.contentMinSize)

        // Settings as a *regular* Window, not a `Settings` scene: that specialized
        // scene injects its own centered-title chrome, which collides with a
        // NavigationSplitView (traffic lights overlapping the sidebar, oversized
        // top padding). A plain Window hosts the split view cleanly — same as the
        // workbench. Binds to the same Preferences the model reads on every check.
        Window("Settings", id: SettingsView.windowID) {
            SettingsView(prefs: model.prefs, model: model)
        }
        .defaultSize(width: 680, height: 460)
        .windowResizability(.contentMinSize)

        // The release log — a global, chronological feed of every release the
        // tracked apps have shipped, accumulated over time from the version
        // checks. On its own window so it survives the popover dismissing.
        Window("Release Log", id: ReleaseLogView.windowID) {
            ReleaseLogView(model: model)
        }
        .defaultSize(width: 520, height: 620)
        .windowResizability(.contentMinSize)

        // The download ledger — how much bandwidth updating this machine has cost,
        // by app and by month. Aggregate data, so it gets its own window next to
        // the Release Log rather than living inside the app-centric workbench.
        Window("Network", id: NetworkWindowView.windowID) {
            NetworkWindowView(model: model)
        }
        // Wide by default: the header is a four-column stat strip and every row
        // carries a name, a proportion bar, and three right-aligned figures — at
        // the old 720pt the bar had no room to read as a bar. Tall for the same
        // reason the list exists: seeing the ranking means seeing many rows at once.
        // Kept under 800pt high so it still opens whole on a 1280x800 display.
        .defaultSize(width: 1000, height: 780)
        .windowResizability(.contentMinSize)

        // The report for one failed update, opened from a row's "Report this
        // problem…" or from Diagnostics. Its own window so the popover can go away.
        Window("Report a Problem", id: FailureReportView.windowID) {
            FailureReportView(model: model)
        }
        .defaultSize(width: 600, height: 480)
        .windowResizability(.contentMinSize)

        // DuoUpdater's own release notes. Its own window, like the Release Log,
        // so it survives the popover dismissing — you open it from the menu and
        // then the menu goes away.
        Window("What's New", id: SelfChangelogView.windowID) {
            SelfChangelogView(model: model)
        }
        // A two-line version history beside a bounded reading column.
        .defaultSize(width: 960, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            // Restore the ⌘, "Settings…" app-menu item now that there's no Settings
            // scene to provide it automatically.
            SettingsCommand(model: model)
        }
    }
}

extension EnvironmentValues {
    @Entry var appFilterMenu: MenuBarWindowHeight.Anchor?
}

/// SwiftUI can display a changed list one commit before MenuBarExtra resizes
/// its window. Resize the menu in the same layout pass, anchored at the top.
/// Only attach this to the menu bar scene, never to a resizable app window.
struct MenuBarWindowHeight: ViewModifier {
    @State private var anchor = Anchor()

    @MainActor @Observable final class Anchor {
        @ObservationIgnored weak var view: NSView?

        // These values exist only during the button action. They let the
        // picker and menu draw without waiting for a workbench sidebar to
        // rebuild. Refreshes and the next click always use the model.
        private(set) var pickerSelection: Set<AppFacet>?
        private(set) var selection: Set<AppFacet>?

        func fitSelection(_ filters: Set<AppFacet>) {
            guard let window = view?.window else { return }
            defer {
                pickerSelection = nil
                selection = nil
            }
            pickerSelection = filters
            CATransaction.flush()

            // Fit every click before returning, including queued clicks
            // which could otherwise share a single change of height.
            selection = filters
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
    }

    func body(content: Content) -> some View {
        content
            .background { Reader(anchor: anchor) }
            .environment(\.appFilterMenu, anchor)
    }

    private struct Reader: NSViewRepresentable {
        let anchor: Anchor

        func makeNSView(context: Context) -> SizingView {
            let view = SizingView()
            anchor.view = view
            return view
        }

        func updateNSView(_ view: SizingView, context: Context) {}
    }

    private final class SizingView: NSView {
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            guard let window, window.isVisible, size.height > 0 else { return }
            var frame = window.frame
            let height = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).height
            guard frame.height != height else { return }
            frame.origin.y = frame.maxY - height
            frame.size.height = height
            window.setFrame(frame, display: false, animate: false)
        }
    }
}

/// The menu-bar status icon, and the one launch-time hook a menu-bar app reliably
/// gets: the label View renders as soon as the status item appears (before any popover
/// opens), so its `.task` is where we trigger first-run onboarding.
private struct MenuBarLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Held here so the notification observers outlive the `.task` that starts them.
    @State private var backupVolumeWatcher = BackupVolumeWatcher()

    @Bindable var model: AppListModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some View {
        let badgeCount = model.badgeCount
        Group {
            if model.prefs.animateMenuBarIcon && !reduceMotion && model.listActivity.isRoundInFlight {
                CheckingMenuBarIcon()
            } else if badgeCount > 0 {
                MenuBarBadgeIcon.image(count: badgeCount)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
        }
        .task {
            // Runs once at launch. Show onboarding only the first time, then never
            // again (the user can re-open it from Settings).
            // Before the badge: with the Dock icon hidden there is no tile to
            // badge, and `sync` checks the policy this sets.
            DockIcon.apply(hidden: model.prefs.hideDockIcon)
            AppDockBadge.syncSoon(count: model.badgeCount)
            WindowSpaces.followActiveSpace()
            // Start moving backups when the backup disk shows up, and get out of
            // the way when it is about to leave. Also drains anything a previous
            // run left owed — the common case being backups taken while the disk
            // was elsewhere.
            backupVolumeWatcher.start()
            // Restore before first use, per AppleDeveloperSession's contract —
            // WebKit drops the session-only cookies (myacinfo) on quit, so this
            // is what makes "signed in yesterday" still true today. Saving back
            // happens after sign-in completes and after each finished download
            // (see AppleDeveloperSession/WebKitXcodeDownloader) — not here at
            // termination, since there is no delegate hook to hold the process
            // open for that async work, and those two sites already cover every
            // moment the session actually changes.
            Task { await AppleDeveloperSession.shared.restore() }
            if model.prefs.backupDestination.kind == .external {
                Task { await model.syncBackupsNow() }
            }
            if let front = SilentSelfUpdateRelaunch.consume() { handTheFrontBack(to: front) }
            // What "a safe moment to replace ourselves" means, for the silent
            // self-update path.
            AppUpdater.shared.setIdleProbe { [weak model] in
                guard let model else { return false }
                // Nothing of ours may be in flight: a scan, a check, any install,
                // an app still waiting to be relaunched, Homebrew, a CLI tool, an
                // Xcode install. Quitting through one of those is the interruption
                // this gate exists to prevent — and the quit guard would answer it
                // with a dialog nobody asked for. Same list the guard reads.
                guard QuitGuard.selfUpdateMayInstall(
                    listIdle: model.canRefresh, work: model.quitGuardWork)
                else { return false }
                // Open windows do NOT block: macOS restores them across the quit and
                // relaunch on its own — measured, with nothing of ours involved, so
                // a hand-written restore would only duplicate it (and the version
                // that tried stole ~9 seconds of focus putting windows back).
                // Being *looked at* does block: if we are frontmost, wait for the
                // keyboard and mouse to go quiet so the window is never pulled out
                // from under a click. In the background there is nothing to
                // interrupt and no such wait.
                guard NSApp.isActive else { return true }
                let idleSeconds = CGEventSource.secondsSinceLastEventType(
                    .combinedSessionState, eventType: .init(rawValue: ~0)!)
                return idleSeconds >= 60
            }
            // What a quit must wait for — installs, relaunches, Homebrew, CLI
            // tools, Xcode (`QuitCoordinator`).
            QuitCoordinator.shared.model = model
            if hasCompletedOnboarding {
                AppUpdater.shared.start()
                return
            }
            openWindow(id: WelcomeView.windowID)
            model.surfaceWindow(sceneID: WelcomeView.windowID)
        }
        .onChange(of: badgeCount) { _, count in
            AppDockBadge.sync(count: count)
            AppDockBadge.syncSoon(count: count)
        }
    }

    /// Step back out of the way after a silent self-update relaunched us. Repeated
    /// rather than checked once, because the activation arrives late: macOS restores
    /// the window a beat after launch, so a single `isActive` test here reads false
    /// and does nothing — which is exactly how the app ended up sitting frontmost
    /// for over a minute after an update nobody asked for.
    private func handTheFrontBack(to bundleID: String) {
        Log.app.info("self-update: relaunched by a silent update — handing the front back to \(bundleID, privacy: .public)")
        Task { @MainActor in
            // Retried rather than done once: macOS restores our window a beat after
            // launch and that restore activates us, so a single attempt here can
            // land before the thing it is meant to undo. Stops as soon as we are no
            // longer in front.
            for delay in [0.1, 0.4, 1.0, 2.0, 3.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard NSApp.isActive else { return }
                NSRunningApplication
                    .runningApplications(withBundleIdentifier: bundleID)
                    .first?
                    .activate()
            }
        }
    }
}

/// The app-menu "Settings…" command (⌘,), pointing at our Window-based settings.
private struct SettingsCommand: Commands {
    let model: AppListModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: SettingsView.windowID)
                model.surfaceWindow(sceneID: SettingsView.windowID)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for DuoUpdater Updates…") {
                AppUpdater.shared.checkForUpdates()
            }
            .disabled(!AppUpdater.shared.canCheckForUpdates)
        }
    }
}

/// Makes our `Window` scenes come to the Space the user is on instead of taking
/// the user to theirs. Reported from use: open Settings on one Space, ⌘W, open it
/// again from another — the screen switched back to the first Space. That the
/// reopened window is the same NSWindow, still tied to its old Space, is inferred
/// from that behavior, not traced. `.moveToActiveSpace` is Apple's documented
/// answer: "When the window becomes active, move it to the active space instead of
/// switching spaces" (developer.apple.com, NSWindow.CollectionBehavior).
@MainActor
private enum WindowSpaces {
    /// The scene ids of every `Window` in `DuoUpdaterApp`. Matched the same way as
    /// `AppListModel.surfaceWindow`: the identifier rawValue embeds the scene id.
    private static let sceneIDs = [
        WelcomeView.windowID, WorkbenchWindowView.windowID, SettingsView.windowID,
        ReleaseLogView.windowID, NetworkWindowView.windowID, SelfChangelogView.windowID,
        FailureReportView.windowID,
    ]
    private static var observer: NSObjectProtocol?

    /// Tags each scene window the first time it becomes key — which is also when it
    /// is first shown, on the Space the user is on — so every later open follows them.
    static func followActiveSpace() {
        guard observer == nil else { return }
        NSApp.windows.forEach(apply)
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { apply(window) }
        }
    }

    private static func apply(_ window: NSWindow) {
        guard let id = window.identifier?.rawValue,
              sceneIDs.contains(where: { id.contains($0) }),
              // Mutually exclusive with `.moveToActiveSpace`: measured on macOS 27, setting
              // both throws NSInternalInconsistencyException from setCollectionBehavior.
              !window.collectionBehavior.contains(.canJoinAllSpaces)
        else { return }
        window.collectionBehavior.insert(.moveToActiveSpace)
    }
}

private struct CheckingMenuBarIcon: View {
    @State private var frame = 0
    private static let frames = (0..<24).map { makeFrame($0) }

    var body: some View {
        Image(nsImage: Self.frames[frame])
            .accessibilityLabel("DuoUpdater")
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(125)) }
                    catch { return }
                    frame = (frame + 1) % Self.frames.count
                }
            }
    }

    private static func makeFrame(_ index: Int) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let symbol = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)!
        let result = NSImage(size: size, flipped: false) { _ in
            let transform = NSAffineTransform()
            transform.translateX(by: 9, yBy: 9)
            transform.rotate(byDegrees: CGFloat(-index * 15))
            transform.concat()
            symbol.draw(in: NSRect(x: -8, y: -7, width: 16, height: 14))
            return true
        }
        result.isTemplate = true
        return result
    }
}
