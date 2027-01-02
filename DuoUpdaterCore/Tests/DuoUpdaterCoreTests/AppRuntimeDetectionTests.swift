import Testing
import Foundation
@testable import DuoUpdaterCore

/// Assemble a throwaway `.app` whose *layout* carries the markers under test.
/// Most tests inject a library reader. Desktop fixtures install synthetic
/// Mach-O headers so detection and version lookup see the same evidence.
/// Rust tests replace the stub executable with a synthetic Mach-O.
private struct BundleBuilder {
    let root: URL

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("runtime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// - Parameters:
    ///   - frameworks: names to create under `Contents/Frameworks`.
    ///   - directories: extra directories relative to `Contents` (`jbr`, `Java`, …).
    ///   - files: extra files relative to `Contents` (`Resources/app.asar`).
    ///   - executableContents: bytes to write into the stub executable.
    func app(
        _ name: String,
        executable: String? = "Stub",
        executableContents: String = "",
        frameworks: [String] = [],
        directories: [String] = [],
        files: [String] = []
    ) throws -> URL {
        let fm = FileManager.default
        let bundle = root.appendingPathComponent("\(name).app")
        let contents = bundle.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("Frameworks"), withIntermediateDirectories: true)
        for framework in frameworks {
            try fm.createDirectory(
                at: contents.appendingPathComponent("Frameworks/\(framework)"),
                withIntermediateDirectories: true)
        }
        for directory in directories {
            try fm.createDirectory(at: contents.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        for file in files {
            let url = contents.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        if let executable {
            let macos = contents.appendingPathComponent("MacOS")
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try Data(executableContents.utf8).write(to: macos.appendingPathComponent(executable))
            // A real Info.plist as well as the dictionary the caller passes in:
            // `RuntimeVersion` finds the executable by reading the bundle's own
            // plist off disk, so a bundle without one has no binary to read.
            try PropertyListSerialization
                .data(fromPropertyList: ["CFBundleExecutable": executable],
                      format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        return bundle
    }

    func electron(_ name: String, stem: String = "Electron Framework") throws -> URL {
        let bundle = try app(name)
        try DesktopFixture.electron(in: bundle, stem: stem)
        return bundle
    }

    func docker() throws -> URL {
        let wrapper = try app("Docker", executable: "com.docker.backend")
        try DesktopFixture.plist(DesktopFixture.dockerInfo, in: wrapper)
        try DesktopFixture.write(MachO.image([.loadDylib(appKit), .loadDylib(swiftUI)]),
                                 in: wrapper, at: "MacOS/com.docker.backend")
        try DesktopFixture.desktop(in: wrapper)
        return wrapper
    }

    @discardableResult
    func nest(_ inner: URL, in outer: URL) throws -> URL {
        let destination = outer
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(inner.lastPathComponent)
        try FileManager.default.moveItem(at: inner, to: destination)
        return destination
    }
}

/// A library reader that answers the same list for any executable.
private func reader(_ libraries: String...) -> AppRuntimeDetector.LibraryReader {
    { _ in Set(libraries) }
}

/// A library reader whose answer depends on which executable it is handed, for
/// the cases where a bundle and the bundle nested inside it link different things.
private func reader(
    byPath answers: [String: Set<String>], default fallback: Set<String> = []
) -> AppRuntimeDetector.LibraryReader {
    { url in answers.first { url.path.contains($0.key) }?.value ?? fallback }
}

private let appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
private let swiftUI = "/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI"
private let webKit = "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit"
private let catalystUIKit = "/System/iOSSupport/System/Library/Frameworks/UIKit.framework/UIKit"

private func detect(
    _ bundle: URL,
    isiOSAppOnMac: Bool = false,
    plist: [String: Any] = ["CFBundleExecutable": "Stub"],
    libraries: @escaping AppRuntimeDetector.LibraryReader = { _ in [] },
    tauriProof: @escaping AppRuntimeDetector.TauriProof = { _ in false },
    cstrings: @escaping AppRuntimeDetector.CStringReader = AppRuntimeDetector.cstrings(at:),
    constants: AppRuntimeDetector.ConstantReader? = nil
) -> AppRuntime? {
    AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: isiOSAppOnMac, infoPlist: plist,
        linkedLibraries: libraries, carriesTauriCrate: tauriProof, cstrings: cstrings, constants: constants)
}

/// The tauri-bundler plist pair — what admits a bundle to the proof, and on its
/// own says only "cargo-bundle".
private func cargoBundlePlist() -> [String: Any] {
    ["CFBundleExecutable": "Stub", "LSRequiresCarbon": true, "CSResourcesFileMapped": true]
}

// MARK: - Layout rules

private func imports(_ executable: URL) -> Set<String>? {
    MachOImports.linkedLibraries(at: executable)
}

@Test func detectsElectronFromItsLinkedFrameworkAndPayload() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    for stem in ["Electron Framework", "QQNT"] {
        let bundle = try builder.electron(stem, stem: stem)
        #expect(detect(bundle, libraries: imports) == .electron)
    }
}

@Test func isolatedDesktopMarkersLeaveAnAppKitHostNative() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    for marker in ["Resources/app.asar", "Resources/app-update.yml", "Resources/app/package.json"] {
        let bundle = try builder.app(URL(fileURLWithPath: marker).lastPathComponent, files: [marker])
        #expect(detect(bundle, libraries: reader(appKit)) == .native)
    }
    for framework in ["Electron Framework.framework", "Chromium Embedded Framework.framework"] {
        let bundle = try builder.app(framework, frameworks: [framework])
        #expect(detect(bundle, libraries: reader(appKit)) == .native)
    }
}

@Test func aCEFHelperLayoutIsNotReadAsElectron() throws {
    // Spotify's shape: `<name> Helper (Renderer).app` sitting in Contents/Frameworks
    // exactly where Electron puts its own helpers, with no JavaScript payload
    // anywhere. Keying on the helpers would file every CEF app under Electron.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Player", frameworks: [
        "Chromium Embedded Framework.framework", "Player Helper (Renderer).app",
    ])
    try DesktopFixture.chromium(in: bundle)
    #expect(detect(bundle, libraries: imports) == .chromium)
}

@Test func detectsFlutter() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Send", frameworks: ["FlutterMacOS.framework"])
    #expect(detect(bundle) == .flutter)
}

@Test func detectsQtAsFrameworksOrDylibs() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let deployed = try builder.app("Frameworked", frameworks: ["QtCore.framework", "QtGui.framework"])
    #expect(detect(deployed) == .qt)
    let dylibs = try builder.app("Dylibbed", frameworks: ["libQt6Core.dylib"])
    #expect(detect(dylibs) == .qt)
}

@Test func qtWinsOverAnEmbeddedChromium() throws {
    // CapCut's shape: Qt draws the windows, CEF is embedded inside it. Reading it
    // as "chromium" would name the passenger rather than the driver.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("CapCutish", frameworks: [
        "QtCore.framework", "Chromium Embedded Framework.framework",
    ])
    try DesktopFixture.chromium(in: bundle)
    #expect(detect(bundle, libraries: imports) == .qt)
}

@Test func detectsJavaFromABundledRuntime() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    for directory in ["jbr", "Java", "runtime"] {
        let bundle = try builder.app("IDE-\(directory)", directories: [directory])
        #expect(detect(bundle) == .java, "\(directory) should read as a bundled JVM")
    }
    let legacy = try builder.app("Legacy", executable: "JavaApplicationStub")
    #expect(detect(legacy, plist: ["CFBundleExecutable": "JavaApplicationStub"]) == .java)
}

@Test func detectsANonElectronChromiumShell() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let chrome = try builder.app("Browser", frameworks: ["Google Chrome Framework.framework"])
    try DesktopFixture.chromium(in: chrome, stem: "Google Chrome Framework")
    #expect(detect(chrome, libraries: imports) == .chromium)
    let cef = try builder.app("Embedder", frameworks: ["Chromium Embedded Framework.framework"])
    try DesktopFixture.chromium(in: cef)
    #expect(detect(cef, libraries: imports) == .chromium)
}

@Test func wrappedIOSAppsAreReadFromTheWrapperNotTheLayout() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    // No `Contents/` at all — every layout rule below would look in the wrong place.
    let bundle = builder.root.appendingPathComponent("Wrapped.app")
    try FileManager.default.createDirectory(
        at: bundle.appendingPathComponent("Wrapper"), withIntermediateDirectories: true)
    #expect(detect(bundle, isiOSAppOnMac: true, plist: [:]) == .iOSApp)
}

/// A wrapped iOS app laid out the way the App Store installs one: the inner bundle
/// under `Wrapper/`, reached through the `WrappedBundle` link, with `files` (paths
/// relative to that inner bundle) created inside it.
private func wrappedIOSApp(_ builder: BundleBuilder, _ name: String, files: [String]) throws -> URL {
    let fm = FileManager.default
    let bundle = builder.root.appendingPathComponent("\(name).app")
    let inner = bundle.appendingPathComponent("Wrapper/\(name).app")
    try fm.createDirectory(at: inner, withIntermediateDirectories: true)
    try fm.createSymbolicLink(
        atPath: bundle.appendingPathComponent("WrappedBundle").path,
        withDestinationPath: "Wrapper/\(name).app")
    for file in files {
        let url = inner.appendingPathComponent(file)
        if file.hasSuffix(".framework") {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        } else {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: Data())
        }
    }
    return bundle
}

