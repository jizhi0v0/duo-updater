import AppKit
import SwiftUI
import DuoUpdaterCore

@main @MainActor
enum BloodRuntimeProbe {
    static func main() async throws {
        _ = NSApplication.shared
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

    static func exercise(home: URL) async throws {
        checkSidebarTools(home: home)
        let fixtures = Bundle.main.resourceURL!.appendingPathComponent("Fixtures")
        let fm = FileManager.default
        let scanner = AppScanner(locations: [home])
        func sample(_ kind: String) throws -> InstalledApp {
            let app = home.appendingPathComponent(kind + ".app")
            let contents = app.appendingPathComponent("Contents")
            let bin = contents.appendingPathComponent("MacOS")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "local.sample." + kind,
                        "CFBundleName": kind, "CFBundleExecutable": "blood",
                        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0"]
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
        for (kind, expected) in [("standaloneNSH", AppRuntime.nsh), ("noAssertion", .native)] {
            let candidate = try sample(kind)
            precondition(!fm.fileExists(atPath: candidate.path.appendingPathComponent("Contents/Resources/nsh/app.json").path))
            let direct = AppRuntimeDetector.detect(
                bundleAt: candidate.path, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "blood"])
            precondition(candidate.runtime == expected && direct == expected, kind)
        }
        print("CASE nsh-standalone")
        let custom = try sample("custom"), wry = try sample("wry")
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
            precondition(RuntimeComposition.read(runtime, bundleAt: app.path).map(\.name) == components, kind)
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
