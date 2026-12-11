import CryptoKit
import Darwin
import Foundation

public typealias GeminiAPIInstall = GoReleaseCLIInstall
public typealias GeminiAPIProvider = GoReleaseCLIProvider

public struct GoReleaseCLIInstall: Equatable, Sendable {
    let path: String
    let executable: String
    let binary: GoReleaseCLIBinary
    let file: StandaloneCLIFileStamp
    let directory: CLIToolProcesses.FileID
    let replaceable: Bool
    fileprivate var target: GoReleaseCLI.Archive? = nil
}

struct GoReleaseCLIBinary: Equatable, Sendable {
    enum Architecture: String, Sendable { case arm64, x86_64 }

    let architecture: Architecture
    let version: String

    static func read(from handle: FileHandle, tool: GoReleaseCLI.Tool) -> Self? {
        guard let architectures = MachOImports.architectures(from: handle), architectures.count == 1,
              let architecture = Architecture(rawValue: architectures[0]),
              tool.assetName(for: architecture) != nil, let info = GoBuildInfo.read(from: handle),
              let version = version(in: info, tool: tool)
        else { return nil }
        return Self(architecture: architecture, version: version)
    }

    static func version(in info: GoBuildInfo, tool: GoReleaseCLI.Tool) -> String? {
        let module = "github.com/" + tool.repository
        guard info.packagePath == module + "/cmd/" + tool.executable,
              let main = info.main, main.path == module, main.replacement == nil
        else { return nil }

        if tool == .imgCLI {
            // Go omits -ldflags from build info under -trimpath. The tagged
            // release is stamped with its module version and clean VCS tree.
            // Stock go install builds carry the module version without this stamp.
            guard info.cleanVCSBuild, main.version.hasPrefix("v"),
                  let version = main.builtVersion, GoReleaseCLI.isVersion(version)
            else { return nil }
            return version
        }

        guard let flags = info.linkerFlags else { return nil }
        // GoReleaser's main.version is also what gemini-api --version prints.
        let words = flags.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).split(whereSeparator: \.isWhitespace)
        let setting = "main.version="
        let versions = zip(words, words.dropFirst()).compactMap { option, value in
            option == "-X" && value.hasPrefix(setting) ? String(value.dropFirst(setting.count)) : nil
        }
        guard versions.count == 1, let version = versions.first, GoReleaseCLI.isVersion(version) else { return nil }
        return version
    }
}

/// Standalone Go CLIs shipped as a single executable in a GitHub release archive.
public struct GoReleaseCLIProvider: CLIToolProvider {
    public var kind: CLIToolKind { release.tool.kind }
    public let readsGitHubAPI = true

    private let defaultPaths: [String]
    private var paths: [String] { CLIScanFolders.paths(for: release.tool.executable, including: defaultPaths) }
    private let release: GoReleaseCLI

    public init() { self.init(.geminiAPI) }

    init(_ tool: GoReleaseCLI.Tool, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(release: GoReleaseCLI(tool: tool), home: home,
                  customDirectory: ProcessInfo.processInfo.environment[tool.installDirectoryVariable])
    }

    init(release: GoReleaseCLI, home: URL, customDirectory: String? = nil) {
        var directories = [home.appendingPathComponent(".local/bin")]
        if release.tool == .geminiAPI {
            directories.insert(URL(fileURLWithPath: "/usr/local/bin"), at: 0)
        }
        if let customDirectory, customDirectory.hasPrefix("/") {
            directories.append(URL(fileURLWithPath: customDirectory))
        }
        defaultPaths = directories.map { $0.appendingPathComponent(release.tool.executable).standardizedFileURL.path }
        self.release = release
    }

    public func scan() async -> [CLIToolSighting] {
        await offCooperativePool { installations().map(sighting) }
    }

    public func check() async -> CLIToolReport {
        let installs = await offCooperativePool { installations() }
        let statuses: [CLIToolStatus]
        if installs.isEmpty {
            statuses = []
        } else {
            do {
                let latest = try await release.latest()
                statuses = await offCooperativePool { installs.map { status($0, latest: latest) } }
            } catch {
                let limited = GitHubRateLimitGate.isRefusal(error) || (error as? CLIToolReleaseNotesError) == .rateLimited
                statuses = installs.map {
                    verdict($0, state: .unknown, withheld: limited ? .rateLimited : .channelUnreadable,
                            note: error.localizedDescription)
                }
            }
        }
        return CLIToolReport(kind: kind, statuses: statuses, context: release.tool == .imgCLI ? .imgCLI : .geminiAPI,
                             sightings: installs.map(sighting))
    }

