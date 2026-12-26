import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct InputMethodRestoreTests {
    enum Failure: Error { case blocked }

    struct Fixture {
        let home: URL
        let method: InputMethodHandoff.Method
        var id: String { method == .doubao ? AppScanner.doubaoImeBundleID : "com.tencent.inputmethod.wetype" }
        var root: URL { home.appendingPathComponent("store") }
        var support: URL { home.appendingPathComponent("Library/Application Support/" + method.rawValue) }
        var words: URL { support.appendingPathComponent("EngineUserDict/words") }
        var cache: URL { support.appendingPathComponent("Updates/DownloadSessions/installer") }
        var pref: URL { home.appendingPathComponent("Library/Preferences/\(id).plist") }
        var scratch: URL { home.appendingPathComponent("scratch") }
        var snapshot: URL { InputMethodDataBackup.snapshotDirectory(forKey: "test", in: root) }

        func write(_ value: String) throws {
            for url in [words, cache, pref, support.appendingPathComponent("EngineUserDict/Updates")] {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(value.utf8).write(to: url)
            }
        }

        func prepare() async throws -> InputMethodDataBackup.PreparedRestore {
            try await InputMethodDataBackup.prepareRestore(from: snapshot, in: scratch, method: method, bundleID: id)
        }

        func verifyCurrent() throws {
            for url in [words, cache, pref] { #expect(try Data(contentsOf: url) == Data("current".utf8)) }
        }
    }

    private func withSnapshot(_ method: InputMethodHandoff.Method = .doubao,
                              body: (Fixture) async throws -> Void) async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fixture = Fixture(home: home, method: method)
        defer { try? files.removeItem(at: home) }
        for folder in [fixture.root.appendingPathComponent("test"), fixture.scratch] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try await InputMethodDataBackup.$homeOverride.withValue(home) {
            try fixture.write("saved")
            let saved = await InputMethodDataBackup.save(bundleName: method.rawValue, bundleID: fixture.id,
                                                         key: "test", in: fixture.root)
            try #require(saved.count == 2)
            try fixture.write("current")
            try await body(fixture)
        }
    }

    @Test func detachesOnlyKnownPendingDownloadsFromTheRestoredCopy() async throws {
        for method in [InputMethodHandoff.Method.doubao, .weType] {
            try await withSnapshot(method) { f in
                let plan = try await f.prepare()
                try f.verifyCurrent()
                try plan.exchange(check: {}, finish: {})
                #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                #expect(try Data(contentsOf: f.pref) == Data("saved".utf8))
                let nested = f.support.appendingPathComponent("EngineUserDict/Updates")
                #expect(try Data(contentsOf: nested) == Data("saved".utf8))
                let saved = f.snapshot.appendingPathComponent("Application_Support-\(method.rawValue)/Updates/DownloadSessions/installer")
                #expect(try Data(contentsOf: saved) == Data("saved".utf8))
                if method == .doubao {
                    #expect(!FileManager.default.fileExists(atPath: f.cache.path))
                } else {
                    #expect(try Data(contentsOf: f.cache) == Data("saved".utf8))
                }
            }
        }
    }

    @Test func refusalAndFailedRotationReturnEveryOriginal() async throws {
        try await withSnapshot { f in
            let plan = try await f.prepare()
            for refuse in [true, false] {
                do {
                    try plan.exchange(check: {
                        #expect(try Data(contentsOf: f.words) == Data("saved".utf8))
                        if refuse { throw Failure.blocked }
                    }, finish: {
                        #expect(!refuse)
                        throw Failure.blocked
                    })
                    Issue.record("Expected exchange failure")
                } catch Failure.blocked {}
                try f.verifyCurrent()
            }
            try FileManager.default.removeItem(at: try #require(plan.items.last).staged)
            #expect(throws: POSIXError.self) { try plan.exchange(check: {}, finish: {}) }
            try f.verifyCurrent()
        }
    }

    @Test func noSnapshotCannotOverwriteOrDowngradeOntoLiveData() async throws {
        try await withSnapshot { f in
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try await InputMethodDataBackup.prepareRestore(
                    from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            }
            try f.verifyCurrent()
            try FileManager.default.removeItem(at: f.support)
            try FileManager.default.removeItem(at: f.pref)
            let plan = try await InputMethodDataBackup.prepareRestore(
                from: nil, in: f.scratch, method: f.method, bundleID: f.id)
            try f.write("current")
            #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) {
                try plan.exchange(check: {}, finish: {})
            }
            try f.verifyCurrent()
        }
    }

    @Test func failedReversalKeepsTheOriginalForRecovery() async throws {
        try await withSnapshot { f in
            let plan = try await f.prepare()
            do {
                try plan.exchange(check: {
                    try FileManager.default.removeItem(at: f.support)
                    throw Failure.blocked
                }, finish: { Issue.record("Must not commit") })
            } catch let error as InputMethodDataBackup.PreparedRestore.RecoveryRequired {
                let original = error.directory.appendingPathComponent("Application_Support-DoubaoIme/EngineUserDict/words")
                #expect(try Data(contentsOf: original) == Data("current".utf8))
                #expect(try Data(contentsOf: f.pref) == Data("current".utf8))
                return
            }
            Issue.record("Expected the remaining originals to be reported")
        }
    }

    @Test func rejectsMissingOrLinkedDictionaryBeforeWriting() async throws {
        try await withSnapshot { f in
            let source = f.snapshot.appendingPathComponent("Application_Support-DoubaoIme")
            try FileManager.default.removeItem(at: source)
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            try FileManager.default.removeItem(at: f.scratch.appendingPathComponent("PreparedUserData"))
            try FileManager.default.createSymbolicLink(at: source, withDestinationURL: f.support)
            await #expect(throws: InputMethodDataBackup.UnavailableSnapshot.self) { try await f.prepare() }
            try f.verifyCurrent()
        }
    }
}
