import Foundation
import DuoUpdaterCore

/// A read-only view of the settings the menu-bar app persists, so `duo` reaches
/// the same verdict for the same app.
///
/// Deliberately read-only. `Preferences` in the app keeps an in-memory copy and
/// writes it back on `didSet`, so a value the CLI writes is overwritten the next
/// time the app touches anything — a CLI that appeared to work and silently
/// didn't. Writes (`duo ignore`, `duo skip`) need a change-notification
/// handshake with the app and are deliberately not here yet. (The one exception
/// is the GitHub token's old plaintext copy, which ``load()`` moves to the
/// Keychain; the app has nothing in memory for that key to overwrite.)
///
/// Key *names* are duplicated from `Preferences.Key` for everything except the
/// two the policy consults, which are shared through `UpdateSettings`. That is
/// the drift risk worth accepting: a wrong name here shows up as a setting the
/// CLI appears to ignore, whereas a wrong policy key would silently change what
/// gets installed.
public struct Settings: Sendable {

    /// The suite the app writes. Passed explicitly because a CLI's own
    /// `UserDefaults.standard` is keyed to its bundle id (or nothing at all when
    /// it has no bundle), and would read an empty universe without complaint.
    public static let suiteName = "com.duoupdater.app"

    /// Remember that the user dismissed this install's administrator prompt, in
    /// the suite the menu-bar app reads. Keyed per install PATH via the shared
    /// `InstallPreferenceKey`, so a decline for one channel of a shared bundle id
    /// does not silence its siblings.
    public static func recordDeclinedElevation(_ app: InstalledApp) {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        var keys = Set(defaults.stringArray(forKey: UpdateSettings.declinedElevationKeysKey) ?? [])
        keys.insert(InstallPreferenceKey.key(for: app))
        defaults.set(Array(keys).sorted(), forKey: UpdateSettings.declinedElevationKeysKey)
    }

    /// Keep a brew copy on Homebrew after another source's build was refused
    /// for its signature (`BrewFallbackPolicy.signingRefusals`), in the suite
    /// the menu-bar app reads.
    public static func recordBrewFallbackSigningRefusal(_ result: UpdateResult) async {
        let refusal = BrewFallbackPolicy.SigningRefusal(
            team: await BrewFallbackPolicy.signingStamp(of: result.app), refusing: result.remote)
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        var refusals = BrewFallbackPolicy(defaults: defaults).signingRefusals
        refusals[InstallPreferenceKey.key(for: result.app)] = refusal
        BrewFallbackPolicy.storeRefusals(refusals, in: defaults)
    }

    /// Point `BackupStore` at whatever disk the user configured in the app.
    ///
    /// Separate from ``load()`` and called once from `main`, before any command
    /// runs, because forgetting it does not fail — it quietly reads a different
    /// store than the app writes. `duo backups list` would then report "No
    /// backups stored." for a machine whose backups are all sitting on an
    /// external disk, which reads as data loss rather than as a missing call.
    public static func configureBackupStore() {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        BackupStore.configure(
            BackupDestination.load(from: defaults),
            known: BackupDestination.known(from: defaults))
    }

    /// How hard to squeeze a bundle on its way to the backup disk, as the app
    /// has it set. Read here rather than passed in so `duo backups sync` writes
    /// archives the app would have written — a CLI that quietly used a different
    /// algorithm would leave a store whose sizes nobody could explain.
    public static func backupCompression() -> BundleArchive.Compression {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        return defaults.string(forKey: UpdateSettings.backupCompressionKey)
            .flatMap(BundleArchive.Compression.init(rawValue:))
            ?? UpdateSettings.backupCompressionDefault
    }

    public var updateSettings: UpdateSettings
    public var brewFallback = BrewFallbackPolicy()
    public var ignoredKeys: Set<String>
    /// App preference key → the version the user chose to skip.
    public var skippedVersions: [String: String]
    public var customScanPaths: [String]
    public var maxConcurrency: Int
    /// What the user chose DuoUpdater should do about TestFlight betas. `duo`
    /// honours the same choice: it reads the same store on the same Mac, so a CLI
    /// that ignored the setting would make "off" true in the menu bar and false at
    /// the prompt — including the "Data Access Blocked" notices turning it off is
    /// meant to stop.
    ///
    /// Only ``TestFlightDetection/readsStore`` is consulted here. The two "on"
    /// states differ by whether a round may start TestFlight of its own accord, and
    /// `duo` never does that: it has no scheduler, and it is not the thing whose
    /// rows go stale between checks.
    public var testFlightDetection: TestFlightDetection
    /// Whether to store a rollback point before replacing a bundle. Defaults to
    /// true when unset, matching the app — a CLI that defaulted the other way
    /// would silently install without the safety net the user believes they have.
    public var keepBackups: Bool
    public var installProtection: Bool = true
    public var githubToken: String?
    public var alcove: AlcoveUpdateSource.Credentials?

