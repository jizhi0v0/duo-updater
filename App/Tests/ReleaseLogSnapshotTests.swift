import Foundation
import Testing
import DuoUpdaterCore

struct ReleaseLogSnapshotTests {
    private func timeline(_ id: String, _ events: [ReleaseEvent]) -> AppReleaseTimeline {
        AppReleaseTimeline(appID: id, appName: "Example", bundleID: nil, events: events)
    }

    @Test func theFeedIncludesAllPrecisionTiersButOnlyTrustedTimesFillTheGrid() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: -8 * 3600))
        let midnight = Date(timeIntervalSince1970: 8 * 3600)
        let early = midnight.addingTimeInterval(-1)
        let later = midnight.addingTimeInterval(10)
        let dateOnly = ReleaseEvent(version: "1", vendorDay: Date(timeIntervalSince1970: 0),
                                    detectedAt: later, sourceName: "Feed")
        let estimate = ReleaseEvent(version: "2", estimatedRange: DateInterval(start: early, end: later),
                                    detectedAt: later, sourceName: "Probe")
        let future = ReleaseEvent(version: "3", publishedAt: later.addingTimeInterval(200),
                                  detectedAt: midnight, sourceName: "Feed")
        let exact = ReleaseEvent(version: "1", publishedAt: early, detectedAt: later, sourceName: "Feed")
        let log = ReleaseLogSnapshot(timelines: [
            timeline("b", [future]), timeline("a", [dateOnly, exact, estimate]), timeline("empty", [])
        ], calendar: calendar)

        #expect(log.apps.map(\.id) == ["a", "b"])
        #expect(log.count == 4)
        #expect(log.stats.total == 1)
        #expect(log.stats.byHour[23] == 1)
        let feed = log.lines.map { line in
            switch line {
            case .header(let date): "day \(Int(date.timeIntervalSince1970))"
            case .release(let row, let last): "\(row.appID) \(row.event.version) \(last)"
            }
        }
        #expect(feed == ["day 28800", "a 2 false", "b 3 true", "day -57600", "a 1 false", "a 1 true"])
        let events = log.lines.compactMap { line -> ReleaseEvent? in
            if case .release(let row, _) = line { return row.event }
            return nil
        }
        #expect(events == [estimate, future, exact, dateOnly])
    }

    @Test func identitiesKeepSeparateCopiesAndRepeatedMarketingVersionsDistinct() {
        let day = Date(timeIntervalSince1970: 0)
        let later = day.addingTimeInterval(60)
        let a = ReleaseEvent(version: "1", publishedAt: day, detectedAt: later, sourceName: "Feed")
        let b = ReleaseEvent(version: "1", publishedAt: later, detectedAt: later, sourceName: "Feed")
        let c = ReleaseEvent(version: "1", vendorDay: day, detectedAt: later, sourceName: "Feed")
        let legacy = ReleaseEvent(version: "1", publishedAt: day, detectedAt: day, sourceName: "Feed")
        let log = ReleaseLogSnapshot(timelines: [timeline("a", [a, b, c, legacy]), timeline("b", [a])],
                                     calendar: Calendar(identifier: .gregorian))
        let rows = log.lines.compactMap { line -> ReleaseLogSnapshot.Row? in
            if case .release(let row, _) = line { return row }
            return nil
        }
        #expect(rows.map(\.event) == [b, a, c, legacy, a])
        #expect(Set(rows.map(\.id)).count == 5)
        for (index, line) in log.lines.enumerated() {
            switch line {
            case .header:
                #expect(log.lines.isHeader(at: index))
            case .release(let row, _):
                #expect(!log.lines.isHeader(at: index))
                #expect(log.lines.firstIndex(ofRelease: row.id) == index)
            }
        }
        #expect(log.lines.firstIndex(ofRelease: .init(appID: "missing", event: a)) == nil)
    }
}
