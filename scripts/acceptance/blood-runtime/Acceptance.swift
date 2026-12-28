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

    static func exercise(home: URL) async throws {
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