@Test func aWrappedIOSAppShippingReactNativeAndItsBundleIsReactNative() throws {
    // Hy Translate's shape (Expo): React, Hermes and the app's JavaScript at the root.
    // Each engine framework on its own is enough beside the bundle — `React.framework`
    // only ships with React Native's precompiled core, and RN 0.82 renamed Hermes's.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    for (name, engine) in [
        ("Expo", "Frameworks/React.framework"),
        ("Hermes", "Frameworks/hermes.framework"),
        ("HermesVM", "Frameworks/hermesvm.framework"),
    ] {
        let bundle = try wrappedIOSApp(builder, name, files: [engine, "main.jsbundle"])
        #expect(detect(bundle, isiOSAppOnMac: true, plist: [:]) == .reactNative, "\(name)")
    }
    // An older managed Expo app, built the classic way, embeds it as `app.bundle`.
    let managed = try wrappedIOSApp(
        builder, "Managed", files: ["Frameworks/hermes.framework", "app.bundle"])
    #expect(detect(managed, isiOSAppOnMac: true, plist: [:]) == .reactNative)
}

@Test func aWrappedIOSAppEmbeddingReactNativeForSomeScreensStaysAnIOSApp() throws {
    // Aqara Home's shape: Hermes ships for its device plugins, which live in their
    // own directory, while the app itself is native. No entry bundle at the root,
    // so the interface is not React Native's and the label does not claim it is.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try wrappedIOSApp(
        builder, "Hybrid", files: ["Frameworks/hermes.framework", "RN/ios_base/base.bundle"])
    #expect(detect(bundle, isiOSAppOnMac: true, plist: [:]) == .iOSApp)
    // And the JavaScript alone, with no engine shipped to run it, is not evidence either.
    let bundleOnly = try wrappedIOSApp(builder, "BundleOnly", files: ["main.jsbundle"])
    #expect(detect(bundleOnly, isiOSAppOnMac: true, plist: [:]) == .iOSApp)
    // Nor is a resource *directory* that happens to be called `app.bundle`: a
    // JavaScript bundle is a file.
    let resources = try wrappedIOSApp(builder, "Resources", files: ["Frameworks/hermes.framework"])
    try FileManager.default.createDirectory(
        at: resources.appendingPathComponent("Wrapper/Resources.app/app.bundle"),
        withIntermediateDirectories: true)
    #expect(detect(resources, isiOSAppOnMac: true, plist: [:]) == .iOSApp)
}

// MARK: - Rust UI frameworks, from the executable's C strings

/// A `__cstring` table holding `paths` the way Rust leaves panic locations in it:
/// NUL-separated, among other strings.
private func cstrings(_ paths: String...) -> AppRuntimeDetector.CStringReader {
    { _ in Data(((["called `Option::unwrap()` on a `None` value"] + paths).joined(separator: "\0") + "\0").utf8) }
}

@Test func cratePathsSurviveWindowBoundariesButCannotCrossTheSectionEnd() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let start = 21
    var bytes = Data(repeating: 0, count: start + ExecutableBytes.sectionChunkSize - 15)
    bytes.append(contentsOf: "/nsh-platform-macos/src/main.rs".utf8)
    bytes.append(0)
    bytes.append(contentsOf: "/gpui-0.3.0/src/app.rs\0/egui/src/context.rs\0".utf8)
    try bytes.write(to: url)
    func read(_ end: Int) -> Set<AppRuntimeDetector.BinaryMarker>? {
        AppRuntimeDetector.BinaryMarker.read(at: url, section: .init(offset: UInt64(start), size: UInt64(end - start)))
    }
    #expect(read(bytes.count) == [.gpui, .nshPlatform, .egui])
    #expect(read(bytes.count - 1) == [.gpui, .nshPlatform])
    #expect(read(bytes.count + 1) == nil)
}

@Test func implementationEvidenceStaysWithinTheDeclaredConstantSection() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let needle = "gpui::app::"
    let start = 37
    var data = Data(repeating: 0, count: start + ExecutableBytes.sectionChunkSize - 3)
    data.append(contentsOf: needle.utf8)
    try data.write(to: file)
    func matches(_ count: Int) -> Bool {
        AppRuntimeDetector.containsConstant(
            at: file, section: .init(offset: UInt64(start), size: UInt64(count - start)), value: .gpui)
    }
    #expect(matches(data.count))
    #expect(!matches(data.count - 1))
    #expect(!matches(data.count + 1))
}

/// A thin Mach-O with compiler locations for just the specified source files.
/// Use a nonzero VM base. The scanner must resolve addresses, not file offsets.
private func writeLocations(
    _ paths: [String], in bundle: URL, lines: [UInt32] = [12, 35], column: UInt32 = 7,
    literals: [String] = [], unreferenced: [String] = [], linksWebKit: Bool = false,
    linesByPath: [String: [UInt32]] = [:], executable: String = "Stub"
) throws {
    let base: UInt64 = 0x1_0000_0000
    var image = Data(repeating: 0, count: 640)
    func put<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { image.replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
    func name(_ text: String, _ offset: Int) {
        image.replaceSubrange(offset..<(offset + text.utf8.count), with: text.utf8)
    }
    put(UInt32(0xfeedfacf), at: 0)
    put(UInt32(0x0100000c), at: 4) // arm64
    put(UInt32(2), at: 12) // MH_EXECUTE
    put(UInt32(linksWebKit ? 3 : 2), at: 16)
    put(UInt32(232 + 152 + (linksWebKit ? 88 : 0)), at: 20)
    func segment(_ command: Int, _ nameString: String, _ range: Range<Int>, sections: Int) {
        put(UInt32(0x19), at: command)
        put(UInt32(72 + 80 * sections), at: command + 4)
        name(nameString, command + 8)
        put(base + UInt64(range.lowerBound), at: command + 24)
        put(UInt64(range.count), at: command + 32)
        put(UInt64(range.lowerBound), at: command + 40)
        put(UInt64(range.count), at: command + 48)
        put(UInt32(sections), at: command + 64)
    }
    func section(_ offset: Int, _ segment: String, _ section: String, start: Int) {
        name(section, offset)
        name(segment, offset + 16)
        put(base + UInt64(start), at: offset + 32)
        put(UInt64(image.count - start), at: offset + 40)
        put(UInt32(start), at: offset + 48)
    }
    if linksWebKit {
        let command = 32 + 232 + 152
        put(UInt32(0xc), at: command) // LC_LOAD_DYLIB
        put(UInt32(88), at: command + 4)
        put(UInt32(24), at: command + 8)
        name(webKit, command + 24)
    }
    let files = (paths + unreferenced).map { path in
        let offset = image.count
        image.append(contentsOf: path.utf8)
        image.append(0)
        return (offset, path.utf8.count)
    }
    section(32 + 72, "__TEXT", "__cstring", start: 640)
    let constants = image.count
    image.append(contentsOf: (literals.joined(separator: "\0") + "\0").utf8)
    section(32 + 152, "__TEXT", "__const", start: constants)
    while image.count % 8 != 0 { image.append(0) }
    let records = image.count
    for (path, (offset, length)) in zip(paths, files) {
        for line in linesByPath[path] ?? lines {
            let i = image.count
            image.append(Data(repeating: 0, count: 24))
            put(base + UInt64(offset), at: i)
            put(UInt64(length), at: i + 8)
            put(line, at: i + 16)
            put(column, at: i + 20)
        }
    }
    segment(32, "__TEXT", 0..<records, sections: 2)
    segment(32 + 232, "__DATA_CONST", records..<image.count, sections: 1)
    section(32 + 232 + 72, "__DATA_CONST", "__const", start: records)
    try image.write(to: bundle.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable))
}

@Test func documentationAndCoincidentalReferencesAreNotCompilerLocations() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Documentation")
    let doc = "source=//docs.example.org/gpui-0.3.0/src/app.rs"
    let app = "/構築/gpui/src/app.rs", scene = "/構築/gpui/src/scene.rs"
    let constants = cstrings("gpui::app::App")
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(doc, app, scene),
                   constants: constants) == .native)
    for (sources, lines) in [([app, app], [12, 13]), ([app, scene], [12, 12]),
                             ([app, scene], [0, 32]), ([app, "other/src/lib.rs"], [12, 13])] {
        try writeLocations(sources, in: bundle, lines: lines.map(UInt32.init), literals: ["gpui::app::App"])
        #expect(detect(bundle, libraries: reader(appKit), cstrings: AppRuntimeDetector.cstrings(at:),
                       constants: constants) == .native)
    }
    try writeLocations([app, scene], in: bundle, literals: ["gpui::app::App"], linesByPath: [scene: [35]])
    #expect(detect(bundle, libraries: reader(appKit), constants: constants) == .native)
    try writeLocations([app, scene], in: bundle, column: 0, literals: ["gpui::app::App"])
    #expect(detect(bundle, libraries: reader(appKit), constants: constants) == .native)
    try writeLocations([app, scene], in: bundle, literals: ["gpui::app::App"])
    #expect(detect(bundle, libraries: reader(appKit), cstrings: AppRuntimeDetector.cstrings(at:),
                   constants: constants) == .gpui)
}

@Test func gpuiIsReadFromTheCratePathsInTheExecutable() throws {
    // The three shapes found in the installed apps: Zed's own workspace, a git
    // checkout of Zed's repo (Reviu, Waku), and the crates.io fork (Herdr, disktree).
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Editor")
    for path in [
        "crates/gpui/src/app.rs",
        "/build/project//crates/gpui/src/window.rs",
        "/build/project/gpui-0.3.0//src/window.rs",
        "/build/my project/gpui-0.3.0///src//window.rs",
        "registry/gpui-0.3.0/src/app/async_context.rs",
        "registry/gpui-fast-0.1.9/src/scene.rs",
        "/Users/ci/.cargo/git/checkouts/zed-0123456789abcdef/f5ee27f/crates/gpui/src/window.rs",
        "/Users/ci/.cargo/registry/src/index.crates.io-0123456789abcdef/gpui-pre-0.3.6/src/app.rs",
    ] {
        try writeLocations([path, "crates/gpui/src/lib.rs"], in: bundle, literals: ["gpui::app::App"])
        #expect(detect(bundle, libraries: reader(appKit), cstrings: AppRuntimeDetector.cstrings(at:),
                       constants: cstrings("gpui::app::App")) == .gpui, "\(path)")
    }
}