    /// The TestFlight detection setting alone, for a caller that needs nothing
    /// else: `load()` also reads three Keychain items and may run `gh auth token`,
    /// which has no deadline and can wait on a prompt nobody answers — a cost
    /// `duo verify`'s sweep must not pay just to learn this one value.
    public static func loadTestFlightDetection() -> TestFlightDetection {
        testFlightDetection(from: UserDefaults(suiteName: suiteName) ?? .standard)
    }

    /// One reading of the key, shared by `load()` and `loadTestFlightDetection()`.
    static func testFlightDetection(from defaults: UserDefaults) -> TestFlightDetection {
        defaults.string(forKey: UpdateSettings.testFlightDetectionKey)
            .flatMap(TestFlightDetection.init(rawValue:)) ?? .off
    }

    /// The "Use the GitHub CLI's sign-in" switch as the app has it; absent reads
    /// as on, as there.
    static func usesGitHubCLI(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: GitHubToken.usesCLIKey) as? Bool ?? true
    }

    /// Hand the switch to this process's `GitHubToken`, as `Preferences` does at
    /// launch. Called once from `main`, for the same reason as
    /// ``configureBackupStore()``: `GitHubToken.resolve()` follows the process
    /// global, which is on until somebody says otherwise, so a command that never
    /// calls ``load()`` (`duo verify`, `duo verify-install`) would read
    /// `GH_TOKEN` and run `gh` for a user who turned both off. Only the defaults
    /// are read here, not the Keychain: those commands stay clear of it.
    public static func configureGitHubSignIn() {
        configureGitHubSignIn(defaults: UserDefaults(suiteName: suiteName) ?? .standard)
    }

    static func configureGitHubSignIn(defaults: UserDefaults) {
        GitHubToken.setUsesCLI(usesGitHubCLI(from: defaults))
    }

    /// Resolve a token from the named environment variable. Errors omit both
    /// the value and the name in case the caller supplied a token as an argument.
    public static func githubToken(
        fromEnvironmentVariable name: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> String? {
        guard let name else { return nil }
        guard let token = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty
        else { throw UsageError("--github-token-env needs the name of a non-empty environment variable") }
        return token
    }

    public static func load(githubTokenOverride: String? = nil) async -> Settings {
        await load(defaults: UserDefaults(suiteName: suiteName) ?? .standard,
                   githubTokenOverride: githubTokenOverride,
                   keychain: { Keychain.string(account: $0) },
                   store: { Keychain.set($0, account: $1) })
    }

    /// `load()` with the preferences domain and the Keychain (read, and write as
    /// value then account) injected for tests. `store` has no default: a test that
    /// forgot it would write the user's real Keychain.
    static func load(
        defaults: UserDefaults, githubTokenOverride: String? = nil,
        keychain: (String) -> String?, store: (String, String) -> Void
    ) async -> Settings {
        let strategy = defaults.string(forKey: UpdateSettings.appStoreUpdateStrategyKey)
            .flatMap(AppStoreUpdateStrategy.init(rawValue:)) ?? .full
        let vendorPolicy = defaults.string(forKey: UpdateSettings.vendorInstallPolicyKey)
            .flatMap(VendorInstallPolicy.init(rawValue:)) ?? UpdateSettings.vendorInstallPolicyDefault

        // Same ladder as the app: the token the user entered, else the
        // environment, else whatever `gh` is logged in as — or the entered token
        // alone, if the user turned the GitHub CLI's sign-in off in Settings
        // (absent reads as on, as there).
        // An old plaintext copy in the defaults is moved to the Keychain here, as
        // the app does at launch: the one write `duo` makes to these settings.
        // A supplied token makes this a run with its own credentials. Skip
        // Keychain access and migration, which can prompt on a fresh VM build.
        let explicit = githubTokenOverride ?? GitHubToken.storedToken(defaults: defaults, read: keychain, write: store)
        let usesCLI = usesGitHubCLI(from: defaults)
        // And the same two values to the Core globals the app sets from
        // `Preferences`: `ChangelogService.gitHubToken()` — what the uv, bun and
        // mise token hand-off asks — resolves from them, not from this call.
        GitHubToken.setUsesCLI(usesCLI)
        ChangelogService.setExplicitGitHubToken(explicit)
        let githubToken = await GitHubToken.resolve(explicit: explicit, usesCLI: usesCLI)
        let alcove: AlcoveUpdateSource.Credentials?
        if githubTokenOverride == nil {
            let licenseKey = keychain("alcove-license-key") ?? ""
            let instanceID = keychain("alcove-instance-id") ?? ""
            alcove = licenseKey.isEmpty || instanceID.isEmpty
                ? nil : AlcoveUpdateSource.Credentials(licenseKey: licenseKey, instanceID: instanceID)
        } else {
            alcove = nil
        }

        return Settings(
            updateSettings: UpdateSettings(
                appStoreUpdateStrategy: strategy, vendorInstallPolicy: vendorPolicy,
                // Read from the same suite the app writes: a refusal recorded in
                // the menu bar has to stop `duo install` re-raising that panel too,
                // or the two disagree about the same app.
                declinedElevationKeys: Set(
                    defaults.stringArray(forKey: UpdateSettings.declinedElevationKeysKey) ?? []),
                // Absent reads as false, as in the app.
                allowsDigestOnlyInstalls: defaults.bool(
                    forKey: UpdateSettings.allowsDigestOnlyInstallsKey)),
            brewFallback: BrewFallbackPolicy(defaults: defaults),
            ignoredKeys: Set(defaults.stringArray(forKey: UpdateSettings.ignoredKeysKey) ?? []),
            skippedVersions: defaults.dictionary(forKey: UpdateSettings.skippedVersionsKey)
                as? [String: String] ?? [:],
            customScanPaths: defaults.stringArray(forKey: "CustomScanPaths") ?? [],
            // 0 means "never set"; the app's own default is 12.
            maxConcurrency: max(1, defaults.integer(forKey: "MaxConcurrency") == 0
                ? 12 : defaults.integer(forKey: "MaxConcurrency")),
            // No key means the menu-bar app has never started on this Mac, so no
            // choice has been recorded (it writes one on first launch). `.off` is
            // the right reading for that: read nothing until somebody has said to.
            testFlightDetection: testFlightDetection(from: defaults),
            keepBackups: UpdateSettings.keepBackups(in: defaults),
            installProtection: UpdateSettings.installProtection(in: defaults),
            githubToken: githubToken,
            alcove: alcove)
    }

    /// Whether a check should spend a request on this app. Only outright ignore
    /// buys the saving — see `VisibilityRules.deservesCheck` for why a skipped
    /// version has to keep being asked about.
    public func deservesCheck(_ app: InstalledApp) -> Bool {
        VisibilityRules.deservesCheck(app, ignoredKeys: ignoredKeys)
    }

    /// The apps a run should actually spend requests on.
    ///
    /// An ignored app's row is filtered out of the output anyway, so asking about
    /// it buys nothing. Two things put it back, and both are the user asking about
    /// that app specifically: naming it on the command line, and asking for hidden
    /// rows. A skipped version is never dropped here — `deservesCheck` says why.
    public func appsWorthChecking(
        _ apps: [InstalledApp], named: Bool = false, includeHidden: Bool = false
    ) -> [InstalledApp] {
        guard !named, !includeHidden else { return apps }
        return apps.filter { deservesCheck($0) }
    }

    /// Whether the user has hidden this app: ignored outright, or told to skip
    /// exactly the version being offered. The same two predicates the app's
    /// `isActionableUpdate` runs, so a row counted here is a row counted there.
    public func isHidden(_ result: UpdateResult) -> Bool {
        VisibilityRules.isIgnored(result.app, ignoredKeys: ignoredKeys)
            || VisibilityRules.isVersionSkipped(
                result.app, version: result.remote?.versionSide,
                skippedVersions: skippedVersions)
    }
}
