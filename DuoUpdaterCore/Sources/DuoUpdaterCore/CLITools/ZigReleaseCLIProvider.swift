import CryptoKit
import Darwin
import Foundation

public enum ZigReleaseCLITool: Sendable {
    case nui, graff, nano

    var installDirectoryVariable: String? {
        switch self {
        case .nui: "NUI_INSTALL_DIR"
        case .graff: "HARNESS_DIR"
        case .nano: nil
        }
    }

    var kind: CLIToolKind {
        switch self {
        case .nui: .nui
        case .graff: .graff
        case .nano: .nano
        }
    }

    var context: CLIToolReport.Context {
        switch self {
        case .nui: .nui
        case .graff: .graff
        case .nano: .nano
        }
    }

    var repository: String {
        switch self {
        case .nui: "justrach/nanoui"
        case .graff: "justrach/codegraff"
        case .nano: "justrach/nanoattention"
        }
    }

    var archiveDirectory: String {
        self == .nui ? "nui-macos-aarch64" : kind.rawValue + "-aarch64-macos"
    }

    var archiveName: String { archiveDirectory + ".tar.gz" }

    var executableLimit: Int { (self == .nui ? 8 : 16) * 1024 * 1024 }

    var versionMarker: Data {
        switch self {
        case .nui: ZigReleaseCLIProvider.versionMarker
        case .graff: Data("\0simple-harness/".utf8)
        case .nano: Data("\0--version\0-V\0nano ".utf8)
        }
    }

    func channel(of version: String) -> ReleaseChannel {
        self == .graff && version.contains("-beta.") ? .beta : .stable
    }

    func tagPattern(channel: ReleaseChannel) -> String {
        if self == .graff {
            return channel == .beta
                ? #"\Av([0-9]+(?:\.[0-9]+){2,3}-beta\.[0-9]+(?:\.[0-9]+)*)\z"#
                : #"\Av([0-9]+(?:\.[0-9]+){2,3})\z"#
        }
        return self == .nui ? #"\Av([0-9]+(?:\.[0-9]+){2})\z"# : #"\Av([0-9]+(?:\.[0-9]+){2,3})\z"#
    }

    func accepts(_ version: String, channel: ReleaseChannel) -> Bool {
        if self == .nui { return ZigRelease.stableVersion(version) != nil }
        return version.utf8.count < 64
            && ("v" + version).range(of: tagPattern(channel: channel), options: .regularExpression) != nil
    }
}

public struct ZigReleaseCLIInstall: Sendable, Equatable {
    public let path: String
    public let version: String
    fileprivate let executable: String
    fileprivate let file: StandaloneCLIFileStamp
    fileprivate let directory: CLIToolProcesses.FileID
    fileprivate let replaceable: Bool
    let hasCompanion: Bool
    fileprivate var target: String?
}

/// Standalone Apple Silicon CLI releases with an embedded version marker.
public struct ZigReleaseCLIProvider: CLIToolProvider {
    // History: docs/app-audits/nui.md#历史与实测
    // History: docs/app-audits/graff.md#历史与实测
    // History: docs/app-audits/nanoattention.md#历史与实测
    public var kind: CLIToolKind { release.tool.kind }
    public let readsGitHubAPI = true

    private let defaultPaths: [String]
    private var paths: [String] { CLIScanFolders.paths(for: release.tool.kind.rawValue, including: defaultPaths) }
    private let home: URL
    private let release: ZigRelease

