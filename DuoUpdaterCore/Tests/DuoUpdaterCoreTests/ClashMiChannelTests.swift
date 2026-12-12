import Foundation
import Testing
@testable import DuoUpdaterCore

struct ClashMiChannelTests {
    @Test func storedChannelOverridesTheInstalledBuildOnlyForDirectCopies() throws {
        let root = TestScratch.directory("clashmi-channel")
        let bundle = root.appendingPathComponent("Clash Mi.app")
        let contents = bundle.appendingPathComponent("Contents")
        let settings = root.appendingPathComponent("setting.json")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let scanner = AppScanner(testflight: TestFlightInventory(macRows: []), channelBinding: { _, _, _, _ in
            com_nebula_clashmi.resolveChannel(at: settings, fullDiskAccess: .granted)
        })
        func scan(build: String, preference: String) throws -> InstalledApp {
            let info = [
                "CFBundleIdentifier": "com.nebula.clashmi", "CFBundleName": "Clash Mi",
                "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0.34", "CFBundleVersion": build,
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try JSONSerialization.data(withJSONObject: ["auto_update_channel": preference]).write(to: settings)
            return try #require(scanner.readApp(at: bundle))
        }

        let optedOut = try scan(build: "2002", preference: "stable")
        #expect(optedOut.channelIsAuthoritative)
        #expect(optedOut.releaseChannel == .stable)
        let previousStable = RemoteVersion(
            shortVersion: "1.0.33.1905", version: nil, downloadURL: nil, sourceName: "GitHub")
        #expect(UpdateChecker.evaluate(installed: optedOut, remote: previousStable) == .upToDate)

        let optedIn = try scan(build: "2003", preference: "beta")
        #expect(optedIn.channelIsAuthoritative)
        #expect(optedIn.releaseChannel == .beta)

        let receipt = contents.appendingPathComponent("_MASReceipt/receipt")
        try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: receipt)
        let store = try scan(build: "2003", preference: "beta")
        #expect(store.isMASApp)
        #expect(!store.channelIsAuthoritative)
    }

    @Test func onlyMissingPreferencesPermitTagDiscovery() throws {
        let file = TestScratch.file("clashmi-settings")
        func resolve() -> ResolvedChannel? {
            com_nebula_clashmi.resolveChannel(at: file, fullDiskAccess: .granted)
        }
        #expect(resolve() == nil)
        try Data(#"{"ui":{"auto_update_channel":"beta"}}"#.utf8).write(to: file)
        #expect(resolve() == nil)
        try Data(#"{"auto_update_channel":"other"}"#.utf8).write(to: file)
        #expect(resolve()?.channel == .stable)
        try Data("{".utf8).write(to: file)
        #expect(resolve()?.channel == .undetermined)
    }

    @Test func missingPermissionKeepsPreviewsOffAndRecordsTheAffectedCopy() throws {
        let file = TestScratch.file("clashmi-private")
        try Data(#"{"auto_update_channel":"beta"}"#.utf8).write(to: file)
        let needs = FullDiskAccessNeeds()
        let channel = com_nebula_clashmi.resolveChannel(at: file, needs: needs, fullDiskAccess: .denied)
        #expect(channel?.channel == .stable)
        #expect(needs.refused()[.clashMiChannel] == ["com.nebula.clashmi"])
        #expect(com_nebula_clashmi.resolveChannel(at: file, needs: needs, fullDiskAccess: .granted)?.channel == .beta)
    }

    @Test func aTimedOutPreferenceCannotReenablePreviewUpdates() {
        let bounded = BoundedBlockingWork(label: "clashmi-timeout")
        bounded.mark("com.nebula.clashmi", stuck: true)
        let result = ChannelBinding.resolve(
            bundleID: "com.nebula.clashmi", bundleURL: TestScratch.directory("clashmi"), bounded: bounded)
        #expect(result?.channel == .undetermined)
    }
}
