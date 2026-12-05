import Foundation
import SQLite3
import Testing
@testable import DuoUpdaterCore

struct AwesomeMacBatch13Tests {
    @Test func recordlyOnlyTakesExplicitExperimentalOptIn() {
        for value in ["false", "1", #""true""#, "null"] {
            let settings = Data(#"{"experimentalUpdatesEnabled":\#(value)}"#.utf8)
            #expect(RecordlyChannel.resolve(settings: settings).channel == .stable)
        }
        let optedIn = Data(#"{"experimentalUpdatesEnabled":true}"#.utf8)
        #expect(RecordlyChannel.resolve(settings: optedIn).channel == .beta)
        let malformed = Data(#"{"experimentalUpdatesEnabled":true,"nested":[1,]}"#.utf8)
        #expect(RecordlyChannel.resolve(settings: malformed).channel == .stable)
        let validString = Data(#"{"text":", } or , ]","experimentalUpdatesEnabled":true}"#.utf8)
        #expect(RecordlyChannel.resolve(settings: validString).channel == .beta)
        let utf16 = #"{"experimentalUpdatesEnabled":true}"#.data(using: .utf16LittleEndian)
        #expect(RecordlyChannel.resolve(settings: utf16).channel == .stable)

        let stable = dev_recordly_app.set.githubRules.first { $0.channel == .stable }!
        let beta = dev_recordly_app.set.githubRules.first { $0.channel == .beta }!
        let tag = "v2.0.0-beta.3"
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: stable.versionPattern) == nil)
        #expect(VendorProbeRecipe.extractVersion(from: tag, pattern: beta.versionPattern) == "2.0.0-beta.3")
        #expect(VendorProbeRecipe.extractVersion(from: "v3.0.0", pattern: beta.versionPattern) == "3.0.0")
    }

    @Test func woxReadsThePersistedTrackAndRefusesUnreadableDatabases() throws {
        let database = TestScratch.file("wox-channel.db")
        #expect(WoxChannel.channel(in: database) == .stable)
        var writer: OpaquePointer?
        defer { sqlite3_close(writer) }
        try #require(sqlite3_open(database.path, &writer) == SQLITE_OK)
        try #require(sqlite3_exec(writer, "CREATE TABLE wox_settings (key TEXT PRIMARY KEY, value TEXT)",
                                  nil, nil, nil) == SQLITE_OK)
        #expect(WoxChannel.channel(in: database) == .stable)
        try #require(sqlite3_exec(writer, "INSERT INTO wox_settings VALUES ('ReleaseChannel', 'beta')",
                                  nil, nil, nil) == SQLITE_OK)
        #expect(WoxChannel.channel(in: database) == .beta)
        let symlink = TestScratch.file("wox-channel-link.db")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: database)
        #expect(WoxChannel.channel(in: symlink) == .beta)
        try #require(sqlite3_exec(writer, "UPDATE wox_settings SET value = 'beta' || char(0) || 'other'",
                                  nil, nil, nil) == SQLITE_OK)
        #expect(WoxChannel.channel(in: database) == .stable)
        try #require(sqlite3_exec(writer, "UPDATE wox_settings SET value = 'stable'", nil, nil, nil) == SQLITE_OK)
        #expect(WoxChannel.channel(in: database) == .stable)
        let unreadable = TestScratch.file("wox-corrupt.db")
        try Data("not a database".utf8).write(to: unreadable)
        #expect(WoxChannel.channel(in: unreadable) == .undetermined)
    }

    @Test func woxCustomSettingsLocationCannotPointBackIntoTheBundle() throws {
        let home = TestScratch.directory("wox-location")
        let fm = FileManager.default
        let bundle = home.appendingPathComponent("Wox.app")
        let data = bundle.appendingPathComponent("Contents/custom-data")
        let base = home.appendingPathComponent(".wox")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let location = base.appendingPathComponent(".userdata.location")
        #expect(WoxChannel.canReplaceBundle(bundle, home: home))

        try Data(data.path.utf8).write(to: location)
        #expect(!WoxChannel.canReplaceBundle(bundle, home: home))

        let alias = home.appendingPathComponent("external-link")
        try fm.createSymbolicLink(at: alias, withDestinationURL: data)
        try Data(alias.path.utf8).write(to: location)
        #expect(!WoxChannel.canReplaceBundle(bundle, home: home))

        let dataVolumeAlias = "/System/Volumes/Data" + data.resolvingSymlinksInPath().path
        if fm.fileExists(atPath: dataVolumeAlias) {
            try Data(dataVolumeAlias.utf8).write(to: location)
            #expect(!WoxChannel.canReplaceBundle(bundle, home: home))
        }

        let neighboringData = home.appendingPathComponent("Wox.app-data")
        try Data(neighboringData.path.utf8).write(to: location)
        #expect(WoxChannel.canReplaceBundle(bundle, home: home))

        try fm.createDirectory(at: neighboringData, withIntermediateDirectories: true)
        let database = data.appendingPathComponent("wox.db")
        try Data().write(to: database)
        try fm.createSymbolicLink(
            at: neighboringData.appendingPathComponent("wox.db"), withDestinationURL: database)
        #expect(!WoxChannel.canReplaceBundle(bundle, home: home))

        try fm.removeItem(at: location)
        try fm.createSymbolicLink(at: location, withDestinationURL: home.appendingPathComponent("missing"))
        #expect(!WoxChannel.canReplaceBundle(bundle, home: home))
    }

    @Test func smallPreferenceReadsDistinguishAbsenceFromUnreadableContents() throws {
        let file = TestScratch.file("channel-pref")
        #expect(try ChannelBinding.readSmallPreferenceFile(at: file, limit: 2) == nil)
        try Data("abc".utf8).write(to: file)
        #expect(throws: CocoaError.self) {
            try ChannelBinding.readSmallPreferenceFile(at: file, limit: 2)
        }
        #expect(try ChannelBinding.readSmallPreferenceFile(at: file, limit: 3) == Data("abc".utf8))
    }
}
