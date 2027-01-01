
import SwiftUI

// Appended to the exported AppListModel.swift only. Supply the two scanned
// copies at the same publication boundary as a network-free local rescan.
private extension AppListModel {
    func scanDesktopCopies(_ copies: [URL], home: URL) {
        let scanner = AppScanner(locations: [home], toolbox: ToolboxInventory(managedPaths: []),
                                 testflight: TestFlightInventory(macRows: [], accessible: false))
        let scanned = scanner.scan(bundlesAt: copies)
        precondition(scanned.count == copies.count)
        let proofs = ResolvedChannelStore.Snapshot(fileURL: home.appendingPathComponent("channels.json"))
        let prior = resultsGeneration
        results = mergeScanned(scanned, proofs: proofs)
        precondition(resultsGeneration != prior)
    }
}

@MainActor
enum DesktopLiveProbe {
    // Keep the production row (including its equality boundary) or header
    // mounted throughout. A selection change reuses the view at the same
    // generation. A rescan publishes through the model, never the host view.
    private struct Surface: View {
        let model: AppListModel
        let workbench: Bool

        var body: some View {
            if let row = model.matchingApps(model.results).first(where: { $0.id == model.requestedWorkbenchAppID }) {
                if workbench {
                    DetailHeader(result: row, model: model)
                } else {
                    AppRow(result: row, model: model, matchedBundleID: nil, onMenuTrackingChange: { _ in })
                        .equatable()
                }
            }
        }
    }

    static func detail(desktop: URL, host: URL, reset: () throws -> Void,
                       refresh: () throws -> Void, replace: () throws -> Void) async throws {
        let domain = "com.duoupdater.acceptance.desktop." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        let home = desktop.deletingLastPathComponent()
        func publish(electron: Bool) {
            model.scanDesktopCopies([desktop, host], home: home)
            func members(_ runtime: AppRuntime) -> Set<String> {
                Set(model.matchingApps(model.results, using: [.runtime(runtime)]).map(\.id))
            }
            precondition(members(.native) == (electron ? [host.path] : [host.path, desktop.path]))
            precondition(members(.electron) == (electron ? [desktop.path] : []))
        }

        let appKit = "AppKit"
        let links = String(localized: "An embedded app links \(appKit).")
        let included = String(localized: "Includes an Electron app.")
        let native = String(localized: "Native")
        let nativeHelp = String(localized: "A native Mac app — built straight on Apple's frameworks, not a cross-platform runtime.")
        let old: Set<String> = ["Electron", "41.4.1", "42.10.2", links]
        for workbench in [false, true] {
            try reset()
            publish(electron: true)
            model.requestedWorkbenchAppID = desktop.path
            let before = model.results.first { $0.id == desktop.path }!
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: workbench ? 700 : 420, height: 150),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSHostingView(rootView: Surface(model: model, workbench: workbench).padding(16))
            window.contentView = view
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(550))
            precondition(window.isVisible && !view.bounds.isEmpty)
            try await expect("Electron", ["Electron", "42.10.2", links], absent: ["41.4.1", included], open: true)
            try refresh()
            publish(electron: true)
            precondition(model.results.first { $0.id == desktop.path } == before)
            try await expect("Electron", ["Electron", "41.4.1", links], absent: ["42.10.2", included])
            try replace()
            publish(electron: false)
            try await expect(native, [native, nativeHelp], absent: old.union([included]))
            let generation = model.resultsGeneration
            model.requestedWorkbenchAppID = host.path
            try await expect(native, [native, nativeHelp, included], absent: old)
            model.requestedWorkbenchAppID = desktop.path
            try await expect(native, [native, nativeHelp], absent: old.union([included]))
            precondition(model.resultsGeneration == generation)

            // Click in the empty margin of our own window, then reopen the
            // other copy. The button must work after transient dismissal.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 6, y: 6), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
                NSApp.postEvent(event, atStart: false)
            }
            try await expect(native, [], absent: old.union([native, nativeHelp, included]))
            model.requestedWorkbenchAppID = host.path
            try await Task.sleep(for: .milliseconds(250))
            try await expect(native, [native, nativeHelp, included], absent: old, open: true)
            print(workbench ? "CASE desktop-workbench-detail" : "CASE desktop-rescan-detail")
        }
    }

    private static func contents(badge: String) -> (button: AXUIElement?, texts: Set<String>) {
        let hint = String(localized: "\(badge) — click for details")
        func attribute(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &result) == .success else { return nil }
            return result
        }
        var seen: [AXUIElement] = []
        var button: AXUIElement?
        var texts = Set<String>()
        func visit(_ node: AXUIElement) {
            guard !seen.contains(where: { CFEqual($0, node) }) else { return }
            seen.append(node)
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole, attribute(node, kAXHelpAttribute) as? String == hint {
                button = node
            }
            if role == kAXStaticTextRole, let value = attribute(node, kAXValueAttribute) as? String {
                texts.insert(value)
            }
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child) }
        }
        let own = AXUIElementCreateApplication(getpid())
        for window in attribute(own, kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(window) }
        return (button, texts)
    }

    private static func expect(_ badge: String, _ required: Set<String>, absent: Set<String>,
                               open: Bool = false, line: UInt = #line) async throws {
        var pressed = false
        var matches = 0
        for _ in 0..<100 {
            let state = contents(badge: badge)
            if open && !pressed, let button = state.button {
                pressed = AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
            }
            if state.button != nil && (!open || pressed) && required.isSubset(of: state.texts)
                && absent.isDisjoint(with: state.texts) {
                matches += 1
                if matches == 5 { return }
            } else {
                matches = 0
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let last = contents(badge: badge)
        let message = "Runtime detail line=\(line) pressed=\(pressed) button=\(last.button != nil) "
            + "missing=\(required.subtracting(last.texts)) stale=\(absent.intersection(last.texts))\n"
        FileHandle.standardError.write(Data(message.utf8))
        preconditionFailure("Runtime detail did not match the current installation")
    }
}
