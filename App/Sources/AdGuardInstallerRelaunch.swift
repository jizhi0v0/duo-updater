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
        var id: UUID?
    }

    struct InstallerLog: Sendable {
        private static let path = "/var/log/install.log"
        private let file: FileHandle
        private let offset: UInt64

        init?() {
            guard let file = FileHandle(forReadingAtPath: Self.path),
                  let offset = try? file.seekToEnd()
            else { return nil }
            self.file = file
            self.offset = offset
        }

        func read() -> String? {
            // The open handle also keeps the start of an install available if
            // macOS rotates install.log between opening Installer and success.
            do {
                var original = stat()
                var current = stat()
                try file.seek(toOffset: offset)
                var data = try file.readToEnd() ?? Data()
                if fstat(file.fileDescriptor, &original) == 0, stat(Self.path, &current) == 0,
                   (original.st_ino != current.st_ino || original.st_dev != current.st_dev),
                   let next = FileHandle(forReadingAtPath: Self.path) {
                    defer { try? next.close() }
                    data.append(try next.readToEnd() ?? Data())
                }
                return String(decoding: data, as: UTF8.self)
            } catch {
                return nil
            }
        }
    }

    struct BundleIdentity: Equatable, Sendable {
        private struct Entry: Equatable, Sendable {
            let device: dev_t
            let inode: ino_t
            let modifiedSeconds: time_t
            let modifiedNanoseconds: Int
            let changedSeconds: time_t
            let changedNanoseconds: Int

            init?(_ path: URL) {
                var info = stat()
                guard stat(path.path, &info) == 0 else { return nil }
                device = info.st_dev
                inode = info.st_ino
                modifiedSeconds = info.st_mtimespec.tv_sec
                modifiedNanoseconds = info.st_mtimespec.tv_nsec
                changedSeconds = info.st_ctimespec.tv_sec
                changedNanoseconds = info.st_ctimespec.tv_nsec
            }
        }

        private let bundle: Entry
        private let plist: Entry
        private let executable: Entry

        init?(_ path: URL) {
            let contents = path.appendingPathComponent("Contents")
            let info = contents.appendingPathComponent("Info.plist")
            guard let bundle = Entry(path), let plist = Entry(info),
                  let name = AdGuardInstallerRelaunch.bundleInfo(at: path)?["CFBundleExecutable"] as? String,
                  !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                  let executable = Entry(contents.appendingPathComponent("MacOS").appendingPathComponent(name))
            else { return nil }
            self.bundle = bundle
            self.plist = plist
            self.executable = executable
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

    /// A receipt identifies a build, whereas the PackageKit log identifies
    /// the file that delivered it. Check the receipt write in the same
    /// transaction as our staged file, rather than accepting a matching start
    /// followed by a receipt from a separate successful install.
    func matchesInstallerTransaction(_ log: String, package: URL) -> Bool {
        let marker = "PKLeopardPackage <id=\(Self.packageID), version=\(targetBuild), url="
        let begin = "PackageKit: ----- Begin install -----"
        let end = "PackageKit: ----- End install -----"
        let receipt = "PackageKit: Writing receipt for \(Self.packageID) to /"
        guard let transaction = log.range(of: marker, options: .backwards),
              let start = log[..<transaction.lowerBound].range(of: begin, options: .backwards),
              log[start.upperBound..<transaction.lowerBound].range(of: end) == nil,
              let urlEnd = log[transaction.upperBound...].firstIndex(of: ">"),
              let write = log[urlEnd...].range(of: receipt),
              let commit = log[write.upperBound...].range(of: "Successfully wrote install history"),
              let finish = log[urlEnd...].range(of: end),
              commit.lowerBound < finish.lowerBound,
              log[urlEnd..<finish.lowerBound].range(of: begin) == nil
        else { return false }
        return InstallerWindowCloser.isSamePackage(
            document: String(log[transaction.upperBound..<urlEnd]), as: package)
    }

    func installedBundleIdentity(package: URL, log: InstallerLog) async -> BundleIdentity? {
        guard await offCooperativePool({ currentBundleBuild() }) == targetBuild,
              let receipt = try? await ChildProcess.run(
                "/usr/sbin/pkgutil", ["--pkg-info-plist", Self.packageID],
                standardError: .discard, deadline: .init(terminateAfter: .seconds(3), killAfter: .seconds(4)),
                onCancel: .terminateChild),
              receipt.succeeded
        else { return nil }

        return await offCooperativePool {
            guard let log = log.read(), matchesInstallerTransaction(log, package: package),
                  let identity = BundleIdentity(app.path),
                  matchesInstalledPackage(diskBuild: currentBundleBuild(), receipt: receipt.standardOutput)
            else { return nil }
            return identity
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
        Self.bundleInfo(at: app.path)?["CFBundleVersion"] as? String
    }

    private static func bundleInfo(at app: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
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
