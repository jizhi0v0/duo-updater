import SwiftUI
import DuoUpdaterCore

enum AppFacet: Hashable {
    enum Status: Hashable, CaseIterable {
        case failed, available, current, skipped, managed, unknown

        var title: String {
            switch self {
            case .failed: String(localized: "Check failed")
            case .available: String(localized: "Update available")
            case .current: String(localized: "Up to date")
            case .skipped: String(localized: "Skipped")
            case .managed: String(localized: "Managed externally")
            case .unknown: String(localized: "Other status")
            }
        }
    }

    case status(Status)
    case source(UpdateSourceGroup)
    case runtime(AppRuntime?)

    @MainActor var title: String {
        switch self {
        case .status(let s): s.title
        case .source(let s): s.title
        case .runtime(let r): r.map(RuntimeTag.displayName) ?? String(localized: "Unknown")
        }
    }

    static let groups: [[AppFacet]] = [
        Status.allCases.map(AppFacet.status),
        UpdateSourceGroup.allCases.map(AppFacet.source),
        AppRuntime.allCases.map { .runtime($0) } + [.runtime(nil)]
    ]
}

extension AppListModel {
    // Searching by text already hides the titles. Interrupted installs
    // precede the first group without a title of their own.
    var filtersReplaceSourceHeader: Bool {
        prefs.appGrouping == .source && SearchMatch.trimmed(appSearchText).isEmpty && interruptedStandIns.isEmpty
    }

    func filterStatus(_ row: UpdateResult) -> AppFacet.Status {
        switch row.status {
        case .error: .failed
        case .updateAvailable:
            prefs.isVersionSkipped(row.app, version: row.remote?.versionSide) ? .skipped : .available
        case .upToDate: .current
        case .appStoreManaged, .homebrewSuiteManaged, .toolboxManaged, .testFlightManaged: .managed
        default: .unknown
        }
    }

    func matchingApps(_ rows: [UpdateResult]) -> [UpdateResult] {
        return matchingApps(rows, using: appFilters)
    }

    func matchingApps(_ rows: [UpdateResult], using filters: Set<AppFacet>) -> [UpdateResult] {
        guard !filters.isEmpty else { return rows }
        let groups = AppFacet.groups.map { filters.intersection($0) }
        return rows.filter { row in
            (groups[0].isEmpty || groups[0].contains(.status(filterStatus(row)))) &&
            (groups[1].isEmpty || groups[1].contains(.source(sourceGroup(for: row)))) &&
            (groups[2].isEmpty || groups[2].contains(.runtime(row.app.runtime)))
        }
    }
}

/// Read the selection in the parts that change on a click. In particular,
/// keep the menu's header, tools page and popover anchor out of that update.
struct AppFilterSelection<Content: View>: View {
    let model: AppListModel
    @ViewBuilder let content: (Set<AppFacet>) -> Content

    var body: some View { content(model.appFilters) }
}

/// Keep the layouts for toggling two choices (neither, either, both) for
/// this presentation only. Retain the selections, never snapshots of apps:
/// an offscreen row can still resolve an update action when a refresh ends.
struct AppFilterResults<Content: View>: View {
    let filters: Set<AppFacet>
    let presented: Bool
    @ViewBuilder let content: (Set<AppFacet>, Bool) -> Content

    @State private var recent: [Set<AppFacet>] = []
    @State private var scrolled: Set<AppFacet>?

    var body: some View {
        // A changed search must still start at the top. A scrolled lazy
        // stack needs a fresh layout even if it has since scrolled back.
        let previous = recent.filter { $0 != filters && $0 != scrolled }
        let pages = presented ? [filters] + previous.prefix(3) : [filters]
        ZStack(alignment: .topLeading) {
            ForEach(pages, id: \.self) { page in
                let shown = page == filters
                content(page, shown)
                    .onScrollGeometryChange(for: Bool.self) {
                        $0.contentOffset.y + $0.contentInsets.top > 0.5
                    } action: { _, moved in
                        if moved && shown { scrolled = page }
                    }
                    // Scroll views still expose child buttons to accessibility
                    // clients when only their container is hidden.
                    .accessibilityElement(children: shown ? .contain : .ignore)
                    .keptLayer(isShown: shown)
                    // Only the current results size the menu, even during a click.
                    .frame(height: shown ? nil : 0, alignment: .top)
            }
        }
        .onChange(of: presented ? filters : nil, initial: true) {
            recent = presented ? pages : []
            if scrolled != filters { scrolled = nil }
        }
    }
}