    public init(_ tool: ZigReleaseCLITool = .nui) {
        let environment = ProcessInfo.processInfo.environment
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  installDirectory: tool.installDirectoryVariable.flatMap { environment[$0] },
                  path: environment["PATH"], release: ZigRelease(tool: tool))
    }

    init(home: URL, installDirectory: String? = nil, path: String? = nil, release: ZigRelease = ZigRelease()) {
        let tool = release.tool
        var directories = [home.appendingPathComponent(".local/bin")]
        if tool != .nui { directories.append(home.appendingPathComponent("bin")) }
        if tool != .nui {
            directories += (path ?? "").split(separator: ":").filter { $0.hasPrefix("/") }
                .map { URL(fileURLWithPath: String($0), isDirectory: true) }
        }
        if let installDirectory, installDirectory.hasPrefix("/") {
            directories.append(URL(fileURLWithPath: installDirectory))
        }
        defaultPaths = directories.map { $0.appendingPathComponent(tool.kind.rawValue).standardizedFileURL.path }
        self.home = home
        self.release = release
    }

    public func scan() async -> [CLIToolSighting] {
        await offCooperativePool { installations().map(sighting) }
    }

    public func check() async -> CLIToolReport {
        let installs = await offCooperativePool { installations() }
        var statuses: [CLIToolStatus] = []
        var latestByTrack: [ReleaseChannel: Result<ZigRelease.Published, Error>] = [:]
        for install in installs {
            let channel = release.tool.channel(of: install.version)
            let result: Result<ZigRelease.Published, Error>
            if let cached = latestByTrack[channel] {
                result = cached
            } else {
                do {
                    result = .success(try await release.latest(channel: channel))
                } catch {
                    result = .failure(error)
                }
                latestByTrack[channel] = result
            }
            switch result {
            case .success(let latest):
                statuses.append(await status(install, latest: latest))
            case .failure(let error):
                statuses.append(verdict(install, state: .unknown,
                    withheld: Self.isRateLimited(error) ? .rateLimited : .channelUnreadable,
                    note: error.localizedDescription))
            }
        }
        return CLIToolReport(kind: kind, statuses: statuses, context: release.tool.context, sightings: installs.map(sighting))
    }

    private func installations() -> [ZigReleaseCLIInstall] {
        var installs: [ZigReleaseCLIInstall] = []
        for install in paths.compactMap(installed(at:)) {
            if let index = installs.firstIndex(where: { $0.executable == install.executable }) {
                if install.replaceable && !installs[index].replaceable { installs[index] = install }
            } else {
                installs.append(install)
            }
        }
        return installs
    }

    private func installed(at path: String) -> ZigReleaseCLIInstall? {
        guard let executable = CLIToolProcesses.realpath(path), !FlyctlScanner.isOtherOwner(executable) else { return nil }
        if release.tool == .graff {
            // The desktop product manages this copy even when its bin is on PATH.
            let desktopBin = home.appendingPathComponent(".harness/bin/graff").path
            if path == desktopBin || executable == CLIToolProcesses.realpath(desktopBin) { return nil }
        }
        let parent = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        guard let file = StandaloneCLIFileStamp.read(at: executable), file.bytes <= release.tool.executableLimit,
              let directory = CLIToolProcesses.fileID(parent),
              let data = Self.readExecutable(at: executable, stamp: file),
              let version = Self.version(in: data, tool: release.tool),
              CLIToolProcesses.realpath(path) == executable, StandaloneCLIFileStamp.read(at: executable) == file,
              CLIToolProcesses.fileID(parent) == directory
        else { return nil }

        let replaceable = StandaloneCLIFileStamp.read(at: path) == file
            && file.links == 1 && file.owner == geteuid() && file.mode & 0o7000 == 0
            && access(path, W_OK) == 0 && access(parent, W_OK | X_OK) == 0
            && StandaloneCLIReplacement.canReplaceMetadata(at: executable)
        return ZigReleaseCLIInstall(path: path, version: version, executable: executable, file: file, directory: directory,
                                    replaceable: replaceable, hasCompanion: graffHasCompanion)
    }

    // The default ref in `nui start` is "v" ++ build_options.version. The
    // published macOS builds store it beside this command example.
    static let versionMarker = Data("nui snapshot --out shot.png\0v".utf8)

    private static func readExecutable(at path: String, stamp: StandaloneCLIFileStamp) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, StandaloneCLIFileStamp(info) == stamp,
              let data = try? handle.read(upToCount: Int(stamp.bytes) + 1), data.count == Int(stamp.bytes),
              fstat(descriptor, &info) == 0, StandaloneCLIFileStamp(info) == stamp
        else { return nil }
        return data
    }

    static func version(in data: Data, tool: ZigReleaseCLITool = .nui) -> String? {
        // MH_MAGIC_64 and CPU_TYPE_ARM64 in the thin Mach-O header.
        guard data.starts(with: [0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1]) else { return nil }
        var from = data.startIndex
        var version: String?
        while let marker = data.range(of: tool.versionMarker, in: from..<data.endIndex) {
            from = marker.upperBound
            let suffix = data[from...].prefix(64)
            guard let end = suffix.firstIndex(of: tool == .nano ? 10 : 0) else { continue }
            let candidate = String(decoding: suffix[..<end], as: UTF8.self)
            guard tool.accepts(candidate, channel: tool.channel(of: candidate)) else { continue }
            if let version, version != candidate { return nil }
            version = candidate
        }
        return version
    }

    private func status(_ install: ZigReleaseCLIInstall, latest: ZigRelease.Published) async -> CLIToolStatus {
        if install.version == latest.version { return verdict(install, latest: latest.version, state: .upToDate) }
        if VersionComparator.isNewer(install.version, than: latest.version) {
            return verdict(install, latest: latest.version, state: .ahead)
        }
        guard install.replaceable else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller)
        }
        if install.hasCompanion {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller,
                           note: CLIToolWording.graffCompanionUpdate)
        }
        guard latest.hasArchive else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unverified)
        }
        do {
            try await verifyInstalled(install)
            if await offCooperativePool({ isRunning(install) }) {
                return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .busy)
            }
            var checked = install
            checked.target = latest.version
            return verdict(checked, latest: latest.version, state: .updateAvailable)
        } catch {
            return verdict(install, latest: latest.version, state: .updateAvailable,
                           withheld: Self.isRateLimited(error) ? .rateLimited : .unverified,
                           note: error.localizedDescription)
        }
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        guard status.kind == kind, status.state == .updateAvailable, status.canUpdate,
              case .zigRelease(var checked) = status.detail, checked.path == status.path, paths.contains(checked.path),
              checked.replaceable, let target = checked.target, target == status.latestVersion,
              VersionComparator.isNewer(target, than: checked.version)
        else { return .notOffered }

        checked.target = nil
        let install = checked
        let recheck: @Sendable () throws -> Void = {
            guard installed(at: install.path) == install else { throw StandaloneCLIReplacement.Failure.changed }
            guard !isRunning(install) else { throw InUse.running }
        }
        do {
            try await offCooperativePool(recheck)
            progress("Downloading and verifying \(kind.rawValue) \(target)")
            return try await release.withExecutable(version: target, purpose: .install) { binary, _ in
                progress("Replacing \(kind.rawValue) \(install.version) with \(target)")
                return try await InstallCommit.run("\(kind.rawValue) replacement") {
                    try await offCooperativePool {
                        try StandaloneCLIReplacement.replace(
                            at: install.executable, original: install.file, directory: install.directory,
                            with: binary, recheck: recheck)
                    }
                    return .updated(version: target)
                }
            }
        } catch InUse.running {
            return .busy("Close \(kind.rawValue) and try again.")
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "\(kind.rawValue) update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(channel: status.channel == ReleaseChannel.beta.rawValue ? .beta : .stable,
                                version: status.latestVersion, force: force)
    }

    private func verifyInstalled(_ install: ZigReleaseCLIInstall) async throws {
        try await release.withExecutable(version: install.version, purpose: .versionCheck) { _, official in
            try await offCooperativePool {
                guard Self.readExecutable(at: install.executable, stamp: install.file) == official,
                      StandaloneCLIFileStamp.read(at: install.executable) == install.file
                else { throw ZigRelease.Failure.unverifiedInstall }
            }
        }
    }

    private var graffHasCompanion: Bool {
        release.tool == .graff
            && FileManager.default.fileExists(atPath: home.appendingPathComponent("Applications/nanocua.app").path)
    }

    private enum InUse: Error { case running }

    private func isRunning(_ install: ZigReleaseCLIInstall) -> Bool {
        let target = CLIToolProcesses.Target(executable: install.executable)
        return CLIToolProcesses.usage(of: [target])[target]?.isRunning == true
    }

    private func sighting(_ install: ZigReleaseCLIInstall) -> CLIToolSighting {
        CLIToolSighting(kind: kind, path: install.path, version: install.version,
                        state: "\(install.file.identity.inode)|\(install.file.changedSeconds)|\(install.file.changedNanoseconds)|\(install.replaceable)|\(install.hasCompanion)")
    }

    private func verdict(
        _ install: ZigReleaseCLIInstall, latest: String? = nil, state: CLIToolState,
        withheld: CLIToolWithheld? = nil, note: String? = nil
    ) -> CLIToolStatus {
        let channel = release.tool == .graff ? release.tool.channel(of: install.version).rawValue : nil
        return CLIToolStatus(kind: kind, path: install.path, installedVersion: install.version, latestVersion: latest,
                             channel: channel, state: state, oneClick: nil, withheld: withheld, note: note,
                             releaseNotesKey: channel.map { kind.rawValue + ":" + $0 },
                             detail: .zigRelease(install), updatesFromReleaseArchive: install.target != nil)
    }

    private static func isRateLimited(_ error: any Error) -> Bool {
        GitHubRateLimitGate.isRefusal(error) || (error as? CLIToolReleaseNotesError) == .rateLimited
    }
}

