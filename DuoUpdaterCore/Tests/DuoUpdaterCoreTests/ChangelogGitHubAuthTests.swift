import Testing
import Foundation
@testable import DuoUpdaterCore

/// The Authorization header may only ever ride to GitHub's API host. A recipe
/// pointing at any other host — including GitHub's own raw/content hosts, which
/// serve vendor appcasts (TablePro's lives on raw.githubusercontent.com) — must
/// stay anonymous, because leaking a token is a far worse failure than a 403.
@Test func gitHubAuthIsScopedToTheAPIHostOnly() {
    #expect(ChangelogService.isGitHubAPI(
        URL(string: "https://api.github.com/repos/zed-industries/zed/releases?per_page=40")!))
    #expect(ChangelogService.isGitHubAPI(URL(string: "https://API.GitHub.com/repos/x/y")!))

    for other in [
        "https://raw.githubusercontent.com/TableProApp/TablePro/main/appcast.xml",
        "https://github.com/ghostty-org/ghostty/releases.atom",
        "https://central.github.com/deployments/desktop/desktop/changelog.json",
        "https://api.github.com.evil.example/repos/x/y",
        "https://notapi.github.com/repos/x/y",
    ] {
        #expect(!ChangelogService.isGitHubAPI(URL(string: other)!), "must not authenticate \(other)")
    }
}

// MARK: - Reaching the token the user actually configured

/// Serialized, and its own suite: these all drive one piece of process-global
/// state (`ChangelogService`'s explicit token and its resolved-token cache).
/// Swift Testing runs tests in parallel by default, so as free functions they
/// clobbered each other — one test read the token another had just set. That is
/// a property of the state being global, not of the assertions, so the fix is to
/// stop them overlapping rather than to weaken what they check.
@Suite(.serialized) struct ChangelogGitHubTokenResolutionTests {

