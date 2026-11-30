import CryptoKit
import Darwin
import Foundation

public struct NuiInstall: Sendable, Equatable {
    public let path: String
    public let version: String
    fileprivate let architecture: NuiRelease.Architecture
    fileprivate let executable: String
    fileprivate let file: StandaloneCLIFileStamp
    fileprivate let directory: CLIToolProcesses.FileID
    fileprivate let replaceable: Bool
    fileprivate var target: String?
}

/// The standalone compiler frontend from justrach/nanoui.
public struct NuiProvider: CLIToolProvider {
    // History: docs/app-audits/nui.md#历史与实测
    public let kind: CLIToolKind = .nui
    public let readsGitHubAPI = true

    private let paths: [String]
    private let release: NuiRelease

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  installDirectory: ProcessInfo.processInfo.environment["NUI_INSTALL_DIR"])
    }

    init(home: URL, installDirectory: String? = nil, release: NuiRelease = NuiRelease()) {
        var directories = [home.appendingPathComponent(".local/bin")]
        if let installDirectory, installDirectory.hasPrefix("/") {
            directories.append(URL(fileURLWithPath: installDirectory))
        }
        paths = directories.map { $0.appendingPathComponent("nui").standardizedFileURL.path }
        self.release = release
    }

    public func scan() async -> [CLIToolSighting] {
        await offCooperativePool { installations().map(sighting) }
    }

    public func check() async -> CLIToolReport {
        let installs = await offCooperativePool { installations() }
        var statuses: [CLIToolStatus] = []
        if !installs.isEmpty {
            do {
                let latest = try await release.latest()
                for install in installs {
                    statuses.append(await status(install, latest: latest))
                }
            } catch {
                statuses = installs.map {
                    verdict($0, state: .unknown, withheld: Self.isRateLimited(error) ? .rateLimited : .channelUnreadable,
                            note: error.localizedDescription)
                }
            }
        }
        return CLIToolReport(kind: kind, statuses: statuses, context: .nui, sightings: installs.map(sighting))
    }

    private func installations() -> [NuiInstall] {
        var installs: [NuiInstall] = []
        for install in paths.compactMap(installed(at:)) {
            if let index = installs.firstIndex(where: { $0.executable == install.executable }) {
                if install.replaceable && !installs[index].replaceable { installs[index] = install }
            } else {
                installs.append(install)
            }
        }
        return installs
    }

    private func installed(at path: String) -> NuiInstall? {
        guard let executable = CLIToolProcesses.realpath(path), !FlyctlScanner.isOtherOwner(executable) else { return nil }
        let parent = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        guard let file = StandaloneCLIFileStamp.read(at: executable), file.bytes <= NuiRelease.executableLimit,
              let directory = CLIToolProcesses.fileID(parent),
              let data = Self.readExecutable(at: executable, stamp: file),
              let architecture = NuiRelease.Architecture(header: data), let version = Self.version(in: data),
              CLIToolProcesses.realpath(path) == executable, StandaloneCLIFileStamp.read(at: executable) == file,
              CLIToolProcesses.fileID(parent) == directory
        else { return nil }

        let replaceable = StandaloneCLIFileStamp.read(at: path) == file
            && file.links == 1 && file.owner == geteuid() && file.mode & 0o7000 == 0
            && access(path, W_OK) == 0 && access(parent, W_OK | X_OK) == 0
            && Self.canReplaceMetadata(at: executable)
        return NuiInstall(path: path, version: version, architecture: architecture, executable: executable,
                          file: file, directory: directory, replaceable: replaceable)
    }

    private static func canReplaceMetadata(at path: String) -> Bool {
        // The shared replacement preserves mode, owner and ACL. An inode's
        // system provenance can be regenerated; leave other attributes in place.
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        if size == 0 { return true }
        guard size > 0, size <= 64 * 1024 else { return false }
        var names = [UInt8](repeating: 0, count: size)
        let read = names.withUnsafeMutableBytes { buffer in
            listxattr(path, buffer.baseAddress?.assumingMemoryBound(to: CChar.self), size, XATTR_NOFOLLOW)
        }
        guard read == size else { return false }
        return names.split(separator: 0).allSatisfy {
            $0.elementsEqual("com.apple.provenance".utf8)
        }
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

    static func version(in data: Data) -> String? {
        var from = data.startIndex
        var version: String?
        while let marker = data.range(of: versionMarker, in: from..<data.endIndex) {
            from = marker.upperBound
            let suffix = data[from...].prefix(32)
            guard let end = suffix.firstIndex(of: 0) else { continue }
            let candidate = String(decoding: suffix[..<end], as: UTF8.self)
            guard NuiRelease.stableVersion(candidate) != nil else { continue }
            if let version, version != candidate { return nil }
            version = candidate
        }
        return version
    }

    private func status(_ install: NuiInstall, latest: NuiRelease.Published) async -> CLIToolStatus {
        if install.version == latest.version { return verdict(install, latest: latest.version, state: .upToDate) }
        if VersionComparator.isNewer(install.version, than: latest.version) {
            return verdict(install, latest: latest.version, state: .ahead)
        }
        guard install.replaceable else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller)
        }
        guard latest.architectures.contains(install.architecture) else {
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
        guard status.kind == kind, status.state == .updateAvailable, status.oneClick != nil,
              case .nui(var checked) = status.detail, checked.path == status.path, paths.contains(checked.path),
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
            progress("Downloading and verifying nui \(target)")
            return try await release.withExecutable(version: target, architecture: install.architecture, purpose: .install) { binary, _ in
                progress("Replacing nui \(install.version) with \(target)")
                return try await InstallCommit.run("nui replacement") {
                    try await offCooperativePool {
                        try StandaloneCLIReplacement.replace(
                            at: install.executable, original: install.file, directory: install.directory,
                            with: binary, recheck: recheck)
                    }
                    return .updated(version: target)
                }
            }
        } catch InUse.running {
            return .busy("Close nui and try again.")
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "nui update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(force: force)
    }

    private func verifyInstalled(_ install: NuiInstall) async throws {
        try await release.withExecutable(version: install.version, architecture: install.architecture, purpose: .versionCheck) { _, official in
            try await offCooperativePool {
                guard Self.readExecutable(at: install.executable, stamp: install.file) == official,
                      StandaloneCLIFileStamp.read(at: install.executable) == install.file
                else { throw NuiRelease.Failure.unverifiedInstall }
            }
        }
    }

    private enum InUse: Error { case running }

    private func isRunning(_ install: NuiInstall) -> Bool {
        let target = CLIToolProcesses.Target(executable: install.executable)
        return CLIToolProcesses.usage(of: [target])[target]?.isRunning == true
    }

    private func sighting(_ install: NuiInstall) -> CLIToolSighting {
        CLIToolSighting(kind: kind, path: install.path, version: install.version,
                        state: "\(install.file.identity.inode)|\(install.file.changedSeconds)|\(install.file.changedNanoseconds)|\(install.replaceable)")
    }

    private func verdict(
        _ install: NuiInstall, latest: String? = nil, state: CLIToolState,
        withheld: CLIToolWithheld? = nil, note: String? = nil
    ) -> CLIToolStatus {
        let command = install.target.map { _ in
            CLIToolCommand(executable: "duo", arguments: ["install", install.path], pathPrefix: nil,
                           shellLine: "duo install " + NvmCheck.shellQuoted(install.path))
        }
        return CLIToolStatus(kind: kind, path: install.path, installedVersion: install.version, latestVersion: latest,
                             channel: nil, state: state, oneClick: command, withheld: withheld, note: note,
                             detail: .nui(install))
    }

    private static func isRateLimited(_ error: any Error) -> Bool {
        GitHubRateLimitGate.isRefusal(error) || (error as? CLIToolReleaseNotesError) == .rateLimited
    }
}

