import AppKit
import Foundation

/// Quits the running instance(s) of an installed app and relaunches it once
/// they've actually exited — the mechanism behind the menu-bar app's "Restart"
/// action, so an in-place update takes effect without the user quitting and
/// reopening by hand.
///
/// Pulled out of `AppListModel` so `duo restart` can offer the same action
/// without re-implementing its several hard-won details, each documented on the
/// method that encodes it. What stays with the caller: any UI-facing state
/// (a spinner while it's in flight, a badge that clears once it's done) and
/// deciding *whether* a restart is warranted — this only ever does the quit,
/// wait, relaunch.
public enum AppRestarter {

    /// What happened when `restart(_:)` tried to bring an app back up.
    public enum Outcome: Sendable, Equatable {
        /// The app has no `CFBundleIdentifier`, so there is nothing reliable to
        /// match running instances against. Nothing was attempted.
        case noBundleID
        /// No running instance was found — there was nothing to quit or relaunch.
        case notRunning
        /// Quit was requested but the app never actually exited within the
        /// timeout — a save prompt, or an app that keeps running in the menu
        /// bar; what it had on screen then tells them apart (`QuitHoldup`).
        /// Nil when no quit was sent. Left running, untouched.
        case stillRunning(StagedRelaunch.QuitHoldup?)
        /// An instance had not finished launching and owned no window — held
        /// at macOS's first-open prompt, likely (`OpenConfirmationHold`).
        /// Nothing was quit: decided before the quit request, not after the wait.
        case awaitingOpenConfirmation
        /// The app itself was running (whether or not anything was nested inside
        /// it), got quit, and we tried to bring it back. `true` if that relaunch
        /// succeeded. Reached only when `main` was non-empty — see `nestedOnly`
        /// for the case where the app itself was never running at all.
        case relaunched(Bool)
        /// The app itself was **not** running — nothing of its own was stale —
        /// but a nested app inside it (Surge's Dashboard, say) was still up,
        /// stranded on the bundle we'd moved aside, so that alone got quit and
        /// relaunched. The app itself is deliberately never started here:
        /// starting something the user had closed is not what a restart is for.
        /// `true` if every nested app that had to come back did — a nested app
        /// skipped because it was already back (its parent reopened it itself)
        /// counts as back.
        case nestedOnly(relaunched: Bool)
    }

    /// Quit every running instance of `app` and relaunch it once they've all
    /// exited. Only a total no-op (`.notRunning`) if *nothing* is running —
    /// neither the app itself nor anything nested inside it. An app that isn't
    /// running while something nested in it still is gets that nested app quit
    /// and relaunched same as always (`.nestedOnly`); the app itself is simply
    /// never one of the things put back.
    ///
    /// Graceful only: quits are `terminate()`, which honours save prompts, never
    /// a force-kill. An app that puts up such a prompt and won't exit is left
    /// running (`.stillRunning`) rather than losing unsaved work.
    @discardableResult
    public static func restart(_ app: InstalledApp) async -> Outcome {
        guard app.bundleID != nil else { return .noBundleID }
        let main = runningInstances(of: app)
        // Apps nested inside this one count as instances of it. They are separate
        // macOS apps with their own bundle ids, not child processes the parent's
        // lifetime governs, so nothing terminates them when the parent quits and
        // macOS does not tear them down either. Left running across the swap they
        // keep executing the pre-swap binary out of the bundle we moved aside —
        // Surge's Dashboard did exactly that, and then could not talk to the new
        // Surge it was no longer part of.
        let nested = nestedRunningInstances(of: app)
        let running = main + nested
        if let early = await preQuitOutcome(running, isHeld: { await OpenConfirmationHold.isHeld($0) }) {
            if early == .awaitingOpenConfirmation {
                Log.install.notice(
                    "app-restarter: \(app.name, privacy: .public) is held at macOS's first-open prompt (not finished launching, no window, quarantined, still so after the re-check) — not quitting it")
            }
            return early
        }
        // Sampled before the quit — once every instance is gone, so is the
        // answer — and decides whether the relaunch takes the foreground (see
        // `isFrontmost`).
        //
        // Judged per bundle, not over the union. `isFrontmost(running)` answers
        // "was any of these in front", which is the wrong question once nested apps
        // are in the set: a user working in Surge's Dashboard while Surge itself sat
        // buried would have had Surge shoved in front of them, and the Dashboard —
        // the window they actually had — brought back behind it.
        let frontmostPath = NSWorkspace.shared.frontmostApplication?.bundleURL
            .map { UpdatePolicy.runtimeBundlePath($0) }
        let parentPath = UpdatePolicy.runtimeBundlePath(app.path)
        // Captured before the quit, and normalized: a nested app already stranded
        // on a staged bundle reports the moved-aside path, and what we want to
        // relaunch is its live location.
        let nestedBundles = nested.compactMap(\.bundleURL)
            .map { URL(fileURLWithPath: UpdatePolicy.runtimeBundlePath($0)) }
        // From the first `terminate()` on, the restart runs to its end
        // (`InstallCommit`): a quit with no relaunch behind it would leave the
        // user without the app, and the wait below is a `try?` sleep that a
        // cancel would turn into a spin. A caller cancelled before this point
        // has quit nothing — the app is left running, untouched, which is what
        // `.stillRunning` says.
        let outcome = try? await InstallCommit.run("restart") {
            await quitAndRelaunch(
                app, main: main, running: running, frontmostPath: frontmostPath,
                parentPath: parentPath, nestedBundles: nestedBundles)
        }
        return outcome ?? .stillRunning(nil)
    }

