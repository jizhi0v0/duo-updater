import SwiftUI
import DuoUpdaterCore

/// One section of the apps list: either the pinned Starred section, the
/// remaining apps when ungrouped, one section per update source
/// (`RowOrder.Grouping.source`), or headerless rows (interrupted stand-ins or a
/// flat list with no watched split).
struct AppListSection: Equatable, Identifiable {
    enum Kind: Hashable {
        case plain
        case watched
        case other(updatesOnly: Bool)
        case source(UpdateSourceGroup)

        var scrollID: String? {
            switch self {
            case .plain: nil
            case .watched: "app-section:watched"
            case .other: "app-section:other"
            case .source(let group): "app-source:\(group.rawValue)"
            }
        }

        var id: String {
            switch self {
            case .plain: "interrupted"
            case .watched: "watched"
            case .other(let updatesOnly): updatesOnly ? "other-updates" : "other-apps"
            case .source(let group): group.rawValue
            }
        }

        var title: String {
            switch self {
            case .plain: ""
            case .watched: String(localized: "Starred")
            case .other(let updatesOnly):
                updatesOnly ? String(localized: "Other Updates") : String(localized: "Other Apps")
            case .source(let group): group.title
            }
        }

        var isWatched: Bool { self == .watched }
    }

    let kind: Kind
    let rows: [UpdateResult]
    /// Drawn open. Always true in the popover, which does not close sections.
    var expanded = true

    var id: String { kind.id }
    var updateCount: Int { rows.filter(\.hasUpdate).count }

    /// `rows` as the list draws them: interrupted stand-ins first (headerless),
    /// then any pinned watched rows, then the remaining rows either as one
    /// section or grouped by update source.
    static func sections(
        _ rows: [UpdateResult],
        standIns: Set<String>,
        watchedIDs: Set<String> = [],
        updatesOnly: Bool = false,
        grouping: RowOrder.Grouping,
        group: (UpdateResult) -> UpdateSourceGroup
    ) -> [AppListSection] {
        let interrupted = standIns.isEmpty ? [] : rows.filter { standIns.contains($0.id) }
        let rest = standIns.isEmpty ? rows : rows.filter { !standIns.contains($0.id) }

        let watched = watchedIDs.isEmpty ? [] : rest.filter { watchedIDs.contains($0.id) }
        let unwatched = watched.isEmpty ? rest : rest.filter { !watchedIDs.contains($0.id) }

        if watched.isEmpty {
            guard grouping == .source else { return [AppListSection(kind: .plain, rows: rows)] }
            let grouped = UpdateSourceGroup.sections(rest, group: group)
                .map { AppListSection(kind: .source($0.group), rows: $0.rows) }
            return interrupted.isEmpty ? grouped : [AppListSection(kind: .plain, rows: interrupted)] + grouped
        }

        var result: [AppListSection] = []
        if !interrupted.isEmpty {
            result.append(AppListSection(kind: .plain, rows: interrupted))
        }
        result.append(AppListSection(kind: .watched, rows: watched))
        if !unwatched.isEmpty {
            if grouping == .source {
                result += UpdateSourceGroup.sections(unwatched, group: group)
                    .map { AppListSection(kind: .source($0.group), rows: $0.rows) }
            } else {
                result.append(AppListSection(kind: .other(updatesOnly: updatesOnly), rows: unwatched))
            }
        }
        return result
    }
}

/// The header of a section in the workbench's apps list: open/close,
/// the section's name, how many apps and how many have an update.
struct AppSourceGroupHeader: View {
    let kind: AppListSection.Kind
    let count: Int
    let updates: Int
    let expanded: Bool
    let isFixed: Bool
    let toggle: () -> Void

    @Environment(\.sidebarScrollToHeader) private var scrollToHeader

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if isFixed, let id = kind.scrollID { scrollToHeader(id) }
                toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 10)
                    if kind.isWatched {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                    }
                    Text(verbatim: kind.title).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? String(localized: "Hide apps") : String(localized: "Show apps"))
            Spacer(minLength: 6)
            if updates > 0 {
                Text(String(localized: "\(updates) updates"))
                    .fontWeight(.regular)
                    .foregroundStyle(.tint)
                    .lineLimit(1)
            }
            Text(verbatim: "\(count)")
                .fontWeight(.regular)
                .monospacedDigit()
        }
    }
}

/// A section heading, dividing rule and count in the popover's list.
/// The stronger title and extra space above it distinguish each group.
/// Not a control: the popover's sections stay open.
struct PopoverSourceGroupHeader: View {
    let kind: AppListSection.Kind
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            if kind.isWatched {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
            Text(verbatim: kind.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Rectangle()
                .fill(.separator)
                .frame(height: 1)
            Text(verbatim: "\(count)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