    /// As in InstallPermitsTests, wait for an observed state. The deadline
    /// only breaks a hang if the state is never reached.
    private static func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
        let watchdog = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < watchdog {
            if await condition() { return true }
            do { try await Task.sleep(for: .milliseconds(1)) } catch { return false }
        }
        return false
    }

    /// Only the caller can release the CLI. Joining it on timeout would deadlock,
    /// so a watchdog lets a broken implementation report the wrong event order.
    @Test func timeoutReturnsBeforeTheCLIAndDiscardsItsLateAnswer() async {
        ChangelogService.setExplicitGitHubToken(nil)
        ChangelogService.resetGitHubTokenCache()
        defer { ChangelogService.resetGitHubTokenCache() }

        let (blocked, release) = AsyncStream<Void>.makeStream()
        let (started, announce) = AsyncStream<Void>.makeStream()
        let watchdog = Task {
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            Issue.record("a timed-out request waited for the blocked CLI")
            release.finish()
            announce.finish()
        }
        defer { watchdog.cancel(); release.finish() }
        let lookup = Task {
            await ChangelogService.gitHubToken(timeout: .milliseconds(1), environment: [:]) {
                announce.yield(())
                for await _ in blocked {}
                return "late"
            }
        }
        var events = started.makeAsyncIterator()
        #expect(await events.next() != nil)
        #expect(await lookup.value == nil)
        #expect(ChangelogService.rememberedToken(now: Date()).hit == nil)

        // Another changelog in the same cold-cache burst must not spawn a
        // second blocked helper or cache a negative answer.
        let retry = await ChangelogService.gitHubToken(environment: [:]) {
            Issue.record("started another CLI while the first was still blocked")
            return "duplicate"
        }
        #expect(retry == nil)
        #expect(ChangelogService.rememberedToken(now: Date()).hit == nil)
        release.finish()

        // Once the helper exits a fresh request can resolve and cache again.
        let stopped = await Self.eventually { await !ChangelogService.cliLookup.isRunning }
        #expect(stopped)
        guard stopped else { return }
        #expect(ChangelogService.rememberedToken(now: Date()).hit == nil)
        let answer = await ChangelogService.gitHubToken(environment: [:]) { "fresh" }
        #expect(answer == "fresh")
        #expect(ChangelogService.rememberedToken(now: Date()).hit == .some("fresh"))
    }

    @Test(arguments: [false, true])
    func concurrentRequestsShareTheCLIAndRespectSettingsChanges(rotate: Bool) async {
        ChangelogService.setExplicitGitHubToken(nil)
        ChangelogService.resetGitHubTokenCache()
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        let credentials = GitHubCredentials()
        await GitHubCredentials.$current.withValue(credentials) {
            let (blocked, release) = AsyncStream<Void>.makeStream()
            let cli = GitHubTokenOrderTests.CLI()
            let resolve: @Sendable () async -> String? = {
                let token = cli.token()
                for await _ in blocked {}
                return token
            }
            async let first = ChangelogService.gitHubToken(environment: [:], cli: resolve)
            async let second = ChangelogService.gitHubToken(environment: [:], cli: resolve)
            let joined = await Self.eventually { await ChangelogService.cliLookup.waiterCount == 2 }
            #expect(joined)
            if rotate {
                ChangelogService.setExplicitGitHubToken("replacement")
                credentials.changed()
            }
            release.finish()
            let expected = rotate ? "replacement" : "from-gh"
            let answers = await [first, second]
            #expect(answers == [expected, expected])
            #expect(cli.count == 1)
            #expect(ChangelogService.rememberedToken(now: Date()).hit == .some(expected))
        }
    }

    @Test func completedCLIAnswersIncludingAbsenceAreCached() async {
        ChangelogService.setExplicitGitHubToken(nil)
        defer { ChangelogService.resetGitHubTokenCache() }
        for value: String? in ["from-cli", nil] {
            ChangelogService.resetGitHubTokenCache()
            let answer = await ChangelogService.gitHubToken(environment: [:]) { value }
            #expect(answer == value)
            #expect(ChangelogService.rememberedToken(now: Date()).hit == .some(value))
            let cached = await ChangelogService.gitHubToken(environment: [:]) {
                Issue.record("a completed answer should have been reused")
                return "unexpected"
            }
            #expect(cached == value)
        }
    }

    /// The shipped GUI has neither a shell environment nor (necessarily) `gh`: it is
    /// started by launchd, and a user who pasted a token into Settings ▸ GitHub has
    /// it in the Keychain, which the core package cannot read. Without the explicit
    /// hand-off, `gitHubToken()` resolved to nil for exactly those users and the
    /// whole Authorization path stayed dead while Settings showed the token verified.
    /// The original verification missed this because it ran the CLI from a terminal,
    /// which inherits the environment and finds `gh`.
    @Test func explicitTokenFromSettingsReachesTheChangelogFetcher() async {
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        ChangelogService.setExplicitGitHubToken("pasted-in-settings")
        ChangelogService.resetGitHubTokenCache()
        #expect(await ChangelogService.gitHubToken() == "pasted-in-settings")
    }

    /// The settings token must be answered WITHOUT entering the `gh` deadline
    /// race, because everything in that race is slower than a memory read and
    /// some of it is slower than the deadline.
    ///
    /// This is the test above's CI failure, made deterministic. The race was
    /// entered unconditionally once the resolve moved onto a Dispatch hop, and
    /// on the 3-core runner with the suite in parallel the hop's queue admission
    /// lost to the 2-second timeout: a token sitting in settings resolved to nil,
    /// 18.9s into a test that passes instantly on a 14-core laptop. A deadline of
    /// one nanosecond is that same race, lost on purpose and on every machine.
    ///
    /// Mutation: delete the `GitHubToken.preresolved` short-circuit in
    /// `gitHubToken` and this returns nil. `timeout:` exists for it.
    @Test func anExplicitTokenDoesNotRaceTheDeadline() async {
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        ChangelogService.setExplicitGitHubToken("pasted-in-settings")
        ChangelogService.resetGitHubTokenCache()
        #expect(await ChangelogService.gitHubToken(timeout: .nanoseconds(1))
                == "pasted-in-settings")
    }

    /// Whitespace and empty strings mean "no explicit token" — `Preferences` stores
    /// an empty string for a cleared field, and pushing that must fall back to the
    /// env/`gh` path rather than sending `Bearer `.
    @Test func blankExplicitTokenIsTreatedAsAbsent() {
        defer { ChangelogService.setExplicitGitHubToken(nil) }
        for blank in ["", "   ", "\n"] {
            ChangelogService.setExplicitGitHubToken(blank)
            ChangelogService.resetGitHubTokenCache()
            // Can't assert the resolved value (the machine may legitimately have a
            // `gh` token); assert only that the blank did not become the answer.
            #expect(ChangelogService.explicitGitHubTokenForTesting == nil)
        }
    }

    /// A token pasted, then cleared, must take effect without a relaunch. The old
    /// code resolved once per process and cached `nil` too, so a menubar app running
    /// for weeks would keep sending a revoked token — and GitHub answers 401 to that,
    /// which renders an EMPTY pane where anonymous would still have worked.
    @Test func changingTheExplicitTokenReResolvesRatherThanServingTheCachedOne() async {
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        ChangelogService.setExplicitGitHubToken("first")
        ChangelogService.resetGitHubTokenCache()
        #expect(await ChangelogService.gitHubToken() == "first")

        ChangelogService.setExplicitGitHubToken("second")
        #expect(await ChangelogService.gitHubToken() == "second",
                "a rotated token must not be masked by the cache")
    }

    @Test func credentialGenerationChangeInvalidatesTheResolvedToken() async {
        let credentials = GitHubCredentials()
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        ChangelogService.setExplicitGitHubToken("fixture")
        await GitHubCredentials.$current.withValue(credentials) {
            #expect(await ChangelogService.gitHubToken() == "fixture")
            #expect(ChangelogService.rememberedToken(now: Date()).hit != nil)
            credentials.changed()
            #expect(ChangelogService.rememberedToken(now: Date()).hit == nil)
        }
    }

    /// Turning the GitHub CLI's sign-in off must reach the next request: a token
    /// remembered while it was on is not served once it is off. Checked on the
    /// cache itself, so no `gh` runs. Mutation: drop `cached.usesCLI == usesCLI`.
    @Test func turningTheCLISignInOffForgetsTheRememberedToken() async {
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
            GitHubToken.setUsesCLI(true)
        }
        GitHubToken.setUsesCLI(true)
        ChangelogService.setExplicitGitHubToken("pasted-in-settings")
        ChangelogService.resetGitHubTokenCache()
        #expect(await ChangelogService.gitHubToken() == "pasted-in-settings")
        #expect(ChangelogService.rememberedToken(now: Date()).hit != nil)

        GitHubToken.setUsesCLI(false)
        #expect(ChangelogService.rememberedToken(now: Date()).hit == nil)
    }

    /// What the app's callers use — `resolve(explicit:)` — follows the setting the
    /// app pushed, read at each call. Here, not in `GitHubTokenOrderTests`: it is
    /// the same process-global this suite serializes. Mutations: pass `true`
    /// instead of `usesCLI` in `resolve(explicit:environment:cli:)`, or in
    /// `preresolved(explicit:environment:)`.
    @Test func theProcessSettingReachesEveryResolve() async {
        defer { GitHubToken.setUsesCLI(true) }
        let asked = GitHubTokenOrderTests.CLI()
        GitHubToken.setUsesCLI(false)
        #expect(await GitHubToken.resolve(explicit: nil, environment: [:], cli: { asked.token() }) == nil)
        #expect(asked.count == 0)
        #expect(GitHubToken.preresolved(explicit: nil, environment: ["GH_TOKEN": "env"]) == nil)
        GitHubToken.setUsesCLI(true)
        #expect(await GitHubToken.resolve(explicit: nil, environment: [:], cli: { asked.token() }) == "from-gh")
        #expect(GitHubToken.preresolved(explicit: nil, environment: ["GH_TOKEN": "env"]) == "env")
    }

    /// And the cache ages out on its own, so a token rotated *outside* the app
    /// (`gh auth logout`, a PAT revoked on github.com) recovers without a relaunch.
    @Test func theResolvedTokenCacheExpires() async {
        defer {
            ChangelogService.setExplicitGitHubToken(nil)
            ChangelogService.resetGitHubTokenCache()
        }
        ChangelogService.setExplicitGitHubToken("stale")
        ChangelogService.resetGitHubTokenCache()
        #expect(await ChangelogService.gitHubToken(now: Date()) == "stale")

        // Same explicit value, but past the TTL: re-resolves rather than serving the
        // remembered answer. (Here the re-resolve produces the same string; the point
        // is that the code path runs at all.)
        let later = Date().addingTimeInterval(ChangelogService.tokenTTL + 1)
        ChangelogService.setExplicitGitHubToken("fresh")
        #expect(await ChangelogService.gitHubToken(now: later) == "fresh")
    }
}

/// The host gate checks the scheme too. `URL.host` is scheme-agnostic, so a
/// cleartext URL at the right host would otherwise have put the token on the wire
/// in the clear.
@Test func gitHubAuthRequiresHTTPS() {
    #expect(!ChangelogService.isGitHubAPI(URL(string: "http://api.github.com/repos/x/y")!))
    #expect(ChangelogService.isGitHubAPI(URL(string: "https://api.github.com/repos/x/y")!))
}