    /// What `quitForUpdate` left behind.
    public enum QuitForUpdateOutcome: Sendable, Equatable {
        /// Cancelled during preflight, before asking any app to quit.
        case cancelled
        case notRunning
        /// Held at macOS's first-open prompt; nothing was sent.
        case awaitingOpenConfirmation
        /// A quit was sent and the app is still up — most likely a save prompt.
        case stillRunning
        /// Everything quit. `nestedBundles` are the nested apps to reopen with it.
        case quit(nestedBundles: [URL])
    }

    /// The quit half of `restart`, for an unattended update that installs while
    /// the app is closed and then reopens it (`reopenAfterUpdate`). Graceful only,
    /// with the same ~30 s wait. Once the first quit is sent the wait runs to the
    /// end even if the caller is cancelled, so the caller always learns whether
    /// the app is down and has to be reopened.
    public static func quitForUpdate(_ app: InstalledApp) async -> QuitForUpdateOutcome {
        guard app.bundleID != nil else { return .stillRunning }
        let running = runningInstances(of: app) + nestedRunningInstances(of: app)
        if let early = await preQuitOutcome(running, isHeld: { await OpenConfirmationHold.isHeld($0) }) {
            return early == .notRunning ? .notRunning : .awaitingOpenConfirmation
        }
        let nestedBundles = nestedRunningBundles(of: app)
        let pids = running.map(\.processIdentifier)
        // Serialize the first quit with the GUI’s stop action. Preflight can
        // suspend; after a quit is sent the caller must find out what to reopen.
        let sent = await MainActor.run {
            guard !Task.isCancelled else { return false }
            for pid in pids { NSRunningApplication(processIdentifier: pid)?.terminate() }
            return true
        }
        guard sent else { return .cancelled }
        let quit = await Task {
            for _ in 0..<150 {
                if allRunningInstances(of: app).isEmpty { break }
                // cancel-ok: an unstructured task nobody cancels, capped at 150 passes
                try? await Task.sleep(for: .milliseconds(200))
            }
            return allRunningInstances(of: app).isEmpty
        }.value
        guard quit else {
            Log.install.notice("app-restarter: \(app.name, privacy: .public) did not quit for an automatic update — left running")
            return .stillRunning
        }
        await awaitBundleProcessesGone(app)
        return .quit(nestedBundles: nestedBundles)
    }

    /// The bundles of the nested apps running inside `app` now, as `quitForUpdate`
    /// records them for the reopen.
    public static func nestedRunningBundles(of app: InstalledApp) -> [URL] {
        nestedRunningInstances(of: app).compactMap(\.bundleURL)
            .map { URL(fileURLWithPath: UpdatePolicy.runtimeBundlePath($0)) }
    }

    /// Reopen nested apps that a quit closed while their parent stayed up (it
    /// answered the quit with a save prompt). Those already running are left alone.
    public static func reopenQuitNestedApps(_ bundles: [URL]) async {
        _ = await reopenNestedApps(bundles, frontmostPath: nil)
    }

    /// Reopen an app `quitForUpdate` closed, in the background, with retries for
    /// a bundle that may still be settling. Unstructured, so a cancelled caller
    /// still puts the app back. `hides` puts back an app that was hidden (⌘H, or
    /// opened hidden at login) without its windows.
    @discardableResult
    public static func reopenAfterUpdate(_ app: InstalledApp, nestedBundles: [URL], hides: Bool = false) async -> Bool {
        await Task {
            let back = await relaunchAfterSwap(app, activates: false, hides: hides)
            _ = await reopenNestedApps(nestedBundles, frontmostPath: nil)
            return back
        }.value
    }

