import Foundation

/// The update channel a user actually *chose*, plus (for feed-swap apps) the
/// feed that serves it and (for header-keyed apps) the request headers that
/// unlock it.
public struct ResolvedChannel: Sendable, Equatable {
    public let channel: ReleaseChannel
    /// The feed to use instead of the app's Info.plist `SUFeedURL`. Non-nil for
    /// every resolver that fetches a different feed per channel — Fork, Surge,
    /// IINA, Mac Mouse Fix and CleanShot (whose URL is licence-keyed) — and for
    /// Ghostty, which supplies the feed its bundle never declares.
    /// nil for channel-tag apps (DuoPaste, OrbStack) — the channel narrows which
    /// `<sparkle:channel>` we accept, the feed doesn't change.
    public let feedOverride: URL?
    /// Extra HTTP headers to send when fetching the appcast. Non-empty only for
    /// "header-keyed" apps (TablePlus) where stable and beta share ONE feed URL
    /// and the server decides which builds to return from a request header
    /// (`X-Tiny-Beta-Update: true`) — neither a feed swap nor a `<sparkle:channel>`
    /// tag. Empty for every other app.
    public let feedHTTPHeaders: [String: String]

    /// The `<sparkle:channel>` names this resolution unlocks, when the feed does
    /// NOT spell the channel the way `ReleaseChannel.rawValue` does.
    ///
    /// `SparkleAppcastSource` normally derives the tag from the channel itself
    /// (`.beta` → "beta"), which works because every feed-tagged app until now
    /// happened to agree with that spelling. BetterDisplay does not: its appcast
    /// tags prereleases `pre` and `internal`, and `ReleaseChannel` has no case
    /// that spells either. Deriving the tag there would build an allowed set of
    /// {default, "beta"} — matching NOTHING in the feed — and silently drop the
    /// user off their track.
    ///
    /// A Set rather than one name because a track can subsume a lower one: a
    /// BetterDisplay user with both toggles on is opted into `internal` AND
    /// `pre`, and must be offered whichever is newer.
    ///
    /// Empty (the default) = derive from `channel`, i.e. every app that existed
    /// before this field. Only consulted when the resolution is authoritative.
    public let sparkleChannelNames: Set<String>

    public init(
        channel: ReleaseChannel,
        feedOverride: URL? = nil,
        feedHTTPHeaders: [String: String] = [:],
        sparkleChannelNames: Set<String> = []
    ) {
        self.channel = channel
        self.feedOverride = feedOverride
        self.feedHTTPHeaders = feedHTTPHeaders
        self.sparkleChannelNames = sparkleChannelNames
    }

    // MARK: - channel-anchor surface (issue #111)

    /// The one field that LABELS a resolution rather than deciding what it asks
    /// for. Same tautology `VendorProbeRecipe.nonAnchorFields` exists to stop: a
    /// `.beta` resolution carries the literal string "beta" in `channel`, so an
    /// anchor of `beta` would be satisfied by the mere fact that it is a beta
    /// resolution, forever, whatever happened to the feed or the header.
    static let nonAnchorFields: Set<String> = ["channel"]

    /// The anchorable fields, in declaration order, each with the lines it
    /// contributes — the binding-population counterpart of
    /// `VendorProbeRecipe.channelAnchorFields`, and matched the same way (a
    /// `.recipeAnchor` names the fields it relies on and must match in each).
    ///
    /// What is being anchored here is the REQUEST, not the response, and that is
    /// the whole reason this population needs its own surface. For a feed-swap or
    /// header-keyed app the vendor puts no channel token in the artifact at all —
    /// the filenames differ, but by version or by build hash, never by train — so the only
    /// thing that ever distinguished them is which URL we asked for or which
    /// header we sent. That is not a weaker kind of proof than the recipes get:
    /// Alfred's registered anchor is `prerelease\.xml` in its endpoint, which is
    /// the same assertion in the same shape.
    public var channelAnchorFields: [(label: String, lines: [String])] {
        Mirror(reflecting: self).children.compactMap { child in
            guard let label = child.label,
                  !Self.nonAnchorFields.contains(label) else { return nil }
            return (label, Self.anchorLines(of: child.value))
        }
    }

    /// The text one named field contributes, or nil when there is no ANCHORABLE
    /// field by that name. Callers must treat nil as a failure, never as
    /// "nothing to check" — see `RecipeSanity.recipeAnchorFailure`.
    public func channelAnchorSurface(ofField label: String) -> String? {
        channelAnchorFields.first { $0.label == label }
            .map { $0.lines.joined(separator: "\n") }
    }

    /// One line per string a value contains, walking into optionals, collections
    /// and enum payloads. Never `String(describing:)` on a value that holds a
    /// string: nested strings come back debug-escaped and an anchor written to
    /// match the real text stops matching.
    ///
    /// **Dictionaries yield `key: value` on ONE line**, which the recipe-side
    /// versions of this function have no reason to do and this one must. A
    /// header's value is load-bearing, not decoration: TablePlus's server unlocks
    /// the beta feed for the literal string `true` and treats `1`/`yes` as stable
    /// (`TablePlusChannel`). Emitting the field and the value as two lines would
    /// make `X-Tiny-Beta-Update.*true` unmatchable — `.` does not cross a newline
    /// — so the only anchor anybody could write would be one that cannot tell the
    /// working header from a broken one.
    private static func anchorLines(of value: Any) -> [String] {
        if let text = value as? String { return [text] }
        if let url = value as? URL { return [url.absoluteString] }
        if let headers = value as? [String: String] {
            return headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        }
        let mirror = Mirror(reflecting: value)
        guard !mirror.children.isEmpty else { return [String(describing: value)] }
        return mirror.children.flatMap { anchorLines(of: $0.value) }
    }
}

