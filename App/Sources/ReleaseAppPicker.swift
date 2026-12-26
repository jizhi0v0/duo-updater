import SwiftUI

/// A large log has hundreds of choices. Build menu items directly instead
/// of recreating a SwiftUI view and selection tag for each one on every visit.
struct ReleaseAppPicker: NSViewRepresentable {
    let snapshot: ReleaseLogSnapshot
    @Binding var selection: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setAccessibilityLabel(String(localized: "App"))
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        context.coordinator.button = button
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.picker = self
        context.coordinator.refresh()
    }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        var picker: ReleaseAppPicker
        weak var button: NSPopUpButton?
        private weak var displayed: ReleaseLogSnapshot?
        private var trackingSession: UUID?

        init(_ picker: ReleaseAppPicker) { self.picker = picker }

        func refresh() {
            guard trackingSession == nil, let button else { return }
            if displayed !== picker.snapshot {
                let menu = NSMenu()
                menu.delegate = self
                menu.addItem(withTitle: String(localized: "All apps"), action: nil, keyEquivalent: "")
                menu.addItem(.separator())
                for app in picker.snapshot.apps {
                    let title = String(localized: "\(app.appName)  ·  \(app.events.count)")
                    let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                    item.representedObject = app.id
                }
                button.menu = menu
                displayed = picker.snapshot
            }
            let item = button.itemArray.first { $0.representedObject as? String == picker.selection }
            button.select(item ?? button.itemArray.first)
        }

        @objc func choose(_ sender: NSPopUpButton) {
            // Names and counts can be identical. The chosen menu item's ID
            // survives a change in the ranking while the menu is tracking.
            picker.selection = sender.selectedItem?.representedObject as? String
        }

        func menuWillOpen(_ menu: NSMenu) { trackingSession = UUID() }

        func menuDidClose(_ menu: NSMenu) {
            // AppKit can deliver the action after menuDidClose. Let it read
            // the original item before applying a pending snapshot. The same
            // menu may already have reopened by the time this block runs.
            DispatchQueue.main.async { [weak self, trackingSession] in
                guard let self, self.trackingSession == trackingSession else { return }
                self.trackingSession = nil
                self.refresh()
            }
        }
    }
}
