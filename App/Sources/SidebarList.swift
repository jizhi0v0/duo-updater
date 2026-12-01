import SwiftUI
import AppKit
import Carbon.HIToolbox
import Observation

struct SummaryDetail: Equatable {
    let title: String
    var path: String? = nil
    let message: String
}

/// A tips icon that anchors the supporting details beside a count or status.
struct SummaryDetailButton: View {
    enum Content {
        case message(String)
        case error(String)
        case value(String)
        case tools([SummaryDetail])
        case counts([String], explanation: String?, caveat: String?, items: [AttributedString])
    }

    let content: Content
    let symbol: String
    let accessibilityTitle: String

    @State private var showing = false
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle

    init(
        content: Content, symbol: String = "info.circle",
        accessibilityTitle: String = String(localized: "Details")
    ) {
        self.content = content
        self.symbol = symbol
        self.accessibilityTitle = accessibilityTitle
    }

    init(
        details: String, symbol: String = "info.circle",
        accessibilityTitle: String = String(localized: "Details")
    ) {
        self.init(content: .message(details), symbol: symbol, accessibilityTitle: accessibilityTitle)
    }

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: symbol)
                .fixedSize()
                .contentShape(Rectangle())
        }
            .buttonStyle(.plain)
            .help(accessibilityTitle)
            .accessibilityLabel(accessibilityTitle)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                SummaryDetailPopoverLayout {
                    ViewThatFits {
                        detailContent.fixedSize()
                        detailContent
                            .frame(width: SummaryDetailPopoverLayout.width, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        ScrollView {
                            detailContent
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, scrollerInset)
                        }
                        .frame(width: SummaryDetailPopoverLayout.width, height: SummaryDetailPopoverLayout.height)
                        .onAppear { scrollerStyle = NSScroller.preferredScrollerStyle }
                        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                            scrollerStyle = NSScroller.preferredScrollerStyle
                        }
                    }
                }
                .padding(padding)
                .foregroundStyle(Color(nsColor: .labelColor), Color(nsColor: .secondaryLabelColor))
            }
    }

    private var scrollerInset: CGFloat {
        // A legacy scroller already narrows the viewport.
        guard scrollerStyle == .overlay else { return 0 }
        return NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
    }

    private var padding: EdgeInsets {
        if case .value = content {
            return EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        }
        return EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)
    }

    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch content {
            case .message(let message):
                Text(verbatim: message).font(.callout).foregroundStyle(.primary)
            case .error(let message):
                Text(verbatim: message).font(.caption.monospaced()).foregroundStyle(.primary)
            case .value(let value):
                Text(verbatim: value).font(.callout.monospacedDigit()).foregroundStyle(.primary)
            case .tools(let entries):
                toolDetails(entries)
            case .counts(let counts, let explanation, let caveat, let items):
                countDetails(counts, explanation: explanation, caveat: caveat, items: items)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private func toolDetails(_ entries: [SummaryDetail]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(entries.indices, id: \.self) { index in
                let entry = entries[index]
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.message)
                        .font(.callout).foregroundStyle(.primary).lineSpacing(2)
                    Text(verbatim: entry.title).font(.subheadline).foregroundStyle(.secondary)
                    if let path = entry.path {
                        Text(verbatim: path).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func countDetails(
        _ counts: [String], explanation: String?, caveat: String?, items: [AttributedString]
    ) -> some View {
        let facts = ForEach(counts.indices, id: \.self) { index in
            Text(verbatim: counts[index])
        }
        return VStack(alignment: .leading, spacing: 6) {
            if let explanation {
                Text(verbatim: explanation).font(.callout).foregroundStyle(.primary).lineSpacing(2)
            }
            if let caveat {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(verbatim: caveat).font(.callout).foregroundStyle(.primary).lineSpacing(2)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { facts }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) { facts }
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(items.indices, id: \.self) { index in
                        Text(items[index])
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.primary)
            }
        }
    }
}

/// Give ViewThatFits a bounded proposal even during the popover's ideal-size pass.
private struct SummaryDetailPopoverLayout: Layout {
    static let width: CGFloat = 256
    static let height: CGFloat = 222
    private static let limit = ProposedViewSize(width: width, height: height)

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(Self.limit)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: Self.limit)
    }
}