/// Resolves the channel a user chose for apps that hide that choice in a private
/// preference.
///
/// Why this is per-app: Sparkle never persists the user's channel. `allowedChannels`
/// is a delegate the host app computes at runtime; vendors keep the choice
/// wherever they like. No two encodings alike. A sample, not the roster —
/// `boundBundleIDs` below is the roster, and it is longer than this list:
///   * DuoPaste → `UserDefaults[sparkleIncludePrereleases]`           (Bool: true→beta)
///   * Fork     → `UserDefaults[applicationUpdateChannel]`            (Int: 1→stable)
///   * Surge    → `…/Application Support/<id>/KDDefaults.plist`        (`IncludeBetaBuilds` Bool)
///   * OrbStack → `UserDefaults[updates_optinChannel]`               (String: the channel name)
///   * TablePlus→ `UserDefaults[ViewSetting][IsReceiveBetaBuild]`     (Bool: true→beta, via header)
///   * CleanShot→ `UserDefaults[activationKey]`                       (String: license key → personalized feed)
///   * BetterDisplay → `UserDefaults[preReleaseChannel]` + `[internalReleaseChannel]`
///                                                          (two Bools, three tracks, feed-tagged `pre`/`internal`)
///   * Tailscale→ `UserDefaults[UnstableUpdatesEnabled]` + `[RCUpdatesEnabled]`
///                                                          (two Bools, three tracks)
///   * CapCut   → `~/Movies/CapCut/User Data/Config/updateInfo` (`joinBeta` in an INI)
///   * CotEditor→ `UserDefaults[checksUpdatesForBeta]`, in its sandbox CONTAINER
///                                     (Bool: true→beta; false→nil, see the type)
///   * Mac Mouse Fix→ `…/Application Support/com.nuebling.mac-mouse-fix/config.plist`
///                                     → `General.checkForPrereleases` (Bool: true→beta)
///   * OBS      → `…/Application Support/obs-studio/global.ini` (`[General] UpdateBranch`;
///                                     no key → nil, see the type)
///   * iTerm2   → `UserDefaults[CheckTestRelease]` (Bool: true → the bundle's own
///                                     `SUFeedURLForTesting`, see `bundleFeeds`)
///   * MonitorControl → `UserDefaults[isBetaChannel]` (Bool: true → `<sparkle:channel>beta`)
///   * Zettlr   → `…/Application Support/Zettlr/config.json` (`checkForBeta`;
///                                     true→beta; else nil, see the type)
///   * Open Screen Sharing → `updateTrack` row in its group container's GRDB
///                                     database (`"nightly"`→nightly; else nil)
///   * AirBuild → `UserDefaults[ReceiveBetaVersions]` (Bool: true → `<sparkle:channel>beta`, else stable)
///   * RuntimeViewer → `…/Application Support/RuntimeViewer/settings.json`
///                                     → `update.includePrereleases` (Bool: true→beta, else stable)
///   * VimR     → `UserDefaults["168"]["use-snapshot-update-channel"]` (Bool: true→snapshot feed)
///   * TextMate → `UserDefaults[SoftwareUpdateChannel]` (String: `beta`→beta, else stable)
///   * Maestro  → `…/Application Support/maestro/maestro-settings.json` (`enableBetaUpdates`;
///                                     true→beta, else stable; see the type for `customSyncPath`)
///
/// So there is no generic reader. `ChannelBinding` is the single authority the
/// scanner consults; an app with no resolver returns nil and the generic
/// detection (build-inferred `<sparkle:channel>`, bundle-id/version suffix)
/// stays in charge.
///
/// Safety: a resolver only narrows to the user's opted-in channel and, when a
/// preference is unreadable, falls back to the app's shipped default — never to
/// a higher channel — so we can't push a prerelease at someone who didn't ask.
/// `public` so the `channel-verify` harness resolves a channel exactly the way
/// `AppScanner` does. It used to run `ReleaseChannel.detect()` alone, which for
/// these apps is only half the answer — it reported Alfred as stable while the
/// app had it on beta, so a verification run exercised a recipe the user's
/// machine would never reach.
public enum ChannelBinding {

    /// Every bundle id (lower-cased) a resolver above covers — i.e. an app whose
    /// channel choice hides in a private preference rather than in a bundle-id
    /// suffix or a `<sparkle:channel>` tag. Used by the menu-bar app to scope its
    /// "did the user just flip a channel toggle in the vendor app itself" recheck
    /// to only these apps, instead of polling every installed app's prefs.
    ///
    /// Deliberately excludes Ghostty, CodeEdit and Osaurus: each binding is a
    /// constant (a fixed stable-only feed override; a fixed `<sparkle:channel>` tag) with no
    /// user-settable preference behind it, so there is nothing to watch. SwiftVM
    /// likewise: its answer comes from the bundle's own feed, fixed at build time;
    /// and AdGuard, from the bundle's own `AGChannel`.
    public static let boundBundleIDs: Set<String> = [
        DuoPasteChannel.bundleID.lowercased(),
        net_tunnelblick_tunnelblick.bundleID,
        com_jinghaoshe_qspace_pro.bundleID,
        com_depthpicture_PixPin.bundleID.lowercased(),
        EasydictChannel.bundleID.lowercased(),
        com_runjuu_Input_Source_Pro.bundleID.lowercased(),
        com_ethanbills_DockDoor.bundleID.lowercased(),
        org_m0k_transmission.bundleID,
        com_omnigroup_OmniDiskSweeper.bundleID.lowercased(),
        KuvoCodeChannel.bundleID.lowercased(),
        ForkChannel.bundleID.lowercased(),
        RexChannel.bundleID,
        SurgeChannel.bundleID.lowercased(),
        OrbStackChannel.bundleID.lowercased(),
        TablePlusChannel.bundleID.lowercased(),
        CleanShotChannel.bundleID.lowercased(),
        TailscaleChannel.bundleID.lowercased(),
        IINAChannel.bundleID.lowercased(),
        AlfredChannel.bundleID.lowercased(),
        DockerDesktopChannel.bundleID,
        com_nebula_clashmi.bundleID,
        BetterDisplayChannel.bundleID.lowercased(),
        CapCutChannel.bundleID.lowercased(),
        CotEditorChannel.bundleID.lowercased(),
        WindscribeChannel.bundleID.lowercased(),
        PrivateInternetAccessChannel.bundleID,
        SuperconductorChannel.bundleID.lowercased(),
        AthasChannel.bundleID,
        MacMouseFixChannel.bundleID.lowercased(),
        CuaDriverChannel.bundleID.lowercased(),
        studio_fireball_OneSwitch.bundleID.lowercased(),
        com_superhighfives_Pika.bundleID.lowercased(),
        com_fournova_Tower3.bundleID.lowercased(),
        CindyChannel.globalBundleID.lowercased(),
        CindyChannel.chinaBundleID.lowercased(),
        OBSChannel.bundleID.lowercased(),
        ITerm2Channel.bundleID.lowercased(),
        MonitorControlChannel.bundleID.lowercased(),
        ZettlrChannel.bundleID.lowercased(),
        com_flyingmeat_Acorn8.bundleID.lowercased(),
        OpenScreenSharingChannel.bundleID.lowercased(),
        RuntimeViewerChannel.bundleID.lowercased(),
        AirBuildChannel.bundleID.lowercased(),
        LinearMouseChannel.bundleID.lowercased(),
        VimRChannel.bundleID.lowercased(),
        TextMateChannel.bundleID.lowercased(),
        MaestroChannel.bundleID.lowercased(),
        dev_recordly_app.bundleID,
        com_github_wox.bundleID,
        com_dbx_app.bundleID,
        _2dust_v2rayN.bundleID.lowercased(),
        niteo_co_Pareto.bundleID.lowercased(),
        ClaudeDesktopChannel.bundleID,
        xyz_nextalone_nagram_desktop.bundleID,
    ]

