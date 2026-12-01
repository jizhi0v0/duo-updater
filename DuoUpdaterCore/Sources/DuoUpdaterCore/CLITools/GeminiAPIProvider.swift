import Darwin
import Foundation

public struct GeminiAPIInstall: Equatable, Sendable {
    let path: String
    let executable: String
    let binary: GeminiAPIBinary
    let file: StandaloneCLIFileStamp
    let directory: CLIToolProcesses.FileID
    let replaceable: Bool
    fileprivate var target: GeminiAPIRelease.Archive? = nil
}

struct GeminiAPIBinary: Equatable, Sendable {
    enum Architecture: String, Sendable { case arm64, x86_64 }

    static let name = "gemini-api"
    let architecture: Architecture
    let version: String

    static func read(at url: URL) -> Self? {
        guard let architectures = MachOImports.architectures(at: url), architectures.count == 1,
              let architecture = Architecture(rawValue: architectures[0]), let info = GoBuildInfo.read(at: url),
              let version = version(in: info)
        else { return nil }
        return Self(architecture: architecture, version: version)
    }

    static func version(in info: GoBuildInfo) -> String? {
        let module = "github.com/" + GeminiAPIRelease.repository
        guard info.packagePath == module + "/cmd/" + name,
              info.main?.path == module, info.main?.replacement == nil,
              let flags = info.linkerFlags
        else { return nil }
        // GoReleaser's main.version is also what gemini-api --version prints.
        let words = flags.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).split(whereSeparator: \.isWhitespace)
        let setting = "main.version="
        let versions = zip(words, words.dropFirst()).compactMap { option, value in
            option == "-X" && value.hasPrefix(setting) ? String(value.dropFirst(setting.count)) : nil
        }
        guard versions.count == 1, let version = versions.first, GeminiAPIRelease.isVersion(version) else { return nil }
        return version
    }
}

/// Google's standalone Gemini API client as installed by the vendor script.
public struct GeminiAPIProvider: CLIToolProvider {
    // History: docs/app-audits/gemini-api.md#历史与实测
    public let kind: CLIToolKind = .geminiAPI
    public let readsGitHubAPI = true

