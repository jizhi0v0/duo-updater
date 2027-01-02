import AppKit
import SwiftUI
import DuoUpdaterCore

@main @MainActor
enum BloodRuntimeProbe {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await runProbe()
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("FAIL runtime fixture or interaction\n".utf8))
                exit(1)
            }
        }
        application.run()
    }

    static func runProbe() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            try await exercise(home: URL(fileURLWithPath: try canonical(root)))
        } catch {
            try fm.removeItem(at: root)
            throw error
        }
        try fm.removeItem(at: root)
        precondition(!fm.fileExists(atPath: root.path))
    }

    static func canonical(_ url: URL) throws -> String {
        guard let path = realpath(url.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(path) }
        return String(cString: path)
    }

    // Exercise the ordering and hierarchy used to build each Workbench sidebar
    // snapshot, including a refresh that adds and then removes a managed tool.
    static func checkSidebarTools(home: URL) {
        func npm(_ prefix: String, _ name: String, update: Bool = false) -> CLIToolStatus {
            let path = home.appendingPathComponent("\(prefix)/lib/node_modules/\(name)").path
            return CLIToolStatus(kind: .npm, path: path, installedVersion: "1",
                latestVersion: update ? "2" : "1", channel: nil, state: update ? .updateAvailable : .upToDate,
                oneClick: nil, withheld: nil, note: nil, detail: .npm(NpmPackage(path: path, version: "1")))
        }
        let a = npm("one", "example")
        let b = npm("two", "example")
        let c = npm("one", "another")
        let ordered = CLIToolPresentation.updatesFirst([a, b, c])
        precondition(ordered.map(\.toolID) == [a, c, b].map(\.toolID))
        let initial = CLIToolPresentation.organization(ordered, contexts: [:])
        precondition(initial.managers.isEmpty && initial.other == ordered)
        let updated = npm("one", "another", update: true)
        precondition(CLIToolPresentation.updatesFirst([b, a, updated]) == [updated, a, b])
        print("CASE sidebar-prefix-order")

        func nvm(_ root: String) -> CLIToolStatus {
            let path = home.appendingPathComponent("\(root)/nvm.sh").path
            return CLIToolStatus(kind: .nvm, path: path, installedVersion: "1", latestVersion: "1",
                channel: nil, state: .upToDate, oneClick: nil, withheld: nil, note: nil,
                detail: .nvm(NvmInstall(path: path, version: "1")))
        }
        let runner = nvm("runner"), second = nvm("second")
        let descriptor = NvmNodeAdapter.descriptor
        let root = home.appendingPathComponent("runner").path
        let item = ManagedItem(descriptor: descriptor, root: root, key: "22", name: "Node 22",
                               installPath: root + "/versions/node/v22.15.0", shape: .line, installed: "22.15.0")
        let node = CLIToolStatus(kind: .managed, path: item.installPath, installedVersion: item.installed,
            latestVersion: item.installed, channel: nil, state: .upToDate, oneClick: nil, withheld: nil,
            note: nil, detail: .managed(item))
        let context = ManagerContext(descriptor: descriptor, roots: [
            ManagedRoot(manager: descriptor.id, path: root,
                        binary: .init(path: runner.path, version: "1", trust: .exempt(reason: "fixture")))
        ])
        let mixed = CLIToolPresentation.organization([second, a, node, runner], contexts: [descriptor.id: context])
        precondition(mixed.managers.count == 1 && mixed.managers[0].statuses == [runner, node])
        precondition(mixed.managers[0].label(home: home.path) == "nvm · ~/runner/nvm.sh")
        precondition(mixed.other == [second, a])
        let refreshed = CLIToolPresentation.organization([a, runner], contexts: [descriptor.id: context])
        precondition(refreshed.managers.isEmpty && refreshed.other == [a, runner])
        print("CASE sidebar-manager-refresh")
    }

    static func checkGoRow(_ app: InstalledApp, runtime: AppRuntime, version: String?, feed: MyGoUpdateConfig) {
        precondition(app.runtime == runtime)
        let expected = runtime == .mygo ? feed : nil
        precondition(app.myGoUpdate == expected && MyGoUpdateConfig.read(bundleAt: app.path) == expected)
        for scan in [false, true] {
            precondition(RuntimeVersion.read(runtime, bundleAt: app.path, scanningBinaries: scan) == version)
        }
    }

    // Keep the old row open while replacing the executable with another build
    // that still carries its module. A mere module lookup would keep its version.
    static func checkGoReplacement(
        _ first: InstalledApp, with next: InstalledApp, scanner: AppScanner,
        runtime: AppRuntime, version: String, feed: MyGoUpdateConfig
    ) throws {
        let relative = "Contents/MacOS/blood"
        let bin = first.path.appendingPathComponent(relative)
        let replacement = next.path.appendingPathComponent(relative)
        let original = bin.appendingPathExtension("original")
        let staged = bin.appendingPathExtension("staged")
        let modules = GoBuildInfo.read(at: bin)!
        precondition(GoBuildInfo.read(at: replacement) == modules)
        let winner: AppRuntime = runtime == .mygo ? .wails : .native
        let newVersion = winner == .wails ? "2.17.8" : nil
        checkGoRow(first, runtime: runtime, version: version, feed: feed)
        try FileManager.default.copyItem(at: bin, to: original)
        try FileManager.default.copyItem(at: replacement, to: staged)
        precondition(rename(staged.path, bin.path) == 0)
        // Exercise the cheap miss before a deep miss can seed the cache.
        for scan in [false, true, false] {
            precondition(RuntimeVersion.read(runtime, bundleAt: first.path, scanningBinaries: scan) == nil)
        }
        precondition(MyGoUpdateConfig.read(bundleAt: first.path) == nil)
        for reader in [scanner, AppScanner(locations: [])] {
            let refreshed = reader.scan(bundlesAt: [first.path])[0]
            precondition(refreshed.bundleID == first.bundleID && refreshed.path == first.path)
            precondition(first.runtime == runtime)
            checkGoRow(refreshed, runtime: winner, version: newVersion, feed: feed)
            precondition(RuntimeVersion.read(runtime, bundleAt: first.path, scanningBinaries: true) == nil)
        }
        precondition(rename(original.path, bin.path) == 0)
        let restored = scanner.scan(bundlesAt: [first.path])[0]
        precondition(restored.bundleID == first.bundleID && restored.path == first.path)
        checkGoRow(restored, runtime: runtime, version: version, feed: feed)
        if winner == .wails {
            for scan in [false, true] {
                precondition(RuntimeVersion.read(.wails, bundleAt: first.path, scanningBinaries: scan) == nil)
            }
        }
    }

    static func checkLinks(_ tag: RuntimeTag, _ names: [String]) {
        let evidence = tag.detailRows(components: []).filter { $0.kind != .interface }
        precondition(evidence.map(\.kind) == (names.isEmpty ? [] : [.linked]))
        if !names.isEmpty {
            precondition(evidence[0].value == ListFormatter.localizedString(byJoining: names))
        }
    }

    static func checkStackLayout(_ native: InstalledApp) {
        precondition(native.runtime == .native && native.linkedFrameworks == [.appKit, .swiftUI, .webKit])
        let tag = RuntimeTag(runtime: .native, frameworks: native.linkedFrameworks, buildSDK: native.buildSDK)
        let rows = tag.detailRows(components: [])
        precondition(rows.map(\.kind) == [.interface, .linked, .sdk])
        precondition(rows[0].value == String(localized: "Native Mac controls with AppKit or SwiftUI.", table: "RuntimeDetails"))
        precondition(rows[1].value == ListFormatter.localizedString(byJoining: ["AppKit", "SwiftUI", "WebKit"]))
        precondition(rows[2].value == "macOS \(native.buildSDK!.version)")
        print("CASE tech-stack-native-links")

        let bare = RuntimeTag(runtime: .java)
        precondition(bare.detailRows(components: []).isEmpty)
        let short = pixels(bare.detailContent(components: [], version: "0.8.0"))
        let long = pixels(bare.detailContent(components: [], version: String(repeating: "0.8.0-beta.", count: 10)))
        precondition(short.pixelsWide == long.pixelsWide && long.pixelsHigh >= short.pixelsHigh)
        precondition(long.pixelsHigh <= short.pixelsHigh + 20 && long.tiffRepresentation != short.tiffRepresentation)
        precondition(pixels(tag.detailContent(components: [])).pixelsHigh > short.pixelsHigh)
        for (runtime, engine) in [(AppRuntime.electron, "Chromium"), (.tauri, "WebView")] {
            let typical = RuntimeTag(runtime: runtime).detailRows(components: [])
            precondition(typical.map(\.kind) == [.interface] && typical[0].value.contains(engine))
        }
        let titleKeys = ["Typical interface", "Linked Apple frameworks", "Bundled components", "Build SDK"]
        let titles = titleKeys.map { Bundle.main.localizedString(forKey: $0, value: nil, table: "RuntimeDetails") }
        let allRows = tag.detailRows(components: [RuntimeComponent(id: "test", name: "Sample")])
        precondition(allRows.map(\.title) == titles)
        let descriptions: [(AppRuntime, String)] = [
            (.electron, "Web content rendered by the bundled Chromium engine."),
            (.tauri, "Web content shown in the system WebView."),
            (.mygo, "Web content in the system WebView or a custom-drawn interface."),
            (.fyne, "Controls drawn by the framework itself."),
            (.blood, "Native desktop interface."),
            (.nsh, "Native AppKit controls or a custom interface drawn by GPUI."),
            (.qt, "Qt can draw controls with Qt Widgets or Qt Quick."),
            (.chromium, "Web content rendered by Chromium."),
            (.catalyst, "Native iOS controls adapted for the Mac with Mac Catalyst."),
            (.iOSApp, "An iPhone or iPad interface running on Apple silicon."),
            (.reactNative, "React Native maps interface elements to native iOS controls on Apple silicon."),
            (.native, "Native Mac controls with AppKit or SwiftUI.")
        ]
        for (runtime, key) in descriptions {
            let rows = RuntimeTag(runtime: runtime).detailRows(components: [])
            let expected = Bundle.main.localizedString(forKey: key, value: nil, table: "RuntimeDetails")
            precondition(rows.first?.kind == .interface && rows.first?.value == expected, key)
        }
        for language in Bundle.main.localizations where language != "en" && language != "Base" {
            let bundle = Bundle(path: Bundle.main.path(forResource: language, ofType: "lproj")!)!
            for key in titleKeys + descriptions.map({ $0.1 }) {
                let text = bundle.localizedString(forKey: key, value: "<missing>", table: "RuntimeDetails")
                precondition(text != "<missing>" && !text.isEmpty, "\(language) / \(key)")
            }
        }
        let chinese = Bundle(path: Bundle.main.path(forResource: "zh-Hans", ofType: "lproj")!)!
        let keys = titleKeys + ["Native AppKit controls or a custom interface drawn by GPUI.", "Native desktop interface."]
        precondition(keys.map { chinese.localizedString(forKey: $0, value: nil, table: "RuntimeDetails") } ==
            ["典型界面技术", "已链接的 Apple 框架", "随包组件", "构建 SDK",
             "可使用 AppKit 原生控件，也可由 GPUI 自行绘制界面。", "原生桌面界面。"])
        print("CASE tech-stack-layout")
    }

    // Like manual-guidance, read only this process's own windows. There is
    // no global event posting or need to grant control of another app.
    struct StackSnapshot {
        var buttons: [String: AXUIElement] = [:]
        var labels: [String] = []

        @MainActor
        static func read() -> Self {
            var result = Self()
            func value(_ node: AXUIElement, _ key: String) -> AnyObject? {
                var output: CFTypeRef?
                guard AXUIElementCopyAttributeValue(node, key as CFString, &output) == .success else { return nil }
                return output
            }
            func visit(_ node: AXUIElement) {
                let role = value(node, kAXRoleAttribute) as? String
                let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute]
                    .compactMap { value(node, $0) as? String }.filter { !$0.isEmpty }
                switch role {
                case kAXButtonRole:
                    for label in labels { result.buttons[label] = node }
                case kAXStaticTextRole, kAXGroupRole:
                    result.labels.append(contentsOf: labels)
                case kAXApplicationRole, kAXMenuBarRole, kAXMenuRole:
                    return
                default: break
                }
                // SwiftUI exposes the popover as a child of the button that opened it.
                for child in value(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child) }
            }
            let own = AXUIElementCreateApplication(getpid())
            for window in value(own, kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(window) }
            return result
        }
    }

    static func checkPopover(_ nsh: InstalledApp, _ native: InstalledApp, _ go: InstalledApp,
                             replacement: InstalledApp, scanner: AppScanner) async throws {
        func tag(_ app: InstalledApp) -> RuntimeTag {
            RuntimeTag(runtime: app.runtime!, bundle: app.path, frameworks: app.linkedFrameworks, buildSDK: app.buildSDK)
        }
        let host = NSHostingView(rootView: tag(nsh))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.center()
        window.orderFrontRegardless()

        func wait(_ message: String, until ready: (StackSnapshot) -> Bool) async throws {
            for _ in 0..<120 {
                let state = StackSnapshot.read()
                if ready(state) { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            fatalError(message)
        }
        func open(_ app: InstalledApp, version: String? = nil, reuse: Bool = false) async throws {
            if !reuse { host.rootView = tag(app) }
            let runtime = app.runtime!
            let label = RuntimeTag.help(runtime)
            try await wait("Previous detail stayed open or mark missing") {
                $0.buttons[label] != nil && !$0.labels.joined().contains(String(localized: "Build SDK", table: "RuntimeDetails"))
            }
            // Let AppKit finish dismissing the previous popover before pressing the mark again.
            try await Task.sleep(for: .milliseconds(350))
            let button = StackSnapshot.read().buttons[label]!
            precondition(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success)
            let components = RuntimeComposition.read(runtime, bundleAt: app.path)
            let rows = tag(app).detailRows(components: components)
            precondition(rows.last?.kind == .sdk)
            try await wait("Missing or stale runtime detail for \(runtime.rawValue)") { snapshot in
                let text = snapshot.labels.joined(separator: "\n")
                guard text.contains(RuntimeTag.displayName(runtime)),
                      rows.allSatisfy({ row in
                          snapshot.labels.contains { $0.contains(row.title) && $0.contains(row.value) }
                      }) else { return false }
                if let version, !text.contains(version) { return false }
                if !components.contains(where: { $0.name == "WKWebView" }) && text.contains("WKWebView") { return false }
                if components.isEmpty && text.contains(String(localized: "Bundled components", table: "RuntimeDetails")) {
                    return false
                }
                return ["0.8.0", "0.8.1"].allSatisfy { $0 == version || !text.contains($0) }
            }
        }
        try await open(nsh)
        try await open(native)
        try await open(go, version: "0.8.0")
        // Dismiss the actual popover, leaving the same button and target in place.
        let popovers = NSApp.windows.filter { $0 !== window && $0.isVisible }
        precondition(popovers.count == 1)
        popovers[0].cancelOperation(nil)
        try await wait("NSGo detail did not close") { !$0.labels.joined().contains("0.8.0") }
        let binary = go.path.appendingPathComponent("Contents/MacOS/blood")
        var bytes = try Data(contentsOf: binary)
        let old = bytes.range(of: Data("v0.8.0".utf8))!
        bytes.replaceSubrange(old, with: "v0.8.1".utf8)
        try bytes.write(to: binary, options: .atomic)
        let updated = scanner.scan(bundlesAt: [go.path])[0]
        precondition(updated.path == go.path && updated.runtime == go.runtime &&
                     updated.linkedFrameworks == go.linkedFrameworks && updated.buildSDK == go.buildSDK)
        try await open(updated, version: "0.8.1", reuse: true)
        try await open(nsh)
        // A second NSH bundle, then a rescan of the original path after replacement.
        try await open(replacement)
        let path = "Contents/MacOS/blood"
        try Data(contentsOf: replacement.path.appendingPathComponent(path))
            .write(to: nsh.path.appendingPathComponent(path), options: .atomic)
        let refreshed = scanner.scan(bundlesAt: [nsh.path])[0]
        precondition(refreshed.runtime == .nsh && refreshed.linkedFrameworks == [.appKit])
        precondition(RuntimeComposition.read(.nsh, bundleAt: refreshed.path).map(\.name) == ["GPUI"])
        try await open(refreshed)
        print("CASE tech-stack-popover-refresh")
    }

    static func checkFrameworkDetails(_ source: InstalledApp, scanner: AppScanner) throws {
        let fm = FileManager.default
        let bundle = source.path.deletingLastPathComponent().appendingPathComponent("PackagedToolkit.app", isDirectory: true)
        try fm.copyItem(at: source.path, to: bundle)
        let contents = bundle.appendingPathComponent("Contents")
        func directory(_ path: String) throws {
            try fm.createDirectory(at: contents.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        func verify(_ reader: AppScanner, _ runtime: AppRuntime, feed: String? = nil) {
            let rows = reader.scan(bundlesAt: [bundle])
            precondition(rows.count == 1 && rows[0].path == bundle)
            let row = rows[0]
            precondition(row.runtime == runtime && row.electronUpdate?.url == feed)
            precondition(row.linkedFrameworks.names == ["AppKit", "WebKit"])
            let tag = RuntimeTag(runtime: row.runtime!, frameworks: row.linkedFrameworks)
            checkLinks(tag, ["AppKit", "WebKit"])
            let empty = RuntimeTag(runtime: runtime)
            precondition(pixels(tag.detailContent(components: [])).pixelsHigh > pixels(empty.detailContent(components: [])).pixelsHigh)
        }
        checkLinks(RuntimeTag(runtime: .native), [])
        verify(scanner, .tauri)
        try directory("Resources/app")
        try Data("{}".utf8).write(to: contents.appendingPathComponent("Resources/app/package.json"))
        verify(scanner, .electron)
        let toolkits: [(AppRuntime, [String])] = [
            (.flutter, ["Frameworks/FlutterMacOS.framework"]),
            (.qt, ["Frameworks/QtWidgets.framework"]),
            (.qt, ["Frameworks/Python.framework", "Frameworks/PyQt6"]),
            (.java, ["jbr"])
        ]
        func checkToolkits(feed: String?) throws {
            for (runtime, paths) in toolkits {
                for path in paths { try directory(path) }
                verify(scanner, runtime, feed: feed)
                verify(AppScanner(locations: []), runtime, feed: feed)
                for path in paths { try fm.removeItem(at: contents.appendingPathComponent(path)) }
            }
        }
        try checkToolkits(feed: nil)
        try fm.removeItem(at: contents.appendingPathComponent("Resources/app/package.json"))
        let feed = "https://example.invalid/releases"
        try Data("provider: generic\nurl: \(feed)\n".utf8)
            .write(to: contents.appendingPathComponent("Resources/app-update.yml"))
        verify(scanner, .electron, feed: feed)
        try checkToolkits(feed: feed)
        print("CASE toolkit-linked-detail")
        try directory("Frameworks/QtWidgets.framework")
        try directory("Frameworks/Electron Framework.framework")
        verify(scanner, .electron, feed: feed)
        try fm.removeItem(at: contents.appendingPathComponent("Frameworks/Electron Framework.framework"))
        verify(scanner, .qt, feed: feed)
        try Data().write(to: contents.appendingPathComponent("Resources/app.asar"))
        verify(scanner, .electron, feed: feed)
        verify(AppScanner(locations: []), .electron, feed: feed)
        print("CASE toolkit-electron-priority")
    }

    static func checkNestedDetails(launcher: InstalledApp, inner: InstalledApp, scanner: AppScanner) throws {
        let fm = FileManager.default
        let outer = launcher.path.deletingLastPathComponent().appendingPathComponent("Wrapper.app", isDirectory: true)
        try fm.copyItem(at: launcher.path, to: outer)
        let gui = outer.appendingPathComponent("Contents/MacOS/Interface.app", isDirectory: true)
        try fm.copyItem(at: inner.path, to: gui)
        try fm.createDirectory(at: gui.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"),
                               withIntermediateDirectories: true)
        precondition(launcher.linkedFrameworks == [.appKit, .webKit] && inner.linkedFrameworks == [.appKit])
        for reader in [scanner, AppScanner(locations: [])] {
            let row = reader.scan(bundlesAt: [outer])[0]
            precondition(row.path == outer && row.runtime == .electron && row.linkedFrameworks == [.appKit])
            let tag = RuntimeTag(runtime: .electron, frameworks: row.linkedFrameworks)
            checkLinks(tag, ["AppKit"])
        }
        print("CASE nested-framework-links")
    }

    // Exercise the flat iOS bundle layout with a known Mach-O link list.
    static func checkWrappedLinks(_ source: InstalledApp, scanner: AppScanner) throws {
        let fm = FileManager.default
        let outer = source.path.deletingLastPathComponent().appendingPathComponent("Phone.app", isDirectory: true)
        let inner = outer.appendingPathComponent("Wrapper/Phone.app", isDirectory: true)
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: outer.appendingPathComponent("WrappedBundle").path,
                                  withDestinationPath: "Wrapper/Phone.app")
        let contents = source.path.appendingPathComponent("Contents")
        try fm.copyItem(at: contents.appendingPathComponent("Info.plist"), to: inner.appendingPathComponent("Info.plist"))
        try fm.copyItem(at: contents.appendingPathComponent("MacOS/blood"), to: inner.appendingPathComponent("blood"))
        func check(_ expected: AppRuntime, names: [String]) {
            for reader in [scanner, AppScanner(locations: [])] {
                let row = reader.scan(bundlesAt: [outer])[0]
                precondition(row.path == outer && row.runtime == expected && row.linkedFrameworks.names == names)
                let tag = RuntimeTag(runtime: expected, frameworks: row.linkedFrameworks)
                checkLinks(tag, names)
            }
        }
        check(.iOSApp, names: ["AppKit", "WebKit"])
        try fm.createDirectory(at: inner.appendingPathComponent("Frameworks/React.framework"), withIntermediateDirectories: true)
        try Data().write(to: inner.appendingPathComponent("main.jsbundle"))
        check(.reactNative, names: ["AppKit", "WebKit"])
        try fm.removeItem(at: inner.appendingPathComponent("blood"))
        check(.reactNative, names: [])
        print("CASE wrapped-framework-links")
    }

    static func exercise(home: URL) async throws {
        checkSidebarTools(home: home)
        let fixtures = Bundle.main.resourceURL!.appendingPathComponent("Fixtures")
        let fm = FileManager.default
        let scanner = AppScanner(locations: [home])
        func sample(_ kind: String, cargo: Bool = false) throws -> InstalledApp {
            let name = kind + (cargo ? "Cargo" : "")
            let app = home.appendingPathComponent(name + ".app")
            let contents = app.appendingPathComponent("Contents")
            let bin = contents.appendingPathComponent("MacOS")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            var info: [String: Any] = ["CFBundleIdentifier": "local.sample." + name,
                        "CFBundleName": name, "CFBundleExecutable": "blood",
                        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0"]
            if cargo {
                info["LSRequiresCarbon"] = true
                info["CSResourcesFileMapped"] = true
            }
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", fixtures.appendingPathComponent(kind + ".tgz").path, "-C", bin.path]
            try tar.run()
            tar.waitUntilExit()
            precondition(tar.terminationStatus == 0)
            if kind.hasPrefix("nsh") {
                let resources = contents.appendingPathComponent("Resources/nsh")
                try fm.createDirectory(at: resources, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: resources.appendingPathComponent("app.json"))
            }
            return scanner.scan(bundlesAt: [app])[0]
        }
        let frameworks: [(AppRuntime, String, String, String)] = [
            (.nsgo, "NSGo", "0.8.0", "n.square.fill"),
            (.fyne, "Fyne", "2.8.5", "f.square.fill"),
            (.gio, "Gio", "0.10.3", "g.square.fill"),
        ]
        for (runtime, name, version, symbol) in frameworks {
            let app = try sample(runtime.rawValue)
            precondition(app.runtime == runtime && app.myGoUpdate == nil)
            precondition(RuntimeVersion.read(runtime, bundleAt: app.path, scanningBinaries: false) == version)
            precondition(RuntimeComposition.read(runtime, bundleAt: app.path).isEmpty)
            precondition(AppFacet.groups[2].contains(.runtime(runtime)) && AppFacet.runtime(runtime).title == name)
            precondition(RuntimeTag.help(runtime).contains(name) && RuntimeTag.clickHelp(runtime).contains(name))
            precondition(RuntimeTag.symbol(runtime) == symbol)
            let image = pixels(RuntimeTag(runtime: runtime, size: 64, interactive: false))
            let ink = (0..<image.pixelsWide).reduce(0) { total, x in
                total + (0..<image.pixelsHigh).filter { image.colorAt(x: x, y: $0)!.alphaComponent > 0.4 }.count
            }
            precondition(ink > 100)
        }
        print("CASE go-framework-badges")

        let helper = try sample("moduleOnly")
        let cross = try sample("cross")
        let both = try sample("both")
        precondition(helper.runtime == .native && both.runtime == .native)
        precondition(cross.runtime == .wails && cross.myGoUpdate == nil)
        precondition(RuntimeVersion.read(.wails, bundleAt: cross.path, scanningBinaries: false) == "2.17.8")
        let owner = try sample("mygoLoop")
        let feed = "https://example.org/app/update-darwin-arm64.json"
        precondition(owner.runtime == .mygo && owner.myGoUpdate?.feed == feed)
        precondition(MyGoUpdateConfig.read(bundleAt: owner.path)?.feed == feed)
        for other in [cross, both, helper] {
            precondition(other.myGoUpdate == nil && MyGoUpdateConfig.read(bundleAt: other.path) == nil)
        }
        for kind in ["fyneOnly", "gioOnly", "nsgoEntry", "fyneEntry", "gioEntry", "noLoop", "dual", "v3Both"] {
            let app = try sample(kind)
            precondition(app.runtime == .native && app.myGoUpdate == nil, kind)
            precondition(MyGoUpdateConfig.read(bundleAt: app.path) == nil, kind)
        }
        for (kind, expected) in [("owned", AppRuntime.nsgo), ("v1", .wails), ("v3", .wails)] {
            let app = try sample(kind)
            precondition(app.runtime == expected && app.myGoUpdate == nil, kind)
            precondition(MyGoUpdateConfig.read(bundleAt: app.path) == nil, kind)
        }
        print("CASE go-loop-conflicts")

        for kind in ["v3Logger", "twoMajors"] {
            let app = try sample(kind)
            precondition(app.runtime == .wails && app.myGoUpdate == nil)
            precondition(MyGoUpdateConfig.read(bundleAt: app.path) == nil)
            let expected = kind == "v3Logger" ? "3.0.0-beta.24" : nil
            for scan in [false, true] {
                precondition(RuntimeVersion.read(.wails, bundleAt: app.path, scanningBinaries: scan) == expected)
            }
        }
        print("CASE wails-entry-version")

        let config = owner.myGoUpdate!
        for kind in ["v2Direct", "v2DirectBoth"] {
            let app = try sample(kind)
            BloodAcceptance.checkEmbeddedFeed(in: app.path, config: config)
            let direct = kind == "v2Direct"
            checkGoRow(app, runtime: direct ? .wails : .native, version: direct ? "2.17.8" : nil, feed: config)
            for scan in [false, true] {
                precondition(RuntimeVersion.read(.mygo, bundleAt: app.path, scanningBinaries: scan) == nil)
                if !direct {
                    precondition(RuntimeVersion.read(.wails, bundleAt: app.path, scanningBinaries: scan) == nil)
                }
            }
        }
        print("CASE wails-direct-entry")

        let replacements: [(String, String, AppRuntime, String)] = [
            ("nsgo", "moduleOnly", .nsgo, "0.8.0"),
            ("fyne", "fyneOnly", .fyne, "2.8.5"),
            ("gio", "gioOnly", .gio, "0.10.3"),
            ("mygoLoop", "cross", .mygo, "0.11.1"),
            ("v3", "v3Both", .wails, "3.0.0-beta.24"),
        ]
        for (kind, other, runtime, version) in replacements {
            try checkGoReplacement(sample(kind), with: sample(other), scanner: scanner,
                                   runtime: runtime, version: version, feed: config)
        }
        print("CASE go-stale-detail")

        let dual = try sample("dual")
        try BloodAcceptance.goReplacement(home: home, first: both.path, second: dual.path, owner: owner.path)
        print("CASE go-image-replacement")

        let collision = try sample("collision")
        let rust = try sample("rust"), painter = try sample("painter")
        let pure = try sample("gpuiOnly")
        let seam = try sample("seam"), pathOnly = try sample("pathOnly")
        let docOnly = try sample("docOnly"), conflict = try sample("conflict")
        precondition(seam.runtime == .gpui && pathOnly.runtime == .native)
        let wrongImpl = try sample("wrongImpl")
        precondition(wrongImpl.runtime == .native)
        precondition(docOnly.runtime == .native && conflict.runtime == nil)
        // The signed scanner and the on-demand detector must resolve the same
        // entry, with and without chained rebases and with both crates present.
        for (kind, expected) in [
            ("rust", AppRuntime.gpui), ("seam", .gpui), ("mixed", .egui), ("oldData", .egui),
            ("docOnly", .native),
            ("badAddress", .native), ("badLength", .native), ("badColumn", .native),
            ("badLine", .native), ("duplicate", .native)
        ] {
            let candidate = try sample(kind)
            let direct = AppRuntimeDetector.detect(
                bundleAt: candidate.path, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "blood"])
            precondition(candidate.runtime == expected && direct == expected, kind)
        }
        print("CASE rust-compiler-locations")
        func checkRust(_ kind: String, _ expected: AppRuntime, cargo: Bool = false) throws {
            let candidate = try sample(kind, cargo: cargo)
            let plist = try Data(contentsOf: candidate.path.appendingPathComponent("Contents/Info.plist"))
            let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as! [String: Any]
            let direct = AppRuntimeDetector.detect(bundleAt: candidate.path, isiOSAppOnMac: false, infoPlist: info)
            precondition(candidate.runtime == expected && direct == expected, "\(kind) cargo=\(cargo)")
        }
        try checkRust("gpuiOnly", .gpui)
        try checkRust("foreignRecords", .native)
        try checkRust("eguiDecoy", .egui)
        for kind in ["fakeCore", "fakeBackend", "fakePlatform", "fakeNSHCore",
                     "noKit", "tauriOnly", "backendOnly", "plainPair"] {
            try checkRust(kind, .native)
        }
        print("CASE rust-location-ownership")

        for cargo in [false, true] {
            try checkRust("corePair", .tauri, cargo: cargo)
            for kind in ["tauriDocs", "tauriAssigned", "tauriLinks"] {
                try checkRust(kind, .native, cargo: cargo)
            }
            try checkRust("gpuiLinks", .gpui, cargo: cargo)
        }
        try checkRust("nsh", .nsh)
        try checkRust("nshDocs", .native)
        try checkRust("standaloneDocs", .native)
        print("CASE rust-documentation-links")
        // Legacy packaging can omit the Wry backend. Confirm the cargo
        // version and actual core records. A failed backend must never
        // fall through to the legacy branch.
        try checkRust("tauriOnly", .tauri, cargo: true)
        for kind in ["fakeCore", "fakeBackend", "noKit", "noTauriVersion"] {
            try checkRust(kind, .native, cargo: true)
        }
        print("CASE rust-legacy-tauri")

        // Two valid backend paths nested under another crate's src/
        // cannot count a second time as core records.
        for cargo in [false, true] {
            try checkRust("vendored", .native, cargo: cargo)
            try checkRust("vendoredForeign", .native, cargo: cargo)
            try checkRust("vendoredPair", .tauri, cargo: cargo)
        }
        try checkRust("unownedVersion", .native, cargo: true)
        print("CASE rust-vendored-paths")
        for cargo in [false, true] {
            let app = try sample("vendoredDocs", cargo: cargo)
            precondition(app.runtime == .tauri)
            for scan in [true, false] {
                precondition(RuntimeVersion.read(.tauri, bundleAt: app.path, scanningBinaries: scan) == nil)
            }
        }
        print("CASE tauri-core-version")
        let groups: [(String, AppRuntime, String?)] = [
            ("tauriSplit", .native, nil), ("tauriTwoPairs", .tauri, nil),
            ("tauriNewPair", .tauri, "2.13.1"), ("tauriOldPair", .tauri, "1.6.7"),
        ]
        for cargo in [false, true] {
            for (kind, expected, version) in groups {
                let app = try sample(kind, cargo: cargo)
                precondition(app.runtime == expected, kind)
                BloodAcceptance.checkTauriGroups(bundle: app.path, expected: expected, version: version)
                let refreshed = scanner.scan(bundlesAt: [app.path])[0]
                precondition(refreshed.runtime == expected, kind)
                precondition(RuntimeVersion.read(.tauri, bundleAt: app.path, scanningBinaries: false) == version)
            }
        }
        print("CASE tauri-registry-groups")
        // These two unwrapped WebKit apps have the same four crate markers.
        // Only the first has a complete standalone NSH runner in the later window.
        try checkRust("tauriBeforeNSH", .nsh)
        try checkRust("tauriBeforePartialNSH", .tauri)
        print("CASE tauri-late-nsh")
        try checkRust("alias", .native)
        try checkRust("gpuiOnly", .gpui)
        print("CASE rust-source-alias")

        // Replace the image after the initial string-table read but
        // before opening the descriptor for the compiler records.
        func replaceAfterPrefilter(_ before: String, _ after: String, cargo: Bool, expected: AppRuntime?) throws {
            let app = try sample(before, cargo: cargo)
            let other = try sample(after, cargo: cargo)
            precondition(app.runtime == .native && other.runtime == expected)
            let copy = home.appendingPathComponent(UUID().uuidString + ".app")
            try fm.copyItem(at: app.path, to: copy)
            let file = "Contents/MacOS/blood"
            let target = copy.appendingPathComponent(file)
            let staged = home.appendingPathComponent(UUID().uuidString)
            try fm.copyItem(at: other.path.appendingPathComponent(file), to: staged)
            let data = try Data(contentsOf: copy.appendingPathComponent("Contents/Info.plist"))
            let info = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            var swapped = false
            let during = AppRuntimeDetector.read(bundleAt: copy, isiOSAppOnMac: false,
                infoPlist: info, cstrings: { url in
                    let strings = AppRuntimeDetector.cstrings(at: url)
                    if !swapped {
                        precondition(strings != nil && rename(staged.path, target.path) == 0)
                        swapped = true
                    }
                    return strings
                })
            precondition(swapped && during.runtime == nil && during.binary == nil)
            let rescan = scanner.scan(bundlesAt: [copy])
            precondition(rescan.count == 1 && rescan[0].runtime == expected)
            precondition(AppRuntimeDetector.detect(
                bundleAt: copy, isiOSAppOnMac: false, infoPlist: info) == expected)
        }
        try replaceAfterPrefilter("pathOnly", "conflict", cargo: false, expected: nil)
        try replaceAfterPrefilter("noTauriVersion", "fakeBackend", cargo: true, expected: .native)
        print("CASE rust-prefilter-replacement")
        try replaceAfterPrefilter("noWebKitMixed", "webKitMixed", cargo: false, expected: .tauri)
        print("CASE rust-linkage-replacement")

        // Keep both the file length and the timestamp constant while
        // replacing the only registry versions with workspace paths.
        let legacy = try sample("tauriOnly", cargo: true)
        let legacyBinary = legacy.path.appendingPathComponent("Contents/MacOS/blood")
        let original = try Data(contentsOf: legacyBinary)
        var unversioned = original
        while let range = unversioned.range(of: Data("tauri-2.13.1".utf8)) {
            unversioned.replaceSubrange(range, with: "vendor/tauri".utf8)
        }
        precondition(unversioned != original && unversioned.count == original.count)
        let legacyInfo: [String: Any] = ["CFBundleExecutable": "blood", "LSRequiresCarbon": true,
                                          "CSResourcesFileMapped": true]
        for (data, version) in [(original, "2.13.1" as String?), (unversioned, nil), (original, "2.13.1")] {
            try data.write(to: legacyBinary, options: .atomic)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                 ofItemAtPath: legacyBinary.path)
            let expected: AppRuntime = version == nil ? .native : .tauri
            precondition(scanner.scan(bundlesAt: [legacy.path]).first?.runtime == expected)
            precondition(AppRuntimeDetector.detect(
                bundleAt: legacy.path, isiOSAppOnMac: false, infoPlist: legacyInfo) == expected)
            precondition(RuntimeVersion.read(.tauri, bundleAt: legacy.path, scanningBinaries: true) == version)
        }
        print("CASE rust-version-replacement")
        let workspace = try sample("noTauriVersion", cargo: true)
        try BloodAcceptance.tauriReplacement(home: home, registry: legacy.path, workspace: workspace.path)
        print("CASE tauri-version-descriptor")
        let mixedEntry = try sample("tauriMixed", cargo: true)
        precondition(mixedEntry.runtime == .tauri)
        try BloodAcceptance.tauriRestoredPath(home: home, mixed: mixedEntry.path, replacement: workspace.path)
        print("CASE tauri-restored-path")
        try BloodAcceptance.tauriCacheUpgrade(home: home)
        print("CASE tauri-cache-generation")

        // Neither image is a framework on its own. Return the real constants
        // of the first image as its path changes to the second image.
        for replacement in [pathOnly, wrongImpl] {
            let copy = home.appendingPathComponent(UUID().uuidString + ".app")
            let staged = home.appendingPathComponent(UUID().uuidString)
            let executable = "Contents/MacOS/blood"
            let destination = copy.appendingPathComponent(executable)
            try fm.copyItem(at: docOnly.path, to: copy)
            try fm.copyItem(at: replacement.path.appendingPathComponent(executable), to: staged)
            func read(_ constants: AppRuntimeDetector.ConstantReader? = nil) -> AppRuntime? {
                AppRuntimeDetector.read(bundleAt: copy, isiOSAppOnMac: false,
                    infoPlist: ["CFBundleExecutable": "blood"], constants: constants).runtime
            }
            precondition(read() == .native && scanner.scan(bundlesAt: [copy]).first?.runtime == .native)
            var original: Data?
            let during = read { url in
                if let original { return original }
                let bytes = AppRuntimeDetector.constants(at: url)
                precondition(bytes != nil)
                let status = rename(staged.path, destination.path)
                precondition(status == 0)
                original = bytes
                return bytes
            }
            // Neither old nor new evidence may be published for a changed path.
            precondition(original != nil && during == nil)
            precondition(read() == .native && scanner.scan(bundlesAt: [copy]).first?.runtime == .native)
        }
        // A previous positive proof must also expire at an unchanged URL
        // if a replacement retains the crate strings and modification date.
        let cached = try sample("gpuiOnly")
        let binary = cached.path.appendingPathComponent("Contents/MacOS/blood")
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
        let good = try Data(contentsOf: binary)
        let missing = try Data(contentsOf: pathOnly.path.appendingPathComponent("Contents/MacOS/blood"))
        for (bytes, runtime) in [(good, AppRuntime.gpui), (missing, .native), (good, .gpui)] {
            try bytes.write(to: binary, options: .atomic)
            try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
            precondition(scanner.scan(bundlesAt: [cached.path]).first?.runtime == runtime)
            precondition(AppRuntimeDetector.detect(bundleAt: cached.path, isiOSAppOnMac: false,
                infoPlist: ["CFBundleExecutable": "blood"]) == runtime)
        }
        print("CASE rust-atomic-replacement")
        for (kind, expected) in [("standaloneNSH", AppRuntime.nsh), ("noAssertion", .native)] {
            let candidate = try sample(kind)
            precondition(!fm.fileExists(atPath: candidate.path.appendingPathComponent("Contents/Resources/nsh/app.json").path))
            let direct = AppRuntimeDetector.detect(
                bundleAt: candidate.path, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "blood"])
            precondition(candidate.runtime == expected && direct == expected, kind)
        }
        print("CASE nsh-standalone")
        let custom = try sample("custom"), wry = try sample("wry")
        try checkFrameworkDetails(custom, scanner: scanner)
        try checkWrappedLinks(custom, scanner: scanner)
        precondition(collision.runtime == .native && wry.runtime == .native && custom.runtime == .tauri)
        precondition(rust.runtime == .gpui && pure.runtime == .gpui && painter.runtime == .egui)
        precondition(RuntimeTag.help(.native).contains("AppKit") && RuntimeTag.help(.native).contains("SwiftUI"))
        let help = RuntimeTag.help(.gpui)
        precondition(help.contains("GPUI") && help.contains("Zed"))
        precondition(!help.replacingOccurrences(of: "GPUI", with: "").contains("GPU"))
        let key = "Built with GPUI — the Rust UI framework used by Zed."
        for language in ["de", "es", "fr", "it", "ja", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
            let bundle = Bundle(path: Bundle.main.path(forResource: language, ofType: "lproj")!)!
            let localized = bundle.localizedString(forKey: key, value: nil, table: nil)
            precondition(localized != key && localized.contains("GPUI") && localized.contains("Zed"), language)
            precondition(!localized.replacingOccurrences(of: "GPUI", with: "").contains("GPU"), language)
        }
        let corePair = try sample("corePair")
        precondition(corePair.runtime == .tauri)
        for kind in ["noKit", "tauriOnly", "backendOnly", "plainPair"] {
            let incomplete = try sample(kind)
            precondition(incomplete.runtime == .native, kind)
        }
        for (kind, runtime, components) in [
            ("nshWeb", AppRuntime.nsh, ["GPUI", "WKWebView"]),
            ("nshLocal", .nsh, ["GPUI"]),
            ("wgpu", .egui, ["wgpu"]),
            ("unsupported", .egui, []),
        ] {
            let app = try sample(kind)
            precondition(app.runtime == runtime, kind)
            let shipped = RuntimeComposition.read(runtime, bundleAt: app.path)
            precondition(shipped.map(\.name) == components, kind)
            if kind == "nshWeb" {
                let tag = RuntimeTag(runtime: runtime, frameworks: app.linkedFrameworks)
                let links = ListFormatter.localizedString(byJoining: ["AppKit", "WebKit"])
                let ships = ListFormatter.localizedString(byJoining: ["GPUI", "WKWebView"])
                let rows = tag.detailRows(components: shipped)
                precondition(rows.map(\.kind) == [.interface, .linked, .bundled])
                precondition(rows[0].value.contains("AppKit") && rows[0].value.contains("GPUI"))
                precondition(rows[1].value == links && rows[2].value == ships)
                let combined = pixels(tag.detailContent(components: shipped))
                precondition(combined.pixelsHigh > pixels(tag.detailContent(components: [])).pixelsHigh)
                print("CASE linked-and-shipped")
                let nativeWeb = try sample("nativeWeb")
                checkStackLayout(nativeWeb)
                try await checkPopover(app, nativeWeb, sample("nsgo"),
                                       replacement: sample("nshLocal"), scanner: scanner)
            }
        }
        precondition(RuntimeComposition.read(.gpui, bundleAt: rust.path).map(\.name) == ["WKWebView"])
        precondition(RuntimeComposition.read(.gpui, bundleAt: pure.path).isEmpty)
        precondition(RuntimeComposition.read(.egui, bundleAt: painter.path).map(\.name) == ["glow"])
        print("CASE rust-path-collisions")

        // Replace the executable at a stable URL, then scan through both the
        // existing scanner and a fresh one. The original immutable row keeps its label.
        let first = try sample("nsgo")
        let bin = first.path.appendingPathComponent("Contents/MacOS/blood")
        try Data(contentsOf: cross.path.appendingPathComponent("Contents/MacOS/blood")).write(to: bin, options: .atomic)
        for reader in [scanner, AppScanner(locations: [home])] {
            let refreshed = reader.scan(bundlesAt: [first.path])[0]
            precondition(first.runtime == .nsgo && refreshed.runtime == .wails)
            precondition(first.bundleID == refreshed.bundleID && refreshed.myGoUpdate == nil)
            precondition(RuntimeTag.displayName(refreshed.runtime!) == "Wails")
            precondition(RuntimeVersion.read(.nsgo, bundleAt: refreshed.path, scanningBinaries: false) == nil)
        }
        print("CASE framework-rescan")

        let blood = try sample("new")
        precondition(blood.runtime == .blood)
        precondition(RuntimeVersion.read(.blood, bundleAt: blood.path, scanningBinaries: true) == nil)
        precondition(RuntimeComposition.read(.blood, bundleAt: blood.path).isEmpty)
        print("CASE native-ui")
        let native = try sample("native")
        try checkNestedDetails(launcher: custom, inner: native, scanner: scanner)
        let partial = try sample("partial")
        precondition(native.runtime == .native && partial.runtime == .native)
        precondition(CLIRuntimeDetector.read(path: partial.path.appendingPathComponent("Contents/MacOS/blood").path) == nil)
        print("CASE native-neighbors")

        let drop = pixels(RuntimeTag(runtime: blood.runtime!, size: 64, interactive: false))
        precondition(RuntimeTag.displayName(.blood) == "Blood" && RuntimeTag.symbol(.blood) == "drop.fill")
        precondition(RuntimeTag.help(.blood).contains("Blood") && RuntimeTag.tint(.blood) == .red)
        precondition(redPixels(drop) > 100)
        print("CASE badge-artwork")
        let nsh = try sample("nsh")
        precondition(nsh.runtime == .nsh && RuntimeTag.displayName(.nsh) == "NSH")
        let mark = pixels(RuntimeTag(runtime: nsh.runtime!, size: 64, interactive: false))
        // The old inset arch began at x=10 and y=7 on a 64 pt canvas.
        // The revised stroke covers x=5 and y=3, with an open gap around the dot.
        precondition(mark.pixelsWide == 64 && mark.pixelsHigh == 64)
        for (x, y) in [(5, 37), (58, 37), (32, 3), (32, 41)] {
            let color = mark.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            precondition(color.alphaComponent > 0.4 && color.greenComponent > color.redComponent)
        }
        for (x, y) in [(1, 37), (32, 25), (21, 41), (32, 53)] {
            precondition(mark.colorAt(x: x, y: y)!.alphaComponent < 0.1)
        }
        print("CASE nsh-mark")

        let row = try await BloodAcceptance.run(home: home, fixtures: fixtures)
        precondition(CLIToolPresentation.title(of: row, home: home.path) == "~/.blood/bin/blood")
        precondition(row.kind.displayName == "Blood" && CLIToolWording.vendor(of: row.kind) == "Anomaly")
        precondition(redPixels(pixels(CLIToolIcon(kind: row.kind, size: 64))) > 50)
        print("CASE stable-offer")
        await CLIRuntimeStore.shared.load(row.path)
        let reading = CLIRuntimeStore.shared.reading(row.path)!
        precondition(reading.runtime == .blood && reading.evidence == .bloodRuntime)
        precondition(CLIRuntimeTag.help(reading).contains("Blood") && CLIRuntimeTag.tint(.blood) == .red)
        precondition(redPixels(pixels(CLIRuntimeTag(reading: reading, interactive: false))) > 5)
        print("CASE cli-runtime")
    }

    static func pixels(_ view: some View) -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: renderer.cgImage!)
    }

    static func redPixels(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                if c.alphaComponent > 0.3 && c.redComponent > c.greenComponent + 0.2 { count += 1 }
            }
        }
        return count
    }
}