@Test func eguiIsReadFromTheCratePathsInTheExecutable() throws {
    // crates.io (the *Craft apps) and a git checkout (Spotifast).
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Painter")
    for path in [
        "/Users/ci/.cargo/registry/src/index.crates.io-0123456789abcdef/egui-0.36.2/src/context.rs",
        "/Users/ci/.cargo/git/checkouts/egui-0123456789abcdef/ba6790f/crates/egui/src/ui.rs",
    ] {
        try writeLocations([path, "crates/egui/src/lib.rs"], in: bundle, literals: ["egui::context::Context"])
        #expect(detect(bundle, libraries: reader(appKit), cstrings: AppRuntimeDetector.cstrings(at:),
                       constants: cstrings("egui::context::Context")) == .egui, "\(path)")
    }
}

@Test func aSourcePathAndItsUIImplementationMustAgree() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("SourceBrowser")
    let gpui = "crates/gpui/src/app.rs", egui = "/registry/egui-0.33.3/src/context.rs"
    let app = "gpui::app::App", context = "egui::context::Context"
    let gpuiFiles = [gpui, "gpui/src/scene.rs"], eguiFiles = [egui, "egui/src/ui.rs"]
    try writeLocations(gpuiFiles + eguiFiles, in: bundle, literals: [app, context])
    for (path, other) in [(gpui, context), (egui, app)] {
        #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(path), constants: { _ in nil }) == .native)
        #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(path, app, context),
                       constants: cstrings(other)) == .native)
    }
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(gpui, egui),
                   constants: cstrings(context)) == .egui)
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(gpui, egui),
                   constants: cstrings(app, context)) == nil)
    for (files, other, literal, expected) in [(gpuiFiles, eguiFiles, app, AppRuntime.gpui),
                                               (eguiFiles, gpuiFiles, context, AppRuntime.egui)] {
        try writeLocations(files, in: bundle, literals: [app, context], unreferenced: other)
        #expect(detect(bundle, libraries: reader(appKit)) == expected)
        try writeLocations(files + other, in: bundle, literals: [literal])
        #expect(detect(bundle, libraries: reader(appKit), constants: cstrings(app, context)) == expected)
    }
}

@Test func lookalikeCratePathsStayNative() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Plain")
    try writeLocations(["gpui/src/app.rs", "gpui/src/lib.rs", "egui/src/ui.rs", "egui/src/lib.rs"],
                       in: bundle, literals: ["gpui::app::App", "egui::context::Context"])
    for path in [
        "/src/herdr-gpui/src/main.rs",      // an app's own crate merely ending in "gpui"
        "/usr/share/gpuinfo/devices",       // "/gpui" followed by neither "/src/" nor "-"
        "/notes/egui",                      // the name alone, at the end of a string
    ] {
        #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(path)) == .native, "\(path)")
    }
    // And no strings at all is no evidence.
    #expect(detect(bundle, libraries: reader(appKit), cstrings: { _ in nil }) == .native)
}

@Test func unrelatedRustPathsCannotDisplaceTauriOrEgui() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Shell")
    let egui = ["/registry/egui-0.33.3/src/context.rs", "egui/src/ui.rs"]
    let implementations = ["egui::context::Context", "gpui::app::App"]
    for path in [
        "source=//docs.example.org/gpui-0.3.0/src/app.rs",
        "Documentation: //docs.example.org/gpui-0.3.0/src/app.rs",
        "See //docs.example.org/gpui/src/app.rs",
        "//docs.example.org/gpui-0.3.0/src/app.rs", "//docs.example.org/egui/src/context.rs",
        "/images/gpui-logo.png", "https://example.org/egui-guide",
        "https://example.org/gpui-0.3.0/src/app.rs", "/build/gpui-demo/src/main.rs",
        "/repo/egui-wgpu-0.33.3/src/lib.rs", "/gpui-0.3.0/src/", "/gpui/src/icon.png",
        "/gpui-pre-demo/src/main.rs", "/gpui-0.3.0/other/src/main.rs",
    ] {
        // The documentation and the legitimate crate share one image.
        // Give even the misleading path real records, not just a string.
        try writeLocations(tauriFiles + [path], in: bundle, literals: implementations, linksWebKit: true)
        #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                       tauriProof: { _ in true }) == .tauri, "\(path)")
        try writeLocations(egui + [path], in: bundle, literals: implementations)
        #expect(detect(bundle, libraries: reader(appKit)) == .egui, "\(path)")
        #expect(!AppRuntimeDetector.containsCratePath(Data((path + "\0").utf8), "gpui"))
        #expect(!AppRuntimeDetector.containsCratePath(Data((path + "\0").utf8), "egui"))
    }
}

@Test func aLocationHasOneOwnerAndOneSourceIdentity() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Vendored")
    for owner in ["tauri/src/vendor/tauri-runtime-wry", "tauri-2.13.1/src/vendor/other"] {
        let paths = ["app.rs", "lib.rs"].map { "/build/\(owner)/src/" + $0 }
        try writeLocations(paths, in: bundle, linksWebKit: true)
        #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                       tauriProof: { _ in true }) == .native)
        #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    }
    let backend = "/build/tauri/src/vendor/tauri-runtime-wry/src/lib.rs"
    try writeLocations(tauriFiles + [backend], in: bundle, linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .tauri)
    for alias in ["gpui//src//app.rs", "gpui/src/./app.rs", "/build/gpui/src/app.rs"] {
        try writeLocations(["gpui/src/app.rs", alias], in: bundle, literals: ["gpui::app::App"])
        #expect(detect(bundle, libraries: reader(appKit)) == .native)
    }
    for prefix in ["href=\"", "(", "label='", "["] {
        let path = Data((prefix + "//docs.example.org/wry-0.55.1/src/wkwebview/mod.rs\0").utf8)
        #expect(!AppRuntimeDetector.containsCratePath(path, "wry", source: "wkwebview/"))
    }
}

@Test func aPartialPrefilterCannotHideAConflictOrABrokenBackend() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Replacement")
    let gpui = ["gpui/src/app.rs", "gpui/src/window.rs"]
    try writeLocations(gpui + ["egui/src/lib.rs", "egui/src/ui.rs"], in: bundle,
                       literals: ["gpui::app::App", "egui::context::Context"])
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(gpui[0])) == .native)
    #expect(detect(bundle, libraries: reader(appKit)) == nil)
    let runtime = "tauri-runtime-wry/src/lib.rs"
    try writeLocations(tauriFiles, in: bundle, unreferenced: [runtime], linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }, cstrings: cstrings(tauriFiles[0])) == .native)
    try writeLocations(["tauri/src/app.rs", "tauri/src/lib.rs"], in: bundle,
                       unreferenced: tauriFiles, linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }) == .native)
}

@Test func aRuntimeTheBundleShipsOutranksCratePaths() throws {
    // An Electron app whose helper binary happened to carry egui is still Electron.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.electron("Shell")
    let helper = try builder.app("Helper")
    try writeLocations(["/egui-0.36.2/src/lib.rs", "egui/src/ui.rs"], in: helper,
                       literals: ["egui::context::Context"])
    #expect(detect(helper, libraries: reader(appKit)) == .egui)
    try FileManager.default.moveItem(at: helper, to: bundle.appendingPathComponent("Contents/Frameworks/Helper.app"))
    #expect(detect(bundle, libraries: imports) == .electron)
}

// MARK: - NSH, from its payload directory and the runner's crate paths

private let nshCoreFiles = ["crates/nsh-core/src/fenwick.rs", "crates/nsh-core/src/core/mod.rs"]
private let nshPlatformFiles = ["crates/nsh-platform-macos/src/app.rs", "crates/nsh-platform-macos/src/surface.rs"]
private let nshEntry = "run_app must be called on the main thread"

/// The C strings of nsh 0.1.1's two prebuilt runners and of one built from
/// source, as `nsh package` left them in real bundles.
private func nshAppKitRunner() -> AppRuntimeDetector.CStringReader {
    cstrings("crates/nsh-core/src/fenwick.rs", "crates/nsh-platform-macos/src/surface.rs")
}
private func nshGPUIRunner() -> AppRuntimeDetector.CStringReader {
    cstrings(
        "/Users/runner/work/nsh/nsh/crates/nsh-core/src/fenwick.rs",
        "nsh-platform-gpui/src/view.rs",
        "/Users/runner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/gpui-fast-0.1.9/src/scene.rs")
}
private func nshSourceRunner() -> AppRuntimeDetector.CStringReader {
    cstrings("/Users/dev/nsh/crates/nsh-core/src/core/mod.rs")
}

@Test func aPackagedNSHAppIsNSHWhicheverRunnerItShips() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Counter", files: ["Resources/nsh/app.json", "Resources/nsh/bundle.nshc"])
    let gpui = ["gpui-fast-0.1.9/src/scene.rs", "gpui-fast-0.1.9/src/app.rs"]
    for (runner, files) in [(nshAppKitRunner(), nshPlatformFiles), (nshGPUIRunner(), gpui),
                            (nshSourceRunner(), [])] {
        try writeLocations(nshCoreFiles + files, in: bundle, literals: ["gpui::app::App"])
        #expect(detect(bundle, libraries: reader(appKit), cstrings: runner) == .nsh)
        #expect(detect(bundle, libraries: reader(appKit)) == .nsh)
    }
}

@Test func aPureRustNSHAppWithoutCompiledTSXIsStillNSH() throws {
    // The NSH packager writes app.json even when it omits compiled TSX.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Counter", files: ["Resources/nsh/app.json"])
    try writeLocations(nshCoreFiles, in: bundle)
    #expect(detect(bundle, libraries: reader(appKit), cstrings: nshAppKitRunner()) == .nsh)
    try writeLocations(nshPlatformFiles, in: bundle, unreferenced: nshCoreFiles)
    #expect(detect(bundle, libraries: reader(appKit)) == .native)
}