/// The workbench's sidebar lists (Apps, CLI, Rollback): a lazily built scroll of
/// rows that draws its own selection.
///
/// **Why not `List(selection:)`.** With focus, a sidebar `List` paints its
/// selection as the solid accent fill, and nothing public changes that: a
/// `listRowBackground` is drawn under it and `tint(_:)` does not reach it (both
/// tried on the shipping window, 2026-10-10). The user found the fill too
/// saturated — and on it a tinted version line or an orange capsule could not be
/// read. This list draws one soft fill (`SidebarRowFill`) for the selected row,
/// with focus or without, and everything on it keeps its own colours.
///
/// What `List` did and this does instead:
/// - ↑/↓, Home/End and Page Up/Down move the selection among the selectable rows
///   (`order`, which leaves out headers, summary rows and closed groups) and
///   scroll it into view (`SidebarSelection`);
/// - a click selects; a button inside a row acts without selecting;
/// - the list takes the keyboard when clicked and by Tab, and draws no focus ring
///   round itself — the selection is the focus's mark, as a sidebar's is;
/// - each row is an accessibility element with its selected state, and the list
///   a labelled container.
///
/// Apps and CLI track the current group with visible row IDs and draw its
/// title in a fixed overlay.
struct SidebarList<Content: View, FocusValue: Hashable>: View {
    @Binding var selection: String?
    /// The selectable rows' ids in the order they are drawn: what the keys walk.
    let order: [String]
    /// The list's name for VoiceOver.
    let label: String
    /// Which of the window's lists holds the keyboard, and this list's value in it.
    /// One value per list rather than one flag for all: the workbench keeps a
    /// tab's list once built and only hides it, so several are alive at once.
    var focus: FocusState<FocusValue?>.Binding
    let focusValue: FocusValue
    /// The list is the one on screen. A hidden one is kept out of the key loop.
    var isShown = true
    /// Whether the list is showing search results.
    var isSearching = false
    var fixedHeaders: SidebarFixedGroupHeaders? = nil
    @ViewBuilder var content: () -> Content

    @State private var viewportHeight: CGFloat = 0
    /// Only the displayed overlay can cover rows; later natural headers cannot.
    @State private var headerHeight: CGFloat = 0
    @State private var fixedHeader = SidebarFixedHeaderState()
    @State private var keyboardScroll = SidebarKeyboardScroll()

    var body: some View {
        ScrollViewReader { proxy in
            decoratedScroll {
                ScrollView {
                    LazyVStack(
                        alignment: .leading, spacing: 0,
                        pinnedViews: fixedHeaders == nil ? [.sectionHeaders] : []
                    ) {
                        content()
                    }
                    .scrollTargetLayout(isEnabled: fixedHeaders?.targets.isEmpty == false)
                    .padding(.bottom, 10)
                }
            }
            .environment(\.sidebarSelectedRowFrame, { id, frame in
                guard keyboardScroll.target == id else { return }
                let obstruction = fixedHeaders.map { $0.targets.isEmpty ? 0 : fixedHeader.height } ?? headerHeight
                if obstruction > 0, frame.minY < obstruction - 0.5 {
                    keyboardScroll.target = nil
                    let anchor = UnitPoint(x: 0.5, y: min(1,
                        obstruction / max(1, viewportHeight - frame.height)))
                    DispatchQueue.main.async {
                        guard selection == id else { return }
                        proxy.scrollTo(id, anchor: anchor)
                    }
                } else if frame.maxY <= viewportHeight + 0.5 {
                    keyboardScroll.target = nil
                }
            })
            .environment(\.sidebarScrollToHeader, { id in
                // Align the natural header before folding its rows, in the
                // same update, so the following section never flashes through.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                transaction.scrollContentOffsetAdjustmentBehavior = .disabled
                withTransaction(transaction) { proxy.scrollTo(id, anchor: .top) }
            })
            .coordinateSpace(name: SidebarSectionMetrics.coordinateSpace)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
            .onPreferenceChange(SidebarHeaderHeightKey.self) { headerHeight = $0 }
            // `.edit`: focused by a click and by Tab, whatever the system's
            // keyboard-navigation setting — `.activate` alone would only take the
            // keyboard with that setting on, and the arrow keys would be dead.
            .focusable(isShown, interactions: .edit)
            .focused(focus, equals: focusValue)
            .focusEffectDisabled()
            .background {
                SidebarArrowKeys { move in
                    guard isShown, focus.wrappedValue == focusValue else { return false }
                    moveSelection(move, proxy: proxy)
                    return true
                }
                .accessibilityHidden(true)
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end, .pageUp, .pageDown]) { press in
                guard let move = Self.move(for: press.key) else { return .ignored }
                moveSelection(move, proxy: proxy)
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
        }
        // After a scrolled lazy list shrinks, SwiftUI can leave all matching
        // rows unrealized even at offset zero. Give each ordered result set
        // its own layout, reusing it when more typing matches the same rows.
        .id(isSearching ? order : nil)
    }

