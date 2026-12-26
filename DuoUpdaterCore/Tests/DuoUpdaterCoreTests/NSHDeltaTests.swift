import Foundation
import Testing
@testable import DuoUpdaterCore

struct NSHDeltaTests {
    // nsh v0.10.0 update-manifest Sample-2.0.0-macos-aarch64.tar.gz
    // --previous Sample-1.0.0-macos-aarch64.tar.gz. A and L stay the same,
    // B changes from "1" to "2". The patch is only 91 bytes.
    let patch = Data(base64Encoded:
        "KLUv/WAAJ40CAOBTYW1wbGUuNzcwNQAgQTEyACBCMDJMMDExNAAgESCwWp5tB/2hB2H5Vwi7k2SAY+BXvTEUj+3zxAMytmHRn4AzaMoDNGyY1XrAEgFVsCkZAQ==")!
    let hashes = NSHDelta.Hashes(
        base: "2533c799b1ba864e7b417595719bbcb2d137dfaea6a5d4d62682b7a08140d735",
        patch: "aebeb24c88005f7ba0b703dafa668aeba18ef5d4b4734468c4bd8071dfb8340c",
        result: "94bbeb3303429dbefcab9ce2b9e704f26acca2a0a23bfeed881ef5d1fd9b1f1e")

    @Test func officialPatchRebuildsOnlyTheExactBaseAndResult() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("Renamed.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("update.patch")
        try patch.write(to: file)
        try fm.createSymbolicLink(atPath: app.appendingPathComponent("L").path, withDestinationPath: "A")
        try Data("1".utf8).write(to: app.appendingPathComponent("B"))
        try Data((0..<2048).map { UInt8(truncatingIfNeeded: $0) }).write(to: app.appendingPathComponent("A"))
        for name in ["._A", ".nsh-updater-stage"] {
            try Data([1]).write(to: app.appendingPathComponent(name))
        }
        let tar = try NSHDelta.rebuild(app, patch: file, hashes: hashes, workDir: root)
        let output = try await ArchiveExtractor.extractApp(from: tar, workDir: root)
        #expect(try Data(contentsOf: output.appendingPathComponent("B")) == Data("2".utf8))
        #expect(try Data(contentsOf: app.appendingPathComponent("B")) == Data("1".utf8))
        for wrong in [
            NSHDelta.Hashes(base: hashes.base, patch: hashes.result, result: hashes.result),
            NSHDelta.Hashes(base: hashes.base, patch: hashes.patch, result: hashes.patch),
        ] {
            #expect(throws: NSHDelta.Failure.mismatch) {
                try NSHDelta.rebuild(app, patch: file, hashes: wrong, workDir: root)
            }
        }
        try Data([0]).write(to: app.appendingPathComponent("B"))
        #expect(throws: NSHDelta.Failure.mismatch) {
            try NSHDelta.rebuild(app, patch: file, hashes: hashes, workDir: root)
        }
    }
}
