import Foundation
import Testing
@testable import DuoUpdaterCore

/// `InstallCommit.run`: the point of no return. A caller cancelled before it
/// never starts the body; a caller cancelled after it started does not reach
/// the body, which finishes and hands its value back. Task-locals bound outside
/// are still bound inside — a detached task would lose them, and the repo's
/// `@TaskLocal` test overrides (`BackupStore.rootOverride`, …) with them.
///
/// Labels are unique per test (`ZZFixture-…-<uuid>`): the active count is
/// process-wide and other suites run commits in parallel, so a test reads only
/// its own label's count.
@Suite struct InstallCommitTests {

    @TaskLocal static var zzBound: String?

    private struct ZZBodyFailed: Error {}

    /// Mutation: drop the `checkCancellation` → the body runs, red.
    @Test func aCallerCancelledBeforeNeverStartsTheBody() async {
        let ran = Counter()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await InstallCommit.run(Self.label()) { ran.bump(); return 1 }
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(ran.value == 0)
    }

    /// The caller is cancelled while the body runs. The body does not see it —
    /// a `Task.sleep` inside would throw if it did — and its value comes back.
    /// Mutation: call `body()` directly instead of in an unstructured task → the
    /// sleep throws `CancellationError` and the caller gets that, red.
    @Test func aCallerCancelledDuringTheBodyGetsItsValue() async throws {
        let entered = Signal()
        let release = Signal()
        let sawCancel = Flag()
        let task = Task {
            try await InstallCommit.run(Self.label()) {
                entered.fire()
                await release.wait()
                if Task.isCancelled { sawCancel.set() }
                try await Task.sleep(for: .milliseconds(20))
                return 42
            }
        }
        await entered.wait()
        task.cancel()
        release.fire()
        let value = try await task.value
        #expect(value == 42)
        #expect(!sawCancel.value)
    }

    /// Mutation: `Task.detached` instead of `Task` → nil inside, red.
    @Test func aTaskLocalBoundOutsideIsVisibleInside() async throws {
        let seen = try await Self.$zzBound.withValue("ZZFixture-bound") {
            try await InstallCommit.run(Self.label()) { Self.zzBound }
        }
        #expect(seen == "ZZFixture-bound")
    }

    /// Counted while the body runs, uncounted once it returns or throws.
    /// Mutation: drop the decrement on the throwing path → 1 after the throw, red.
    @Test func theActiveCountFollowsTheBody() async throws {
        let label = Self.label()
        #expect(InstallCommit.activeCount(label: label) == 0)
        let during = try await InstallCommit.run(label) {
            (InstallCommit.activeCount(label: label), InstallCommit.isAnyActive, InstallCommit.activeCount)
        }
        #expect(during.0 == 1)
        #expect(during.1)
        #expect(during.2 >= 1)
        #expect(InstallCommit.activeCount(label: label) == 0)

        await #expect(throws: ZZBodyFailed.self) {
            _ = try await InstallCommit.run(label) { () throws -> Int in throw ZZBodyFailed() }
        }
        #expect(InstallCommit.activeCount(label: label) == 0)
    }

    /// A commit inside a commit is the same commit: not counted again, and its
    /// value passes straight through.
    /// Mutation: drop the pass-through → the inner label is counted, red.
    @Test func aNestedCommitPassesThrough() async throws {
        let outer = Self.label()
        let inner = Self.label()
        let seen = try await InstallCommit.run(outer) {
            try await InstallCommit.run(inner) {
                (InstallCommit.activeCount(label: outer), InstallCommit.activeCount(label: inner))
            }
        }
        #expect(seen.0 == 1)
        #expect(seen.1 == 0)
    }

    // MARK: - Helpers

    static func label() -> String { "ZZFixture-commit-\(UUID().uuidString)" }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false
        func set() { lock.withLock { isSet = true } }
        var value: Bool { lock.withLock { isSet } }
    }

    /// A one-shot latch: `wait` returns once `fire` has been called, whether
    /// before or after. Not cancellable on purpose — a waiter that the caller's
    /// cancel reached would say nothing about the body.
    final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func fire() {
            let toResume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                fired = true
                defer { waiters = [] }
                return waiters
            }
            toResume.forEach { $0.resume() }
        }

        func wait() async {
            await withCheckedContinuation { cont in
                let now = lock.withLock { () -> Bool in
                    if fired { return true }
                    waiters.append(cont)
                    return false
                }
                if now { cont.resume() }
            }
        }
    }
}

