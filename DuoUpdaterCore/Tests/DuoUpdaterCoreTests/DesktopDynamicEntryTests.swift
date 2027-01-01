import Foundation
import Testing
@testable import DuoUpdaterCore

private func dynamicBundle() throws -> URL {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
    try DesktopFixture.plist(["CFBundleExecutable": "Stub"], in: app)
    return app
}

@Test func dynamicEntryNamesNeedTheirOwnPayloadAndResources() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    let name = "Browser Framework"
    try DesktopFixture.chromium(in: app, stem: name)
    let path = "../Frameworks/\(name).framework/\(name)"
    let entries = ["ElectronMain", "ChromeMain"]
    let loader = MachO.loader(strings: entries, constants: Data([0xf7]) + Data((path + "\0").utf8))
    try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
    func runtime() -> AppRuntime? {
        AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
    }
    #expect(runtime() == .chromium)
    try DesktopFixture.write(Data("{}".utf8), in: app, at: "Resources/app/package.json")
    #expect(runtime() == .chromium)
    try DesktopFixture.write(Data([1]), in: app, at: "Resources/app/index.js")
    // The target exports ChromeMain only. A valid payload and an
    // unrelated ElectronMain literal still cannot claim the image.
    #expect(runtime() == .chromium)
    let binary = "Frameworks/Browser Framework.framework/Browser Framework"
    try DesktopFixture.write(MachO.image([], exporting: ["_ElectronMain", "_ChromeMain"]), in: app, at: binary)
    #expect(runtime() == nil)
    try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/Frameworks/\(name).framework/Resources"))
    #expect(runtime() == .electron)
    for plugin in [MachO.image([], exporting: ["_ShowNotes"]),
                   MachO.image([.loadDylib("@rpath/other")], importing: "_ElectronMain")] {
        try DesktopFixture.write(plugin, in: app, at: binary)
        #expect(runtime() == nil)
    }
    try DesktopFixture.write(MachO.loader(strings: ["ChromeMain", path]), in: app, at: "MacOS/Stub")
    #expect(runtime() == nil)
}

@Test func splitCEFDirectoryBelongsToTheImageArray() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.chromium(in: app)
    let fm = FileManager.default
    let standard = app.appendingPathComponent("Contents/Frameworks")
    let alternate = app.appendingPathComponent("Contents/PrivateFrameworks")
    try fm.copyItem(at: standard, to: alternate)
    let apis = ["cef_initialize", "cef_execute_process", "cef_shutdown"]
    let image = "Chromium Embedded Framework.framework/Chromium Embedded Framework"
    func selected(_ directories: [String], noise: String) throws -> String? {
        let constants = Data((directories + [image, ""]).joined(separator: "\0").utf8)
        try DesktopFixture.write(MachO.loader(strings: apis + [noise], constants: constants), in: app, at: "MacOS/Stub")
        let engine = AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()
        return engine?.binary.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
    }
    #expect(try selected(["../PrivateFrameworks"], noise: "../Frameworks") == "PrivateFrameworks")
    #expect(try selected(["../Frameworks"], noise: "../PrivateFrameworks") == "Frameworks")
    #expect(try selected(["../Frameworks", "../PrivateFrameworks"], noise: "") == nil)
    #expect(try selected(["../Other"], noise: "../Frameworks") == nil)
    let other = app.appendingPathComponent("Contents/MacOS/Other.app/Contents/Frameworks")
    try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.moveItem(at: alternate, to: other)
    try fm.createSymbolicLink(at: alternate, withDestinationURL: other)
    #expect(try selected(["../PrivateFrameworks"], noise: "../Frameworks") == nil)
}
