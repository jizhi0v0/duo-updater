import AppKit
import SwiftUI

struct AppFilterTags: NSViewRepresentable {
    let items: [AppFacet]
    let remove: (AppFacet) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> AppFilterTagRow {
        AppFilterTagRow(frame: .zero)
    }

    func updateNSView(_ row: AppFilterTagRow, context: Context) {
        row.remove = remove
        row.reduceMotion = reduceMotion
        row.setItems(items)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppFilterTagRow, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: 22)
    }
}

/// Keep the button, its drawing and its hit area on the same frame, including
/// during motion. Only the row tracks the pointer. Moving a button beneath a
/// stationary mouse must never look like a new mouse entry.
final class AppFilterTagRow: NSView {
    var remove: ((AppFacet) -> Void)?
    var reduceMotion = false
    private var buttons: [TagButton] = []
    private var laidOutWidth: CGFloat = 0
    private var progress: CGFloat = 0
    private var active: Int?
    private var pending: Int?
    private var dwell: Task<Void, Never>?
    private var wheelOrigin: CGPoint?
    private var wheelEnd: CFTimeInterval = 0
    private var pointer: CGPoint?
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    // Keep fractional trackpad deltas until the final step of painting.
    private var current: [Slot] = []
    private var from: [Slot] = []
    private var goal: [Slot] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited,
            .mouseMoved, .activeAlways], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func setItems(_ items: [AppFacet]) {
        guard buttons.map(\.item) != items else { return }
        let existing = Dictionary(uniqueKeysWithValues: buttons.map { ($0.item, $0) })
        buttons = items.map { item in
            if let button = existing[item] { return button }
            let button = TagButton(item)
            button.target = self
            button.action = #selector(pressed(_:))
            return button
        }
        subviews = buttons
        if overflow == 0 { progress = 0 }
        reset()
    }

    @objc private func pressed(_ button: TagButton) { remove?(button.item) }

    override func layout() {
        super.layout()
        if bounds.width != laidOutWidth { reset() }
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        if window == nil { reset() }
        super.viewWillMove(toWindow: window)
    }

    private func reset() {
        link?.invalidate()
        link = nil
        cancelDwell()
        pointer = nil
        wheelOrigin = nil
        wheelEnd = 0
        active = nil
        laidOutWidth = bounds.width
        goal = resting()
        apply(goal)
    }

    // The icon has 6pt on either side of its 14pt drawing in both states.
    // Animate the two edges independently so even a reversal in mid-flight
    // leaves the icon on the exact pixel the pointer entered.
    private struct Slot: Equatable {
        var left: CGFloat
        var icon: CGFloat
        var right: CGFloat

        func translated(_ dx: CGFloat) -> Slot {
            Slot(left: left + dx, icon: icon + dx, right: right + dx)
        }
    }

    private var compactWidth: CGFloat { CGFloat(buttons.count * 30 - 4) }
    private var overflow: CGFloat { max(0, compactWidth - bounds.width) }

    private func resting() -> [Slot] {
        var room = bounds.width - compactWidth
        var x = -progress * overflow
        return buttons.map { button in
            // A shorter, later name must not jump ahead of a longer one.
            room -= button.extra
            let end = x + 26 + (room >= 0 ? button.extra : 0)
            defer { x = end + 4 }
            return Slot(left: x, icon: x + 13, right: end)
        }
    }

    private func expanded(_ index: Int) -> [Slot] {
        let center = buttons[index].iconCenter
        let needed = buttons[index].extra
        let left = center - 13, right = bounds.width - center - 13
        let before = left - CGFloat(index * 30)
        let after = right - CGFloat((buttons.count - index - 1) * 30)
        // Toward the trailing edge, open to the left. The close mark
        // can stay on the right if that preserves another complete name.
        let split = after >= 13 || (left < needed && right >= 13)
        let minimumLeft = needed - (split ? 13 : 0)
        let reverse = left >= minimumLeft && (right < needed || (before >= minimumLeft && after < needed))
        // A temporary opening must not reveal an unrelated folded tag.
        var room = min(bounds.width - compactWidth, before - (reverse ? minimumLeft : 0))
        var prefix: CGFloat = 0
        var widths = buttons.indices.map { i -> CGFloat in
            guard i < index else { return 26 }
            room -= buttons[i].extra
            let width = 26 + (room >= 0 ? buttons[i].extra : 0)
            prefix += width + 4
            return width
        }
        // If the preceding label pushed this icon to the right, reclaim
        // that space inside the new button. Put the close symbol opposite
        // the title when only one of them fits in the vacated space.
        var leading = max(0, left - prefix)
        var trailing: CGFloat = 0
        if reverse || leading >= needed {
            leading = max(minimumLeft, leading)
            if leading < needed { trailing = 13 }
        } else if right >= needed || (right >= needed - 13 && left >= 13) {
            if right < needed { leading = max(13, leading) }
            trailing = needed - (leading >= 13 ? 13 : 0)
        } else {
            // Neither side fits the title. Keep the icon and its tooltip
            // at the entered point, even if its neighbors are still folding.
            leading = 0
        }
        let anchored = left - leading
        let spare = overflow > 0 ? max(0, after - trailing) : 0
        if leading + trailing > 0 { trailing += spare }
        widths[index] += leading + trailing
        var x = min(0, anchored - prefix)
        return widths.enumerated().map { i, width in
            if i == index { x = anchored }
            if i == index + 1 && widths[index] == 26 { x += spare }
            defer { x += width + 4 }
            return Slot(left: x, icon: i == index ? center : x + 13, right: x + width)
        }
    }

    private func focus(_ index: Int?) {
        cancelDwell()
        guard index != active else { return }
        active = index
        from = current
        goal = resting()
        if let i = index, goal[i].right == goal[i].left + 26 || goal[i].icon != from[i].icon {
            goal = expanded(i)
        }
        link?.invalidate()
        link = nil
        if reduceMotion || from == goal {
            apply(goal)
            return
        }
        start = CACurrentMediaTime()
        let ticker = displayLink(target: self, selector: #selector(animate))
        ticker.add(to: .main, forMode: .common)
        link = ticker
    }

    @objc private func animate() {
        let t = min(1, (CACurrentMediaTime() - start) / 0.17)
        if t >= 1 {
            link?.invalidate()
            link = nil
            apply(goal)
            return
        }
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t * t * (3 - 2 * t) }
        apply(zip(from, goal).map { a, b in
            Slot(left: mix(a.left, b.left), icon: mix(a.icon, b.icon), right: mix(a.right, b.right))
        })
    }

    private func apply(_ slots: [Slot]) {
        current = slots
        let scale = window?.backingScaleFactor ?? 2
        func pixel(_ x: CGFloat) -> CGFloat { (x * scale).rounded() / scale }
        for (i, slot) in slots.enumerated() {
            let x = pixel(slot.left)
            buttons[i].place(CGRect(x: x, y: 0, width: pixel(slot.right) - x, height: 22),
                             icon: pixel(slot.icon) - x, hovered: i == active)
        }
    }

    private func cancelDwell() {
        pending = nil
        dwell?.cancel()
        dwell = nil
    }

    private func delay(_ seconds: TimeInterval, _ action: @escaping @MainActor (AppFilterTagRow) -> Void) {
        dwell?.cancel()
        dwell = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), point != pointer else { return }
        if pointer == nil { cancelDwell() }
        pointer = point
        aim()
    }

    private func aim() {
        guard let point = pointer else { return }
        let index = buttons.firstIndex { $0.frame.contains(point) }
        let remaining = wheelEnd - CACurrentMediaTime()
        // A selection or width change can clear the last pointer sample
        // while the trackpad is still delivering events to this row.
        if remaining > 0 && wheelOrigin == nil {
            delay(remaining) { $0.aim() }
            return
        }
        if let origin = wheelOrigin {
            let moved = hypot(point.x - origin.x, point.y - origin.y) > 2
            if remaining > 0 {
                if moved || pending != nil { delay(remaining) { $0.aim() } }
                return
            }
            // Only a deliberate mouse movement can select a different tag
            // after scrolling. A pending entry can finish on its own icon.
            if moved { wheelOrigin = nil }
            if let pending, pending == index { focus(pending); return }
            if !moved { cancelDwell(); return }
        }
        if let pending, pending == index { return }
        cancelDwell()
        // Bridge the normal 4pt gaps, not a vacated label or the
        // empty space before Clear.
        guard let index else {
            if !buttons.contains(where: { $0.frame.insetBy(dx: -2, dy: 0).contains(point) }) { focus(nil) }
            return
        }
        guard index != active else { return }
        // A tag can still be moving during the return animation. Anchor
        // it now, before a dwell delay can carry it past the pointer.
        if active != nil || link != nil || reduceMotion {
            focus(index)
        } else {
            pending = index
            delay(0.045) { row in
                guard let point = row.pointer, row.buttons[index].frame.contains(point) else {
                    row.cancelDwell()
                    return
                }
                row.focus(index)
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        cancelDwell()
        pointer = nil
        let near = bounds.insetBy(dx: -4, dy: -7).contains(convert(event.locationInWindow, from: nil))
        delay(near ? 0.115 : 0.045) { row in
            row.wheelOrigin = nil
            row.focus(nil)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let x = event.scrollingDeltaX, y = event.scrollingDeltaY
        let travel = (abs(x) > abs(y) ? x : y) * (event.hasPreciseScrollingDeltas ? 1 : 30)
        // Translate the current and final frames equally. A wheel at the
        // boundary must not cancel the pending hover of the last icon.
        guard let first = current.first, let last = current.last, let a = goal.first, let b = goal.last else { return }
        let lower = min(0, bounds.width - min(last.right, b.right))
        let upper = max(0, -max(first.left, a.left))
        let dx = min(upper, max(lower, travel))
        let now = CACurrentMediaTime()
        guard dx != 0 || (wheelOrigin != nil && now < wheelEnd) else { return }
        wheelEnd = now + 0.145
        if dx != 0 {
            // Movement before the latest wheel travel cannot select an
            // unrelated button that coasts under the resting pointer.
            wheelOrigin = pointer
            if pointer == nil, event.window === window, window != nil {
                wheelOrigin = convert(event.locationInWindow, from: nil)
            }
            if link != nil { from = from.map { $0.translated(dx) } }
            goal = goal.map { $0.translated(dx) }
            if overflow > 0 {
                let span = b.right - a.left - bounds.width
                progress = min(1, max(0, -(a.left + dx) / span))
            }
            apply(current.map { $0.translated(dx) })
        }
        if pointer != nil {
            dwell?.cancel()
            aim()
        }
    }

    fileprivate func reveal(_ button: TagButton) {
        guard !bounds.contains(button.frame), let index = buttons.firstIndex(of: button) else { return }
        if overflow > 0 {
            progress = min(1, max(0, (CGFloat(index * 30 + 13) - bounds.midX) / overflow))
        }
        reset()
    }
}

private final class TagButton: NSButton {
    let item: AppFacet
    let extra: CGFloat
    private let name: NSAttributedString
    private let icon: NSView
    private var hovered = false
    private static let close = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
            .applying(.init(hierarchicalColor: .labelColor)))
    var iconCenter: CGFloat { frame.minX + icon.frame.midX }

    init(_ item: AppFacet) {
        self.item = item
        name = NSAttributedString(string: item.title, attributes: [
            .font: NSFont.preferredFont(forTextStyle: .caption1), .foregroundColor: NSColor.labelColor
        ])
        // Two 4pt gaps and the 9pt close symbol.
        extra = ceil(name.size().width) + 17
        let mark = NSHostingView(rootView: AppFilterIcon(item: item, selected: true)
            .font(.system(size: 12)).frame(width: 14, height: 22).allowsHitTesting(false))
        mark.sizingOptions = []
        icon = mark
        super.init(frame: .zero)
        title = item.title
        setAccessibilityLabel(title)
        isBordered = false
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if NSApp.currentEvent?.type != .leftMouseDown {
            (superview as? AppFilterTagRow)?.reveal(self)
        }
        return true
    }

    func place(_ rect: CGRect, icon center: CGFloat, hovered: Bool) {
        let mark = CGRect(x: center - 7, y: 0, width: 14, height: 22)
        let redraw = frame.size != rect.size || icon.frame != mark || self.hovered != hovered
        if frame != rect { frame = rect }
        guard redraw else { return }
        if icon.frame != mark { icon.frame = mark }
        self.hovered = hovered
        let hint = rect.width == 26 ? title : nil
        if toolTip != hint { toolTip = hint }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10.5, yRadius: 10.5)
        let color = NSColor.controlAccentColor
        color.withAlphaComponent(isHighlighted ? 0.35 : (hovered ? 0.24 : 0.14)).setFill()
        capsule.fill()
        color.withAlphaComponent(0.42).setStroke()
        capsule.stroke()
        let leading = icon.frame.midX - 13, trailing = bounds.width - icon.frame.midX - 13
        let space = max(leading, trailing)
        guard space > 4 else { return }
        let reverse = leading > trailing
        let split = min(leading, trailing) >= 13
        let required = extra - (split ? 13 : 0)
        let excess = max(0, (space - required) / 2)
        let x = reverse ? icon.frame.minX - 4 - name.size().width - excess : icon.frame.maxX + 4 + excess
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.setAlpha(min(1, space / required))
        context?.clip(to: CGRect(x: reverse ? 6 : icon.frame.maxX + 4, y: 0, width: space - 4, height: 22))
        name.draw(at: CGPoint(x: x, y: (bounds.height - name.size().height) / 2))
        context?.restoreGState()
        let opacity = min(1, max(0, (space - required + 4) / 4))
        Self.close?.draw(in: CGRect(x: reverse != split ? 6 : bounds.width - 15, y: 6.5, width: 9, height: 9),
                         from: .zero, operation: .sourceOver, fraction: opacity)
    }
}