/// `InstallJobs`: which install is where, and a cancel that answers truthfully.
/// Serialized: the registry is process-wide and `anyCommitting` reads all of it.
@Suite(.serialized) struct InstallJobsTests {

    typealias Signal = InstallCommitTests.Signal
    typealias Flag = InstallCommitTests.Flag

    private struct ZZBodyFailed: Error {}

    static func id() -> String { "ZZFixture-job-\(UUID().uuidString)" }

    /// The job's task, for a cancel closure registered before the task exists.
    /// A cancel that arrives first is applied when the task is set.
    final class TaskHandle: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Error>?
        private var cancelled = false

        func set(_ task: Task<Void, Error>) {
            let cancelNow = lock.withLock { () -> Bool in
                self.task = task
                return cancelled
            }
            if cancelNow { task.cancel() }
        }

        func cancel() {
            let task = lock.withLock { () -> Task<Void, Error>? in
                cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    /// Unknown → nil; registered → preparing; inside a commit → committing; a
    /// commit that returned keeps it committing (past the point of no return);
    /// one that threw puts it back to preparing (nothing changed).
    /// Mutations: never set committing → red; reset to preparing after a
    /// returning commit → red.
    @Test func phasesFollowTheCommits() async throws {
        let failing = Self.id()
        #expect(InstallJobs.phase(of: failing) == nil)
        InstallJobs.register(failing, cancel: {})
        defer { InstallJobs.unregister(failing) }
        #expect(InstallJobs.phase(of: failing) == .preparing)
        await #expect(throws: ZZBodyFailed.self) {
            try await InstallJobs.$currentID.withValue(failing) {
                _ = try await InstallCommit.run("ZZFixture-swap") { () throws -> Int in
                    #expect(InstallJobs.phase(of: failing) == .committing)
                    throw ZZBodyFailed()
                }
            }
        }
        #expect(InstallJobs.phase(of: failing) == .preparing)

        let landing = Self.id()
        InstallJobs.register(landing, cancel: {})
        defer { InstallJobs.unregister(landing) }
        try await InstallJobs.$currentID.withValue(landing) {
            try await InstallCommit.run("ZZFixture-swap") {
                #expect(InstallJobs.phase(of: landing) == .committing)
                #expect(InstallJobs.anyCommitting)
            }
        }
        #expect(InstallJobs.phase(of: landing) == .committing)
        InstallJobs.unregister(landing)
        #expect(InstallJobs.phase(of: landing) == nil)
    }

    /// Cancelled while preparing: the job's own cancel runs, and no commit of
    /// that job starts afterwards — even one whose task the cancel has not
    /// reached (the registry's answer must stay true).
    /// Mutation: drop the registry's `cancelRequested` check in the commit →
    /// the body runs, red.
    @Test func aCancelWhilePreparingCancelsAndNoCommitStarts() async throws {
        let id = Self.id()
        let cancelled = Flag()
        InstallJobs.register(id, cancel: { cancelled.set() })
        defer { InstallJobs.unregister(id) }
        #expect(InstallJobs.cancel(id) == .cancelled)
        #expect(cancelled.value)
        let ran = Flag()
        await #expect(throws: CancellationError.self) {
            try await InstallJobs.$currentID.withValue(id) {
                try await InstallCommit.run("ZZFixture-swap") { ran.set() }
            }
        }
        #expect(!ran.value)
    }

