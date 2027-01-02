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
        // ElectronMain resolves, even though this app has no Electron
        // payload. Its successful lookup makes ChromeMain unreachable.
        let both = MachO.image([], cpuType: cpu, exporting: ["_ElectronMain", "_ChromeMain"])
        try DesktopFixture.write(both, in: app, at: engine)
        #expect(try runtime(handle: 0) == nil)
    }
}

@Test func dynamicFallbackDependsOnTheFirstLookupInItsOwnImage() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let editor = "Frameworks/Editor.framework/Editor"
    let other = "Frameworks/Other.dylib"
    let forms: [(MachO.LookupForm, Bool)] = [(.page, false), (.intel, false), (.intel, true)]
    for (form, nearJump) in forms {
        let cpu: UInt32 = form == .intel ? 0x0100_0007 : 0x0100_000c
        let strings = ["ShowNotes", "ElectronMain", "../" + editor, "../" + other]
        for (first, spill) in [(0, false), (1, false), (0, true), (1, true)] {
            let loader = MachO.loader(strings: strings, form: form, handle: first,
                                      fallback: (0, nearJump, false), spillLookup: spill)
            try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
            func writeImage(_ index: Int, withNotes: Bool) throws {
                var exports = index == 0 ? ["_ElectronMain"] : ["_Other"]
                if withNotes { exports.append("_ShowNotes") }
                let binary = MachO.image([], cpuType: cpu, exporting: exports)
                try DesktopFixture.write(binary, in: app, at: index == 0 ? editor : other)
            }
            // Keep ShowNotes available on the unqueried handle. Change
            // only the queried library's exports between detections.
            try writeImage(1 - first, withNotes: true)
            try writeImage(first, withNotes: true)
            #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime == nil)
            try writeImage(first, withNotes: false)
            #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime == .electron)
        }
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

@Test func independentSuccessfulLookupsCannotSelectAnEngineByCodeOrder() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let other = "Frameworks/Other.dylib"
    let strings = ["ElectronMain", "ShowNotes", "../Frameworks/Editor.framework/Editor", "../" + other]
    for first in [0, 1] {
        let names = [strings[first], strings[1 - first]]
        let paths = [strings[2 + first], strings[3 - first]]
        let loader = MachO.loader(strings: strings, lookups: names, opens: paths, independent: true)
        try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
        try DesktopFixture.write(MachO.image([], exporting: ["_ShowNotes"]), in: app, at: other)
        #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine() == nil)
        try DesktopFixture.write(MachO.image([], exporting: ["_Other"]), in: app, at: other)
        #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime == .electron)
    }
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
        let cpu: UInt32 = form == .intel ? 0x0100_0007 : 0x0100_000c
        try DesktopFixture.write(MachO.image([], cpuType: cpu, exporting: ["_ElectronMain"]),
                                 in: app, at: "Frameworks/Editor.framework/Editor")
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
        let cpu: UInt32 = form == .intel ? 0x0100_0007 : 0x0100_000c
        try DesktopFixture.write(MachO.image([], cpuType: cpu, exporting: ["_ElectronMain"]),
                                 in: app, at: "Frameworks/Editor.framework/Editor")
        let padding = (256 << 10) - 8
        let loader = MachO.loader(strings: strings, form: form, padding: padding)
        #expect(try runtime(loader) == .electron)
        let wrong = MachO.loader(strings: strings, form: form, padding: padding, secondStub: 0)
        #expect(try runtime(wrong) == nil)
        let missing = MachO.loader(strings: strings, form: form, padding: padding, secondStub: .max)
        #expect(try runtime(missing) == nil)
    }
    try DesktopFixture.write(MachO.image([], exporting: ["_ElectronMain"]),
                             in: app, at: "Frameworks/Editor.framework/Editor")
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

