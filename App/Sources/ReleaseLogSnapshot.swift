import Foundation
import DuoUpdaterCore

/// One read of the store, shared by both ways of looking at it. Switching tabs
/// doesn't change the order of releases, the local day boundaries or the counts.
final class ReleaseLogSnapshot {
    struct Row: Identifiable {
        let appID: String
        let appName: String
        let event: ReleaseEvent

        // Older histories can repeat even the same version and vendor
        // timestamp with different detections. Keep those rows distinct,
        // but leave the mutable app display name out of their identity.
        struct ID: Hashable {
            let appID: String
            let event: ReleaseEvent
        }

        var id: ID { ID(appID: appID, event: event) }
    }

    enum Line {
        case header(Date)
        case release(Row, last: Bool)
    }

    /// Keep coordinates into the immutable source arrays. The hidden pane
    /// can still be displaying the previous snapshot during a refresh. It
    /// needs only an index, not another copy of every full release row.
    struct Lines: RandomAccessCollection {
        fileprivate enum Position {
            case header(Date)
            case release(app: Int, event: Int, last: Bool)
        }

        fileprivate let timelines: [AppReleaseTimeline]
        fileprivate let positions: [Position]

        var startIndex: Int { positions.startIndex }
        var endIndex: Int { positions.endIndex }

        func isHeader(at index: Int) -> Bool {
            if case .header = positions[index] { return true }
            return false
        }

        /// A deep anchor lookup should only compare events of the same
        /// app, without constructing a presentation row for every release.
        func firstIndex(ofRelease id: Row.ID) -> Int? {
            positions.firstIndex { position in
                guard case .release(let app, let event, _) = position else { return false }
                return timelines[app].appID == id.appID && timelines[app].events[event] == id.event
            }
        }

        subscript(index: Int) -> Line {
            switch positions[index] {
            case .header(let date):
                return .header(date)
            case .release(let app, let event, let last):
                let timeline = timelines[app]
                let row = Row(appID: timeline.appID, appName: timeline.appName, event: timeline.events[event])
                return .release(row, last: last)
            }
        }
    }

    let apps: [AppReleaseTimeline]
    let count: Int
    let lines: Lines
    let calendar: Calendar
    let stats: ReleaseStats

    init(timelines: [AppReleaseTimeline], calendar: Calendar) {
        self.calendar = calendar
        apps = timelines.filter { !$0.events.isEmpty }.sorted { a, b in
            a.events.count != b.events.count ? a.events.count > b.events.count
                : a.appName.localizedCaseInsensitiveCompare(b.appName) == .orderedAscending
        }
        let events = timelines.flatMap(\.events)
        count = events.count
        stats = ReleaseStats(events: events, calendar: calendar)

        // Sort just the timestamps and their offsets. Moving full events through
        // the comparator and sort copies every version, path and source.
        var order: [(time: Date, app: Int, event: Int)] = []
        order.reserveCapacity(count)
        for (app, timeline) in timelines.enumerated() {
            for (index, event) in timeline.events.enumerated() {
                order.append((event.timestamp, app, index))
            }
        }
        order.sort { $0.time > $1.time }
        // Find each local day once. The first timestamp before its start
        // belongs to another day, even across DST changes. Knowing the header
        // count up front also avoids growing a nearly full array of rows.
        var days: [(date: Date, start: Int)] = []
        for (index, item) in order.enumerated() {
            if let day = days.last, item.time >= day.date { continue }
            days.append((calendar.startOfDay(for: item.time), index))
        }

        var lines: [Lines.Position] = []
        lines.reserveCapacity(count + days.count)
        for (index, day) in days.enumerated() {
            lines.append(.header(day.date))
            let end = index + 1 < days.count ? days[index + 1].start : order.endIndex
            for i in day.start..<end {
                let item = order[i]
                lines.append(.release(app: item.app, event: item.event, last: i + 1 == end))
            }
        }
        self.lines = Lines(timelines: timelines, positions: lines)
    }
}