/// Selection is shared, but a picker covers only its own window's tags.
struct AppFilterControls<Content: View>: View {
    @State private var presented = false
    @ViewBuilder let content: (Binding<Bool>) -> Content

    var body: some View { content($presented) }
}

struct AppFilterButton: View {
    static let size: CGFloat = 24

    let model: AppListModel
    let candidates: [UpdateResult]
    @Binding var presented: Bool

    var body: some View {
        Button { presented.toggle() } label: {
            AppFilterSelection(model: model) { filters in
                Image(systemName: filters.isEmpty
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(filters.isEmpty ? Color.secondary : Color.accentColor)
                    .frame(width: Self.size, height: Self.size)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter apps")
        .help("Filter apps")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            AppFilterOptions(model: model, candidates: candidates)
        }
    }
}

private struct AppFilterOptions: View {
    static let width: CGFloat = 380

    let model: AppListModel
    let candidates: [UpdateResult]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFilterMenu) private var menu

    // Counts stay live, but a refresh must not insert a new choice under
    // the pointer or move the remaining buttons during this presentation.
    @State private var choicesAtOpen: Set<AppFacet>?
    @State private var pickerID = UUID()

    // Each choice counts matches in the other two groups. Keep zero-count
    // keys too, since they define which choices are present on opening.
    private var totals: (counts: [AppFacet: Int], matched: Int) {
        let selected = model.appFilters
        let groups = AppFacet.groups.map { selected.intersection($0) }
        var counts: [AppFacet: Int] = [:]
        var matched = 0
        for row in candidates {
            let status = AppFacet.status(model.filterStatus(row))
            let source = AppFacet.source(model.sourceGroup(for: row))
            let runtime = AppFacet.runtime(row.app.runtime)
            let statusOK = groups[0].isEmpty || groups[0].contains(status)
            let sourceOK = groups[1].isEmpty || groups[1].contains(source)
            let runtimeOK = groups[2].isEmpty || groups[2].contains(runtime)
            counts[status, default: 0] += sourceOK && runtimeOK ? 1 : 0
            counts[source, default: 0] += statusOK && runtimeOK ? 1 : 0
            counts[runtime, default: 0] += statusOK && sourceOK ? 1 : 0
            if statusOK && sourceOK && runtimeOK { matched += 1 }
        }
        return (counts, matched)
    }

    var body: some View {
        let (counts, matched) = totals
        let available = choicesAtOpen ?? Set(counts.keys).union(model.appFilters)
        let titles = [String(localized: "Status"), String(localized: "Update Source"), String(localized: "App type")]
        let groups = AppFacet.groups.map { group in
            group.filter { item in
                if case .status = item { return true }
                return available.contains(item)
            }
        }
        let rows = groups.reduce(0) { $0 + ($1.count + 1) / 2 }
        let maximum = candidates.count.formatted()
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(groups.indices, id: \.self) { i in
                        if i > 0 { Divider() }
                        section(title: titles[i], items: groups[i], counts: counts, maximum: maximum)
                    }
                }
                .padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Three 18pt headers, two separators, section gaps and outer insets.
            .frame(height: min(440, 122 + CGFloat(rows) * 29))
            Divider()
            HStack(spacing: 10) {
                if matched == candidates.count && model.appFilters.isEmpty {
                    Text("\(matched) apps")
                } else {
                    Text("\(matched) of \(candidates.count) apps")
                }
                Spacer(minLength: 4)
                Button("Clear") {
                    model.appFilters.removeAll()
                    menu?.fitSelection()
                }
                .buttonStyle(.plain)
                .disabled(model.appFilters.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 12)).monospacedDigit()
            .padding(.horizontal, 12).frame(height: 40)
            .background(Color.primary.opacity(0.025))
        }
        .frame(width: Self.width)
        .onAppear {
            choicesAtOpen = available
            model.openAppFilterPickers.insert(pickerID)
        }
        .onDisappear {
            choicesAtOpen = nil
            model.openAppFilterPickers.remove(pickerID)
        }
    }

    private func section(title: String, items: [AppFacet], counts: [AppFacet: Int], maximum: String) -> some View {
        let selected = model.appFilters
        return VStack(spacing: 4) {
            HStack {
                Text(title).fontWeight(.semibold).foregroundStyle(.secondary)
                Spacer()
                if !selected.isDisjoint(with: items) {
                    Button("Reset") {
                        model.appFilters.subtract(items)
                        menu?.fitSelection()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHint(Text(title))
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 5).frame(height: 18)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible())], spacing: 3) {
                ForEach(items, id: \.self) { item in
                    AppFilterChoice(item: item, count: counts[item, default: 0], maximum: maximum,
                                    selected: selected.contains(item), model: model)
                }
            }
        }
    }
}