@Test func splitCEFRequiresTheFormattedPathPassedToDlopen() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.chromium(in: app)
    let image = "Chromium Embedded Framework.framework/Chromium Embedded Framework"
    let versioned = image.replacingOccurrences(of: ".framework/", with: ".framework/Versions/A/")
    let apis = ["cef_initialize", "cef_execute_process", "cef_shutdown"]
    func runtime(_ split: MachO.SplitPath, chromeFallback: Bool, leaf: String = image) throws -> AppRuntime? {
        let arrays = Data(("../Frameworks\0" + leaf + "\0").utf8)
        let names = chromeFallback ? ["cef_initialize", "ChromeMain"] : apis
        let loader = MachO.loader(strings: names + ["../Other"], constants: arrays,
                                  fallback: chromeFallback ? (0, false, false) : nil, split: split)
        try DesktopFixture.write(loader, in: app, at: "MacOS/Stub")
        return AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime
    }
    for chromeFallback in [false, true] {
        let exports = chromeFallback ? ["_ChromeMain"] : apis.map { "_" + $0 }
        try DesktopFixture.write(MachO.image([], exporting: exports), in: app, at: "Frameworks/" + image)
        #expect(try runtime(.formatted, chromeFallback: chromeFallback) == .chromium)
        #expect(try runtime(.unbound, chromeFallback: chromeFallback) == nil)
        #expect(try runtime(.otherDirectory, chromeFallback: chromeFallback) == nil)
        #expect(try runtime(.otherBuffer, chromeFallback: chromeFallback) == nil)
        #expect(try runtime(.formatted, chromeFallback: chromeFallback, leaf: versioned) == nil)
    }
    let root = app.appendingPathComponent("Contents/Frameworks/Chromium Embedded Framework.framework")
    let version = root.appendingPathComponent("Versions/A")
    try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
    for name in ["Chromium Embedded Framework", "Resources"] {
        try FileManager.default.moveItem(at: root.appendingPathComponent(name), to: version.appendingPathComponent(name))
    }
    #expect(try runtime(.formatted, chromeFallback: true, leaf: versioned) == .chromium)
    #expect(try runtime(.formatted, chromeFallback: true) == nil)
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

@Test func desktopLookupAndVersionUseTheEntryArchitecture() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/Frameworks/Editor.framework/Resources/Info.plist"))
    let binary = "Frameworks/Editor.framework/Editor"
    let arm: UInt32 = 0x0100_000c, intel: UInt32 = 0x0100_0007
    let x86 = MachO.image([], cpuType: intel, exporting: ["_ShowNotes", "_ElectronMain"])
        + Data("ua Electron/42.10.2\0".utf8)
    let mac = MachO.image([], cpuType: arm, exporting: ["_ElectronMain"]) + Data("ua Electron/41.4.1\0".utf8)
    try DesktopFixture.write(MachO.fat([(intel, x86), (arm, mac)]), in: app, at: binary)
    func version(_ form: MachO.LookupForm, first: String) throws -> String? {
        let entry = MachO.loader(strings: [first, "ElectronMain", "../" + binary], form: form,
                                 fallback: (0, false, false))
        try DesktopFixture.write(entry, in: app, at: "MacOS/Stub")
        return RuntimeVersion.read(.electron, bundleAt: app, scanningBinaries: true)
    }
    // Same path and engine identity throughout. Only the launcher changes.
    #expect(try version(.intel, first: "ShowNotes") == nil)
    #expect(try version(.page, first: "ShowNotes") == "41.4.1")
    #expect(try version(.intel, first: "NoSuchEntry") == "42.10.2")
    #expect(try version(.page, first: "NoSuchEntry") == "41.4.1")
    try DesktopFixture.write(mac, in: app, at: binary)
    #expect(try version(.intel, first: "NoSuchEntry") == nil)
    #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine() == nil)
}

@Test func weakDesktopImportCannotResolveInAnotherArchitecture() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.electron(in: app, stem: "Editor")
    let binary = "Frameworks/Editor.framework/Editor"
    let entry = MachO.image([.loadDylib(DesktopFixture.appKit), .loadDylib("@executable_path/../" + binary)],
                            importing: "_ElectronMain", weakImport: true)
    try DesktopFixture.write(entry, in: app, at: "MacOS/Stub")
    let intel: UInt32 = 0x0100_0007
    let x86 = MachO.image([], cpuType: intel, exporting: ["_ElectronMain"])
    let arm = MachO.image([], exporting: ["_ShowNotes"])
    try DesktopFixture.write(MachO.fat([(intel, x86), (0x0100_000c, arm)]), in: app, at: binary)
    #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine() == nil)
}

@Test func linkedDesktopEngineCannotBorrowAnotherSliceOrItsVersion() throws {
    let app = try dynamicBundle()
    defer { try? FileManager.default.removeItem(at: app) }
    try DesktopFixture.chromium(in: app, stem: "Browser Framework")
    let binary = "Frameworks/Browser Framework.framework/Browser Framework"
    let x86 = MachO.image([], cpuType: 0x0100_0007, exporting: ["_ChromeMain"])
        + Data("ua Chrome/153.0.8000.10\0".utf8)
    let mac = MachO.image([], exporting: ["_ChromeMain"])
    try DesktopFixture.write(x86, in: app, at: binary)
    #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine() == nil)
    try DesktopFixture.write(MachO.fat([(0x0100_000c, mac), (0x0100_0007, x86)]), in: app, at: binary)
    #expect(AppRuntimeDetector.DesktopBundle.installed(at: app)?.engine()?.runtime == .chromium)
    #expect(RuntimeVersion.read(.chromium, bundleAt: app, scanningBinaries: true) == nil)
}
