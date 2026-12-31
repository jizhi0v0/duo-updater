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
        prefs.showAppFilters && prefs.appGrouping == .source && SearchMatch.trimmed(appSearchText).isEmpty && interruptedStandIns.isEmpty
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

    // Finish each menu click, including its resize, before notifying other
    // windows. All actions still work from the current shared selection.
    fileprivate func selectFilters(_ filters: Set<AppFacet>, in menu: MenuBarWindowHeight.Anchor?) {
        menu?.fitSelection(filters)
        appFilters = filters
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

    @Environment(\.appFilterMenu) private var menu

    var body: some View { content(menu?.selection ?? model.appFilters) }
}

/// Keep the four layouts for toggling two choices. When the user moves
/// through more combinations, update one live viewport for cache misses.
/// Only selections are replayed. Every page resolves its own current rows.
struct AppFilterResults<Content: View>: View {
    let filters: Set<AppFacet>
    /// The active filter's ordered matches. An unfiltered list owns its own
    /// ordering and scroll position, including during refreshes.
    let order: [String]?
    let presented: Bool
    @ViewBuilder let content: (Set<AppFacet>, Bool) -> Content

    private struct Page: Identifiable {
        let filters: Set<AppFacet>
        // Zero is the shared viewport. A nil ID remembers a recent query
        // whose viewport has already been reused by a different query.
        let id: Int?
    }

    private struct Selection: Equatable {
        let filters: Set<AppFacet>
        let order: [String]?
    }

    @State private var recent: [Page] = []
    @State private var lastOrder: [String]?
    @State private var scrolled = false

    private var nextPages: [Page] {
        if let active = recent.first {
            if active.filters == filters && (!scrolled || lastOrder == order) {
                return presented ? recent : [active]
            }
            // Zero-count choices can change the selection without changing
            // a single row. Update the query in place, even on a cache hit.
            if !scrolled, let order, order == lastOrder {
                let page = Page(filters: filters, id: active.id)
                return presented ? [page] + recent.dropFirst().filter { $0.filters != filters } : [page]
            }
        }

        // A lazy stack that has moved can leave a shorter list unrealized
        // even after scrolling back to the top. Discard that layout first.
        let capacity = 4
        let available = recent.dropFirst(scrolled ? 1 : 0)
        let hit = available.first { $0.filters == filters }
        let retain = !presented || scrolled || recent.count < capacity || hit != nil
        let nextID = (recent.compactMap(\.id).max() ?? 0) + 1
        let page = Page(filters: filters, id: hit?.id ?? (retain ? nextID : 0))
        guard presented else { return [page] }
        // Switching back to a saved page leaves the shared viewport intact.
        // Only a new miss takes it over.
        let previous = available.filter { $0.filters != filters }.prefix(capacity - 1)
        return [page] + previous.map { $0.id == page.id ? Page(filters: $0.filters, id: nil) : $0 }
    }

    var body: some View {
        let history = nextPages
        let pages = history.filter { $0.id != nil }
        ZStack(alignment: .topLeading) {
            ForEach(pages) { page in
                let shown = page.filters == filters
                content(page.filters, shown)
                    .onScrollGeometryChange(for: Bool.self) {
                        $0.contentOffset.y + $0.contentInsets.top > 0.5
                    } action: { _, moved in
                        if moved && shown { scrolled = true }
                    }
                    // Scroll views still expose child buttons to accessibility
                    // clients when only their container is hidden.
                    .accessibilityElement(children: shown ? .contain : .ignore)
                    .keptLayer(isShown: shown)
                    // Only the current results size the menu, even during a click.
                    .frame(height: shown ? nil : 0, alignment: .top)
            }
        }
        .onChange(of: Selection(filters: filters, order: order), initial: true) {
            recent = history
            lastOrder = order
            scrolled = false
        }
        .onChange(of: presented) { recent = history }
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
        .onDisappear { presented = false }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            AppFilterOptions(model: model, candidates: candidates)
        }
    }
}

