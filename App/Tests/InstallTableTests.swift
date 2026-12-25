import Foundation
import Observation
import Testing
import DuoUpdaterCore

/// The App side of `InstallOwnership` (PR #1503): the install table records
/// each install's end, and a local rescan marks before its read and asks after
/// it. Core tests the bookkeeping; these test that the table and the rescan
/// feed it in that order.
@MainActor
struct InstallTableTests {
    @Test func downloadTicksOnlyInvalidateTheirOwnRow() async {
        let display = InstallRowDisplays()
        var output = InstallRowSmoothing<String>.Output()
        output.stages = ["a": .downloading(fraction: 0), "b": .queued]
        display.apply(output)

        await confirmation(expectedCount: 0) { unrelated in
            withObservationTracking {
                _ = display.rows.count
                _ = display.rows["idle"]?.stage
                _ = display.rows["b"]?.stage
            } onChange: { unrelated() }
            await confirmation { changed in
                withObservationTracking {
                    _ = display.rows["a"]?.stage
                } onChange: { changed() }
                output.stages["a"] = .downloading(fraction: 0.5)
                display.apply(output)
            }
        }
        await confirmation { removed in
            withObservationTracking {
                _ = display.rows["a"]
            } onChange: { removed() }
            output.stages["a"] = nil
            display.apply(output)
        }
        #expect(display.rows["a"] == nil)
        #expect(display.rows["b"]?.stage == .queued)
    }

    /// What the rescans hold: the table, read live through the closure.
    @MainActor final class Model {
        var table = InstallTable()
    }

    /// The #1503 round-1 case: a row clicked while the rescan reads, whose
    /// install writes its row and leaves the table before the rescan applies.
    /// Fails if the mark is taken after the read, or if the table stops
    /// recording an install's end when the row leaves it.
    @Test func installDuringTheReadIsOwned() async {
        let model = Model()
        let (_, owned) = await InstallTable.scan({ model.table }) {
            await Task.yield()
            model.table.stages["a"] = .queued
            model.table.stages["a"] = .installing
            model.table.stages["a"] = nil
        }
        #expect(owned == ["a"])
    }

    /// The whole sequence as the app runs it: the scan read the bundle before
    /// the swap; the install wrote its row (`replaceRow`) and then left the
    /// table. The rescan's apply keeps the install's row.
    @Test func rescanKeepsTheInstallsRow() async {
        struct Row: Identifiable, Equatable { let id: String; let version: String }
        let model = Model()
        var current = [Row(id: "a", version: "1.0"), Row(id: "b", version: "3.0")]
        let (scanned, owned) = await InstallTable.scan({ model.table }) {
            let read = [Row(id: "a", version: "1.0"), Row(id: "b", version: "3.1")]
            await Task.yield()
            model.table.stages["a"] = .installing
            current[0] = Row(id: "a", version: "2.0")  // the install's `replaceRow`
            model.table.stages["a"] = nil
            return read
        }
        let applied = InstallOwnership.applying(scanned, keeping: owned, from: current)
        #expect(Set(applied.map(\.version)) == ["2.0", "3.1"])
    }

    /// The other side: an install over before the read began owns nothing,
    /// so a rescan still updates its row.
    @Test func installBeforeTheReadIsNotOwned() async {
        let model = Model()
        model.table.stages["a"] = .installing
        model.table.stages["a"] = nil
        let (_, owned) = await InstallTable.scan({ model.table }) { await Task.yield() }
        #expect(owned.isEmpty)
    }

    /// A row installing when the read starts is owned even after it is done.
    @Test func installAtTheMarkIsOwned() async {
        let model = Model()
        model.table.stages["a"] = .downloading(fraction: 0.5)
        let (_, owned) = await InstallTable.scan({ model.table }) {
            await Task.yield()
            model.table.stages["a"] = nil
        }
        #expect(owned == ["a"])
    }
}