    /// Cancelled while committing: too late, the job's cancel is not called and
    /// the commit finishes.
    /// Mutation: ignore the phase in `cancel` → the job's cancel runs, red.
    @Test func aCancelWhileCommittingIsTooLateAndDoesNotInterrupt() async throws {
        let id = Self.id()
        let cancelled = Flag()
        InstallJobs.register(id, cancel: { cancelled.set() })
        defer { InstallJobs.unregister(id) }
        let entered = Signal()
        let release = Signal()
        let task = Task {
            try await InstallJobs.$currentID.withValue(id) {
                try await InstallCommit.run("ZZFixture-swap") {
                    entered.fire()
                    await release.wait()
                    try await Task.sleep(for: .milliseconds(20))
                    return "landed"
                }
            }
        }
        await entered.wait()
        #expect(InstallJobs.cancel(id) == .tooLate(committing: "ZZFixture-swap"))
        #expect(InstallJobs.cancelAll(where: { $0 == id })[id] == .tooLate(committing: "ZZFixture-swap"))
        release.fire()
        #expect(try await task.value == "landed")
        #expect(!cancelled.value)
    }

    /// A cancel that stands (`cancelStands`, `duo`'s signal), refused while a
    /// commit runs, applies when that commit did not land — under the lock
    /// `beginCommit` checks — so a retry that commits straight after it is
    /// refused, with nothing run between the two commits that could apply it.
    /// Mutation: never set `cancelPending` in `cancel` (or never apply it in
    /// `endCommit`) → the retry runs, red.
    @Test func aStandingCancelStopsTheRetryAfterACommitThatDidNotLand() async throws {
        let outcome = try await Self.refusedCommitThenRetry(cancelStands: true)
        #expect(outcome.result == "refused")
        #expect(!outcome.retryRan)
        #expect(outcome.cancelCalled)
        #expect(outcome.stoppedSomething)
    }

    @Test func quitRequestStopsRetryOnAnOrdinaryGUIJob() async throws {
        let outcome = try await Self.refusedCommitThenRetry(cancelStands: false, stopBeforeRetry: true)
        #expect(!outcome.retryRan)
        #expect(outcome.cancelCalled)
        #expect(outcome.stoppedSomething)
    }

    /// Without `cancelStands` — a window's Cancel, which re-arms instead — a
    /// cancel refused during a commit is not kept: the retry runs, as before.
    /// Mutation: keep every refused cancel → the retry is refused, red.
    @Test func aCancelThatDoesNotStandLetsTheRetryRun() async throws {
        let outcome = try await Self.refusedCommitThenRetry(cancelStands: false)
        #expect(outcome.result == "retried")
        #expect(outcome.retryRan)
        #expect(!outcome.cancelCalled)
        #expect(!outcome.stoppedSomething)
    }

    /// A standing cancel refused during a commit that landed never applies:
    /// the job is past its point of no return for good, and what it does next
    /// (a re-read, a second commit) runs.
    /// Mutation: apply the pending cancel whatever `landed` says → red.
    @Test func aStandingCancelNeverAppliesAfterACommitThatLanded() async throws {
        let id = Self.id()
        let cancelled = Flag()
        let secondRan = Flag()
        InstallJobs.register(id, cancel: { cancelled.set() }, cancelStands: true)
        defer { InstallJobs.unregister(id) }
        let entered = Signal()
        let release = Signal()
        let task = Task {
            try await InstallJobs.$currentID.withValue(id) {
                _ = try await InstallCommit.run("ZZFixture-cmd", landed: { (code: Int) in code == 0 }) {
                    entered.fire()
                    await release.wait()
                    return 0
                }
                try await InstallCommit.run("ZZFixture-second") { secondRan.set() }
            }
        }
        await entered.wait()
        #expect(InstallJobs.cancel(id) == .tooLate(committing: "ZZFixture-cmd"))
        release.fire()
        try await task.value
        #expect(secondRan.value)
        #expect(!cancelled.value)
        #expect(InstallJobs.phase(of: id) == .committing)
    }

    struct RetryOutcome {
        let result: String
        let retryRan: Bool
        let cancelCalled: Bool
        let stoppedSomething: Bool
    }