// Keep links and icons in the underlying menu from bleeding through nested popovers.
struct MenuPopoverBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .opacity(reduceTransparency || contrast == .increased ? 1 : 0.72)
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
    private func totals(for selected: Set<AppFacet>) -> (counts: [AppFacet: Int], matched: Int) {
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
        let selected = menu?.pickerSelection ?? model.appFilters
        let (counts, matched) = totals(for: selected)
        let available = choicesAtOpen ?? Set(counts.keys).union(selected)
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
                        section(title: titles[i], items: groups[i], counts: counts, maximum: maximum, selected: selected)
                    }
                }
                .padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Three 18pt headers, two separators, section gaps and outer insets.
            .frame(height: min(440, 122 + CGFloat(rows) * 29))
            Divider()
            HStack(spacing: 10) {
                if matched == candidates.count && selected.isEmpty {
                    Text("\(matched) apps")
                } else {
                    Text("\(matched) of \(candidates.count) apps")
                }
                Spacer(minLength: 4)
                Button("Clear") {
                    model.selectFilters([], in: menu)
                }
                .buttonStyle(.plain)
                .disabled(selected.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 12)).monospacedDigit()
            .padding(.horizontal, 12).frame(height: 40)
            .background(Color.primary.opacity(0.025))
        }
        .frame(width: Self.width)
        .background(MenuPopoverBackground())
        .onAppear {
            choicesAtOpen = available
            model.openAppFilterPickers.insert(pickerID)
        }
        .onDisappear {
            choicesAtOpen = nil
            model.openAppFilterPickers.remove(pickerID)
        }
    }

    private func section(title: String, items: [AppFacet], counts: [AppFacet: Int],
                         maximum: String, selected: Set<AppFacet>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).fontWeight(.semibold).foregroundStyle(.secondary)
                Spacer()
                if !selected.isDisjoint(with: items) {
                    Button("Reset") {
                        model.selectFilters(model.appFilters.subtracting(items), in: menu)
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

struct AppFilterIcon: View {
    let item: AppFacet
    let selected: Bool

    private static let toolbox = NSWorkspace.shared
        .urlForApplication(withBundleIdentifier: "com.jetbrains.toolbox")
        .map { AppIconCache.icon(for: $0.path) }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).foregroundStyle(tint)
    }

    private func logo(_ image: Image) -> some View {
        image.resizable().scaledToFit().frame(width: 14, height: 14)
    }

    @ViewBuilder private func appIcon(_ icon: NSImage?, fallback: String) -> some View {
        if let icon {
            logo(Image(nsImage: icon).renderingMode(.original))
        } else {
            symbol(fallback)
        }
    }

    @ViewBuilder private func sourceIcon(_ source: UpdateSourceGroup) -> some View {
        switch source {
        case .sparkle:
            // https://sparkle-project.org/icon-40x40@2x.png
            logo(Image("source-sparkle"))
        case .gitHub: logo(Image("brew-github")).foregroundStyle(.primary)
        case .appFeed: symbol("dot.radiowaves.up.forward")
        case .vendor: symbol("globe")
        case .homebrew:
            logo(Image(FormulaLogo.homebrew.asset)).foregroundStyle(FormulaLogo.homebrew.tint)
        case .appStore: logo(Image(nsImage: AppIconCache.appStore).renderingMode(.original))
        case .setapp:
            // https://setapp.com/favicon-96x96.png
            logo(Image("source-setapp"))
        case .testFlight: appIcon(AppIconCache.testFlight, fallback: "paperplane")
        case .toolbox: appIcon(Self.toolbox, fallback: "shippingbox")
        case .xcodeReleases:
            // Light and dark application icons from https://developer.apple.com/xcode/
            logo(Image("source-xcodereleases"))
        case .other: symbol("square.stack")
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
            switch item {
            case .status(.failed): symbol("exclamationmark.triangle")
            case .status(.available): symbol("arrow.down.circle")
            case .status(.current): symbol("checkmark.circle")
            case .status(.skipped): symbol("nosign")
            case .status(.managed): symbol("arrow.up.right.square")
            case .status(.unknown): symbol("ellipsis.circle")
            case .source(let source): sourceIcon(source)
            case .runtime(let runtime?): RuntimeTag(runtime: runtime, interactive: false)
            case .runtime(nil): symbol("questionmark.square")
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
            guard model.prefs.showAppFilters else { return }
            model.selectFilters(model.appFilters.symmetricDifference([item]), in: menu)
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
        if model.prefs.showAppFilters && !model.isRefreshing && model.appFilters.isEmpty {
            let count = candidates.count { if case .error = $0.status { true } else { false } }
            if count > 0 {
                Button {
                    model.selectFilters(model.appFilters.union([.status(.failed)]), in: menu)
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
        let filters = menu?.selection ?? model.appFilters
        let selected = AppFacet.groups.flatMap { $0 }.filter(filters.contains)
        // The picker is centered on the trailing filter button. Reserve its
        // near half for both layouts so even the last icon can scroll into view.
        let covered = (AppFilterOptions.width + AppFilterButton.size) / 2
        HStack(spacing: 0) {
            if !selected.isEmpty {
                AppFilterTags(items: selected, remove: remove)
                    .frame(minWidth: 0, maxWidth: .infinity)
                Button("Clear") {
                    model.selectFilters([], in: menu)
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
        model.selectFilters(model.appFilters.subtracting([item]), in: menu)
    }
}