    /// The directories holding every preference a resolver above reads, for a
    /// filesystem watcher to sit on.
    ///
    /// Why watching is needed at all: the two moments we used to notice a channel
    /// flip — the vendor app launching/quitting, and a DuoUpdater *window*
    /// appearing — both miss the ordinary case. The user opens Surge's settings,
    /// turns "Include beta builds" off and leaves Surge running; the only surface
    /// that ever shows them the result is the menu-bar popover, which is not a
    /// window and so never called `windowAppeared`. Worse, Surge writes
    /// `KDDefaults.plist` lazily: on 2026-08-23 it relaunched at 13:03:40 and the
    /// plist did not land until 13:08, so even the launch event read the OLD value
    /// off disk. The row stayed pinned to the beta build (6.9.0) while the app had
    /// been on release (6.8.1) for minutes.
    ///
    /// Cheap despite the breadth: `~/Library/Preferences` is shared with every
    /// unsandboxed app on the machine, but it is quiet — measured on this machine
    /// on 2026-08-23, one write burst in a 60-second window on an otherwise busy
    /// system — and the pass behind an event is a handful of `CFPreferences`/plist
    /// reads that does nothing at all unless a fingerprint actually changed.
    ///
    /// Two sources of self-inflicted events that measurement does NOT cover, both
    /// accepted rather than engineered around. Our own preference domain lives in
    /// that same directory, and `kFSEventStreamCreateFlagIgnoreSelf` does not filter
    /// it — `UserDefaults` writes are performed by `cfprefsd`, not by us — so every
    /// `prefs.lastCheckDate` write at the end of a check, and every ignore/skip
    /// toggle, costs one extra pass. And `AppDirectoryWatcher` re-arms on a 900s
    /// timer and on wake, each of which fires one more. A pass is ten reads and
    /// writes nothing back, so it cannot loop; the wake one is actively wanted,
    /// since a toggle flipped just before sleep arrives with no live event.
    ///
    /// Directories, and far fewer of them than there are bound apps — not the
    /// files themselves, because a preference file is *replaced* rather
    /// than written in place (cfprefsd writes a temp file and renames), so a
    /// per-file watch would go deaf the first time the file changed.
    ///
    /// Every root, whether or not it exists on this machine — `preferenceWatchPaths`
    /// below narrows to the ones a stream can be built from. Derived from the
    /// resolvers themselves (`SurgeChannel.defaultsFileURL`,
    /// `AlfredChannel.preferencesBaseURL`) rather than restating their paths, so the
    /// watcher cannot end up aimed somewhere the reader does not read.
    public static var preferenceWatchCandidates: [URL] {
        var roots: [URL] = [
            // Every `CFPreferencesCopyAppValue` resolver — DuoPaste, Fork, OrbStack,
            // TablePlus, CleanShot, Tailscale, IINA — reads a domain backed by
            // `~/Library/Preferences/<bundle id>.plist`. None of them is sandboxed,
            // so none lives in a container.
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Preferences", isDirectory: true)
        ]
        // Surge keeps its choice out of UserDefaults entirely, in its own
        // `KDDefaults.plist` under Application Support (see `SurgeChannel`).
        roots.append(SurgeChannel.defaultsFileURL.deletingLastPathComponent())
        // Alfred's is nested deeper still, under a machine-specific `<hash>`
        // directory, so the watch is on the subtree rather than on one file.
        if let alfred = AlfredChannel.preferencesBaseURL { roots.append(alfred) }
        roots.append(DockerDesktopChannel.settingsURL.deletingLastPathComponent())
        // CapCut is the first bound app that is SANDBOXED and still does not keep
        // the choice in its container: `joinBeta` is an INI under
        // `~/Movies/CapCut/User Data/Config`. Neither of the two roots above
        // contains it, so without this entry the watcher would be aimed at two
        // directories CapCut never writes the flag to — the exact "guard looks
        // healthy, discriminator is somewhere else" shape the Surge timeline
        // above cost a fix to learn.
        roots.append(CapCutChannel.configDirectoryURL)
        // CotEditor is sandboxed too, and unlike CapCut it DOES keep its flag in
        // its container — so neither the shared `~/Library/Preferences` root nor
        // CapCut's own covers it. Watching the container's Preferences directory
        // is what makes flipping "Update to prereleases when available" show up
        // without waiting for a relaunch.
        roots.append(CotEditorChannel.preferencesDirectoryURL)
        // Mac Mouse Fix is the second app (after Surge) that keeps its channel
        // choice in its own Application Support file rather than in
        // `~/Library/Preferences` — `General.checkForPrereleases` lives in
        // `config.plist`, not in a CFPreferences domain, so neither of the two
        // roots above would ever see it change.
        roots.append(MacMouseFixChannel.configFileURL.deletingLastPathComponent())
        // Windscribe deliberately adds nothing: it is not sandboxed and its
        // QSettings scope (`Windscribe`/`Windscribe2`) lands on
        // `~/Library/Preferences/com.windscribe.Windscribe2.plist`, already
        // inside the first root. Said out loud because the file name is NOT the
        // bundle id, which is the shape that makes a reader check.
        //
        // Cua Driver deliberately adds nothing, for super.engineering's reason
        // below: its file IS outside every root above
        // (`~/.cua-driver/release-channel`), but the daemon writes its telemetry
        // state and its own `version_check.json` into that same directory, and
        // FSEvents streams are recursive — a root there would fire whenever the
        // app runs, while the file itself changes about as often as a user
        // decides to switch tracks. The cost of not watching is real and is NOT
        // "you must reinstall to change it": `cua-driver channel set <track>`
        // rewrites the file on its own, in a second, with nothing installed
        // (measured — it flipped `nightly`→`stable`→`nightly` here). So a flip is
        // picked up on the next scan, or on the app's own launch or quit, rather
        // than immediately. See `CuaDriverChannel`.
        //
        // Cindy deliberately adds nothing, for the same reason as Cua Driver: its
        // `update-channel-settings.json` sits in the app's Electron `userData`
        // directory beside its databases, logs and staged updates. See
        // `CindyChannel`.
        //
        // super.engineering deliberately adds nothing either, for the opposite
        // reason: its choice IS outside every root above
        // (`~/.super.engineering/settings.json`, `~/.superconductor/settings.json`
        // before the rename), but that directory is also where the
        // app writes its logs, and FSEvents streams are recursive — a root there
        // would fire continuously while the app runs, for a picker that currently
        // has one possible value. Its key is re-read on every scan and on the app's
        // own launch and quit instead. See `SuperconductorChannel`.
        //
        // OBS deliberately adds nothing, for the same reason: `global.ini` shares
        // its directory with the logs and scene files OBS writes while it runs.
        // See `OBSChannel`.
        //
        // Zettlr deliberately adds nothing, for Cindy's reason: its `config.json`
        // sits in the app's Electron `userData` directory beside its logs and
        // caches. See `ZettlrChannel`.
        //
        // RuntimeViewer deliberately adds nothing, for Cindy's reason: its
        // `settings.json` sits beside the app's other state. See
        // `RuntimeViewerChannel`.
        //
        // Maestro deliberately adds nothing, for Cindy's reason: its
        // `maestro-settings.json` sits in the app's Electron `userData` directory
        // beside its databases and sessions. See `MaestroChannel`. TextMate needs
        // nothing either: its domain is in `~/Library/Preferences`, the first root.
        // Claude Desktop's config also shares its directory with active Electron
        // state. The next scan or Claude launch/quit picks up a channel change.
        // Clash Mi keeps setting.json alongside its webview and profile caches.
        // A scan or app launch/quit picks up the change without watching those caches.
        // v2rayN writes guiNDB.db alongside guiNConfig.json. Pick up channel
        // changes on scans and launch/quit without watching database writes.
        // DBX keeps the channel in its main database. Recheck it on scan,
        // launch and quit without watching unrelated edits to that database.
        // Nagram Desktop's flags live beside active chat data. Its next scan
        // or launch/quit picks up a change and the installer rescans on click.
        //
        // Open Screen Sharing deliberately adds nothing, for Cindy's reason: its
        // database sits in the app's group container beside its caches. See
        // `OpenScreenSharingChannel`.
        return roots
    }

    /// The subset an FSEvents stream can actually be built from. A stream is
    /// created from a fixed path list and a missing entry is dead weight; a
    /// resolver's app installing later is picked up on the next launch.
    public static var preferenceWatchPaths: [String] {
        var seen = Set<String>()
        return preferenceWatchCandidates
            .map(\.path)
            .filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
    }