    /// A command commit that is cancelled (refused: too late) while it runs
    /// and then does not land, followed at once — no suspension in between
    /// that anything else could use — by a retry's commit.
    static func refusedCommitThenRetry(cancelStands: Bool, stopBeforeRetry: Bool = false) async throws -> RetryOutcome {
        let id = Self.id()
        let cancelled = Flag()
        let retryRan = Flag()
        InstallJobs.register(id, cancel: { cancelled.set() }, cancelStands: cancelStands)
        defer { InstallJobs.unregister(id) }
        let entered = Signal()
        let release = Signal()
        let task = Task { () -> (String, Bool) in
            try await InstallJobs.$currentID.withValue(id) {
                _ = try await InstallCommit.run("ZZFixture-cmd", landed: { (code: Int) in code == 0 }) {
                    entered.fire()
                    await release.wait()
                    return 1
                }
                let result: String
                do {
                    try await InstallCommit.run("ZZFixture-retry") { retryRan.set() }
                    result = "retried"
                } catch is CancellationError {
                    result = "refused"
                }
                return (result, InstallJobs.cancelStoppedSomething(id))
            }
        }
        await entered.wait()
        #expect(InstallJobs.cancel(id, stopBeforeRetry: stopBeforeRetry) == .tooLate(committing: "ZZFixture-cmd"))
        release.fire()
        let (result, stopped) = try await task.value
        return RetryOutcome(
            result: result, retryRan: retryRan.value, cancelCalled: cancelled.value, stoppedSomething: stopped)
    }

