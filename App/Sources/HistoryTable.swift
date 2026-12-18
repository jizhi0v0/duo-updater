import SwiftUI

/// One scroll view for a long history, including its variable-height controls.
/// Lazy stacks may retain hundreds of previously visited rows after large
/// jumps. AppKit recycles the visible rows, including during thumb drags.
struct HistoryTable<Entry: Identifiable, Content: View>: NSViewRepresentable where Entry.ID: Sendable {
    let entries: [Entry]
    let estimatedHeight: CGFloat
    @ViewBuilder let content: (Entry) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(content: content) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let table = NSTableView()
        table.configureHistory(in: scroll, estimate: estimatedHeight)
        context.coordinator.connect(table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let table = scroll.documentView as? NSTableView {
            context.coordinator.update(table, with: entries, estimate: estimatedHeight, content: content)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate {
        private struct Key: Hashable, Sendable {
            let id: Entry.ID
            let occurrence: Int
        }

        private var source: NSTableViewDiffableDataSource<Int, Key>?
        private var entries: [Entry] = []
        private var content: (Entry) -> Content

        init(content: @escaping (Entry) -> Content) { self.content = content }

        func connect(_ table: NSTableView) {
            table.delegate = self
            source = NSTableViewDiffableDataSource(tableView: table) { [weak self] table, _, row, _ in
                guard let self else { return NSView() }
                return table.historyView("history", content: self.cell(at: row))
            }
        }

        func update(_ table: NSTableView, with next: [Entry], estimate: CGFloat, content: @escaping (Entry) -> Content) {
            self.content = content
            let changed = !entries.elementsEqual(next, by: { $0.id == $1.id })
            // Anchor to a row instead of a fraction of the estimated height.
            let y = table.visibleRect.minY
            let first = table.rows(in: table.visibleRect).location
            let anchor = changed && y > 0 && entries.indices.contains(first)
                ? source?.itemIdentifier(forRow: first).map { ($0, table.rect(ofRow: first).minY - y) }
                : nil
            entries = next
            if changed, let source {
                var snapshot = NSDiffableDataSourceSnapshot<Int, Key>()
                snapshot.appendSections([0])
                // A diffable source requires unique identifiers even if a
                // legacy file contains two identical release records.
                var occurrences: [Entry.ID: Int] = [:]
                snapshot.appendItems(entries.map { entry in
                    let id = entry.id
                    occurrences[id, default: 0] += 1
                    return Key(id: id, occurrence: occurrences[id, default: 0])
                })
                // A full reload removes the focused picker and closes menus.
                // Ask for incremental changes with zero transition time.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    if table.rowHeight != estimate { table.rowHeight = estimate }
                    source.apply(snapshot, animatingDifferences: true)
                }
                if let (key, offset) = anchor, let row = source.row(forItemIdentifier: key) {
                    table.scrollRowToVisible(row)
                    table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY - offset))
                }
            }
            // Selection, totals and other presentation can change without
            // inserting a row. Update the visible cells in place.
            table.enumerateAvailableRowViews { row, index in
                if self.entries.indices.contains(index),
                   let view = row.view(atColumn: 0) as? NSHostingView<Cell> {
                    view.rootView = self.cell(at: index)
                }
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        private func cell(at row: Int) -> Cell {
            let entry = entries[row]
            return Cell(id: entry.id, content: content(entry))
        }
    }
    private struct Cell: View {
        let id: Entry.ID
        let content: Content

        // Never carry a previous item's hover, menu or button state across reuse.
        var body: some View { content.id(id) }
    }
}

extension NSTableView {
    func configureHistory(in scroll: NSScrollView, estimate: CGFloat) {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        style = .plain
        headerView = nil
        backgroundColor = .clear
        selectionHighlightStyle = .none
        intercellSpacing = .zero
        rowHeight = estimate
        usesAutomaticRowHeights = true
        columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("history"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        scroll.documentView = self
    }

    func historyView<Content: View>(_ name: String, content: Content) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier(name)
        if let view = makeView(withIdentifier: identifier, owner: nil) as? NSHostingView<Content> {
            view.rootView = content
            return view
        }
        let view = NSHostingView(rootView: content)
        view.identifier = identifier
        view.sizingOptions = [.intrinsicContentSize]
        return view
    }
}
