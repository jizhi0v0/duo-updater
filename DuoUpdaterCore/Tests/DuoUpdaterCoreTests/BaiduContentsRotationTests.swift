import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BaiduContentsRotationTests {
    typealias Identity = BaiduContentsRotation.Identity
    enum Refusal: Error { case running }

    // Run the actual exchange and authorization handshake in a scratch
    // directory. Only the privileged copy and signature gates are omitted.
    struct Fixture: Sendable {
        let root: URL
        let app: URL
        let live: URL
        let staged: URL
        let rotation: BaiduContentsRotation
        let incoming: Identity

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("Baidu's copy \(UUID())")
            app = root.appendingPathComponent("Library/Input Methods/BaiduIM.app")
            live = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
            rotation = try BaiduContentsRotation(
                source: root, target: app, currentHash: "", newHash: "",
                outer: #require(try Identity.read(app)), contents: #require(try Identity.read(live)))
            staged = rotation.staged.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
            incoming = try #require(try Identity.read(staged))
        }

        func run(failCleanup: Bool = false, check: @escaping @Sendable () throws -> Void = {}) async throws
            -> InPlaceSwap.SwapOutcome {
            try await rotation.apply(restore: nil, check: check) { _ in
                try await ChildProcess.run(
                    "/bin/sh", ["-c", rotation.exchangeShell + (failCleanup ? "\nexit 1" : "")],
                    onCancel: .runToCompletion)
            }
        }
    }

    @Test(arguments: [false, true])
    func commitIsDecidedByTheStagedInodeEvenIfCleanupFails(failCleanup: Bool) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outcome = try await fixture.run(failCleanup: failCleanup)
        #expect((outcome == .replaced) == !failCleanup)
        #expect(try Identity.read(fixture.app) == fixture.rotation.outer)
        #expect(try Identity.read(fixture.live) == fixture.incoming)
        #expect(try Identity.read(fixture.staged) == fixture.rotation.contents)
    }

    @Test func cancelledAdministratorPanelNeverReachesTheDataExchange() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await #expect(throws: AuthorizationDeclinedError.self) {
            try await fixture.rotation.apply(restore: nil, check: { throw Refusal.running }) { _ in
                try await ChildProcess.run("/bin/sh", ["-c", "echo 'User cancelled (-128)' >&2; exit 1"],
                                           onCancel: .runToCompletion)
            }
        }
        #expect(try Identity.read(fixture.live) == fixture.rotation.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func aRecoveryHoldingTheAppLockPreventsTheWriterFromStarting() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let fd = open(fixture.app.path, O_RDONLY | O_DIRECTORY)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await fixture.run { throw Refusal.running }
        }
        #expect(try Identity.read(fixture.live) == fixture.rotation.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func finalRefusalNeverExchangesContents() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await #expect(throws: Refusal.self) {
            try await fixture.run { throw Refusal.running }
        }
        #expect(try Identity.read(fixture.live) == fixture.rotation.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func aConcurrentReplacementAfterAuthorizationIsLeftAlone() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let other = fixture.root.appendingPathComponent("Concurrent")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let foreign = try #require(try Identity.read(other))
        let saved = fixture.root.appendingPathComponent("Saved")
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await fixture.run {
                try FileManager.default.moveItem(at: fixture.live, to: saved)
                try FileManager.default.moveItem(at: other, to: fixture.live)
            }
        }
        #expect(try Identity.read(saved) == fixture.rotation.contents)
        #expect(try Identity.read(fixture.live) == foreign)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func aWritableSecondCopyCannotUseUnprivilegedRotation() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        #expect(InPlaceSwap.needsElevatedReplace(target: fixture.app))
        let source = fixture.rotation.staged
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await InPlaceSwap.$elevatedShellOverride.withValue({ _ in throw Refusal.running }) {
                try await InPlaceSwap.replace(
                    newApp: source, over: fixture.app,
                    stagedCheck: .init(text: BaiduContentsRotation.requirement, pinnedCdhash: "untrusted"))
            }
        }
        #expect(try Identity.read(fixture.live) == fixture.rotation.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }
}