struct ZigRelease: Sendable {
    static let archiveDirectory = ZigReleaseCLITool.nui.archiveDirectory
    static let archiveName = ZigReleaseCLITool.nui.archiveName

    let tool: ZigReleaseCLITool
    private var api: URL { URL(string: "https://api.github.com/repos/\(tool.repository)/releases")! }

    typealias Fetch = @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data
    var fetch: Fetch

    init(tool: ZigReleaseCLITool = .nui, fetch: @escaping Fetch = CLIGitHubDownload.get) {
        self.tool = tool
        self.fetch = fetch
    }

    struct Published: Sendable {
        let version: String
        let hasArchive: Bool
    }

    private struct GitHubRelease: Codable {
        struct Asset: Codable {
            let name: String
            let digest: String?
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        let body: String?
        let published_at: String?

        var version: String { String(tag_name.dropFirst()) }
    }

    enum Failure: LocalizedError {
        case invalidRelease, checksum, wrongExecutable, unverifiedInstall

        var errorDescription: String? {
            switch self {
            case .invalidRelease: "GitHub did not return an eligible release."
            case .checksum: "The archive did not match its published checksum."
            case .wrongExecutable: "The archive does not contain the expected Apple Silicon executable and version."
            case .unverifiedInstall: "The installed executable does not match the official release."
            }
        }
    }