    private func moveSelection(_ move: SidebarMove, proxy: ScrollViewProxy) {
        let pageSize = SidebarSelection.pageSize(
            viewportHeight: viewportHeight, rowHeight: SidebarRowMetrics.height)
        guard let next = SidebarSelection.target(of: move, from: selection, in: order, pageSize: pageSize) else {
            return
        }
        keyboardScroll.target = next
        selection = next
        // With no anchor, the proxy scrolls just far enough to show the row.
        proxy.scrollTo(next)
    }

    @ViewBuilder
    private func decoratedScroll<Scroll: View>(@ViewBuilder _ content: () -> Scroll) -> some View {
        let scroll = content()
        if fixedHeaders?.targets.isEmpty == true {
            scroll
        } else if let fixedHeaders {
            // The observer only picks a group. The mask and sibling overlay
            // read that group without sending title measurements back to the stack.
            scroll
                .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { ids in
                    fixedHeader.visibleIDs = ids
                    fixedHeader.update(using: fixedHeaders, useInitialWhenMissing: false)
                }
                .onChange(of: fixedHeaders.targets, initial: true) {
                    fixedHeader.update(using: fixedHeaders, useInitialWhenMissing: true)
                }
                .mask { SidebarFixedHeaderMask(state: fixedHeader) }
                .overlay(alignment: .topLeading) {
                    SidebarFixedHeaderOverlay(state: fixedHeader, headers: fixedHeaders)
                }
                .environment(\.sidebarFixedHeaderState, fixedHeader)
        } else {
            // Let the sidebar show through the header without rows drawing
            // underneath its text as they scroll past.
            scroll.mask {
                Rectangle().padding(.top, headerHeight)
            }
            .overlayPreferenceValue(SidebarHeaderAnchorsKey.self, alignment: .topLeading) { headers in
                GeometryReader { geometry in
                    let current = headers.last(where: { geometry[$0.bounds].minY <= 0.5 })
                        ?? headers.first(where: { $0.isInitial && geometry[$0.bounds].minY > 0.5 })
                    if let header = current {
                        header.content
                            .id("pinned:\(header.id)")
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .transaction { $0.disablesAnimations = true }
                    }
                }
            }
        }
    }

    private static func move(for key: KeyEquivalent) -> SidebarMove? {
        switch key {
        case .upArrow: .up
        case .downArrow: .down
        case .home: .home
        case .end: .end
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        default: nil
        }
    }
}

