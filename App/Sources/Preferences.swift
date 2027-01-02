import Foundation
import Observation
import ServiceManagement
import DuoUpdaterCore

/// User-tunable settings, persisted in `UserDefaults` and observed by the UI.
///
/// A single shared instance is the source of truth: `AppListModel` reads it on
/// every refresh (token, concurrency, ignore list) and the Settings window binds
/// to it directly. Stored properties persist themselves through `didSet`, so a
/// change made anywhere is durable immediately — no explicit save step.
@MainActor
@Observable
final class Preferences {

    static let shared = Preferences()

    nonisolated let automaticUpdatesSnapshot = AutomaticInstall.PermissionSnapshot()
    nonisolated let scheduledChecksSnapshot = AutomaticInstall.PermissionSnapshot()
    /// `automaticUpdatesRunningApps`, readable from the install's commit point
    /// off the main actor, like the two above.
    nonisolated let runningAppsSnapshot = AutomaticInstall.PermissionSnapshot()

    /// How often the app checks for updates on its own, in the background.
    enum CheckFrequency: String, CaseIterable, Identifiable, Sendable {
        case manual
        case every5Min
        case every30Min
        case hourly
        case every6Hours
        case daily

        var id: String { rawValue }

        var label: String {
            switch self {
            case .manual:      return String(localized: "Only when I check")
            case .every5Min:   return String(localized: "Every 5 minutes")
            case .every30Min:  return String(localized: "Every 30 minutes")
            case .hourly:      return String(localized: "Every hour")
            case .every6Hours: return String(localized: "Every 6 hours")
            case .daily:       return String(localized: "Once a day")
            }
        }

        /// Seconds between automatic checks, or nil for manual (no timer).
        var interval: TimeInterval? {
            switch self {
            case .manual:      return nil
            case .every5Min:   return 5 * 60
            case .every30Min:  return 30 * 60
            case .hourly:      return 3600
            case .every6Hours: return 6 * 3600
            case .daily:       return 24 * 3600
            }
        }

        /// True only for the 5-minute cadence, where the unauthenticated GitHub
        /// rate limit (60 req/hour/IP) can actually bite: each GitHub-mapped app
        /// costs one request per cycle, so 12 cycles/hour caps out at ~5 GitHub
        /// apps before 403s. Every 30 min is just 2 cycles/hour (~30 apps before
        /// the cap — safe for any realistic library), and hourly/slower safer
        /// still, so only the 5-min cadence warrants the "configure a token" nudge.
        var isHighFrequency: Bool {
            guard let interval else { return false }
            return interval < 30 * 60
        }
    }

    /// Re-exported so existing `Preferences.AppStoreUpdateStrategy` /
    /// `Preferences.VendorInstallPolicy` references keep resolving — the
    /// definitions moved to DuoUpdaterCore so the CLI shares the same types.
    typealias AppStoreUpdateStrategy = DuoUpdaterCore.AppStoreUpdateStrategy
    typealias VendorInstallPolicy = DuoUpdaterCore.VendorInstallPolicy
    typealias TestFlightDetection = DuoUpdaterCore.TestFlightDetection

    private enum Key {
        static let githubTokenAccount = "GitHubTokenAccount"   // login the token verified as
        static let checkFrequency = "CheckFrequency"
        static let launchAtLogin = "LaunchAtLogin"
        static let maxConcurrency = "MaxConcurrency"
        static let keepBackups = "KeepBackups"
        static let pruneOrphanBackups = "PruneOrphanBackups"
        static let backupCompression = UpdateSettings.backupCompressionKey
        static let notifyOnUpdates = "NotifyOnUpdates"
        static let autoRestartAfterUpdate = "AutoRestartAfterUpdate"
        static let automaticUpdatesRunningApps = "AutomaticUpdatesRunningApps"
        static let automaticRelaunchKeys = "AutomaticUpdateRelaunchKeys"
        static let automaticUpdateExcludedKeys = "AutomaticUpdateExcludedKeys"
        static let runningAppUpdateLedger = "RunningAppAutoUpdateLedger"
        static let animateMenuBarIcon = "AnimateMenuBarIcon"
        static let hideDockIcon = "HideDockIcon"
        static let appStoreUpdateStrategy = UpdateSettings.appStoreUpdateStrategyKey
        static let vendorInstallPolicy = UpdateSettings.vendorInstallPolicyKey
        static let allowsDigestOnlyInstalls = UpdateSettings.allowsDigestOnlyInstallsKey
        static let testFlightDetection = UpdateSettings.testFlightDetectionKey
        static let customScanPaths = "CustomScanPaths"
        static let watchedAppKeys = "watchedAppKeys"
        static let ignoredKeys = UpdateSettings.ignoredKeysKey
        static let declinedElevationKeys = UpdateSettings.declinedElevationKeysKey
        static let skippedVersions = UpdateSettings.skippedVersionsKey
        static let lastCheckDate = "LastCheckDate"
        static let fullDiskAccessAsks = "FullDiskAccessGuidanceAsks"
        static let fullDiskAccessAskedApps = "FullDiskAccessGuidanceApps"
        static let lastSeenSelfVersion = "LastSeenSelfVersion"   // our own version whose notes the user has seen
        static let notifiedVersions = "NotifiedVersions"
        /// The list form. Deliberately a second key rather than a new shape under
        /// the one above: see `NotifiedUpdateVersions.lastAnnounced`.
        static let notifiedVersionList = "NotifiedVersionsList"
        static let notifiedStagedVersions = "NotifiedStagedVersions"
        static let notificationBaselineSeeded = "NotificationBaselineSeeded"
        static let notifyOnCLIToolUpdates = "NotifyOnCLIToolUpdates"
        static let notifyOnHomebrewUpdates = "NotifyOnHomebrewUpdates"
        static let notifiedCLIToolVersions = "NotifiedCLIToolVersions"
        static let cliToolNotificationBaselineSeeded = "CLIToolNotificationBaselineSeeded"
        static let notifiedHomebrewVersions = "NotifiedHomebrewVersions"
        static let homebrewNotificationBaselineSeeded = "HomebrewNotificationBaselineSeeded"
        static let marketingByBuild = "MarketingVersionByBuild"
        static let stagedPackages = "StagedPackages"
        static let showAppFilters = "ShowAppFilters"
        static let showRuntimeTags = "ShowRuntimeTags"
        static let showCLIRuntimeTags = "ShowCLIRuntimeTags"
        static let automaticCLICatalog = "AutomaticCLICatalog"
        static let appSortOrder = "AppSortOrder"
        static let appGrouping = "AppGrouping"
        static let renewAppleDeveloperSession = AppleDeveloperSessionRenewal.enabledKey
        static let acknowledgedSpotlights = "AcknowledgedSettingsSpotlights"
        static let offerFailureReports = "OfferFailureReports"
        static let askedFailureReports = "AskedFailureReports"
        static let lastRunSelfVersion = "LastRunSelfVersion"
    }

    private let defaults: UserDefaults
    /// Held for its lifetime: KVO registrations are torn down when this is
    /// released, and a released observer that is still registered crashes.
    private var externalObserver: DefaultsKeyObserver?

    /// Told the install keys another process just removed from the ignore list
    /// (`duo unignore`), so the app can re-check the rows it made visible again.
    /// Set by `AppListModel`; nil in the CLI and in tests.
    var onExternallyUnignored: ((Set<String>) -> Void)?

    // MARK: - Stored settings

    /// Keychain account under which the GitHub token is stored. The token is a live
    /// credential, so it lives in the Keychain — never in the plaintext defaults plist.
    static let githubTokenKeychainAccount = GitHubToken.keychainAccount

    /// Keychain accounts for Alcove's licensed-update credentials. Alcove pushes new
    /// builds to its licensed API channel before any public mirror, so the only
    /// authoritative version surface needs the user's permanent license key plus this
    /// machine's activation instance id (see `AlcoveUpdateSource`). Both are live
    /// secrets → Keychain, not the plaintext plist. Seeded once; absent → the public
    /// vendor probe still answers.
    static let alcoveLicenseKeyKeychainAccount = "alcove-license-key"
    static let alcoveInstanceIDKeychainAccount = "alcove-instance-id"

