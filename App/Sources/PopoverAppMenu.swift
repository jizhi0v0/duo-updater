import AppKit
import SwiftUI

/// Open one native menu for the click, so a SwiftUI row redraw cannot replace
/// its items or disturb AppKit's tracking. A new click reads the latest row.
struct PopoverAppMenu: NSViewRepresentable {
    final class Anchor {
        fileprivate weak var view: EventView?

        func showMenu() { view?.showMenu(for: nil) }
        func dismissMenu() { view?.activeMenu?.cancelTrackingWithoutAnimation() }
    }

    let anchor: Anchor
    let makeMenu: () -> NSMenu
    let onTrackingChange: (Bool) -> Void

    func makeNSView(context: Context) -> EventView {
        let view = EventView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: EventView, context: Context) {
        view.makeMenu = makeMenu
        view.onTrackingChange = onTrackingChange
    }

    static func dismantleNSView(_ view: EventView, coordinator: ()) {
        view.activeMenu?.cancelTrackingWithoutAnimation()
    }

    final class EventView: NSView {
        var makeMenu: (() -> NSMenu)?
        var onTrackingChange: ((Bool) -> Void)?
        fileprivate var activeMenu: NSMenu?

        // Let the underlying SwiftUI buttons, scrolling and hover handle their
        // own events. A Control-click opens the same menu as a right-click.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.window === window else { return nil }
            guard event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) { showMenu(for: event) }
        override func mouseDown(with event: NSEvent) { showMenu(for: event) }

        func showMenu(for event: NSEvent?) {
            guard window != nil, activeMenu == nil, let menu = makeMenu?() else { return }
            let trackingChanged = onTrackingChange
            activeMenu = menu
            trackingChanged?(true)
            defer {
                activeMenu = nil
                trackingChanged?(false)
            }
            if let event {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            } else {
                menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.midY), in: self)
            }
        }
    }
}
