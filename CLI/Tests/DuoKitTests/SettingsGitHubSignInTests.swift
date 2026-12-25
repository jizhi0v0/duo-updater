import Testing
import Foundation
@testable import DuoKit
import DuoUpdaterCore

/// `duo` follows the app's GitHub sign-in settings: the "Use the GitHub CLI's
/// sign-in" switch and the token pasted into Settings.
///
/// Both live in Core as process globals the app fills from `Preferences`. `duo`
/// only used them for `Settings.githubToken`, so the paths that ask the globals —
/// `GitHubToken.resolve()` in `duo verify`, and the uv, bun and mise token
/// hand-off in `duo install` — still read `GH_TOKEN` and ran `gh` for a user who
/// had turned both off.
///
/// The Keychain is injected and the preferences domain is a scratch suite, so
/// nothing here reads the user's token or raises a prompt. `GH_TOKEN` is set in
/// this process only, hence the serialized suite.
@Suite(.serialized) struct SettingsGitHubSignInTests {

    /// Runs `body` with `GH_TOKEN` set to `value`, or unset, and the globals at
    /// their defaults before and after.
    private func withEnvironmentToken(_ value: String? = "token-from-the-environment",
                                      _ body: () async -> Void) async {
        let previous = ProcessInfo.processInfo.environment["GH_TOKEN"]
        if let value { setenv("GH_TOKEN", value, 1) } else { unsetenv("GH_TOKEN") }
        GitHubToken.setUsesCLI(true)
        ChangelogService.setExplicitGitHubToken(nil)
        await body()
        GitHubToken.setUsesCLI(true)
        ChangelogService.setExplicitGitHubToken(nil)
        if let previous { setenv("GH_TOKEN", previous, 1) } else { unsetenv("GH_TOKEN") }
    }