struct NuiRelease: Sendable {
    static let repository = "justrach/nanoui"
    enum Architecture: String, Sendable, CaseIterable {
        case arm64 = "aarch64"
        case intel = "x86_64"

        init?(header: Data) {
            // MH_MAGIC_64 and the CPU type in the thin Mach-O header.
            if header.starts(with: [0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1]) { self = .arm64 }
            else if header.starts(with: [0xcf, 0xfa, 0xed, 0xfe, 0x07, 0, 0, 1]) { self = .intel }
            else { return nil }
        }

        var directory: String { "nui-macos-\(rawValue)" }
        var archive: String { directory + ".tar.gz" }
    }

    static let executableLimit = 8 * 1024 * 1024
    private static let tagPattern = #"^v([0-9]+\.[0-9]+\.[0-9]+)$"#
    private static let api = URL(string: "https://api.github.com/repos/\(repository)/releases")!

    typealias Fetch = @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data
    var fetch: Fetch = CLIGitHubDownload.get

    struct Published: Sendable {
        let version: String
        let architectures: Set<Architecture>
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    enum Failure: LocalizedError {
        case invalidRelease, checksum, wrongExecutable, unverifiedInstall

        var errorDescription: String? {
            switch self {
            case .invalidRelease: "GitHub did not return a stable NanoUI release."
            case .checksum: "The nui archive could not be verified against its official SHA256SUMS."
            case .wrongExecutable: "The archive does not contain a nui executable of the expected version and architecture."
            case .unverifiedInstall: "The installed nui does not match the official release."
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

    func latest() async throws -> Published {
        let data = try await fetch(Self.api.appendingPathComponent("latest"), .versionCheck, false, 2 * 1024 * 1024)
        guard let info = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              !info.draft, !info.prerelease, info.tag_name.hasPrefix("v"),
              Self.stableVersion(String(info.tag_name.dropFirst())) != nil
        else { throw Failure.invalidRelease }
        let names = info.assets.map(\.name)
        let sumsAvailable = names.filter { $0 == "SHA256SUMS" }.count == 1
        let architectures = Architecture.allCases.filter { architecture in
            sumsAvailable && names.filter { $0 == architecture.archive }.count == 1
        }
        return Published(version: String(info.tag_name.dropFirst()), architectures: Set(architectures))
    }

    func notes(force: Bool) async throws -> Changelog {
        let url = URL(string: Self.api.absoluteString + "?per_page=30")!
        let data = try await fetch(url, .changelog, force, 8 * 1024 * 1024)
        let notes = await offCooperativePool {
            StructuredChangelogDecoder.decode(String(decoding: data, as: UTF8.self), format: .gitHubReleases,
                                              channel: .stable, maxEntries: nil, tagPattern: Self.tagPattern)
        }
        guard let notes else { throw CLIToolReleaseNotesError.noSections }
        return notes
    }

    static func digest(in data: Data, archiveName: String) -> String? {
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
        version: String, architecture: Architecture, purpose: RequestPurpose,
        use: (URL, Data) async throws -> T
    ) async throws -> T {
        guard Self.stableVersion(version) != nil else { throw Failure.invalidRelease }
        let base = URL(string: "https://github.com/\(Self.repository)/releases/download/v\(version)/")!
        let sums = try await fetch(base.appendingPathComponent("SHA256SUMS"), purpose, false, 64 * 1024)
        guard let expected = Self.digest(in: sums, archiveName: architecture.archive) else { throw Failure.checksum }
        let archive = try await fetch(base.appendingPathComponent(architecture.archive), purpose, false, Self.executableLimit)
        let actual = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard CLIToolTrust.matches(actual, published: expected) else { throw Failure.checksum }

        let directory = try await offCooperativePool {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("duo-nui-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            return url
        }
        defer { await removeItemOffCooperativePool(at: directory) }

        let packed = directory.appendingPathComponent(architecture.archive)
        try await offCooperativePool { try archive.write(to: packed) }
        let executable = try await StandaloneCLIArchive.executable(named: architecture.directory + "/nui", in: packed,
                                                                   limit: Self.executableLimit)
        let binary = directory.appendingPathComponent("nui")
        try await offCooperativePool {
            guard Architecture(header: executable) == architecture, NuiProvider.version(in: executable) == version
            else { throw Failure.wrongExecutable }
            if purpose == .install { try executable.write(to: binary) }
        }
        return try await use(binary, executable)
    }
}