    static func stableVersion(_ text: String) -> NpmVersion? {
        guard text.utf8.count < 32, let version = NpmVersion(text),
              !version.isPrerelease, version.description == text,
              text.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
        else { return nil }
        return version
    }

    private func accepts(_ release: GitHubRelease, channel: ReleaseChannel) -> Bool {
        !release.draft && release.prerelease == (channel == .beta)
            && release.tag_name.hasPrefix("v") && tool.accepts(release.version, channel: channel)
    }

    private func asset(in release: GitHubRelease) -> GitHubRelease.Asset? {
        let matches = release.assets.filter { $0.name == tool.archiveName }
        return matches.count == 1 ? matches.first : nil
    }

    private func published(_ release: GitHubRelease) -> Published {
        let hasArchive: Bool
        if tool == .nui {
            hasArchive = asset(in: release) != nil && release.assets.filter { $0.name == "SHA256SUMS" }.count == 1
        } else {
            hasArchive = GitHubReleasesSource.sha256Digest(asset(in: release)?.digest) != nil
        }
        return Published(version: release.version, hasArchive: hasArchive)
    }

    func latest(channel: ReleaseChannel = .stable) async throws -> Published {
        let stableCeiling: String?
        if channel == .stable, tool != .nano {
            // Graff and nui publish the stable CLI through GitHub's latest endpoint.
            let data = try await fetch(api.appendingPathComponent("latest"), .versionCheck, false, 2 * 1024 * 1024)
            guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
                  accepts(release, channel: channel)
            else { throw Failure.invalidRelease }
            if tool == .nui || asset(in: release) != nil { return published(release) }
            // Publishing the tag can precede its macOS archive. The fallback
            // still respects the publisher's selected stable head.
            stableCeiling = release.version
        } else {
            stableCeiling = nil
        }
        // Nano's repository also publishes Flint and iOS SDKs. Select the
        // highest eligible version of the Nano artifact across the releases.
        let pageSize = 100
        var page = 1
        var best: GitHubRelease?
        repeat {
            try Task.checkCancellation()
            let url = URL(string: api.absoluteString + "?per_page=\(pageSize)&page=\(page)")!
            let data = try await fetch(url, .versionCheck, false, 8 * 1024 * 1024)
            let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
            for release in releases where accepts(release, channel: channel) && asset(in: release) != nil {
                if let stableCeiling, VersionComparator.isNewer(release.version, than: stableCeiling) {
                    continue
                }
                if best.map({ VersionComparator.isNewer(release.version, than: $0.version) }) ?? true {
                    best = release
                }
            }
            if releases.count < pageSize { break }
            page += 1
        } while true
        guard let best else { throw Failure.invalidRelease }
        return published(best)
    }

