import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BloodTests {
    @Test func languageNeedsBothRuntimeStrings() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        for trap in ["", "blood trap: %s in %.*s (expr %d)\n"] {
            try image([("__TEXT", "__cstring", Data("BLOOD_BACKTRACE\0\(trap)\0".utf8))]).write(to: url)
            #expect(CLIRuntimeDetector.read(path: url.path)?.runtime == (trap.isEmpty ? nil : .blood))
        }
    }

    @Test(arguments: [("0.0.25", 100, CLIToolState.updateAvailable), ("0.0.24", 100, .upToDate),
                      ("0.0.23", 100, .ahead), ("0.0.25", 0, .unknown), ("0.0.25", 50, .unknown),
                      ("0.0.25-beta", 100, .unknown)])
    func defaultToolchain(latest: String, rollout: Int, expected: CLIToolState) async throws {
        let fm = FileManager.default
        let parent = try #require(CLIToolProcesses.realpath(fm.temporaryDirectory.path))
        let home = URL(fileURLWithPath: parent).appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let root = home.appendingPathComponent(".blood")
        let directory = root.appendingPathComponent("toolchains/v0.0.24")
        try fm.createDirectory(at: directory.appendingPathComponent("std-store"), withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("std-store/sysroot.k2"))
        let binary = directory.appendingPathComponent("blood")
        try image([("__TEXT", "__cstring", Data("\00.0.24\0store vintage \0".utf8))]).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let provider = BloodProvider(home: home) { url, _, _, _ in
            #expect(url.host == "anoma.ly")
            return Data("""
            {"schema":1,"app":"blood","artifact":"cli","channel":"stable","release":{
            "version":"\(latest)","rollout_percent":\(rollout),
            "targets":{"macos-arm64":{"sha256":"\(String(repeating: "a", count: 64))"}}}}
            """.utf8)
        }
        #expect(await provider.scan().isEmpty)
        try fm.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        let link = root.appendingPathComponent("default")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "toolchains/v0.0.24")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("bin/blood").path, withDestinationPath: "../default/blood")
        let report = await provider.check()
        let status = try #require(report.statuses.first)
        let sightings = await provider.scan()
        #expect(report.sightings == sightings)
        #expect(status.state == expected)
        #expect((status.oneClick != nil) == (expected == .updateAvailable))
        try fm.removeItem(at: link)
        #expect(await provider.update(status) { _ in } == .notOffered)
        #expect(fm.fileExists(atPath: binary.path))
    }
}