    /// A GitHub API token the user pasted in. Empty means "fall back to env /
    /// `gh` CLI" — `GitHubToken.resolve` treats empty as no explicit value. Persisted
    /// to the Keychain (an empty value clears it).
    var githubToken: String {
        didSet {
            Keychain.set(githubToken, account: Self.githubTokenKeychainAccount)
            // The changelog fetcher lives in the core package and cannot reach the
            // Keychain; without this hand-off it resolves from the environment and
            // `gh` only, which a launchd-started GUI has neither of. Pushed on
            // every change so pasting or clearing a token takes effect immediately.
            ChangelogService.setExplicitGitHubToken(githubToken)
        }
    }

    /// The GitHub login the saved token last verified as, for display in
    /// Settings. Empty when the token wasn't pasted-and-verified here (e.g. it
    /// came from env / `gh` CLI, or predates verification).
    var githubTokenAccount: String {
        didSet { defaults.set(githubTokenAccount, forKey: Key.githubTokenAccount) }
    }

    /// Whether a token may come from the `gh` CLI's sign-in — its login, or
    /// GH_TOKEN / GITHUB_TOKEN in the environment — when none was pasted here.
    /// Default on. Pushed into the core package like the token itself, so
    /// every resolve in this process — checks, changelogs, the CLI tools — follows
    /// it from the next request; `duo` reads the same key.
    var useGitHubCLIToken: Bool {
        didSet {
            defaults.set(useGitHubCLIToken, forKey: GitHubToken.usesCLIKey)
            GitHubToken.setUsesCLI(useGitHubCLIToken)
        }
    }

    /// The user's Alcove license key. Empty = not configured (Alcove then falls
    /// back to the public, lagging vendor probe). A live credential → Keychain,
    /// never the plist. See `AlcoveUpdateSource` / `AlcoveLicenseService`.
    var alcoveLicenseKey: String {
        didSet { Keychain.set(alcoveLicenseKey, account: Self.alcoveLicenseKeyKeychainAccount) }
    }

    /// This machine's Alcove activation instance id (resolved from the license key,
    /// or pasted manually for at-limit licenses). Keychain-backed like the key.
    var alcoveInstanceID: String {
        didSet { Keychain.set(alcoveInstanceID, account: Self.alcoveInstanceIDKeychainAccount) }
    }

    var checkFrequency: CheckFrequency {
        didSet {
            scheduledChecksSnapshot.set(checkFrequency.interval != nil)
            defaults.set(checkFrequency.rawValue, forKey: Key.checkFrequency)
        }
    }