    private func installations() -> [GoReleaseCLIInstall] {
        var installs: [GoReleaseCLIInstall] = []
        for install in paths.compactMap(installed(at:)) {
            if let index = installs.firstIndex(where: { $0.executable == install.executable }) {
                if install.replaceable && !installs[index].replaceable { installs[index] = install }
            } else {
                installs.append(install)
            }
        }
        return installs
    }

    /// The Go manager may list the same directory as this provider. Only
    /// claim a file here if the standalone scan can actually display it.
    func claims(_ path: String) -> Bool {
        guard let executable = CLIToolProcesses.realpath(path) else { return false }
        return paths.contains { candidate in
            CLIToolProcesses.realpath(candidate) == executable && installed(at: candidate)?.executable == executable
        }
    }

    private func installed(at path: String) -> GoReleaseCLIInstall? {
        guard let executable = CLIToolProcesses.realpath(path), !FlyctlScanner.isOtherOwner(executable),
              release.tool != .geminiAPI || !executable.hasPrefix("/opt/homebrew/"),
              let file = StandaloneCLIFileStamp.read(at: executable)
        else { return nil }
        let parent = (executable as NSString).deletingLastPathComponent
        guard let directory = CLIToolProcesses.fileID(parent),
              let binary = file.read(from: executable, { GoReleaseCLIBinary.read(from: $0, tool: release.tool) }),
              CLIToolProcesses.realpath(path) == executable, StandaloneCLIFileStamp.read(at: executable) == file,
              CLIToolProcesses.fileID(parent) == directory
        else { return nil }

        let replaceable = StandaloneCLIFileStamp.read(at: path) == file
            && file.links == 1 && file.owner == geteuid() && file.mode & 0o7000 == 0 && file.flags == 0
            && access(path, W_OK) == 0 && access(parent, W_OK | X_OK) == 0
            && StandaloneCLIReplacement.canReplaceMetadata(at: executable)
        return GoReleaseCLIInstall(path: path, executable: executable, binary: binary, file: file, directory: directory,
                                replaceable: replaceable)
    }