// sysmon 0.1.6 and OmaSend 0.2.2 call the standalone Rust run_app API
// directly. Their release archives contain no Resources/nsh directory.
@Test func standaloneRustNSHAppsNeedNoPackagerManifest() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("RustApp")
    let paths = [
        ("/Users/runner/.cargo/git/checkouts/nsh-9218b667fc8c8325/76fa8a7/crates/nsh-core/src/core/mod.rs",
         "/Users/runner/.cargo/git/checkouts/nsh-9218b667fc8c8325/76fa8a7/crates/nsh-platform-macos/src/app.rs"),
        ("/Users/runner/.cargo/registry/src/index/nsh-core-0.4.0/src/core/mod.rs",
         "/Users/runner/.cargo/registry/src/index/nsh-platform-macos-0.4.0/src/app.rs")
    ]
    for (core, platform) in paths {
        try writeLocations([core, nshCoreFiles[0], platform, nshPlatformFiles[1]], in: bundle, literals: [nshEntry])
        #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(
            core, platform), constants: cstrings(nshEntry)) == .nsh)
    }
}

@Test func standaloneNSHProofNeedsTheCorePlatformAndEntryPointTogether() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Host")
    let core = "crates/nsh-core/src/core/mod.rs"
    let platform = "crates/nsh-platform-macos/src/app.rs"
    let entry = nshEntry
    try writeLocations(nshCoreFiles + nshPlatformFiles, in: bundle, literals: [entry])
    for evidence in [[core, platform], [core, entry], [platform, entry], [entry]] {
        #expect(detect(bundle, libraries: reader(appKit), cstrings: { _ in
            Data((evidence.filter { $0 != entry }.joined(separator: "\0") + "\0").utf8)
        }, constants: { _ in evidence.contains(entry) ? Data(entry.utf8) : nil }) == .native)
    }
    for (present, absent) in [(nshCoreFiles, nshPlatformFiles), (nshPlatformFiles, nshCoreFiles)] {
        try writeLocations(present, in: bundle, literals: [entry], unreferenced: absent)
        #expect(detect(bundle, libraries: reader(appKit)) == .native)
    }
    try writeLocations(nshCoreFiles + nshPlatformFiles, in: bundle, unreferenced: [entry])
    #expect(detect(bundle, libraries: reader(appKit), constants: cstrings(entry)) == .native)
    // Merely embedding AppView does not link run_app's panic message.
    try writeLocations(nshCoreFiles + nshPlatformFiles + ["crates/gpui/src/scene.rs", "crates/gpui/src/app.rs"],
                       in: bundle, literals: ["gpui::app::App"])
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(
        core, platform, "crates/gpui/src/scene.rs"), constants: cstrings("gpui::app::App")) == .gpui)
}

@Test func nshNeedsBothItsPayloadAndItsCrate() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    // A GPUI app embedding NSH's `AppView` links the crate and ships no payload:
    // it is a GPUI app.
    let embedding = try builder.app("Host")
    try writeLocations(nshCoreFiles + ["gpui-fast-0.1.9/src/scene.rs", "gpui-fast-0.1.9/src/app.rs"],
                       in: embedding, literals: ["gpui::app::App"])
    #expect(detect(embedding, libraries: reader(appKit), cstrings: nshGPUIRunner(),
                   constants: cstrings("gpui::app::App")) == .gpui)
    try writeLocations(nshCoreFiles + nshPlatformFiles, in: embedding)
    #expect(detect(embedding, libraries: reader(appKit), cstrings: nshAppKitRunner()) == .native)
    // The manifest alone cannot override a negative candidate scan.
    let lookalike = try builder.app("Other", files: ["Resources/nsh/app.json"])
    try writeLocations(nshCoreFiles, in: lookalike)
    #expect(detect(lookalike, libraries: reader(appKit), cstrings: cstrings("/Users/dev/other/src/main.rs")) == .native)
    #expect(detect(lookalike, libraries: reader(appKit), cstrings: { _ in nil }) == .native)
}

// MARK: - Python apps drawing with Qt

@Test func aPythonAppShippingPyQtIsQt() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    // PyInstaller (Picard, Electrum): the binding sits beside Python in Frameworks.
    let pyinstaller = try builder.app("Tagger", frameworks: ["Python.framework", "PyQt6"])
    #expect(detect(pyinstaller, libraries: reader(appKit)) == .qt)
    // Briefcase (Anki): the binding is among the app's packages in Resources.
    let briefcase = try builder.app(
        "Cards", frameworks: ["Python.framework"], directories: ["Resources/app_packages/PyQt6"])
    #expect(detect(briefcase, libraries: reader(appKit)) == .qt)
    let pyqt5 = try builder.app("Older", frameworks: ["Python.framework"], directories: ["Resources/PyQt5"])
    #expect(detect(pyqt5, libraries: reader(appKit)) == .qt)
}

@Test func pyQtWithoutPythonOrPythonWithoutPyQtIsNotQt() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let pythonOnly = try builder.app("Script", frameworks: ["Python.framework"])
    #expect(detect(pythonOnly, libraries: reader(appKit)) == .native)
    let bindingOnly = try builder.app("Stray", directories: ["Resources/PyQt6"])
    #expect(detect(bindingOnly, libraries: reader(appKit)) == .native)
}

// MARK: - Load-command rules

private let tauriFiles = ["/registry/tauri-2.13.1/src/webview/plugin.rs", "/registry/tauri-2.13.1/src/lib.rs"]

@Test func tauriVersionBelongsToTheVerifiedCoreLocations() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("VersionOwner")
    let workspace = tauriFiles.map { $0.replacingOccurrences(of: "tauri-2.13.1", with: "tauri") }
    let older = tauriFiles.map { $0.replacingOccurrences(of: "2.13.1", with: "1.6.7") }
    let backend = "/registry/tauri-runtime-wry-2.14.0/src/lib.rs"
    let doc = "https://docs.example.org/tauri-9.9.9/src/lib.rs"
    for (files, version): ([String], String?) in [
        (workspace, nil), (tauriFiles, "2.13.1"), (older + tauriFiles, nil),
        ([older[0]] + tauriFiles, "2.13.1"), (tauriFiles + workspace, nil),
    ] {
        try writeLocations([doc] + files + [backend], in: bundle, linksWebKit: true)
        #expect(detect(bundle, libraries: reader(appKit, webKit)) == .tauri)
        #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true) == version)
        #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == version)
    }
    // A single source from each of two versions proves neither one.
    try writeLocations([older[0], tauriFiles[1], backend], in: bundle, linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true) == nil)
}

@Test func tauriBadgeDoesNotSettleLateVersionOrHigherPriorityEvidence() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("MixedRecords")
    let backend = "/registry/tauri-runtime-wry-2.14.0/src/lib.rs"
    let old = tauriFiles.map { $0.replacingOccurrences(of: "2.13.1", with: "1.6.7") }
    let filler = "/registry/other-0.1.0/src/lib.rs"
    let paths = tauriFiles + [backend, filler]
    // Both the backend and a complete core pair precede the next records
    // window. The badge is already proven, the version is not.
    let padding: [String: [UInt32]] = [filler: Array(repeating: 12, count: 3_000)]
    for (late, expected): ([String], String?) in [(old, nil), ([old[0]], "2.13.1")] {
        try writeLocations(paths + late, in: bundle, linksWebKit: true, linesByPath: padding)
        #expect(detect(bundle, libraries: reader(appKit, webKit)) == .tauri)
        #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == nil)
        #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true) == expected)
        #expect(detect(bundle, libraries: reader(appKit, webKit)) == .tauri)
        #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == expected)
    }
    try writeLocations(paths + nshCoreFiles + nshPlatformFiles, in: bundle,
                       literals: [nshEntry], linksWebKit: true, linesByPath: padding)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .nsh)
}

@Test func aRestoredExecutableDoesNotReviveAnInvalidReading() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let registry = try builder.app("Registry"), other = try builder.app("Other")
    let bundle = try builder.app("Link")
    let bin = "Contents/MacOS/Stub"
    let link = bundle.appendingPathComponent(bin)
    try writeLocations(tauriFiles, in: registry, linksWebKit: true)
    func point(to app: URL) throws {
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app.appendingPathComponent(bin))
    }
    try point(to: registry)
    let images = AppRuntimeDetector.Images()
    let original = try #require(images.image(at: link))
    try point(to: other)
    #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true, pinned: original) == nil)
    try point(to: registry)
    #expect(!original.isCurrent)
    let selection = AppRuntimeDetector.Reading(runtime: .gpui, frameworks: [.appKit], binary: link)
    let result = images.validated(selection)
    #expect(result.runtime == nil && result.binary == nil && result.frameworks.isEmpty)
    #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true) == "2.13.1")
}

@Test func customTauriBundlesNeedBothCratesAndWebKit() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Custom")
    let tauri = tauriFiles[0]
    let runtime = "/registry/tauri-runtime-wry-2.14.0/src/lib.rs"
    let wry = "/registry/wry-0.55.1/src/wkwebview/mod.rs"
    try writeLocations(tauriFiles + [runtime], in: bundle, linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, webKit), cstrings: cstrings(tauri, runtime)) == .tauri)
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(tauri, runtime)) == .native)
    for lone in [tauri, runtime, wry] {
        #expect(detect(bundle, libraries: reader(appKit, webKit), cstrings: cstrings(lone, wry)) == .native)
    }
    try writeLocations(tauriFiles + [runtime], in: bundle, linksWebKit: true, linesByPath: [runtime: [12, 12]])
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    try writeLocations(tauriFiles + [runtime], in: bundle)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    try writeLocations([tauri, runtime, wry], in: bundle, unreferenced: [tauriFiles[1]], linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    try writeLocations(tauriFiles + [wry], in: bundle, unreferenced: [runtime], linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, webKit)) == .native)
    // A runtime candidate without records must not slip through the legacy branch.
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }) == .native)
}

