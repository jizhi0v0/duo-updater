import Foundation
import Testing
import DuoUpdaterCore

@MainActor
struct AdGuardInstallerRelaunchTests {
    private static let startedAt = Date(timeIntervalSince1970: 100)
    private let app = InstalledApp(
        name: "AdGuard", bundleID: "com.adguard.mac.adguard", shortVersion: "2.20.4",
        buildVersion: "2641", path: URL(fileURLWithPath: "/Applications/Adguard.app"), isMASApp: false, sparkleFeedURL: nil)

    private func handoff() throws -> AdGuardInstallerRelaunch {
        try #require(AdGuardInstallerRelaunch(
            app: app, targetBuild: "2645", originalPIDs: [20], startedAt: Self.startedAt))
    }

    @Test func waitsForTheQuitAndACompletedInstallThenReopensOnce() async throws {
        let handoff = try handoff()
        var tick = 0
        var launches: [Int] = []
        await handoff.run(
            enabled: { true },
            runningPIDs: { tick == 0 ? [20] : [] },
            installed: { tick >= 2 },
            pause: { tick += 1; return tick <= 5 },
            reopen: { launches.append(tick) })
        #expect(launches == [3])
    }

    @Test func cancelsIfThePreferenceIsTurnedOffBeforeReopening() async throws {
        let handoff = try handoff()
        var tick = 0
        var launched = false
        await handoff.run(
            enabled: { tick == 0 },
            runningPIDs: { [] },
            installed: { true },
            pause: { tick += 1; return tick < 5 },
            reopen: { launched = true })
        #expect(tick == 1)
        #expect(!launched)
    }

    @Test func cancellationWithoutACompletedPackageDoesNotReopen() async throws {
        let handoff = try handoff()
        var tick = 0
        var launched = false
        await handoff.run(
            enabled: { true },
            runningPIDs: { [] },
            installed: { false },
            pause: { tick += 1; return tick < 3 },
            reopen: { launched = true })
        #expect(tick == 3)
        #expect(!launched)
    }

    @Test func aVendorRelaunchWinsDuringTheGracePeriod() async throws {
        let handoff = try handoff()
        var tick = 0
        var launched = false
        await handoff.run(
            enabled: { true },
            runningPIDs: { tick == 0 ? [] : [21] },
            installed: { true },
            pause: { tick += 1; return tick < 5 },
            reopen: { launched = true })
        #expect(tick == 1)
        #expect(!launched)
    }

    @Test func cannotArmForAnInitiallyClosedCopyOrTheExistingBuild() {
        #expect(AdGuardInstallerRelaunch(
            app: app, targetBuild: "2645", originalPIDs: [], startedAt: Self.startedAt) == nil)
        #expect(AdGuardInstallerRelaunch(
            app: app, targetBuild: "2641", originalPIDs: [20], startedAt: Self.startedAt) == nil)
    }

    @Test func aDifferentInstallerTransactionCannotClaimTheHandoff() throws {
        let handoff = try handoff()
        let package = URL(fileURLWithPath: "/private/tmp/DuoUpdater attempt/AdGuard.pkg")
        let ourTransaction = #"    "PKLeopardPackage <id=com.adguard.mac.adguard-pkg, version=2645, url=file://localhost/tmp/DuoUpdater%20attempt/AdGuard.pkg#app.pkg>""#
        let unrelated = #"    "PKLeopardPackage <id=com.adguard.mac.adguard-pkg, version=2645, url=file://localhost/tmp/Downloads/AdGuard.pkg#app.pkg>""#
        let begin = "PackageKit: ----- Begin install -----"
        let end = "PackageKit: ----- End install -----"
        let receipt = "PackageKit: Writing receipt for com.adguard.mac.adguard-pkg to /"
        let commit = "Successfully wrote install history to /Library/Receipts/InstallHistory.plist"
        let ourSuccess = [begin, ourTransaction, receipt, commit, end].joined(separator: "\n")
        let unrelatedSuccess = [begin, unrelated, receipt, commit, end].joined(separator: "\n")
        let ourFailure = [begin, ourTransaction, "Install failed", end].joined(separator: "\n")
        #expect(handoff.matchesInstallerTransaction(ourSuccess, package: package))
        #expect(!handoff.matchesInstallerTransaction(unrelatedSuccess, package: package))
        #expect(!handoff.matchesInstallerTransaction(ourSuccess + "\n" + unrelatedSuccess, package: package))
        #expect(!handoff.matchesInstallerTransaction(unrelatedSuccess + "\n" + ourFailure, package: package))
        #expect(!handoff.matchesInstallerTransaction(ourFailure + "\n" + unrelatedSuccess, package: package))
        #expect(!handoff.matchesInstallerTransaction(
            [ourTransaction, receipt, commit, end].joined(separator: "\n"), package: package))
    }

    @Test(arguments: [
        ("2645", "2645", 101, true),
        ("2645", "2645", 99, false),
        ("2645", "2641", 101, false),
        ("2641", "2645", 101, false),
    ])
    func requiresTheExpectedBundleAndAFreshReceipt(
        diskBuild: String, receiptBuild: String, time: Int, expected: Bool
    ) throws {
        let receipt = try PropertyListSerialization.data(fromPropertyList: [
            "pkgid": "com.adguard.mac.adguard-pkg",
            "pkg-version": receiptBuild,
            "install-time": time,
            "volume": "/",
            "install-location": "Applications",
        ], format: .xml, options: 0)
        #expect(try handoff().matchesInstalledPackage(diskBuild: diskBuild, receipt: receipt) == expected)
    }
}