    /// The user-chosen channel (and feed, for feed-swap apps) for `bundleID`, or
    /// nil when no bespoke resolver exists **or when the resolver did not answer
    /// in time** — see `resolveTimeout` and `BoundedBlockingWork`.
    ///
    /// nil is the honest answer for a timed-out resolver, not a shrug. It is the
    /// same answer an app with no binding at all gets, which leaves
    /// `ReleaseChannel.detect()` and the bundle's own signed `SUFeedURL` in
    /// charge — i.e. it declines to be AUTHORITATIVE about a preference we did not
    /// manage to read. Synthesising `.stable` instead would be worse in exactly
    /// the direction `CotEditorChannel`'s own comment warns about: an
    /// authoritative `.stable` silences `detect()`, so a `7.1.0-beta.6` copy whose
    /// container we could not open would be pinned to the stable line and offered
    /// a downgrade. With nil, `detect()` still reads `-beta.6` off the version and
    /// keeps that copy on beta.
    ///
    /// The chokepoint could not do better even if it wanted to: each app's
    /// shipped default lives in its own resolver, and reaching it means running
    /// the resolver that just hung.
    ///
    /// Matched case-insensitively: a `CFBundleIdentifier` is case-insensitive
    /// (TablePlus ships `com.tinyapp.TablePlus` but its prefs live under the
    /// lower-cased domain), so a case-sensitive `switch` silently failed to bind
    /// — same convention `ChangelogRecipe.recipe(forBundleID:)` already uses.
    public static func resolve(
        bundleID: String?, bundleFeeds: [String: URL] = [:], bundleStrings: [String: String] = [:],
        bundleURL: URL? = nil
    ) -> ResolvedChannel? {
        resolve(bundleID: bundleID, bundleFeeds: bundleFeeds, bundleStrings: bundleStrings,
                bundleURL: bundleURL, bounded: bounded)
    }

    /// The feed addresses a bundle declares in its own Info.plist — `SUFeedURL`
    /// and any `SUFeedURL…` sibling a vendor adds — keyed by the plist key.
    ///
    /// For the resolvers that mirror an app choosing between feeds IT ships:
    /// iTerm2 swaps `SUFeedURL` for its own `SUFeedURLForTesting` when "check for
    /// test releases" is on, and a nightly build points every one of those keys
    /// at the nightly feed. Hard-coding the testing address instead would move a
    /// nightly copy that still carries the toggle from an old stable install onto
    /// the testing track, where its version is never behind and it would never be
    /// offered a nightly again.
    ///
    /// Empty when the caller has no bundle in hand (the channel-switch
    /// fingerprint pass): a resolver that needs these must still answer something
    /// that changes when its preference does, so the flip is noticed and the
    /// rescan that follows — which does pass them — decides.
    public static func bundleFeeds(fromInfoPlist plist: [String: Any]) -> [String: URL] {
        var out: [String: URL] = [:]
        for (key, value) in plist where key.hasPrefix("SUFeedURL") {
            if let text = value as? String, let url = URL(string: text) { out[key] = url }
        }
        return out
    }

    /// Every top-level string value in a bundle's Info.plist, keyed by the plist
    /// key — for the resolvers whose answer is a vendor key the build itself
    /// carries rather than a feed: AdGuard names its track in `AGChannel`.
    ///
    /// Empty when the caller has no bundle in hand, as with `bundleFeeds`.
    public static func bundleStrings(fromInfoPlist plist: [String: Any]) -> [String: String] {
        plist.compactMapValues { $0 as? String }
    }

    /// The body of the above, with the bound injected.
    ///
    /// Tests need a resolver to be treated as stuck without marking the shared
    /// instance, which is process-wide: another test asserting that Ghostty
    /// resolves would start failing depending on which test ran first, and
    /// `swift-testing` runs them in parallel. A fresh instance per test has no
    /// such reach.
    ///
    /// The one thing this seam does NOT pin is that the public entry point hands
    /// over the *shared* instance rather than a throwaway — a one-line delegation
    /// `ChannelBindingBoundTests` would not notice being changed, because every
    /// case there brings its own instance. Said out loud rather than left to be
    /// discovered: the memo is what keeps a gated file to one stranded thread for
    /// the life of the process, so a throwaway here would strand one per scan
    /// with the whole suite still green.
    static func resolve(
        bundleID: String?, bundleFeeds: [String: URL] = [:], bundleStrings: [String: String] = [:],
        bundleURL: URL? = nil, bounded: BoundedBlockingWork
    ) -> ResolvedChannel? {
        guard let id = bundleID?.lowercased(), let resolver = resolver(for: id, bundleURL: bundleURL) else { return nil }
        if id == com_quark_desktop.bundleID || id == me_saffer_sill_mac.bundleID {
            // The scanner already read the channel metadata. Resolve it here so a timeout
            // cannot fall back to inferring stable from a numeric version.
            return resolver(bundleFeeds, bundleStrings)
        }
        let resolution = bounded.run(key: id, timeout: resolveTimeout) { resolver(bundleFeeds, bundleStrings) }
        if resolution == nil, bundleURL != nil, id == com_superhighfives_Pika.bundleID.lowercased() {
            return com_superhighfives_Pika.resolveBundle(
                feeds: bundleFeeds, strings: bundleStrings, bundleURL: bundleURL, betaUpdates: nil)
        }
        if resolution == nil, bundleURL != nil,
           id == xyz_nextalone_nagram_desktop.bundleID || id == com_nebula_clashmi.bundleID
                || id == _2dust_v2rayN.bundleID.lowercased() {
            // A missing preference permits release discovery. An unread preference
            // could override the installed tag, so avoid guessing a channel.
            return ResolvedChannel(channel: .undetermined)
        }
        let resolved = resolution ?? nil
        if resolved == nil, bundleURL != nil,
           id == net_tunnelblick_tunnelblick.bundleID || id == com_jinghaoshe_qspace_pro.bundleID
                || id == com_omnigroup_OmniDiskSweeper.bundleID.lowercased()
                || id == com_oray_pgy_visitorent.bundleID
                || id == com_github_wox.bundleID || id == dev_recordly_app.bundleID || id == com_dbx_app.bundleID
                || id == js_design.bundleID
                || id == com_depthpicture_PixPin.bundleID.lowercased()
                || id == EasydictChannel.bundleID.lowercased()
                || id == com_runjuu_Input_Source_Pro.bundleID.lowercased()
                || id == com_ethanbills_DockDoor.bundleID.lowercased()
                || id == LinearMouseChannel.bundleID.lowercased()
                || id == org_m0k_transmission.bundleID {
            return ResolvedChannel(channel: .undetermined)
        }
        return resolved
    }