private struct AppFilterIcon: View {
    let item: AppFacet
    let selected: Bool

    private var symbol: String {
        switch item {
        case .status(.failed): "exclamationmark.triangle"
        case .status(.available): "arrow.down.circle"
        case .status(.current): "checkmark.circle"
        case .status(.skipped): "nosign"
        case .status(.managed): "arrow.up.right.square"
        case .status(.unknown): "ellipsis.circle"
        case .source(.sparkle): "sparkles"
        case .source(.gitHub): "point.3.connected.trianglepath.dotted"
        case .source(.appFeed): "dot.radiowaves.up.forward"
        case .source(.vendor): "globe"
        case .source(.homebrew): "mug"
        case .source(.appStore): "app.badge"
        case .source(.setapp): "square.stack.3d.up"
        case .source(.testFlight): "paperplane"
        case .source(.toolbox): "shippingbox"
        case .source(.xcodeReleases): "hammer"
        case .source(.other): "square.stack"
        case .runtime: "questionmark.square"
        }
    }

    private var tint: Color {
        switch item {
        case .status(.failed): .orange
        case .status(.available): .blue
        case .status(.current): .green
        case .status(.managed): .indigo
        default: selected ? .accentColor : .secondary
        }
    }

    var body: some View {
        Group {
            if case .runtime(let runtime?) = item {
                RuntimeTag(runtime: runtime, interactive: false)
            } else {
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
        .frame(width: 14).accessibilityHidden(true)
    }
}

private struct AppFilterChoice: View {
    let item: AppFacet
    let count: Int
    let maximum: String
    let selected: Bool
    let model: AppListModel
    @Environment(\.appFilterMenu) private var menu
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let title = item.title
        Button {
            if model.appFilters.contains(item) { model.appFilters.remove(item) }
            else { model.appFilters.insert(item) }
            menu?.fitSelection()
        } label: {
            HStack(spacing: 6) {
                AppFilterIcon(item: item, selected: selected)
                Text(title)
                    .lineLimit(1).minimumScaleFactor(0.9)
                // Reserve the widest count before fitting a long localized title.
                ZStack(alignment: .leading) {
                    Text(maximum).hidden()
                    Text(count.formatted())
                }
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .fixedSize()
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7).frame(height: 26)
            .background(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hovering ? 0.07 : 0), in: shape)
            .overlay(shape.strokeBorder(Color.accentColor.opacity(selected ? 0.42 : 0), lineWidth: 1))
            .opacity(count == 0 && !selected && !hovering ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FailedCheckShortcut: View {
    let model: AppListModel
    let candidates: [UpdateResult]
    var inline = false
    @Environment(\.appFilterMenu) private var menu

    var body: some View {
        if !model.isRefreshing && model.appFilters.isEmpty {
            let count = candidates.count { if case .error = $0.status { true } else { false } }
            if count > 0 {
                Button {
                    model.appFilters.insert(.status(.failed))
                    menu?.fitSelection()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        if !inline { Text("Check failed") }
                        Text(count.formatted())
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .foregroundStyle(.orange).background(.orange.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain).font(.caption)
                .help("Check failed")
                .accessibilityLabel("Check failed")
                .accessibilityValue(Text(count.formatted()))
                .fixedSize()
                .frame(maxWidth: inline ? nil : .infinity, alignment: .leading)
                .padding(.horizontal, inline ? 0 : 12)
                .padding(.bottom, inline ? 0 : 6)
            }
        }
    }
}

private struct AppFilterTags: View {
    let items: [AppFacet]
    let remove: (AppFacet) -> Void
    @State private var hovered: AppFacet?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false).fixedSize()
            if let first = items.first {
                // Reserve enough room for one expanded button. The scroll
                // content itself can be wider than the visible strip.
                label(first, expanded: true, uniform: true)
                    .hidden()
                    .frame(maxWidth: .infinity)
                    .overlay { scrollingRow(expand: true) }
            }
            // Beside the picker a narrow sidebar may fit only an icon.
            scrollingRow(expand: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scrollingRow(expand: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                row(compact: true, expand: expand)
            }
            .scrollIndicators(.hidden)
            .onChange(of: hovered) {
                if let hovered { proxy.scrollTo(hovered) }
            }
        }
    }

    private func row(compact: Bool, expand: Bool = true) -> some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.self) { item in
                Button { remove(item) } label: {
                    if expand {
                        label(item, expanded: !compact || hovered == item, uniform: compact)
                    } else {
                        label(item, expanded: false, uniform: false).help(item.title)
                    }
                }
                .accessibilityLabel(Text(item.title))
                .onHover { if $0 { hovered = item } }
            }
        }
        .contentShape(Rectangle())
        .onHover { if !$0 { hovered = nil } }
    }