    private func status(_ install: GoReleaseCLIInstall, latest: GoReleaseCLI.Published) -> CLIToolStatus {
        switch VersionComparator.compare(install.binary.version, latest.version) {
        case .orderedSame: return verdict(install, latest: latest.version, state: .upToDate)
        case .orderedDescending: return verdict(install, latest: latest.version, state: .ahead)
        case .orderedAscending: break
        }
        guard install.replaceable else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller)
        }
        guard let archive = release.archive(in: latest, for: install.binary.architecture) else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unverified)
        }
        guard !Self.isRunning(install) else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .busy)
        }
        var checked = install
        checked.target = archive
        return verdict(checked, latest: latest.version, state: .updateAvailable)
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        guard status.kind == kind, status.state == .updateAvailable, status.canUpdate,
              var checked = installation(in: status.detail), checked.path == status.path, paths.contains(checked.path),
              checked.replaceable, let target = checked.target, target.binary.version == status.latestVersion,
              target.tool == release.tool, target.binary.architecture == checked.binary.architecture,
              VersionComparator.isNewer(target.binary.version, than: checked.binary.version)
        else { return .notOffered }

        checked.target = nil
        let install = checked
        let recheck: @Sendable () throws -> Void = {
            guard installed(at: install.path) == install else { throw StandaloneCLIReplacement.Failure.changed }
            guard !Self.isRunning(install) else { throw Refusal.busy }
        }
        do {
            let snapshot = try await offCooperativePool {
                try recheck()
                guard let digest = install.file.read(from: install.executable, { handle -> String? in
                    guard let bytes = try? handle.read(upToCount: Int(install.file.bytes) + 1),
                          bytes.count == Int(install.file.bytes)
                    else { return nil }
                    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                }) else { throw StandaloneCLIReplacement.Failure.changed }
                return digest
            }
            progress("Verifying the installed \(kind.displayName) release")
            let original = try await release.tagged(install.binary.version)
            guard let archive = release.archive(in: original, for: install.binary.architecture) else {
                throw Refusal.unverifiedInstall(release.tool.executable)
            }
            let work = try await offCooperativePool {
                let scratch = FileManager.default.temporaryDirectory
                    .appendingPathComponent("duo-\(release.tool.executable)-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                return scratch
            }
            defer { await removeItemOffCooperativePool(at: work) }

            let existing = work.appendingPathComponent("installed")
            let official = try await release.stage(archive, at: existing)
            guard CLIToolTrust.matches(snapshot, published: official) else { throw Refusal.unverifiedInstall(release.tool.executable) }

            let version = target.binary.version
            progress("Downloading and verifying \(kind.displayName) \(version)")
            let replacement = work.appendingPathComponent(release.tool.executable)
            _ = try await release.stage(target, at: replacement)
            return try await InstallCommit.run("\(kind.displayName) replacement") {
                try await offCooperativePool {
                    try StandaloneCLIReplacement.replace(
                        at: install.executable, original: install.file, directory: install.directory,
                        with: replacement, recheck: recheck)
                }
                return .updated(version: version)
            }
        } catch Refusal.busy {
            return .busy("Close \(release.tool.executable) and try again.")
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "\(kind.displayName) update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(force: force)
    }

    private func installation(in detail: CLIToolStatus.Detail) -> GoReleaseCLIInstall? {
        switch (release.tool, detail) {
        case (.geminiAPI, .geminiAPI(let install)), (.imgCLI, .imgCLI(let install)): install
        default: nil
        }
    }

    private enum Refusal: LocalizedError {
        case busy
        case unverifiedInstall(String)

        var errorDescription: String? {
            switch self {
            case .busy: "This executable is in use."
            case .unverifiedInstall(let name): "The installed \(name) does not match the official release."
            }
        }
    }

    private static func isRunning(_ install: GoReleaseCLIInstall) -> Bool {
        let target = CLIToolProcesses.Target(executable: install.executable)
        return CLIToolProcesses.usage(of: [target])[target]?.isRunning == true
    }

    private func sighting(_ install: GoReleaseCLIInstall) -> CLIToolSighting {
        CLIToolSighting(
            kind: kind, path: install.path, version: install.binary.version,
            state: [install.executable, install.binary.architecture.rawValue, "\(install.file.identity.device)",
                    "\(install.file.identity.inode)", "\(install.file.changedSeconds)", "\(install.file.changedNanoseconds)",
                    "\(install.replaceable)"].joined(separator: "|"))
    }

    private func verdict(
        _ install: GoReleaseCLIInstall, latest: String? = nil, state: CLIToolState,
        withheld: CLIToolWithheld? = nil, note: String? = nil
    ) -> CLIToolStatus {
        let command = install.target.map { target in
            let tool = release.tool
            let script = tool == .imgCLI ? "https://img-cli.dev/install.sh"
                : "https://raw.githubusercontent.com/google-gemini/gemini-api-cli/main/scripts/install.sh"
            let directory = (install.path as NSString).deletingLastPathComponent
            let variable = tool.installDirectoryVariable
            let version = "v\(target.binary.version)"
            // Target the checked official release even in a shell configured for a mirror or older tag.
            let releaseOptions = tool == .imgCLI
                ? ["IMG_CLI_VERSION=\(version)", "IMG_CLI_DOWNLOAD_URL="] : ["GEMINI_VERSION=\(version)"]
            // Gemini's script chooses the archive using uname -m.
            let shell = tool == .geminiAPI ? ["arch", "-\(install.binary.architecture.rawValue)", "/bin/bash"] : ["bash"]
            return CLIToolCommand(
                executable: "curl", arguments: ["-fsSL", script, "|", "\(variable)=\(directory)"] + releaseOptions + shell,
                pathPrefix: nil,
                shellLine: "curl -fsSL \(script) | \(variable)=\(NvmCheck.shellQuoted(directory)) "
                    + (releaseOptions + shell).joined(separator: " "))
        }
        return CLIToolStatus(kind: kind, path: install.path, installedVersion: install.binary.version,
                             latestVersion: latest, channel: nil, state: state, oneClick: command,
                             withheld: withheld, note: note, detail: release.tool == .imgCLI ? .imgCLI(install) : .geminiAPI(install),
                             updatesFromReleaseArchive: install.target != nil)
    }
}