@Test func detectsTauriFromCargoBundleMarkersPlusWebKitPlusTheCrate() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Shell")
    try writeLocations(tauriFiles, in: bundle, linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }) == .tauri)
    try writeLocations(tauriFiles, in: bundle)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }) == .native)
    try writeLocations(["other/src/lib.rs", "other/src/ui.rs"], in: bundle,
                       unreferenced: tauriFiles, linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in true }) == .native)
}

@Test func cargoBundledAppsWithoutAWebViewAreNativeNotTauri() throws {
    // Warp and Zed carry the same tauri-bundler plist pair and draw their own
    // windows. Without this split they would both be mislabeled Tauri.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Terminal")
    try writeLocations(tauriFiles, in: bundle, linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit),
                   tauriProof: { _ in true }) == .native)
}

@Test func aWebKitLinkAloneIsNotTauri() throws {
    // Plenty of native apps embed a WKWebView (Raycast does). The packager
    // fingerprint has to be there too.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Native")
    try writeLocations(tauriFiles, in: bundle, linksWebKit: true)
    #expect(detect(bundle, libraries: reader(appKit, swiftUI, webKit),
                   tauriProof: { _ in true }) == .native)
}

@Test func aCargoBundledWebViewAppWithoutTheTauriCrateIsNative() throws {
    // A negative result from the legacy proof still vetoes a core-only candidate.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Broker")
    try writeLocations(tauriFiles, in: bundle, linksWebKit: true)
    #expect(detect(bundle, plist: cargoBundlePlist(), libraries: reader(appKit, webKit),
                   tauriProof: { _ in false }) == .native)
}

@Test func theTauriProofIsAskedOnlyAboutCargoBundledWebViewApps() throws {
    // The proof reads a whole executable, so what keeps it affordable during a scan
    // of the entire library is that almost nothing reaches it. If a later edit
    // moved the rule above the cheap filters, every app on the machine would pay —
    // and nothing about the *verdicts* would change, so only this notices.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    final class Counter: @unchecked Sendable { var asked = 0 }
    let counter = Counter()
    let proof: AppRuntimeDetector.TauriProof = { _ in counter.asked += 1; return true }

    // An Electron app, a Qt app, a plain native one, and a cargo-bundled app that
    // links no WebView: four shapes, none of them a candidate.
    _ = detect(try builder.electron("Editor"), plist: cargoBundlePlist(),
               libraries: imports, tauriProof: proof)
    _ = detect(try builder.app("Viewer", frameworks: ["QtCore.framework"]),
               libraries: reader(appKit), tauriProof: proof)
    _ = detect(try builder.app("Plain"), libraries: reader(appKit, swiftUI), tauriProof: proof)
    _ = detect(try builder.app("Terminal"), plist: cargoBundlePlist(),
               libraries: reader(appKit), tauriProof: proof)
    #expect(counter.asked == 0)

    let shell = try builder.app("Shell")
    try writeLocations(tauriFiles, in: shell, linksWebKit: true)
    _ = detect(shell, libraries: reader(appKit, webKit), tauriProof: proof)
    _ = detect(shell, plist: cargoBundlePlist(), libraries: reader(appKit), tauriProof: proof)
    #expect(counter.asked == 0)
    _ = detect(shell, plist: cargoBundlePlist(),
               libraries: reader(appKit, webKit), tauriProof: proof)
    #expect(counter.asked == 1)
}

// MARK: - The proof, through the real reader

@Test func theRealProofReadsTheCratePathOutOfTheBinary() throws {
    // End to end through `RuntimeVersion.carriesTauriCrate`, the closure production
    // actually passes — the injected proofs above would keep passing if it broke.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app(
        "Shell",
        executableContents: "junk/Users/x/.cargo/registry/src/index/tauri-2.11.1/src/lib.rsmore")
    #expect(RuntimeVersion.carriesTauriCrate(bundleAt: bundle))
    #expect(AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: cargoBundlePlist(),
        linkedLibraries: reader(appKit, webKit)) == .native)
    try writeLocations(tauriFiles, in: bundle, linksWebKit: true)
    #expect(AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: cargoBundlePlist(),
        linkedLibraries: reader(appKit, webKit)) == .tauri)
}

@Test func theProofIsPaidForOncePerBinaryNotOncePerScan() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app(
        "Shell", executableContents: "registry/src/index/tauri-2.11.1/src/lib.rs")
    #expect(RuntimeVersion.carriesTauriCrate(bundleAt: bundle))
    #expect(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == "2.11.1")
}

@Test func theRealProofRejectsAWryOnlyBinary() throws {
    // The same shape with Longbridge's contents: wry is there, the framework crate
    // is not. `tauri-runtime-wry-2.11.4` is included deliberately — it contains the
    // needle as a substring and must not be read as the crate.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app(
        "Broker",
        executableContents: "registry/src/index/lb-wry-0.53.3/src/lib.rs "
            + "and tauri-runtime-wry-2.11.4/src/lib.rs")
    #expect(!RuntimeVersion.carriesTauriCrate(bundleAt: bundle))
    #expect(AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: cargoBundlePlist(),
        linkedLibraries: reader(appKit, webKit)) == .native)
}

@Test func detectsCatalyst() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Ported")
    #expect(detect(bundle, libraries: reader(catalystUIKit, appKit)) == .catalyst)
}

@Test func detectsNativeFromEitherUIFramework() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Menu")
    #expect(detect(bundle, libraries: reader(appKit)) == .native)
    #expect(detect(bundle, libraries: reader(swiftUI)) == .native)
}

// MARK: - What the binary links

@Test func namesTheFrameworksItFinds() {
    #expect(AppRuntimeDetector.frameworks(in: [appKit, swiftUI]).names == ["AppKit", "SwiftUI"])
    #expect(AppRuntimeDetector.frameworks(in: [catalystUIKit]).names == ["UIKit"])
    // The Swift runtime is linked by most of these apps and is not a framework;
    // the set holds frameworks, so it is not in here.
    #expect(AppRuntimeDetector.frameworks(in: ["/usr/lib/swift/libswiftCore.dylib"]).names == [])
    #expect(AppRuntimeDetector.frameworks(in: ["/usr/lib/libSystem.B.dylib"]).names == [])
}

@Test func theNameOrderIsFixed() {
    // A set has no order; a row that reshuffled its own description between
    // launches would look like it had changed its mind about the app.
    let all = AppRuntimeDetector.frameworks(in: [swiftUI, appKit, catalystUIKit])
    #expect(all.names == ["AppKit", "SwiftUI", "UIKit"])
}

@Test func swiftUIWithoutAppKitIsStillNative() throws {
    // Not hypothetical: a demo app built for this question links SwiftUI and no
    // AppKit at all, which is why the runtime stays one label and the frameworks
    // stay a set. (It used to add that no shipping app on the author's machine
    // did — true when written, uncheckable by anyone else, and the demo app is
    // the evidence that matters either way.)
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Pure")
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false,
        infoPlist: ["CFBundleExecutable": "Stub"],
        linkedLibraries: reader(swiftUI, "/usr/lib/swift/libswiftCore.dylib"))
    #expect(reading.runtime == .native)
    #expect(reading.frameworks.names == ["SwiftUI"])
}

@Test func aCatalystReadingCarriesUIKit() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Ported")
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false,
        infoPlist: ["CFBundleExecutable": "Stub"],
        linkedLibraries: reader(catalystUIKit, appKit))
    #expect(reading.runtime == .catalyst)
    #expect(reading.frameworks.contains(.uiKit))
}

@Test func anElectronBundleStillReportsWhatItLinks() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.electron("Editor")
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "Stub"])
    #expect(reading.runtime == .electron)
    #expect(reading.frameworks == .appKit)
}

@Test func aWrappedIOSAppReportsNoFrameworksRatherThanGuessing() throws {
    // Its executable is inside the wrapper, not where every other bundle keeps
    // one, so nothing was read and nothing is claimed.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = builder.root.appendingPathComponent("Wrapped.app")
    try FileManager.default.createDirectory(
        at: bundle.appendingPathComponent("Wrapper"), withIntermediateDirectories: true)
    let reading = AppRuntimeDetector.read(bundleAt: bundle, isiOSAppOnMac: true, infoPlist: [:])
    #expect(reading.runtime == .iOSApp)
    #expect(reading.frameworks.isEmpty)
}

// MARK: - A wrapper whose interface is a nested bundle

@Test func dockerDelegatesToItsDesktopWithNoFrameworksDirectory() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    try FileManager.default.removeItem(at: wrapper.appendingPathComponent("Contents/Frameworks"))
    #expect(detect(wrapper, plist: DesktopFixture.dockerInfo, libraries: imports) == .electron)
}

@Test func aWrapperThatShipsFrameworksOfItsOwnIsNotReadFromANestedBundle() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.app("WeChatish", frameworks: ["Sparkle.framework"])
    try DesktopFixture.write(MachO.image([.loadDylib(appKit)]), in: host, at: "MacOS/Stub")
    let subprocess = try builder.app("AppEx")
    try DesktopFixture.chromium(in: subprocess, stem: "AppEx Framework")
    #expect(detect(subprocess, libraries: imports) == .chromium)
    try builder.nest(subprocess, in: host)
    #expect(detect(host, libraries: imports) == .native)
    #expect(AppRuntimeDetector.interfaceBundle(at: host) == host)
}

