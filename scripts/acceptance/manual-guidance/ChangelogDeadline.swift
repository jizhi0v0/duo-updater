
import Synchronization

extension ChangelogService {
    private final class CLIEntries: Sendable {
        private let entries = Mutex(0)
        var count: Int { entries.withLock { $0 } }
        func record() { entries.withLock { $0 += 1 } }
    }

    // The only code able to release the simulated CLI runs after the lookup.
    // Joining that CLI on timeout would deadlock the probe.
    public static func checkDeadline() async -> Bool {
        let previous = GitHubToken.usesCLI
        let previousExplicit = explicitGitHubTokenForTesting
        defer {
            setExplicitGitHubToken(previousExplicit)
            GitHubToken.setUsesCLI(previous)
            resetGitHubTokenCache()
        }
        let entries = CLIEntries()
        let unexpected: @Sendable () async -> String? = {
            entries.record()
            return "unexpected"
        }
        setExplicitGitHubToken("settings")
        for enabled in [true, false] {
            GitHubToken.setUsesCLI(enabled)
            resetGitHubTokenCache()
            guard await gitHubToken(timeout: .zero, environment: ["GH_TOKEN": "environment"],
                                    cli: unexpected) == "settings", entries.count == 0 else { return false }
        }
        setExplicitGitHubToken(nil)
        resetGitHubTokenCache()
        GitHubToken.setUsesCLI(false)
        guard await gitHubToken(environment: ["GH_TOKEN": "ignored"], cli: unexpected) == nil,
              entries.count == 0, rememberedToken(now: Date()).hit == .some(nil) else { return false }
        GitHubToken.setUsesCLI(true)
        guard await checkSharedDeadline() else { return false }
        let (blocked, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let lookup = Task {
            await gitHubToken(timeout: .milliseconds(20), environment: [:], cli: {
                entries.record()
                for await _ in blocked {}
                return "late"
            })
        }
        guard await reached({ entries.count == 1 }), await lookup.value == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        guard await gitHubToken(environment: [:], cli: unexpected) == nil, entries.count == 1,
              rememberedToken(now: Date()).hit == nil else { return false }
        let immediate = await gitHubToken(timeout: .zero, environment: ["GH_TOKEN": "fixture"], cli: unexpected)
        guard immediate == "fixture" else { return false }
        release.finish()
        guard await reached({ await !cliLookup.isRunning }) else { return false }
        guard await gitHubToken(environment: [:], cli: unexpected) == "fixture", entries.count == 1 else { return false }
        resetGitHubTokenCache()
        return await gitHubToken(environment: [:], cli: { "retry" }) == "retry"
    }

    // A broken fixture must not spin for the whole machine run.
    private static func reached(_ state: @Sendable () async -> Bool) async -> Bool {
        let limit = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < limit {
            if await state() { return true }
            do { try await Task.sleep(for: .milliseconds(1)) } catch { return false }
        }
        return false
    }

    private static func checkSharedDeadline() async -> Bool {
        let entries = CLIEntries()
        let duplicate: @Sendable () async -> String? = {
            entries.record()
            return "duplicate"
        }
        let (alarm, fire) = AsyncStream<Void>.makeStream()
        let (blocked, release) = AsyncStream<Void>.makeStream()
        defer { fire.finish(); release.finish() }
        let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void = { _ in
            for await _ in alarm {}
        }
        let lookup = Task {
            await gitHubToken(environment: [:], sleepUntil: sleep, cli: {
                entries.record()
                for await _ in blocked {}
                return "late"
            })
        }
        guard await reached({ await cliLookup.waiterCount == 1 && entries.count == 1 }) else { return false }
        let follower = Task {
            await gitHubToken(environment: [:], sleepUntil: sleep, cli: duplicate)
        }
        guard await reached({ await cliLookup.waiterCount == 2 }) else { return false }
        fire.finish()
        guard await lookup.value == nil, await follower.value == nil,
              rememberedToken(now: Date()).hit == nil,
              await gitHubToken(environment: [:], cli: duplicate) == nil, entries.count == 1,
              rememberedToken(now: Date()).hit == nil else { return false }
        release.finish()
        guard await reached({ await !cliLookup.isRunning }) else { return false }
        return entries.count == 1 && rememberedToken(now: Date()).hit == nil
    }
}