    /// `restart`'s answer before anything is quit, or nil to go on to the quit.
    /// Generic so a test can drive it without a live process.
    ///
    /// Held at macOS's first-open prompt (`OpenConfirmationHold`), an app would
    /// not answer the quit, and the ~30 s wait would end as `.stillRunning` —
    /// "likely a save prompt", which it is not. Asked before the quit rather
    /// than when the wait ends, so no quit is ever sent to it: whether one sent
    /// to a held app is dropped or delivered once the user clicks Open is not
    /// known (UNVERIFIED), and the second would close the app the user had just
    /// agreed to open. Over every instance, nested apps included: the quit would
    /// reach each of them. Anything not held goes on exactly as before.
    static func preQuitOutcome<Instance>(
        _ running: [Instance], isHeld: ([Instance]) async -> Bool
    ) async -> Outcome? {
        guard !running.isEmpty else { return .notRunning }
        return await isHeld(running) ? .awaitingOpenConfirmation : nil
    }

    /// `restart` from the quit on — its commit (`InstallCommit`).
    private static func quitAndRelaunch(
        _ app: InstalledApp, main: [NSRunningApplication], running: [NSRunningApplication],
        frontmostPath: String?, parentPath: String, nestedBundles: [URL]
    ) async -> Outcome {
        for instance in running { instance.terminate() }
        // Wait up to ~30s for a graceful quit. A heavy app (large workspace) can
        // take well over the old 6s to actually exit; bailing early would leave
        // it terminated-but-not-relaunched. The only case given up on is a
        // genuine hang/save-prompt, where the app stays *up* (never stranded down).
        for _ in 0..<150 {
            if allRunningInstances(of: app).isEmpty { break }
            // cancel-ok: runs inside InstallCommit.run ("restart"), whose body no cancel reaches
            try? await Task.sleep(for: .milliseconds(200))
        }
        let left = allRunningInstances(of: app)
        guard left.isEmpty else {
            let holdup = StagedRelaunch.QuitHoldup(
                windows: StagedRelaunch.onScreenWindows(pids: Set(left.map(\.processIdentifier))))
            Log.install.error(
                "app-restarter: \(app.name, privacy: .public) won't quit (\(String(describing: holdup), privacy: .public)) — leaving it running")
            return .stillRunning(holdup)
        }
        // Only if it was running. Without this the emptiness guard above — which
        // now passes on a nested app alone — would *start* an app the user had
        // closed: quit Surge, leave its Dashboard up, and a relaunch would open
        // Surge. Nothing of a parent that is not running is stale, so there is
        // nothing for us to put back.
        if main.isEmpty {
            // Put back the nested apps that were open. `nestedBundles` can't be
            // empty here: `running` (= main + nested) was non-empty and main is,
            // so something in `nested` was — and `nested.compactMap(\.bundleURL)`
            // can't drop it, because `nestedRunningInstances(of:)` only ever
            // admits instances with a non-nil `.app` `bundleURL` in the first
            // place (`isNestedInside` requires one to test containment;
            // `isStandaloneNestedApp` requires `bundleURL?.pathExtension == "app"`).
            // So `nestedBundles.count == nested.count` always, and it's non-empty
            // here too.
            let results = await reopenNestedApps(nestedBundles, frontmostPath: frontmostPath)
            let relaunched = allNestedBack(results)
            Log.install.info(
                "app-restarter: \(app.name, privacy: .public) was not running itself — only its nested app(s) needed clearing (nested relaunched=\(relaunched, privacy: .public))")
            return .nestedOnly(relaunched: relaunched)
        }
        let relaunched = await launchApp(app.path, activates: frontmostPath == parentPath)
        Log.install.info(
            "app-restarter: \(app.name, privacy: .public) relaunched=\(relaunched, privacy: .public)")
        // Put back the nested apps that were open, after the parent — several only
        // make sense once it is up. Skipped (inside `reopenNestedApps`) when the
        // parent has already reopened one itself, which is common and would
        // otherwise be a second launch of an app that is now running.
        //
        // Result discarded on purpose, not an oversight: `.relaunched`'s Bool
        // answers only for the parent. Folding a nested miss in here would report
        // `false` for a parent that came back fine and swallow a correct "Now
        // running X" notification — one of the wrong fixes issue #72 called out.
        // Each nested app's own outcome is already reported by its own log line
        // inside `reopenNestedApps`.
        _ = await reopenNestedApps(nestedBundles, frontmostPath: frontmostPath)
        return .relaunched(relaunched)
    }