    func notes(channel: ReleaseChannel = .stable, version: String? = nil, force: Bool) async throws -> Changelog {
        let url = URL(string: api.absoluteString + "?per_page=30")!
        let data = try await fetch(url, .changelog, force, 8 * 1024 * 1024)
        let payload: Data
        if tool == .nui {
            payload = data
        } else {
            var releases = try await offCooperativePool {
                try JSONDecoder().decode([GitHubRelease].self, from: data)
                    .filter { accepts($0, channel: channel) && asset(in: $0) != nil }
            }
            if let version, tool.accepts(version, channel: channel),
               !releases.contains(where: { $0.version == version }) {
                let tag = "v" + version
                let data = try await fetch(api.appendingPathComponent("tags").appendingPathComponent(tag),
                                           .changelog, force, 2 * 1024 * 1024)
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                if release.tag_name == tag, accepts(release, channel: channel), asset(in: release) != nil {
                    releases.insert(release, at: 0)
                }
            }
            let selected = releases
            payload = try await offCooperativePool { try JSONEncoder().encode(selected) }
        }
        let notes = await offCooperativePool {
            StructuredChangelogDecoder.decodeGitHubReleases(
                String(decoding: payload, as: UTF8.self), channel: channel, maxEntries: nil,
                tagPattern: tool.tagPattern(channel: channel))
        }
        guard let notes else { throw CLIToolReleaseNotesError.noSections }
        return notes
    }

    static func digest(in data: Data) -> String? {
        let matches = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count == 2, words[1] == archiveName || words[1] == "*" + archiveName,
                  words[0].utf8.count == 64, words[0].utf8.allSatisfy({
                      (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
                  })
            else { return nil }
            return String(words[0])
        }
        return matches.count == 1 ? matches.first : nil
    }

    func withExecutable<T: Sendable>(
        version: String, purpose: RequestPurpose, use: (URL, Data) async throws -> T
    ) async throws -> T {
        let channel = tool.channel(of: version)
        guard tool.accepts(version, channel: channel) else { throw Failure.invalidRelease }
        let tag = "v" + version
        let base = URL(string: "https://github.com/\(tool.repository)/releases/download/\(tag)/")!
        let expected: String
        if tool == .nui {
            let sums = try await fetch(base.appendingPathComponent("SHA256SUMS"), purpose, false, 64 * 1024)
            guard let digest = Self.digest(in: sums) else { throw Failure.checksum }
            expected = digest
        } else {
            let data = try await fetch(api.appendingPathComponent("tags").appendingPathComponent(tag),
                                       purpose, false, 2 * 1024 * 1024)
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            guard release.tag_name == tag, accepts(release, channel: channel),
                  let digest = GitHubReleasesSource.sha256Digest(asset(in: release)?.digest)
            else { throw Failure.checksum }
            expected = digest
        }
        let archive = try await fetch(base.appendingPathComponent(tool.archiveName), purpose, false, tool.executableLimit)
        let actual = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard CLIToolTrust.matches(actual, published: expected) else { throw Failure.checksum }

        let directory = try await offCooperativePool {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("duo-zig-cli-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            return url
        }
        defer { await removeItemOffCooperativePool(at: directory) }

        let packed = directory.appendingPathComponent(tool.archiveName)
        try await offCooperativePool { try archive.write(to: packed) }
        let name = tool.kind.rawValue
        let executable = try await executable(in: packed)
        let binary = directory.appendingPathComponent(name)
        try await offCooperativePool {
            guard ZigReleaseCLIProvider.version(in: executable, tool: tool) == version else { throw Failure.wrongExecutable }
            if purpose == .install { try executable.write(to: binary) }
        }
        return try await use(binary, executable)
    }

    private func executable(in archive: URL) async throws -> Data {
        let name = tool.kind.rawValue
        var members = [tool.archiveDirectory + "/" + name]
        // Earlier Graff and Nano tarballs used the archive root.
        if tool != .nui { members += [name, "./" + name] }
        for member in members {
            do {
                return try await StandaloneCLIArchive.executable(
                    named: member, in: archive, limit: tool.executableLimit)
            } catch is StandaloneCLIArchive.InvalidMember {
                try Task.checkCancellation()
            }
        }
        throw Failure.wrongExecutable
    }
}
