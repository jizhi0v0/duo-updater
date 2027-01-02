import Foundation

/// A linked framework, its loadable image and the resources owned by this app.
enum DesktopFixture {
    static let dockerInfo = ["CFBundleIdentifier": "com.docker.docker", "CFBundleExecutable": "com.docker.backend"]
    static let appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"

    static func write(_ data: Data, in bundle: URL, at path: String) throws {
        let file = bundle.appendingPathComponent("Contents/\(path)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    static func plist(_ info: [String: String], in bundle: URL, at path: String = "Info.plist") throws {
        try write(PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0),
                  in: bundle, at: path)
    }

    private static func link(_ stem: String, in bundle: URL, executable: String, commands: [MachO.Command], symbol: String) throws {
        let path = "\(stem).framework/\(stem)"
        try write(MachO.image(commands + [.rpath("@executable_path/../Frameworks"), .loadDylib("@rpath/\(path)")],
                              importing: symbol), in: bundle, at: "MacOS/\(executable)")
        let entries = stem == "Chromium Embedded Framework"
            ? [symbol, "_cef_initialize", "_cef_execute_process", "_cef_shutdown"] : [symbol]
        let engine = MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib")], exporting: entries)
        try write(engine, in: bundle, at: "Frameworks/\(path)")
    }

    static func electron(in bundle: URL, executable: String = "Stub", stem: String = "Electron Framework",
                         commands: [MachO.Command] = [.loadDylib(appKit)]) throws {
        try link(stem, in: bundle, executable: executable, commands: commands, symbol: "_ElectronMain")
        try plist(["CFBundleIdentifier": "com.github.Electron.framework", "CFBundleVersion": "42.5.0"],
                  in: bundle, at: "Frameworks/\(stem).framework/Resources/Info.plist")
        try write(Data(#"{"main":"index.js"}"#.utf8), in: bundle, at: "Resources/app/package.json")
        try write(Data("require('electron')".utf8), in: bundle, at: "Resources/app/index.js")
    }

    static func chromium(in bundle: URL, stem: String = "Chromium Embedded Framework") throws {
        try link(stem, in: bundle, executable: "Stub", commands: [.loadDylib(appKit)], symbol: "_ChromeMain")
        for file in ["icudtl.dat", "resources.pak"] {
            try write(Data([1]), in: bundle, at: "Frameworks/\(stem).framework/Resources/\(file)")
        }
    }

    @discardableResult
    static func desktop(in wrapper: URL, commands: [MachO.Command] = []) throws -> URL {
        let child = wrapper.appendingPathComponent("Contents/MacOS/Docker Desktop.app")
        try plist(["CFBundleIdentifier": "com.electron.dockerdesktop", "CFBundleExecutable": "Docker Desktop"],
                  in: child)
        try electron(in: child, executable: "Docker Desktop", commands: commands)
        return child
    }
}
