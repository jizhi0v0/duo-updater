import Foundation
import CoreServices

/// Discovers installed `.app` bundles and reads the Info.plist metadata we
/// need for update checks. Pure filesystem work — no network, no UI.
public struct AppScanner: Sendable {
    /// DuoUpdater updates itself through Sparkle now, via an app-level "Check for
    /// Updates…" flow. Keeping it in the generic scanned-app list creates a
    /// second, conflicting surface ("Restart", "Update") driven by filesystem /
    /// LaunchServices heuristics that were never meant for the host app itself.
    /// Exclude it from the managed-app inventory entirely.
    private static let duoUpdaterBundleID = "com.duoupdater.app"

    /// Directories we look in. We deliberately skip `/System/Applications`:
    /// those ship with macOS and are updated by Software Update, not us.
    public let locations: [URL]

    /// The built-in scan roots. Exposed `static` so the UI can show what's already
    /// covered (and dedupe user-added folders against it) and the FS watcher can
    /// watch the same set, without duplicating the list.
    ///
    /// We deliberately skip `/System/Applications`. Input methods install as `.app`
    /// bundles OUTSIDE `/Applications` — a separate OS class (`/Library/Input
    /// Methods`, system-wide, root-owned; the per-user `~/Library/Input Methods`).
    /// They carry a normal Info.plist with a version, so the same `readApp` filter
    /// applies; we scan them so an IME like WeType (微信输入法) can be version-checked
    /// via its VendorProbe recipe. Sourceless IMEs fall to "unknown" like any other
    /// app without a feed — acceptable noise for the coverage.
    public static var defaultLocations: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true),
            home.appendingPathComponent("Library/Input Methods", isDirectory: true)
        ]
    }

    /// Which apps JetBrains Toolbox manages — read once per scan from its
    /// `state.json` so we can tag installs as Toolbox-managed.
    private let toolbox: ToolboxInventory

    /// TestFlight's macOS builds — read once per scan from its local DB so we can
    /// tag installs as TestFlight-managed (and keep them out of the MAS path).
    private let testflight: TestFlightInventory

    private let preferredLanguages: [String]

    /// Where `readApp` gets an app's user-chosen channel. Always
    /// `ChannelBinding.resolve` outside tests.
    ///
    /// A seam because that answer is the one field of a row that is not a pure
    /// function of the bundle: it is a live read of another app's preferences,
    /// bounded by a deadline, and on a Mac where macOS holds that read behind the
    /// AppData consent gate it can come back on one pass and time out on the next.
    /// `scopedScanMatchesTheFullScanRowForRow` failed exactly that way on CI
    /// (CotEditor, 2026-10-09): the full scan read `.beta`, the scoped re-read
    /// three seconds later hit the 2s deadline while the kernel held the open for
    /// approval. A test comparing two scans injects a deterministic answer here
    /// so it compares what the scanner does with the binding, not how the gate
    /// felt that second.
    let channelBinding: @Sendable (
        _ bundleID: String?, _ bundleFeeds: [String: URL], _ bundleStrings: [String: String], _ bundleURL: URL
    ) -> ResolvedChannel?

    /// - extraLocations: user-added folders appended to the built-in roots (see
    ///   `Preferences.customScanPaths`). Each should be a directory that *contains*
    ///   `.app` bundles, so apps installed outside the standard locations — a
    ///   developer build folder, a third-party tool dir — get version-checked too.
    public init(
        locations: [URL]? = nil,
        extraLocations: [URL] = [],
        toolbox: ToolboxInventory = ToolboxInventory(),
        testflight: TestFlightInventory = TestFlightInventory(),
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        self.init(
            locations: locations, extraLocations: extraLocations,
            toolbox: toolbox, testflight: testflight,
            channelBinding: { ChannelBinding.resolve(bundleID: $0, bundleFeeds: $1, bundleStrings: $2, bundleURL: $3) },
            preferredLanguages: preferredLanguages)
    }

    /// The above, with the channel read injected. See `channelBinding`.
    init(
        locations: [URL]? = nil,
        extraLocations: [URL] = [],
        toolbox: ToolboxInventory = ToolboxInventory(),
        testflight: TestFlightInventory = TestFlightInventory(),
        channelBinding: @escaping @Sendable (
            _ bundleID: String?, _ bundleFeeds: [String: URL], _ bundleStrings: [String: String], _ bundleURL: URL
        ) -> ResolvedChannel?,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        self.toolbox = toolbox
        self.testflight = testflight
        self.channelBinding = channelBinding
        self.preferredLanguages = preferredLanguages
        self.locations = (locations ?? Self.defaultLocations) + extraLocations
    }

    /// Whether a framework directly under `Contents/Frameworks` carries its own
    /// `Sparkle.framework` — Helium's case, where Sparkle ships inside the
    /// Chromium framework (`Helium Framework.framework/Frameworks/Sparkle.framework`,
    /// through the framework's `Frameworks` symlink into `Versions/Current`).
    ///
    /// One level and no further, on purpose. `FeedDiscovery.containsSparkle` walks
    /// the whole bundle, which is right for a one-off feed question and wrong for a
    /// flag computed for every bundle on every scan: an Electron app has thousands
    /// of entries, and this costs one directory listing plus a `fileExists` per
    /// framework. It also stays out of nested `.app` bundles (Docker's GUI under
    /// `Contents/MacOS` embeds a Sparkle it never uses), which only a walk would
    /// reach.
    static func nestsSparkleOneFrameworkDeep(
        _ bundleURL: URL, fileManager fm: FileManager
    ) -> Bool {
        !nestedSparkleFrameworks(in: bundleURL, fileManager: fm).isEmpty
    }

    /// Every `Sparkle.framework` this app could run its updater from: the usual
    /// `Contents/Frameworks/Sparkle.framework`, and any one framework deep (see
    /// ``nestsSparkleOneFrameworkDeep(_:fileManager:)``). Only the ones that exist.
    ///
    /// Shared so that "does it ship Sparkle" and "is this process its Sparkle
    /// installer" cannot disagree. Helium's `Autoupdate` runs from the nested copy,
    /// and a matcher that knew only the top-level path missed it while the flag
    /// said Sparkle was there.
    public static func sparkleFrameworks(
        in bundleURL: URL, fileManager fm: FileManager = .default
    ) -> [URL] {
        let top = bundleURL.appendingPathComponent("Contents/Frameworks/Sparkle.framework", isDirectory: true)
        return (fm.fileExists(atPath: top.path) ? [top] : [])
            + nestedSparkleFrameworks(in: bundleURL, fileManager: fm)
    }

    private static func nestedSparkleFrameworks(
        in bundleURL: URL, fileManager fm: FileManager
    ) -> [URL] {
        let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: frameworks.path) else { return [] }
        return names.sorted()
            .filter { $0.hasSuffix(".framework") && $0 != "Sparkle.framework" }
            .map {
                frameworks
                    .appendingPathComponent($0, isDirectory: true)
                    .appendingPathComponent("Frameworks/Sparkle.framework", isDirectory: true)
            }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    /// Strip invisible bidi / zero-width formatting marks that some bundles embed in
    /// their display name (e.g. WhatsApp's leading U+200E LEFT-TO-RIGHT MARK). These
    /// are presentational only — they never belong to the logical name and break any
    /// literal comparison against the same name rendered without them. We remove the
    /// specific bidi controls and zero-width spaces, deliberately leaving ZERO WIDTH
    /// JOINER (U+200D) alone so emoji / Indic-script names keep rendering correctly,
    /// then trim surrounding whitespace.
    static func stripInvisibleMarks(_ name: String) -> String {
        let marks: Set<Unicode.Scalar> = [
            "\u{200B}",  // ZERO WIDTH SPACE
            "\u{200E}", "\u{200F}",                          // LRM / RLM
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",  // bidi embeddings/overrides
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",  // bidi isolates
            "\u{FEFF}"   // ZERO WIDTH NO-BREAK SPACE (BOM)
        ]
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.filter { !marks.contains($0) }))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first of these name candidates that survives `stripInvisibleMarks` as
    /// something a user can read, in the caller's order of preference.
    ///
    /// The fallback chain used to be `??`, which only steps past a key that is
    /// **missing** — an *empty* `CFBundleDisplayName` is a perfectly good `String`
    /// and stopped the chain dead. Eudic (欧路词典) ships exactly that: its
    /// top-level `CFBundleDisplayName` is `""` because every real name lives in a
    /// localized `InfoPlist.strings` (`欧路词典` / `EuDic`), so the row rendered
    /// with a blank name while `CFBundleName` ("Eudic") sat right behind it,
    /// unread. `stripInvisibleMarks` can empty a candidate too — a name made only
    /// of bidi marks — so the emptiness test has to be on its *output*, not on the
    /// raw plist value.
    ///
    /// Display names may come from localized bundle resources; callers still
    /// fall back to these raw metadata candidates when no usable translation exists.
    ///
    /// The last candidate is the caller's non-optional backstop (the bundle's
    /// filename); if even that is blank the name is genuinely unknowable and an
    /// empty string is the honest answer.
    static func firstUsableName(_ candidates: String?...) -> String {
        for candidate in candidates {
            guard let candidate else { continue }
            let cleaned = stripInvisibleMarks(candidate)
            if !cleaned.isEmpty { return cleaned }
        }
        return ""
    }

    /// The Mac App Store receipt environment for a bundle, from Spotlight metadata
    /// (`kMDItemAppStoreReceiptType`): "Production" for a store purchase,
    /// "ProductionSandbox" for a TestFlight build. Returns nil when Spotlight has
    /// no value (indexing off / not yet indexed), so the caller can fall back to
    /// the TestFlight DB rather than mis-tagging.
    static func appStoreReceiptType(_ bundleURL: URL) -> String? {
        guard let item = MDItemCreate(nil, bundleURL.path as CFString) else { return nil }
        return MDItemCopyAttribute(item, "kMDItemAppStoreReceiptType" as CFString) as? String
    }

    /// Whether a wrapped iPhone/iPad bundle was installed by TestFlight, read from
    /// the store metadata the installer leaves beside the inner bundle.
    ///
    /// The receipt signal `readApp` prefers cannot answer for a wrapped bundle, and
    /// not because of the `!isiOSAppOnMac` guard in front of it: measured
    /// 2026-09-08 across all three iOS-on-Mac apps on one machine — two installed
    /// by TestFlight, one bought from the store — `kMDItemAppStoreReceiptType` is
    /// null on every one and no `_MASReceipt` exists anywhere in any of the three
    /// bundles. There is nothing there to read. So this plist is the only local
    /// evidence, and without it a TestFlight-only app falls through to `isMASApp`
    /// and gets probed against a store listing that does not exist — the home
    /// storefront plus seven fallbacks, every scan, forever (#456).
    ///
    /// ⚠️ **Undocumented private format.** No Apple documentation describes these
    /// keys (searched 2026-09-08; the Xamarin page of the same filename documents
    /// the *Ad Hoc* metadata a developer writes into an IPA, which is a different
    /// file). The shape below is what those three installs actually carried: the
    /// two TestFlight ones had identical 23-key sets including both keys read here,
    /// while the store one had neither and instead carried catalog metadata a
    /// TestFlight build has no way to acquire (`softwareVersionExternalIdentifier`,
    /// `rating`, `releaseDate`, `genre`). n=3, so treat a future OS reshaping this
    /// as expected rather than surprising.
    ///
    /// **Presence is the test, never a value.** What `betaTesterType`'s `2` means is
    /// undocumented too, so nothing here compares against it. Either key alone
    /// suffices, so renaming one does not take the signal with it — and an
    /// unreadable or reshaped plist returns false, which is exactly today's
    /// behaviour. The failure direction is the bug this fixes, never a store copy
    /// mis-tagged as a beta.
    static func wrappedBundleIsTestFlight(_ bundleURL: URL) -> Bool {
        let url = bundleURL.appendingPathComponent("Wrapper/iTunesMetadata.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return false }
        if plist["betaExternalVersionIdentifier"] != nil { return true }
        return (plist["distributorInfo"] as? [String: Any])?["betaTesterType"] != nil
    }

    /// The App Store track id (`kMDItemAppStoreAdamID`) Spotlight has indexed for
    /// a store-installed bundle, used to deep-link to the product page. Returns
    /// nil when absent or zero (sideloaded copies report 0).
    static func appStoreAdamID(_ bundleURL: URL) -> Int? {
        guard let item = MDItemCreate(nil, bundleURL.path as CFString),
              let id = (MDItemCopyAttribute(item, "kMDItemAppStoreAdamID" as CFString) as? NSNumber)?.intValue,
              id != 0 else { return nil }
        return id
    }

    /// Sidecar copies of an app that sit next to the real bundle: the timestamped
    /// backups an app's OWN updater leaves behind (DuoPaste writes
    /// `DuoPaste.backup-20260716-183428.app` beside `DuoPaste.app` on every
    /// self-update), Finder duplicates, and hand-renamed `.old` spares.
    ///
    /// These are complete bundles — real Info.plist, real marketing version, same
    /// bundle id — so nothing else in `readApp` filters them out. Left in, each one
    /// becomes its own row offering its own "Update" button, which is both noise
    /// (three identical DuoPaste rows) and a hazard: installing into
    /// `DuoPaste.backup-….app` would write a fresh build to a dead path and breed
    /// yet more zombie copies. Match on the bundle FILENAME only — the name is what
    /// marks a copy; its contents are indistinguishable from the original.
    static func isSidecarCopy(_ bundleURL: URL) -> Bool {
        let base = bundleURL.deletingPathExtension().lastPathComponent
        // `Name.backup-<stamp>` / `Name.backup` / `Name.old` — updater and manual spares.
        if base.range(of: #"\.(backup|old)([-_.].*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        // Finder duplicates: "Name copy", "Name copy 2", and the zh-Hans forms
        // ("Name 副本", "Name 的副本 2"). Anchored at the end after a separator so an
        // app legitimately named e.g. "Copy" is untouched.
        if base.range(of: #"\scopy(\s\d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if base.range(of: #"\s(的)?副本(\s?\d+)?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// Collapse byte-identical duplicate installs: the SAME app (bundle id +
    /// channel) at the SAME version (marketing + build) found in two places — e.g.
    /// a copy in `~/Applications` shadowing the one in `/Applications`.
    ///
    /// Deliberately narrow. Two installs sharing a bundle id are NOT inherently
    /// duplicates: the JetBrains-Toolbox Android Studio installs (Otter + Koala)
    /// both carry `com.google.android.studio` and both must keep their own row (see
    /// `InstalledApp.id`), as do Firefox Stable and Beta, which share
    /// `org.mozilla.firefox` and are told apart only by channel. Requiring an exact
    /// version match too means those all survive, while a true clone — nothing to
    /// distinguish it but its path — folds into one row. First one wins, so scan
    /// order (`/Applications` before `~/Applications`) decides the keeper.
    static func dedupeIdenticalInstalls(
        _ apps: [InstalledApp], caskroomPaths: [String] = BrewLocalInventory.defaultCaskroomPaths
    ) -> [InstalledApp] {
        struct Key: Hashable {
            let bundleID: String
            let channel: ReleaseChannel
            let version: String
            let build: String
            let owner: InstalledApp.RecipeOwner?
        }
        var caskOwners: [String: [String: Set<InstalledApp.RecipeCask>]] = [:]
        var seen = Set<Key>()
        return apps.compactMap { copy in
            guard let bundleID = copy.bundleID else { return copy }
            var app = copy
            var owner: InstalledApp.RecipeOwner?
            if let token = app.recipeCaskToken {
                if caskOwners[token] == nil {
                    caskOwners[token] = ThirdPartyCaskSource.appOwners(for: token, in: caskroomPaths)
                }
                let path = app.path.standardizedFileURL.resolvingSymlinksInPath().path
                let receipts = caskOwners[token]?[path] ?? []
                app.scannedRecipeCasks = receipts.filter { copy.acceptsCask($0.name) }
                owner = app.scannedRecipeOwner
            }
            let key = Key(bundleID: bundleID, channel: app.releaseChannel,
                          version: app.shortVersion ?? "", build: app.buildVersion ?? "", owner: owner)
            return seen.insert(key).inserted ? app : nil
        }
    }

    /// True when `InstalledApp.buildVersion` for this app is not its `CFBundleVersion`.
    ///
    /// Two cases, for opposite reasons. Xcode: its published build (`27A5237l`)
    /// lives in `version.plist`, and that is the number worth showing, so the scan
    /// stores it in place of the bundle's own. 豆包输入法: its `CFBundleVersion` is a
    /// flat `1` on every build, and the number the vendor actually versions by sits
    /// in a custom Info.plist key. Anything keyed on the raw build — TestFlight's
    /// database is — has to know that and not use the stored value.
    public static func buildVersionIsOverridden(bundleID: String?) -> Bool {
        bundleID == Self.xcodeBundleID || bundleID == Self.doubaoImeBundleID
    }

    public static let xcodeBundleID = "com.apple.dt.Xcode"
    public static let doubaoImeBundleID = "com.bytedance.inputmethod.doubaoime"
    /// HyperFrames and HyperFrames Canary (two apps, one per channel). See
    /// `hyperFramesBuildNumber`.
    public static let hyperFramesBundleIDs: Set<String> = [
        "dev.hyperframes.desktop", "dev.hyperframes.desktop.canary",
    ]

    /// Fold a completed TestFlight inventory into apps that were already scanned.
    ///
    /// The inventory read can block on macOS's app-data privacy prompt, so the app
    /// intentionally scans first with an empty inventory. Once the read succeeds we
    /// only need to correct store provenance: every other field came from the same
    /// bundle and is independent of TestFlight. Rebuilding those fields here avoids
    /// a second full directory/plist/receipt/channel scan.
    public static func applyingTestFlightInventory(
        _ inventory: TestFlightInventory,
        to apps: [InstalledApp]
    ) -> [InstalledApp] {
        apps.map { app in
            // TestFlight's database is keyed on the raw `CFBundleVersion`, which is
            // what `readApp` matched against. `InstalledApp.buildVersion` is not
            // always that value — where a build is overridden it carries the number
            // the user should see instead, and asking the database with it would be
            // asking a different question than the scan asked. Nothing overridden is
            // distributed through TestFlight today, so this declines rather than
            // guessing; the raw value is not recoverable from an already-scanned app.
            let matchable = !Self.buildVersionIsOverridden(bundleID: app.bundleID)
            // The iOS half mirrors `readApp`'s: a wrapped bundle's TestFlight rows
            // are filed under the iOS platform, so the mac-only lookup can never
            // see them. Both halves are needed here and not just in `readApp`,
            // because this is the pass that runs once the privacy gate is finally
            // answered — the first scan deliberately ran with an empty inventory.
            let isTestFlight = app.isTestFlightApp || (matchable && (
                inventory.isManaged(bundleID: app.bundleID, installedBuild: app.buildVersion)
                || (app.isiOSAppOnMac && inventory.hasInstalledIOSBuild(
                    bundleID: app.bundleID, installedBuild: app.buildVersion))))
            guard isTestFlight, !app.isTestFlightApp else { return app }

            return InstalledApp(
                name: app.name,
                bundleID: app.bundleID,
                shortVersion: app.shortVersion,
                buildVersion: app.buildVersion,
                vendorBuildVersion: app.vendorBuildVersion,
                vendorBuildDate: app.vendorBuildDate,
                path: app.path,
                isMASApp: false,
                isiOSAppOnMac: app.isiOSAppOnMac,
                isToolboxManaged: app.isToolboxManaged,
                isTestFlightApp: true,
                sparkleFeedURL: app.sparkleFeedURL,
                electronUpdate: app.electronUpdate,
                myGoUpdate: app.myGoUpdate,
                sparkleFeedHeaders: app.sparkleFeedHeaders,
                sparkleChannelNames: app.sparkleChannelNames,
                sparkleEdPublicKey: app.sparkleEdPublicKey,
                hasSelfUpdater: app.hasSelfUpdater,
                hasSparkleUpdater: app.hasSparkleUpdater,
                releaseChannel: app.detectedReleaseChannel,
                channelIsAuthoritative: app.channelIsAuthoritative,
                toolboxInstalledBuild: app.toolboxInstalledBuild,
                // A receipt-backed app already paid this Spotlight read in the first
                // scan. The fallback covers a DB-matched bundle with no receipt.
                appStoreAdamID: app.appStoreAdamID ?? appStoreAdamID(app.path),
                runtime: app.runtime,
                linkedFrameworks: app.linkedFrameworks,
                buildSDK: app.buildSDK,
                metadataName: app.metadataName
            )
        }
    }

    /// Scan all configured locations and return the apps found, sorted by name.
    ///
    /// Each location is read one level deep: the `.app` bundles directly inside
    /// it, plus the bundles directly inside any plain folder there. Vendor
    /// installers park suites that way (`/Applications/Adobe Photoshop
    /// 2025/Adobe Photoshop 2025.app`) and people sort their own apps into
    /// folders the same way (`/Applications/MyApps/…`). One folder — not a
    /// recursive walk: `Vendor/Product/App.app` is a second level this
    /// deliberately does not reach, because a user's own tree below that is what
    /// a custom scan folder is for, and every extra level multiplies the noise
    /// from uninstallers and helper bundles. Bundles are never opened: a nested
    /// helper inside an app is that app's business (see `readApp`).
    public func scan() -> [InstalledApp] {
        let fm = FileManager.default
        var pass = EntryPass()
        var apps: [InstalledApp] = []
        // A folder that is itself a root is read once, as a root. `/Applications/
        // Utilities` is both.
        let roots = Set(locations.map { $0.standardizedFileURL.path })

        for dir in locations {
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                if let app = admit(entry, pass: &pass) {
                    apps.append(app)
                    continue
                }
                guard !roots.contains(entry.standardizedFileURL.path),
                      Self.isPlainFolder(entry),
                      let nested = try? fm.contentsOfDirectory(
                        at: entry,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                      )
                else { continue }
                for child in nested {
                    if let app = admit(child, pass: &pass) {
                        apps.append(app)
                    }
                }
            }
        }

        apps = finish(apps, pass: pass)
        Log.scan.info("scanned \(self.locations.count, privacy: .public) locations, one folder deep → \(apps.count, privacy: .public) apps")
        return apps
    }

    /// Whether a location's entry is a folder worth reading one level into: not a
    /// bundle (`.app` entries were already offered to `admit`), not a symlink
    /// (following one risks a loop, and a link to `/System` would only produce
    /// copies `admit` drops), not a `.localized` resources folder (Chrome keeps
    /// its web-app shims in `~/Applications/Chrome Apps.localized` — they launch
    /// a browser, they do not update themselves, and listing them is the noise
    /// #1759 asks to remove, not add), and in fact a directory.
    static func isPlainFolder(_ url: URL) -> Bool {
        guard url.pathExtension != "app" else { return false }
        guard !url.lastPathComponent.hasSuffix(".localized") else { return false }
        guard let values = try? url.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    /// Re-read a known set of bundles — the per-row form of `scan()`, for a
    /// recheck of one app (or a handful) that should not pay for a sweep of every
    /// location on the machine (issue #226). Each URL goes through exactly the
    /// entry rules a directory listing goes through (`admit`), then the same
    /// dedupe and sort (`finish`), so the row that comes back is the row the full
    /// scan would have produced for that bundle. `locations` is not consulted.
    ///
    /// A bundle that is gone yields nothing: `readApp` finds no Info.plist and the
    /// URL simply contributes no row. Callers rely on that — "missing from the
    /// result" is how `recheckMany` reports "uninstalled since the last scan".
    ///
    /// On `dedupeIdenticalInstalls`: a row the caller holds already survived the
    /// dedupe of the full scan it came from, and the clone it would have folded
    /// into (or that folded into it) sits at a different path that is not in this
    /// list — so re-reading the row alone returns the row. The dedupe still runs
    /// here so a caller that does hand over two clones gets the full scan's
    /// first-wins answer in list order, not two rows.
    ///
    /// One rule a directory listing applies that this cannot: `.skipsHiddenFiles`.
    /// A dot-prefixed bundle passed here explicitly is read. No row can come from
    /// one, so the App's recheck never meets the difference.
    public func scan(bundlesAt bundles: [URL]) -> [InstalledApp] {
        var pass = EntryPass()
        var apps: [InstalledApp] = []
        for bundle in bundles {
            // A directory listing hands `admit` directory URLs (trailing slash), and
            // that URL becomes `InstalledApp.path` — the row's `Hashable` identity.
            // A caller building the URL by hand gets the same value only if it is
            // shaped the same way; `path` strips the slash, so the difference is
            // invisible in logs and in `id`, and visible only to `==`.
            let asDirectory = URL(fileURLWithPath: bundle.path, isDirectory: true)
            if let app = admit(asDirectory, pass: &pass) {
                apps.append(app)
            }
        }
        apps = finish(apps, pass: pass)
        Log.scan.info("re-read \(bundles.count, privacy: .public) bundle(s) → \(apps.count, privacy: .public) apps")
        return apps
    }

    /// Bookkeeping that spans one pass of `admit` calls: the resolved paths already
    /// taken, and how many sidecar bundles were turned away (logged once).
    private struct EntryPass {
        var seen = Set<String>()
        var skippedSidecars = 0
    }

    /// The per-entry rules, in one place so `scan()` and `scan(bundlesAt:)` cannot
    /// drift: `.app` only, sidecar names turned away, symlinks resolved, anything
    /// under `/System/` skipped, one row per resolved path, then `readApp`.
    private func admit(_ entry: URL, pass: inout EntryPass) -> InstalledApp? {
        guard entry.pathExtension == "app" else { return nil }
        // A backup/duplicate bundle parked next to the real app — same id,
        // same everything, just a dead path. Checked on the ORIGINAL entry
        // name (pre-symlink-resolution): that's the name that marks it.
        if Self.isSidecarCopy(entry) {
            pass.skippedSidecars += 1
            return nil
        }
        // Resolve symlinks: /Applications/Utilities often links Apple
        // system apps out of /System (e.g. Feedback Assistant). Those are
        // OS-managed by Software Update, not us — skip them, and dedupe on
        // the real path so a symlink can't smuggle one back in.
        let resolved = entry.resolvingSymlinksInPath()
        if resolved.path.hasPrefix("/System/") { return nil }
        guard pass.seen.insert(resolved.path).inserted else { return nil }
        // Release the temporary plist and executable section buffers before
        // reading the next bundle. Both full and scoped scans use this path.
        return autoreleasepool { readApp(at: resolved) }
    }

    /// The whole-pass rules that follow `admit`: collapse identical installs,
    /// report the sidecars turned away, sort by name.
    private func finish(_ apps: [InstalledApp], pass: EntryPass) -> [InstalledApp] {
        let deduped = Self.dedupeIdenticalInstalls(apps)
        if pass.skippedSidecars > 0 {
            Log.scan.info("skipped \(pass.skippedSidecars, privacy: .public) sidecar backup/duplicate bundle(s)")
        }
        return deduped.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Read one `.app` bundle into an `InstalledApp`, or nil if it has no
    /// readable Info.plist.
    /// Whether `readApp` would make `bundleURL` a row by the rules that drop a
    /// bundle outright: a readable Info.plist (the wrapped iOS layout's
    /// included) with a version the app can display. For Homebrew's cask surface, which
    /// must list a cask whose app gets no row (`BrewFormulaService.caskFacts`)
    /// — one that is gone, or that has no version — without running a scan.
    static func hasRow(_ bundleURL: URL) -> Bool {
        let infoURL = BundleLayout.infoPlistURL(for: bundleURL, fileManager: .default)
        guard
            let data = try? Data(contentsOf: infoURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        return visibleVersion(in: plist) != nil
    }

    private static func visibleVersion(in plist: [String: Any]) -> String? {
        if let marketing = VersionSide.plistVersionField(plist["CFBundleShortVersionString"]) {
            return marketing
        }
        // Cockos uses CFBundleVersion for LICEcap's public release number.
        guard plist["CFBundleIdentifier"] as? String == com_cockos_LICEcap.bundleID else { return nil }
        return VersionSide.plistVersionField(plist["CFBundleVersion"])
    }

    func readApp(at bundleURL: URL) -> InstalledApp? {
        let fm = FileManager.default

        // iPhone/iPad apps running on Apple Silicon are "wrapped": the outer
        // `.app` has no `Contents/`, and the real bundle sits at
        // `Wrapper/<Inner>.app` (a flat iOS layout) behind a `WrappedBundle`
        // symlink. Read the Info.plist from there. Without this, the outer
        // bundle has no readable Info.plist and the app is silently dropped.
        let wrappedBundle = bundleURL.appendingPathComponent("WrappedBundle")
        let isiOSAppOnMac = fm.fileExists(atPath: wrappedBundle.path)
        let infoURL = BundleLayout.infoPlistURL(for: bundleURL, fileManager: fm)

        guard
            let data = try? Data(contentsOf: infoURL),
            let plist = try? PropertyListSerialization.propertyList(
                from: data, format: nil
            ) as? [String: Any]
        else { return nil }

        // Exclude versionless helper/background bundles (URL handlers, login
        // items) that would only ever show as permanent "unknown" noise.
        guard var shortVersion = Self.visibleVersion(in: plist) else { return nil }

        // Some bundles wrap their display name in invisible bidi/zero-width marks —
        // WhatsApp's `CFBundleDisplayName` is "\u{200E}WhatsApp" (a leading LEFT-TO-RIGHT
        // MARK) so the name renders LTR regardless of locale. Those marks are purely
        // presentational and never part of the logical name, yet they poison every
        // literal comparison against text rendered *without* them — most visibly the
        // App Store AX updater's `heroOwns`/row matching, which then "can't find the
        // update button". Strip them so the canonical name matches everywhere.
        let metadataName = Self.firstUsableName(
            plist["CFBundleDisplayName"] as? String,
            plist["CFBundleName"] as? String,
            bundleURL.deletingPathExtension().lastPathComponent
        )
        let displayName = Self.firstUsableName(
            LocalizedAppName.read(
                at: bundleURL, preferredLanguages: preferredLanguages,
                fallbackDisplayName: plist["CFBundleDisplayName"] as? String),
            metadataName)

        // Wrapped iOS apps can only come from the Mac App Store; native Mac apps
        // carry a `_MASReceipt` when bought there. TestFlight builds ALSO carry a
        // `_MASReceipt`, so we must decide TestFlight first and exclude it from the
        // MAS flag — else a TestFlight app would be checked against the App Store's
        // stable track. Wrapped iOS apps have no `Contents/` — their MAS provenance
        // is implied by the wrapper itself, so we never look for a
        // `Contents/_MASReceipt` there (that path can't exist).
        var bundleID = plist["CFBundleIdentifier"] as? String
        /// Set only for WeChat DevTools, from its `package.json` (see below).
        var weChatDevToolsChannel: ReleaseChannel?
        let buildVersion = VersionSide.plistVersionField(plist["CFBundleVersion"])
        if bundleID == Self.duoUpdaterBundleID { return nil }

        // WeChat DevTools (微信开发者工具) keeps its real identity OUT of Info.plist.
        // Its 2.02 rewrite moved from NW.js to Electron and shipped Electron's stock
        // plist verbatim: every 2.02 build — Stable, RC and Nightly alike — reports
        // `com.github.Electron` and version `36.6.0` (the Electron runtime version,
        // not the tool's). 2.01 at least had `com.tencent.webplusdevtools`, but its
        // own version lives in a different file too. Both the true version
        // ("2.02.2608040") and the channel (`versionType`) sit in the app's bundled
        // `package.json`, the same file the app itself reads — so we read it and
        // file the app under the id its INSTALLER declares
        // (`com.tencent.wechatdevtools`), which is stable across both eras and,
        // unlike `com.github.Electron`, cannot collide with any other Electron app
        // whose vendor was equally careless. Keying the recipes on the stock id
        // instead would make every such app a candidate for WeChat's installer.
        //
        // Scoped to the two known ids plus the bundle name so no other app pays a
        // file probe; the `package.json`'s own `appname` is what actually confirms
        // the match.
        if bundleID == Self.weChatDevToolsElectronBundleID
            || bundleID == Self.weChatDevToolsLegacyBundleID
            || (plist["CFBundleName"] as? String) == Self.weChatDevToolsAppName,
           let identity = Self.weChatDevToolsIdentity(in: bundleURL) {
            bundleID = Self.weChatDevToolsBundleID
            shortVersion = identity.version
            weChatDevToolsChannel = identity.channel
        }
        // Mattermost's macOS plist coerces prerelease versions to plain numbers.
        // Its bundled package.json retains the version the updater itself reads.
        // Restore only a validated same-base version, scoped to this product, so
        // RC/nightly copies cannot silently enter the stable source stack.
        // History: docs/app-audits/Mattermost-Desktop.md#历史与实测
        if let version = MattermostBuild.version(
            in: bundleURL, bundleID: bundleID, plistVersion: shortVersion) {
            shortVersion = version
        }
        let feishuVersion = FeishuBuild.version(in: bundleURL, bundleID: bundleID)
        if let feishuVersion { shortVersion = feishuVersion }
        let hasReceipt = !isiOSAppOnMac && fm.fileExists(
            atPath: bundleURL.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        // Primary TestFlight signal: the receipt ENVIRONMENT. A TestFlight build
        // carries a sandbox receipt ("ProductionSandbox"); an App Store purchase a
        // "Production" one. Unlike matching the installed build against TestFlight's
        // cached DB, this is local and never stale — it still recognizes a
        // TestFlight install whose build has OUTRUN the DB (Paste on 18771 while the
        // DB still lists 18655 → the old DB-only check fell through to the MAS path
        // and got compared against the App Store stable track). Fall back to the DB
        // match when the type is unreadable (e.g. Spotlight indexing off).
        //
        // ⚠️ This clause distinguishes a TestFlight copy from a store copy of an app
        // the user merely has TestFlight access to — but only on its own. It cannot
        // do so from inside this `||`: a "Production" receipt makes THIS term false
        // and every later term is still free to make the whole thing true. This
        // comment used to claim the distinction as a property of the result, and it
        // is not one. `cam.thescreen`, measured 2026-09-12, is what that cost — see
        // `TestFlightInventory.isManaged`, which is the term that fired.
        //
        // The two `isiOSAppOnMac` clauses exist because NEITHER of the other two
        // can answer for a wrapped bundle: there is no receipt to read (measured —
        // see `wrappedBundleIsTestFlight`), and a wrapped app's TestFlight rows are
        // filed under the iOS platform, which `isManaged` deliberately does not
        // look at. Both are scoped to wrapped bundles rather than asked of
        // everything, so the native-Mac path — which the receipt signal already
        // answers correctly, verified on two TestFlight Mac apps making zero
        // network requests — is left exactly as it was. They are kept as two
        // clauses, not one, because their failure modes do not overlap: the plist
        // is local but privately formatted, the DB is documented by its own schema
        // but sits behind the app-data privacy gate and lags real installs.
        //
        // Both DB clauses ask whether TestFlight says this build is installed HERE
        // (`ZINSTALLSTATUSRAW = 1`), not merely whether the user has access to it —
        // so neither promotes a store copy of an app the user also happens to
        // beta-test, even when the two carry the same build number. See
        // `hasInstalledIOSBuild` and `isManaged`.
        //
        // ⚠️ That was true of the iOS clause only until 2026-09-12. The mac clause
        // (`isManaged`) read a table of every mac row the DB held, installed or
        // not, while this comment — singular, "The DB clause" — pointed at the iOS
        // one as if it spoke for both. On a schema with no `ZINSTALLSTATUSRAW` the
        // mac clause still fails open to that older behaviour by design, so the
        // sentence above is a statement about the common case, not a guarantee.
        let isTestFlight =
            (hasReceipt && Self.appStoreReceiptType(bundleURL) == "ProductionSandbox")
            || (isiOSAppOnMac && Self.wrappedBundleIsTestFlight(bundleURL))
            || testflight.isManaged(bundleID: bundleID, installedBuild: buildVersion)
            || (isiOSAppOnMac && testflight.hasInstalledIOSBuild(
                bundleID: bundleID, installedBuild: buildVersion))
        let isMAS = !isTestFlight && (isiOSAppOnMac || hasReceipt)

        var feedURL: URL?
        if let feed = plist["SUFeedURL"] as? String {
            feedURL = URL(string: feed.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // An app can ship Sparkle and set its feed up in code, which this read
        // cannot see. `SparkleFeedCatalog` supplies the address for those, and
        // ONLY when the bundle named none itself — it is a missing-address
        // fill-in, not a redirect. Crucially it does NOT make the channel
        // authoritative the way `ChannelBinding` below does, so the channel is
        // still inferred from the feed's own items. See the type's doc comment.
        //
        // Not for a store copy. Both of the addresses below are OURS, not the
        // bundle's, and inventing one for a copy the App Store owns is not the
        // scanner's business.
        //
        // Belt and braces since `UpdateChecker` gained its store gate: a store
        // copy no longer reaches `SparkleAppcastSource` at all, so the address
        // would be inert anyway. Kept because these two lines are about what the
        // scanner is entitled to WRITE DOWN, which is a separate question from
        // which source is entitled to answer.
        //
        // Deliberately NOT extended to the bundle's own `SUFeedURL` read above.
        // That read records what the bundle says — a fact, not a decision — and
        // the decision now lives in one place, the gate.
        //
        // (Two earlier versions of this comment argued the split from Keka — first
        // "Keka is a store copy carrying one", then "It is not: Developer
        // ID-signed, no `_MASReceipt`". Both are true, of different machines:
        // measured 2026-09-12, one Mac's Keka 1.6.7 has a 2026-07-01
        // `_MASReceipt` and `SUFeedURL = https://u.keka.io`, another's is
        // Developer ID with no receipt. An `ls` settles which copy is in front of
        // you and nothing more, which is the whole point — a store copy carrying
        // a feed is a real arrangement, so this branch has to be right for both.)
        if feedURL == nil, !isMAS {
            feedURL = SparkleFeedCatalog.feed(forBundleID: bundleID, installedVersion: shortVersion)
        }
        // The narrower gap: the bundle DOES name a feed, and the vendor stopped
        // publishing to it. Matched on the dead address itself, not on the bundle
        // id, so the entry stops applying the moment the app names anything else —
        // see `SparkleFeedCatalog.replacement`. Placed
        // after the fill-in because a fill-in address is ours already and has
        // nothing to supersede, and before `ChannelBinding` below because a
        // binding's `feedOverride` is a channel decision and still outranks this.
        //
        // `!isMAS` for the reason above, and it bites harder here than on the
        // fill-in: today's one superseded entry is PDF Expert, which ships on the
        // Mac App Store as well as direct. Left alone, a store copy naming the dead
        // address resolves a frozen 2022 feed and reads "up to date"; redirected to
        // the live one it would be offered a direct .zip instead.
        if !isMAS, let live = SparkleFeedCatalog.replacement(
            forBundleID: bundleID, declaredFeed: feedURL, installedVersion: shortVersion) {
            feedURL = live
        }

        // Update ownership deliberately stays with the scanned install bundle.
        // `AppRuntimeDetector.interfaceBundle` may descend into a nested GUI to
        // describe its runtime, but that GUI cannot lend updater metadata to its
        // wrapper. Docker is the concrete trap: Docker Desktop.app embeds a dormant
        // Squirrel framework, while com.docker.backend.updater owns the real update
        // flow and reads Docker's appcast.json. There is no Docker ShipIt cache.
        // Borrowing the nested marker would opt the outer com.docker.docker bundle
        // into generic ShipIt staging/download probes for a state that cannot exist.
        // Keep electron config, Squirrel, Sparkle and feed facts on `bundleURL`.

        // The electron-builder equivalent, read the same way and for the same
        // reason: it is a file the packager wrote, not something inferred.
        let electronUpdate = ElectronUpdateConfig.read(fromBundleAt: bundleURL)

        // Electron apps that ship Squirrel manage their own updates; flag them
        // so we defer to that channel instead of a (often staler) Homebrew cask.
        // Wrapped iOS apps have no `Contents/` and never ship Squirrel.
        let squirrel = bundleURL.appendingPathComponent("Contents/Frameworks/Squirrel.framework")
        let hasSelfUpdater = !isiOSAppOnMac && fm.fileExists(atPath: squirrel.path)

        // Sparkle gets its own flag rather than joining the one above: see
        // `InstalledApp.hasSparkleUpdater` for why widening `hasSelfUpdater`
        // would change install policy for every Sparkle app on the machine.
        // Read here, next to Squirrel, because a `fileExists` during a scan that
        // already stats this bundle is far cheaper than one per app later.
        let sparkle = bundleURL.appendingPathComponent("Contents/Frameworks/Sparkle.framework")
        let hasSparkleUpdater = !isiOSAppOnMac
            && (fm.fileExists(atPath: sparkle.path)
                || Self.nestsSparkleOneFrameworkDeep(bundleURL, fileManager: fm))

        // For Toolbox-managed apps, show Toolbox's own `displayVersion`: the
        // on-disk `CFBundleShortVersionString` is either truncated (Android Studio
        // "2025.2" for 2025.2.3) or on a divergent track (Air reports its SHIP
        // runtime build "261.617" while Toolbox manages it as Public Preview
        // "261.474" — and the update comparison runs in the Public Preview line).
        // Aligning the display with Toolbox keeps the "from → to" coherent.
        //
        // EXCEPT Air/Fleet (no product code): their update is checked against the
        // Sparkle feed in a 3-part BUILD namespace and the latest surfaces as a raw
        // build (262.43.17). Showing the marketing `displayVersion` ("262.43 Public
        // Preview" → "262.43") there makes the row read "262.43 → 262.43.17" — the
        // installed patch (.15) vanishes and .17 reads as appended. Show the
        // installed BUILD (262.43.15, from Toolbox `state.json`, already in the feed
        // namespace) so from→to stay in one namespace: "262.43.15 → 262.43.17".
        // Xcode's published build (`27A5237l`), which is neither `CFBundleVersion`
        // nor `DTXcodeBuild` — see `effectiveBuildVersion`. nil for everything else.
        let xcodeBuild = bundleID == Self.xcodeBundleID
            ? Self.productBuildVersion(in: bundleURL) : nil

        // 豆包输入法 stamps every build with `CFBundleVersion = 1` and keeps the real
        // one in `Wave Build Version Number` (`90602`, the same number the vendor's
        // download URL carries as `DoubaoImeInstaller_v90602_release.zip`). Note the
        // deliberate absence of a `?? buildVersion` fallback below: if the vendor
        // ever drops that key, the app must go back to comparing marketing versions,
        // NOT compare a remote `90602` against a local `1` — which is a phantom
        // update that never clears. nil here is what routes `evaluate()` back to the
        // marketing branch.
        let doubaoImeBuild = bundleID == Self.doubaoImeBundleID
            ? Self.waveBuildVersionNumber(plist) : nil
        let effectiveBuildVersion: String? = {
            if bundleID == Self.doubaoImeBundleID { return doubaoImeBuild }
            return xcodeBuild ?? buildVersion
        }()

        let hyperFramesBuild = bundleID.map(Self.hyperFramesBundleIDs.contains) == true
            ? Self.hyperFramesBuildNumber(plist) : nil
        let xmindBuild = Self.xmindArchiveBuild(bundleID: bundleID, bundleBuild: buildVersion)
        let dbxBuild = DBXBuild.version(in: bundleURL, bundleID: bundleID, plistVersion: shortVersion)
        let codeBuddyBuild = bundleID == com_tencent_codebuddycn.bundleID
            ? CodeBuddyBuild.version(in: bundleURL) : nil

        let toolboxTool = toolbox.tool(forApp: bundleURL)
        let displayShortVersion: String = {
            // Two Xcodes side by side are indistinguishable by marketing version —
            // 27.0 beta 1, 27.0 beta 5 and eventually 27.0 release all say "27.0",
            // and they share a bundle id and a CFBundleName too. The build is the
            // only thing that separates them without asking the network, so it rides
            // along in the row: "27.0 (27A5194q)".
            if let xcodeBuild { return "\(shortVersion) (\(xcodeBuild))" }
            // HyperFrames' marketing string is `0.1.0` on every build; the row shows
            // the label its About panel shows instead ("b271"), so "from → to"
            // reads "b271 → b272".
            if let hyperFramesBuild { return "b\(hyperFramesBuild)" }
            if !isMAS, !isTestFlight, let release = Self.clashMiReleaseVersion(in: bundleURL, info: plist) {
                return release
            }
            guard let tool = toolboxTool else {
                return Self.cleanedJetBrainsVersion(shortVersion, bundleID: bundleID)
            }
            if tool.productCode == nil, !tool.installedBuild.isEmpty {
                return tool.installedBuild
            }
            return tool.displayVersion.isEmpty
                ? Self.cleanedJetBrainsVersion(shortVersion, bundleID: bundleID)
                : tool.displayVersion
        }()

        // Mozilla apps (Firefox/Thunderbird/forks) bake their channel into
        // `Contents/Resources/application.ini` as `RemotingName` (`firefox-esr`,
        // `thunderbird-beta`, …). It's the ONLY reliable channel signal for them —
        // their installed `CFBundleShortVersionString` drops the `b`/`esr` suffix
        // and Beta/ESR can share `org.mozilla.firefox` with Stable. Read it only for
        // Mozilla bundle ids to avoid an extra file probe on every other app.
        // `BuildID` rides along from the same read — it is what the Mozilla
        // pre-release recipes compare against (see `InstalledApp.vendorBuildVersion`).
        let mozillaINI: (remotingName: String?, buildID: String?) =
            (bundleID?.hasPrefix("org.mozilla") == true)
            ? Self.mozillaApplicationINI(in: bundleURL) : (nil, nil)
        let mozillaRemotingName = mozillaINI.remotingName

        // Release channel (Stable/Beta/Canary/…). Chrome & other Keystone apps
        // declare it explicitly via `KSChannelID`; otherwise we infer it from the
        // bundle id suffix or a channel word in the display name. This gates
        // cross-channel updates downstream (see `ReleaseChannel`).
        var releaseChannel = ReleaseChannel.detectedChannel(
            // Localized display names can hide or introduce words like Beta.
            // Channel inference keeps the original metadata name.
            name: metadataName,
            bundleID: bundleID,
            keystoneChannel: plist["KSChannelID"] as? String,
            // Use the raw marketing version, e.g. Mozilla's "153.0a1".
            version: shortVersion,
            mozillaRemotingName: mozillaRemotingName,
            // Android Studio's only on-disk channel signal is the bundle filename
            // (Stable/Canary/Beta share id, CFBundleName, and a truncated version).
            // See `ReleaseChannel.detect` step 0.5.
            bundleFileName: bundleURL.deletingPathExtension().lastPathComponent,
            // Arc's and Dia's release-candidate builds name their train here.
            // See `ReleaseChannel.detect` step 0.95.
            browserCompanyReleaseType: plist["BCNYReleaseType"] as? String,
            // JetBrains Air's nightly names its train in the feed it bakes in.
            // The bundle's own value, not a catalog replacement for it. See
            // `ReleaseChannel.detect` step 0.97.
            sparkleFeedURL: plist["SUFeedURL"] as? String,
            bundleBuildVersion: buildVersion
        )

        // Some apps hide the user's channel choice in a private preference (no
        // standard Sparkle schema). For those, read it: it gives the authoritative
        // channel and, for feed-swap apps, the channel's feed — otherwise e.g. a
        // Fork Stable user would be checked against the Developer feed and offered
        // a beta build. See `ChannelBinding`.
        var channelIsAuthoritative = false
        var feedHeaders: [String: String] = [:]
        var feedChannelNames: Set<String> = []
        // WeChat DevTools states its channel outright in its own `package.json`
        // (`versionType`), which beats every heuristic `detect` has: the three
        // channels share one bundle id, one app name, and a version string with no
        // channel token in it, so nothing else on disk could tell them apart.
        if let channel = weChatDevToolsChannel {
            releaseChannel = channel
            channelIsAuthoritative = true
        }
        if bundleID == app_uniclipboard_desktop.bundleID {
            releaseChannel = app_uniclipboard_desktop.configuredChannel(for: bundleURL)
            channelIsAuthoritative = true
        }
        // Apifox declares Alpha in its Electron configuration. The feed
        // already reads that track, and the changelog must follow it too.
        if bundleID == cn_apifox_app.bundleID, electronUpdate?.channel == "alpha" {
            releaseChannel = .alpha
            channelIsAuthoritative = true
        }
        // Blender: every build shares the bundle id and a cycle-free version
        // string; the cycle and the commit exist only in the executable. See
        // `BlenderBuildInfo`.
        let blender = bundleID == BlenderBuildInfo.bundleID
            ? BlenderBuildInfo.read(bundleAt: bundleURL) : nil
        if let channel = blender?.channel {
            releaseChannel = channel
            channelIsAuthoritative = true
        }
        // Lapce: the nightly shares the stable id and Info.plist; only the
        // executable names it. See `LapceBuild`.
        if bundleID == LapceBuild.bundleID, let channel = LapceBuild.channel(bundleAt: bundleURL) {
            releaseChannel = channel
            channelIsAuthoritative = true
        }
        // Mixxx records its snapshot track in the main executable.
        if bundleID == MixxxBuild.bundleID,
           let channel = MixxxBuild.channel(bundleAt: bundleURL, version: shortVersion) {
            releaseChannel = channel
            channelIsAuthoritative = true
        }
        // A preference for the direct updater must not redirect a managed copy.
        let skipDirectPreference = (isMAS || isTestFlight)
            && (bundleID?.caseInsensitiveCompare(com_flyingmeat_Acorn8.bundleID) == .orderedSame
                || bundleID?.caseInsensitiveCompare(com_nebula_clashmi.bundleID) == .orderedSame)
        if !skipDirectPreference, let bound = channelBinding(
            bundleID, ChannelBinding.bundleFeeds(fromInfoPlist: plist),
            ChannelBinding.bundleStrings(fromInfoPlist: plist), bundleURL) {
            releaseChannel = bound.channel
            channelIsAuthoritative = true
            if let feed = bound.feedOverride { feedURL = feed }
            feedHeaders = bound.feedHTTPHeaders
            feedChannelNames = bound.sparkleChannelNames
        }

        // Ollama's desktop updater uses the same default endpoint for both
        // release and RC bundles and sends their full installed version.
        if bundleID == com_electron_ollama.bundleID, !isMAS, !isTestFlight {
            releaseChannel = .stable
            channelIsAuthoritative = true
        }

        // One pass over the executable answers "what is this built with", "which of
        // Apple's frameworks does it link" and "against which SDK". The detector
        // decides which binary is the app; the SDK is taken from that one, out of
        // the load commands the detector already had parsed.
        let loadCommands = LoadCommandMemo()
        let runtimeReading = AppRuntimeDetector.read(
            bundleAt: bundleURL, isiOSAppOnMac: isiOSAppOnMac, infoPlist: plist,
            linkedLibraries: loadCommands.linkedLibraries,
            goBuildInfo: loadCommands.goBuildInfo,
            markers: loadCommands.markers, containsConstant: loadCommands.containsConstant)
        let buildSDK = runtimeReading.binary.flatMap(loadCommands.buildSDK)
        // A MyGo app's update feed and key live in its binary, not in a file
        // (`MyGoUpdateConfig`), so they are read from the binary the detector
        // just proved to be MyGo, and only from that one: one section, located by
        // the load commands already parsed.
        let myGoUpdate = runtimeReading.runtime == .mygo
            ? runtimeReading.binary.flatMap(loadCommands.myGoUpdate) : nil

        return InstalledApp(
            name: displayName,
            bundleID: bundleID,
            shortVersion: displayShortVersion,
            buildVersion: effectiveBuildVersion,
            vendorBuildVersion: feishuVersion ?? mozillaINI.buildID ?? blender?.trackCommit
                ?? hyperFramesBuild ?? xmindBuild ?? codeBuddyBuild ?? dbxBuild,
            vendorBuildDate: blender?.builtAt,
            path: bundleURL,
            isMASApp: isMAS,
            isiOSAppOnMac: isiOSAppOnMac,
            isToolboxManaged: toolbox.isManaged(appPath: bundleURL),
            isTestFlightApp: isTestFlight,
            sparkleFeedURL: feedURL,
            electronUpdate: electronUpdate,
            myGoUpdate: myGoUpdate,
            sparkleFeedHeaders: feedHeaders,
            sparkleChannelNames: feedChannelNames,
            sparkleEdPublicKey: (plist["SUPublicEDKey"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            hasSelfUpdater: hasSelfUpdater,
            hasSparkleUpdater: hasSparkleUpdater,
            releaseChannel: releaseChannel,
            channelIsAuthoritative: channelIsAuthoritative,
            toolboxInstalledBuild: toolboxTool.flatMap {
                $0.installedBuild.isEmpty ? nil : $0.installedBuild
            },
            // Only store-installed bundles carry an adamID; skip the metadata
            // read for everything else.
            appStoreAdamID: (isMAS || isTestFlight) ? Self.appStoreAdamID(bundleURL) : nil,
            // Descriptive only — no source, policy or install path reads this. Read
            // here for the same reason the Squirrel/Sparkle probes are: the scan is
            // already stat-ing this bundle and holding its Info.plist.
            runtime: runtimeReading.runtime,
            linkedFrameworks: runtimeReading.frameworks,
            buildSDK: buildSDK,
            metadataName: metadataName
        )
    }

    /// Each executable's load commands, parsed at most once within one bundle's
    /// read. The detector is handed only the library half through its injectable
    /// reader; the SDK half is asked for afterwards about whichever binary it
    /// settled on, which is always one it already read — except a wrapped iOS
    /// app's, which the detector names without reading.
    private final class LoadCommandMemo {
        private var parsed: [String: MachOImports.LoadCommands?] = [:]

        private func commands(at url: URL) -> MachOImports.LoadCommands? {
            if let hit = parsed[url.path] { return hit }
            let read = MachOImports.loadCommands(at: url)
            parsed[url.path] = .some(read)
            return read
        }

        func linkedLibraries(at url: URL) -> Set<String>? {
            commands(at: url).map { Set($0.dylibs.keys) }
        }

        func buildSDK(at url: URL) -> BuildSDK? {
            commands(at: url)?.buildSDK
        }

        func goBuildInfo(at url: URL) -> GoBuildInfo? {
            commands(at: url)?.goBuildInfo.flatMap { GoBuildInfo.read(at: url, section: $0) }
        }

        func markers(at url: URL) -> Set<AppRuntimeDetector.BinaryMarker>? {
            commands(at: url)?.section("__TEXT", "__cstring")
                .flatMap { AppRuntimeDetector.BinaryMarker.read(at: url, section: $0.range) }
        }

        func containsConstant(at url: URL, value: AppRuntimeDetector.RustConstant) -> Bool {
            guard let section = commands(at: url)?.section("__TEXT", "__const") else { return false }
            return AppRuntimeDetector.containsConstant(at: url, section: section.range, value: value)
        }

        func myGoUpdate(at url: URL) -> MyGoUpdateConfig? {
            commands(at: url)?.section("__TEXT", "__rodata")
                .flatMap { MyGoUpdateConfig.read(binaryAt: url, rodata: $0.range) }
        }
    }

    /// JetBrains EAP bundles report a noisy `CFBundleShortVersionString` —
    /// "EAP IU-262.6653.22" (literally "EAP " + the `CFBundleVersion`). While Toolbox
    /// manages the app we show its clean "2026.2" instead; but with Toolbox absent
    /// (a website install, or Toolbox uninstalled) that fallback is gone, so reduce
    /// the raw string to the bare build ("262.6653.22") rather than surfacing the
    /// noise. Only rewrites JetBrains strings of that exact shape — a clean stable
    /// "2026.1.3" (no "EAP "/product-code prefix) passes through untouched.
    static func cleanedJetBrainsVersion(_ raw: String, bundleID: String?) -> String {
        guard bundleID?.hasPrefix("com.jetbrains.") == true else { return raw }
        var s = raw
        if s.hasPrefix("EAP ") { s.removeFirst(4) }
        if let dash = s.firstIndex(of: "-"), dash != s.startIndex,
           s[..<dash].allSatisfy(\.isLetter) {
            s = String(s[s.index(after: dash)...])
        }
        return s
    }

    /// The `RemotingName` from a Mozilla app's `Contents/Resources/application.ini`
    /// (`firefox-esr`, `thunderbird-beta`, `firefox`, …) — the authoritative
    /// channel marker. `application.ini` is a small INI file; we scan it for the
    /// `RemotingName=` line rather than pulling in a parser. Nil when absent.
    /// Xcode is why `CFBundleVersion` isn't always the build to compare on: its
    /// `CFBundleVersion` is an internal serial (`25183.74.15`) and its `DTXcodeBuild`
    /// (`27A5237k`) is a *different* string again — neither is what Apple publishes.
    /// The published build lives in `Contents/version.plist` as `ProductBuildVersion`
    /// (`27A5237l`), which is also what `xcodebuild -version` prints. Verified on two
    /// installed copies: only `ProductBuildVersion` matched the released beta 1 /
    /// beta 5 builds, so comparing on either of the others would mean a permanent
    /// phantom update.
    /// 豆包输入法's real build number, from the custom `Wave Build Version Number`
    /// key in its Info.plist (`"90602"`). The bundle also carries the same number
    /// dotted as `Wave Build Version` (`0.9.6.2`); the flat form is the one the
    /// vendor's own download filenames use, so it is the one that compares. Nil when
    /// the key is absent or not a plain number — see the caller for why nil, and not
    /// `CFBundleVersion`, is the safe answer.
    public static func waveBuildVersionNumber(_ plist: [String: Any]) -> String? {
        let raw: String?
        switch plist["Wave Build Version Number"] {
        case let s as String: raw = s
        case let n as NSNumber: raw = n.stringValue
        default: raw = nil
        }
        guard let build = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !build.isEmpty, build.allSatisfy(\.isNumber)
        else { return nil }
        return build
    }

    /// Xmind's DMG filenames name the timestamp portion of the bundle build.
    public static func xmindArchiveBuild(bundleID: String?, bundleBuild: String?) -> String? {
        guard bundleID == net_xmind_vana_app.bundleID else { return nil }
        return net_xmind_vana_app.archiveBuild(bundleBuild)
    }

    /// HyperFrames' build number, from the custom `HFBuildLabel` key in its
    /// Info.plist (`"b271"` → `"271"`). Every build says `0.1.0` in both
    /// `CFBundleShortVersionString` and `CFBundleVersion`; the label is what the
    /// app's About panel shows, what its own `latest.json` names (`"build":"b271"`)
    /// and what its updater orders by (the number, `buildNumber` in its
    /// `verifiedInstall.mjs`). Nil when the key is absent or not `b<digits>`: a
    /// recipe in the vendor namespace then says it cannot tell, rather than
    /// comparing against `0.1.0`.
    public static func hyperFramesBuildNumber(_ plist: [String: Any]) -> String? {
        guard let label = (plist["HFBuildLabel"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              label.hasPrefix("b"), label.count > 1,
              label.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        return String(label.dropFirst())
    }

    /// `ProductBuildVersion` from an app's `Contents/version.plist`, if it has one.
    public static func productBuildVersion(in bundleURL: URL) -> String? {
        let url = bundleURL.appendingPathComponent("Contents/version.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any],
              let build = (plist["ProductBuildVersion"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !build.isEmpty
        else { return nil }
        return build
    }

    // MARK: - WeChat DevTools identity

    /// Stock Electron bundle id, which WeChat DevTools 2.02+ ships unchanged.
    static let weChatDevToolsElectronBundleID = "com.github.Electron"
    /// The bundle id the 2.01 (NW.js) generation carried.
    static let weChatDevToolsLegacyBundleID = "com.tencent.webplusdevtools"
    /// `CFBundleName` — the one Info.plist field that survived both generations.
    static let weChatDevToolsAppName = "wechatwebdevtools"
    /// The id we file the app under: what its pkg declares
    /// (`PackageInfo identifier="com.tencent.wechatdevtools"`, identical across all
    /// three channels). Unlike `com.github.Electron` it names this product only.
    public static let weChatDevToolsBundleID = "com.tencent.wechatdevtools"

    /// The real version and channel of a WeChat DevTools install.
    public struct WeChatDevToolsIdentity: Sendable, Hashable {
        public let version: String
        public let channel: ReleaseChannel
    }

    /// Read WeChat DevTools' real version + channel out of the `package.json` the
    /// app itself runs on, or nil when this bundle isn't WeChat DevTools (or is a
    /// build whose channel we don't recognize).
    ///
    /// Two locations, because the 2.02 Electron rewrite moved the file:
    /// `Contents/Resources/app.asar.unpacked/package.json` (2.02+) and
    /// `Contents/Resources/package.nw/package.json` (2.01, NW.js). Both carry the
    /// same fields; the `appname` is checked so a stray `package.json` from some
    /// other Electron app can never be read as this one.
    ///
    /// `versionType` is the vendor's own channel enum — `"0"` Stable, `"1"` RC
    /// (预发布版), `"2"` Nightly (开发版) — verified on four real bundles on
    /// 2026-08-18 (installed 2.01.2510290, and the 2.02.2608031 / 2.02.2608040 /
    /// 2.02.2608182 pkg payloads). It is a STRING in every build seen; a number is
    /// accepted too rather than betting on the vendor never changing that.
    /// `window.title` ("… Stable v2.02.2608040") carries the same fact and is the
    /// fallback. An unrecognized value returns nil for the WHOLE identity — the app
    /// then stays on its stock id, matches no recipe, and shows "unknown", which is
    /// the right failure: guessing `.stable` for an unknown future channel is how a
    /// cross-channel install happens.
    public static func weChatDevToolsIdentity(in bundleURL: URL) -> WeChatDevToolsIdentity? {
        let candidates = [
            "Contents/Resources/app.asar.unpacked/package.json",  // 2.02+ (Electron)
            "Contents/Resources/package.nw/package.json",         // 2.01 (NW.js)
        ]
        for relativePath in candidates {
            let url = bundleURL.appendingPathComponent(relativePath)
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            guard let identity = weChatDevToolsIdentity(fromPackageJSON: json) else { continue }
            return identity
        }
        return nil
    }

    /// The pure half of `weChatDevToolsIdentity(in:)` — decoding one parsed
    /// `package.json`. Split out so it can be unit-tested without a real bundle.
    static func weChatDevToolsIdentity(
        fromPackageJSON json: [String: Any]
    ) -> WeChatDevToolsIdentity? {
        guard (json["appname"] as? String) == weChatDevToolsAppName
                || (json["product_string"] as? String) == weChatDevToolsAppName
        else { return nil }
        guard let version = (json["version"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty
        else { return nil }

        let rawType = (json["versionType"] as? String)
            ?? (json["versionType"] as? NSNumber)?.stringValue
        let title = (json["window"] as? [String: Any])?["title"] as? String
        guard let channel = weChatDevToolsChannel(versionType: rawType, windowTitle: title)
        else { return nil }
        return WeChatDevToolsIdentity(version: version, channel: channel)
    }

    /// Map WeChat DevTools' `versionType` to a channel, falling back to the
    /// Stable/RC/Nightly word in the window title when the field is missing.
    static func weChatDevToolsChannel(
        versionType: String?, windowTitle: String?
    ) -> ReleaseChannel? {
        switch versionType?.trimmingCharacters(in: .whitespaces) {
        case "0": return .stable
        case "1": return .rc
        case "2": return .nightly
        case .some(let other) where !other.isEmpty:
            // A value the vendor added since — don't guess it into an existing
            // channel; the title fallback below can't disambiguate it either.
            return nil
        default: break
        }
        guard let title = windowTitle?.lowercased() else { return nil }
        if title.contains(" nightly ") { return .nightly }
        if title.contains(" rc ") { return .rc }
        if title.contains(" stable ") { return .stable }
        return nil
    }

    public static func mozillaRemotingName(in bundleURL: URL) -> String? {
        mozillaApplicationINI(in: bundleURL).remotingName
    }

    /// The two fields we need out of a Mozilla app's
    /// `Contents/Resources/application.ini`, read in one pass.
    ///
    ///  - `RemotingName` (`firefox-esr`, `thunderbird-beta`, …) is the
    ///    authoritative channel marker — the installed
    ///    `CFBundleShortVersionString` drops the `b`/`esr` suffix and Beta/ESR
    ///    share a bundle id with Stable, so nothing else on disk separates them.
    ///  - `BuildID` (`20260826090609`) is the only per-build identifier a Mozilla
    ///    bundle carries that a Mozilla *endpoint* also publishes. `CFBundleVersion`
    ///    does move per build — it is `<major><yy>.<month>.<day>`, e.g. `15526.8.26`
    ///    for 155.0b5 — but no Mozilla service reports it, so it cannot be the
    ///    comparison key. `aus5.mozilla.org` answers with this `BuildID` byte for
    ///    byte (measured across all five pre-release channels, 2026-08-30). See
    ///    `InstalledApp.vendorBuildVersion`.
    ///
    /// `application.ini` is a small INI file; we scan it for the two keys rather
    /// than pulling in a parser. Either field is nil when absent.
    public static func mozillaApplicationINI(
        in bundleURL: URL
    ) -> (remotingName: String?, buildID: String?) {
        let iniURL = bundleURL.appendingPathComponent("Contents/Resources/application.ini")
        guard let text = try? String(contentsOf: iniURL, encoding: .utf8) else { return (nil, nil) }
        var remotingName: String?
        var buildID: String?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }
            // First occurrence wins: `application.ini` has one `[App]` section, but
            // a later `[Gecko]`/`[Crash Reporter]` key of the same name must not
            // overwrite the app's own.
            if remotingName == nil, key.caseInsensitiveCompare("RemotingName") == .orderedSame {
                remotingName = value
            } else if buildID == nil, key.caseInsensitiveCompare("BuildID") == .orderedSame {
                buildID = value
            }
        }
        return (remotingName, buildID)
    }
}

extension AppScanner {
    public static func clashMiReleaseVersion(in bundle: URL, info: [String: Any]) -> String? {
        guard info["CFBundleIdentifier"] as? String == com_nebula_clashmi.bundleID,
              let short = VersionSide.plistVersionField(info["CFBundleShortVersionString"]),
              !FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        else { return nil }
        return com_nebula_clashmi.releaseVersion(short, build: VersionSide.plistVersionField(info["CFBundleVersion"]))
    }
}
