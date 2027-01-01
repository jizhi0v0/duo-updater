import Foundation
import Testing
@testable import DuoUpdaterCore

private func archive(_ index: String, payload: Data) -> Data {
    let json = Data(index.utf8)
    let padded = (json.count + 3) / 4 * 4
    var bytes = Data()
    for word in [4, padded + 8, padded + 4, json.count] {
        withUnsafeBytes(of: UInt32(word).littleEndian) { bytes.append(contentsOf: $0) }
    }
    return bytes + json + Data(count: padded - json.count) + payload
}

@Test func anArchiveNeedsAnInBoundsApplicationEntry() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let manifest = Data(#"{"main":"./dist/app.js"}"#.utf8)
    let index = """
    {"files":{"package.json":{"offset":"0","size":\(manifest.count)},
     "dist":{"files":{"app.js":{"offset":"\(manifest.count)","size":1}}}}}
    """
    let data = archive(index, payload: manifest + Data([10]))
    try data.write(to: url)
    #expect(DesktopArchive.containsApplication(url))
    #expect(!DesktopArchive.containsApplication(url, digest: String(repeating: "0", count: 64)))
    #expect(DesktopArchive.containsApplication(url, main: "dist/app.js"))
    #expect(!DesktopArchive.containsApplication(url, main: "other/app.js"))
    #expect(!DesktopArchive.containsApplication(url, main: "../dist/app.js"))
    #expect(!DesktopArchive.containsApplication(url, main: "/dist/app.js"))
    let modification = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
    try archive(index, payload: Data(#"{"main":"./dist/bad.js"}"#.utf8) + Data([10])).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.modificationDate: modification], ofItemAtPath: url.path)
    #expect(!DesktopArchive.containsApplication(url))
    try data.dropLast().write(to: url)
    #expect(!DesktopArchive.containsApplication(url))
    try archive(#"{"files":{}}"#, payload: manifest).write(to: url)
    #expect(!DesktopArchive.containsApplication(url))
    for offset in ["18446744073709551615", "-1", "not a number"] {
        let invalid = index.replacingOccurrences(of: "\"offset\":\"0\"", with: "\"offset\":\"\(offset)\"")
        try archive(invalid, payload: manifest + Data([10])).write(to: url)
        #expect(!DesktopArchive.containsApplication(url))
    }
}

@Test func anUnpackedManifestCanNameAScriptInsideAnArchive() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("app")
    defer { try? FileManager.default.removeItem(at: url) }
    try DesktopFixture.plist(["CFBundleExecutable": "Stub"], in: url)
    try DesktopFixture.electron(in: url)
    let script = archive(#"{"files":{"main.js":{"offset":"0","size":1}}}"#, payload: Data([10]))
    try DesktopFixture.write(script, in: url, at: "Resources/app/ui.asar")
    for (name, expected) in [("ui.asar/main.js", AppRuntime.electron), ("ui.asar/missing.js", .native)] {
        try DesktopFixture.write(Data("{\"main\":\"\(name)\"}".utf8), in: url, at: "Resources/app/package.json")
        let result = AppRuntimeDetector.read(bundleAt: url, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "Stub"])
        #expect(result.runtime == expected)
    }
}

@Test func anExternalMainMustRemainARegularFileInItsOwnArchiveTree() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let url = root.appendingPathComponent("ui.asar")
    let tree = root.appendingPathComponent("ui.asar.unpacked")
    let directory = tree.appendingPathComponent("dist")
    let script = directory.appendingPathComponent("index.js")
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let manifest = Data(#"{"main":"./dist"}"#.utf8)
    let index = """
    {"files":{"package.json":{"offset":"0","size":\(manifest.count)},
     "dist":{"files":{"index.js":{"unpacked":true,"size":1}}},
     "Other.app":{"files":{"index.js":{"unpacked":true,"size":1}}}}}
    """
    try archive(index, payload: manifest).write(to: url)
    #expect(!DesktopArchive.containsApplication(url))
    try Data([10]).write(to: script)
    #expect(DesktopArchive.containsApplication(url))
    #expect(DesktopArchive.containsApplication(url, main: "dist/index"))
    #expect(!DesktopArchive.containsApplication(url, main: "../dist/index.js"))
    #expect(!DesktopArchive.containsApplication(url, main: "dist/index.js\0ignored"))
    try Data([10, 11]).write(to: script, options: .atomic)
    #expect(!DesktopArchive.containsApplication(url))
    try fm.removeItem(at: script)
    try fm.createDirectory(at: script, withIntermediateDirectories: false)
    #expect(!DesktopArchive.containsApplication(url))
    try fm.removeItem(at: script)
    let other = tree.appendingPathComponent("Other.app")
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    let foreign = other.appendingPathComponent("index.js")
    try Data([10]).write(to: foreign)
    #expect(!DesktopArchive.containsApplication(url, main: "Other.app/index.js"))
    try fm.createSymbolicLink(at: script, withDestinationURL: foreign)
    #expect(!DesktopArchive.containsApplication(url))
    try fm.removeItem(at: directory)
    try fm.createSymbolicLink(at: directory, withDestinationURL: other)
    #expect(!DesktopArchive.containsApplication(url))
}

@Test func anExternalPackageIsReadAgainEvenWhenTheArchiveIsUnchanged() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let url = root.appendingPathComponent("app.asar")
    let tree = root.appendingPathComponent("app.asar.unpacked")
    try fm.createDirectory(at: tree, withIntermediateDirectories: true)
    let package = tree.appendingPathComponent("package.json")
    let index = """
    {"files":{"package.json":{"unpacked":true,"size":2},
     "index.js":{"offset":"0","size":1}}}
    """
    try archive(index, payload: Data([10])).write(to: url)
    try Data("{}".utf8).write(to: package)
    #expect(DesktopArchive.containsApplication(url))
    try Data("[]".utf8).write(to: package, options: .atomic)
    #expect(!DesktopArchive.containsApplication(url))
    try Data("{} ".utf8).write(to: package)
    #expect(!DesktopArchive.containsApplication(url))
    try fm.removeItem(at: package)
    #expect(!DesktopArchive.containsApplication(url))
    let external = index.replacingOccurrences(of: #""offset":"0""#, with: #""unpacked":true"#)
    try archive(external, payload: Data()).write(to: url)
    try Data("{}".utf8).write(to: package)
    try Data([10]).write(to: tree.appendingPathComponent("index.js"))
    #expect(DesktopArchive.containsApplication(url))
    let moved = root.appendingPathComponent("other")
    try fm.moveItem(at: tree, to: moved)
    try fm.createSymbolicLink(at: tree, withDestinationURL: moved)
    #expect(!DesktopArchive.containsApplication(url))
}
