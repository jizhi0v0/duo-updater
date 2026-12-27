import Foundation
import SQLite3
import Testing
@testable import DuoUpdaterCore

struct DBXReleaseTests {
    private let daily = "0.6.85-beta.20261224.1"

    private func manifest(_ channel: ReleaseChannel = .stable) -> String {
        let version = channel == .stable ? "0.6.85" : daily
        let promotion = channel == .stable ? #""promoted_from":"\#(daily)","is_promoted":true"# : #""is_promoted":false"#
        return #"""
        {
            "channel":"\#(channel.rawValue)", "version":"\#(version)", "release_tag":"v\#(version)",
            \#(promotion), "published_at":"2026-12-24T04:30:00Z", "notes":"## Changes\n- Improved queries",
            "jdbc_plugin":{"url":"https://example.invalid/plugin.zip"},
            "platforms":{
                "darwin-x86_64":{"url":"https://example.invalid/DBX_intel.app.tar.gz"},
                "darwin-aarch64":{"signature":"x","url":"https://dl.dbxio.com/releases/\#(channel.rawValue)/v\#(version)/DBX_\#(daily)_arm64.app.tar.gz?v=v\#(version)"}
            }
        }
        """#
    }

    @Test func stablePromotionAndBetaReferToTheSameSignedBuild() throws {
        for channel in [ReleaseChannel.stable, .beta] {
            let text = manifest(channel)
            let remote = try #require(com_dbx_app.offer(text, channel: channel, allowInstall: true))
            let label = channel == .stable ? "0.6.85" : daily
            #expect(remote.shortVersion == label)
            #expect(remote.version == daily)
            #expect(remote.releaseChannel == channel)
            #expect(remote.vendorInstallerKind == .tarGz)
            #expect(remote.downloadURL?.absoluteString ==
                "https://dl.dbxio.com/releases/\(channel.rawValue)/v\(label)/DBX_\(daily)_arm64.app.tar.gz?v=v\(label)")
            #expect(remote.structuredChangelog?.entries.first?.version == label)
            let manual = try #require(com_dbx_app.offer(text, channel: channel, allowInstall: false))
            #expect(manual.requiresManualInstaller)
            #expect(manual.vendorInstallerKind == nil)
            #expect(manual.downloadURL?.host == "github.com")
            #expect(com_dbx_app.offer(text, channel: channel == .stable ? .beta : .stable, allowInstall: true) == nil)

            func app(_ build: String?) -> InstalledApp {
                InstalledApp(name: "DBX", bundleID: "com.dbx.app", shortVersion: "0.6.85", buildVersion: "0.6.85",
                             vendorBuildVersion: build, path: URL(filePath: "/DBX.app"), isMASApp: false,
                             sparkleFeedURL: nil, releaseChannel: channel)
            }
            let earlier = app("0.6.85-beta.20261223.1")
            #expect(UpdateChecker.evaluate(installed: earlier, remote: remote) == .updateAvailable(latest: label))
            #expect(UpdateChecker.reachedInstallTarget(installed: earlier, remote: remote) == false)
            for build in [daily, "0.6.85-beta.20261224.2"] {
                #expect(UpdateChecker.evaluate(installed: app(build), remote: remote) == .upToDate)
                #expect(UpdateChecker.reachedInstallTarget(installed: app(build), remote: remote) == true)
            }
            #expect(UpdateChecker.evaluate(installed: app(nil), remote: remote) == .unknown)
            #expect(UpdateChecker.reachedInstallTarget(installed: app(nil), remote: remote) == nil)
        }
    }

    @Test func sameBaseBetaIsAnUpdateOnlyAfterOptIn() throws {
        let beta = try #require(com_dbx_app.offer(manifest(.beta), channel: .beta, allowInstall: true))
        func copy(_ build: String, channel: ReleaseChannel = .beta) -> InstalledApp {
            let base = String(build.prefix(while: { $0 != "-" }))
            return InstalledApp(name: "DBX", bundleID: "com.dbx.app", shortVersion: base, buildVersion: base,
                                vendorBuildVersion: build, path: URL(filePath: "/DBX.app"), isMASApp: false,
                                sparkleFeedURL: nil, releaseChannel: channel, channelIsAuthoritative: true)
        }
        let plain = copy("0.6.85")
        #expect(UpdateChecker.evaluate(installed: plain, remote: beta) == .updateAvailable(latest: daily))
        #expect(UpdateChecker.reachedInstallTarget(installed: plain, remote: beta) == false)
        #expect(UpdateChecker.evaluate(installed: copy(daily), remote: beta) == .upToDate)
        #expect(UpdateChecker.reachedInstallTarget(installed: copy(daily), remote: beta) == true)
        #expect(UpdateChecker.evaluate(installed: copy("0.6.86"), remote: beta) == .upToDate)
        for channel in [ReleaseChannel.stable, .undetermined] {
            let unchanged = copy("0.6.85", channel: channel)
            #expect(UpdateChecker.evaluate(installed: unchanged, remote: beta) == .upToDate)
            #expect(UpdateChecker.reachedInstallTarget(installed: unchanged, remote: beta) == false)
            #expect(UpdateChecker.reachedInstallTarget(installed: copy(daily, channel: channel), remote: beta) == true)
        }
        #expect(UpdateChecker.reachedInstallTarget(installed: copy("0.6.86"), remote: beta) == true)
        let stable = try #require(com_dbx_app.offer(manifest(), channel: .stable, allowInstall: true))
        #expect(UpdateChecker.evaluate(installed: copy("0.6.85", channel: .stable), remote: stable) == .upToDate)
        #expect(UpdateChecker.reachedInstallTarget(installed: copy("0.6.85", channel: .stable), remote: stable) == true)
    }

    @Test func aNativeStableBuildHasNoDailyIdentity() throws {
        let native = manifest()
            .replacingOccurrences(of: #""promoted_from":"\#(daily)","is_promoted":true"#, with: #""is_promoted":false"#)
            .replacingOccurrences(of: "DBX_\(daily)", with: "DBX_0.6.85")
        let offer = try #require(com_dbx_app.offer(native, channel: .stable, allowInstall: true))
        #expect(offer.shortVersion == "0.6.85" && offer.version == "0.6.85")
        #expect(!com_dbx_app.isPromotedArchive(offer))
        let current = InstalledApp(name: "DBX", bundleID: "com.dbx.app", shortVersion: "0.6.85", buildVersion: "0.6.85",
                                   vendorBuildVersion: daily, path: URL(filePath: "/DBX.app"), isMASApp: false,
                                   sparkleFeedURL: nil, releaseChannel: .stable, channelIsAuthoritative: true)
        #expect(UpdateChecker.evaluate(installed: current, remote: offer) == .updateAvailable(latest: "0.6.85"))
        #expect(UpdateChecker.reachedInstallTarget(installed: current, remote: offer) == false)
        #expect(com_dbx_app.offer(native.replacingOccurrences(of: "DBX_0.6.85", with: "DBX_\(daily)"),
                                  channel: .stable, allowInstall: true) == nil)
    }

    @Test func sweepRequiresThePublishedStablePathForAPromotion() throws {
        let stable = try #require(com_dbx_app.set.probes.first { $0.channel == .stable })
        let beta = try #require(com_dbx_app.set.probes.first { $0.channel == .beta })
        let promoted = try #require(com_dbx_app.offer(manifest(), channel: .stable, allowInstall: true))
        let preview = try #require(com_dbx_app.offer(manifest(.beta), channel: .beta, allowInstall: true))
        #expect(RecipeSanity.crossChannelArtifact(recipe: stable, remote: promoted) == nil)
        #expect(RecipeSanity.crossChannelArtifact(recipe: beta, remote: preview) == nil)
        #expect(RecipeSanity.crossChannelArtifact(recipe: beta, remote: promoted) != nil)
        #expect(RecipeSanity.crossChannelArtifact(recipe: stable, remote: preview) != nil)
        for url in [
            "https://dl.dbxio.com/releases/beta/v0.6.85/DBX_\(daily)_arm64.app.tar.gz",
            "https://dl.dbxio.com/releases/stable/v0.6.85/DBX_0.6.85-beta.20261223.1_arm64.app.tar.gz",
            "https://dl.dbxio.com/releases/stable/v0.6.86/DBX_\(daily)_arm64.app.tar.gz",
        ] {
            let swapped = RemoteVersion(shortVersion: "0.6.85", version: daily, buildNamespace: .vendor,
                                         downloadURL: URL(string: url), sourceName: "Vendor",
                                         vendorInstallerKind: .tarGz, releaseChannel: .stable)
            #expect(RecipeSanity.crossChannelArtifact(recipe: stable, remote: swapped) != nil)
        }
    }

    @Test func refusesCrossChannelOrUnboundArtifacts() {
        for (from, to) in [
            ("darwin-aarch64", "windows-aarch64"), ("_arm64.", "_x64."), ("dl.dbxio.com", "dl.dbxio.com.example"),
            ("/stable/", "/beta/"), ("/v0.6.85/", "/v0.6.84/"), ("?v=v0.6.85", "?v=v0.6.84"),
            ("DBX_0.6.85", "DBX_0.6.84"), ("0.6.85-beta.", "0.6.86-beta."), ("20261224", "daily"),
            (#""release_tag":"v0.6.85""#, #""release_tag":"v0.6.84""#), ("true", "false")
        ] {
            let broken = manifest().replacingOccurrences(of: from, with: to)
            #expect(com_dbx_app.offer(broken, channel: .stable, allowInstall: true) == nil, "\(from) → \(to)")
        }
    }

    @Test func customDataInsideTheLiveBundlePreventsReplacement() throws {
        let root = TestScratch.directory("dbx-data")
        let app = root.appending(path: "DBX.app")
        let inside = app.appending(path: "Contents/data")
        let external = root.appending(path: "DBX.app-data")
        let fm = FileManager.default
        try fm.createDirectory(at: inside, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        #expect(DBXChannel.canReplaceBundle(app, directory: external))
        #expect(!DBXChannel.canReplaceBundle(app, directory: nil))
        #expect(!DBXChannel.canReplaceBundle(app, directory: inside))
        let alias = root.appending(path: "alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: inside)
        #expect(!DBXChannel.canReplaceBundle(app, directory: alias))

        let database = inside.appending(path: "dbx.db")
        try Data("keep".utf8).write(to: database)
        try fm.createSymbolicLink(at: external.appending(path: "dbx.db"), withDestinationURL: database)
        #expect(!DBXChannel.canReplaceBundle(app, directory: external))
        #expect(try Data(contentsOf: database) == Data("keep".utf8))
    }

    @Test func writableAndNonElevatedDBXOnly() async throws {
        let root = TestScratch.directory("dbx-exchange")
        let apps = root.appending(path: "Applications")
        let installed = apps.appending(path: "DBX.app")
        let incoming = root.appending(path: "Incoming.app")
        for path in [installed, incoming] {
            let contents = path.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier": "com.dbx.app", "CFBundleShortVersionString": "0.6.84"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
        }
        let id = try #require(try BackupStore.verifyRestoreIdentity(staged: incoming, over: installed))
        #expect(id == "com.dbx.app")
        let marker = installed.appending(path: "Contents/old")
        try Data("old".utf8).write(to: marker)
        let app = InstalledApp(name: "DBX", bundleID: id, shortVersion: "0.6.84", buildVersion: "0.6.84",
                               path: installed, isMASApp: false, sparkleFeedURL: nil)
        let remote = try #require(com_dbx_app.offer(manifest(), channel: .stable, allowInstall: true))
        let result = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "0.6.85"))
        #expect(OneClickGateRegistry.withholding(app, offering: remote) == nil)
        try BackupStore.verifyRestoreDataLocation(stagedID: id, over: installed)
        defer { chmod(apps.path, 0o755) }
        try #require(chmod(apps.path, 0o555) == 0 && InPlaceSwap.needsElevatedReplace(target: installed))
        #expect(OneClickGateRegistry.withholding(app, offering: remote) != nil)
        #expect(throws: OneClickGateRegistry.Withheld.self) {
            try BackupStore.verifyRestoreDataLocation(stagedID: id, over: installed)
        }
        await InPlaceSwap.$elevatedShellOverride.withValue({ _ in
            Issue.record("An administrator prompt could skip the DBX preference recheck")
            throw CocoaError(.fileWriteNoPermission)
        }) {
            await #expect(throws: OneClickGateRegistry.Withheld.self) {
                try await VendorInstaller().installApp(incoming, over: result, stagedCheck: nil, refuseElevation: false)
            }
        }
        #expect(try Data(contentsOf: marker) == Data("old".utf8))
    }

    @Test func channelReadsOnlyCommittedPreferencesAndLeavesAnIdleDatabaseAlone() throws {
        let file = TestScratch.file("dbx preferences")
        #expect(DBXChannel.channel(in: file) == .stable)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        var db: OpaquePointer?
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func execute(_ sql: String) throws {
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        try execute("PRAGMA journal_mode=WAL; CREATE TABLE app_state (key TEXT PRIMARY KEY, value_json TEXT)")
        #expect(DBXChannel.channel(in: file) == .stable)
        try execute("INSERT INTO app_state VALUES ('editor_settings', NULL)")
        #expect(DBXChannel.channel(in: file) == .undetermined)
        try execute("INSERT INTO app_state VALUES ('other', 'invalid')")
        for (setting, expected) in [
            ("{}", ReleaseChannel.stable), (#"{"updateChannel":"stable"}"#, .stable),
            (#"{"updateChannel":null}"#, .undetermined), (#"{"updateChannel":"other"}"#, .undetermined),
            ("[1]", .undetermined), ("{bad", .undetermined), (#"{"updateChannel":"beta",}"#, .undetermined),
            (#"{"updateChannel":"beta"}"#, .beta)
        ] {
            try execute("INSERT OR REPLACE INTO app_state VALUES ('editor_settings', '\(setting)')")
            #expect(DBXChannel.channel(in: file) == expected)
        }
        try execute("BEGIN IMMEDIATE; DELETE FROM app_state")
        #expect(DBXChannel.channel(in: file) == .beta)
        try execute("ROLLBACK")
        // macOS SQLite can retain WAL sidecars even after its last writer exits.
        var persist: Int32 = 0
        try #require(sqlite3_file_control(db, "main", SQLITE_FCNTL_PERSIST_WAL, &persist) == SQLITE_OK)
        try #require(sqlite3_close(db) == SQLITE_OK)
        db = nil
        #expect(DBXChannel.channel(in: file) == .beta)
        for suffix in ["-wal", "-shm"] {
            #expect(!FileManager.default.fileExists(atPath: file.path + suffix))
        }
        try Data("bad database".utf8).write(to: file)
        #expect(DBXChannel.channel(in: file) == .undetermined)
        let link = TestScratch.file("dbx-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(DBXChannel.channel(in: link) == .undetermined)
    }

    @Test func resolvesOnlyAnUnambiguousDBXConfigAcrossChunkBoundaries() throws {
        let url = TestScratch.file("dbx")
        func read(_ text: String) throws -> String? {
            var bytes = Data(count: ExecutableBytes.defaultChunkSize - 48)
            bytes.append(contentsOf: text.utf8)
            try bytes.write(to: url)
            return DBXBuild.embeddedVersion(in: url, section: .init(offset: 0, size: UInt64(bytes.count)))
        }
        let config = #"{"productName":"DBX", "version":"\#(daily)", "identifier":"com.dbx.app"}"#
        #expect(try read(config) == daily)
        #expect(try read(config.replacingOccurrences(of: "DBX", with: "Other")) == nil)
        #expect(try read(config + config.replacingOccurrences(of: "24.1", with: "23.1")) == nil)
        #expect(DBXBuild.version(in: url, bundleID: "com.dbx.app", plistVersion: "0.6.60") == "0.6.60")
        #expect(DBXBuild.version(in: url, bundleID: "com.dbx.app", plistVersion: "0.6.85") == nil)
        #expect(DBXBuild.version(in: url, bundleID: "other", plistVersion: daily) == nil)
    }
}
