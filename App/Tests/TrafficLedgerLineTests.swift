import Foundation
import Testing
import DuoUpdaterCore

struct TrafficLedgerLineTests {
    private func app(_ path: String, times: [TimeInterval]) -> AppTrafficStat {
        let events = times.map {
            TrafficEvent(date: Date(timeIntervalSince1970: $0), fromVersion: "1",
                         toVersion: "2", sourceName: "Feed", bytes: 42)
        }
        return AppTrafficStat(appID: path, appName: "Example", bundleID: nil, events: events)
    }

    @Test func expansionFollowsTheCopyThroughRankingAndRefresh() {
        let first = app("a", times: [1, 2, 2])
        let second = app("b", times: [3])
        let rows = TrafficLedgerLine.lines(for: [first, second], expanded: ["a"], removed: false)
        #expect(rows.map(\.id.appID) == ["a", "a", "a", "a", "b"])
        #expect(rows.map { $0.id.date?.timeIntervalSince1970 } == [nil, 2, 2, 1, nil])
        #expect(Set(rows.map(\.id)).count == rows.count)
        let refreshed = TrafficLedgerLine.lines(for: [second, app("a", times: [1, 2, 2, 4])],
                                                expanded: ["a"], removed: false)
        #expect(refreshed.map { $0.id.date?.timeIntervalSince1970 } == [nil, nil, 4, 2, 2, 1])
        #expect(refreshed.suffix(3).map(\.id) == rows.dropFirst().prefix(3).map(\.id))
        let collapsed = TrafficLedgerLine.lines(for: [second, first], expanded: [], removed: false)
        #expect(collapsed.map(\.id.appID) == ["b", "a"])
    }

    @Test func earlierTransferDoesNotRetargetRowsAtTheSameTimestamp() {
        func downloads(_ times: [TimeInterval]) -> [TrafficLedgerLine] {
            let stat = app("a", times: times)
            return TrafficLedgerLine.lines(for: [stat], expanded: ["a"], removed: false)
        }
        let before = downloads([10, 20, 20, 30])
        let after = downloads([10, 15, 20, 20, 20, 30])
        #expect(before.map(\.id) == [after[0], after[1], after[2], after[3], after[6]].map(\.id))
        #expect(Set(after.map(\.id)).count == after.count)
        let ties = after.compactMap { line -> Int? in
            guard line.id.date?.timeIntervalSince1970 == 20,
                  case .download(let index, _) = line.content else { return nil }
            return index
        }
        #expect(ties == [2, 3, 4])
    }

    @Test func removedGroupAndMultipleExpansionsKeepTheirSeparators() {
        let copies = [app("a", times: [1, 2]), app("b", times: [3])]
        let lines = TrafficLedgerLine.lines(for: copies, expanded: ["a", "b"], removed: true)
        let layout = lines.map { line in
            switch line.content {
            case .app(let divider): divider ? "rule + app" : "app"
            case .download(_, let last): last ? "last" : "detail"
            }
        }
        #expect(layout == ["rule + app", "detail", "last", "rule + app", "last"])
    }
}