@Test func optionalElectronChildrenCannotDonateTheirRuntimeOrVersion() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.app("Host")
    try DesktopFixture.write(MachO.image([.loadDylib(appKit)]), in: host, at: "MacOS/Stub")
    let child = try builder.nest(builder.electron("Optional"), in: host)
    #expect(RuntimeVersion.read(.electron, bundleAt: child, scanningBinaries: true) == "42.5.0")
    func checkHost() {
        #expect(detect(host, libraries: imports) == .native)
        #expect(AppRuntimeDetector.interfaceBundle(at: host) == host)
        #expect(RuntimeVersion.read(.electron, bundleAt: host, scanningBinaries: true) == nil)
    }
    checkHost()
    try DesktopFixture.write(Data([1]), in: host, at: "Frameworks/README")
    checkHost()
    try FileManager.default.removeItem(at: host.appendingPathComponent("Contents/Frameworks"))
    checkHost()
    try builder.nest(builder.electron("Another"), in: host)
    checkHost()
}

@Test func aNestedBundleThatProvesNothingLeavesTheLabelWhereItWas() throws {
    // A command-line helper may link a different set of UI frameworks.
    //
    // The two bundles have to link *different* things or this cannot fail: with one
    // reader answering the same list for both, adopting the nested reading and
    // declining it produce the same verdict, and the guard could be deleted for
    // free. Here the outer is Catalyst and the nested is plain native, so an
    // adopted reading changes the answer and the assertion sees it.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.app("Tool")
    try builder.nest(try builder.app("scli"), in: wrapper)
    #expect(detect(wrapper, libraries: reader(byPath: [
        "scli.app": [appKit],
        "Tool.app": [catalystUIKit, appKit],
    ])) == .catalyst)

    // And the other way round, so neither verdict is adopted in either direction.
    let ported = try builder.app("Ported")
    try builder.nest(try builder.app("agent"), in: ported)
    #expect(detect(ported, libraries: reader(byPath: [
        "agent.app": [catalystUIKit, appKit],
        "Ported.app": [appKit],
    ])) == .native)

    let silent = try builder.app("Mystery")
    try builder.nest(try builder.app("mystery-cli"), in: silent)
    #expect(detect(silent, libraries: reader("/usr/lib/libSystem.B.dylib")) == nil)
}

@Test func theNestedReadingIsAdoptedWholeIncludingWhatItLinks() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    let reading = AppRuntimeDetector.read(
        bundleAt: wrapper, isiOSAppOnMac: false, infoPlist: DesktopFixture.dockerInfo)
    #expect(reading.runtime == .electron)
    #expect(reading.frameworks.names == [])
    #expect(reading.binary?.lastPathComponent == "Docker Desktop")
    let outer = AppRuntimeDetector.read(
        bundleAt: wrapper, isiOSAppOnMac: false, infoPlist: DesktopFixture.dockerInfo,
        followingNestedBundle: false)
    #expect(outer.runtime == .native)
    #expect(outer.frameworks == [.appKit, .swiftUI])
}

@Test func theDescentStopsAfterOneLevel() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    let child = wrapper.appendingPathComponent("Contents/MacOS/Docker Desktop.app")
    try FileManager.default.removeItem(at: child.appendingPathComponent("Contents/Frameworks"))
    try builder.nest(builder.electron("Deep"), in: child)
    #expect(detect(wrapper, plist: DesktopFixture.dockerInfo, libraries: imports) == .native)
    #expect(AppRuntimeDetector.interfaceBundle(at: wrapper) == wrapper)
}

@Test func aDesktopLinkBackToTheLauncherCannotDelegate() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    let child = wrapper.appendingPathComponent("Contents/MacOS/Docker Desktop.app")
    try FileManager.default.removeItem(at: child)
    try FileManager.default.createSymbolicLink(at: child, withDestinationURL: wrapper)
    #expect(detect(wrapper, plist: DesktopFixture.dockerInfo, libraries: imports) == .native)
    #expect(AppRuntimeDetector.interfaceBundle(at: wrapper) == wrapper)
}

@Test func theRuntimeVersionIsReadFromTheSameBundleAsTheRuntimeName() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    #expect(AppRuntimeDetector.interfaceBundle(at: wrapper).lastPathComponent == "Docker Desktop.app")
    #expect(RuntimeVersion.read(.electron, bundleAt: wrapper, scanningBinaries: true) == "42.5.0")
}

@Test func anOrdinaryBundleIsItsOwnInterface() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let plain = try builder.electron("Plain")
    #expect(AppRuntimeDetector.interfaceBundle(at: plain) == plain)
    let host = try builder.app("Suite", frameworks: ["QtCore.framework"])
    try builder.nest(builder.electron("Helper"), in: host)
    #expect(AppRuntimeDetector.interfaceBundle(at: host) == host)
}

@Test func aPlainFileNamedLikeABundleDoesNotCountAsOne() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    try Data().write(to: wrapper.appendingPathComponent("Contents/MacOS/uninstall.app"))
    #expect(detect(wrapper, plist: DesktopFixture.dockerInfo, libraries: imports) == .electron)
}

@Test func aTauriVersionIsNeverReadFromANestedBundle() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    let child = wrapper.appendingPathComponent("Contents/MacOS/Docker Desktop.app")
    let executable = child.appendingPathComponent("Contents/MacOS/Docker Desktop")
    var image = try Data(contentsOf: executable)
    image.append(Data("registry/src/index/tauri-2.11.5/src/lib.rs".utf8))
    try image.write(to: executable)
    #expect(AppRuntimeDetector.interfaceBundle(at: wrapper).lastPathComponent == "Docker Desktop.app")
    // Bytes appended to the Electron executable are not compiler locations.
    #expect(RuntimeVersion.read(.tauri, bundleAt: child, scanningBinaries: true) == nil)
    #expect(RuntimeVersion.read(.tauri, bundleAt: wrapper, scanningBinaries: true) == nil)
    // Only the outer program owns these records. Redirecting Tauri's read to
    // the delegated Electron interface would lose its version.
    try writeLocations(tauriFiles, in: wrapper, linksWebKit: true, executable: "com.docker.backend")
    #expect(AppRuntimeDetector.interfaceBundle(at: wrapper).lastPathComponent == "Docker Desktop.app")
    #expect(RuntimeVersion.read(.tauri, bundleAt: wrapper, scanningBinaries: true) == "2.13.1")
}

@Test func competingOrUnlistableOuterFrameworksPreventDelegation() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let wrapper = try builder.docker()
    let frameworks = wrapper.appendingPathComponent("Contents/Frameworks")
    try FileManager.default.createDirectory(at: frameworks.appendingPathComponent("Sparkle.framework"),
                                            withIntermediateDirectories: true)
    func checkHost() {
        #expect(detect(wrapper, plist: DesktopFixture.dockerInfo, libraries: imports) == .native)
        #expect(AppRuntimeDetector.interfaceBundle(at: wrapper) == wrapper)
    }
    checkHost()
    try FileManager.default.removeItem(at: frameworks)
    try Data([1]).write(to: frameworks)
    checkHost()
}

// MARK: - A launcher stub in front of the payload

/// Write another Mach-O stub into a built bundle's `Contents/MacOS`, where the
/// payload beside a launcher lives — and where helpers live too.
private func binary(_ name: String, in bundle: URL) throws -> URL {
    let url = bundle.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
    try Data().write(to: url)
    return url
}

@Test func aLauncherStubIsAnsweredByTheBinaryNamedAfterTheBundle() throws {
    // Audacity's shape: `CFBundleExecutable` is `Wrapper`, a launcher that links
    // libSystem and nothing else and then executes `Contents/MacOS/Audacity`,
    // which is the one linking AppKit. Ships 144 loose dylibs and not one
    // `.framework`, so every layout rule above passes over it too.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Audacity", executable: "Wrapper")
    _ = try binary("Audacity", in: bundle)
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false,
        infoPlist: ["CFBundleExecutable": "Wrapper"],
        linkedLibraries: reader(byPath: ["MacOS/Wrapper": ["/usr/lib/libSystem.B.dylib"],
                                        "MacOS/Audacity": [appKit]]),
        carriesTauriCrate: { _ in false })
    #expect(reading.runtime == .native)
    // The frameworks travel with the verdict: they describe the binary that
    // answered, not the stub that did not.
    #expect(reading.frameworks.names == ["AppKit"])
}

@Test func theRetryReachesCatalystToo() throws {
    // The payload links both, as a Catalyst binary really does, so this pins the
    // order the retry applies the rules in as well as the fact that it reaches
    // them — `.native` would be the answer if the two were swapped. The frameworks
    // are checked through `read` rather than `detect`, since a retry that returned
    // the *stub's* empty set alongside the payload's verdict would pass a check on
    // the runtime alone.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Padded", executable: "Wrapper")
    _ = try binary("Padded", in: bundle)
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false,
        infoPlist: ["CFBundleExecutable": "Wrapper"],
        linkedLibraries: reader(byPath: ["MacOS/Wrapper": ["/usr/lib/libSystem.B.dylib"],
                                        "MacOS/Padded": [catalystUIKit, appKit]]),
        carriesTauriCrate: { _ in false })
    #expect(reading.runtime == .catalyst)
    #expect(reading.frameworks.names == ["AppKit", "UIKit"])
}

@Test func aHelperBesideTheStubIsNotAdopted() throws {
    // Only the binary named after the bundle. `Contents/MacOS` is otherwise where
    // subprocesses and command-line tools live — LibreOffice keeps ten of them
    // beside `soffice` — and any of them would hand a helper's load commands to
    // the app that spawns it.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Suite", executable: "soffice")
    _ = try binary("gengal", in: bundle)
    #expect(detect(bundle, plist: ["CFBundleExecutable": "soffice"],
                   libraries: reader(byPath: ["MacOS/soffice": ["/usr/lib/libSystem.B.dylib"],
                                              "MacOS/gengal": [appKit]])) == nil)
}

