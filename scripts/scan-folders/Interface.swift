import AppKit
import ApplicationServices

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct WaitTimeout: Error, CustomStringConvertible {
    let description: String
}

@discardableResult
func waitFor<T>(_ message: String, seconds: Double = 12, _ check: () throws -> T?) throws -> T {
    let limit = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        if let result = try check() { return result }
        Thread.sleep(forTimeInterval: 0.15)
    } while ProcessInfo.processInfo.systemUptime < limit
    throw WaitTimeout(description: message)
}

private extension AXUIElement {
    func value(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &result) == .success else { return nil }
        return result
    }

    func string(_ key: String) -> String { value(key) as? String ?? "" }
    func flag(_ key: String) -> Bool { value(key) as? Bool == true }
    var role: String { string("AXRole") }
    var children: [AXUIElement] { value("AXChildren") as? [AXUIElement] ?? [] }

    func find(_ role: String, _ matches: (AXUIElement) -> Bool) -> AXUIElement? {
        if self.role == role && matches(self) { return self }
        for child in children {
            if let found = child.find(role, matches) { return found }
        }
        return nil
    }

    func set(_ key: String, _ value: CFTypeRef) throws {
        guard AXUIElementSetAttributeValue(self, key as CFString, value) == .success else {
            throw Failure("Cannot set \(key) on \(role)")
        }
    }

    func press(modal: Bool = false) throws {
        let status = AXUIElementPerformAction(self, "AXPress" as CFString)
        // NSOpenPanel.runModal() can hold AXPress until the AX timeout.
        guard status == .success || (modal && status == .cannotComplete) else {
            throw Failure("Cannot press \(role) (\(status.rawValue))")
        }
    }
}

/// Operates only the launched Release process. Never resolve a window by its
/// title across applications, since the installed menu-bar app may be running.
struct Interface {
    let pid: pid_t
    private let app: AXUIElement

    init(pid: pid_t) {
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
    }

    private func window(_ id: String) -> AXUIElement? {
        let windows = app.value("AXWindows") as? [AXUIElement] ?? []
        return windows.first { $0.string("AXIdentifier") == id }
    }

    private func open(_ title: String, id: String) throws -> AXUIElement {
        let item = try waitFor("Missing Window menu item \(title)") { () -> AXUIElement? in
            guard let bar = app.value("AXMenuBar") else { return nil }
            let menu = (bar as! AXUIElement).children.first { $0.string("AXTitle") == "Window" }
            return menu?.find("AXMenuItem") { $0.string("AXTitle") == title }
        }
        try item.press()
        return try waitFor("Missing \(id) window") { window(id) }
    }

    private func settings() throws -> AXUIElement {
        let page = try open("Settings", id: "settings")
        let row = try waitFor("Missing Folders settings") {
            page.find("AXRow") {
                $0.find("AXStaticText") { $0.string("AXValue") == "Folders" } != nil
            }
        }
        try row.set("AXSelected", kCFBooleanTrue)
        try waitFor("Folders settings did not open") {
            page.string("AXTitle") == "Folders" ? () : nil
        }
        return page
    }

    // Workbench has its own refresh on focus. A closed or background
    // Settings window would make a live update indistinguishable from it.
    func requireSettingsInFront() throws {
        guard app.flag("AXFrontmost"), let page = window("settings"),
              let focused = app.value("AXFocusedWindow"),
              CFEqual(page, focused),
              page.string("AXTitle") == "Folders" else {
            throw Failure("Settings lost focus during a live Workbench check")
        }
    }

