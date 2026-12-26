
extension ChangelogService {
    // The only code able to release the simulated CLI runs after the lookup.
    // Joining that CLI on timeout would deadlock the probe.
    public static func checkDeadline() async -> Bool {
        let previous = GitHubToken.usesCLI
        resetGitHubTokenCache()
        defer {
            GitHubToken.setUsesCLI(previous)
            resetGitHubTokenCache()
        }
        GitHubToken.setUsesCLI(false)
        guard await gitHubToken(environment: ["GH_TOKEN": "ignored"], cli: { "unexpected" }) == nil,
              rememberedToken(now: Date()).hit == .some(nil) else { return false }
        GitHubToken.setUsesCLI(true)
        guard await checkSharedDeadline() else { return false }
        let (blocked, release) = AsyncStream<Void>.makeStream()
        let (started, announce) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let lookup = Task {
            await gitHubToken(timeout: .milliseconds(20), environment: [:], cli: {
                announce.yield(())
                for await _ in blocked {}
                return "late"
            })
        }
        var events = started.makeAsyncIterator()
        guard await events.next() != nil, await lookup.value == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        guard await gitHubToken(environment: [:], cli: { "duplicate" }) == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        let immediate = await gitHubToken(timeout: .zero, environment: ["GH_TOKEN": "fixture"], cli: { nil })
        guard immediate == "fixture" else { return false }
        release.finish()
        guard await reached({ await !cliLookup.isRunning }) else { return false }
        guard await gitHubToken(environment: [:], cli: { "unexpected" }) == "fixture" else { return false }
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
        let (alarm, fire) = AsyncStream<Void>.makeStream()
        let (blocked, release) = AsyncStream<Void>.makeStream()
        defer { fire.finish(); release.finish() }
        let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void = { _ in
            for await _ in alarm {}
        }
        let lookup = Task {
            await gitHubToken(environment: [:], sleepUntil: sleep, cli: {
                for await _ in blocked {}
                return "late"
            })
        }
        guard await reached({ await cliLookup.waiterCount == 1 }) else { return false }
        let follower = Task {
            await gitHubToken(environment: [:], sleepUntil: sleep, cli: { "duplicate" })
        }
        guard await reached({ await cliLookup.waiterCount == 2 }) else { return false }
        fire.finish()
        guard await lookup.value == nil, await follower.value == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        release.finish()
        guard await reached({ await !cliLookup.isRunning }) else { return false }
        return rememberedToken(now: Date()).hit == nil
    }
}
