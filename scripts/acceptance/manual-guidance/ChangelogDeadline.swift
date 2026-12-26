
extension ChangelogService {
    // The only code able to release the simulated CLI runs after the lookup.
    // Joining that CLI on timeout would deadlock the probe.
    public static func checkDeadline() async -> Bool {
        let previous = GitHubToken.usesCLI
        GitHubToken.setUsesCLI(true)
        resetGitHubTokenCache()
        defer {
            GitHubToken.setUsesCLI(previous)
            resetGitHubTokenCache()
        }
        let (blocked, release) = AsyncStream<Void>.makeStream()
        let (started, announce) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let lookup = Task {
            await gitHubToken(timeout: .milliseconds(20), environment: [:]) {
                announce.yield(())
                for await _ in blocked {}
                return "late"
            }
        }
        var events = started.makeAsyncIterator()
        guard await events.next() != nil, await lookup.value == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        guard await gitHubToken(environment: [:], cli: { "duplicate" }) == nil,
              rememberedToken(now: Date()).hit == nil else { return false }
        let immediate = await gitHubToken(timeout: .zero, environment: ["GH_TOKEN": "fixture"]) { nil }
        guard immediate == "fixture" else { return false }
        release.finish()
        while await cliLookup.isRunning { await Task.yield() }
        guard await gitHubToken(environment: [:], cli: { "unexpected" }) == "fixture" else { return false }
        resetGitHubTokenCache()
        return await gitHubToken(environment: [:], cli: { "retry" }) == "retry"
    }
}