@Test func aDirectoryNamedAfterTheBundleIsNotABinary() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Studio", executable: "Wrapper")
    try FileManager.default.createDirectory(
        at: bundle.appendingPathComponent("Contents/MacOS/Studio"), withIntermediateDirectories: true)
    #expect(detect(bundle, plist: ["CFBundleExecutable": "Wrapper"],
                   libraries: reader(byPath: ["MacOS/Wrapper": ["/usr/lib/libSystem.B.dylib"]],
                                     default: [appKit])) == nil)
}

@Test func theTauriProofIsNeverAskedAboutTheRetry() throws {
    // The retry runs the link rules and stops there: the proof is a whole-binary
    // byte search, and a bundle that reached this point has already paid for one
    // read that told it nothing. A Tauri app behind a launcher stub therefore
    // reads as native, which is the direction this file fails in everywhere else.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Shelled", executable: "Wrapper")
    _ = try binary("Shelled", in: bundle)
    var proofAsked = 0
    let runtime = detect(
        bundle,
        plist: ["CFBundleExecutable": "Wrapper", "LSRequiresCarbon": true, "CSResourcesFileMapped": true],
        libraries: reader(byPath: ["MacOS/Wrapper": ["/usr/lib/libSystem.B.dylib"],
                                   "MacOS/Shelled": [appKit, webKit]]),
        tauriProof: { _ in proofAsked += 1; return true })
    #expect(runtime == .native)
    #expect(proofAsked == 0)
}

@Test func atMostOneExtraBinaryIsEverRead() throws {
    // The cost of the retry, pinned. A bundle that reaches a verdict pays nothing,
    // the stub shape pays exactly one more read, and a bundle whose declared
    // executable *is* the one named after it is never read twice — that last one
    // is the whole population of unlabelled apps, so a missing path guard would
    // double the reads for every app the retry cannot help.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    var reads = 0
    func counting(_ answers: [String: Set<String>]) -> AppRuntimeDetector.LibraryReader {
        { url in reads += 1; return answers.first { url.path.contains($0.key) }?.value ?? [] }
    }

    let plain = try builder.app("Native", executable: "Native")
    #expect(detect(plain, plist: ["CFBundleExecutable": "Native"],
                   libraries: counting(["MacOS/Native": [appKit]])) == .native)
    #expect(reads == 1)

    reads = 0
    let stubbed = try builder.app("Wrapped", executable: "Wrapper")
    _ = try binary("Wrapped", in: stubbed)
    #expect(detect(stubbed, plist: ["CFBundleExecutable": "Wrapper"],
                   libraries: counting(["MacOS/Wrapped": [appKit]])) == .native)
    #expect(reads == 2)

    // Case, not spelling: on a case-insensitive volume — the default for both
    // `/Applications` and the directory these fixtures are built in — `cased` and
    // `Cased` are one file, and comparing the two paths as strings says they are
    // two. The population this matters for is cargo-bundled apps, which routinely
    // ship a lowercase `CFBundleExecutable` beside a capitalized bundle.
    reads = 0
    let cased = try builder.app("Cased", executable: "cased")
    #expect(detect(cased, plist: ["CFBundleExecutable": "cased"],
                   libraries: counting([:])) == nil)
    #expect(reads == 1)

    // A second name for the same file, which `fileExists` follows and a path
    // comparison does not see. Real bundles carry these — LibreOffice ships three
    // in `Contents/MacOS`.
    reads = 0
    let linked = try builder.app("Linked", executable: "Stub")
    try FileManager.default.createSymbolicLink(
        at: linked.appendingPathComponent("Contents/MacOS/Linked"),
        withDestinationURL: linked.appendingPathComponent("Contents/MacOS/Stub"))
    #expect(detect(linked, libraries: counting([:])) == nil)
    #expect(reads == 1)

    reads = 0
    let mystery = try builder.app("Mystery", executable: "Mystery")
    #expect(detect(mystery, plist: ["CFBundleExecutable": "Mystery"],
                   libraries: counting([:])) == nil)
    #expect(reads == 1)
}

// MARK: - Failing closed

@Test func unrecognizedBundlesReportNothingRatherThanNative() throws {
    // A launcher shell script, a Python app, a C++ app linking neither AppKit nor a
    // bundled toolkit. "No badge" is the honest answer; defaulting to `.native`
    // would put a confident wrong label on every one of them.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Mystery")
    #expect(detect(bundle, libraries: reader("/usr/lib/libSystem.B.dylib")) == nil)
}

@Test func anUnreadableExecutableIsNotGuessedAt() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Broken")
    #expect(detect(bundle, libraries: { _ in nil }) == nil)
    let headless = try builder.app("Headless", executable: nil)
    #expect(detect(headless, libraries: reader(appKit)) == nil)
}

// MARK: - Finding the executable

/// Reads the binary the detector settled on, which is the thing these cases are
/// about — a wrong or missing choice shows up as an empty reading downstream.
private func binaryName(
    _ bundle: URL,
    plist: [String: Any],
    libraries: @escaping AppRuntimeDetector.LibraryReader = { _ in [] }
) -> String? {
    AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: plist,
        linkedLibraries: libraries, carriesTauriCrate: { _ in false }
    ).binary?.lastPathComponent
}

@Test func aBundleThatNeverDeclaredItsExecutableIsReadFromItsName() throws {
    // Meta's Muse.app (`com.meta.endo`) ships no `CFBundleExecutable` at all and
    // launches fine; `codesign -dv` names `Contents/MacOS/Muse`. Requiring the key
    // cost the entire reading — no binary, so no runtime, no frameworks, no SDK.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Muse", executable: "Muse")
    let libraries = reader(byPath: ["MacOS/Muse": [appKit]])
    #expect(binaryName(bundle, plist: [:], libraries: libraries) == "Muse")
    #expect(detect(bundle, plist: [:], libraries: libraries) == .native)
}

@Test func theNameFallbackDoesNotRescueADeclaredExecutableThatIsMissing() throws {
    // The fallback is for a bundle that never named one, not for a bundle whose
    // named one is gone: a plist that says `Missing` is answered by nothing, even
    // though a file with the bundle's own name is sitting right there.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Stale", executable: "Stale")
    #expect(binaryName(bundle, plist: ["CFBundleExecutable": "Missing"],
                       libraries: reader(appKit)) == nil)
    #expect(detect(bundle, plist: ["CFBundleExecutable": "Missing"],
                   libraries: reader(appKit)) == nil)
}

@Test func theNameFallbackStillRequiresTheFileToBeThere() throws {
    // `Ghost.app` holds only `Contents/MacOS/Other`. Nothing is named, nothing is
    // there under the bundle's own name, and the answer is nothing — not a URL
    // pointing at a file that does not exist, and not the one file that does.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Ghost", executable: "Other")
    #expect(binaryName(bundle, plist: [:], libraries: reader(appKit)) == nil)
    #expect(detect(bundle, plist: [:], libraries: reader(appKit)) == nil)
}

@Test func anEmptyExecutableKeyFallsBackLikeAMissingOne() throws {
    // An empty string is not a name. Left alone it would build
    // `Contents/MacOS/`, and `fileExists` says yes to that directory — so the
    // reading would describe a folder.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Blank", executable: "Blank")
    let libraries = reader(byPath: ["MacOS/Blank": [appKit]])
    #expect(binaryName(bundle, plist: ["CFBundleExecutable": ""],
                       libraries: libraries) == "Blank")
    #expect(detect(bundle, plist: ["CFBundleExecutable": ""],
                   libraries: libraries) == .native)
}

@Test func theNameFallbackUsesTheBundleNameNotCFBundleName() throws {
    // Measured on CFBundle itself (macOS 27, 2026-09-18): given `Dir.app` whose
    // plist says `CFBundleName = Named`, with both files present,
    // `Bundle.executableURL` answers `Dir`; delete `Dir`, leave `Named`, and it
    // answers nil rather than switching. Apple documents the key as required and
    // documents no fallback, so this mirrors what CFBundle does rather than a
    // promise — the two binaries here link different things so the choice is
    // visible in the verdict, not just in the path.
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Dir", executable: "Dir")
    try Data().write(to: bundle.appendingPathComponent("Contents/MacOS/Named"))
    let libraries = reader(byPath: ["MacOS/Dir": [appKit], "MacOS/Named": [catalystUIKit]])
    #expect(binaryName(bundle, plist: ["CFBundleName": "Named"], libraries: libraries) == "Dir")
    #expect(detect(bundle, plist: ["CFBundleName": "Named"], libraries: libraries) == .native)
}

// MARK: - Mach-O reader

@Test func readsLoadCommandsFromARealBinary() throws {
    // /bin/ls is present on every macOS and links libSystem — a fixed fact that
    // exercises the whole header walk rather than a synthesized approximation.
    let libraries = MachOImports.linkedLibraries(at: URL(fileURLWithPath: "/bin/ls"))
    let names = try #require(libraries)
    #expect(names.contains { $0.contains("libSystem") })
}