    /// Relaunch each nested app that was quit alongside its parent, skipping any
    /// the parent already brought back itself. One result per bundle, in order —
    /// `true` for a launch that succeeded and for one skipped because it was
    /// already back.
    private static func reopenNestedApps(_ bundles: [URL], frontmostPath: String?) async -> [Bool] {
        var results: [Bool] = []
        for bundle in bundles {
            let target = UpdatePolicy.runtimeBundlePath(bundle)
            let alreadyBack = NSWorkspace.shared.runningApplications.contains {
                matchesBundlePath($0.bundleURL, target: target)
            }
            guard !alreadyBack else {
                Log.install.debug(
                    "app-restarter: \(bundle.lastPathComponent, privacy: .public) already reopened by its parent")
                results.append(true)
                continue
            }
            let back = await launchApp(bundle, activates: frontmostPath == target)
            Log.install.info(
                "app-restarter: nested \(bundle.lastPathComponent, privacy: .public) relaunched=\(back, privacy: .public)")
            results.append(back)
        }
        return results
    }

    /// Whether every nested app we tried to bring back is back. Split out as the
    /// pure half of the `main.isEmpty` branch above — the only piece of that path
    /// testable without a live `NSWorkspace`.
    static func allNestedBack(_ results: [Bool]) -> Bool {
        results.allSatisfy { $0 }
    }

