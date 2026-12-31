import Testing
import Foundation
@testable import DuoUpdaterCore

/// `RefreshLane`: each trigger decided by the lane's own policy, one pass at a
/// time, triggers that arrive during a pass decided after it. Each case names
/// the mutation it fails under; each was applied and watched go red.
@MainActor
struct RefreshLaneTests {

    /// Suspends callers until opened. Counts arrivals, so a test can wait for the
    /// code under test to reach it.
    actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private(set) var arrived = 0

        func wait() async {
            arrived += 1
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    /// What the lane did, in order.
    final class Record: @unchecked Sendable {
        var plans: [Set<String>] = []
        var events: [String] = []
        var laneEvents: [RefreshLaneEvent] = []
        var cancelledInPass: [Bool] = []
        /// What `decide` answers for a trigger; run by default.
        var skip: Set<String> = []
    }

    /// Poll until `condition` holds. The deadline only turns a hang into a failure.
    /// Whether a call has returned yet.
    actor Returned {
        var value = false
        func set() { value = true }
    }

    func until(_ condition: () async -> Bool) async {
        for _ in 0..<2000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("condition never became true")
    }

    /// A settable clock for `sinceLastPass`.
    final class Clock: @unchecked Sendable {
        var now = ContinuousClock.now
    }

    /// A lane whose plan is the set of triggers that said run, and whose first
    /// pass waits at `first`.
    func lane(_ record: Record, first: Gate, passTimeout: Duration = .seconds(60),
              clock: Clock? = nil) -> RefreshLane<Set<String>> {
        let lane = RefreshLane<Set<String>>(
            "test",
            passTimeout: passTimeout,
            clock: { clock?.now ?? ContinuousClock.now },
            decide: { trigger in
                record.skip.contains(trigger.description)
                    ? .skip(because: "told to") : .run([trigger.description], because: "told to")
            },
            merge: { $0.union($1) },
            work: { plan in
                record.plans.append(plan)
                let n = record.plans.count
                record.events.append("pass \(n) start")
                if n == 1 { await first.wait() }
                record.cancelledInPass.append(Task.isCancelled)
                record.events.append("pass \(n) end")
            })
        lane.onEvent = { record.laneEvents.append($0) }
        return lane
    }

    /// Triggers arriving during a pass are decided after it, together, and
    /// their plans merged into one more pass — five opens cost two passes.
    ///
    /// Mutations: `pass()` taking one trigger instead of the whole queue — one
    /// pass per trigger; `running` never cleared — the lane never goes idle.
    @Test func triggersDuringAPassShareOneMorePass() async {
        let record = Record()
        let gate = Gate()
        let lane = lane(record, first: gate)

        let first = Task { await lane.handle(.workbenchOpen) }
        await until { await gate.arrived == 1 }
        let burst = [Task { await lane.handle(.popoverOpen) },
                     Task { await lane.handle(.workbenchFocus) },
                     Task { await lane.handle(.popoverOpen) }]
        // Let the three reach the lane while pass 1 still waits.
        try? await Task.sleep(for: .milliseconds(20))
        await gate.open()
        await first.value
        for request in burst { await request.value }

        #expect(record.plans == [["workbench open"], ["popover open", "workbench focus"]])
        #expect(!lane.isRunning)
    }

    /// The handler is scoped to the pending requests at the start of a pass.
    /// A request arriving during the first decision needs fresh inputs, and
    /// every caller still contributes its own plan and completion.
    @Test func aDecisionHandlerBelongsToOneBatch() async {
        let gate = Gate()
        var batches = 0
        var decisions: [Int] = []
        var completions: [Int] = []
        var plans: [Set<Int>] = []
        var joins = 0
        let lane = RefreshLane<Set<Int>>(
            "tools",
            decisionsForPass: {
                batches += 1
                let batch = batches
                return { _ in
                    decisions.append(batch)
                    if decisions.count == 1 { await gate.wait() }
                    return .run([decisions.count], because: "read")
                }
            },
            merge: { $0.union($1) },
            work: { plans.append($0) })
        lane.onEvent = { if case .joined = $0 { joins += 1 } }
        let first = Task { await lane.handle(.popoverOpen) }
        await until { await gate.arrived == 1 }
        let pending: [RefreshTrigger] = [.popoverOpen, .workbenchFocus, .popoverOpen]
        var callers: [Task<Void, Never>] = []
        for (index, trigger) in pending.enumerated() {
            callers.append(Task { await lane.handle(trigger) { completions.append(index) } })
            await until { joins == index + 1 }
        }
        #expect(decisions == [1])
        await gate.open()
        await first.value
        for caller in callers { await caller.value }
        #expect(decisions == [1, 2, 2, 2])
        #expect(plans == [[1], [2, 3, 4]])
        #expect(completions == Array(pending.indices))
    }

    /// A trigger that joins a running pass returns only after it was decided
    /// and its own pass finished — never on the earlier pass, which began before
    /// it (and before whatever change its caller made).
    ///
    /// Mutations: a joining trigger returning without awaiting the running
    /// task; a joining trigger starting a pass of its own (no `running` check).
    @Test func aJoiningTriggerWaitsForItsOwnPass() async {
        let record = Record()
        let gate = Gate()
        let lane = lane(record, first: gate)

        let first = Task { await lane.handle(.workbenchOpen) }
        await until { await gate.arrived == 1 }
        let joined = Task {
            await lane.handle(.afterAction("brew upgrade"))
            record.events.append("joined returned")
        }
        try? await Task.sleep(for: .milliseconds(20))
        await gate.open()
        await joined.value
        await first.value

        #expect(record.events == ["pass 1 start", "pass 1 end", "pass 2 start", "pass 2 end", "joined returned"])
    }

    /// A trigger its policy skips runs no pass; when every trigger of a burst
    /// is skipped, no second pass runs at all.
    ///
    /// Mutation: a skipped trigger reported as run (`runs: false` → `true`).
    @Test func aSkippedTriggerRunsNothing() async {
        let record = Record()
        record.skip = ["popover open"]
        let gate = Gate()
        let lane = lane(record, first: gate)

        let first = Task { await lane.handle(.workbenchOpen) }
        await until { await gate.arrived == 1 }
        let skipped = Task { await lane.handle(.popoverOpen) }
        try? await Task.sleep(for: .milliseconds(20))
        await gate.open()
        await first.value
        await skipped.value

        #expect(record.plans == [["workbench open"]])
        #expect(record.laneEvents == [
            .decided(.workbenchOpen, runs: true),
            .joined(.popoverOpen),
            .passFinished(answering: [.workbenchOpen]),
            .decided(.popoverOpen, runs: false),
        ])
    }

    /// Cancelling the caller that started a pass — the popover closing under its
    /// `.task` — does not cancel the pass.
    ///
    /// Mutation: forwarding the caller's cancellation into the lane's task
    /// (`withTaskCancellationHandler { … } onCancel: { task.cancel() }`).
    @Test func cancellingTheCallerDoesNotCancelThePass() async {
        let record = Record()
        let gate = Gate()
        let lane = lane(record, first: gate)

        let caller = Task { await lane.handle(.popoverOpen) }
        await until { await gate.arrived == 1 }
        caller.cancel()
        await gate.open()
        await caller.value

        #expect(record.cancelledInPass == [false])
    }

    /// Triggers that do not overlap are each decided and run: the lane collapses
    /// triggers in flight; it is not a cache.
    ///
    /// Mutation: `running` never cleared — the second trigger joins a finished
    /// task and returns with nothing decided.
    @Test func triggersThatDoNotOverlapEachRun() async {
        let record = Record()
        let gate = Gate()
        await gate.open()
        let lane = lane(record, first: gate)

        await lane.handle(.popoverOpen)
        await lane.handle(.popoverOpen)

        #expect(record.plans == [["popover open"], ["popover open"]])
    }

    /// A pass still running after `passTimeout` no longer holds the lane: its
    /// caller returns, and the next trigger runs a pass of its own while the
    /// hung one is left to finish — not cancelled.
    ///
    /// Mutation: `finishes(_:within:)` awaiting the pass with no deadline.
    @Test func aHungPassDoesNotHoldLaterTriggers() async {
        let record = Record()
        let hung = Gate()
        let lane = lane(record, first: hung, passTimeout: .milliseconds(50))

        let first = Task { await lane.handle(.popoverOpen) }
        await until { record.laneEvents.contains(.passTimedOut(answering: [.popoverOpen])) }
        // Without a deadline the first caller would wait on the gate for good:
        // open it, so the test fails instead of hanging.
        if !record.laneEvents.contains(.passTimedOut(answering: [.popoverOpen])) { await hung.open() }
        await first.value
        await lane.handle(.workbenchFocus)

        #expect(record.plans == [["popover open"], ["workbench focus"]])
        #expect(record.events == ["pass 1 start", "pass 2 start", "pass 2 end"])
        await hung.open()
        await until { record.events.count == 4 }
        #expect(record.cancelledInPass == [false, false])
    }

    /// `sinceLastPass` counts from when the last pass's work finished — what a
    /// policy that spaces passes out reads (brew's ten seconds).
    ///
    /// Mutation: `lastPassFinished` never set.
    @Test func sinceLastPassCountsFromTheEndOfTheLastPass() async {
        let record = Record()
        let open = Gate()
        await open.open()
        let clock = Clock()
        let lane = lane(record, first: open, clock: clock)
        #expect(lane.sinceLastPass == nil)

        await lane.handle(.popoverOpen)
        clock.now += .seconds(7)

        #expect(lane.sinceLastPass == .seconds(7))
    }

    /// `handle(_:waitingFor:)` hands the trigger to every lane but returns as
    /// soon as the one named has dealt with it, the others still running.
    ///
    /// Mutations: waiting for every lane; not handing the trigger to the others.
    @Test func lanesCanWaitForOneLaneOnly() async {
        let fast = Record(), slow = Record()
        let open = Gate(), held = Gate()
        await open.open()
        let lanes = RefreshLanes()
        let awaited = lane(fast, first: open)
        lanes.add(awaited)
        lanes.add(lane(slow, first: held))

        let returned = Returned()
        let call = Task {
            await lanes.handle(.workbenchOpen, waitingFor: awaited)
            await returned.set()
        }
        await until { await held.arrived == 1 }
        await until { fast.plans.count == 1 && !awaited.isRunning }
        // The call is done while `slow`'s pass still waits at its gate. Bounded
        // by `until`, so a call that waits for every lane fails rather than hangs.
        await until { await returned.value }
        #expect(slow.events == ["pass 1 start"])
        await held.open()
        await call.value
        await until { slow.events.count == 2 }
    }

    /// `RefreshLanes` hands a trigger to every lane added, and returns when all
    /// of them have dealt with it.
    ///
    /// Mutation: `handle` returning before the group's tasks finish (tasks
    /// started unstructured, not awaited).
    @Test func lanesHandEveryLaneTheTrigger() async {
        let a = Record(), b = Record()
        let open = Gate()
        await open.open()
        let lanes = RefreshLanes()
        lanes.add(lane(a, first: open))
        lanes.add(lane(b, first: open))

        await lanes.handle(.workbenchFocus)

        #expect(a.plans == [["workbench focus"]])
        #expect(b.plans == [["workbench focus"]])
    }
    @Test func completionWaitsForActualWorkAfterTheCallerTimesOut() async {
        let record = Record()
        let gate = Gate()
        let lane = lane(record, first: gate, passTimeout: .milliseconds(50))
        let trigger = RefreshTrigger.backgroundTick(interval: 3600)
        let caller = Task {
            await lane.handle(trigger, afterPass: { record.events.append("completion") })
        }
        await until { record.laneEvents.contains(.passTimedOut(answering: [trigger])) }
        if !record.laneEvents.contains(.passTimedOut(answering: [trigger])) { await gate.open() }
        await caller.value
        #expect(!record.events.contains("completion"))
        await gate.open()
        await until { record.events.contains("completion") }
        #expect(record.events == ["pass 1 start", "pass 1 end", "completion"])
    }

    @Test func skippedTriggersDoNotRunCompletion() async {
        let record = Record()
        record.skip = ["popover open"]
        let gate = Gate()
        let lane = lane(record, first: gate)
        await lane.handle(.popoverOpen, afterPass: { record.events.append("completion") })
        #expect(record.events.isEmpty)
    }

    @Test func lateCompletionWaitsForFollowUpAndExcludesNewPasses() async {
        let firstGate = Gate(), followUpGate = Gate(), callbackGate = Gate()
        let record = Record()
        let lane = RefreshLane<Void>("late-completion", passTimeout: .milliseconds(50),
            decide: { _ in .run((), because: "test") },
            work: {
                let number = record.plans.count + 1
                record.plans.append([])
                record.events.append("pass \(number) start")
                if number == 1 { await firstGate.wait() }
                if number == 2 { await followUpGate.wait() }
                record.events.append("pass \(number) end")
            })
        lane.onEvent = { record.laneEvents.append($0) }
        let scheduled = RefreshTrigger.backgroundTick(interval: 3600)
        let first = Task {
            await lane.handle(scheduled, afterPass: {
                record.events.append("callback start")
                await callbackGate.wait()
                record.events.append("callback end")
            })
        }
        await until { record.laneEvents.contains(.passTimedOut(answering: [scheduled])) }
        if !record.laneEvents.contains(.passTimedOut(answering: [scheduled])) { await firstGate.open() }
        await first.value
        let followUp = Task { await lane.handle(.workbenchOpen) }
        await until { await followUpGate.arrived == 1 }
        await firstGate.open()
        await until { record.events.contains("pass 1 end") }
        #expect(!record.events.contains("callback start"))
        await followUpGate.open()
        await until { await callbackGate.arrived == 1 }
        let next = Task { await lane.handle(.manual) }
        await until { record.laneEvents.contains(.joined(.manual)) }
        #expect(record.plans.count == 2)
        await callbackGate.open()
        await next.value
        await followUp.value
        #expect(record.events == [
            "pass 1 start", "pass 2 start", "pass 1 end", "pass 2 end",
            "callback start", "callback end", "pass 3 start", "pass 3 end",
        ])
    }

}