    /// Read a small preference file, distinguishing absence from a broken link
    /// or unreadable value. Opening non-blocking also avoids waiting on a pipe
    /// substituted between the path and descriptor checks.
    static func readSmallPreferenceFile(at url: URL, limit: Int) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) == -1 {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadUnknown)
        }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= limit else { throw CocoaError(.fileReadUnknown) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return data
    }

    /// What a fresh install that nobody has configured is allowed, for an app whose
    /// feed puts even that install off the default channel. Machine-independent:
    /// answered from the vendor's own default, never from this Mac's preferences.
    ///
    /// For `duo verify`'s stand-in install (`SparkleAppcastSource.probeApp`), which
    /// has no version to infer a channel from and so sits on the default channel
    /// alone. OBS tags every current release `stable` or `beta`; on the default
    /// channel alone the stand-in saw only 2023's untagged 29.0.2, and its notes
    /// link is not one the changelog recipe accepts (#1112). `resolve(bundleID:)`
    /// cannot answer this: it reads the sweeping machine's file, and OBS's own
    /// resolver answers nil for a missing key on purpose (see `OBSChannel`).
    ///
    /// nil for every app whose fresh install the default channel already describes.
    static func freshInstallResolution(bundleID: String) -> ResolvedChannel? {
        switch bundleID.lowercased() {
        case OBSChannel.bundleID.lowercased():
            return OBSChannel.resolve(updateBranch: OBSChannel.defaultBranch)
        default:
            return nil
        }
    }

    /// How long a resolver gets before it is abandoned.
    ///
    /// Every resolver here is one plist read or one `CFPreferences` lookup —
    /// sub-millisecond warm, single-digit milliseconds cold — so this is three
    /// orders of magnitude of headroom and nothing near it is a slow disk. What it
    /// is instead is the gate: see `BoundedBlockingWork`.
    ///
    /// Shorter than `TestFlightInventory.openTimeout` (5s) on purpose. That one is
    /// paid once per scan; this one is paid once per BOUND APP per scan, so on a
    /// machine where the gate covers several of them the wait multiplies.
    static let resolveTimeout: TimeInterval = 2

    /// The bound applies at this chokepoint rather than inside each resolver, so
    /// a resolver added tomorrow is covered by having a `case` in the switch and
    /// nothing else. That matters more here than the tidiness of it: the
    /// resolvers are a growing list written one app at a time, and the hazard is
    /// invisible in the source — `Data(contentsOf:)` against a file that exists
    /// looks exactly like `Data(contentsOf:)` against a file behind a consent
    /// prompt. `CFPreferences` resolvers go through it too, not because a
    /// `cfprefsd` round trip is known to hang, but because exempting them would
    /// make this a list somebody has to keep correct, which is the thing being
    /// removed.
    static let bounded = BoundedBlockingWork(label: "channel binding")

    /// Whether this id has a case in the switch at all — asked without running the
    /// resolver, so the answer does not depend on the machine asking.
    ///
    /// The distinction is not academic. `resolve` returns nil for two unrelated
    /// reasons: no case exists, or a case exists and this Mac's preferences resolve
    /// to nothing. `everyBoundIDHasAResolverBehindIt` only ever meant the first, and
    /// asked it by calling `resolve` — so on CI it failed for CleanShot, whose
    /// resolver keys a personalized feed off a licence this repository's author has
    /// and a runner does not, and reported "`resolve` has no case for it" about a
    /// line that is right there. A guard that is permanently green on one Mac and red
    /// everywhere else, with a message stating something false.
    ///
    /// `allResolutions` already learned this lesson for CleanShot (see the note
    /// under it, and `CleanShotChannel.resolve(activationKey:)`); this is the same
    /// fix for the other half. Sharing ONE switch rather than adding a second list
    /// is the point — a copy drifts, a call cannot.
    static func hasResolver(bundleID: String) -> Bool {
        resolver(for: bundleID.lowercased()) != nil
    }

    /// The one switch both of the above go through. Returns the resolver itself,
    /// unevaluated, so asking "is there one" costs no preference read.
    private static func resolver(
        for id: String, bundleURL: URL? = nil
    ) -> (@Sendable ([String: URL], [String: String]) -> ResolvedChannel?)? {
        switch id {
        case DuoPasteChannel.bundleID.lowercased(): return { _, _ in DuoPasteChannel.resolveCurrent() }
        case net_tunnelblick_tunnelblick.bundleID:
            return { _, strings in net_tunnelblick_tunnelblick.resolveCurrent(bundleStrings: strings, bundleURL: bundleURL) }
        case com_omnigroup_OmniDiskSweeper.bundleID.lowercased():
            return { _, strings in
                let tracks = UserDefaults(suiteName: com_omnigroup_OmniDiskSweeper.bundleID)?
                    .object(forKey: "OSUVisibleTracks")
                return ResolvedChannel(channel: com_omnigroup_OmniDiskSweeper.channel(
                    bundleTrack: strings["OSUSoftwareUpdateTrack"], visibleTracks: tracks))
            }
        case com_jinghaoshe_qspace_pro.bundleID:
            return { _, _ in com_jinghaoshe_qspace_pro.resolveCurrent() }
        case com_depthpicture_PixPin.bundleID.lowercased():
            return { _, _ in com_depthpicture_PixPin.resolveCurrent() }
        case EasydictChannel.bundleID.lowercased():
            return { _, _ in EasydictChannel.resolveCurrent() }
        case com_runjuu_Input_Source_Pro.bundleID.lowercased():
            return { _, strings in
                com_runjuu_Input_Source_Pro.resolveCurrent(bundleStrings: strings)
            }
        case com_ethanbills_DockDoor.bundleID.lowercased():
            return { _, strings in com_ethanbills_DockDoor.resolveCurrent(
                installedVersion: strings["CFBundleShortVersionString"]) }
        case org_m0k_transmission.bundleID:
            return { feeds, strings in org_m0k_transmission.resolveCurrent(
                installedVersion: strings["CFBundleShortVersionString"], declaredFeed: feeds["SUFeedURL"],
                bundleURL: bundleURL) }
        case KuvoCodeChannel.bundleID.lowercased():
            return { _, strings in KuvoCodeChannel.resolveCurrent(bundleStrings: strings) }
        case ForkChannel.bundleID.lowercased():     return { _, _ in ForkChannel.resolveCurrent() }
        case RexChannel.bundleID:
            return { feeds, _ in RexChannel.resolveCurrent(declaredFeed: feeds["SUFeedURL"]) }
        case SurgeChannel.bundleID.lowercased():    return { _, _ in SurgeChannel.resolveCurrent() }
        case OrbStackChannel.bundleID.lowercased(): return { _, _ in OrbStackChannel.resolveCurrent() }
        case TablePlusChannel.bundleID.lowercased(): return { _, _ in TablePlusChannel.resolveCurrent() }
        case CleanShotChannel.bundleID.lowercased(): return { _, _ in CleanShotChannel.resolveCurrent() }
        case TailscaleChannel.bundleID.lowercased(): return { _, _ in TailscaleChannel.resolveCurrent() }
        case IINAChannel.bundleID.lowercased():    return { _, _ in IINAChannel.resolveCurrent() }
        case AlfredChannel.bundleID.lowercased():  return { _, _ in AlfredChannel.resolveCurrent() }
        case DockerDesktopChannel.bundleID:       return { _, _ in DockerDesktopChannel.resolve() }
        case com_nebula_clashmi.bundleID:         return { _, _ in com_nebula_clashmi.resolveChannel() }
        case GhosttyChannel.bundleID.lowercased(): return { _, _ in GhosttyChannel.resolveCurrent() }
        case BetterDisplayChannel.bundleID.lowercased():
            return { _, _ in BetterDisplayChannel.resolveCurrent() }
        case CapCutChannel.bundleID.lowercased():  return { _, _ in CapCutChannel.resolveCurrent() }
        case CotEditorChannel.bundleID.lowercased(): return { _, _ in CotEditorChannel.resolveCurrent() }
        case WindscribeChannel.bundleID.lowercased():
            return { _, _ in WindscribeChannel.resolveCurrent() }
        case PrivateInternetAccessChannel.bundleID:
            return { _, _ in PrivateInternetAccessChannel.resolveCurrent() }
        case SuperconductorChannel.bundleID.lowercased():
            return { _, _ in SuperconductorChannel.resolveCurrent() }
        case AthasChannel.bundleID:
            return { _, strings in AthasChannel.resolve(bundleStrings: strings) }
        case CodeEditChannel.bundleID.lowercased(): return { _, _ in CodeEditChannel.resolveCurrent() }
        case OsaurusChannel.bundleID.lowercased(): return { _, _ in OsaurusChannel.resolveCurrent() }
        case MacMouseFixChannel.bundleID.lowercased():
            return { _, _ in MacMouseFixChannel.resolveCurrent() }
        case CuaDriverChannel.bundleID.lowercased(): return { _, _ in CuaDriverChannel.resolveCurrent() }
        case studio_fireball_OneSwitch.bundleID.lowercased():
            return { feeds, _ in studio_fireball_OneSwitch.resolveCurrent(declaredFeed: feeds["SUFeedURL"]) }
        case com_superhighfives_Pika.bundleID.lowercased():
            return { feeds, strings in
                com_superhighfives_Pika.resolveBundle(
                    feeds: feeds, strings: strings, bundleURL: bundleURL,
                    betaUpdates: com_superhighfives_Pika.betaPreference())
            }
        case com_fournova_Tower3.bundleID.lowercased():
            return { _, strings in
                com_fournova_Tower3.resolveCurrent(
                    declaredFeed: strings["SUFeedURL"], hasBundle: bundleURL != nil || !strings.isEmpty)
            }
        case CindyChannel.globalBundleID.lowercased():
            return { _, _ in CindyChannel.resolveCurrent(bundleID: CindyChannel.globalBundleID) }
        case CindyChannel.chinaBundleID.lowercased():
            return { _, _ in CindyChannel.resolveCurrent(bundleID: CindyChannel.chinaBundleID) }
        case OBSChannel.bundleID.lowercased():     return { _, _ in OBSChannel.resolveCurrent() }
        case ITerm2Channel.bundleID.lowercased():
            return { feeds, _ in ITerm2Channel.resolveCurrent(bundleFeeds: feeds) }
        case MonitorControlChannel.bundleID.lowercased():
            return { _, _ in MonitorControlChannel.resolveCurrent() }
        case ZettlrChannel.bundleID.lowercased():
            return { _, strings in ZettlrChannel.resolveCurrent(bundleStrings: strings) }
        case com_flyingmeat_Acorn8.bundleID.lowercased():
            return { feeds, _ in
                guard feeds["SUFeedURL"] == nil else { return nil }
                return com_flyingmeat_Acorn8.resolveCurrent()
            }
        case SwiftVMChannel.bundleID.lowercased(): return { feeds, _ in SwiftVMChannel.resolve(bundleFeeds: feeds) }
        case com_oray_pgy_visitorent.bundleID:
            return { _, _ in com_oray_pgy_visitorent.resolveChannel(bundleURL: bundleURL) }
        case com_microsoft_freehand.bundleID:
            return { _, strings in
                com_microsoft_freehand.resolveChannel(bundleURL: bundleURL, installedVersion: strings["CFBundleShortVersionString"])
            }
        case js_design.bundleID:
            return { _, _ in js_design.resolve(bundleURL: bundleURL) }
        case AdGuardChannel.bundleID.lowercased():
            return { _, strings in AdGuardChannel.resolve(bundleStrings: strings) }
        case com_quark_desktop.bundleID:
            // The full-package endpoint serves stable. Only a bundle carrying
            // the vendor's stable marker is eligible for that recipe.
            return { _, strings in
                ResolvedChannel(channel: strings["updatech"] == "stable" ? .stable : .undetermined)
            }
        case me_saffer_sill_mac.bundleID:
            return { _, strings in ResolvedChannel(channel: me_saffer_sill_mac.channel(bundleStrings: strings)) }
        case OpenScreenSharingChannel.bundleID.lowercased():
            return { _, _ in OpenScreenSharingChannel.resolveCurrent() }
        case AirBuildChannel.bundleID.lowercased():
            return { _, _ in AirBuildChannel.resolveCurrent() }
        case LinearMouseChannel.bundleID.lowercased():
            return { _, strings in LinearMouseChannel.resolveCurrent(
                installedVersion: strings["CFBundleShortVersionString"]) }
        case RuntimeViewerChannel.bundleID.lowercased():
            return { feeds, _ in RuntimeViewerChannel.resolveCurrent(bundleFeeds: feeds) }
        case VimRChannel.bundleID.lowercased():    return { _, _ in VimRChannel.resolveCurrent() }
        case TextMateChannel.bundleID.lowercased(): return { _, _ in TextMateChannel.resolveCurrent() }
        case MaestroChannel.bundleID.lowercased(): return { _, _ in MaestroChannel.resolveCurrent() }
        case xyz_nextalone_nagram_desktop.bundleID:
            return { _, strings in
                NagramDesktopChannel.resolve(bundleURL: bundleURL, executable: strings["CFBundleExecutable"])
            }
        case dev_recordly_app.bundleID:
            return { _, strings in RecordlyChannel.resolveCurrent(installedVersion: strings["CFBundleShortVersionString"]) }
        case _2dust_v2rayN.bundleID.lowercased():
            return { _, _ in _2dust_v2rayN.resolveChannel() }
        case com_dbx_app.bundleID:
            return { _, strings in
                ResolvedChannel(channel: DBXChannel.resolve(installedVersion: strings["CFBundleShortVersionString"]))
            }
        case com_github_wox.bundleID:
            return { _, strings in WoxChannel.resolveCurrent(bundleURL: bundleURL, installedVersion: strings["CFBundleShortVersionString"]) }
        case niteo_co_Pareto.bundleID.lowercased():
            return { _, strings in niteo_co_Pareto.resolveCurrent(installedVersion: strings["CFBundleShortVersionString"]) }
        case ClaudeDesktopChannel.bundleID:
            return { _, strings in ClaudeDesktopChannel.resolveCurrent(bundleStrings: strings) }
        default:                       return nil
        }
    }

    /// Every resolution a binding can produce, machine-independently (issue #111).
    ///
    /// `resolve(bundleID:)` answers for THIS Mac — it reads the user's actual
    /// preferences — so it cannot tell anyone which channels a binding is capable
    /// of serving. `ChannelProofRegistry.channelBindingsNeedingProof` needs that
    /// capability set, because the question it asks is "could this binding ever
    /// hand someone a build from another channel", not "is it doing so right now
    /// on this machine".
    ///
    /// Built by calling each resolver's PURE function with the opt-in values it
    /// accepts, so no feed URL, header or channel is restated here — the same
    /// discipline `preferenceWatchCandidates` uses for paths, and for the same
    /// reason: a copy drifts, a call cannot.
    ///
    /// Kept honest by `everyBindingIsEnumerated`, which pins this against
    /// `boundBundleIDs`. That is a real but partial guard, and worth stating
    /// plainly: it catches a binding added to one list and not the other, since
    /// `boundBundleIDs` is the list somebody already has to touch when they add a
    /// resolver. It cannot catch a resolver added to the `resolve` switch and to
    /// neither list — Swift gives no way to reflect over a switch's cases.
    public static let allResolutions: [(bundleID: String, resolved: ResolvedChannel)] = [
        (DuoPasteChannel.bundleID, DuoPasteChannel.resolve(includePrereleases: false)),
        (DuoPasteChannel.bundleID, DuoPasteChannel.resolve(includePrereleases: true)),
        // Fork's pref is an Int with 1 == stable; anything else (including 2, which
        // is what its "Develop" menu item writes, and absent, the shipped default)
        // is the Develop train. Both explicit values are listed for the same
        // reason BetterDisplay lists all four toggle combinations — they are the
        // values the resolver accepts — and `channelBindingsNeedingProof` folds
        // the two Develop ones into one key.
        //
        // It buys no protection, and saying so is the point: when this was
        // inverted, `resolve(2)` answered `.stable`, and that population drops
        // `.stable` outright, so listing 2 would have produced no proof key and no
        // red test. Nothing here gates the direction of the mapping; only
        // `ForkChannelTests` and the disassembly it cites do.
        (ForkChannel.bundleID, ForkChannel.resolve(channelPref: ForkChannel.stablePrefValue)),
        (ForkChannel.bundleID, ForkChannel.resolve(channelPref: ForkChannel.developerPrefValue)),
        (ForkChannel.bundleID, ForkChannel.resolve(channelPref: nil)),
        (SurgeChannel.bundleID, SurgeChannel.resolve(includeBeta: false)),
        (SurgeChannel.bundleID, SurgeChannel.resolve(includeBeta: true)),
        (TablePlusChannel.bundleID, TablePlusChannel.resolve(receiveBeta: false)),
        (TablePlusChannel.bundleID, TablePlusChannel.resolve(receiveBeta: true)),
        (IINAChannel.bundleID, IINAChannel.resolve(receiveBeta: false)),
        (IINAChannel.bundleID, IINAChannel.resolve(receiveBeta: true)),
        (EasydictChannel.bundleID, EasydictChannel.resolve(includeBeta: false)),
        (EasydictChannel.bundleID, EasydictChannel.resolve(includeBeta: true)),
        (com_runjuu_Input_Source_Pro.bundleID, com_runjuu_Input_Source_Pro.resolve(bundleStrings: ["ISPReleaseChannel": "stable"], preference: false)),
        (com_runjuu_Input_Source_Pro.bundleID, com_runjuu_Input_Source_Pro.resolve(bundleStrings: ["ISPReleaseChannel": "stable"], preference: true)),
        (com_ethanbills_DockDoor.bundleID, com_ethanbills_DockDoor.resolve { "stable" }),
        (com_ethanbills_DockDoor.bundleID, com_ethanbills_DockDoor.resolve { "beta" }),
        (org_m0k_transmission.bundleID, org_m0k_transmission.resolve(declaredFeed: org_m0k_transmission.legacyFeed) { false }),
        (org_m0k_transmission.bundleID, org_m0k_transmission.resolve(declaredFeed: org_m0k_transmission.legacyFeed) { true }),
        (MacMouseFixChannel.bundleID, MacMouseFixChannel.resolve(checkForPrereleases: false)),
        (MacMouseFixChannel.bundleID, MacMouseFixChannel.resolve(checkForPrereleases: true)),
        (VimRChannel.bundleID, VimRChannel.resolve(useSnapshot: false)),
        (VimRChannel.bundleID, VimRChannel.resolve(useSnapshot: true)),
        (com_flyingmeat_Acorn8.bundleID, com_flyingmeat_Acorn8.resolve(feedPreference: nil)),
        (com_flyingmeat_Acorn8.bundleID, com_flyingmeat_Acorn8.resolve(
            feedPreference: com_flyingmeat_Acorn8.betaFeed.absoluteString)),
        // A copy that declares its feed stands in for the bundle; the older ones
        // that do not are handed the same address (see the type).
        (AirBuildChannel.bundleID, AirBuildChannel.resolve(receiveBetaVersions: false)),
        (AirBuildChannel.bundleID, AirBuildChannel.resolve(receiveBetaVersions: true)),
        (LinearMouseChannel.bundleID, LinearMouseChannel.resolve(betaEnabled: false)),
        (LinearMouseChannel.bundleID, LinearMouseChannel.resolve(betaEnabled: true)),
        (RuntimeViewerChannel.bundleID, RuntimeViewerChannel.resolve(
            includePrereleases: false, bundleFeeds: RuntimeViewerChannel.declaringBundleFeeds)),
        (RuntimeViewerChannel.bundleID, RuntimeViewerChannel.resolve(
            includePrereleases: true, bundleFeeds: RuntimeViewerChannel.declaringBundleFeeds)),
        // Both toggles, because "internal" subsumes "pre" — a user with both on is
        // opted into two tags at once and must be offered whichever is newer.
        (BetterDisplayChannel.bundleID,
         BetterDisplayChannel.resolve(preEnabled: false, internalEnabled: false)),
        (BetterDisplayChannel.bundleID,
         BetterDisplayChannel.resolve(preEnabled: true, internalEnabled: false)),
        (BetterDisplayChannel.bundleID,
         BetterDisplayChannel.resolve(preEnabled: false, internalEnabled: true)),
        (BetterDisplayChannel.bundleID,
         BetterDisplayChannel.resolve(preEnabled: true, internalEnabled: true)),
        // The remaining four have no user-settable channel choice to drive.
        // Ghostty is a fixed stable-only feed override, CodeEdit and Osaurus
        // fixed feed tags (see `CodeEditChannel`, `OsaurusChannel`), so
        // `resolveCurrent()` is already a constant for each.
        (GhosttyChannel.bundleID, GhosttyChannel.resolveCurrent()),
        (CodeEditChannel.bundleID, CodeEditChannel.resolveCurrent()),
        (OsaurusChannel.bundleID, OsaurusChannel.resolveCurrent()),
    ] + (CleanShotChannel.resolve(activationKey: CleanShotChannel.placeholderActivationKey)
        .map { [(CleanShotChannel.bundleID, $0)] } ?? [])
    + RexChannel.knownFeeds.compactMap { feed in
        RexChannel.resolve(preference: nil, declaredFeed: feed)
            .map { (bundleID: RexChannel.bundleID, resolved: $0) }
    }
    + [true, false].compactMap { flag in
        KuvoCodeChannel.resolve(includeBetas: flag)
            .map { (bundleID: KuvoCodeChannel.bundleID, resolved: $0) }
    }
    // CotEditor answers for ONE of its two preference values — an unticked box
    // resolves to nil so `ReleaseChannel.detect()` keeps the other half (see the
    // type). Enumerated by calling the pure function with both values rather than
    // by stating which one produces something, so the day that changes this list
    // changes with it.
    + [true, false].compactMap { flag in
        CotEditorChannel.resolve(checksUpdatesForBeta: flag)
            .map { (bundleID: CotEditorChannel.bundleID, resolved: $0) }
    }
    // OBS answers nil for a missing key (see the type), so it is enumerated the
    // same way: the two values its settings box writes, through the pure function.
    + ["stable", "beta"].compactMap { branch in
        OBSChannel.resolve(updateBranch: branch)
            .map { (bundleID: OBSChannel.bundleID, resolved: $0) }
    }
    // iTerm2's feeds come from the bundle; a stable build's own addresses stand
    // in for it. MonitorControl answers only for the opted-in value (see the
    // type), so the same compactMap shape as CotEditor.
    + [true, false].compactMap { flag in
        ITerm2Channel.resolve(checkTestRelease: flag, bundleFeeds: ITerm2Channel.stableBundleFeeds)
            .map { (bundleID: ITerm2Channel.bundleID, resolved: $0) }
    }
    + [true, false].compactMap { flag in
        studio_fireball_OneSwitch.resolve(includeBeta: flag)
            .map { (bundleID: studio_fireball_OneSwitch.bundleID, resolved: $0) }
    }
    + [true, false].compactMap { flag in
        com_superhighfives_Pika.resolve(betaUpdates: flag)
            .map { (bundleID: com_superhighfives_Pika.bundleID, resolved: $0) }
    }
    + ["stable", "beta"].map {
        (com_fournova_Tower3.bundleID, com_fournova_Tower3.resolve(preference: $0))
    }
    + [true, false].compactMap { flag in
        MonitorControlChannel.resolve(isBetaChannel: flag)
            .map { (bundleID: MonitorControlChannel.bundleID, resolved: $0) }
    }
    // Zettlr answers only for the ticked box (see the type), CotEditor's shape.
    + [true, false].compactMap { flag in
        ZettlrChannel.resolve(checkForBeta: flag)
            .map { (bundleID: ZettlrChannel.bundleID, resolved: $0) }
    }
    // SwiftVM's channel is the feed its build declares (see the type); the two
    // kinds of build stand in for the bundle. The stable one answers nil.
    + [SwiftVMChannel.betaBundleFeeds, SwiftVMChannel.stableBundleFeeds].compactMap { feeds in
        SwiftVMChannel.resolve(bundleFeeds: feeds)
            .map { (bundleID: SwiftVMChannel.bundleID, resolved: $0) }
    }
    // AdGuard's channel is the `AGChannel` its build carries (see the type); the
    // three values its builds ship stand in for the bundle.
    + AdGuardChannel.shippedValues.compactMap { value in
        AdGuardChannel.resolve(bundleStrings: [AdGuardChannel.infoPlistKey: value])
            .map { (bundleID: AdGuardChannel.bundleID, resolved: $0) }
    }

    // Windscribe is deliberately NOT enumerated here, which is the same choice
    // OrbStack, Alfred, Tailscale and CapCut already made: this list feeds
    // `channelBindingsNeedingProof`, whose question is "could this binding hand
    // someone another channel's build", and a binding that swaps no feed and
    // sends no header cannot — the channel only selects which VendorProbe recipe
    // answers, and that recipe's own install spec (here, none) is what would
    // carry the obligation. `vendorProbeBackedBindings` records the membership;
    // `vendorProbeBackedBindingsAreNotEnumerated` pins the two lists against each
    // other, and is what caught this being added to both.

    // CleanShot is enumerated through its PURE resolver with a placeholder key,
    // never `resolveCurrent()`. It keys a personalized feed off the licence, so
    // enumerating the live resolution would have made this list depend on whether
    // the machine has a licensed CleanShot — present for the author, absent on CI
    // and on anyone else's Mac, with `everyBindingIsEnumerated` failing there and
    // only there. It would also have put a real licence key into a public global.
    // Its channel is `.stable` either way: the key selects an ENTITLEMENT, not a
    // train, so there is no other channel for it to cross into.

    /// The bindings `allResolutions` deliberately does NOT cover, lower-cased.
    ///
    /// OrbStack, Alfred, Docker Desktop, Tailscale, CapCut, Windscribe, super.engineering, Cua
    /// Driver, both Cindy editions, TextMate, Maestro and Claude Desktop have
    /// bindings that only pick which recipe runs. The
    /// install comes from that recipe, so their cross-channel question is already
    /// answered by a proof map keyed to that recipe, and enumerating them here
    /// would double-count them into a second registry.
    ///
    /// ⚠️ The name predates the last of them. Some are backed by a
    /// `VendorProbeRecipe` and answer to `ChannelProofRegistry.proofs`; Cua Driver,
    /// Cindy, TextMate and Maestro are backed by a `GitHubReleaseRule` and answer to
    /// `ChannelProofRegistry.githubProofs` instead. The membership test is "the
    /// binding chooses a recipe and carries no request-side channel signal of its
    /// own", not which registry that recipe lives in — renaming the set was
    /// weighed against leaving one honest sentence here, and the sentence won
    /// because the name is load-bearing in `vendorProbeBackedBindingsAreNotEnumerated`.
    ///
    /// Used two ways, and honest about the weaker one: it is what
    /// `everyBindingIsEnumerated` subtracts to compute what SHOULD be enumerated,
    /// and it is a term in `channelBindingsNeedingProof`'s predicate where it is
    /// currently INERT — none of them appears in `allResolutions`, so the
    /// term never excludes anything. `vendorProbeBackedBindingsAreNotEnumerated`
    /// measures that inertness rather than leaving it assumed, so the day one of
    /// them does get enumerated (a binding that both overrides the feed and
    /// selects a recipe), the term starts doing work and somebody is told.
    public static let vendorProbeBackedBindings: Set<String> = [
        net_tunnelblick_tunnelblick.bundleID,
        com_jinghaoshe_qspace_pro.bundleID,
        com_depthpicture_PixPin.bundleID.lowercased(),
        com_omnigroup_OmniDiskSweeper.bundleID.lowercased(),
        OrbStackChannel.bundleID.lowercased(),
        AlfredChannel.bundleID.lowercased(),
        DockerDesktopChannel.bundleID,
        com_nebula_clashmi.bundleID,
        TailscaleChannel.bundleID.lowercased(),
        CapCutChannel.bundleID.lowercased(),
        WindscribeChannel.bundleID.lowercased(),
        PrivateInternetAccessChannel.bundleID,
        SuperconductorChannel.bundleID.lowercased(),
        AthasChannel.bundleID,
        CuaDriverChannel.bundleID.lowercased(),
        CindyChannel.globalBundleID.lowercased(),
        CindyChannel.chinaBundleID.lowercased(),
        OpenScreenSharingChannel.bundleID.lowercased(),
        me_saffer_sill_mac.bundleID,
        TextMateChannel.bundleID.lowercased(),
        MaestroChannel.bundleID.lowercased(),
        dev_recordly_app.bundleID,
        com_github_wox.bundleID,
        com_dbx_app.bundleID,
        _2dust_v2rayN.bundleID.lowercased(),
        niteo_co_Pareto.bundleID.lowercased(),
        ClaudeDesktopChannel.bundleID,
        xyz_nextalone_nagram_desktop.bundleID,
    ]

    /// Every feed address a binding hands out as its `feedOverride`, one case per
    /// app and channel, for `duo verify`'s feed sweep.
    ///
    /// Derived from `allResolutions` rather than listed: that is already the one
    /// machine-independent enumeration of these resolvers, built by calling each
    /// one's pure function, so the address is still written once — in its
    /// channel file, which the runtime reads through the same function. A second
    /// list here could be short by one, and a feed nothing sweeps is the state
    /// this exists to end.
    ///
    /// Only exact duplicates fold — Fork's Develop feed comes back for both `2`
    /// and an absent preference. Two addresses for one app and channel would
    /// stay two cases sharing an id, which `ChannelFeedRegistryTests` refuses.
    ///
    /// iTerm2's addresses come from the bundle at runtime; `allResolutions`
    /// enumerates them from a stable build's own
    /// (`ITerm2Channel.stableBundleFeeds`), so those are what is swept.
    public static var feedVerificationCases: [SparkleFeedCatalog.VerificationCase] {
        var seen = Set<String>()
        return allResolutions.compactMap { binding in
            guard let feed = binding.resolved.feedOverride,
                  !feedsNotSwept.contains(binding.bundleID.lowercased())
            else { return nil }
            let entry = SparkleFeedCatalog.VerificationCase(
                bundleID: binding.bundleID, kind: .channel, feed: feed, declared: nil,
                resolution: binding.resolved)
            return seen.insert("\(entry.recipeID) \(feed.absoluteString)").inserted ? entry : nil
        }
        .sorted { $0.recipeID < $1.recipeID }
    }

    /// Bindings whose `feedOverride` is not swept, lower-cased.
    ///
    /// CleanShot's feed is built from the user's licence key. `allResolutions`
    /// holds it with `CleanShotChannel.placeholderActivationKey`, which that
    /// type says is never used to build a request, and a sweep has no real key
    /// to send.
    static let feedsNotSwept: Set<String> = [CleanShotChannel.bundleID.lowercased()]
}
