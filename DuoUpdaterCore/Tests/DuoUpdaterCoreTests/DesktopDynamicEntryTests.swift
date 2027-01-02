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
    // failed ElectronMain lookup still cannot claim the image.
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

@Test func dynamicFallbackRequiresAReachableLookupOnTheEngineHandle() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.chromium(in: app, stem: "Browser Framework")
    let engine = "Frameworks/Browser Framework.framework/Browser Framework"
    let other = "Frameworks/Other.dylib"
    let forms: [(MachO.LookupForm, Bool)] = [(.intel, false), (.intel, true), (.page, false)]
    for (form, nearJump) in forms {
        let cpu: UInt32 = form == .intel ? 0x0100_0007 : 0x0100_000c
        try DesktopFixture.write(MachO.image([], cpuType: cpu, exporting: ["_ChromeMain"]), in: app, at: engine)
        try DesktopFixture.write(MachO.image([], cpuType: cpu, exporting: ["_ShowNotes"]), in: app, at: other)
        func runtime(handle: Int, skipLookup: Bool = false) throws -> AppRuntime? {
            let loader = MachO.loader(strings: ["ElectronMain", "ChromeMain", "../" + engine, "../" + other],
                                      form: form, fallback: (handle, nearJump, skipLookup))
            try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
            return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
        }
        #expect(try runtime(handle: 0) == .chromium)
        #expect(try runtime(handle: 1) == nil)
        #expect(try runtime(handle: 0, skipLookup: true) == nil)
    }
}

@Test func dynamicEntryMustBeLookedUpEvenWhenThePluginExportsIt() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let path = "Frameworks/Editor.framework/Editor"
    let plugin = MachO.image([], exporting: ["_ShowNotes", "_ElectronMain"])
    try DesktopFixture.write(plugin, in: app, at: path)
    let strings = ["ElectronMain", "@executable_path/../" + path, "ShowNotes"]
    func runtime(_ lookups: [String]) throws -> AppRuntime? {
        let loader = MachO.loader(strings: strings, lookups: lookups)
        try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
        return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
    }
    #expect(try runtime(["ShowNotes"]) == nil)
    #expect(try runtime(["ElectronMain"]) == .electron)
    #expect(try runtime([]) == nil)
}

@Test func dynamicEntryRequiresTheHandleOfItsOwnFramework() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let framework = "../Frameworks/Editor.framework/Editor"
    let other = "../Frameworks/Other.dylib"
    let system = "/usr/lib/libSystem.B.dylib"
    try DesktopFixture.write(MachO.image([], exporting: ["_ShowNotes"]), in: app, at: "Frameworks/Other.dylib")
    let strings = ["ElectronMain", framework, other, system]
    for form in [MachO.LookupForm.page, .relative, .intel] {
        func runtime(_ opens: [String], handle: Int = 0, customDlsym: Bool = false) throws -> AppRuntime? {
            let loader = MachO.loader(strings: strings, form: form, opens: opens, handle: handle, customDlsym: customDlsym)
            try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
            return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
        }
        #expect(try runtime([]) == nil)
        #expect(try runtime([framework]) == .electron)
        #expect(try runtime([framework], customDlsym: true) == nil)
        #expect(try runtime([system]) == nil)
        #expect(try runtime([framework, other], handle: 0) == .electron)
        #expect(try runtime([framework, other], handle: 1) == nil)
        #expect(try runtime([other, framework], handle: 0) == nil)
        #expect(try runtime([other, framework], handle: 1) == .electron)
    }
}

@Test func dynamicLookupsBindToTheirStubAcrossReadBoundaries() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let strings = ["ElectronMain", "@executable_path/../Frameworks/Editor.framework/Editor"]
    func runtime(_ loader: Data) throws -> AppRuntime? {
        try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
        return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
    }
    for form in [MachO.LookupForm.page, .relative, .intel] {
        let padding = (256 << 10) - 8
        let loader = MachO.loader(strings: strings, form: form, padding: padding)
        #expect(try runtime(loader) == .electron)
        let wrong = MachO.loader(strings: strings, form: form, padding: padding, secondStub: 0)
        #expect(try runtime(wrong) == nil)
        let missing = MachO.loader(strings: strings, form: form, padding: padding, secondStub: .max)
        #expect(try runtime(missing) == nil)
    }
    let intel = MachO.loader(strings: strings, lookups: [], form: .intel)
    let arm = MachO.loader(strings: strings, form: .relative)
    #expect(try runtime(MachO.fat([(0x0100_0007, intel), (0x0100_000c, arm)])) == .electron)
}

@Test func chromeFallbackCanLoadAFrameworkWithoutCEFExports() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.chromium(in: app)
    let path = "Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework"
    try DesktopFixture.write(MachO.image([], exporting: ["_ChromeMain"]), in: app, at: path)
    let apis = ["cef_initialize", "cef_execute_process", "cef_shutdown"]
    func runtime(_ lookups: [String]) throws -> AppRuntime? {
        let loader = MachO.loader(strings: apis + ["ChromeMain", "../" + path], lookups: lookups)
        try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
        return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
    }
    #expect(try runtime(apis) == nil)
    #expect(try runtime(apis + ["ChromeMain"]) == .chromium)
    try DesktopFixture.write(MachO.image([], exporting: ["_cef_initialize"]), in: app, at: path)
    #expect(try runtime(apis) == nil)
    let exports = apis.map { "_" + $0 }
    try DesktopFixture.write(MachO.image([], exporting: exports), in: app, at: path)
    #expect(try runtime(["ChromeMain"]) == nil)
    #expect(try runtime(apis) == .chromium)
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
    func selected(_ directories: [String], noise: String, prefix: Data = Data()) throws -> String? {
        let constants = prefix + Data((directories + [image, ""]).joined(separator: "\0").utf8)
        try DesktopFixture.write(MachO.loader(strings: apis + [noise], constants: constants), in: app, at: "MacOS/Stub")
        let engine = AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()
        return engine?.binary.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
    }
    #expect(try selected(["../PrivateFrameworks"], noise: "../Frameworks") == "PrivateFrameworks")
    #expect(try selected(["../Frameworks"], noise: "../PrivateFrameworks") == "Frameworks")
    #expect(try selected(["../Frameworks", "../PrivateFrameworks"], noise: "") == nil)
    #expect(try selected(["../Other"], noise: "../Frameworks") == nil)
    let prefix = Data([0xf7])
    #expect(try selected(["../PrivateFrameworks"], noise: "", prefix: prefix) == "PrivateFrameworks")
    #expect(try selected(["../PrivateFrameworks", "../Frameworks"], noise: "", prefix: prefix) == nil)
    // A printable byte may be either data before an array or part of a
    // longer path. The second root alone cannot decide ownership.
    #expect(try selected(["../PrivateFrameworks", "../Frameworks"], noise: "", prefix: Data([0x41])) == nil)
    let other = app.appendingPathComponent("Contents/MacOS/Other.app/Contents/Frameworks")
    try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.moveItem(at: alternate, to: other)
    try fm.createSymbolicLink(at: alternate, withDestinationURL: other)
    #expect(try selected(["../PrivateFrameworks"], noise: "../Frameworks") == nil)
}
