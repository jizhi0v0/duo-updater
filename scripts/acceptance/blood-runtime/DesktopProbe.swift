import AppKit
import SwiftUI
import CryptoKit
import DuoUpdaterCore

/// The packaged images come from DesktopFixture.c. Scan them with the same
/// AppScanner, version reader, filter and detail view as an installed copy.
@MainActor
enum DesktopProbe {
    static func run(home: URL, fixtures: URL, native: InstalledApp, nsh: InstalledApp) async throws {
        let fm = FileManager.default
        let images = home.appendingPathComponent("images")
        try fm.createDirectory(at: images, withIntermediateDirectories: false)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", fixtures.appendingPathComponent("desktop.tgz").path, "-C", images.path]
        try tar.run()
        tar.waitUntilExit()
        precondition(tar.terminationStatus == 0)
        let scanner = AppScanner(locations: [home])
        func scan(_ app: URL) -> InstalledApp {
            let result = scanner.scan(bundlesAt: [app])
            precondition(result.count == 1 && result[0].path.path == app.path)
            return result[0]
        }
        func put(_ app: URL, _ path: String, _ data: Data) throws {
            let file = app.appendingPathComponent("Contents").appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
        func plist(_ fields: [String: Any]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
        }
        func metadata(_ app: URL, _ id: String, _ executable: String = "Entry",
                      extra: [String: Any] = [:]) throws {
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": executable,
                                        "CFBundleName": "Sample", "CFBundlePackageType": "APPL",
                                        "CFBundleShortVersionString": "1.0.0"]
            try put(app, "Info.plist", plist(info.merging(extra) { _, value in value }))
        }
        let appKit = try Data(contentsOf: native.path.appendingPathComponent("Contents/MacOS/blood"))
        let standard = "Electron Framework"
        let enginePath = "Frameworks/Electron Framework.framework/Electron Framework"
        func install(_ app: URL, _ entry: String, engine: String = "Electron Framework",
                     id: String = "local.sample.host") throws {
            try metadata(app, id)
            try put(app, "MacOS/Entry", entry == "AppKit" ? appKit : Data(contentsOf: images.appendingPathComponent(entry)))
            if entry == "AppKit" { return }
            let framework = "Frameworks/\(engine).framework"
            try put(app, framework + "/" + engine, Data(contentsOf: images.appendingPathComponent(engine + ".dylib")))
            if entry == "ChromeMain" {
                for resource in ["icudtl.dat", "resources.pak"] {
                    try put(app, framework + "/Resources/" + resource, Data([1]))
                }
            } else {
                try put(app, framework + "/Resources/Info.plist",
                        plist(["CFBundleIdentifier": "local.sample.com.github.Electron.framework",
                               "CFBundleVersion": "1.0.0"]))
                try put(app, "Resources/app/package.json", Data(#"{"main":"index.js"}"#.utf8))
                try put(app, "Resources/app/index.js", Data("require('electron')".utf8))
            }
        }
        func version(_ runtime: AppRuntime, _ app: URL) -> String? {
            RuntimeVersion.read(runtime, bundleAt: app, scanningBinaries: true)
        }

        let host = home.appendingPathComponent("Host.app")
        try install(host, "AppKit")
        let outerFeed = "https://example.org/outer"
        for (path, text) in [("Resources/app-update.yml", "provider: generic\nurl: " + outerFeed),
                             ("Resources/app.asar", ""), ("Resources/app/package.json", "{}"),
                             ("Frameworks/Electron Framework.framework/README", "")] {
            try put(host, path, Data(text.utf8))
            let installed = scan(host)
            precondition(installed.runtime == .native && installed.linkedFrameworks.contains(.appKit))
            precondition(installed.electronUpdate?.url == outerFeed && version(.electron, host) == nil)
        }
        let decoy = home.appendingPathComponent("Decoy.app")
        try install(decoy, "Other")
        precondition(scan(decoy).runtime == .native && version(.electron, decoy) == nil)
        print("CASE desktop-inert-markers")

        let desktop = home.appendingPathComponent("Entry.app")
        try install(desktop, "ElectronMain")
        let secondary = "Frameworks/Other.framework/Resources/Info.plist"
        try put(desktop, secondary, plist(["CFBundleIdentifier": "com.github.Electron.framework",
                                           "CFBundleVersion": "99.2.0"]))
        precondition(scan(desktop).runtime == .electron)
        precondition(RuntimeVersion.read(.electron, bundleAt: desktop, scanningBinaries: false) == nil)
        let binary = desktop.appendingPathComponent("Contents/" + enginePath)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
        precondition(version(.electron, desktop) == "41.4.1")
        try put(desktop, enginePath, Data(contentsOf: images.appendingPathComponent("Replacement.dylib")))
        try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
        precondition(RuntimeVersion.read(.electron, bundleAt: desktop, scanningBinaries: false) == nil)
        precondition(version(.electron, desktop) == "42.10.2")
        let renamed = home.appendingPathComponent("Renamed.app")
        try install(renamed, "DYNAMIC", engine: "Renamed")
        precondition(scan(renamed).runtime == .electron && version(.electron, renamed) == "41.4.1")
        try fm.removeItem(at: renamed.appendingPathComponent("Contents/Resources/app/index.js"))
        precondition(scan(renamed).runtime == .native)
        print("CASE desktop-version-owner")
        try put(renamed, "Resources/app/package.json", Data(#"{"main":"dist"}"#.utf8))
        precondition(scan(renamed).runtime == .native)
        try put(renamed, "Resources/app/dist/index.js", Data("require('electron')".utf8))
        precondition(scan(renamed).runtime == .electron && version(.electron, renamed) == "41.4.1")
        print("CASE desktop-directory-main")

        for (prefix, name) in [("Chrome", "Browser Framework"), ("Cef", "Chromium Embedded Framework")] {
            let loader = home.appendingPathComponent(prefix + "Loader.app")
            try install(loader, "ChromeMain", engine: name)
            try put(loader, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent(prefix + "Reference")))
            precondition(scan(loader).runtime == .native && version(.chromium, loader) == nil)
            try put(loader, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent(prefix + "Loader")))
            precondition(scan(loader).runtime == .chromium && version(.chromium, loader) == "152.0.7977.65")
        }
        print("CASE desktop-dynamic-ownership")

        let browser = home.appendingPathComponent("Browser.app")
        try install(browser, "ChromeMain", engine: "Browser Framework")
        precondition(scan(browser).runtime == .chromium && version(.chromium, browser) == "152.0.7977.65")
        let payload = archive()
        try put(browser, "Resources/app.asar", payload.bytes)
        precondition(scan(browser).runtime == .chromium && version(.electron, browser) == nil)
        let stale = ["Resources/app.asar": ["algorithm": "SHA256", "hash": String(repeating: "0", count: 64)]]
        try metadata(browser, "local.sample.browser", extra: ["ElectronAsarIntegrity": stale])
        precondition(scan(browser).runtime == .chromium)
        let integrity = ["Resources/app.asar": ["algorithm": "SHA256", "hash": payload.hash]]
        try metadata(browser, "local.sample.browser", extra: ["ElectronAsarIntegrity": integrity])
        precondition(scan(browser).runtime == .electron && version(.chromium, browser) == nil)
        try put(browser, "Resources/app.asar", payload.bytes.dropLast())
        precondition(scan(browser).runtime == .chromium)
        try put(browser, "Resources/app.asar", payload.bytes.prefix(26))
        precondition(scan(browser).runtime == .chromium)
        print("CASE desktop-chromium")

        let child = host.appendingPathComponent("Contents/MacOS/Optional.app")
        try install(child, "ElectronMain", id: "local.sample.optional")
        try put(child, "Resources/app-update.yml", Data("provider: generic\nurl: https://example.org/child".utf8))
        let parent = scan(host)
        precondition(parent.runtime == .native && parent.electronUpdate?.url == outerFeed)
        precondition(scan(child).runtime == .electron && version(.electron, host) == nil)
        precondition(AppRuntimeDetector.interfaceBundle(at: host).path == host.path)
        precondition(RuntimeComposition.embeddedApps(.native, bundleAt: host) == [.electron])
        let reverse = desktop.appendingPathComponent("Contents/Resources/Native.app")
        try install(reverse, "AppKit", id: "local.sample.native")
        precondition(scan(desktop).runtime == .electron)
        precondition(RuntimeComposition.embeddedApps(.electron, bundleAt: desktop) == [.links(.appKit)])
        let wrapper = home.appendingPathComponent("Wrapper.app")
        try metadata(wrapper, "com.docker.docker", "com.docker.backend")
        try put(wrapper, "MacOS/com.docker.backend", appKit)
        let delegate = wrapper.appendingPathComponent("Contents/MacOS/Docker Desktop.app")
        try install(delegate, "ElectronMain", id: "com.electron.dockerdesktop")
        try put(delegate, "Resources/app-update.yml", Data("provider: generic\nurl: https://example.org/inner".utf8))
        let wrapped = scan(wrapper)
        precondition(wrapped.runtime == .electron && wrapped.electronUpdate == nil)
        precondition(wrapped.buildSDK == scan(delegate).buildSDK && wrapped.buildSDK != nil)
        precondition(AppRuntimeDetector.interfaceBundle(at: wrapper).path == delegate.path)
        precondition(version(.electron, wrapper) == "41.4.1")
        try metadata(delegate, "local.sample.other")
        precondition(scan(wrapper).runtime == .native && version(.electron, wrapper) == nil)
        print("CASE desktop-embedded")

        let goHost = home.appendingPathComponent("GoHost.app")
        try metadata(goHost, "local.sample.go")
        try put(goHost, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent("GoHost")))
        let myGo = scan(goHost)
        precondition(myGo.runtime == .mygo && myGo.myGoUpdate != nil)
        try put(myGo.path, "Resources/app.asar", Data())
        let refreshed = scan(myGo.path)
        precondition(refreshed.runtime == .mygo && refreshed.myGoUpdate == nil)
        let config = ["id": nsh.bundleID!, "version": nsh.shortVersion!, "github": "org/demo"]
        try put(nsh.path, "Resources/nsh/assets/nsh-updater.json", JSONSerialization.data(withJSONObject: config))
        precondition(BloodAcceptance.hasNSHFeed(scan(nsh.path)))
        let optional = nsh.path.appendingPathComponent("Contents/MacOS/Optional.app")
        try install(optional, "ElectronMain")
        let runner = scan(nsh.path)
        precondition(runner.runtime == .nsh && !BloodAcceptance.hasNSHFeed(runner))
        print("CASE desktop-updater-eligibility")

        let domain = "com.duoupdater.acceptance.desktop." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        func filtered(_ runtime: AppRuntime) -> [String] {
            let rows = [host, desktop].map { UpdateResult(app: scan($0), remote: nil, status: .unknown) }
            return model.matchingApps(rows, using: [.runtime(runtime)]).map { $0.app.path.path }
        }
        precondition(filtered(.native) == [host.path] && filtered(.electron) == [desktop.path])
        try await detail(scan(desktop), embedded: scan(host), refresh: {
            try install(desktop, "ElectronMain", engine: standard)
            return scan(desktop)
        }, replace: {
            try put(desktop, "MacOS/Entry", appKit)
            return scan(desktop)
        })
        precondition(filtered(.native) == [host.path, desktop.path] && filtered(.electron).isEmpty)
        print("CASE desktop-rescan-detail")
    }

    private static func archive() -> (bytes: Data, hash: String) {
        let package = Data(#"{"main":"index.js"}"#.utf8)
        let index = Data("""
        {"files":{"package.json":{"size":\(package.count),"offset":"0"},"index.js":{"size":1,"offset":"\(package.count)"}}}
        """.utf8)
        let count = (index.count + 3) / 4 * 4
        var bytes = Data()
        for word in [4, count + 8, count + 4, index.count] {
            withUnsafeBytes(of: UInt32(word).littleEndian) { bytes.append(contentsOf: $0) }
        }
        bytes.append(index)
        bytes.append(Data(count: count - index.count))
        bytes.append(package)
        bytes.append(10)
        return (bytes, SHA256.hash(data: index).map { String(format: "%02x", $0) }.joined())
    }

    // Open the real mark and keep the same SwiftUI identity across rescans.
    // Query this process's own accessibility tree only.
    private static func detail(_ app: InstalledApp, embedded: InstalledApp, refresh: () throws -> InstalledApp,
                               replace: () throws -> InstalledApp) async throws {
        func tag(_ row: InstalledApp, _ generation: TimeInterval) -> RuntimeTag {
            RuntimeTag(runtime: row.runtime!, bundle: row.path, lastScan: Date(timeIntervalSince1970: generation),
                       frameworks: row.linkedFrameworks, buildSDK: row.buildSDK, size: 18)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: tag(app, 1))
        window.contentView = view
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Let the host window settle before opening the transient popover.
        // The mark dismisses it on anchor movement, including initial layout.
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(550))
        precondition(window.isVisible && !view.bounds.isEmpty)
        func attribute(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &result) == .success else { return nil }
            return result
        }
        func contents() -> (button: AXUIElement?, texts: Set<String>) {
            var seen: [AXUIElement] = []
            var button: AXUIElement?
            var texts = Set<String>()
            func visit(_ element: AXUIElement) {
                guard !seen.contains(where: { CFEqual($0, element) }) else { return }
                seen.append(element)
                let role = attribute(element, kAXRoleAttribute) as? String
                if role == kAXButtonRole, attribute(element, kAXHelpAttribute) as? String != nil {
                    button = element
                }
                if role == kAXStaticTextRole, let value = attribute(element, kAXValueAttribute) as? String {
                    texts.insert(value)
                }
                for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child) }
            }
            let current = AXUIElementCreateApplication(getpid())
            for window in attribute(current, kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(window) }
            return (button, texts)
        }
        func expect(_ required: Set<String>, absent: Set<String>, open: Bool) async throws {
            var pressed = false
            for _ in 0..<100 {
                let state = contents()
                if open && !pressed, let button = state.button {
                    pressed = AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
                }
                if (!open || pressed) && required.isSubset(of: state.texts) && absent.isDisjoint(with: state.texts) {
                    return
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            let last = contents()
            let message = "Runtime mark pressed=\(pressed) button=\(last.button != nil) "
                + "missing=\(required.subtracting(last.texts)) stale=\(absent.intersection(last.texts))\n"
            FileHandle.standardError.write(Data(message.utf8))
            preconditionFailure("Runtime mark did not show the current installation")
        }
        let links = RuntimeTag.embeddedLine(.links(.appKit))
        try await expect(["Electron", "42.10.2", links], absent: ["41.4.1"], open: true)
        let next = try refresh()
        precondition(next.path == app.path && next.runtime == .electron)
        view.rootView = tag(next, 2)
        try await expect(["Electron", "41.4.1", links], absent: ["42.10.2"], open: false)
        let changed = try replace()
        precondition(changed.path == app.path && changed.runtime == .native)
        view.rootView = tag(changed, 3)
        let containsElectron = RuntimeTag.embeddedLine(.electron)
        try await expect([RuntimeTag.displayName(.native), RuntimeTag.help(.native)],
                         absent: ["Electron", "41.4.1", links, containsElectron], open: false)
        // Reuse the same view at the same scan generation for a different
        // Native row. Only this copy has an Electron child.
        precondition(embedded.path != changed.path && embedded.runtime == .native)
        view.rootView = tag(embedded, 3)
        try await expect([RuntimeTag.displayName(.native), containsElectron],
                         absent: ["Electron", "41.4.1", links], open: false)
        view.rootView = tag(changed, 3)
        try await expect([RuntimeTag.displayName(.native), RuntimeTag.help(.native)],
                         absent: ["Electron", "41.4.1", links, containsElectron], open: false)
    }
}