/// Route plain arrows through AppKit so a held key uses the same handler for
/// the first press and every repeat.
private struct SidebarArrowKeys: NSViewRepresentable {
    let onMove: (SidebarMove) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onMove = onMove
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.removeMonitor()
    }

    final class MonitorView: NSView {
        var onMove: ((SidebarMove) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handles(event) == true ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handles(_ event: NSEvent) -> Bool {
            guard let window, window.isKeyWindow, event.window == nil || event.window === window,
                  !(window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else {
                return false
            }
            switch Int(event.keyCode) {
            case kVK_UpArrow: return onMove?(.up) == true
            case kVK_DownArrow: return onMove?(.down) == true
            default: return false
            }
        }
    }
}

/// The sidebar `List`'s row geometry, kept so the rows look as they did: content
/// 16 pt from the column's edge and its selection 10 pt in, the selection the
/// row's full height (measured on a `.sidebar` List, 2026-10-10).
enum SidebarRowMetrics {
    static let selectionInset: CGFloat = 10
    static let contentInset: CGFloat = 6
    static let verticalPadding: CGFloat = 4
    static let cornerRadius: CGFloat = 6
    /// A typical row's height — icon, name and caption — for the page keys' step.
    static let height: CGFloat = 42
}

enum SidebarSectionMetrics {
    static let coordinateSpace = "sidebar-scroll"
    static let verticalPadding: CGFloat = 10
    // The existing 20 pt small header control plus the two vertical insets.
    static let fixedHeaderHeight: CGFloat = 20 + 2 * verticalPadding
}

struct SidebarFixedGroupHeaders {
    static var ungrouped: Self { Self(targets: [:], initialHeaderID: nil) { _ in nil } }

    struct Target: Equatable {
        let position: Int
        let headerID: String?
    }

    let targets: [String: Target]
    let initialHeaderID: String?
    let content: @MainActor (String) -> AnyView?
}

@MainActor
@Observable
private final class SidebarFixedHeaderState {
    private(set) var headerID: String?
    @ObservationIgnored var visibleIDs: [String] = []

    var height: CGFloat {
        headerID == nil ? 0 : SidebarSectionMetrics.fixedHeaderHeight
    }

    func update(using headers: SidebarFixedGroupHeaders, useInitialWhenMissing: Bool) {
        let first = visibleIDs.lazy.compactMap { headers.targets[$0] }
            .min { $0.position < $1.position }
        let next: String?
        if let first {
            next = first.headerID
        } else if useInitialWhenMissing {
            next = headers.initialHeaderID
        } else {
            // A transient empty report can occur during scroll or overscroll.
            return
        }
        if headerID != next { headerID = next }
    }
}

private struct SidebarFixedHeaderStateKey: EnvironmentKey {
    static let defaultValue: SidebarFixedHeaderState? = nil
}

private extension EnvironmentValues {
    var sidebarFixedHeaderState: SidebarFixedHeaderState? {
        get { self[SidebarFixedHeaderStateKey.self] }
        set { self[SidebarFixedHeaderStateKey.self] = newValue }
    }
}

private struct SidebarFixedHeaderMask: View {
    let state: SidebarFixedHeaderState

    var body: some View {
        Rectangle().padding(.top, state.height)
    }
}

private struct SidebarFixedHeaderOverlay: View {
    let state: SidebarFixedHeaderState
    let headers: SidebarFixedGroupHeaders

    var body: some View {
        if let id = state.headerID, let content = headers.content(id) {
            content.transaction { $0.disablesAnimations = true }
        }
    }
}

private struct SidebarFixedHeaderVisibility: ViewModifier {
    let inlineID: String?
    @Environment(\.sidebarFixedHeaderState) private var state

    func body(content: Content) -> some View {
        let isDuplicate = inlineID != nil && inlineID == state?.headerID
        // Keep the scroll target and its size. Top-edge rubber-banding can
        // pull the inline title out from under the fixed header's mask.
        content
            .opacity(isDuplicate ? 0 : 1)
            .allowsHitTesting(!isDuplicate)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHidden(isDuplicate)
    }
}

private struct SidebarHeaderHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SidebarHeaderAnchor {
    let id: String
    let isInitial: Bool
    let bounds: Anchor<CGRect>
    let content: AnyView
}

private struct SidebarHeaderAnchorsKey: PreferenceKey {
    static var defaultValue: [SidebarHeaderAnchor] { [] }
    static func reduce(value: inout [SidebarHeaderAnchor], nextValue: () -> [SidebarHeaderAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

@MainActor
private final class SidebarKeyboardScroll {
    var target: String?
}

private struct SidebarSelectedRowFrameKey: EnvironmentKey {
    static let defaultValue: @MainActor (String, CGRect) -> Void = { _, _ in }
}

private struct SidebarScrollToHeaderKey: EnvironmentKey {
    static let defaultValue: @MainActor (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var sidebarSelectedRowFrame: @MainActor (String, CGRect) -> Void {
        get { self[SidebarSelectedRowFrameKey.self] }
        set { self[SidebarSelectedRowFrameKey.self] = newValue }
    }
    var sidebarScrollToHeader: @MainActor (String) -> Void {
        get { self[SidebarScrollToHeaderKey.self] }
        set { self[SidebarScrollToHeaderKey.self] = newValue }
    }
}

/// The selected row's fill, focused or not: the colour the user picked on the
/// shipping window — the sidebar `List`'s selection without focus, which is a
/// system fill, with the accent at 0.16 over it (2026-10-10).
///
/// Built from the same two parts rather than a fixed colour, so it follows the
/// appearance and the accent colour. `tertiarySystemFill` is the system fill
/// closest to that unfocused selection, sampled against it in the same window:
/// light 213,221,237 against 212,221,236; dark 67,79,99 against 71,83,102.
struct SidebarRowFill: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SidebarRowMetrics.cornerRadius, style: .continuous)
                .fill(Color(nsColor: .tertiarySystemFill))
            RoundedRectangle(cornerRadius: SidebarRowMetrics.cornerRadius, style: .continuous)
                .fill(Color.accentColor.opacity(0.16))
        }
    }
}

extension View {
    /// A selectable row of a `SidebarList`.
    func sidebarRow(_ id: String, selection: Binding<String?>) -> some View {
        modifier(SidebarRowModifier(id: id, selection: selection))
    }

    /// A row of a `SidebarList` that is not selectable — a group's summary — laid
    /// out like the others.
    func sidebarStaticRow() -> some View {
        padding(.horizontal, SidebarRowMetrics.contentInset)
            .padding(.vertical, SidebarRowMetrics.verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SidebarRowMetrics.selectionInset)
    }

    /// The same height for app-source and CLI group headers, including those
    /// with no trailing action. The small action button sets their minimum.
    func sidebarGroupHeaderFrame() -> some View {
        ZStack(alignment: .trailing) {
            Button(String(localized: "Upgrade All")) {}
                .controlSize(.small)
                .buttonStyle(.bordered)
                .hidden()
                .frame(width: 0)
                .accessibilityHidden(true)
            self
        }
    }

    /// A section header of a `SidebarList`, placed as the sidebar `List`'s were
    /// (measured 2026-10-10): small, bold and secondary, starting 14 pt in and
    /// running to 2 pt from the edge — so a header's own trailing inset still lines
    /// it up with the rows. Pinned and inline headers use the same symmetric
    /// vertical padding, including when the sections are collapsed.
    func sidebarSectionHeader(id: String, isInitial: Bool = false) -> some View {
        SidebarSectionHeader(id: id, content: self, isInitial: isInitial)
    }

    /// Keep the same height for the ordinary in-list title and the overlay.
    func sidebarFixedHeader(inlineID: String? = nil) -> some View {
        sidebarHeaderStyle()
            .frame(height: SidebarSectionMetrics.fixedHeaderHeight)
            .modifier(SidebarFixedHeaderVisibility(inlineID: inlineID))
    }

    fileprivate func sidebarHeaderStyle() -> some View {
        sidebarGroupHeaderFrame()
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.leading, 14)
            .padding(.trailing, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SidebarSectionHeader<Content: View>: View {
    let id: String
    let content: Content
    var isInitial = false
    var isOverlay = false
    @State private var covered = false

    var body: some View {
        let header = content.sidebarHeaderStyle()
            .padding(.vertical, SidebarSectionMetrics.verticalPadding)
            .background {
                if isOverlay {
                    GeometryReader { geometry in
                        Color.clear.preference(key: SidebarHeaderHeightKey.self, value: geometry.size.height)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            .opacity(isOverlay || (!covered && !isInitial) ? 1 : 0)
            .allowsHitTesting(isOverlay || (!covered && !isInitial))
            .accessibilityHidden((covered || isInitial) && !isOverlay)
            .onGeometryChange(for: Bool.self) {
                $0.frame(in: .named(SidebarSectionMetrics.coordinateSpace)).minY <= 0.5
            } action: { covered = $0 }

        if isOverlay {
            header
        } else {
            header.anchorPreference(key: SidebarHeaderAnchorsKey.self, value: .bounds) { bounds in
                [SidebarHeaderAnchor(id: id, isInitial: isInitial, bounds: bounds, content: AnyView(
                    SidebarSectionHeader(id: id, content: content, isInitial: isInitial, isOverlay: true)))]
            }
        }
    }
}

private struct SidebarRowModifier: ViewModifier {
    let id: String
    @Binding var selection: String?
    @Environment(\.sidebarSelectedRowFrame) private var selectedRowFrame

    func body(content: Content) -> some View {
        let selected = selection == id
        content
            .padding(.horizontal, SidebarRowMetrics.contentInset)
            .padding(.vertical, SidebarRowMetrics.verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    SidebarRowFill()
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named(SidebarSectionMetrics.coordinateSpace))
                        } action: { selectedRowFrame(id, $0) }
                }
            }
            .contentShape(Rectangle())
            // A button inside the row takes its own click first, so Update acts
            // without selecting the row — as it did in the `List`.
            .onTapGesture { selection = id }
            .padding(.horizontal, SidebarRowMetrics.selectionInset)
            .id(id)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction { selection = id }
    }
}