    /// A body that handed the install over — App Store's button pressed, brew
    /// run — and then threw has not undone it: the job stays committing and a
    /// cancel is too late, so the row's Cancel stays greyed through the
    /// wrap-up. The mark set by a nested commit (a pass-through) is the outer
    /// one's. Outside any commit `handedOver()` does nothing.
    /// Mutation: ignore the mark on a throw → `.preparing` and `.cancelled`, red.
    @Test func aCommitThatThrowsAfterHandingOverStaysCommitting() async throws {
        InstallCommit.handedOver()
        for nested in [false, true] {
            let id = Self.id()
            InstallJobs.register(id, cancel: {})
            defer { InstallJobs.unregister(id) }
            await #expect(throws: ZZBodyFailed.self) {
                try await InstallJobs.$currentID.withValue(id) {
                    _ = try await InstallCommit.run("ZZFixture-press") { () throws -> Int in
                        if nested {
                            try await InstallCommit.run("ZZFixture-inner") { InstallCommit.handedOver() }
                        } else {
                            InstallCommit.handedOver()
                        }
                        throw ZZBodyFailed()
                    }
                }
            }
            #expect(InstallJobs.phase(of: id) == .committing, "nested: \(nested)")
            #expect(InstallJobs.cancel(id) == .tooLate(committing: "ZZFixture-press"), "nested: \(nested)")
        }
    }

    /// Whether a cancel kept anything from running: before any commit, yes;
    /// after a refused run, when the retry is refused for it, yes; after the
    /// only command ran and failed, no — the job ends on that command's result.
    /// Without a cancel, no.
    /// Mutations: drop `!ranACommit` → the first case red; never set
    /// `refusedACommit` → the retry case red; always true → the third red.
    @Test func aCancelSaysWhetherItStoppedAnything() async throws {
        let before = Self.id()
        InstallJobs.register(before, cancel: {})
        defer { InstallJobs.unregister(before) }
        #expect(InstallJobs.cancel(before) == .cancelled)
        #expect(InstallJobs.cancelStoppedSomething(before))

        let retry = Self.id()
        InstallJobs.register(retry, cancel: {})
        defer { InstallJobs.unregister(retry) }
        try await InstallJobs.$currentID.withValue(retry) {
            _ = try await InstallCommit.run("ZZFixture-cmd", landed: { $0 == 0 }) { () -> Int32 in 1 }
            #expect(InstallJobs.cancel(retry) == .cancelled)
            await #expect(throws: CancellationError.self) {
                _ = try await InstallCommit.run("ZZFixture-cmd", landed: { $0 == 0 }) { () -> Int32 in 0 }
            }
        }
        #expect(InstallJobs.cancelStoppedSomething(retry))

        let after = Self.id()
        InstallJobs.register(after, cancel: {})
        defer { InstallJobs.unregister(after) }
        _ = try await InstallJobs.$currentID.withValue(after) {
            try await InstallCommit.run("ZZFixture-cmd", landed: { $0 == 0 }) { () -> Int32 in 1 }
        }
        #expect(InstallJobs.cancel(after) == .cancelled)
        #expect(!InstallJobs.cancelStoppedSomething(after))

        let none = Self.id()
        InstallJobs.register(none, cancel: {})
        defer { InstallJobs.unregister(none) }
        #expect(!InstallJobs.cancelStoppedSomething(none))
    }

    /// A body that reports "refused, nothing changed" by value: `landed` says
    /// no, the value still comes back, and the job is preparing again. One whose
    /// value lands keeps it committing.
    /// Mutation: ignore the predicate → the first job stays committing, red.
    @Test func aCommitWhoseValueDidNotLandLeavesTheJobPreparing() async throws {
        let refused = Self.id()
        InstallJobs.register(refused, cancel: {})
        defer { InstallJobs.unregister(refused) }
        let status = try await InstallJobs.$currentID.withValue(refused) {
            try await InstallCommit.run("ZZFixture-mas", landed: { $0 == 0 }) { () -> Int32 in 1 }
        }
        #expect(status == 1)
        #expect(InstallJobs.phase(of: refused) == .preparing)

        let took = Self.id()
        InstallJobs.register(took, cancel: {})
        defer { InstallJobs.unregister(took) }
        _ = try await InstallJobs.$currentID.withValue(took) {
            try await InstallCommit.run("ZZFixture-mas", landed: { $0 == 0 }) { () -> Int32 in 0 }
        }
        #expect(InstallJobs.phase(of: took) == .committing)
    }

    /// The shape of uv's, bun's and mise's retry (a rejected token, a 403): the
    /// vendor command exits with a failure status, the job is preparing again,
    /// a cancel then is `.cancelled`, and the retry starts nothing. A command
    /// that exits 0 keeps the job committing.
    /// Mutation: ignore the predicate → `.tooLate` and the retry runs, red.
    @Test func aRegisteredCLIJobIsCancellableBetweenARefusedRunAndItsRetry() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZZFixture-cli-retry-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let runs = dir.appendingPathComponent("RUNS")
        let deadline = ChildProcess.Deadline(terminateAfter: .seconds(30), killAfter: .seconds(35))
        func command(exit code: Int) -> CLIToolCommand {
            CLIToolCommand(
                executable: "/bin/sh", arguments: ["-c", "echo run >> \"$0\"; exit \(code)", runs.path],
                pathPrefix: nil)
        }
        func runCount() -> Int {
            ((try? String(contentsOf: runs, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        let id = Self.id()
        let cancelled = Flag()
        InstallJobs.register(id, cancel: { cancelled.set() })
        defer { InstallJobs.unregister(id) }
        let (answer, second) = await InstallJobs.$currentID.withValue(id) {
            () async -> (InstallJobs.CancelResult, CLIToolCommandRunner.Run) in
            _ = await CLIToolCommandRunner.run(
                command(exit: 2), environment: ["PATH": "/usr/bin:/bin"], deadline: deadline, progress: { _ in })
            let answer = InstallJobs.cancel(id)
            let second = await CLIToolCommandRunner.run(
                command(exit: 2), environment: ["PATH": "/usr/bin:/bin"], deadline: deadline, progress: { _ in })
            return (answer, second)
        }
        #expect(answer == .cancelled)
        #expect(cancelled.value)
        if case .couldNotStart = second.result {} else { Issue.record("the retry ran: \(second.result)") }
        #expect(runCount() == 1)

        let landed = Self.id()
        InstallJobs.register(landed, cancel: {})
        defer { InstallJobs.unregister(landed) }
        await InstallJobs.$currentID.withValue(landed) {
            _ = await CLIToolCommandRunner.run(
                command(exit: 0), environment: ["PATH": "/usr/bin:/bin"], deadline: deadline, progress: { _ in })
        }
        #expect(InstallJobs.cancel(landed) == .tooLate(committing: "update command"))
    }

    @Test func anUnknownJobIsNotFound() {
        #expect(InstallJobs.cancel(Self.id()) == .notFound)
    }

    /// `cancelAll` cancels every job still preparing and reports the rest.
    /// Scoped to this test's jobs: `.serialized` holds only within this suite,
    /// and a whole-registry `cancelAll()` cancelled the jobs other suites run
    /// alongside it (`BrewFormulaUpgradeTests`, CI run 39280020300).
    @Test func cancelAllCancelsEveryPreparingJob() {
        let a = Self.id(), b = Self.id()
        let cancelledA = Flag(), cancelledB = Flag()
        InstallJobs.register(a, cancel: { cancelledA.set() })
        InstallJobs.register(b, cancel: { cancelledB.set() })
        defer { InstallJobs.unregister(a); InstallJobs.unregister(b) }
        let answers = InstallJobs.cancelAll(where: { $0 == a || $0 == b })
        #expect(answers[a] == .cancelled)
        #expect(answers[b] == .cancelled)
        #expect(cancelledA.value && cancelledB.value)
    }
}

/// `InstallJobs.run`: a host's job, cancellable through the registry only.
/// Serialized like `InstallJobsTests`, for the same process-wide registry.
/// No `.timeLimit`: it counts the time a test waits for a thread, not just its
/// own run. On CI's 3-core hosted runner about 5,200 tests start in the first
/// 5 s, and this suite's and `InstallRowRunsTests`' first tests, 0.01 s alone,
/// ended 131 and 135 s in (run 39164040853) beside some 100 untimed tests just
/// as slow. Nor would it stop a hang: past the limit it waits for the body.
@Suite(.serialized) struct InstallJobsRunTests {

    typealias Signal = InstallCommitTests.Signal
    typealias Flag = InstallCommitTests.Flag

    /// The phases a job's callback reported, in order.
    final class Phases: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [InstallJobs.Phase] = []
        func append(_ phase: InstallJobs.Phase) { lock.withLock { seen.append(phase) } }
        var value: [InstallJobs.Phase] { lock.withLock { seen } }
    }

    /// Cancelled while queued or preparing: the registry answers `.cancelled`,
    /// the body sees its cancellation, and its commit never starts.
    /// Mutation: drop `handle.set { task.cancel() }` → the body never sees the
    /// cancel; its wait gives up and it answers false, red.
    /// A main-actor host — the menu-bar app's rows — has its job registered by
    /// the time anything else runs on the main actor after the call, so a
    /// Cancel clicked then finds it. The host marks the call on the main actor
    /// right before making it; once the test sees the mark, the host has
    /// reached its first suspension, and with the caller's isolation kept that
    /// is past `register`.
    /// Mutation: drop `isolation:` from `run` → the call hops to the pool
    /// before registering, and the host's first suspension comes before it;
    /// over the rounds some check runs first, red.
    @MainActor @Test func aMainActorCallerIsRegisteredBeforeItFirstSuspends() async {
        @MainActor final class Mark { var calling = false }
        for _ in 0..<200 {
            let id = InstallJobsTests.id()
            let mark = Mark()
            let release = Signal()
            let job = Task { @MainActor in
                mark.calling = true
                await InstallJobs.run(id) { () async -> Void in await release.wait() }
            }
            while !mark.calling { await Task.yield() }
            let registered = InstallJobs.phase(of: id) != nil
            release.fire()
            await job.value
            #expect(registered, "no job registered for \(id) when the main actor next ran")
            if !registered { break }
        }
    }

    @Test func aCancelBeforeTheCommitStopsTheJob() async throws {
        let id = InstallJobsTests.id()
        let entered = Signal()
        let committed = Flag()
        let phases = Phases()
        let job = Task {
            await InstallJobs.run(id, phaseChanged: { phases.append($0) }) { () async -> Bool in
                entered.fire()
                // Stands for the queue, the re-check or the download.
                await InstallCommitTests.untilCancelled()
                do {
                    try await InstallCommit.run("ZZFixture-swap") { committed.set() }
                } catch {}
                return Task.isCancelled
            }
        }
        await entered.wait()
        #expect(InstallJobs.phase(of: id) == .preparing)
        #expect(InstallJobs.cancel(id) == .cancelled)
        #expect(await job.value)
        #expect(!committed.value)
        #expect(phases.value.isEmpty)
        #expect(InstallJobs.phase(of: id) == nil)
    }

    /// Cancelled while committing — by the registry or by the caller's own
    /// task: `.tooLate`, and the wrap-up after the commit runs to its end with
    /// no cancellation in sight.
    /// Mutation: `onCancel: { task.cancel() }` instead of `cancel(id)` → the
    /// wrap-up sees `Task.isCancelled` and its sleep is cut, red.
    @Test func aCancelPastTheCommitLeavesTheWrapUpWhole() async throws {
        let id = InstallJobsTests.id()
        let inCommit = Signal()
        let release = Signal()
        let phases = Phases()
        let caller = Task {
            await InstallJobs.run(id, phaseChanged: { phases.append($0) }) { () async -> [Bool] in
                _ = try? await InstallCommit.run("ZZFixture-swap") {
                    inCommit.fire()
                    await release.wait()
                }
                // The wrap-up: a re-check that a cancel would cut short.
                let cancelledAfter = Task.isCancelled
                let slept = (try? await Task.sleep(for: .milliseconds(50))) != nil
                return [cancelledAfter, slept]
            }
        }
        await inCommit.wait()
        #expect(phases.value == [.committing])
        #expect(InstallJobs.cancel(id) == .tooLate(committing: "ZZFixture-swap"))
        caller.cancel()
        release.fire()
        let wrapUp = await caller.value
        #expect(wrapUp == [false, true])
        #expect(phases.value == [.committing])
    }

    /// The caller's cancellation before the commit still stops the job: it
    /// goes through the registry, which is the job's only canceller.
    @Test func theCallersCancelBeforeTheCommitStopsTheJob() async throws {
        let id = InstallJobsTests.id()
        let entered = Signal()
        let caller = Task {
            await InstallJobs.run(id) { () async -> Bool in
                entered.fire()
                await InstallCommitTests.untilCancelled()
                return Task.isCancelled
            }
        }
        await entered.wait()
        caller.cancel()
        #expect(await caller.value)
    }

    /// A commit that threw reports the job preparing again.
    /// Mutation: drop `changed?(.preparing)` in `endCommit` → red.
    @Test func aCommitThatDidNotLandReportsPreparingAgain() async {
        let id = InstallJobsTests.id()
        let phases = Phases()
        await InstallJobs.run(id, phaseChanged: { phases.append($0) }) {
            _ = try? await InstallCommit.run("ZZFixture-swap") { throw InstallCommitTests.ZZRefused() }
        }
        #expect(phases.value == [.committing, .preparing])
    }
}

extension InstallCommitTests {
    struct ZZRefused: Error {}

    /// Stands for the queue, the re-check or the download: waits until the
    /// task is cancelled — or 10 s, so a cancel that never arrives fails the
    /// test (the caller reads `Task.isCancelled` after) instead of hanging it.
    static func untilCancelled() async {
        for _ in 0..<2000 {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The cancel lines log a job by its leaf: an id is a path under the
    /// user's home, and the prefix is only their account name.
    ///
    /// Mutation: `logName` returns `id` → red.
    @Test func cancelLinesLogAJobByItsLeaf() {
        #expect(InstallJobs.logName("/Users/someone/Applications/Arc.app") == "Arc.app")
        #expect(InstallJobs.logName("cli-tool:claude:/Users/someone/.local/bin/claude") == "claude")
    }
}