    /// Start DuoUpdater at login. Backed by `SMAppService`; the stored bool is
    /// just our remembered intent (the system is the real source of truth).
    var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Key.launchAtLogin)
            applyLaunchAtLogin()
        }
    }

    /// How many apps to check concurrently. The Settings stepper is bounded to
    /// 1...32 and `init` clamps any stored value, so we just persist here (and
    /// `UpdateChecker` floors it at 1 regardless) — no re-entrant clamp.
    var maxConcurrency: Int {
        didSet { defaults.set(maxConcurrency, forKey: Key.maxConcurrency) }
    }

    var installProtection: Bool {
        didSet { defaults.set(installProtection, forKey: UpdateSettings.installProtectionKey) }
    }

    /// Keep one previous version per app for rollback.
    var keepBackups: Bool {
        didSet { defaults.set(keepBackups, forKey: Key.keepBackups) }
    }

    /// Automatically delete a backup once its app is no longer installed at the
    /// path it was taken from — retention per app is already one, so orphans
    /// left behind by an uninstall or move are the only unbounded growth.
    var pruneOrphanBackups: Bool {
        didSet { defaults.set(pruneOrphanBackups, forKey: Key.pruneOrphanBackups) }
    }

    /// Where backups are kept. `.local` means the boot volume, as it always has.
    ///
    /// Setting this reconfigures the store immediately rather than at the next
    /// launch: the alternative is a window where the settings window says one
    /// thing and the next install does another.
    var backupDestination: BackupDestination {
        didSet {
            backupDestination.save(into: defaults)
            BackupStore.configure(
                backupDestination, known: BackupDestination.known(from: defaults))
        }
    }

    /// Every disk ever adopted as a backup destination, most recently used
    /// first — including ones not plugged in right now. The disk picker has to
    /// name a disk in order to say it isn't connected, so this does not filter
    /// to what is reachable.
    var knownBackupDestinations: [BackupDestination] {
        BackupDestination.known(from: defaults)
    }

    /// How hard to compress a backup on its way to the external disk.
    ///
    /// Measured on an 802 MB Electron bundle: `.fast` (lzfse) took 1.8 s for
    /// 330 MB, `.smallest` (lzma) 22 s for 242 MB. Fast is the default because
    /// twelve times the CPU for a further 27% is a trade only worth making
    /// deliberately, on a small or slow disk.
    ///
    /// Told to the store on change, for the same reason ``backupDestination``
    /// is: the queue that performs the app's transfers passes no compression and
    /// takes the store's, so without this the control moved a value nothing read.
    var backupCompression: BundleArchive.Compression {
        didSet {
            defaults.set(backupCompression.rawValue, forKey: Key.backupCompression)
            BackupStore.configure(compression: backupCompression)
        }
    }

    /// Post a notification when a background check finds updates.
    var notifyOnUpdates: Bool {
        didSet { defaults.set(notifyOnUpdates, forKey: Key.notifyOnUpdates) }
    }

    /// The same for command-line tools, and whether the menu-bar icon's number and
    /// the Dock badge count them (`BadgeReadout.total`). Default on.
    var notifyOnCLIToolUpdates: Bool {
        didSet { defaults.set(notifyOnCLIToolUpdates, forKey: Key.notifyOnCLIToolUpdates) }
    }

    /// The same for Homebrew packages (formulae, and casks that install no app —
    /// a cask's app is an app row). Default off.
    var notifyOnHomebrewUpdates: Bool {
        didSet { defaults.set(notifyOnHomebrewUpdates, forKey: Key.notifyOnHomebrewUpdates) }
    }

    /// What the banner has announced for command-line tools, and whether their
    /// silent baseline has been taken (`UpdateAnnouncementLedger`). Keyed by install
    /// (`CLIToolID.tag`).
    var cliToolAnnouncements: UpdateAnnouncementLedger {
        didSet {
            defaults.set(cliToolAnnouncements.versions.persistable, forKey: Key.notifiedCLIToolVersions)
            defaults.set(cliToolAnnouncements.seeded, forKey: Key.cliToolNotificationBaselineSeeded)
        }
    }

    /// The same for Homebrew packages, keyed "formula:jq" / "cask:codex".
    var homebrewAnnouncements: UpdateAnnouncementLedger {
        didSet {
            defaults.set(homebrewAnnouncements.versions.persistable, forKey: Key.notifiedHomebrewVersions)
            defaults.set(homebrewAnnouncements.seeded, forKey: Key.homebrewNotificationBaselineSeeded)
        }
    }

    /// Install eligible updates unattended after scheduled checks (Automatic
    /// Updates settings). A Beta feature in every build; off until the user turns
    /// it on.
    var automaticUpdates: Bool {
        didSet {
            automaticUpdatesSnapshot.set(automaticUpdates)
            defaults.set(automaticUpdates, forKey: "AutomaticUpdates")
        }
    }

    var autoRestartAfterUpdate: Bool {
        didSet { defaults.set(autoRestartAfterUpdate, forKey: Key.autoRestartAfterUpdate) }
    }

    /// Let automatic updates quit a running app, install, and reopen it — only
    /// for apps in `automaticRelaunchKeys`. These apps may be quit while in use;
    /// normal-quit, failure and installation safety checks still apply. Off by default.
    var automaticUpdatesRunningApps: Bool {
        didSet {
            runningAppsSnapshot.set(automaticUpdatesRunningApps)
            defaults.set(automaticUpdatesRunningApps, forKey: Key.automaticUpdatesRunningApps)
        }
    }

    private var automaticUpdateChoices: AutomaticUpdateChoices {
        didSet { automaticUpdateChoices.save(to: defaults) }
    }
    var automaticRelaunchKeys: Set<String> { automaticUpdateChoices.running }
    var automaticUpdateExcludedKeys: Set<String> { automaticUpdateChoices.excluded }
    private(set) var automaticUpdateObservations: [String: AutomaticUpdateSuggestion.Observation]

    /// When each running install fell behind, its last quit, and give-up state.
    var runningAppUpdateLedger: RunningAppAutoUpdate.Ledger {
        didSet {
            guard runningAppUpdateLedger != oldValue,
                  let data = try? JSONEncoder().encode(runningAppUpdateLedger) else { return }
            defaults.set(data, forKey: Key.runningAppUpdateLedger)
        }
    }

    typealias AutomaticUpdateMode = AutomaticUpdateChoices.Mode

    func explicitAutomaticUpdateMode(_ app: InstalledApp) -> AutomaticUpdateMode? {
        automaticUpdateChoices.explicitMode(key: key(for: app), legacyKey: legacyKey(for: app))
    }

    func automaticUpdateMode(_ app: InstalledApp) -> AutomaticUpdateMode {
        explicitAutomaticUpdateMode(app) ?? .whenClosed
    }

    func suggestedAutomaticUpdateMode(_ app: InstalledApp, suggested: Bool) -> AutomaticUpdateMode {
        automaticUpdateChoices.setupMode(key: key(for: app), legacyKey: legacyKey(for: app), suggested: suggested)
    }

    func setAutomaticUpdateMode(_ mode: AutomaticUpdateMode, _ app: InstalledApp) {
        automaticUpdateChoices.set(mode, key: key(for: app), legacyKey: legacyKey(for: app))
    }

    /// Removing an allowance/exclusion is an explicit choice to wait for quit.
    func removeAutomaticRelaunch(key: String) {
        automaticUpdateChoices.set(.whenClosed, key: key, legacyKey: key)
    }
    func removeAutomaticUpdateExclusion(key: String) {
        automaticUpdateChoices.set(.whenClosed, key: key, legacyKey: key)
    }

    func automaticUpdateObservation(_ app: InstalledApp) -> AutomaticUpdateSuggestion.Observation? {
        automaticUpdateObservations[key(for: app)]
    }

    var animateMenuBarIcon: Bool {
        didSet { defaults.set(animateMenuBarIcon, forKey: Key.animateMenuBarIcon) }
    }

    /// Run without a Dock icon — menu bar only. **On by default**: this is a
    /// menu-bar app, and the popover is how it is actually driven, so the Dock
    /// slot is mostly noise. Turning it off brings back the Dock tile — and with
    /// it the pending-update badge, which needs a tile to sit on. Applied
    /// immediately so the Dock reacts to the toggle, not to the next launch.
    var hideDockIcon: Bool {
        didSet {
            defaults.set(hideDockIcon, forKey: Key.hideDockIcon)
            DockIcon.apply(hidden: hideDockIcon)
        }
    }

    /// Show a small chip beside each app's name naming what it is built with —
    /// Electron, Tauri, Qt, native, … See `AppRuntime`.
    ///
    /// Default ON, because it explains rows that otherwise look alike: an app the
    /// App Store manages already says so on the right-hand side, while everything
    /// else was indistinguishable.
    ///
    /// This gates the *display* only. The scan works the runtime out either way —
    /// the workbench's own filters read it — so turning this off hides the mark
    /// without saving the work behind it. Worth knowing because that work is no
    /// longer nothing: since #206, proving an app is Tauri means reading its
    /// executable through. It is confined to the bundles a cheap plist-and-link
    /// filter admits, six of about a hundred and fifty here.
    var showRuntimeTags: Bool {
        didSet { defaults.set(showRuntimeTags, forKey: Key.showRuntimeTags) }
    }

    var showAppFilters: Bool {
        didSet { defaults.set(showAppFilters, forKey: Key.showAppFilters) }
    }

    /// The same for the CLI tab: whether each command-line tool's row and detail
    /// header say what it is built with (Go, Rust, Bun, …). Its own switch, beside
    /// the apps' one, so either list can go without the other. Display only, like
    /// `showRuntimeTags`; `duo` prints the runtime regardless.
    var showCLIRuntimeTags: Bool {
        didSet { defaults.set(showCLIRuntimeTags, forKey: Key.showCLIRuntimeTags) }
    }

    let catalogUpdates: CLICatalogUpdates
    var automaticCLICatalog: Bool {
        didSet {
            defaults.set(automaticCLICatalog, forKey: Key.automaticCLICatalog)
            catalogUpdates.refreshIfDue(enabled: automaticCLICatalog)
        }
    }

    /// How the apps list orders rows inside a status tier — by name (the long-
    /// standing behaviour) or by the newest release the vendor has published.
    ///
    /// Persisted rather than window state so the popover, the workbench and a
    /// relaunch all agree. `recent` never falls back to our own detection time;
    /// see `RowOrder.SortOrder.recent`.
    var appSortOrder: RowOrder.SortOrder {
        didSet { defaults.set(appSortOrder.rawValue, forKey: Key.appSortOrder) }
    }

    /// Whether the apps list is one list or one section per update source
    /// (`UpdateSourceGroup`, #1985). Persisted beside `appSortOrder` so the
    /// popover, the workbench and a relaunch agree. Off by default: the one list
    /// is what the list has always been.
    var appGrouping: RowOrder.Grouping {
        didSet { defaults.set(appGrouping.rawValue, forKey: Key.appGrouping) }
    }

    /// When Apple ends the Apple Developer session, try once to get a new one
    /// in the background (`AppleDeveloperSessionRenewal`) before the Xcode row
    /// asks the user to sign in again. Default ON; off, an ended session just
    /// waits for the user.
    var renewAppleDeveloperSession: Bool {
        didSet { defaults.set(renewAppleDeveloperSession, forKey: Key.renewAppleDeveloperSession) }
    }

    /// Whether a row's install error offers "Report this problem…". Default on;
    /// the report form's "Don't ask again" turns it off, Diagnostics turns it
    /// back on.
    var offerFailureReports: Bool {
        didSet { defaults.set(offerFailureReports, forKey: Key.offerFailureReports) }
    }

    /// Failures the row has already offered to report, by
    /// `InstallFailureReport.promptKey`, so each app + version + error asks once.
    /// Newest last, and only the last `askedFailureReportsLimit` kept.
    private(set) var askedFailureReports: [String] {
        didSet { defaults.set(askedFailureReports, forKey: Key.askedFailureReports) }
    }

    static let askedFailureReportsLimit = 200

    func markFailureReportAsked(_ key: String) {
        guard !askedFailureReports.contains(key) else { return }
        askedFailureReports = Array((askedFailureReports + [key]).suffix(Self.askedFailureReportsLimit))
    }

    /// Settings whose "new" dot the user has already seen. See `SettingsSpotlight`.
    private(set) var acknowledgedSpotlights: Set<String> {
        didSet { defaults.set(Array(acknowledgedSpotlights), forKey: Key.acknowledgedSpotlights) }
    }

    /// Spotlights still owed to this user, decided once at launch.
    ///
    /// Held rather than recomputed because the deciding input — the version that
    /// ran last — is overwritten by this very launch. Reading it later would say
    /// "you already ran this version", and every dot would vanish before it was
    /// ever drawn.
    private(set) var pendingSpotlights: Set<String> = []

    /// Which route to use for Mac App Store updates. See `AppStoreUpdateStrategy`.
    var appStoreUpdateStrategy: AppStoreUpdateStrategy {
        didSet { defaults.set(appStoreUpdateStrategy.rawValue, forKey: Key.appStoreUpdateStrategy) }
    }

    /// How to apply self-updating vendor-app updates. See `VendorInstallPolicy`.
    var vendorInstallPolicy: VendorInstallPolicy {
        didSet { defaults.set(vendorInstallPolicy.rawValue, forKey: Key.vendorInstallPolicy) }
    }

    /// Whether an app without a developer signature may be updated in one click,
    /// checked only against the file hash GitHub publishes. Off by default. See
    /// `UpdateSettings.allowsDigestOnlyInstalls`.
    var allowsDigestOnlyInstalls: Bool {
        didSet { defaults.set(allowsDigestOnlyInstalls, forKey: Key.allowsDigestOnlyInstalls) }
    }

    /// What DuoUpdater does about TestFlight betas. See `TestFlightDetection`.
    ///
    /// Nothing here re-checks the rows: the value decides what the next read is
    /// allowed to do, and the rows already on screen were answered under the old
    /// one. `AppListModel.testFlightDetectionChanged()` is what settles them, and
    /// it is called from the control that changes this — a `didSet` cannot, since
    /// `Preferences` deliberately knows nothing about the model.
    var testFlightDetection: TestFlightDetection {
        didSet {
            guard testFlightDetection != oldValue else { return }
            defaults.set(testFlightDetection.rawValue, forKey: Key.testFlightDetection)
            Log.app.notice("prefs: TestFlight detection \(oldValue.rawValue, privacy: .public) → \(self.testFlightDetection.rawValue, privacy: .public)")
        }
    }

    /// Extra folders the user added to the scan, beyond the built-in roots
    /// (`AppScanner.defaultLocations`). Apps installed outside the standard
    /// locations — a developer build folder, a tool dir — aren't found otherwise.
    /// Stored as standardized absolute directory paths; the scan appends them via
    /// `AppScanner(extraLocations:)`. Mutated only through `addScanPath`/
    /// `removeScanPath`, which normalize and dedupe.
    private(set) var customScanPaths: [String] {
        didSet { defaults.set(customScanPaths, forKey: Key.customScanPaths) }
    }

    /// Settings default: brew-installed apps check other sources once Homebrew
    /// has no newer version. Per-copy choices below beat it either way.
    var brewFallbackByDefault: Bool {
        didSet { defaults.set(brewFallbackByDefault, forKey: UpdateSettings.brewFallbackByDefaultKey) }
    }

    /// Copies that check other sources whatever the default, keyed by `key(for:)`.
    private(set) var brewFallbackKeys: Set<String> {
        didSet { defaults.set(Array(brewFallbackKeys), forKey: UpdateSettings.brewFallbackKeysKey) }
    }

    /// Copies that stay "Homebrew only" whatever the default, keyed by `key(for:)`.
    private(set) var brewFallbackBlockedKeys: Set<String> {
        didSet { defaults.set(Array(brewFallbackBlockedKeys), forKey: UpdateSettings.brewFallbackBlockedKeysKey) }
    }

    /// Copies kept on Homebrew after another source's build was refused for its
    /// signature — see `BrewFallbackPolicy.signingRefusals`. Read from defaults
    /// each time, not cached: `duo install` records refusals in the same suite.
    private var brewFallbackSigningRefusals: [String: BrewFallbackPolicy.SigningRefusal] {
        get { BrewFallbackPolicy(defaults: defaults).signingRefusals }
        set { BrewFallbackPolicy.storeRefusals(newValue, in: defaults) }
    }

    var brewFallback: BrewFallbackPolicy {
        BrewFallbackPolicy(
            checksOtherSourcesByDefault: brewFallbackByDefault,
            allowedKeys: brewFallbackKeys,
            blockedKeys: brewFallbackBlockedKeys,
            signingRefusals: brewFallbackSigningRefusals)
    }

    func recordBrewFallbackSigningRefusal(for app: InstalledApp, refusal: BrewFallbackPolicy.SigningRefusal) {
        brewFallbackSigningRefusals[key(for: app)] = refusal
    }

    /// Record one copy's own choice; nil returns it to the Settings default.
    /// Any choice also forgets a recorded signing refusal, so the menu is the
    /// way to have that copy checked against other sources again.
    func setBrewFallbackOverride(_ choice: BrewFallbackPolicy.Override?, for app: InstalledApp) {
        var policy = brewFallback
        policy.set(choice, for: key(for: app))
        store(policy)
    }

    /// Write back what a `BrewFallbackPolicy` mutation changed. The default is
    /// left alone: only Settings changes it.
    private func store(_ policy: BrewFallbackPolicy) {
        if brewFallbackKeys != policy.allowedKeys { brewFallbackKeys = policy.allowedKeys }
        if brewFallbackBlockedKeys != policy.blockedKeys { brewFallbackBlockedKeys = policy.blockedKeys }
        if brewFallbackSigningRefusals != policy.signingRefusals { brewFallbackSigningRefusals = policy.signingRefusals }
    }

    private(set) var watchedAppKeys: Set<String> {
        didSet { defaults.set(Array(watchedAppKeys), forKey: Key.watchedAppKeys) }
    }

    /// Path-specific subset of ignoredKeys omitted from browsing and search.
    private var hiddenIgnoredKeys: Set<String> {
        didSet { defaults.set(Array(hiddenIgnoredKeys), forKey: UpdateSettings.hiddenIgnoredKeysKey) }
    }

    /// Exact paths and earlier normalized path or bundle keys excluded from checks.
    private(set) var ignoredKeys: Set<String> {
        didSet { defaults.set(Array(ignoredKeys), forKey: Key.ignoredKeys) }
    }

    /// Installs whose administrator prompt the user dismissed, keyed by
    /// `key(for:)`. Persisted so one refusal isn't re-asked on every release; see
    /// `ElevationRules` for why it is a sticky flag rather than a per-version one.
    private(set) var declinedElevationKeys: Set<String> {
        didSet { defaults.set(Array(declinedElevationKeys), forKey: Key.declinedElevationKeys) }
    }

    /// Per-app version the user chose to skip (key → the version string they were
    /// offered and declined). A newer version than the skipped one still surfaces.
    private(set) var skippedVersions: [String: String] {
        didSet { defaults.set(skippedVersions, forKey: Key.skippedVersions) }
    }

    /// When the last full networked check completed. Persisted so the background
    /// scheduler survives relaunches — it schedules the next check relative to this
    /// rather than restarting the interval from zero on every launch.
    /// The DuoUpdater version whose release notes the user has already been
    /// shown. Nil on a machine that predates this, and on a fresh install.
    ///
    /// Exists because DuoUpdater updates ITSELF silently — the whole point of
    /// that design is that nothing interrupts you — which leaves the user on a new
    /// version they never agreed to and never saw the notes for. Every other app
    /// in the list gets a "what changed" pane; without this, ours was the one app
    /// that changed under you without saying so.
    var lastSeenSelfVersion: String? {
        didSet { defaults.set(lastSeenSelfVersion, forKey: Key.lastSeenSelfVersion) }
    }

    var lastCheckDate: Date? {
        didSet { defaults.set(lastCheckDate, forKey: Key.lastCheckDate) }
    }

    /// How often the Full Disk Access explanation has been shown, and which apps it
    /// named the last time (`FullDiskAccessGuidance`). Kept across launches: the
    /// point is that it appears at most twice, ever.
    var fullDiskAccessGuidance: FullDiskAccessGuidance.State {
        didSet {
            defaults.set(fullDiskAccessGuidance.timesAsked, forKey: Key.fullDiskAccessAsks)
            defaults.set(fullDiskAccessGuidance.appsWhenLastAsked.sorted(), forKey: Key.fullDiskAccessAskedApps)
        }
    }

    /// Per-app versions we've already posted a "new update available" notification
    /// for (key → the offered versions, as `NotifiedUpdateVersions.announceKey`
    /// spells them: build-aware, so a vendor that freezes its marketing string can
    /// still announce its next build). A bounded list rather than one version
    /// because vendor endpoints answer inconsistently — see the type's own
    /// documentation for the measurements and for why the tempting fix (ignore
    /// versions that go backwards) is the wrong one. Persisted so the banner fires
    /// regardless of *which* refresh path first surfaces the update — manual menu-open or
    /// scheduled background — instead of the in-memory list silently becoming the
    /// baseline; and so the same version isn't re-announced across relaunches.
    private(set) var notifiedVersions: NotifiedUpdateVersions {
        didSet {
            defaults.set(notifiedVersions.persistable, forKey: Key.notifiedVersionList)
            // And the single-version projection under the key this used to own, so a
            // build that predates the list keeps reading its own shape instead of
            // failing the cast and re-announcing everything.
            defaults.set(notifiedVersions.lastAnnounced, forKey: Key.notifiedVersions)
        }
    }

    /// Per-app staged build we've already posted a "downloaded it on its own —
    /// relaunch to apply" notification for (key → the staged version). Separate
    /// from `notifiedVersions` because it answers a different question: that one
    /// tracks the version on *offer*, this one the version already sitting on disk
    /// waiting for a relaunch, and an app can have both at once. Persisted so a
    /// staged build the user has decided to sit on doesn't get re-announced by
    /// every refresh, or by a DuoUpdater relaunch.
    ///
    /// No `legacyKey` fallback, unlike `notifiedVersions` — and that is deliberate,
    /// not an omission to be "fixed" by copying its `wasNotified`. That map predates
    /// the bundle-id → path key switch, so it needs the old key to avoid announcing
    /// everything once at migration. This one is new: it has no legacy entries, so a
    /// fallback could only match something unrelated. The residual case (an app moves
    /// on disk, `key(for:)` changes) costs exactly one extra banner — the safe side.
    private(set) var notifiedStagedVersions: [String: String] {
        didSet { defaults.set(notifiedStagedVersions, forKey: Key.notifiedStagedVersions) }
    }

    /// Whether we've recorded an initial notification baseline yet. The first run
    /// adopts whatever's already pending *silently* — notifications are for updates
    /// that appear *after* the user first sees today's list, not a launch-time dump
    /// of everything already outstanding.
    var notificationBaselineSeeded: Bool {
        didSet { defaults.set(notificationBaselineSeeded, forKey: Key.notificationBaselineSeeded) }
    }

    /// Overwrite the notified-version baseline (the model recomputes the whole map
    /// each check, keyed by `key(for:)`).
    func setNotifiedVersions(_ versions: NotifiedUpdateVersions) {
        notifiedVersions = versions
    }

    /// Overwrite the staged-relaunch announcement ledger (the model rewrites the
    /// whole map each staging pass, keyed by `key(for:)`).
    func setNotifiedStagedVersions(_ versions: [String: String]) {
        notifiedStagedVersions = versions
    }

    /// Records the marketing version each on-disk *build* was last seen with, keyed
    /// by `"<resolved path>\n<CFBundleVersion>"`. `lsappinfo` preserves a running
    /// process's build but never its marketing version, so after an app self-updates
    /// on disk the still-running old build would otherwise show as a bare build number
    /// in the restart line ("20260622.183424 → 1.9.0 (…)"). Looking the running build
    /// up here recovers its marketing version ("1.8.x (20260622.183424)") so both
    /// sides of the arrow read in the same namespace. The model rewrites the whole map
    /// each scan (pruned to currently-installed builds), so it never grows unbounded.
    private(set) var marketingByBuild: [String: String] {
        didSet { defaults.set(marketingByBuild, forKey: Key.marketingByBuild) }
    }

    /// Compose the `marketingByBuild` key from an install's resolved path and build.
    static func marketingByBuildKey(path: String, build: String) -> String {
        "\(path)\n\(build)"
    }

    /// Overwrite the build→marketing history (the model recomputes it each scan).
    func setMarketingByBuild(_ map: [String: String]) {
        marketingByBuild = map
    }

    /// Installer packages we downloaded and handed to the system installer, keyed by
    /// the install's resolved path (per-install, not bundle id — see the ignore/skip
    /// keys for why). Each value records the version the package installs and where
    /// it sits on disk.
    ///
    /// Persisted rather than kept in memory so the offer survives a DuoUpdater
    /// relaunch: `PackageInstaller` keeps its work directories for a day, and these
    /// packages run to hundreds of megabytes — forgetting about one on relaunch means
    /// downloading it all over again. Entries are pruned by the model whenever the
    /// file is gone or the version on offer has moved on.
    private(set) var stagedPackages: [String: [String: String]] {
        didSet { defaults.set(stagedPackages, forKey: Key.stagedPackages) }
    }

    static let stagedPackageVersionField = "version"
    static let stagedPackagePathField = "path"
    /// When the package was handed to macOS's installer, as an epoch-seconds string.
    /// Drives the launch-time staleness check that decides whether a landed pkg
    /// leaves a running copy needing a restart (see `PackageRestartState`). Absent on
    /// entries persisted before this field existed — treated as the distant past, so
    /// a running copy that launched at any plausible time counts as already fresh
    /// (no false restart prompt on upgrade).
    static let stagedPackageStagedAtField = "stagedAt"

    /// The build the staged package installs, when its source reported one.
    /// Absent on entries persisted before this field existed — decoded as nil,
    /// which leaves those entries comparing on the marketing version alone, i.e.
    /// exactly what they did when they were written.
    static let stagedPackageBuildField = "build"
    static let stagedPackageFingerprintField = "fingerprint"

    /// The marketing half of the source's comparable version pair. The empty
    /// string records an explicitly-absent marketing version; a missing field is
    /// an older entry and is decoded with the legacy `version` value instead.
    /// Keeping those two cases distinct matters for `versionIsBuild` sources:
    /// their display version is a build, but it must never be compared against an
    /// installed marketing version.
    static let stagedPackageMarketingField = "marketing"

    /// Overwrite the staged-package map (the model recomputes it each rescan).
    func setStagedPackages(_ map: [String: [String: String]]) {
        stagedPackages = map
    }

    /// Read the GitHub token, migrating a pre-existing plaintext copy out of
    /// UserDefaults into the Keychain on the first launch after this upgrade (then
    /// scrubbing the plist so the secret no longer sits there in the clear). The
    /// move is `GitHubToken.storedToken`, which `duo` runs too.
    private static func loadGitHubToken(defaults: UserDefaults) -> String {
        GitHubToken.storedToken(defaults: defaults) ?? ""
    }

    init(defaults: UserDefaults = .standard, catalogUpdates: CLICatalogUpdates = .shared) {
        self.defaults = defaults
        self.catalogUpdates = catalogUpdates
        self.automaticCLICatalog = catalogUpdates.available && defaults.bool(forKey: Key.automaticCLICatalog)
        self.githubToken = Self.loadGitHubToken(defaults: defaults)
        self.githubTokenAccount = defaults.string(forKey: Key.githubTokenAccount) ?? ""
        self.useGitHubCLIToken = defaults.object(forKey: GitHubToken.usesCLIKey) as? Bool ?? true
        self.alcoveLicenseKey = Keychain.string(account: Self.alcoveLicenseKeyKeychainAccount) ?? ""
        self.alcoveInstanceID = Keychain.string(account: Self.alcoveInstanceIDKeychainAccount) ?? ""
        self.checkFrequency = CheckFrequency(
            rawValue: defaults.string(forKey: Key.checkFrequency) ?? "") ?? .every6Hours
        self.launchAtLogin = defaults.bool(forKey: Key.launchAtLogin)
        let storedConcurrency = defaults.integer(forKey: Key.maxConcurrency)
        self.maxConcurrency = storedConcurrency == 0 ? 12 : min(32, max(1, storedConcurrency))
        // Written straight back so the answer is pinned: read again after the
        // welcome window, an absent key would flip to on for a user who left
        // the box unticked. See `UpdateSettings.keepBackups(in:)`.
        let keepBackups = UpdateSettings.keepBackups(in: defaults)
        defaults.set(keepBackups, forKey: Key.keepBackups)
        self.keepBackups = keepBackups
        self.installProtection = UpdateSettings.installProtection(in: defaults)
        // Default ON — an opt-out convenience.
        self.pruneOrphanBackups = defaults.object(forKey: Key.pruneOrphanBackups) as? Bool ?? true
        self.backupDestination = BackupDestination.load(from: defaults)
        self.backupCompression = BundleArchive.Compression(
            rawValue: defaults.string(forKey: Key.backupCompression) ?? "")
            ?? UpdateSettings.backupCompressionDefault
        self.notifyOnUpdates = defaults.object(forKey: Key.notifyOnUpdates) as? Bool ?? true
        self.notifyOnCLIToolUpdates = defaults.object(forKey: Key.notifyOnCLIToolUpdates) as? Bool ?? true
        self.notifyOnHomebrewUpdates = defaults.object(forKey: Key.notifyOnHomebrewUpdates) as? Bool ?? false
        self.cliToolAnnouncements = UpdateAnnouncementLedger(
            versions: NotifiedUpdateVersions(
                persisted: defaults.dictionary(forKey: Key.notifiedCLIToolVersions) ?? [:]),
            seeded: defaults.bool(forKey: Key.cliToolNotificationBaselineSeeded))
        self.homebrewAnnouncements = UpdateAnnouncementLedger(
            versions: NotifiedUpdateVersions(
                persisted: defaults.dictionary(forKey: Key.notifiedHomebrewVersions) ?? [:]),
            seeded: defaults.bool(forKey: Key.homebrewNotificationBaselineSeeded))
        self.automaticUpdates = defaults.bool(forKey: "AutomaticUpdates")
        self.autoRestartAfterUpdate = defaults.object(forKey: Key.autoRestartAfterUpdate) as? Bool ?? true
        self.automaticUpdatesRunningApps = defaults.bool(forKey: Key.automaticUpdatesRunningApps)
        self.automaticUpdateChoices = AutomaticUpdateChoices(defaults: defaults)
        self.automaticUpdateObservations = AutomaticUpdateChoices.observations(from: defaults)
        self.runningAppUpdateLedger = defaults.data(forKey: Key.runningAppUpdateLedger)
            .flatMap { try? JSONDecoder().decode(RunningAppAutoUpdate.Ledger.self, from: $0) } ?? .init()
        self.animateMenuBarIcon = defaults.object(forKey: Key.animateMenuBarIcon) as? Bool ?? true
        self.hideDockIcon = defaults.object(forKey: Key.hideDockIcon) as? Bool ?? true
        self.showAppFilters = defaults.object(forKey: Key.showAppFilters) as? Bool ?? true
        self.showRuntimeTags = defaults.object(forKey: Key.showRuntimeTags) as? Bool ?? true
        self.showCLIRuntimeTags = defaults.object(forKey: Key.showCLIRuntimeTags) as? Bool ?? true
        self.appSortOrder = RowOrder.SortOrder(
            rawValue: defaults.string(forKey: Key.appSortOrder) ?? "") ?? .name
        self.appGrouping = RowOrder.Grouping(
            rawValue: defaults.string(forKey: Key.appGrouping) ?? "") ?? .none
        self.renewAppleDeveloperSession = AppleDeveloperSessionRenewal.isEnabled(in: defaults)
        self.acknowledgedSpotlights = Set(defaults.stringArray(forKey: Key.acknowledgedSpotlights) ?? [])
        self.offerFailureReports = defaults.object(forKey: Key.offerFailureReports) as? Bool ?? true
        self.askedFailureReports = defaults.stringArray(forKey: Key.askedFailureReports) ?? []
        // `.incremental` is not offered in Settings (see `visibleCases`), but it is
        // honoured when set by hand:
        //
        //     defaults write com.duoupdater.app AppStoreUpdateStrategy incremental
        //
        // That is deliberately the only way in. The route is under long-term
        // evaluation and not something to hand a user; this keeps it reachable for
        // that evaluation without shipping it. It used to be coerced back to `.full`
        // here *and written back*, so the command above could not stick at all.
        let storedAppStoreStrategy = AppStoreUpdateStrategy(
            rawValue: defaults.string(forKey: Key.appStoreUpdateStrategy) ?? "") ?? .full
        self.appStoreUpdateStrategy = storedAppStoreStrategy
        if storedAppStoreStrategy == .incremental {
            // Marks every session that ran on the unlisted route, so a later report of
            // odd App Store behaviour can be tied to it without guessing.
            Log.app.notice("prefs: App Store route is the unlisted incremental (AX) one — set by hand via defaults")
        }
        self.vendorInstallPolicy = VendorInstallPolicy(
            rawValue: defaults.string(forKey: Key.vendorInstallPolicy) ?? "") ?? UpdateSettings.vendorInstallPolicyDefault
        self.allowsDigestOnlyInstalls = defaults.bool(forKey: Key.allowsDigestOnlyInstalls)
        // First launch that finds no choice recorded decides one from the Full Disk
        // Access this Mac has right now, and writes it down
        // (`TestFlightDetection.firstRunDefault` explains both halves). Written here
        // rather than left to resolve on each read, so the answer cannot change
        // later behind the user's back when the permission does. An unreadable
        // value — a hand-typed `defaults write` with a typo — is a value the user
        // meant to set, so it is not silently overwritten with the migration; it
        // falls back to `.off`, the state that reads nothing.
        if let stored = defaults.string(forKey: Key.testFlightDetection) {
            self.testFlightDetection = TestFlightDetection(rawValue: stored) ?? .off
            if TestFlightDetection(rawValue: stored) == nil {
                Log.app.error("prefs: TestFlight detection is set to \(stored, privacy: .public), which is not one of \(TestFlightDetection.allCases.map(\.rawValue).joined(separator: "/"), privacy: .public) — reading it as off")
            }
        } else {
            let migrated = TestFlightDetection.firstRunDefault(
                fullDiskAccess: TCCPreflight.fullDiskAccessStatus())
            self.testFlightDetection = migrated
            defaults.set(migrated.rawValue, forKey: Key.testFlightDetection)
            Log.app.notice("prefs: TestFlight detection not set — starting at \(migrated.rawValue, privacy: .public)")
        }
        self.customScanPaths = defaults.stringArray(forKey: Key.customScanPaths) ?? []
        let brewFallback = BrewFallbackPolicy(defaults: defaults)
        self.brewFallbackByDefault = brewFallback.checksOtherSourcesByDefault
        self.brewFallbackKeys = brewFallback.allowedKeys
        self.brewFallbackBlockedKeys = brewFallback.blockedKeys
        self.watchedAppKeys = Set(defaults.stringArray(forKey: Key.watchedAppKeys) ?? [])
        let ignored = Set(defaults.stringArray(forKey: Key.ignoredKeys) ?? [])
        self.ignoredKeys = ignored
        self.hiddenIgnoredKeys = Set(defaults.stringArray(forKey: UpdateSettings.hiddenIgnoredKeysKey) ?? [])
            .intersection(ignored)
        self.declinedElevationKeys = Set(defaults.stringArray(forKey: Key.declinedElevationKeys) ?? [])
        self.skippedVersions = defaults.dictionary(forKey: Key.skippedVersions) as? [String: String] ?? [:]
        self.lastCheckDate = defaults.object(forKey: Key.lastCheckDate) as? Date
        self.fullDiskAccessGuidance = FullDiskAccessGuidance.State(
            timesAsked: defaults.integer(forKey: Key.fullDiskAccessAsks),
            appsWhenLastAsked: Set(defaults.stringArray(forKey: Key.fullDiskAccessAskedApps) ?? []))
        self.lastSeenSelfVersion = defaults.string(forKey: Key.lastSeenSelfVersion)
        // The list key is the ledger; the old single-version key is folded in for
        // whatever another build announced while this one was not the one running.
        // On the first launch after the upgrade the list key is absent and the fold
        // is the whole migration.
        var ledger = NotifiedUpdateVersions(
            persisted: defaults.dictionary(forKey: Key.notifiedVersionList) ?? [:])
        ledger.mergeLastAnnounced(defaults.dictionary(forKey: Key.notifiedVersions) ?? [:])
        self.notifiedVersions = ledger
        self.notifiedStagedVersions =
            defaults.dictionary(forKey: Key.notifiedStagedVersions) as? [String: String] ?? [:]
        self.notificationBaselineSeeded = defaults.bool(forKey: Key.notificationBaselineSeeded)
        self.marketingByBuild = defaults.dictionary(forKey: Key.marketingByBuild) as? [String: String] ?? [:]
        self.stagedPackages =
            defaults.dictionary(forKey: Key.stagedPackages) as? [String: [String: String]] ?? [:]
        automaticUpdatesSnapshot.set(automaticUpdates)
        scheduledChecksSnapshot.set(checkFrequency.interval != nil)
        runningAppsSnapshot.set(automaticUpdatesRunningApps)
        observeExternalWrites()
        // `didSet` does not fire for assignments inside `init`, so the token read
        // out of the Keychain a few lines up would otherwise never reach the core
        // package — the launch path is precisely the one that has no environment
        // and no `gh` to fall back on.
        ChangelogService.setExplicitGitHubToken(self.githubToken)
        GitHubToken.setUsesCLI(self.useGitHubCLIToken)
        // Same reason as the line above: `didSet` does not fire inside `init`,
        // so without this the store would stay pointed at the boot volume for
        // the whole session no matter what the user configured.
        BackupStore.configure(
            self.backupDestination, known: BackupDestination.known(from: defaults))
        BackupStore.configure(compression: self.backupCompression)
        resolveSpotlights()
    }

    // MARK: - What's new in Settings

    /// Work out which "new setting" dots this launch owes the user, then record
    /// that this version has now run.
    ///
    /// Ordering matters and is the whole subtlety: the decision reads the version
    /// that ran *last*, and the write below destroys it. Both happen once, here, at
    /// the earliest point a launch can be observed — deferring either would leave a
    /// window in which some other code path could ask and get the wrong answer.
    private func resolveSpotlights() {
        let previous = defaults.string(forKey: Key.lastRunSelfVersion)
        // Separates "first ever launch" from "upgraded from a build with no
        // ledger". Any of these three keys means this install has a past: the last
        // check, the release notes they have seen, the notification baseline.
        let hasPriorHistory = defaults.object(forKey: Key.lastCheckDate) != nil
            || defaults.object(forKey: Key.lastSeenSelfVersion) != nil
            || defaults.object(forKey: Key.notificationBaselineSeeded) != nil

        pendingSpotlights = SettingsSpotlightLedger.pending(
            catalog: SettingsSpotlights.all,
            currentVersion: Self.currentVersion,
            previousVersion: previous,
            hasPriorHistory: hasPriorHistory,
            acknowledged: acknowledgedSpotlights)

        if previous != Self.currentVersion {
            defaults.set(Self.currentVersion, forKey: Key.lastRunSelfVersion)
        }
    }

    /// This build's marketing version — the namespace `SettingsSpotlight` states
    /// its versions in. Marketing-only is correct here and only here: this is our
    /// own app, and every release bumps this string.
    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Retire the dots for a Settings page the user has now looked at.
    func acknowledgeSpotlights(in section: SettingsSection) {
        let ids = pendingSpotlights.filter { SettingsSpotlights.section(for: $0) == section }
        guard !ids.isEmpty else { return }
        acknowledgedSpotlights.formUnion(ids)
        pendingSpotlights.subtract(ids)
    }

    /// Whether a page — or the Settings window as a whole — still has something to
    /// point at.
    func hasPendingSpotlight(in section: SettingsSection) -> Bool {
        pendingSpotlights.contains { SettingsSpotlights.section(for: $0) == section }
    }

    // MARK: - Cross-process changes

    /// Re-read the ignore and skip lists when **another process** changes them —
    /// today that means `duo ignore` / `duo skip`.
    ///
    /// Necessary because this class caches both in memory and writes the cache
    /// back on `didSet`. Without this, the app's next toggle would persist its
    /// stale copy straight over whatever the CLI wrote, and the CLI would look
    /// like it had silently done nothing.
    ///
    /// KVO rather than `didChangeNotification`: that notification is explicitly
    /// documented as *not* posted for changes made outside the current process,
    /// while KVO on a defaults key is documented to fire "regardless of whether
    /// changes are made within or outside the current process". Developer-forum
    /// reports say the cross-process half does not work; measured on macOS 27.0
    /// (26A5388g) it does — a `defaults write` from another process fires the
    /// observer here. Recorded because the two disagree and the observation is
    /// what this depends on.
    private func observeExternalWrites() {
        externalObserver = DefaultsKeyObserver(
            defaults: defaults,
            keys: [Key.ignoredKeys, UpdateSettings.hiddenIgnoredKeysKey, Key.skippedVersions, Key.declinedElevationKeys]
        ) { [weak self] in
            // Already hopped to the main actor by the observer.
            MainActor.assumeIsolated { self?.reloadVisibilityLists() }
        }
    }

    /// Pull the externally-written lists back off disk. Assignment goes through
    /// `didSet`, which writes the identical value back — harmless, and cheaper than
    /// a second code path — but only when something actually changed, so this cannot
    /// ping-pong with the observer that triggered it.
    ///
    /// Three lists, not two: `duo install` writes the declined-elevation set into
    /// this same suite (`DuoKit/Settings.recordDeclinedElevation`, over the shared
    /// `UpdateSettings.declinedElevationKeysKey`), and the CLI tells the user the
    /// menu bar will offer the panel again — "Remembered so neither `duo` nor the
    /// menu bar re-raises the panel for this copy until the user asks". Without
    /// reloading it here the running app kept its launch-time copy, so it still
    /// offered the one-click and hid the row menu's way back, and then its next
    /// write to that key (a whole-set `didSet`) deleted the CLI's entry outright.
    private func reloadVisibilityLists() {
        let freshIgnored = Set(defaults.stringArray(forKey: Key.ignoredKeys) ?? [])
        let hidden = Set(defaults.stringArray(forKey: UpdateSettings.hiddenIgnoredKeysKey) ?? [])
            .intersection(freshIgnored)
        if hidden != hiddenIgnoredKeys { hiddenIgnoredKeys = hidden }
        if freshIgnored != ignoredKeys {
            let removed = ignoredKeys.subtracting(freshIgnored)
            ignoredKeys = freshIgnored
            Log.app.info("prefs: ignore list changed externally — \(freshIgnored.count, privacy: .public) entries")
            // A copy hidden while it was ignored was never checked, so its row
            // comes back with no verdict — the popover has nothing to draw and
            // drops it until the next scheduled check. The row's own un-ignore
            // re-checks (`AppListModel.recheckAfterUnignore`); the CLI's cannot,
            // so the model is told which keys to look at.
            if !removed.isEmpty { onExternallyUnignored?(removed) }
        }
        let freshSkipped =
            defaults.dictionary(forKey: Key.skippedVersions) as? [String: String] ?? [:]
        if freshSkipped != skippedVersions {
            skippedVersions = freshSkipped
            Log.app.info("prefs: skip list changed externally — \(freshSkipped.count, privacy: .public) entries")
        }
        let freshDeclined = Set(defaults.stringArray(forKey: Key.declinedElevationKeys) ?? [])
        if freshDeclined != declinedElevationKeys {
            declinedElevationKeys = freshDeclined
            Log.app.info("prefs: declined-elevation list changed externally — \(freshDeclined.count, privacy: .public) entries")
        }
    }

    // MARK: - Per-app keys

    /// A stable per-install identity for an app's preferences (ignore, skip,
    /// notification baseline). Keys on the on-disk path — exactly like
    /// `InstalledApp.id`, and deliberately NOT the bundle id: several installed
    /// apps can legitimately share one (the JetBrains-Toolbox Android Studio
    /// channels, Thunderbird stable/esr, …), and a bundle-id key collapses them
    /// so ignoring/skipping one applied to every copy. Kept separate from
    /// `BackupStore.key`: rollback storage has its own compatibility and
    /// collision-avoidance rules, while preferences must preserve old ignore/skip
    /// identities exactly.
    func key(for app: InstalledApp) -> String {
        InstallPreferenceKey.key(for: app)
    }

    func isWatched(_ app: InstalledApp) -> Bool {
        watchedAppKeys.contains(app.id)
    }

    func toggleWatch(_ app: InstalledApp) {
        if isWatched(app) {
            watchedAppKeys.remove(app.id)
        } else {
            watchedAppKeys.insert(app.id)
        }
    }

    /// The previous bundle-id-preferred identity. Entries written before the
    /// switch to per-path keys live under this; we still honour them on read so
    /// an existing ignore/skip never silently resurfaces, and migrate them to the
    /// new key the next time the app is toggled.
    func legacyKey(for app: InstalledApp) -> String {
        InstallPreferenceKey.legacyKey(for: app)
    }

    // MARK: - Custom scan folders

    /// The custom scan folders as URLs, for `AppScanner(extraLocations:)`.
    var customScanLocations: [URL] {
        customScanPaths.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Add a folder to the scan. A picked `.app` resolves to its *parent* folder
    /// (the scan looks for `.app` entries inside a location, never at one). The
    /// path is standardized, then dropped if it's empty, already a built-in root,
    /// or already added. Returns whether it was actually added (so the UI can flag
    /// a no-op duplicate).
    @discardableResult
    func addScanPath(_ url: URL) -> Bool {
        let dir = url.pathExtension == "app" ? url.deletingLastPathComponent() : url
        let path = dir.standardizedFileURL.path
        guard !path.isEmpty, path != "/" else { return false }
        let builtIn = Set(AppScanner.defaultLocations.map { $0.standardizedFileURL.path })
        guard !builtIn.contains(path), !customScanPaths.contains(path) else { return false }
        customScanPaths.append(path)
        return true
    }

    func removeScanPath(_ path: String) {
        customScanPaths.removeAll { $0 == path }
    }

    // MARK: - Ignore

    func isIgnored(_ app: InstalledApp) -> Bool {
        !ignoredKeys.isEmpty && VisibilityRules.isIgnored(app, ignoredKeys: ignoredKeys)
    }

    /// Whether a refresh should spend a request on this app. See
    /// `VisibilityRules.deservesCheck` for why a skipped version still is one.
    func deservesCheck(_ app: InstalledApp) -> Bool {
        VisibilityRules.deservesCheck(app, ignoredKeys: ignoredKeys)
    }

    func isHidden(_ app: InstalledApp) -> Bool {
        !hiddenIgnoredKeys.isEmpty && hiddenIgnoredKeys.contains(app.id)
    }

    func visibleApps(_ rows: [UpdateResult]) -> [UpdateResult] {
        hiddenIgnoredKeys.isEmpty ? rows : rows.filter { !isHidden($0.app) }
    }

    /// A bundle ignore can overlap a normalized path ignore on one copy.
    /// Split all linked entries together so removing any one exact path
    /// cannot also remove a sibling's last ignore. Leave unrelated keys alone.
    private func expandingIgnores(_ candidates: Set<String>, among results: [UpdateResult]) -> Set<String> {
        var pending = ignoredKeys.intersection(candidates)
        guard !pending.isEmpty else { return ignoredKeys }
        var copies: [String: [InstalledApp]] = [:]
        for row in results {
            for alias in Set([key(for: row.app), legacyKey(for: row.app)]) where ignoredKeys.contains(alias) {
                copies[alias, default: []].append(row.app)
            }
        }
        var keys = ignoredKeys
        while let shared = pending.popFirst() {
            keys.remove(shared)
            for app in copies[shared] ?? [] {
                keys.insert(app.id)
                let path = key(for: app), bundle = legacyKey(for: app)
                if keys.contains(path) { pending.insert(path) }
                if keys.contains(bundle) { pending.insert(bundle) }
            }
        }
        return keys
    }

    func ignoreAndHide(_ app: InstalledApp, among results: [UpdateResult]) {
        var keys = expandingIgnores([key(for: app), legacyKey(for: app)], among: results)
        keys.insert(app.id)
        ignoredKeys = keys
        hiddenIgnoredKeys.insert(app.id)
    }

    func setIgnored(_ ignored: Bool, _ app: InstalledApp) {
        if ignored {
            ignoredKeys.insert(app.id)
        } else {
            // Clear exact, normalized and legacy keys.
            removeIgnored(key: app.id)
            ignoredKeys.remove(key(for: app))
            ignoredKeys.remove(legacyKey(for: app))
        }
    }

    /// Carry an install's preferences from one path to another, for a bundle
    /// renamed in place (`XcodeSideBySideInstaller.staleName`). The same install
    /// at a new name must keep its ignore, its skipped version and its declined
    /// prompt — losing them would silently make it nag again.
    ///
    /// The notification baselines are deliberately not moved: they only decide
    /// whether a banner was already posted, and a duplicate banner for a rename
    /// is harmless, where a half-migrated set of keys is not.
    func migrateInstallPreferences(fromPath old: String, toPath new: String, bundleID: String, among results: [UpdateResult]) {
        guard old != new else { return }
        if watchedAppKeys.remove(old) != nil { watchedAppKeys.insert(new) }
        let oldKey = InstallPreferenceKey.preferenceKey(old)
        let newKey = InstallPreferenceKey.preferenceKey(new)
        if ignoredKeys.contains(old) || ignoredKeys.contains(oldKey) {
            // Automatic renames share one pre-move scan. Bundle ignores still
            // cover every renamed copy (including copies folded by the scanner).
            // Only split path aliases here, never materialize a bundle ignore
            // using paths that earlier moves may already have vacated.
            let aliases = ignoredKeys.intersection([oldKey, newKey])
            var keys = ignoredKeys.subtracting(aliases)
            keys.remove(old)
            for row in results where row.id != old && aliases.contains(key(for: row.app)) {
                if !keys.contains(legacyKey(for: row.app)) { keys.insert(row.id) }
            }
            if hiddenIgnoredKeys.contains(old) || !keys.contains(InstallPreferenceKey.preferenceKey(bundleID)) {
                keys.insert(new)
            }
            ignoredKeys = keys
            if hiddenIgnoredKeys.remove(old) != nil { hiddenIgnoredKeys.insert(new) }
        }
        guard oldKey != newKey else { return }
        var brewPolicy = brewFallback
        brewPolicy.migrate(from: oldKey, to: newKey)
        store(brewPolicy)
        if let skipped = skippedVersions.removeValue(forKey: oldKey) { skippedVersions[newKey] = skipped }
        if declinedElevationKeys.remove(oldKey) != nil { declinedElevationKeys.insert(newKey) }
        automaticUpdateChoices.migrate(from: oldKey, to: newKey)
        if let observation = automaticUpdateObservations.removeValue(forKey: oldKey) {
            automaticUpdateObservations[newKey] = observation
            if let data = try? JSONEncoder().encode(automaticUpdateObservations) {
                defaults.set(data, forKey: AutomaticUpdateChoices.observationsKey)
            }
        }
    }

    /// Ignore whatever app will be at `path`, before it exists — Settings →
    /// Xcode's side-by-side install marks its new copy so it is never offered an
    /// update. Returns whether the key was newly added, so a failed install
    /// removes only what it added.
    @discardableResult
    func ignore(path: URL) -> Bool {
        guard !ignoredKeys.contains(InstallPreferenceKey.preferenceKey(path.path)) else { return false }
        return ignoredKeys.insert(path.path).inserted
    }

    // MARK: - Declined administrator prompts

    func isElevationDeclined(_ app: InstalledApp) -> Bool {
        ElevationRules.isDeclined(app, declinedKeys: declinedElevationKeys)
    }

    func setElevationDeclined(_ declined: Bool, _ app: InstalledApp) {
        if declined {
            declinedElevationKeys.insert(key(for: app))
        } else {
            // Drop both forms, exactly as un-ignoring does: a legacy bundle-id
            // entry left behind would keep the row demoted to "Open" with no way
            // left in the UI to clear it.
            declinedElevationKeys.remove(key(for: app))
            declinedElevationKeys.remove(legacyKey(for: app))
        }
    }

    // MARK: - Skip version

    func isVersionSkipped(_ app: InstalledApp, version: VersionSide?) -> Bool {
        VisibilityRules.isVersionSkipped(app, version: version, skippedVersions: skippedVersions)
    }

    func skipVersion(_ version: VersionSide, _ app: InstalledApp) {
        skippedVersions[key(for: app)] = VisibilityRules.skipKey(version)
    }

    /// Whether any skip is stored for this exact installed copy. Used when an
    /// ignored row was deliberately not checked and therefore has no remote
    /// version to compare, but a global Setapp launch could still update it.
    func hasSkippedVersion(_ app: InstalledApp) -> Bool {
        skippedVersions[key(for: app)] != nil
            || skippedVersions[legacyKey(for: app)] != nil
    }

    func clearSkip(_ app: InstalledApp) {
        skippedVersions[key(for: app)] = nil
        skippedVersions[legacyKey(for: app)] = nil
    }

    /// Key-based removals for the Settings list, where we only have the stored key
    /// (the app may not be in the current scan).
    func removeIgnored(key: String) {
        ignoredKeys.remove(key)
        hiddenIgnoredKeys.remove(key)
    }
    func clearSkip(key: String) { skippedVersions[key] = nil }

    // MARK: - Launch at login

    private func applyLaunchAtLogin() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Non-fatal: an ad-hoc-signed dev build can't always register a login
            // item. Keep the remembered intent; the system simply won't honor it.
            Log.app.error("launch-at-login \(self.launchAtLogin ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
