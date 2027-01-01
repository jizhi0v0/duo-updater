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