    /// Every live process belonging to this bundle — the app itself and anything
    /// nested inside it. The set the quit-wait has to watch: waiting only on the
    /// parent declared success while a nested app was still up, and the swap then
    /// moved the bundle out from under it.
    public static func allRunningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        runningInstances(of: app) + nestedRunningInstances(of: app)
    }

    /// Running apps whose bundle lives *inside* `app`'s bundle.
    ///
    /// Found by asking what is running rather than by walking the bundle on disk,
    /// so it holds at any nesting depth and still finds a process whose bundle has
    /// already been moved aside by a swap (`runtimeBundlePath` maps that back).
    /// Neither filter in `runningInstances(of:)` can see these: a nested app has
    /// its own bundle id, so it is never in the parent's candidate set, and its
    /// path is a child of the target rather than equal to it.
    public static func nestedRunningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        let target = UpdatePolicy.runtimeBundlePath(app.path)
        return NSWorkspace.shared.runningApplications.filter {
            isNestedInside($0.bundleURL, target: target) && isStandaloneNestedApp($0)
        }
    }

    /// Whether a nested running process is a *standalone app* rather than a piece
    /// of machinery its parent owns.
    ///
    /// Being nested is not enough, and the first version of this got it wrong: a
    /// bare containment test also catches every Chromium renderer
    /// (`…/Frameworks/Claude Helper.app`, `Google Chrome Helper.app`), XPC services,
    /// `.appex` extensions and CEF servers. Terminating those is pointless — the
    /// parent starts and stops them — and launching one again afterwards is worse
    /// than pointless, since a renderer started on its own does nothing.
    ///
    /// The line is the activation policy. Measured across the 13 nested processes
    /// running on the development machine, exactly one was `.regular`: Surge's
    /// Dashboard, the only one with a UI of its own. Every helper, renderer, XPC
    /// service and extension was `.accessory` or `.prohibited`. That is not a
    /// coincidence of the sample — a component a parent manages has no reason to
    /// present itself to the user, and an app the user opened does.
    ///
    /// The cost is a nested *accessory* app — a menu-bar utility living inside
    /// another bundle — which this will not relaunch. That is the safe direction to
    /// be wrong in: missing one leaves the user to reopen it, while quitting a
    /// renderer mid-swap breaks the app we are updating.
    static func isStandaloneNestedApp(_ candidate: NSRunningApplication) -> Bool {
        guard candidate.bundleURL?.pathExtension == "app" else { return false }
        return candidate.activationPolicy == .regular
    }

    /// True when a running instance's bundle URL resolves — after normalising away
    /// DuoUpdater's staging names — to a path strictly *inside* `target`. Split out
    /// as the pure half of `nestedRunningInstances(of:)`, like `matchesBundlePath`.
    /// The trailing separator matters: without it a sibling named `Surge Beta.app`
    /// would read as nested inside `Surge.app`.
    static func isNestedInside(_ candidateBundleURL: URL?, target: String) -> Bool {
        guard let candidateBundleURL else { return false }
        let path = UpdatePolicy.runtimeBundlePath(candidateBundleURL)
        return path != target && path.hasPrefix(target + "/")
    }

    /// The running instances launched from *this exact .app*, not just any app
    /// sharing its bundle id. Channel siblings (Android Studio Preview/Stable,
    /// etc.) share one bundle id, so terminating "all with this bundle id" would
    /// also kill the sibling this call was never meant to touch — and the
    /// quit-wait in `restart(_:)` would never see the set empty (the sibling
    /// stays up), stranding the caller.
    ///
    /// The identifier query includes ids a `BundleIDMigration` pairs with this
    /// one: after a rename swap the bundle at this path is the new id while the
    /// process launched from it before the swap is still the old one (WorkBuddy
    /// CN, measured 2026-10-07: without it `duo restart` said "not running" with
    /// five processes up). The path filter below keeps that from reaching any
    /// other copy.
    public static func runningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        let target = UpdatePolicy.runtimeBundlePath(app.path)
        let candidates = app.bundleID.map {
            BundleIDMigration.relatedBundleIDs(of: $0).flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0)
            }
        } ?? NSWorkspace.shared.runningApplications
        // A wrapped iPhone/iPad app runs out of a per-launch shadow container, so
        // its `bundleURL` never resolves to the installed bundle and this filter
        // would drop every live instance (measured — see
        // `InstallEnvironment.runningBundleIDs`). The identifier query above has
        // already narrowed to this app, and a second copy of a store-installed
        // wrapped app is not a state that arises, so the path filter has nothing
        // left to disambiguate.
        guard !app.isiOSAppOnMac else { return candidates }
        return candidates.filter { matchesBundlePath($0.bundleURL, target: target) }
    }

    /// True when a running instance's bundle URL resolves — after normalising
    /// away DuoUpdater's own staging suffixes — to `target`, an on-disk bundle
    /// path already run through `UpdatePolicy.runtimeBundlePath`. Split out from
    /// `runningInstances(of:)` as the one piece of that filter that's pure
    /// enough to unit test without a live `NSRunningApplication`.
    static func matchesBundlePath(_ candidateBundleURL: URL?, target: String) -> Bool {
        guard let candidateBundleURL else { return false }
        return UpdatePolicy.runtimeBundlePath(candidateBundleURL) == target
    }

    /// Whether any process at all is running an executable from inside `bundle`
    /// — not just the LaunchServices-registered instances `runningInstances`
    /// sees. Chromium-based apps spawn their helpers (GPU, renderer, network)
    /// without LaunchServices: with Spotify up, `NSWorkspace` listed only its main
    /// process while `ps` showed six `Spotify Helper` processes (2026-09-14), so
    /// "no running instances" does not mean the bundle has gone quiet.
    public static func hasProcesses(insideBundle bundle: URL) -> Bool {
        let bundlePath = bundle.resolvingSymlinksInPath().path
        return runningExecutablePaths().contains { isExecutable($0, insideBundlePath: bundlePath) }
    }

    /// Before launching an app whose updater applies on launch: give the quit
    /// app's helper processes up to ~5 s to exit. Its main process leaving
    /// `runningInstances` is not the whole app — Spotify's Chromium helpers are
    /// invisible there and may still hold its profile while they tear down, and
    /// an old build launched into that can exit without applying anything. Both
    /// measured swaps were opened a minute or more after the quit, so this gap
    /// was never exercised; the cap keeps a helper that never exits from
    /// stalling the relaunch.
    public static func awaitBundleProcessesGone(_ app: InstalledApp) async {
        for _ in 0..<25 where hasProcesses(insideBundle: app.path) {
            // cancel-ok: loop capped at 25 passes (~5 s); a cancelled task finishes them, no spin
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Bring an app back up after its own updater (or App Store) swapped the
    /// bundle, retrying while the bundle may still be being rewritten.
    ///
    /// `launchApp` returns false when LaunchServices can't open the bundle — and a
    /// bundle mid-swap is exactly that. Every caller runs at the one moment
    /// nobody else is watching: the app is quit, the row's spinner is about to
    /// drop, and a failed launch means the user's app is simply gone. Re-checks
    /// `runningInstances` before each retry so an updater that *does* relaunch (or
    /// a user reopening the app) never gets a second copy.
    @discardableResult
    public static func relaunchAfterSwap(_ app: InstalledApp, activates: Bool, hides: Bool = false) async -> Bool {
        for attempt in 1...5 {
            if attempt > 1 {
                // cancel-ok: loop capped at 5 attempts; a cancelled task finishes them, no spin
                try? await Task.sleep(for: .seconds(2))
                guard runningInstances(of: app).isEmpty else { return true }
            }
            if await launchApp(app.path, activates: activates, hides: hides && !activates) { return true }
            Log.app.error("relaunch: \(app.name, privacy: .public) launch failed (attempt \(attempt, privacy: .public)/5) — bundle may still be mid-swap")
        }
        return false
    }

    /// The executable path of every process this user can see, read fresh from
    /// the kernel (`proc_listallpids` + `proc_pidpath`) — no LaunchServices
    /// snapshot, so it cannot be stale without a run loop the way
    /// `NSWorkspace.runningApplications` is.
    public static func runningExecutablePaths() -> [String] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(pids.withUnsafeMutableBytes {
            proc_listallpids($0.baseAddress, Int32($0.count))
        })
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var paths: [String] = []
        for pid in pids.prefix(min(count, capacity)) where pid > 0 {
            let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
            guard length > 0 else { continue }
            paths.append(String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return paths
    }

    /// The kernel's short name (`pbsi_comm`: the executable's file name, cut to
    /// 15 bytes) of every process whose executable path ``runningExecutablePaths()``
    /// cannot read, but which is still there to be asked — as raw bytes. The cut
    /// is by byte, not character, so it can end inside a multi-byte character,
    /// and decoding that as UTF-8 would turn the stray byte into U+FFFD and the
    /// name into one no executable begins with.
    ///
    /// `proc_pidpath` fails with ENOENT for a process whose executable file has
    /// since been deleted or replaced — an app updated, or put back, while it
    /// runs. Measured 2026-10-19: RustDesk's root `service` (started Oct 14)
    /// ran on after its file was replaced Oct 19, and of 975 processes 30 had
    /// no readable path, most of them stale `sourcekit-lsp` helpers. Such a
    /// process is still running out of the bundle it came from, as far as that
    /// bundle's files are concerned, and is invisible to a path match.
    public static func processNamesWithoutPath() -> [[UInt8]] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(pids.withUnsafeMutableBytes {
            proc_listallpids($0.baseAddress, Int32($0.count))
        })
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var names: [[UInt8]] = []
        for pid in pids.prefix(min(count, capacity)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) <= 0 else { continue }
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            // Gone since the listing, or a zombie: nothing left mapped.
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { continue }
            let name = withUnsafeBytes(of: info.pbsi_comm) { raw in
                Array(raw.prefix { $0 != 0 })
            }
            if !name.isEmpty { names.append(name) }
        }
        return names
    }

    /// Path-component containment, so `/Applications/Foo.app` does not claim
    /// `/Applications/Foo.app.old/…` or `/Applications/Foo.application/…`.
    static func isExecutable(_ executablePath: String, insideBundlePath bundlePath: String) -> Bool {
        let prefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
        return executablePath.hasPrefix(prefix)
    }

    /// Was one of these instances the app the user is actually looking at?
    ///
    /// Must be read *before* anything is quit — it decides whether the relaunch
    /// takes the foreground. An app the user had in front should come back in
    /// front, since that's their working context; an app that was buried must
    /// come back buried — an update is not a reason to shove a window in front
    /// of what someone is typing into.
    public static func isFrontmost(_ instances: [NSRunningApplication]) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return instances.contains { $0.processIdentifier == front.processIdentifier }
    }

    /// Launch an app bundle **without wedging the caller's isolation domain**.
    ///
    /// `NSWorkspace.open(_:)` is synchronous: it doesn't return until
    /// LaunchServices has actually launched the app. For a big bundle — worse,
    /// one just rewritten by its own updater, so nothing is in the page cache —
    /// that's hundreds of milliseconds to a few seconds blocked, during which (in
    /// the menu-bar app) every other row's button is dead and the pointer spins.
    /// `openApplication(at:configuration:)` does the same work off-main and
    /// suspends instead.
    ///
    /// `activates` decides whether the launched app takes the foreground. It
    /// defaults to true (matching `open(_:)`) for launches the caller explicitly
    /// asked for, but every restart-after-update path passes the app's pre-quit
    /// foreground state instead (see `isFrontmost`), so an app that was in the
    /// background comes back in the background.
    ///
    /// `hides` is the launch-time equivalent of ⌘H, and is only ever paired with
    /// `activates: false`. It matters for one caller — `TestFlightRefresh`, which
    /// starts an app the user did not ask for. Measured 2026-09-09 with
    /// `CGWindowListCopyWindowInfo`: launched with `activates: false` alone,
    /// TestFlight puts a real window on screen (layer 0, alpha 1, 1010×717) behind
    /// whatever the user is working in, visible the moment they open Mission
    /// Control. Adding this leaves zero windows on screen and the process still
    /// syncs. Measured harmless for an app that is already up: on both Macs, in
    /// both the background and the frontmost case, a hidden launch of a running
    /// TestFlight neither hid its window nor moved the focus.
    @discardableResult
    public static func launchApp(
        _ bundle: URL, activates: Bool = true, hides: Bool = false,
        timeout: Duration = launchTimeout
    ) async -> Bool {
        return await firstToFinish(timeout: timeout, fallback: false) {
            Log.install.error(
                "app-restarter: launch timed out: \(bundle.lastPathComponent, privacy: .public) — LaunchServices never came back")
        } operation: {
            // Built inside the operation, not captured: `OpenConfiguration` is a
            // non-Sendable class, and the operation has to cross an isolation
            // boundary to race the timer.
            let config = NSWorkspace.OpenConfiguration()
            config.activates = activates
            config.hides = hides
            do {
                _ = try await NSWorkspace.shared.openApplication(at: bundle, configuration: config)
                return true
            } catch {
                Log.install.error(
                    "app-restarter: launch failed: \(bundle.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
    }

    /// Start a **separate instance** of an app that we own, and hand back its pid.
    ///
    /// This exists for `TestFlightRefresh`, and it is what lets a refresh run with
    /// no visible trace at all. TestFlight only asks the server on a cold launch or
    /// on becoming active, and there is no way to make an *already running* app
    /// become active without giving it the menu bar — `activates` is documented as
    /// making the system "activate the app and bring it to the foreground", one
    /// sentence rather than two switches, and macOS 26 does not honour the private
    /// flag that used to suppress the window raise either. Measured 2026-09-10: a
    /// brief activation occupies the menu bar for `hold` + ~10ms and raises the
    /// app's window to the top **without putting it back**.
    ///
    /// A second instance sidesteps all of it. The cold launch carries its own
    /// become-active, that activation belongs to *our* process, and our process is
    /// hidden and never activated — so the user's instance and the user's
    /// foreground are both untouched. Measured across four trials on two Macs: the
    /// front process never became TestFlight (13,000+ samples at 6ms with a
    /// positive control), the store learned builds it did not have, and the store
    /// came through every check intact — `integrity_check`, foreign keys, duplicate
    /// rows, orphaned rows, row counts, and Core Data's own `Z_PRIMARYKEY` ledger
    /// against the real `MAX(Z_PK)`, which is where two processes allocating
    /// primary keys concurrently would show up.
    ///
    /// ⚠️ **The pid is the point.** The caller is expected to terminate what this
    /// starts. Ending the instance we started is the difference between this and
    /// the old cold-launch path, which left TestFlight running until macOS
    /// collected it — measured at 6–10 minutes, once 47.
    ///
    /// Returns nil when LaunchServices refuses or never comes back.
    public static func launchSeparateInstance(
        _ bundle: URL, timeout: Duration = launchTimeout
    ) async -> pid_t? {
        return await firstToFinish(timeout: timeout, fallback: nil) {
            Log.install.error(
                "app-restarter: separate-instance launch timed out: \(bundle.lastPathComponent, privacy: .public)")
        } operation: {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            config.createsNewApplicationInstance = true
            // Ours, not the user's: it must not appear in their recent items.
            config.addsToRecentItems = false
            do {
                let app = try await NSWorkspace.shared.openApplication(
                    at: bundle, configuration: config)
                // -1 means "no pid", not "pid minus one".
                let pid = app.processIdentifier
                return pid > 0 ? pid : nil
            } catch {
                Log.install.error(
                    "app-restarter: separate-instance launch failed: \(bundle.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    /// End an instance **we** started, by pid.
    ///
    /// By pid and never by bundle id: the user very likely has their own instance
    /// of the same app running, and a bundle-wide quit would take theirs with ours.
    /// Measured the hard way on 2026-09-10, when a harness that computed the pid
    /// wrongly killed the wrong one.
    ///
    /// `terminate()` rather than a signal, and it is enough: measured 2026-09-10
    /// with no other instance running, TestFlight returned `true` and was gone
    /// **within 0.5s**, leaving no process behind and the foreground untouched. So
    /// a refresh on a Mac where the user never opened TestFlight leaves none open —
    /// unlike the cold-launch path this replaces, which left one running until
    /// macOS collected it.
    ///
    /// ⚠️ There is no forced fallback. An app that declines to quit stays up, which
    /// is the right way round: this is someone else's app, and the alternative is
    /// killing a process that may be mid-write.
    ///
    /// ⚠️ **Not once the user has started using it.** With no instance of their own
    /// running, opening the app during the wait — a row's TestFlight button, the
    /// Dock — can land in ours, and quitting it then closes the window they are
    /// looking at, possibly mid-install. So an instance that shows any sign of use
    /// (`userAdoptedInstance`) is left running. Measured 2026-09-10 on macOS 27 and
    /// 26.6: an untouched instance read hidden, inactive and windowless from about
    /// 1s after launch to the end of an 8s wait (a refresh never ends one sooner
    /// than 6.5s), and a plain open of TestFlight while the user's own instance ran
    /// went to theirs and left ours hidden. The guarded case, by hand the same day
    /// on macOS 27 with no TestFlight of the user's own running: opening TestFlight
    /// during a refresh logged "leaving our instance … running — it is in use" and
    /// it stayed open, while an untouched refresh left no TestFlight process behind.
    public static func terminateOwnInstance(_ pid: pid_t) {
        guard pid > 0,
              let app = NSRunningApplication(processIdentifier: pid)
        else { return }
        if userAdoptedInstance(
            isHidden: app.isHidden, isActive: app.isActive,
            windowsOnScreen: windowsOnScreen(ownedBy: pid)) {
            Log.install.notice(
                "app-restarter: leaving our instance \(pid, privacy: .public) running — it is in use")
            return
        }
        app.terminate()
    }

    /// Whether an instance we started hidden has since been put to use. Any one
    /// sign is enough: leaving an instance up costs what the old cold-launch path
    /// always cost (macOS collects it), while quitting one in use costs the user
    /// their window.
    static func userAdoptedInstance(isHidden: Bool, isActive: Bool, windowsOnScreen: Int) -> Bool {
        !isHidden || isActive || windowsOnScreen > 0
    }

    /// Normal-layer windows on screen owned by `pid`, from the window server — so
    /// it does not rest on an `NSRunningApplication` being current.
    static func windowsOnScreen(ownedBy pid: pid_t) -> Int {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.filter {
            ($0[kCGWindowOwnerPID as String] as? Int32) == pid
                && ($0[kCGWindowLayer as String] as? Int) == 0
        }.count
    }

    /// How long `launchApp` gives LaunchServices before it stops waiting.
    ///
    /// `openApplication` has no timeout of its own, and a launch that never comes
    /// back is not a local failure. `restart(_:)` never returns either, so its
    /// caller's `defer` never runs and the row stays on "Relaunching…"
    /// indefinitely: its Restart button is dead behind the re-entry guard, and the
    /// self-update idle probe — which refuses to fire while anything is still
    /// waiting to be relaunched — keeps DuoUpdater from updating *itself* until
    /// it is quit. Giving up does not get the app open, but it stops one wedged
    /// launch from taking the rest of the app down with it.
    ///
    /// A minute is deliberately far past a normal launch. The slow case we know
    /// of is a bundle we just replaced: nothing of it is in the page cache and
    /// Gatekeeper re-validates the whole thing, which is seconds even at WeChat's
    /// half a gigabyte.
    public static let launchTimeout: Duration = .seconds(60)

    /// Await `operation`, or answer `fallback` once `timeout` elapses — **without
    /// waiting for the abandoned operation to finish**.
    ///
    /// That last part is the whole point, and it is why this is not a
    /// `withTaskGroup`: a group awaits every child before it returns, so a child
    /// wedged in a system call that ignores cancellation would hold the group open
    /// and the timeout would be decorative. Here whichever side finishes first
    /// resumes the continuation and the loser runs on unobserved.
    static func firstToFinish<T: Sendable>(
        timeout: Duration,
        fallback: T,
        onTimeout: @Sendable @escaping () -> Void = {},
        operation: @Sendable @escaping () async -> T
    ) async -> T {
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let timer = Task {
                // cancel-ok: one-shot timer, not in a loop; the guard on the next line handles cancel
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, once.claim() else { return }
                onTimeout()
                continuation.resume(returning: fallback)
            }
            Task {
                let value = await operation()
                guard once.claim() else { return }
                timer.cancel()
                continuation.resume(returning: value)
            }
        }
    }
}

/// One-shot latch: the first caller to `claim()` gets true, every later one gets
/// false. Guards a `CheckedContinuation` that two racing tasks can reach, where a
/// second `resume` would trap.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}
