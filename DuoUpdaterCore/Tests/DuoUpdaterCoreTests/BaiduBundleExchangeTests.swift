import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct BaiduBundleExchangeTests {
    typealias Identity = BaiduBundleExchange.Identity
    enum Refusal: Error { case running }

    // Run the actual exchange and authorization handshake in a scratch
    // directory. Only the privileged copy and signature gates are omitted.
    struct Fixture: Sendable {
        let root: URL
        let app: URL
        let live: URL
        let staged: URL
        let exchange: BaiduBundleExchange
        let incomingApp: Identity
        let incoming: Identity

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("Baidu's copy \(UUID())")
            app = root.appendingPathComponent("Library/Input Methods/BaiduIM.app")
            live = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
            exchange = try BaiduBundleExchange(
                source: root, target: app, currentHash: "", newHash: "",
                outer: #require(try Identity.read(app)), contents: #require(try Identity.read(live)))
            staged = exchange.staged.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
            incomingApp = try #require(try Identity.read(exchange.staged))
            incoming = try #require(try Identity.read(staged))
        }

        func run(failCleanup: Bool = false, check: @escaping @Sendable () throws -> Void = {}) async throws
            -> InPlaceSwap.SwapOutcome {
            try await exchange.apply(restore: nil, check: check) { _ in
                try await ChildProcess.run(
                    "/bin/sh", ["-c", exchange.exchangeShell + (failCleanup ? "\nexit 1" : "")],
                    onCancel: .runToCompletion)
            }
        }
    }

    @Test(arguments: [false, true])
    func commitRequiresBothStagedInodesEvenIfCleanupFails(failCleanup: Bool) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outcome = try await fixture.run(failCleanup: failCleanup)
        #expect((outcome == .replaced) == !failCleanup)
        #expect(try Identity.read(fixture.app) == fixture.incomingApp)
        #expect(try Identity.read(fixture.exchange.staged) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.live) == fixture.incoming)
        #expect(try Identity.read(fixture.staged) == fixture.exchange.contents)
    }

    @Test func cancelledAdministratorPanelNeverReachesTheDataExchange() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await #expect(throws: AuthorizationDeclinedError.self) {
            try await fixture.exchange.apply(restore: nil, check: { throw Refusal.running }) { _ in
                try await ChildProcess.run("/bin/sh", ["-c", "echo 'User cancelled (-128)' >&2; exit 1"],
                                           onCancel: .runToCompletion)
            }
        }
        #expect(try Identity.read(fixture.app) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.live) == fixture.exchange.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test(arguments: [false, true])
    func eitherAppLockPreventsTheWriterFromStarting(incoming: Bool) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let fd = open((incoming ? fixture.exchange.staged : fixture.app).path, O_RDONLY | O_DIRECTORY)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await fixture.run { throw Refusal.running }
        }
        #expect(try Identity.read(fixture.app) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.live) == fixture.exchange.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func finalRefusalNeverExchangesContents() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await #expect(throws: Refusal.self) {
            try await fixture.run { throw Refusal.running }
        }
        #expect(try Identity.read(fixture.app) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.live) == fixture.exchange.contents)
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
        #expect(try Identity.read(saved) == fixture.exchange.contents)
        #expect(try Identity.read(fixture.live) == foreign)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }

    @Test func aDifferentOuterBundleWithTheOriginalContentsIsLeftAlone() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let other = fixture.root.appendingPathComponent("Concurrent.app")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let foreign = try #require(try Identity.read(other))
        let saved = fixture.root.appendingPathComponent("Saved")
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await fixture.run {
                try FileManager.default.moveItem(at: fixture.live, to: other.appendingPathComponent("Contents"))
                try FileManager.default.moveItem(at: fixture.app, to: saved)
                try FileManager.default.moveItem(at: other, to: fixture.app)
            }
        }
        #expect(try Identity.read(saved) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.app) == foreign)
        #expect(try Identity.read(fixture.live) == fixture.exchange.contents)
        #expect(try Identity.read(fixture.exchange.staged) == fixture.incomingApp)
    }

    @Test func aWritableSecondCopyCannotUseUnprivilegedRotation() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        #expect(InPlaceSwap.needsElevatedReplace(target: fixture.app))
        let source = fixture.exchange.staged
        await #expect(throws: InPlaceSwap.SwapError.self) {
            try await InPlaceSwap.$elevatedShellOverride.withValue({ _ in throw Refusal.running }) {
                try await InPlaceSwap.replace(
                    newApp: source, over: fixture.app,
                    stagedCheck: .init(text: BaiduBundleExchange.requirement, pinnedCdhash: "untrusted"))
            }
        }
        #expect(try Identity.read(fixture.app) == fixture.exchange.outer)
        #expect(try Identity.read(fixture.live) == fixture.exchange.contents)
        #expect(try Identity.read(fixture.staged) == fixture.incoming)
    }
}
