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
                try await run()
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Runtime probe failed during fixture I/O.\n".utf8))
                exit(1)
            }
        }
        application.run()
    }

    private static func run() async throws {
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
                        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0.0"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", fixtures.appendingPathComponent(kind + ".tgz").path, "-C", bin.path]
            try tar.run()
            tar.waitUntilExit()
            precondition(tar.terminationStatus == 0)
            if kind == "nsh" {
                let resources = contents.appendingPathComponent("Resources/nsh")
                try fm.createDirectory(at: resources, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: resources.appendingPathComponent("app.json"))
            }
            return scanner.scan(bundlesAt: [app])[0]
        }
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
        try await DesktopProbe.run(home: home.resolvingSymlinksInPath(), fixtures: fixtures, native: native, nsh: nsh)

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