@Test func findsTheArm64SliceOfAUniversalBinary() throws {
    // /bin/ls ships universal, so its arm64e slice is a real thin image to build a
    // synthetic fat file around. The first slice here is labeled x86_64 and is
    // deliberately garbage: if the reader took the first slice instead of walking
    // the table for arm64, it would come back nil rather than with ls's imports.
    let fatFile = try Data(contentsOf: URL(fileURLWithPath: "/bin/ls"))
    func be32(_ offset: Int) -> Int {
        Int(fatFile[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }
    #expect(be32(0) == 0xcafe_babe, "/bin/ls is expected to be a universal binary")
    var thin: Data?
    for index in 0..<be32(4) {
        let entry = 8 + index * 20
        if be32(entry) == 0x0100_000c {   // CPU_TYPE_ARM64, subtype arm64e included
            thin = fatFile[be32(entry + 8)..<(be32(entry + 8) + be32(entry + 12))]
        }
    }
    let slice = try #require(thin, "no arm64 slice in /bin/ls")

    let alignment = 0x4000
    let decoy = Data(count: alignment)
    let firstOffset = alignment
    let secondOffset = alignment * (1 + (decoy.count + alignment - 1) / alignment) + alignment

    var fat = Data()
    func appendBE(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { fat.append(contentsOf: $0) } }
    appendBE(0xcafe_babe)                      // FAT_MAGIC
    appendBE(2)                                // nfat_arch
    for (cpu, offset, size) in [
        (UInt32(0x0100_0007), firstOffset, decoy.count),     // x86_64 — garbage
        (UInt32(0x0100_000c), secondOffset, slice.count),    // arm64 — the real one
    ] {
        appendBE(cpu)
        appendBE(0)                            // cpusubtype
        appendBE(UInt32(offset))
        appendBE(UInt32(size))
        appendBE(14)                           // align, 2^14
    }
    fat.append(Data(count: firstOffset - fat.count))
    fat.append(decoy)
    fat.append(Data(count: secondOffset - fat.count))
    fat.append(slice)

    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("fat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fatURL = directory.appendingPathComponent("universal")
    let thinURL = directory.appendingPathComponent("thin")
    try fat.write(to: fatURL)
    try slice.write(to: thinURL)

    let fromThin = try #require(MachOImports.linkedLibraries(at: thinURL))
    #expect(fromThin.contains { $0.contains("libSystem") })
    #expect(MachOImports.linkedLibraries(at: fatURL) == fromThin)
}

@Test func refusesFilesThatAreNotMachO() throws {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("junk-\(UUID().uuidString)")
    try Data("#!/bin/sh\nexec something\n".utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    #expect(MachOImports.linkedLibraries(at: tmp) == nil)
    #expect(MachOImports.linkedLibraries(at: URL(fileURLWithPath: "/nope/missing")) == nil)
}

@Test func eachLoadedDylibCarriesTheVersionTheLinkerRecorded() throws {
    // The packed `current_version` is where a bundled toolkit's version survives
    // when it ships as a bare dylib with no Info.plist — Qt's case. /bin/ls links
    // libSystem, whose recorded version is a real three-part number.
    let dylibs = try #require(MachOImports.loadedDylibs(at: URL(fileURLWithPath: "/bin/ls")))
    let libSystem = try #require(dylibs.first { $0.key.contains("libSystem") })
    let parts = libSystem.value.split(separator: ".")
    #expect(parts.count == 3, "expected a packed X.Y.Z, got \(libSystem.value)")
    #expect(parts.allSatisfy { Int($0) != nil })
    #expect(libSystem.value != "0.0.0")
}

@Test func frameworkMatchingIgnoresTheInstallNameSpelling() {
    let libraries: Set<String> = [
        "@rpath/Sparkle.framework/Versions/B/Sparkle",
        "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
    ]
    #expect(MachOImports.links(libraries, framework: "Sparkle"))
    #expect(MachOImports.links(libraries, framework: "AppKit"))
    // Substring, not suffix: "Kit" must not match "AppKit".
    #expect(!MachOImports.links(libraries, framework: "Kit"))
}

@Test func bloodRequiresItsWindowBackendAndRuntime() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.app("Checklist")
    let window = "BloodUiWindowDidFailToEnterFullScreenNotification"
    let runtime = "BLOOD_BACKTRACE"
    let both = cstrings(window, runtime, "")
    #expect(detect(bundle, libraries: reader(appKit), cstrings: both) == .blood)
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(runtime, "")) == .native)
    #expect(detect(bundle, libraries: reader(appKit), cstrings: cstrings(window, "")) == .native)
    #expect(detect(bundle, cstrings: both) != .blood)
}

@Test func desktopImportsMustBelongToTheEngineAndHaveAnApplication() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.electron("Mixed")
    let link = "@rpath/Electron Framework.framework/Electron Framework"
    let commands: [MachO.Command] = [.loadDylib(appKit), .rpath("@executable_path/../Frameworks"), .loadDylib(link)]
    for bytes in [MachO.image(commands),
                  MachO.image(commands, importing: "_ElectronMain", ordinal: 1),
                  MachO.image(commands, importing: "_ElectronMain", ordinal: 3),
                  MachO.image(commands, importing: "_ElectronMainExtra"),
                  MachO.image(commands, importing: "_ElectronMain").dropLast()] {
        try DesktopFixture.write(bytes, in: host, at: "MacOS/Stub")
        #expect(detect(host, libraries: imports) == .native)
        #expect(RuntimeVersion.read(.electron, bundleAt: host, scanningBinaries: false) == nil)
    }
    let confirmed = MachO.image(commands, importing: "_ElectronMain")
    let universal = MachO.fat([(0x0100_0007, MachO.image(commands, cpuType: 0x0100_0007)),
                               (0x0100_000c, confirmed)])
    try DesktopFixture.write(universal, in: host, at: "MacOS/Stub")
    #expect(detect(host, libraries: imports) == .electron)
    try FileManager.default.removeItem(at: host.appendingPathComponent("Contents/Resources/app/index.js"))
    try DesktopFixture.write(Data("app".utf8), in: host, at: "Resources/app.asar")
    #expect(detect(host, libraries: imports) == .native)
}

@Test func embeddedAppsAreDetailsInBothDirectionsAndAreNotFollowedRecursively() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.app("Parent")
    let desktop = try builder.electron("Desktop")
    let child = try builder.app("Document")
    try DesktopFixture.write(MachO.image([.loadDylib(appKit), .loadDylib(swiftUI)]), in: child, at: "MacOS/Stub")
    try builder.nest(child, in: desktop)
    #expect(RuntimeComposition.embeddedApps(.electron, bundleAt: desktop) == [.links([.appKit, .swiftUI])])
    try builder.nest(desktop, in: host)
    #expect(RuntimeComposition.embeddedApps(.native, bundleAt: host) == [.electron])
    try builder.nest(builder.electron("Other"), in: host)
    #expect(RuntimeComposition.embeddedApps(.native, bundleAt: host) == [.electron])
    let wrapper = try builder.docker()
    #expect(RuntimeComposition.embeddedApps(.electron, bundleAt: wrapper).isEmpty)
}

@Test func aChildCannotSupplyMissingResourcesThroughALink() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.electron("Outer")
    let child = try builder.nest(builder.electron("Inner"), in: host)
    let fm = FileManager.default
    let path = "Contents/Resources/app"
    try fm.removeItem(at: host.appendingPathComponent(path))
    try fm.createSymbolicLink(at: host.appendingPathComponent(path),
                              withDestinationURL: child.appendingPathComponent(path))
    #expect(detect(host, libraries: imports) == .native)
    #expect(RuntimeComposition.embeddedApps(.native, bundleAt: host) == [.electron])
    let external = try builder.electron("Separate")
    try fm.removeItem(at: child)
    try fm.createSymbolicLink(at: child, withDestinationURL: external)
    #expect(RuntimeComposition.embeddedApps(.native, bundleAt: host).isEmpty)
}

@Test func anUnpackedElectronDirectoryNeedsItsOwnIndexScript() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let bundle = try builder.electron("Directory")
    let source = bundle.appendingPathComponent("Contents/Resources/app")
    try DesktopFixture.write(Data(#"{"main":"dist"}"#.utf8), in: bundle, at: "Resources/app/package.json")
    #expect(detect(bundle, libraries: imports) == .native)
    let entry = source.appendingPathComponent("dist/index.js")
    try FileManager.default.createDirectory(at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
    let helper = try builder.electron("Other")
    try FileManager.default.createSymbolicLink(at: entry, withDestinationURL:
        helper.appendingPathComponent("Contents/Resources/app/index.js"))
    #expect(detect(bundle, libraries: imports) == .native)
    try FileManager.default.removeItem(at: entry)
    try Data("require('electron')".utf8).write(to: entry)
    #expect(detect(bundle, libraries: imports) == .electron)
}

@Test func dynamicCEFRequiresItsOwnLoaderPathAlongsideTheAPIs() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.app("CEF")
    try DesktopFixture.chromium(in: host)
    let apis = ["cef_initialize", "cef_execute_process", "cef_shutdown"]
    let relative = "Chromium Embedded Framework.framework/Chromium Embedded Framework"
    for wrong in ["../Frameworks/Other.dylib", "../PrivateFrameworks/" + relative, "../Frameworks/" + relative + ".old"] {
        try DesktopFixture.write(MachO.loader(strings: apis + [wrong]), in: host, at: "MacOS/Stub")
        #expect(detect(host, libraries: imports) == .native)
    }
    let unrelated = Data(("../Frameworks\0../Other/" + relative + "\0").utf8)
    try DesktopFixture.write(MachO.loader(strings: apis, constants: unrelated), in: host, at: "MacOS/Stub")
    #expect(detect(host, libraries: imports) == .native)
    for image in [MachO.loader(strings: apis + ["../Frameworks/" + relative]),
                  MachO.loader(strings: apis, constants: Data(("../Frameworks\0" + relative + "\0").utf8))] {
        try DesktopFixture.write(image, in: host, at: "MacOS/Stub")
        #expect(detect(host, libraries: imports) == .chromium)
    }
}

@Test func aNestedAppsFrameworkCannotSatisfyAnEarlierRunPath() throws {
    let builder = try BundleBuilder(); defer { builder.cleanUp() }
    let host = try builder.electron("Outer")
    try builder.nest(builder.electron("Inner"), in: host)
    let image = MachO.image([.loadDylib(appKit), .rpath("@loader_path/Inner.app/Contents/Frameworks"),
                             .rpath("@loader_path/../Frameworks"),
                             .loadDylib("@rpath/Electron Framework.framework/Electron Framework")],
                            importing: "_ElectronMain")
    try DesktopFixture.write(image, in: host, at: "MacOS/Stub")
    #expect(detect(host, libraries: imports) == .native)
    #expect(RuntimeVersion.read(.electron, bundleAt: host, scanningBinaries: false) == nil)
}
