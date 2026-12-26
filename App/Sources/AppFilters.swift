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
        guard !appFilters.isEmpty else { return rows }
        let groups = AppFacet.groups.map { appFilters.intersection($0) }
        return rows.filter { row in
            (groups[0].isEmpty || groups[0].contains(.status(filterStatus(row)))) &&
            (groups[1].isEmpty || groups[1].contains(.source(sourceGroup(for: row)))) &&
            (groups[2].isEmpty || groups[2].contains(.runtime(row.app.runtime)))
        }
    }
}

struct AppFilterButton: View {
    let model: AppListModel
    let candidates: [UpdateResult]
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: model.appFilters.isEmpty
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(model.appFilters.isEmpty ? Color.secondary : Color.accentColor)
                .frame(width: 24, height: 24)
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
    let model: AppListModel
    let candidates: [UpdateResult]
    @Environment(\.dismiss) private var dismiss

    // Keep choices that were present when the popover opened, even if a
    // refresh removes their last candidate while the user is selecting.
    @State private var retainedChoices: Set<AppFacet> = []

    // Count each choice with only the other groups applied.
    private var counts: [AppFacet: Int] {
        let groups = AppFacet.groups.map { model.appFilters.intersection($0) }
        var counts: [AppFacet: Int] = [:]
        for row in candidates {
            let values: [AppFacet] = [.status(model.filterStatus(row)), .source(model.sourceGroup(for: row)), .runtime(row.app.runtime)]
            let misses = values.indices.filter { !groups[$0].isEmpty && !groups[$0].contains(values[$0]) }
            for i in values.indices {
                counts[values[i], default: 0] += misses.isEmpty || misses == [i] ? 1 : 0
            }
        }
        return counts
    }

    var body: some View {
        let counts = counts
        let available = Set(counts.keys).union(model.appFilters)
        let titles = [String(localized: "Status"), String(localized: "Update Source"), String(localized: "App type")]
        let groups = AppFacet.groups.map { group in
            group.filter { item in
                if case .status = item { return true }
                return available.contains(item) || retainedChoices.contains(item)
            }
        }
        let rows = groups.reduce(0) { $0 + ($1.count + 1) / 2 }
        let matched = model.matchingApps(candidates).count
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(groups.indices, id: \.self) { i in
                        if i > 0 { Divider() }
                        section(title: titles[i], items: groups[i], counts: counts)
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
                Button("Clear") { model.appFilters.removeAll() }
                    .buttonStyle(.plain)
                    .disabled(model.appFilters.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 12)).monospacedDigit()
            .padding(.horizontal, 12).frame(height: 40)
            .background(Color.primary.opacity(0.025))
        }
        .frame(width: 380)
        .onChange(of: available, initial: true) { _, choices in
            retainedChoices.formUnion(choices)
        }
    }

    private func section(title: String, items: [AppFacet], counts: [AppFacet: Int]) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).fontWeight(.semibold).foregroundStyle(.secondary)
                Spacer()
                if !model.appFilters.isDisjoint(with: items) {
                    Button("Reset") { model.appFilters.subtract(items) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHint(Text(title))
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 5).frame(height: 18)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible())], spacing: 3) {
                ForEach(items, id: \.self) { item in
                    AppFilterChoice(item: item, count: counts[item, default: 0], maximum: candidates.count, model: model)
                }
            }
        }
    }
}

private struct AppFilterChoice: View {
    let item: AppFacet
    let count: Int
    let maximum: Int
    let model: AppListModel
    @State private var hovering = false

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
        default: model.appFilters.contains(item) ? .accentColor : .secondary
        }
    }

    var body: some View {
        let selected = model.appFilters.contains(item)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button {
            if model.appFilters.contains(item) { model.appFilters.remove(item) }
            else { model.appFilters.insert(item) }
        } label: {
            HStack(spacing: 6) {
                Group {
                    if case .runtime(let runtime?) = item {
                        RuntimeTag(runtime: runtime, interactive: false)
                    } else {
                        Image(systemName: symbol).foregroundStyle(tint)
                    }
                }
                .frame(width: 14).accessibilityHidden(true)
                Text(item.title)
                    .lineLimit(1).minimumScaleFactor(0.9)
                // Reserve the widest count before fitting a long localized title.
                ZStack(alignment: .leading) {
                    Text(maximum.formatted()).hidden()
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
        .help(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AppFilterStrip: View {
    let model: AppListModel
    let candidates: [UpdateResult]
    var offerShortcut = true

    var body: some View {
        let selected = AppFacet.groups.flatMap { $0 }.filter(model.appFilters.contains)
        let failures = offerShortcut && !model.isRefreshing && selected.isEmpty ? candidates.filter { if case .error = $0.status { true } else { false } }.count : 0
        HStack(spacing: 5) {
            if failures > 0 {
                Button { model.appFilters.insert(.status(.failed)) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("Check failed")
                        Text(failures.formatted())
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .foregroundStyle(.orange).background(.orange.opacity(0.12), in: Capsule())
                }
                Spacer()
            } else if !selected.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(selected, id: \.self) { item in
                            Button { model.appFilters.remove(item) } label: {
                                HStack(spacing: 4) {
                                    Text(item.title)
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                                }
                                .padding(.horizontal, 8).frame(height: 22)
                                .foregroundStyle(.white).background(Color.accentColor, in: Capsule())
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                Button("Clear") { model.appFilters.removeAll() }.foregroundStyle(Color.accentColor)
            } else {
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain).font(.caption).frame(height: 22)
        .padding(.horizontal, 12).padding(.bottom, 6)
    }
}
