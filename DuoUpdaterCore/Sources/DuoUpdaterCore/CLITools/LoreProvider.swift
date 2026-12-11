import CryptoKit
import Darwin
import Foundation

public struct LoreInstall: Sendable, Equatable {
    let path: String
    let executable: String
    let file: StandaloneCLIFileStamp
    let directory: CLIToolProcesses.FileID
    let replaceable: Bool
    var version: String? = nil
    var target: LoreRelease.Archive? = nil
}

/// Epic's standalone Apple Silicon Lore CLI.
public struct LoreProvider: CLIToolProvider {
    // History: docs/app-audits/lore-cli.md#历史与实测
    public let kind: CLIToolKind = .lore
    public let readsGitHubAPI = true

    private let defaultPaths: [String]
    private var paths: [String] { CLIScanFolders.paths(for: "lore", including: defaultPaths) }
    private let release: LoreRelease

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  customDirectory: ProcessInfo.processInfo.environment["LORE_INSTALL_DIR"])
    }

    init(home: URL, customDirectory: String? = nil, release: LoreRelease = LoreRelease(),
         manualBin: URL = URL(fileURLWithPath: "/usr/local/bin")) {
        var directories = [home.appendingPathComponent(".local/bin"), manualBin]
        if let customDirectory, customDirectory.hasPrefix("/") {
            directories.append(URL(fileURLWithPath: customDirectory, isDirectory: true))
        }
        defaultPaths = directories.map { $0.appendingPathComponent("lore").standardizedFileURL.path }
        self.release = release
    }

    public func scan() async -> [CLIToolSighting] { await installations().map(sighting) }

    public func check() async -> CLIToolReport {
        let installs = await installations()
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
        return CLIToolReport(kind: kind, statuses: statuses, context: .lore, sightings: installs.map(sighting))
    }

    private func installations() async -> [LoreInstall] {
        let candidates = await offCooperativePool {
            var found: [LoreInstall] = []
            for install in paths.compactMap(candidate(at:)) {
                if let index = found.firstIndex(where: { $0.executable == install.executable }) {
                    if install.replaceable && !found[index].replaceable { found[index] = install }
                } else {
                    found.append(install)
                }
            }
            return found
        }
        var installs: [LoreInstall] = []
        for candidate in candidates {
            if let install = await readInstallation(candidate) { installs.append(install) }
        }
        return installs
    }

    private func candidate(at path: String) -> LoreInstall? {
        guard let executable = CLIToolProcesses.realpath(path), !FlyctlScanner.isOtherOwner(executable),
              !executable.hasPrefix("/opt/homebrew/"),
              let file = StandaloneCLIFileStamp.read(at: executable)
        else { return nil }
        let parent = (executable as NSString).deletingLastPathComponent
        guard let directory = CLIToolProcesses.fileID(parent) else { return nil }
        let replaceable = StandaloneCLIFileStamp.read(at: path) == file
            && file.links == 1 && file.owner == geteuid() && file.mode & 0o7000 == 0 && file.flags == 0
            && access(path, W_OK) == 0 && access(parent, W_OK | X_OK) == 0
            && StandaloneCLIReplacement.canReplaceMetadata(at: executable)
        return LoreInstall(path: path, executable: executable, file: file, directory: directory,
                           replaceable: replaceable)
    }

    private func readInstallation(_ install: LoreInstall) async -> LoreInstall? {
        let source = URL(fileURLWithPath: install.executable)
        if await offCooperativePool({ CLIToolTrust.hasQuarantine(source) }) {
            return await offCooperativePool {
                Self.isEpicBinary(source) && candidate(at: install.path) == install ? install : nil
            }
        }
        guard let work = try? await offCooperativePool(Self.workDirectory) else { return nil }
        defer { await removeItemOffCooperativePool(at: work) }
        let snapshot = work.appendingPathComponent("lore")
        let verified = await offCooperativePool {
            guard !CLIToolTrust.hasQuarantine(source), let data = try? Self.installedBytes(install) else {
                return false
            }
            do {
                try Self.writeExecutable(data, to: snapshot)
                return Self.isEpicBinary(snapshot) && candidate(at: install.path) == install
            } catch {
                return false
            }
        }
        guard verified else { return nil }
        var result = install
        result.version = await Self.version(of: snapshot, in: work)
        return result
    }

    /// Bind both the version snapshot and the update's original digest to the
    /// observed inode. No symlink, special file, or growing file is read to EOF.
    private static func installedBytes(_ install: LoreInstall) throws -> Data {
        let fd = open(install.executable, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw StandaloneCLIReplacement.Failure.changed }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, StandaloneCLIFileStamp(info) == install.file,
              let data = try handle.read(upToCount: Int(install.file.bytes) + 1),
              data.count == install.file.bytes,
              fstat(fd, &info) == 0, StandaloneCLIFileStamp(info) == install.file
        else { throw StandaloneCLIReplacement.Failure.changed }
        return data
    }

    static func isEpicBinary(_ binary: URL) -> Bool {
        MachOImports.architectures(at: binary) == ["arm64"]
            && CLIToolTrust.signature(of: binary, teamIdentifier: "96DBZ92D3Y",
                                      signingIdentifier: "com.epicgames.lore") == .vendor
    }

    static func writeExecutable(_ data: Data, to binary: URL) throws {
        try data.write(to: binary, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    }

    private static func workDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("duo-lore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return directory
    }

    private static func version(of executable: URL, in work: URL) async -> String? {
        guard let result = try? await ChildProcess.run(
            executable.path, ["--version"],
            environment: ["PATH": CLIToolCommandRunner.systemPath, "HOME": work.path, "TMPDIR": work.path],
            workingDirectory: work, standardOutput: .capture, standardError: .discard,
            deadline: FxScanner.versionDeadline, onCancel: .terminateChild), result.succeeded
        else { return nil }
        return parseVersion(String(decoding: result.standardOutput, as: UTF8.self))
    }

    static func parseVersion(_ output: String) -> String? {
        let line = output.trimmingCharacters(in: .newlines)
        let pattern = #"\Alore "# + LoreRelease.versionPattern + #"(?:\+[0-9A-Za-z.-]{1,64})?\z"#
        guard line.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return String(line.dropFirst("lore ".count).prefix(while: { $0 != "+" }))
    }

    private func status(_ install: LoreInstall, latest: LoreRelease.Published) -> CLIToolStatus {
        guard let version = install.version else {
            return verdict(install, latest: latest.version, state: .unknown, withheld: .versionUnreadable)
        }
        switch VersionComparator.compare(version, latest.version) {
        case .orderedSame: return verdict(install, latest: latest.version, state: .upToDate)
        case .orderedDescending: return verdict(install, latest: latest.version, state: .ahead)
        case .orderedAscending: break
        }
        guard install.replaceable else {
            return verdict(install, latest: latest.version, state: .updateAvailable, withheld: .unsupportedInstaller)
        }
        guard let archive = latest.archive else {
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
              case .lore(var checked) = status.detail, checked.path == status.path, paths.contains(checked.path),
              checked.replaceable, let before = checked.version, let target = checked.target,
              target.version == status.latestVersion, VersionComparator.isNewer(target.version, than: before)
        else { return .notOffered }

        checked.version = nil
        checked.target = nil
        let install = checked
        let recheck: @Sendable () throws -> Void = {
            guard candidate(at: install.path) == install else { throw StandaloneCLIReplacement.Failure.changed }
            guard !Self.isRunning(install) else { throw Refusal.busy }
        }
        do {
            let digest = try await offCooperativePool {
                try recheck()
                let bytes = try Self.installedBytes(install)
                return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            }
            progress("Verifying the installed Lore CLI release")
            guard let original = try await release.tagged(before).archive else { throw Refusal.unverifiedInstall }

            // The row can outlive a change to the release's channel or asset.
            // Revalidate the selected tag without substituting a different update.
            guard try await release.tagged(target.version).archive == target else { throw Refusal.releaseChanged }
            let work = try await offCooperativePool(Self.workDirectory)
            defer { await removeItemOffCooperativePool(at: work) }
            let originalFile = work.appendingPathComponent("installed")
            try await release.stage(original, at: originalFile)
            let published = await offCooperativePool { CLIToolTrust.sha256(of: originalFile) }
            guard CLIToolTrust.matches(digest, published: published) else { throw Refusal.unverifiedInstall }

            progress("Downloading and verifying Lore CLI \(target.version)")
            let executable = work.appendingPathComponent("lore")
            try await release.stage(target, at: executable)
            guard await Self.version(of: executable, in: work) == target.version else {
                throw LoreRelease.Failure.wrongBinary
            }
            return try await InstallCommit.run("Lore CLI replacement") {
                try await offCooperativePool {
                    try StandaloneCLIReplacement.replace(at: install.executable, original: install.file,
                                                         directory: install.directory, with: executable, recheck: recheck)
                }
                return .updated(version: target.version)
            }
        } catch Refusal.busy {
            return .busy("Close the Lore CLI or service and try again.")
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "Lore CLI update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(force: force)
    }

    private enum Refusal: LocalizedError {
        case busy, unverifiedInstall, releaseChanged

        var errorDescription: String? {
            switch self {
            case .busy: "This Lore executable is in use."
            case .unverifiedInstall: "The installed Lore executable does not match the official release archive."
            case .releaseChanged: "The selected Lore CLI archive changed. Check for updates again."
            }
        }
    }

    private static func isRunning(_ install: LoreInstall) -> Bool {
        let target = CLIToolProcesses.Target(executable: install.executable)
        return CLIToolProcesses.usage(of: [target])[target]?.isRunning == true
    }

    private func sighting(_ install: LoreInstall) -> CLIToolSighting {
        CLIToolSighting(kind: kind, path: install.path, version: install.version,
                        state: [install.executable, "\(install.file.identity.device)", "\(install.file.identity.inode)",
                                "\(install.file.changedSeconds)", "\(install.file.changedNanoseconds)",
                                "\(install.replaceable)"].joined(separator: "|"))
    }

    static func terminalCommand(directory: String, version: String) -> CLIToolCommand? {
        // The vendor script writes the directory as one PATH entry inside double quotes in a shell profile.
        let unsafeInProfile = CharacterSet(charactersIn: #""\$`:"# + "\r\n")
        guard directory.rangeOfCharacter(from: unsafeInProfile) == nil else { return nil }
        let script = "https://raw.githubusercontent.com/EpicGames/lore/main/scripts/install.sh"
        let options = ["LORE_DEMO=0", "LORE_SERVER=0", "bash", "-s", "--",
                       "--repo", "EpicGames/lore", "--version", "v" + version, "--install-dir"]
        return CLIToolCommand(
            executable: "curl", arguments: ["-fsSL", script, "|"] + options + [directory], pathPrefix: nil,
            shellLine: "curl -fsSL \(script) | " + options.joined(separator: " ")
                + " " + NvmCheck.shellQuoted(directory))
    }

    private func verdict(
        _ install: LoreInstall, latest: String? = nil, state: CLIToolState,
        withheld: CLIToolWithheld? = nil, note: String? = nil
    ) -> CLIToolStatus {
        let command = install.target.flatMap { target in
            Self.terminalCommand(directory: (install.path as NSString).deletingLastPathComponent, version: target.version)
        }
        return CLIToolStatus(kind: kind, path: install.path, installedVersion: install.version,
                             latestVersion: latest, channel: nil, state: state, oneClick: command,
                             withheld: withheld, note: note, detail: .lore(install), updatesFromReleaseArchive: install.target != nil)
    }
}
