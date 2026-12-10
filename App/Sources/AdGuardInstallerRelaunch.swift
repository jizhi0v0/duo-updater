import Foundation
import DuoUpdaterCore

/// The GUI Installer doesn't report completion back to its opener. AdGuard
/// writes this receipt after its package's Helper replacement scripts finish.
struct AdGuardInstallerRelaunch: Sendable {
    static let bundleID = "com.adguard.mac.adguard"
    private static let packageID = "com.adguard.mac.adguard-pkg"
    private static let teamID = "TC3Q7MAJXF"

    /// `beforeInstallerOpen` runs in the coordinator's sendable callback.
    /// Keep its snapshot isolated on the main actor until open succeeds.
    @MainActor final class Capture {
        var handoff: AdGuardInstallerRelaunch?
    }

    struct BundleIdentity: Equatable, Sendable {
        private let device: dev_t
        private let inode: ino_t

        init?(_ path: URL) {
            var info = stat()
            guard lstat(path.path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    let app: InstalledApp
    let originalPIDs: Set<pid_t>
    private let targetBuild: String
    private let startedAt: Date

    init?(app: InstalledApp, targetBuild: String?, originalPIDs: Set<pid_t>, startedAt: Date) {
        guard app.bundleID == Self.bundleID, !originalPIDs.isEmpty,
              let targetBuild, !targetBuild.isEmpty, let currentBuild = app.buildVersion,
              VersionComparator.isNewer(targetBuild, than: currentBuild)
        else { return nil }
        self.app = app
        self.originalPIDs = originalPIDs
        self.targetBuild = targetBuild
        self.startedAt = startedAt
    }

    func matchesInstalledPackage(diskBuild: String?, receipt: Data) -> Bool {
        guard diskBuild == targetBuild,
              let fields = (try? PropertyListSerialization.propertyList(from: receipt, format: nil)) as? [String: Any],
              fields["pkgid"] as? String == Self.packageID,
              fields["volume"] as? String == "/",
              fields["pkg-version"] as? String == targetBuild,
              let location = fields["install-location"] as? String,
              URL(fileURLWithPath: "/" + location).standardizedFileURL.path == app.path.deletingLastPathComponent().path,
              let installedAt = fields["install-time"] as? Int
        else { return false }
        return Date(timeIntervalSince1970: TimeInterval(installedAt)) > startedAt
    }

    func installationFinished() async -> Bool {
        guard await offCooperativePool({ currentBundleBuild() }) == targetBuild,
              let receipt = try? await ChildProcess.run(
                "/usr/sbin/pkgutil", ["--pkg-info-plist", Self.packageID],
                standardError: .discard, deadline: .init(terminateAfter: .seconds(3), killAfter: .seconds(4)),
                onCancel: .terminateChild),
              receipt.succeeded
        else { return false }

        return await offCooperativePool {
            matchesInstalledPackage(diskBuild: currentBundleBuild(), receipt: receipt.standardOutput)
        }
    }

    func verifiedBundleIdentity() async -> BundleIdentity? {
        await offCooperativePool {
            guard let identity = BundleIdentity(app.path), currentBundleBuild() == targetBuild
            else { return nil }
            do {
                try SignatureVerifier.verifyCodeSignature(appAt: app.path)
                guard try SignatureVerifier.signingIdentifier(at: app.path) == Self.bundleID,
                      try SignatureVerifier.teamIdentifier(at: app.path) == Self.teamID,
                      currentBundleBuild() == targetBuild, BundleIdentity(app.path) == identity
                else { return nil }
                return identity
            } catch {
                return nil
            }
        }
    }

    private func currentBundleBuild() -> String? {
        let path = app.path.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: path),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return nil }
        return plist["CFBundleVersion"] as? String
    }

    @MainActor
    func run(
        enabled: () -> Bool,
        runningPIDs: () -> Set<pid_t>,
        installed: () async -> Bool,
        pause: () async -> Bool,
        reopen: () async -> Void
    ) async {
        while !Task.isCancelled, enabled() {
            let running = runningPIDs()
            guard running.isSubset(of: originalPIDs) else { return }
            if running.isEmpty, await installed() {
                // Give the vendor's own post-install launch a chance to arrive.
                guard await pause(), !Task.isCancelled, enabled(), runningPIDs().isEmpty
                else { return }
                await reopen()
                return
            }
            guard await pause() else { return }
        }
    }
}