    // Go to Folder is the only step that needs keyboard events. Do not type
    // into a different process or send the working path through the clipboard.
    private func key(_ code: CGKeyCode, flags: CGEventFlags, panel: AXUIElement) throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              panel.flag("AXFocused"), panel.flag("AXModal"),
              let source = CGEventSource(stateID: .combinedSessionState) else {
            throw Failure("Folder picker lost focus")
        }
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
                throw Failure("Cannot send picker shortcut")
            }
            event.flags = flags
            event.post(tap: .cgSessionEventTap)
            usleep(60000)
        }
    }

    /// Returns false only for a correctly selected directory with a disabled
    /// Add button. Navigation failures are infrastructure failures.
    func add(_ url: URL, folder: URL) throws -> Bool {
        let page = try settings()
        let add = try waitFor("Missing Add Folder") {
            page.find("AXButton") { $0.string("AXDescription").hasPrefix("Add Folder") }
        }
        try add.press(modal: true)
        let panel = try waitFor("No system file picker") { window("open-panel") }
        try panel.set("AXFocused", kCFBooleanTrue)
        try panel.set("AXMain", kCFBooleanTrue)
        try app.set("AXFrontmost", kCFBooleanTrue)
        try waitFor("File picker not active") { panel.flag("AXFocused") ? () : nil }
        try key(5, flags: [.maskCommand, .maskShift], panel: panel)
        let path = try waitFor("No Go to Folder sheet") {
            panel.find("AXTextField") { $0.string("AXIdentifier") == "PathTextField" }
        }
        try path.set("AXValue", url.path as CFString)
        try waitFor("Picker did not resolve the fixture") {
            panel.find("AXList") {
                let id = $0.string("AXIdentifier")
                return id.hasPrefix("/") && URL(fileURLWithPath: id).standardizedFileURL.path == url.standardizedFileURL.path
            }
        }
        try key(36, flags: [], panel: panel)
        func selection() throws -> (button: AXUIElement, enabled: Bool) {
            try waitFor("Cannot read the picker selection and Add state") {
                guard panel.find("AXSheet", { _ in true }) == nil,
                      panel.find("AXPopUpButton", { $0.string("AXIdentifier") == "where popup" })?
                        .string("AXValue") == folder.lastPathComponent,
                      let button = panel.find("AXButton", { $0.string("AXIdentifier") == "OKButton" }),
                      let enabled = button.value("AXEnabled") as? Bool else { return nil }
                return (button, enabled)
            }
        }
        var selected = try selection()
        if !selected.enabled {
            Thread.sleep(forTimeInterval: 0.5)
            selected = try selection()
            if !selected.enabled {
                guard let cancel = panel.find("AXButton", { $0.string("AXIdentifier") == "CancelButton" }) else {
                    throw Failure("No Cancel button on disabled picker")
                }
                try cancel.press()
                try waitFor("Picker did not cancel") { window("open-panel") == nil ? () : nil }
                return false
            }
        }
        try selected.button.press()
        try waitFor("Settings did not show the selected path") {
            page.find("AXStaticText") { $0.string("AXValue") == folder.path }
        }
        try requireSettingsInFront()
        return true
    }

    func remove(_ folder: URL) throws {
        let page = try settings()
        let label = try waitFor("No fixture in Folders") {
            page.find("AXStaticText") { $0.string("AXValue") == folder.path }
        }
        guard let parent = label.value("AXParent") else { throw Failure("Missing folder row") }
        let row = (parent as! AXUIElement).children
        guard let index = row.firstIndex(of: label), row.indices.contains(index + 1),
              row[index + 1].role == "AXButton", row[index + 1].string("AXDescription") == "Remove" else {
            throw Failure("Cannot identify the fixture's Remove button")
        }
        try requireSettingsInFront()
        try row[index + 1].press()
        try waitFor("Folder still shown after Remove") {
            try requireSettingsInFront()
            return page.find("AXStaticText") { $0.string("AXValue") == "No extra folders yet." }
        }
    }

    func workbench() throws {
        let workbench = try open("DuoUpdater", id: "workbench")
        let cli = try waitFor("CLI tab not available", seconds: 60) {
            workbench.find("AXButton") { $0.string("AXHelp") == "CLI" }
        }
        try cli.press()
        try waitFor("CLI sidebar not active") {
            workbench.find("AXGroup") { $0.string("AXDescription") == "CLI" || $0.string("AXTitle") == "CLI" }
        }
    }

    func closeWorkbench() throws {
        guard let button = window("workbench")?.value("AXCloseButton") else {
            throw Failure("No workbench close control")
        }
        try (button as! AXUIElement).press()
        try waitFor("Workbench did not close") { window("workbench") == nil ? () : nil }
        try workbench()
    }

    func search(_ query: String) throws {
        let field = try waitFor("Missing Workbench search field") {
            window("workbench")?.find("AXTextField") { $0.string("AXSubrole") == "AXSearchField" }
        }
        try field.set("AXFocused", kCFBooleanTrue)
        // Replacing selected text goes through NSSearchField's delegate.
        // Setting AXValue alone can change the text without filtering results.
        var range = CFRange(location: 0, length: field.string("AXValue").utf16.count)
        try field.set("AXSelectedTextRange", AXValueCreate(.cfRange, &range)!)
        try field.set("AXSelectedText", query as CFString)
        try waitFor("Workbench did not accept query") { field.string("AXValue") == query ? () : nil }
    }

    func hasRow(_ path: String, version: String? = nil) -> Bool {
        window("workbench")?.find("AXStaticText") {
            $0.string("AXHelp") == path && (version == nil || $0.string("AXValue") == version)
        } != nil
    }

    /// Require the visible CLI tab's filtered count as well as the rows.
    /// Failure to read the removed row alone is not evidence of removal.
    func hasCount(_ count: Int, query: String) -> Bool {
        guard let workbench = window("workbench"),
              workbench.find("AXTextField", {
                  $0.string("AXSubrole") == "AXSearchField" && $0.string("AXValue") == query
              }) != nil,
              let cli = workbench.find("AXButton", { $0.string("AXHelp") == "CLI" }) else { return false }
        return ["AXDescription", "AXTitle"].contains { key in
            cli.string(key).split(whereSeparator: { !$0.isNumber }).map(String.init) == [String(count)]
        }
    }

    func noResults(_ query: String) -> Bool {
        window("workbench")?.find("AXStaticText") {
            let text = $0.string("AXValue")
            return text.hasPrefix("No Results") && text.contains(query)
        } != nil
    }

    func quit() throws {
        guard let running = NSRunningApplication(processIdentifier: pid) else {
            throw Failure("Release app exited unexpectedly")
        }
        guard running.terminate() else { throw Failure("Release app refused quit") }
    }
}
