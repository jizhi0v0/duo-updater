import AppKit
import SwiftUI
import CryptoKit
import DuoUpdaterCore

/// The packaged images come from DesktopFixture.c and DesktopLoader.S. Scan them with the same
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
        let scanner = AppScanner(locations: [home], toolbox: ToolboxInventory(managedPaths: []),
                                 testflight: TestFlightInventory(macRows: [], accessible: false))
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

        let binding = home.appendingPathComponent("Binding.app")
        try install(binding, "WrongOrdinal")
        try put(binding, "Frameworks/libUnrelated.dylib", Data(contentsOf: images.appendingPathComponent("libUnrelated.dylib")))
        func entry(_ app: URL, _ file: String) throws {
            try put(app, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent(file)))
        }
        func engine(_ app: URL, _ runtime: AppRuntime, _ expected: String?) {
            precondition(scan(app).runtime == (expected == nil ? .native : runtime))
            precondition(version(runtime, app) == expected)
        }
        engine(binding, .electron, nil)
        try put(binding, "Private" + enginePath, Data(contentsOf: images.appendingPathComponent("Replacement.dylib")))
        for (image, expected) in [("Private", "42.10.2"), ("ElectronMain", "41.4.1"), ("Private", "42.10.2")] {
            try entry(binding, image)
            engine(binding, .electron, expected)
        }
        print("CASE desktop-entry-binding")
        let versioned = home.appendingPathComponent("Versioned.app")
        try install(versioned, "Versioned")
        try fm.removeItem(at: versioned.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"))
        engine(versioned, .electron, nil)
        try put(versioned, "Frameworks/Electron Framework.framework/Versions/A/Electron Framework",
                Data(contentsOf: images.appendingPathComponent("Versioned.dylib")))
        engine(versioned, .electron, "43.2.1")
        print("CASE desktop-versioned-image")

        let desktop = home.appendingPathComponent("Entry.app")
        try install(desktop, "ElectronMain", id: "local.sample.desktop")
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

        let packed = home.appendingPathComponent("Packed.app")
        try install(packed, "ElectronMain")
        try DesktopArchiveProbe.run(app: packed, scan: scan)

        for (prefix, name) in [("Chrome", "Browser Framework"), ("Cef", "Chromium Embedded Framework")] {
            let loader = home.appendingPathComponent(prefix + "Loader.app")
            try install(loader, "ChromeMain", engine: name)
            try put(loader, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent(prefix + "Reference")))
            precondition(scan(loader).runtime == .native && version(.chromium, loader) == nil)
            if prefix == "Cef" {
                try entry(loader, "CefNotes")
                engine(loader, .chromium, nil)
                try entry(loader, "CefWrong")
                engine(loader, .chromium, nil)
                try entry(loader, "CefSplit")
                engine(loader, .chromium, "152.0.7977.65")
            }
            try put(loader, "MacOS/Entry", Data(contentsOf: images.appendingPathComponent(prefix + "Loader")))
            precondition(scan(loader).runtime == .chromium && version(.chromium, loader) == "152.0.7977.65")
        }
        print("CASE desktop-dynamic-ownership")

        let domain = "com.duoupdater.acceptance.loaders." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        let feed = Data(("provider: generic\nurl: " + outerFeed).utf8)
        func checkLoader(_ app: URL, _ launcher: String, expected: AppRuntime? = .native,
                         chromiumVersion: String = "154.0.8500.21", electronVersion: String = "41.4.1") throws {
            try entry(app, launcher)
            checkInstalledLoader(app, launcher, expected, chromiumVersion, electronVersion)
        }
        func checkInstalledLoader(_ app: URL, _ launcher: String, _ expected: AppRuntime?,
                                  _ chromiumVersion: String? = "154.0.8500.21", _ electronVersion: String = "41.4.1") {
            let installed = scan(app)
            precondition(installed.runtime == expected && installed.linkedFrameworks.contains(.appKit) == (expected != nil), launcher)
            precondition(installed.electronUpdate?.url == outerFeed && installed.myGoUpdate == nil, launcher)
            let title = switch expected {
            case .electron: "Electron"
            case .chromium: "Chromium"
            case nil: String(localized: "Unknown")
            default: String(localized: "Native")
            }
            precondition(AppFacet.runtime(installed.runtime).title == title, launcher)
            let row = UpdateResult(app: installed, remote: nil, status: .upToDate)
            for runtime: AppRuntime? in [.native, .electron, .chromium, nil] {
                let ids = model.matchingApps([row], using: [.runtime(runtime)]).map(\.id)
                precondition(ids == (runtime == expected ? [app.path] : []), launcher)
            }
            precondition(version(.electron, app) == (expected == .electron ? electronVersion : nil), launcher)
            precondition(version(.chromium, app) == (expected == .chromium ? chromiumVersion : nil), launcher)
        }

        let noisyChrome = home.appendingPathComponent("NoisyChrome.app")
        try install(noisyChrome, "ChromeMain", engine: "Browser Framework")
        try entry(noisyChrome, "NoisyChrome")
        engine(noisyChrome, .chromium, "152.0.7977.65")
        precondition(version(.electron, noisyChrome) == nil)
        // A successful first lookup never asks for ChromeMain, even
        // when the JavaScript application needed by Electron is absent.
        try entry(noisyChrome, "DualLookup")
        engine(noisyChrome, .electron, nil)
        precondition(version(.chromium, noisyChrome) == nil)
        try entry(noisyChrome, "BothQueries")
        engine(noisyChrome, .chromium, "152.0.7977.65")
        precondition(version(.electron, noisyChrome) == nil)
        // A diagnostic mention cannot compete with the actual ChromeMain lookup.
        try entry(noisyChrome, "NoisyChrome")
        try put(noisyChrome, "Resources/app/package.json", Data(#"{"main":"index.js"}"#.utf8))
        try put(noisyChrome, "Resources/app/index.js", Data("require('electron')".utf8))
        engine(noisyChrome, .chromium, "152.0.7977.65")
        precondition(version(.electron, noisyChrome) == nil)
        try entry(renamed, "NoisyElectron")
        engine(renamed, .electron, "41.4.1")
        precondition(version(.chromium, renamed) == nil)

        // Both payloads and definitions are present. Only the launcher changes.
        try entry(noisyChrome, "LinkedChrome")
        engine(noisyChrome, .chromium, "152.0.7977.65")
        precondition(version(.electron, noisyChrome) == nil)
        print("CASE desktop-linked-precedence")

        let plugin = "Frameworks/Renamed.framework/Renamed"
        let definingPlugin = try Data(contentsOf: images.appendingPathComponent("NotesEntry.dylib"))
        try put(noisyChrome, plugin, definingPlugin)
        try put(noisyChrome, "Resources/app-update.yml", feed)
        try checkLoader(noisyChrome, "TwoEngines")
        try entry(noisyChrome, "LinkedChrome")
        engine(noisyChrome, .chromium, "152.0.7977.65")
        try checkLoader(noisyChrome, "TwoEngines")
        try fm.removeItem(at: noisyChrome.appendingPathComponent("Contents/Frameworks/Renamed.framework"))
        try fm.removeItem(at: noisyChrome.appendingPathComponent("Contents/Resources/app-update.yml"))
        print("CASE desktop-linked-dynamic-conflict")

        let browserImage = "Frameworks/Browser Framework.framework/Browser Framework"
        try entry(noisyChrome, "DualLookup")
        engine(noisyChrome, .electron, "41.4.1")
        precondition(version(.chromium, noisyChrome) == nil)
        try put(noisyChrome, browserImage, Data(contentsOf: images.appendingPathComponent("ChromeOnly.dylib")))
        engine(noisyChrome, .chromium, "154.0.8500.21")
        precondition(version(.electron, noisyChrome) == nil)
        try put(noisyChrome, browserImage, Data(contentsOf: images.appendingPathComponent("Browser Framework.dylib")))
        try entry(noisyChrome, "BothQueries")
        engine(noisyChrome, .electron, nil)
        precondition(version(.chromium, noisyChrome) == nil)
        try fm.removeItem(at: noisyChrome.appendingPathComponent("Contents/Frameworks/Browser Framework.framework/Resources"))
        engine(noisyChrome, .electron, "41.4.1")
        precondition(version(.chromium, noisyChrome) == nil)
        print("CASE desktop-dynamic-dual-entry")

        // The host mentions Electron and ships a valid JS package, but
        // the plugin at its dynamic path defines only ShowNotes.
        let notes = home.appendingPathComponent("Notes.app")
        try install(notes, "Notes", engine: "Renamed")
        try put(notes, "Frameworks/Renamed.framework/Renamed", Data(contentsOf: images.appendingPathComponent("Notes.dylib")))
        engine(notes, .electron, nil)
        precondition(version(.chromium, notes) == nil)
        try entry(notes, "DYNAMIC")
        engine(notes, .electron, nil)
        try put(notes, "Frameworks/Renamed.framework/Renamed", Data(contentsOf: images.appendingPathComponent("Renamed.dylib")))
        engine(notes, .electron, "41.4.1")
        print("CASE desktop-dynamic-definition")

        try entry(notes, "NotesElectron")
        try put(notes, "Frameworks/libUnrelated.dylib", Data(contentsOf: images.appendingPathComponent("libUnrelated.dylib")))
        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("NotesImport.dylib")))
        engine(notes, .electron, nil)
        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("NotesEntry.dylib")))
        engine(notes, .electron, "41.4.1")
        print("CASE desktop-dynamic-import")

        // Both libraries and the valid JS application stay fixed. The two
        // launchers exchange only the handles passed to the same lookups.
        try put(notes, "Frameworks/libUnrelated.dylib", Data(contentsOf: images.appendingPathComponent("ShowNotes.dylib")))
        try put(notes, "Resources/app-update.yml", feed)
        try checkLoader(notes, "OtherHandle")
        try checkLoader(notes, "NamedHandle", expected: .electron)
        try checkLoader(notes, "OtherHandle")
        try checkLoader(notes, "DebugOtherHandle")
        try checkLoader(notes, "DebugNamedHandle", expected: .electron)
        print("CASE desktop-lookup-handle")

        // Keep the printed framework path, definitions, JS and feed fixed.
        try checkLoader(notes, "ResolvedOther")
        try checkLoader(notes, "ResolvedEntry", expected: .electron)
        try checkLoader(notes, "PositionOther")
        try checkLoader(notes, "PositionEntry", expected: .electron)
        try checkLoader(notes, "StringOther")
        try checkLoader(notes, "StringLayout")
        print("CASE desktop-computed-target")
        try checkLoader(notes, "SpillOverwrite")
        try checkLoader(notes, "SpillAdjacent", expected: .electron)
        print("CASE desktop-spill-alias")

        try checkLoader(notes, "SystemOnly")
        try checkLoader(notes, "NotesElectron", expected: .electron)
        try checkLoader(notes, "CopiedSystem")
        try checkLoader(notes, "CopiedPlugin", expected: .electron)
        print("CASE desktop-system-only")
        try put(notes, "Frameworks/libCommands.dylib", Data(contentsOf: images.appendingPathComponent("libCommands.dylib")))
        try checkLoader(notes, "LocalSymbols")
        try checkLoader(notes, "NotesElectron", expected: .electron)
        try fm.removeItem(at: notes.appendingPathComponent("Contents/Frameworks/libCommands.dylib"))
        try fm.removeItem(at: notes.appendingPathComponent("Contents/Resources/app-update.yml"))
        try put(notes, "Frameworks/libUnrelated.dylib", Data(contentsOf: images.appendingPathComponent("libUnrelated.dylib")))
        print("CASE desktop-loader-import-owner")

        // Same defining plugin, but this launcher only looks up ShowNotes.
        try entry(notes, "Notes")
        engine(notes, .electron, nil)
        precondition(version(.chromium, notes) == nil)
        print("CASE desktop-notes-lookup")

        // Renamed defines ElectronMain and its path is printed. Only Notes
        // is opened. Change its definitions while keeping both paths present.
        try entry(notes, "NotesPath")
        let active = "Frameworks/Notes.framework/Notes"
        try put(notes, active, Data(contentsOf: images.appendingPathComponent("Notes.dylib")))
        engine(notes, .electron, nil)
        try put(notes, active, Data(contentsOf: images.appendingPathComponent("Replacement.dylib")))
        engine(notes, .electron, "42.10.2")
        try entry(notes, "Computed")
        engine(notes, .electron, "41.4.1")
        print("CASE desktop-lookup-path")

        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("IntelNotes.dylib")))
        try entry(notes, "IntelNotes")
        engine(notes, .electron, nil)
        try entry(notes, "IntelElectron")
        engine(notes, .electron, "41.4.1")
        try put(notes, "Frameworks/libUnrelated.dylib", Data(contentsOf: images.appendingPathComponent("IntelShowNotes.dylib")))
        try put(notes, "Resources/app-update.yml", feed)
        try checkLoader(notes, "IntelOtherHandle")
        try checkLoader(notes, "IntelNamedHandle", expected: .electron)
        print("CASE desktop-intel-lookup")

        // ShowNotes wins until the first lookup fails. Change the lookup
        // name, then remove only that export from the same framework.
        for (prefix, both) in [("", "NotesEntry.dylib"), ("Intel", "IntelNotes.dylib")] {
            try put(notes, plugin, Data(contentsOf: images.appendingPathComponent(both)))
            try checkLoader(notes, prefix + "NotesFirst")
            try checkLoader(notes, prefix + "MissingFirst", expected: .electron)
            try put(notes, plugin, Data(contentsOf: images.appendingPathComponent(prefix + "WithoutNotes.dylib")))
            try checkLoader(notes, prefix + "NotesFirst", expected: .electron)
        }
        print("CASE desktop-fallback-reachable")

        // Keep the launcher and the engine (including ShowNotes) fixed.
        // Only the export on the separately queried plugin changes.
        let unrelated = "Frameworks/libUnrelated.dylib"
        for (prefix, both) in [("", "NotesEntry.dylib"), ("Intel", "IntelNotes.dylib")] {
            try put(notes, plugin, Data(contentsOf: images.appendingPathComponent(both)))
            // The same fallback can be inline or in a function before main.
            let entries = prefix.isEmpty ? ["PluginFirst", "LazyOpen", "FrontHelper"] : ["IntelPluginFirst"]
            for launcher in entries {
                try entry(notes, launcher)
                for name in ["ShowNotes", "OtherPlugin", "ShowNotes"] {
                    try put(notes, unrelated, Data(contentsOf: images.appendingPathComponent(prefix + name + ".dylib")))
                    checkInstalledLoader(notes, launcher, name == "ShowNotes" ? .native : .electron)
                }
            }
            if !prefix.isEmpty { try checkLoader(notes, "IntelLazyOpen") }
            try checkLoader(notes, prefix + "LazyOpenBare", expected: nil)
            try checkLoader(notes, prefix + "UnknownTest")
            try checkLoader(notes, prefix + "UnknownTestBare", expected: nil)
        }
        print("CASE desktop-plugin-predicate")

        // Intel exports both names. ARM only exports ElectronMain. Switch
        // launchers without touching the universal framework or its cache key.
        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("UniversalNotes.dylib")))
        try checkLoader(notes, "IntelNotesFirst")
        try checkLoader(notes, "NotesFirst", expected: .electron)
        try checkLoader(notes, "IntelMissingFirst", expected: .electron, electronVersion: "42.10.2")
        try checkLoader(notes, "MissingFirst", expected: .electron)
        try checkLoader(notes, "IntelNotesFirst")
        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("WithoutNotes.dylib")))
        try checkLoader(notes, "IntelMissingFirst")
        try put(notes, plugin, Data(contentsOf: images.appendingPathComponent("WeakNotes.dylib")))
        try checkLoader(notes, "WeakEntry")
        print("CASE desktop-engine-slice")

        let split = home.appendingPathComponent("Split.app")
        let cef = "Chromium Embedded Framework"
        try install(split, "ChromeMain", engine: cef)
        let alternate = "PrivateFrameworks/\(cef).framework/"
        try put(split, alternate + cef, Data(contentsOf: images.appendingPathComponent("PrivateCef.dylib")))
        for file in ["icudtl.dat", "resources.pak"] {
            try put(split, alternate + "Resources/" + file, Data([1]))
        }
        try entry(split, "PrivateCef")
        engine(split, .chromium, "153.0.8000.10")
        try entry(split, "CefSplit")
        engine(split, .chromium, "152.0.7977.65")
        try entry(split, "AmbiguousCef")
        engine(split, .chromium, nil)
        print("CASE desktop-dynamic-ambiguity")

        try entry(split, "PrefixedCef")
        engine(split, .chromium, "153.0.8000.10")
        try entry(split, "UnusedCef")
        engine(split, .chromium, nil)
        precondition(version(.electron, split) == nil)
        print("CASE desktop-cef-prefixed-root")

        try put(split, "Resources/app-update.yml", feed)
        try checkLoader(split, "Printable")
        try fm.removeItem(at: split.appendingPathComponent("Contents/Resources/app-update.yml"))
        print("CASE desktop-cef-printable-root")

        let primaryCEF = "Frameworks/\(cef).framework/\(cef)"
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent("PartialCef.dylib")))
        try entry(split, "CefLoader")
        engine(split, .chromium, nil)
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent("ChromeOnly.dylib")))
        engine(split, .chromium, nil)
        try entry(split, "ChromeFallback")
        engine(split, .chromium, "154.0.8500.21")
        precondition(version(.electron, split) == nil)
        print("CASE desktop-cef-chrome-fallback")

        // The same saved-result branch either finds ElectronMain or falls
        // back to ChromeMain. Both payloads stay present throughout.
        try put(split, "Resources/app-update.yml", feed)
        try put(split, "Resources/app/package.json", Data(#"{"main":"index.js"}"#.utf8))
        try put(split, "Resources/app/index.js", Data("require('electron')".utf8))
        try checkLoader(split, "SavedLookup", expected: .chromium)
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent("ElectronOnly.dylib")))
        try checkLoader(split, "SavedLookup", expected: .electron)
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent("IntelElectronOnly.dylib")))
        try checkLoader(split, "IntelSavedLookup", expected: .electron)
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent("IntelChromeOnly.dylib")))
        try checkLoader(split, "IntelSavedLookup", expected: .chromium)
        try checkLoader(split, "IntelSkipLookup")
        print("CASE desktop-saved-lookup")

        // The first lookup always fails on the ChromeMain-only image.
        // Only the handle passed to the fallback changes within each pair.
        for prefix in ["Intel", ""] {
            try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent(prefix + "ChromeOnly.dylib")))
            try put(split, "Frameworks/libUnrelated.dylib",
                    Data(contentsOf: images.appendingPathComponent(prefix + "ShowNotes.dylib")))
            try checkLoader(split, prefix + "OtherFallback")
            try checkLoader(split, prefix + "OwnFallback", expected: .chromium)
        }
        print("CASE desktop-fallback-owner")

        // Keep both path arrays even when only printed. A supplied argument
        // is not proof that the stack buffer contains the framework path.
        try checkLoader(split, "SplitFallback", expected: .chromium)
        try put(split, primaryCEF, Data(contentsOf: images.appendingPathComponent(cef + ".dylib")))
        try checkLoader(split, "PrintedOnly")
        try checkLoader(split, "SplitFallback", expected: .chromium, chromiumVersion: "152.0.7977.65")
        print("CASE desktop-split-fallback")

        // CEF arrays, API names and a global handle cannot bind the
        // argument of dlopen to the displayed framework.
        try checkLoader(split, "GlobalCEF")
        try checkLoader(split, "GlobalCEFBare", expected: nil)
        // With protocols present, an opaque argument still proves neither target.
        try checkLoader(split, "GlobalOpaquePlugin")
        try checkLoader(split, "GlobalOpaque")
        print("CASE desktop-global-handle")

        // The same SDK protocols and global lookups accompany both literals.
        try checkLoader(split, "GlobalPlugin")
        try checkLoader(split, "GlobalSDK", expected: .chromium, chromiumVersion: "152.0.7977.65")
        print("CASE desktop-global-target")

        let browser = home.appendingPathComponent("Browser.app")
        try install(browser, "ChromeMain", engine: "Browser Framework")
        try put(browser, "Resources/app-update.yml", feed)
        // Keep the linked arm64 launcher and both resources fixed.
        try put(browser, browserImage, Data(contentsOf: images.appendingPathComponent("IntelBrowser.dylib")))
        checkInstalledLoader(browser, "Intel-only framework", .native)
        try put(browser, browserImage, Data(contentsOf: images.appendingPathComponent("UniversalBrowser.dylib")))
        checkInstalledLoader(browser, "Tokenless arm64 slice", .chromium, nil)
        precondition(RuntimeVersion.read(.chromium, bundleAt: browser, scanningBinaries: false) == nil)
        print("CASE desktop-linked-slice")

        try put(browser, browserImage, Data(contentsOf: images.appendingPathComponent("VersionedBrowser.dylib")))
        checkInstalledLoader(browser, "Versioned arm64 slice", .chromium, "152.0.7977.65")
        precondition(RuntimeVersion.read(.chromium, bundleAt: browser, scanningBinaries: false) == "152.0.7977.65")
        print("CASE desktop-version-slice")
        try put(browser, browserImage, Data(contentsOf: images.appendingPathComponent("Browser Framework.dylib")))
        try fm.removeItem(at: browser.appendingPathComponent("Contents/Resources/app-update.yml"))
        precondition(scan(browser).runtime == .chromium && version(.chromium, browser) == "152.0.7977.65")
        for resource in ["icudtl.dat", "resources.pak"] {
            let own = "Frameworks/Browser Framework.framework/Resources/" + resource
            try put(browser, "Frameworks/Sibling Framework.framework/Resources/" + resource, Data([1]))
            try fm.removeItem(at: browser.appendingPathComponent("Contents/" + own))
            engine(browser, .chromium, nil)
            try put(browser, own, Data([1]))
            engine(browser, .chromium, "152.0.7977.65")
        }
        print("CASE desktop-engine-resources")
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
        func expectNativeHost(_ app: URL) {
            let outer = scan(app)
            precondition(outer.runtime == .native && outer.electronUpdate == nil)
            precondition(AppRuntimeDetector.interfaceBundle(at: app).path == app.path)
            precondition(version(.electron, app) == nil)
        }
        try metadata(wrapper, "local.sample.unrelated", "com.docker.backend")
        expectNativeHost(wrapper)
        try metadata(wrapper, "com.docker.docker", "com.docker.backend")
        let wrapped = scan(wrapper)
        precondition(wrapped.runtime == .electron && wrapped.electronUpdate == nil)
        precondition(wrapped.buildSDK == scan(delegate).buildSDK && wrapped.buildSDK != nil)
        precondition(AppRuntimeDetector.interfaceBundle(at: wrapper).path == delegate.path)
        precondition(version(.electron, wrapper) == "41.4.1")
        try metadata(delegate, "local.sample.other")
        precondition(scan(wrapper).runtime == .native && version(.electron, wrapper) == nil)
        print("CASE desktop-embedded")

        let shell = home.appendingPathComponent("Shell.app")
        try install(shell, "AppKit", id: "local.sample.shell")
        let direct = shell.appendingPathComponent("Contents/MacOS/Only.app")
        try install(direct, "AppKit", id: "local.sample.middle")
        let grandchild = direct.appendingPathComponent("Contents/MacOS/Only.app")
        try fm.copyItem(at: child, to: grandchild)
        expectNativeHost(shell)
        precondition(scan(grandchild).runtime == .electron)
        precondition(RuntimeComposition.embeddedApps(.native, bundleAt: shell).isEmpty)
        try fm.removeItem(at: direct)
        try fm.createSymbolicLink(at: direct, withDestinationURL: child)
        expectNativeHost(shell)
        precondition(RuntimeComposition.embeddedApps(.native, bundleAt: shell).isEmpty)
        try fm.removeItem(at: direct)
        try fm.copyItem(at: child, to: direct)
        expectNativeHost(shell)
        precondition(scan(direct).electronUpdate?.url == "https://example.org/child")
        precondition(RuntimeComposition.embeddedApps(.native, bundleAt: shell) == [.electron])
        print("CASE desktop-child-boundary")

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
        try fm.removeItem(at: optional)
        let eligible = scan(nsh.path)
        precondition(!BloodAcceptance.hasNSHFeed(runner) && BloodAcceptance.hasNSHFeed(eligible))
        try put(nsh.path, "Resources/app-update.yml", Data("provider: generic".utf8))
        precondition(!BloodAcceptance.hasNSHFeed(eligible) && !BloodAcceptance.hasNSHFeed(scan(nsh.path)))
        try fm.removeItem(at: nsh.path.appendingPathComponent("Contents/Resources/app-update.yml"))
        let main = nsh.path.appendingPathComponent("Contents/MacOS/blood")
        let original = try Data(contentsOf: main)
        try put(nsh.path, "MacOS/blood", appKit)
        precondition(scan(nsh.path).runtime == .native && !BloodAcceptance.hasNSHFeed(scan(nsh.path)))
        try put(nsh.path, "MacOS/blood", original)
        precondition(BloodAcceptance.hasNSHFeed(scan(nsh.path)))
        try fm.removeItem(at: goHost.appendingPathComponent("Contents/Resources/app.asar"))
        let goOptional = goHost.appendingPathComponent("Contents/MacOS/Optional.app")
        precondition(scan(reverse).runtime == .native && scan(child).runtime == .electron)
        for (target, allowed) in [(reverse, true), (child, false)] {
            try fm.createSymbolicLink(at: goOptional, withDestinationURL: target)
            try fm.createSymbolicLink(at: optional, withDestinationURL: target)
            let goRow = scan(goHost)
            let nshRow = scan(nsh.path)
            precondition(goRow.runtime == .mygo && version(.mygo, goHost) == "0.11.1")
            precondition(goRow.myGoUpdate == (allowed ? myGo.myGoUpdate : nil))
            precondition(nshRow.runtime == .nsh && BloodAcceptance.hasNSHFeed(nshRow) == allowed)
            precondition(goRow.electronUpdate == nil && nshRow.electronUpdate == nil)
            precondition(version(.electron, goHost) == nil && version(.electron, nsh.path) == nil)
            precondition(BloodAcceptance.hasNSHFeed(eligible) == allowed)
            precondition(!BloodAcceptance.hasNSHFeed(runner))
            try fm.removeItem(at: goOptional)
            try fm.removeItem(at: optional)
            precondition(BloodAcceptance.hasNSHFeed(nshRow) == allowed)
        }
        print("CASE desktop-updater-eligibility")

        try await DesktopLiveProbe.detail(desktop: desktop, host: host, reset: {
            try install(desktop, "ElectronMain", engine: standard, id: "local.sample.desktop")
            try put(desktop, enginePath, Data(contentsOf: images.appendingPathComponent("Replacement.dylib")))
        }, refresh: {
            try install(desktop, "ElectronMain", engine: standard, id: "local.sample.desktop")
        }, replace: {
            try put(desktop, "MacOS/Entry", appKit)
        })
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
}