    @Test func installProtectionLoadsIndependentlyOfKeepingBackups() async {
        let scratch = ScratchDefaults("install-protection")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)
        scratch.defaults.set(false, forKey: UpdateSettings.keepBackupsKey)
        await withEnvironmentToken(nil) {
            let initial = await Settings.load(defaults: scratch.defaults, keychain: { _ in nil }, store: { _, _ in })
            #expect(initial.installProtection && !initial.keepBackups)
            scratch.defaults.set(false, forKey: UpdateSettings.installProtectionKey)
            scratch.defaults.set(true, forKey: UpdateSettings.keepBackupsKey)
            let changed = await Settings.load(defaults: scratch.defaults, keychain: { _ in nil }, store: { _, _ in })
            #expect(!changed.installProtection && changed.keepBackups)
        }
    }

    @Test func brewFallbackPreferenceReachesChecker() async {
        let scratch = ScratchDefaults("brew-fallback-load")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)
        let key = InstallPreferenceKey.preferenceKey("/Applications/Example.app")
        let blocked = InstallPreferenceKey.preferenceKey("/Applications/SourceGit.app")
        scratch.defaults.set([key], forKey: UpdateSettings.brewFallbackKeysKey)
        scratch.defaults.set([blocked], forKey: UpdateSettings.brewFallbackBlockedKeysKey)
        scratch.defaults.set(true, forKey: UpdateSettings.brewFallbackByDefaultKey)
        let expected = BrewFallbackPolicy(
            checksOtherSourcesByDefault: true, allowedKeys: [key], blockedKeys: [blocked])
        await withEnvironmentToken(nil) {
            let settings = await Settings.load(defaults: scratch.defaults, keychain: { _ in nil }, store: { _, _ in })
            #expect(settings.brewFallback == expected)
            #expect(Inventory.checker(settings).brewFallback == expected)
        }
    }

    /// Mutation: drop the `GitHubToken.setUsesCLI` call from `load`.
    @Test func loadingSettingsAppliesTheSwitchToTheTokenHandOff() async {
        let scratch = ScratchDefaults("github-sign-in-load")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)

        await withEnvironmentToken {
            let settings = await Settings.load(defaults: scratch.defaults, keychain: { _ in nil }, store: { _, _ in })
            #expect(settings.githubToken == nil)
            #expect(GitHubToken.preresolved() == nil)
            #expect(await CLITools.vendorUpdatersGetOurToken() == false)
        }
    }

    /// Mutation: drop the `ChangelogService.setExplicitGitHubToken` call from `load`.
    @Test func theTokenFromSettingsReachesTheTokenHandOffWithTheSwitchOff() async {
        let scratch = ScratchDefaults("github-sign-in-explicit")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)

        // No GH_TOKEN: without the hand-off the globals would send this to `gh`.
        await withEnvironmentToken(nil) {
            let settings = await Settings.load(
                defaults: scratch.defaults,
                keychain: { $0 == "github-token" ? "token-from-settings" : nil }, store: { _, _ in })
            #expect(settings.githubToken == "token-from-settings")
            #expect(await CLITools.vendorUpdatersGetOurToken() == true)
        }
    }

    @Test func anExplicitTokenSkipsSavedCredentialsAndLegacyMigration() async {
        let scratch = ScratchDefaults("github-sign-in-runtime-token")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)
        scratch.defaults.set("token-from-the-plist", forKey: GitHubToken.legacyDefaultsKey)

        await withEnvironmentToken {
            let settings = await Settings.load(
                defaults: scratch.defaults, githubTokenOverride: "token-for-this-run",
                keychain: { account in
                    Issue.record("Unexpected Keychain read for \(account)")
                    return "token-from-keychain"
                }, store: { _, _ in Issue.record("Unexpected Keychain write") })
            #expect(settings.githubToken == "token-for-this-run")
            #expect(settings.alcove == nil)
            #expect(scratch.defaults.string(forKey: GitHubToken.legacyDefaultsKey) == "token-from-the-plist")
            #expect(await CLITools.vendorUpdatersGetOurToken() == true)
        }
    }

    @Test func onlyTheNamedVariableIsUsedAndFailuresDoNotEchoItsName() throws {
        let environment = ["MY_TOKEN": " token-for-this-run \n", "GH_TOKEN": "other-token", "EMPTY": " "]
        #expect(try Settings.githubToken(fromEnvironmentVariable: nil, environment: environment) == nil)
        #expect(try Settings.githubToken(fromEnvironmentVariable: "MY_TOKEN", environment: environment)
            == "token-for-this-run")
        for name in ["EMPTY", "accidentally-pasted-token-value"] {
            do {
                _ = try Settings.githubToken(fromEnvironmentVariable: name, environment: environment)
                Issue.record("Expected a usage error")
            } catch let error as UsageError {
                #expect(error.description == "--github-token-env needs the name of a non-empty environment variable")
            }
        }
    }

    /// `duo verify` never loads settings, so `main` applies the switch alone.
    /// Mutation: make `configureGitHubSignIn(defaults:)` do nothing.
    @Test func theSwitchAloneIsAppliedWithoutLoadingSettings() async {
        let scratch = ScratchDefaults("github-sign-in-switch")
        defer { scratch.clear() }

        await withEnvironmentToken {
            Settings.configureGitHubSignIn(defaults: scratch.defaults)
            // Absent reads as on.
            #expect(GitHubToken.preresolved() == "token-from-the-environment")
            scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)
            Settings.configureGitHubSignIn(defaults: scratch.defaults)
            #expect(GitHubToken.preresolved() == nil)
            #expect(await GitHubToken.resolve() == nil)
        }
    }

    /// A plaintext token left in the app's defaults by an old build is moved into
    /// the Keychain when `duo` loads settings, as the app does at launch, and is
    /// the token the run uses. The Keychain is a dictionary: nothing is written to
    /// the user's.
    ///
    /// Mutation: pass the raw `keychain("github-token")` to `resolve` again → the
    /// plaintext is neither used nor moved.
    @Test func loadingSettingsMovesALegacyPlaintextTokenToTheKeychain() async {
        let scratch = ScratchDefaults("github-sign-in-migrate")
        defer { scratch.clear() }
        scratch.defaults.set(false, forKey: GitHubToken.usesCLIKey)
        scratch.defaults.set("token-from-the-plist", forKey: GitHubToken.legacyDefaultsKey)
        let keychain = Keychain()

        await withEnvironmentToken(nil) {
            let settings = await Settings.load(
                defaults: scratch.defaults, keychain: keychain.read, store: keychain.write)
            #expect(settings.githubToken == "token-from-the-plist")
            #expect(keychain.items["github-token"] == "token-from-the-plist")
            #expect(scratch.defaults.object(forKey: GitHubToken.legacyDefaultsKey) == nil)
        }
    }

    /// A dictionary standing in for the Keychain.
    private final class Keychain: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String: String] = [:]
        var items: [String: String] { lock.withLock { stored } }
        func read(_ account: String) -> String? { lock.withLock { stored[account] } }
        func write(_ value: String, _ account: String) { lock.withLock { stored[account] = value } }
    }
}
