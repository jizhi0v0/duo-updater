import Darwin
import Foundation
import Synchronization

// This executable links the original registered path, vendor requirements,
// process snapshot, authorization UI and root writer. Only transport is local.
public enum Registered {
    private enum Failure: Error { case host, isolation, archive, baseline, stage, result, profile }
    private typealias Identity = BaiduBundleExchange.Identity
    private static let target = URL(fileURLWithPath: "/Library/Input Methods/BaiduIM.app")
    private static let id = com_baidu_inputmethod_BaiduIM.bundleID
    private static var files: FileManager { .default }
    private static let archive = Mutex<URL?>(nil)
    private static let landed = Mutex<[Identity]>([])

    private static func identities(_ app: URL) throws -> [Identity] {
        guard let outer = try Identity.read(app), let contents = try Identity.read(app.appending(path: "Contents"))
        else { throw Failure.stage }
        return [outer, contents]
    }

    static func observe(_ path: URL, staged: URL) throws {
        guard path.path == target.path, archive.withLock({ $0 != nil }) else { throw Failure.stage }
        let pair = try identities(staged)
        try landed.withLock {
            guard $0.isEmpty else { throw Failure.stage }
            $0 = pair
        }
    }

    public static func isFixture(_ row: UpdateResult) -> Bool {
        archive.withLock { $0 != nil } && row.app.path.path == target.path && row.app.bundleID == id
    }

    static func download(_ url: URL, into folder: URL) throws -> URL? {
        guard let zip = archive.withLock({ $0 }) else { return nil }
        guard url == com_baidu_inputmethod_BaiduIM.archiveURL else { throw Failure.archive }
        let copy = folder.appending(path: "BaiduIMInstaller.zip")
        try files.copyItem(at: zip, to: copy)
        return copy
    }

    private static func protected(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_uid == 0, info.st_gid == 0,
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o7777 == 0o755 else { throw Failure.result }
    }

    @MainActor public static func run(cli: @Sendable (UpdateResult, Bool) async throws -> Void) async throws {
        var vm: Int32 = -1
        var size = MemoryLayout.size(ofValue: vm)
        let home = DuoStateDirectory.base
        let cwd = URL(fileURLWithPath: files.currentDirectoryPath).resolvingSymlinksInPath()
        guard sysctlbyname("kern.hv_vmm_present", &vm, &size, nil, 0) == 0, vm == 0 || vm == 1,
              geteuid() != 0, home.path == cwd.appending(path: "InputMethodHome").path,
              home.path == NSHomeDirectory(), CommandLine.arguments.count == 2 else { throw Failure.host }
        let resources = URL(fileURLWithPath: CommandLine.arguments[1])
        let zip = resources.appending(path: "Official.zip")
        let remote = try await BaiduOffer.discover(zip)
        func extract(_ archive: URL) async throws -> URL {
            let scratch = home.appending(path: UUID().uuidString)
            try files.createDirectory(at: scratch, withIntermediateDirectories: false)
            return try await ArchiveExtractor.extractApp(from: archive, workDir: scratch)
        }
        let stub = try await extract(zip)
        let old = try await extract(resources.appending(path: "VendorBaseline.zip"))
        let payload = stub.appending(path: com_baidu_inputmethod_BaiduIM.payloadPath)
        try VendorInstaller.stubSignedByTeam(of: old)(stub)
        try await SignatureVerifier.verifyInstallArtifact(downloadedApp: payload, installedApp: old)
        guard let expected = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: payload),
              let baseline = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: old),
              baseline != expected, try SignatureVerifier.teamIdentifier(at: payload) == "738UU3Y57V",
              SignatureVerifier.infoPlist(of: stub)["CFBundleIdentifier"] as? String == "com.baidu.baiduiminstaller",
              SignatureVerifier.infoPlist(of: payload)["CFBundleVersion"] as? String == "6.2.1.9"
        else { throw Failure.archive }
        // Physical Macs may verify the public package, never install it.
        guard vm == 1 else { return }
        let before = try identities(target)
        let consent = URL(fileURLWithPath: "/private/tmp/duo-baidu-registered-fixture")
        let container = cwd.deletingLastPathComponent()
        let temporary = URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath()
        var marker = stat()
        guard lstat(consent.path, &marker) == 0, marker.st_mode & S_IFMT == S_IFREG,
              marker.st_uid == geteuid(), marker.st_mode & 0o777 == 0o600, marker.st_nlink == 1,
              container.deletingLastPathComponent().path == temporary.path,
              container.lastPathComponent.hasPrefix("DuoProbe."), cwd.lastPathComponent == "probe",
              target.resolvingSymlinksInPath().path == target.path,
              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == baseline,
              SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == "6.0.3.66",
              try String(contentsOf: consent, encoding: .utf8) == before.map({ String($0.inode) }).joined(separator: ":")
        else { throw Failure.baseline }
        try protected(target)
        try files.removeItem(at: consent)
        let app = InstalledApp(name: "BaiduIM", bundleID: id, shortVersion: "6.0",
            buildVersion: "6.0.3.66", path: target, isMASApp: false, sparkleFeedURL: nil)
        let row = UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
        let profile = [home.appending(path: "Library/Application Support/BaiduInput/words"),
                       home.appending(path: "Library/Preferences/" + id + ".plist")]
        for url in profile {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(url.lastPathComponent.utf8).write(to: url, options: .withoutOverwriting)
        }
        archive.withLock { $0 = zip }
        defer { archive.withLock { $0 = nil } }
        try await BackupStore.$rootOverride.withValue(home.appending(path: "RegisteredStore")) {
            try await BackupStore.$destinationOverride.withValue(.local) {
                try await cli(row, false)
                let key = BackupStore.key(bundleID: id, path: target)
                guard let saved = BackupStore.backup(forKey: key),
                      try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: saved.bundlePath) == baseline
                else { throw Failure.profile }
                let data = saved.bundlePath.deletingLastPathComponent().appending(path: "UserData")
                for (file, relative) in zipPairs(profile) {
                    let bytes = Data(file.lastPathComponent.utf8)
                    guard try Data(contentsOf: file) == bytes, try Data(contentsOf: data.appending(path: relative)) == bytes
                    else { throw Failure.profile }
                }
            }
        }
        let live = try identities(target)
        guard live == landed.withLock({ $0 }), live[0] != before[0], live[1] != before[1],
              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == expected,
              SignatureVerifier.infoPlist(of: target)["CFBundleVersion"] as? String == "6.2.1.9"
        else { throw Failure.result }
        try protected(target)
        try protected(target.appending(path: "Contents"))
    }

    private static func zipPairs(_ files: [URL]) -> [(URL, String)] {
        [(files[0], "Application_Support-BaiduInput/words"), (files[1], "Preferences-" + files[1].lastPathComponent)]
    }
}
