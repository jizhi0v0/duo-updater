import Foundation
import DuoUpdaterCore

/// One reusable table row per visible app or download. Keeping all the details
/// inside an app's stack used to build its entire history at the first scroll
/// into that app. Each line shares the stat's copy-on-write events array.
struct TrafficLedgerLine: Identifiable {
    struct ID: Hashable {
        let appID: String
        let date: Date?
        let occurrence: Int
    }

    enum Content {
        case app(dividerAbove: Bool)
        case download(index: Int, last: Bool)
    }

    let id: ID
    let stat: AppTrafficStat
    let content: Content

    static func lines(for ranked: [AppTrafficStat], expanded: Set<String>, removed: Bool) -> [Self] {
        var lines: [Self] = []
        for stat in ranked {
            let header = ID(appID: stat.id, date: nil, occurrence: 0)
            lines.append(Self(id: header, stat: stat, content: .app(dividerAbove: removed || !lines.isEmpty)))
            guard expanded.contains(stat.id) else { continue }
            let order = stat.events.indices.sorted { stat.events[$0].date > stat.events[$1].date }
            // The store orders ties by rowid. Count only those ties so even
            // identical downloads are distinct, and an earlier timestamp
            // inserted after a clock correction cannot move the scroll anchor.
            var previous: Date?
            var occurrence = 0
            for index in order {
                let date = stat.events[index].date
                occurrence = previous == date ? occurrence + 1 : 0
                previous = date
                let id = ID(appID: stat.id, date: date, occurrence: occurrence)
                lines.append(Self(id: id, stat: stat, content: .download(index: index, last: index == order.last)))
            }
        }
        return lines
    }
}