    private let paths: [String]
    private let release: GeminiAPIRelease

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  customDirectory: ProcessInfo.processInfo.environment["GEMINI_INSTALL_DIR"])
    }

    init(home: URL, systemDirectory: URL = URL(fileURLWithPath: "/usr/local/bin"),
         customDirectory: String? = nil, release: GeminiAPIRelease = GeminiAPIRelease()) {
        var directories = [systemDirectory, home.appendingPathComponent(".local/bin")]
        if let customDirectory, customDirectory.hasPrefix("/") {
            directories.append(URL(fileURLWithPath: customDirectory))
        }
        paths = directories.map { $0.appendingPathComponent(GeminiAPIBinary.name).standardizedFileURL.path }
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
        return CLIToolReport(kind: kind, statuses: statuses, context: .geminiAPI, sightings: installs.map(sighting))
    }

    private func installations() -> [GeminiAPIInstall] {
        var installs: [GeminiAPIInstall] = []
        for install in paths.compactMap(installed(at:)) {
            if let index = installs.firstIndex(where: { $0.executable == install.executable }) {
                if install.replaceable && !installs[index].replaceable { installs[index] = install }
            } else {
                installs.append(install)
            }
        }
        return installs
    }

    private func installed(at path: String) -> GeminiAPIInstall? {
        guard let executable = CLIToolProcesses.realpath(path), !FlyctlScanner.isOtherOwner(executable),
              !executable.hasPrefix("/opt/homebrew/"),
              let file = StandaloneCLIFileStamp.read(at: executable)
        else { return nil }
        let url = URL(fileURLWithPath: executable)
        let parent = url.deletingLastPathComponent().path
        guard let directory = CLIToolProcesses.fileID(parent), let binary = GeminiAPIBinary.read(at: url),
              CLIToolProcesses.realpath(path) == executable, StandaloneCLIFileStamp.read(at: executable) == file,
              CLIToolProcesses.fileID(parent) == directory
        else { return nil }

        let replaceable = StandaloneCLIFileStamp.read(at: path) == file
            && file.links == 1 && file.owner == geteuid() && file.mode & 0o7000 == 0 && file.flags == 0
            && access(path, W_OK) == 0 && access(parent, W_OK | X_OK) == 0
            && StandaloneCLIReplacement.canReplaceMetadata(at: executable)
        return GeminiAPIInstall(path: path, executable: executable, binary: binary, file: file, directory: directory,
                                replaceable: replaceable)
    }

    private func status(_ install: GeminiAPIInstall, latest: GeminiAPIRelease.Published) -> CLIToolStatus {
        switch VersionComparator.compare(install.binary.version, latest.version) {
        case .orderedSame: return verdict(install, latest: latest.version, state: .upToDate)
        case .orderedDescending: return verdict(install, latest: latest.version, state: .ahead)
        case .orderedAscending: break
        }
        guard install.replaceable else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller)
        }
        guard let archive = latest.archive(for: install.binary.architecture) else {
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
        guard status.kind == kind, status.state == .updateAvailable, status.oneClick != nil,
              case .geminiAPI(var checked) = status.detail, checked.path == status.path, paths.contains(checked.path),
              checked.replaceable, let target = checked.target, target.binary.version == status.latestVersion,
              target.binary.architecture == checked.binary.architecture,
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
                let digest = CLIToolTrust.sha256(of: URL(fileURLWithPath: install.executable))
                guard StandaloneCLIFileStamp.read(at: install.executable) == install.file else {
                    throw StandaloneCLIReplacement.Failure.changed
                }
                return digest
            }
            progress("Verifying the installed Gemini API CLI release")
            let original = try await release.tagged(install.binary.version)
            guard let archive = original.archive(for: install.binary.architecture) else {
                throw Refusal.unverifiedInstall
            }
            let work = try await offCooperativePool {
                let scratch = FileManager.default.temporaryDirectory
                    .appendingPathComponent("duo-gemini-api-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                return scratch
            }
            defer { await removeItemOffCooperativePool(at: work) }

            let existing = work.appendingPathComponent("installed")
            let official = try await release.stage(archive, at: existing)
            guard CLIToolTrust.matches(snapshot, published: official) else { throw Refusal.unverifiedInstall }

            let version = target.binary.version
            progress("Downloading and verifying Gemini API CLI \(version)")
            let replacement = work.appendingPathComponent(GeminiAPIBinary.name)
            _ = try await release.stage(target, at: replacement)
            return try await InstallCommit.run("Gemini API CLI replacement") {
                try await offCooperativePool {
                    try StandaloneCLIReplacement.replace(
                        at: install.executable, original: install.file, directory: install.directory,
                        with: replacement, recheck: recheck)
                }
                return .updated(version: version)
            }
        } catch Refusal.busy {
            return .busy("Close gemini-api and try again.")
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "Gemini API CLI update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(force: force)
    }

    private enum Refusal: LocalizedError {
        case busy, unverifiedInstall

        var errorDescription: String? {
            switch self {
            case .busy: "This gemini-api executable is in use."
            case .unverifiedInstall: "The installed gemini-api does not match the official release."
            }
        }
    }

    private static func isRunning(_ install: GeminiAPIInstall) -> Bool {
        let target = CLIToolProcesses.Target(executable: install.executable)
        return CLIToolProcesses.usage(of: [target])[target]?.isRunning == true
    }

    private func sighting(_ install: GeminiAPIInstall) -> CLIToolSighting {
        CLIToolSighting(
            kind: kind, path: install.path, version: install.binary.version,
            state: [install.executable, install.binary.architecture.rawValue, "\(install.file.identity.device)",
                    "\(install.file.identity.inode)", "\(install.file.changedSeconds)", "\(install.file.changedNanoseconds)",
                    "\(install.replaceable)"].joined(separator: "|"))
    }

    private func verdict(
        _ install: GeminiAPIInstall, latest: String? = nil, state: CLIToolState,
        withheld: CLIToolWithheld? = nil, note: String? = nil
    ) -> CLIToolStatus {
        let command = install.target.map { _ in
            CLIToolCommand(executable: "duo", arguments: ["install", install.path], pathPrefix: nil,
                           shellLine: "duo install " + NvmCheck.shellQuoted(install.path))
        }
        return CLIToolStatus(kind: kind, path: install.path, installedVersion: install.binary.version,
                             latestVersion: latest, channel: nil, state: state, oneClick: command,
                             withheld: withheld, note: note, detail: .geminiAPI(install))
    }
}
