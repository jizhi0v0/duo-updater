import SwiftUI
import DuoUpdaterCore

/// The Release Log: a global, chronological feed of every release we've seen the
/// apps we track announce — built up over time from each update check. Grouped by
/// the day the vendor *published*, newest first, with the exact time of day on
/// every row (the seed for "what time do these apps like to ship?").
///
/// The timeline includes date-only and estimated releases. Only trustworthy
/// vendor timestamps contribute to the weekday and hour grid in Patterns.
struct ReleaseLogView: View {
    static let windowID = "release-log"

    @Bindable var model: AppListModel
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        var local = calendar
        local.timeZone = timeZone
        return ReleaseLogContent(snapshot: ReleaseLogSnapshot(timelines: model.releaseTimelines, calendar: local))
    }
}

// Keep the mode below the snapshot owner so a tab change only swaps the views.
private struct ReleaseLogContent: View {
    let snapshot: ReleaseLogSnapshot

    /// The two ways to read the log: a chronological feed, or the aggregate
    /// "when do they ship?" pattern view.
    private enum Mode: String, CaseIterable, Identifiable {
        case timeline = "Timeline"
        case patterns = "Patterns"
        var id: String { rawValue }

        /// User-facing label. Kept separate from `rawValue` (which stays a stable,
        /// English identifier) so the segmented control can be translated.
        var displayName: String {
            switch self {
            case .timeline: return String(localized: "Timeline")
            case .patterns: return String(localized: "Patterns")
            }
        }
    }
    @State private var mode: Mode = .timeline

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if snapshot.apps.isEmpty {
                emptyState
            } else {
                ReleaseLogPanes(snapshot: snapshot, showingPatterns: mode == .patterns)
            }
        }
        .frame(minWidth: 460, minHeight: 420)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Release Log").font(.headline)
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !snapshot.apps.isEmpty {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var summary: String {
        let releases = snapshot.count
        let apps = snapshot.apps.count
        guard releases > 0 else { return String(localized: "Releases appear here as the apps you track ship them") }
        return String(localized: "\(releases) releases across \(apps) apps")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 34)).foregroundStyle(.tertiary)
            Text("No releases logged yet").font(.headline)
            Text("As the apps you track publish updates, each release is recorded here. Sparkle, GitHub and Alcove come with an exact publish time; other apps get an estimated “≈” window from when we spot the change. The Patterns view uses only the exact ones.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// Ask AppKit for the visible rows, including when the thumb jumps across
/// years of releases. A SwiftUI section per day builds a list tree for the
/// entire history on every switch, even when only a dozen rows are on screen.
private struct ReleaseLogPanes: NSViewRepresentable {
    let snapshot: ReleaseLogSnapshot
    let showingPatterns: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let scroll = context.coordinator.scroll
        scroll.autoresizingMask = [.width, .height]
        container.addSubview(scroll)
        let table = context.coordinator.table
        table.configureHistory(in: scroll, estimate: 44)
        table.floatsGroupRows = true
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let panes = context.coordinator
        // Keep both scroll positions, but only update the visible pane. Native
        // hiding also takes the inactive controls out of the key view loop.
        panes.scroll.isHidden = showingPatterns
        panes.patterns?.isHidden = !showingPatterns
        if !showingPatterns {
            panes.updateFeed(with: snapshot)
        } else if let patterns = panes.patterns {
            if patterns.rootView.snapshot !== snapshot {
                patterns.rootView = ReleasePatternsView(snapshot: snapshot)
            }
        } else {
            let patterns = NSHostingView(rootView: ReleasePatternsView(snapshot: snapshot))
            patterns.sizingOptions = []
            patterns.frame = container.bounds
            patterns.autoresizingMask = [.width, .height]
            container.addSubview(patterns)
            panes.patterns = patterns
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        let scroll = NSScrollView()
        let table = NSTableView()
        var patterns: NSHostingView<ReleasePatternsView>?
        var snapshot: ReleaseLogSnapshot?

        func updateFeed(with next: ReleaseLogSnapshot) {
            guard snapshot !== next else { return }
            let anchor = readingPosition(in: table)
            snapshot = next
            table.reloadData()
            guard let anchor, let row = next.lines.firstIndex(ofRelease: anchor.id) else { return }
            table.scrollRowToVisible(row)
            table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY - anchor.offset))
        }

        // A check can prepend releases while the user reads another day,
        // even with Patterns in front. Keep the same release at the same
        // height, but let the top of the feed follow new arrivals.
        private func readingPosition(in table: NSTableView) -> (id: ReleaseLogSnapshot.Row.ID, offset: CGFloat)? {
            let visible = table.visibleRect
            guard visible.minY > 0, let rows = snapshot?.lines else { return nil }
            let range = table.rows(in: visible)
            for row in range.location..<NSMaxRange(range) {
                if case .release(let item, _) = rows[row] {
                    return (item.id, table.rect(ofRow: row).minY - visible.minY)
                }
            }
            return nil
        }

        func numberOfRows(in tableView: NSTableView) -> Int { snapshot?.lines.count ?? 0 }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            snapshot?.lines.isHeader(at: row) ?? false
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let snapshot else { return nil }
            return tableView.historyView(tableColumn == nil ? "day" : "event", content: Cell(entry: snapshot.lines[row]))
        }
    }

    private struct Cell: View {
        let entry: ReleaseLogSnapshot.Line
        var body: some View {
            switch entry {
            case .header(let day): dayHeader(day)
            case .release(let row, let last):
                ReleaseRow(event: row)
                    .overlay(alignment: .bottom) {
                        if !last { Divider().padding(.leading, 52) }
                    }
            }
        }

        private func dayHeader(_ day: Date) -> some View {
            HStack {
                Text(day.formatted(.dateTime.weekday(.wide).month().day().year()))
                    .font(.caption).fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}

/// One release in the feed: app icon + name, the version, the source, and the
/// timing — an exact publish time, or an "≈" estimated window for detection-only
/// apps (which is shown muted so it never reads as a precise claim).
private struct ReleaseRow: View {
    let event: ReleaseLogSnapshot.Row

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIconCache.icon(for: event.appID))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(event.appName).font(.body)
                    Text(event.event.version)
                        .font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text(event.event.sourceName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            timing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var timing: some View {
        if let published = event.event.trustedPublishedAt {
            Text(published.formatted(date: .omitted, time: .shortened))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .help("Published \(published.formatted(date: .abbreviated, time: .standard))")
        } else if event.event.publishedAfterDetection {
            Text(event.event.detectedAt.formatted(date: .omitted, time: .shortened))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .help(ReleaseTiming.futureDatedHelp(event.event))
        } else if let day = event.event.vendorDay {
            Text(day.formatted(ReleaseTiming.vendorDayStyle))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .help(ReleaseTiming.vendorDayHelp(day))
        } else if let range = event.event.estimatedRange {
            Text(ReleaseTiming.approxLabel(range))
                .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                .help(ReleaseTiming.approxHelp(range))
        }
    }
}

/// Compact formatting for an estimated release window, shared by the feed and the
/// per-app version list.
enum ReleaseTiming {
    /// A `vendorDay` names a calendar day the vendor stated, not a moment in our
    /// own clock — `Date.FormatStyle`'s default `timeZone` is
    /// `.autoupdatingCurrent`, which would let a UTC-negative reader see the
    /// UTC-midnight `Date` this holds land on the PREVIOUS calendar day. Always
    /// render it in the zone it was recorded in, GMT, with no time component (we
    /// don't have one to show).
    static let vendorDayStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)

    static func vendorDayHelp(_ day: Date) -> String {
        String(localized: "Published on \(day.formatted(vendorDayStyle)) — the vendor gave only a date, not a time.")
    }

    /// A vendor `publishedAt` later than our first sighting is shown at
    /// `detectedAt` instead (see `ReleaseEvent.publishedAfterDetection`); the
    /// tooltip says so and keeps the vendor's claim visible.
    static func futureDatedHelp(_ event: ReleaseEvent) -> String {
        let detected = event.detectedAt.formatted(date: .abbreviated, time: .standard)
        let claimed = (event.publishedAt ?? event.detectedAt).formatted(date: .abbreviated, time: .standard)
        return String(localized: "Detected \(detected). The vendor dates this release \(claimed), after we had already seen it, so the detection time is shown instead.")
    }

    /// "≈ 2:00–6:00 PM" for a tight (≤36h) window, else "≈ within 3d".
    static func approxLabel(_ range: DateInterval) -> String {
        if range.duration <= 36 * 3600 {
            let from = range.start.formatted(date: .omitted, time: .shortened)
            let to = range.end.formatted(date: .omitted, time: .shortened)
            return String(localized: "≈ \(from)–\(to)")
        }
        let days = max(1, Int((range.duration / 86_400).rounded()))
        return String(localized: "≈ within \(days)d")
    }

    static func approxHelp(_ range: DateInterval) -> String {
        let from = range.start.formatted(date: .abbreviated, time: .shortened)
        let to = range.end.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Released sometime between \(from) and \(to) — estimated from when we detected the change, not a vendor date.")
    }
}

// MARK: - Patterns (heatmap)

/// The aggregate "when do these apps like to ship?" view: a weekday × hour
/// heatmap over every recorded release, plus the headline peak. All buckets use
/// the local clock (`Calendar.current`), so a row at "3 PM" means 3 PM here.
private struct ReleasePatternsView: View {
    let snapshot: ReleaseLogSnapshot
    @State private var selection: AppPattern?

    private enum Entry: Identifiable {
        case summary
        case version(ReleaseLogSnapshot.Row, last: Bool)

        var id: ReleaseLogSnapshot.Row.ID? {
            if case .version(let row, _) = self { return row.id }
            return nil
        }
    }

    // Keep only the chosen app's chart and list. A check for an unrelated
    // app can update the menu without sorting the same thousands of versions.
    private struct AppPattern {
        let timeline: AppReleaseTimeline
        let calendar: Calendar
        let stats: ReleaseStats
        let entries: [Entry]

        init(_ timeline: AppReleaseTimeline, calendar: Calendar) {
            self.timeline = timeline
            self.calendar = calendar
            stats = ReleaseStats(events: timeline.events, calendar: calendar)
            let rows = timeline.events.sorted { $0.timestamp > $1.timestamp }
            var entries: [Entry] = [.summary]
            entries.reserveCapacity(rows.count + 1)
            for (index, event) in rows.enumerated() {
                let row = ReleaseLogSnapshot.Row(appID: timeline.appID, appName: timeline.appName, event: event)
                entries.append(.version(row, last: index + 1 == rows.count))
            }
            self.entries = entries
        }
    }

    private var selectedAppID: Binding<String?> {
        Binding(get: { selection?.timeline.id }, set: select)
    }

    private func select(_ id: String?) {
        guard let id, let app = snapshot.apps.first(where: { $0.id == id }) else {
            selection = nil
            return
        }
        if selection?.timeline != app || selection?.calendar != snapshot.calendar {
            selection = AppPattern(app, calendar: snapshot.calendar)
        }
    }

    var body: some View {
        HistoryTable(entries: selection?.entries ?? [.summary], estimatedHeight: 26) { entry in
            switch entry {
            case .summary:
                VStack(alignment: .leading, spacing: 16) {
                    appPicker
                    ReleasePatternDetails(stats: selection?.stats ?? snapshot.stats,
                                          isSingleApp: selection != nil).equatable()
                    if selection != nil {
                        Text("Versions")
                            .font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, selection == nil ? 16 : 6)
            case .version(let row, let last):
                versionRow(row, last: last)
            }
        }
        .onChange(of: ObjectIdentifier(snapshot)) {
            if let selection { select(selection.timeline.id) }
        }
    }

    // MARK: App picker

    private var appPicker: some View {
        HStack {
            Text("App")
            ReleaseAppPicker(snapshot: snapshot, selection: selectedAppID)
                .fixedSize()
        }
    }

    private func versionRow(_ row: ReleaseLogSnapshot.Row, last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(row.event.version)
                    .font(.callout).monospacedDigit()
                Spacer()
                if let published = row.event.trustedPublishedAt {
                    Text(published.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                } else if row.event.publishedAfterDetection {
                    Text(row.event.detectedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .help(ReleaseTiming.futureDatedHelp(row.event))
                } else if let day = row.event.vendorDay {
                    Text(day.formatted(ReleaseTiming.vendorDayStyle))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .help(ReleaseTiming.vendorDayHelp(day))
                } else if let range = row.event.estimatedRange {
                    Text(range.end.formatted(date: .abbreviated, time: .omitted) + " " + ReleaseTiming.approxLabel(range))
                        .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                        .help(ReleaseTiming.approxHelp(range))
                }
            }
            .padding(.vertical, 5)
            if !last { Divider() }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, last ? 16 : 0)
    }
}

private struct ReleasePatternDetails: View, Equatable {
    let stats: ReleaseStats
    let isSingleApp: Bool

    /// Weekday indices (0 = Sunday) in the user's preferred display order, so a
    /// Monday-first locale reads Mon→Sun.
    private var weekdayOrder: [Int] {
        let first = Calendar.current.firstWeekday - 1   // 0-based
        return (0..<7).map { (first + $0) % 7 }
    }

    private let hours = Array(0..<24)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            chart(stats)
        }
    }

    @ViewBuilder
    private func chart(_ stats: ReleaseStats) -> some View {
        if stats.total > 0 {
            insight(stats)
            heatmap(stats)
            legend
        } else {
            noExactDatesNote
        }
    }

    /// Shown when the current scope has no exact-dated releases to plot — e.g. a
    /// detection-only app selected. The version list (estimated windows) still
    /// renders below, so the view isn't empty; it just can't draw a habit heatmap.
    private var noExactDatesNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.badge.questionmark").foregroundStyle(.secondary)
            Text(!isSingleApp
                 ? String(localized: "No exact release times recorded yet — the heatmap fills in as Sparkle/GitHub apps ship.")
                 : String(localized: "This app reports versions but no exact release time, so there's no habit heatmap — only the estimated windows below."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Insight headline

    @ViewBuilder
    private func insight(_ stats: ReleaseStats) -> some View {
        if let peak = stats.peakCell {
            VStack(alignment: .leading, spacing: 3) {
                Text(peakSentence(peak)).font(.title3).fontWeight(.medium)
                Text(subtitle(stats)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func subtitle(_ stats: ReleaseStats) -> String {
        // A single-app pattern only means something with a handful of releases; say
        // so plainly rather than over-reading one or two points. Each branch is a
        // full sentence (rather than a concatenation) so it translates cleanly.
        if isSingleApp && stats.total < 5 {
            return String(localized: "Across \(stats.total) recorded releases. Times in your local zone. The pattern sharpens as this app ships more.")
        }
        return String(localized: "Across \(stats.total) recorded releases. Times in your local zone.")
    }

    /// "Peak: Friday, around 6 PM".
    ///
    /// A label rather than a sentence, and that is the fix rather than the style.
    /// The day comes from `standaloneWeekdaySymbols`, which is nominative by
    /// definition — that is what "standalone" means — and the catalog only ever
    /// sees `%@`. So no translation of "Most often ships %@, around %@." could
    /// inflect it: Russian needs `по пятницам` or `в пятницу` where it was getting
    /// `пятница`, and every other case-marking language had the same problem.
    /// After a colon the nominative is the right form in all of them.
    ///
    /// It also folds the all-apps and single-app variants into one string. The
    /// distinction they drew ("most often" vs "usually") is already carried, more
    /// honestly, by the subtitle underneath, which names how many releases the
    /// pattern is drawn from.
    private func peakSentence(_ peak: (weekday: Int, hour: Int, count: Int)) -> String {
        let day = Calendar.current.standaloneWeekdaySymbols[peak.weekday]
        let time = hourLabel(peak.hour, long: true)
        return String(localized: "Peak: \(day), around \(time)")
    }

    // MARK: Heatmap grid

    private func heatmap(_ stats: ReleaseStats) -> some View {
        let maxCount = max(stats.maxCellCount, 1)
        return VStack(alignment: .leading, spacing: 3) {
            // Hour axis labels (sparse: every 6 hours) aligned over the columns.
            HStack(spacing: cellSpacing) {
                Color.clear.frame(width: labelWidth)
                ForEach(hours, id: \.self) { h in
                    Text(h % 6 == 0 ? hourLabel(h, long: false) : "")
                        .font(.system(size: 8)).foregroundStyle(.secondary)
                        .fixedSize()
                        .frame(minWidth: 0, maxWidth: cellSize)
                }
            }
            ForEach(weekdayOrder, id: \.self) { wd in
                HStack(spacing: cellSpacing) {
                    Text(Calendar.current.shortWeekdaySymbols[wd])
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .trailing)
                    ForEach(hours, id: \.self) { h in
                        cell(count: stats.grid[wd][h], maxCount: maxCount)
                    }
                }
            }
        }
    }

    private func cell(count: Int, maxCount: Int) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(cellColor(count: count, maxCount: maxCount))
            .frame(minWidth: 0, maxWidth: cellSize)
            .frame(height: cellSize)
            .help(count > 0 ? String(localized: "\(count) releases") : "")
    }

    private func cellColor(count: Int, maxCount: Int) -> Color {
        guard count > 0 else { return Color.secondary.opacity(0.10) }
        // Scale opacity by intensity, with a visible floor so a single release
        // still reads clearly against the empty cells.
        let intensity = Double(count) / Double(maxCount)
        return Color.accentColor.opacity(0.28 + 0.62 * intensity)
    }

    // MARK: Legend

    private var legend: some View {
        HStack(spacing: 6) {
            Text("Fewer").font(.caption2).foregroundStyle(.secondary)
            ForEach([0.10, 0.34, 0.58, 0.82, 0.90], id: \.self) { op in
                RoundedRectangle(cornerRadius: 2)
                    .fill(op <= 0.10 ? Color.secondary.opacity(0.10) : Color.accentColor.opacity(op))
                    .frame(width: 12, height: 12)
            }
            Text("More").font(.caption2).foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: Metrics

    private let cellSize: CGFloat = 15
    private let cellSpacing: CGFloat = 3
    private let labelWidth: CGFloat = 30

    /// "3 PM" / "3p" where the locale writes clock times that way, "15:00" / "15"
    /// where it doesn't.
    ///
    /// Asked of the locale rather than hard-coded: this used to render 12-hour
    /// everywhere for compactness, which put "около 6 PM" in front of a Russian
    /// reader who writes 18:00 — a foreign notation, not a shorter one. The
    /// 24-hour forms are no wider than the ones they replace ("18" against "6p"),
    /// so the axis keeps its `labelWidth`.
    private func hourLabel(_ hour: Int, long: Bool) -> String {
        if uses24HourClock {
            return long ? String(format: "%02d:00", hour) : "\(hour)"
        }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        if long {
            let meridiem = hour < 12 ? String(localized: "AM") : String(localized: "PM")
            return "\(h12) \(meridiem)"
        }
        let ampm = hour < 12 ? String(localized: "a") : String(localized: "p")
        return "\(h12)\(ampm)"
    }

    /// Whether this locale writes clock times on a 24-hour dial. The "j" template
    /// is the documented way to ask: it resolves to the locale's own hour field,
    /// and only the 12-hour ones carry a day-period ("a") beside it.
    ///
    /// Asked on every call rather than cached in a `static let`. macOS's 24-Hour
    /// Time is a switch a user flips, and a value read once per process would
    /// leave the chart on the old dial until the app was relaunched. A view render
    /// asks for it five times (four axis ticks and the headline).
    private var uses24HourClock: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h"
        return !format.contains("a")
    }
}