struct NestedInstallRetryTests {
    private func offer(_ path: URL, bundleID: String = "example.app", build: String = "10",
                       target: String = "11", source: String = "Vendor", version: String = "1.1",
                       installedCask: String? = nil, offeredCask: String? = nil) -> UpdateResult {
        let app = InstalledApp(name: "Example", bundleID: bundleID, shortVersion: "1.0",
                               buildVersion: build, path: path, isMASApp: false, sparkleFeedURL: nil)
        var remote = RemoteVersion(shortVersion: version, version: target,
                                   downloadURL: nil, sourceName: source)
        remote.homebrewInstalledCaskVersion = installedCask
        remote.homebrewCaskVersion = offeredCask
        return UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: version))
    }

    @Test func publishesANewLicenseBoundaryOnlyOverTheOriginalOffer() throws {
        let path = FileManager.default.temporaryDirectory
        let original = offer(path, source: "Sparkle")
        let major = offer(path, target: "20", source: "Sparkle", version: "2.0")
        let retry = try #require(NestedInstallRetry(original))
        #expect(UpdatePolicy.installConfirmation(for: original) == nil)
        #expect(UpdatePolicy.installConfirmation(for: major) == .licenseBoundary)
        #expect(retry.canPublish(major, over: [original], refreshing: false))
        #expect(!retry.matches(major))
        let current = UpdateResult(app: offer(path, build: "11").app, remote: original.remote, status: .upToDate)
        #expect(retry.canPublish(current, over: [original], refreshing: false))
        #expect(!retry.matches(current))
        #expect(!retry.canPublish(major, over: [original], refreshing: true))
        #expect(!retry.canPublish(major, over: [offer(path, target: "12", source: "Sparkle")], refreshing: false))
        #expect(!retry.canPublish(offer(path, bundleID: "other.app"), over: [original], refreshing: false))
    }

    @Test func homebrewRevisionsRemainDistinctAtTheSameBundleVersions() throws {
        let path = FileManager.default.temporaryDirectory
        func cask(_ installed: String, _ target: String) -> UpdateResult {
            offer(path, source: "Homebrew", version: "1.0", installedCask: installed, offeredCask: target)
        }
        let retry = try #require(NestedInstallRetry(cask("1.0,101", "1.0,102")))
        #expect(retry.matches(cask("1.0,101", "1.0,102")))
        #expect(!retry.matches(cask("1.0,101", "1.0,103")))
        #expect(!retry.matches(cask("1.0,100", "1.0,102")))
    }

    @Test func bindsTheCopyAndBothBuilds() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = folder.appendingPathComponent("Example.app")
        let other = folder.appendingPathComponent("Other.app")
        try files.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let retry = try #require(NestedInstallRetry(offer(path)))
        #expect(retry.matches(offer(path)))
        #expect(retry.stillOnDisk())
        #expect(!retry.matches(offer(other)))
        #expect(!retry.matches(offer(path, bundleID: "other.app")))
        #expect(!retry.matches(offer(path, build: "9")))
        #expect(!retry.matches(offer(path, target: "12")))
        #expect(!retry.matches(offer(path, source: "Homebrew")))
        let advanced = offer(path, target: "12", version: "1.2")
        let repeated = try #require(retry.afterRefusal(advanced))
        #expect(repeated.matches(advanced))
        #expect(!repeated.matches(offer(path)))
        #expect(retry.afterRefusal(offer(path, bundleID: "other.app")) == nil)
        try files.moveItem(at: path, to: other)
        #expect(!retry.stillOnDisk())
        #expect(NestedInstallRetry(offer(path)) == nil)
        try files.createDirectory(at: path, withIntermediateDirectories: false)
        #expect(!retry.stillOnDisk())
        let replacement = try #require(NestedInstallRetry(offer(path)))
        #expect(retry.matches(retry))
        #expect(!replacement.matches(retry))
        #expect(!retry.matches(replacement))
        #expect(retry.afterRefusal(offer(path)) == nil)
        #expect(repeated.afterRefusal(offer(path)) == nil)
        #expect(repeated.afterRefusal(advanced) == nil)
        let major = offer(path, target: "20", source: "Sparkle", version: "2.0")
        #expect(retry.canPublish(major, over: [offer(path)], refreshing: false))
        #expect(!retry.matches(major))
    }
}