    private func label(_ item: AppFacet, expanded: Bool, uniform: Bool) -> some View {
        HStack(spacing: 4) {
            AppFilterIcon(item: item, selected: true)
                .font(.system(size: 12))
                .allowsHitTesting(false)
            if expanded {
                ZStack {
                    // A new tag expands into the space the previous one
                    // vacates, keeping the entered icon within its button.
                    if uniform {
                        ForEach(items, id: \.self) { Text($0.title).hidden() }
                    }
                    Text(item.title)
                }
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, expanded ? 8 : 6).frame(height: 22)
        .foregroundStyle(.primary)
        .background(Color.accentColor.opacity(hovered == item ? 0.24 : 0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.42), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

struct AppFilterStrip: View {
    let model: AppListModel
    let candidates: [UpdateResult]
    var offerShortcut = true
    var headerHeight: CGFloat?
    var pickerPresented = false
    @Environment(\.appFilterMenu) private var menu

    /// The strip has a fixed height. Mount it only for actual controls,
    /// including while picking or waiting for new check results.
    var whenNeeded: some View {
        AppFilterSelection(model: model) { filters in
            if !filters.isEmpty {
                self
            } else if offerShortcut {
                FailedCheckShortcut(model: model, candidates: candidates)
            }
        }
    }

    var body: some View {
        let selected = AppFacet.groups.flatMap { $0 }.filter(model.appFilters.contains)
        // The picker is centered on the trailing filter button. Reserve its
        // near half for both layouts so even the last icon can scroll into view.
        let covered = (AppFilterOptions.width + AppFilterButton.size) / 2
        HStack(spacing: 0) {
            if !selected.isEmpty {
                AppFilterTags(items: selected, remove: remove)
                Button("Clear") {
                    model.appFilters.removeAll()
                    menu?.fitSelection()
                }
                .fixedSize().padding(.leading, 5)
                .frame(minWidth: pickerPresented ? covered : nil, alignment: .trailing)
                .foregroundStyle(Color.accentColor)
            } else {
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain).font(.caption).frame(height: 22)
        .padding(.horizontal, 12)
        .frame(height: headerHeight ?? 28, alignment: headerHeight == nil ? .top : .center)
    }

    private func remove(_ item: AppFacet) {
        model.appFilters.remove(item)
        menu?.fitSelection()
    }
}
