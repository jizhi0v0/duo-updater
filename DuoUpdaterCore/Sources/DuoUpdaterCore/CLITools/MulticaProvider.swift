import Darwin
import Foundation

public struct MulticaProvider: CLIToolProvider {
    public var kind: CLIToolKind { .multica }
    public var readsGitHubAPI: Bool { true }

    typealias Usage = @Sendable ([CLIToolProcesses.Target]) -> [CLIToolProcesses.Target: CLIToolUsage]
    typealias RunCommand = @Sendable (CLIToolCommand, @escaping @Sendable (String) -> Void) async -> CLIToolCommandRunner.Run

    let scanner: MulticaScanner
    let release: MulticaRelease
    let usage: Usage
    let runCommand: RunCommand
    private static let deadline = ChildProcess.Deadline(terminateAfter: .seconds(180), killAfter: .seconds(185))

    public init() {
        self.init(scanner: MulticaScanner(), release: MulticaRelease(), usage: { CLIToolProcesses.usage(of: $0) })
    }

    init(scanner: MulticaScanner, release: MulticaRelease, usage: @escaping Usage, runCommand: @escaping RunCommand = {
        command, progress in
        await CLIToolCommandRunner.run(command, environment: ProcessInfo.processInfo.childEnvironmentWithSystemProxy,
                                       deadline: MulticaProvider.deadline, staging: true, progress: progress)
    }) {
        self.scanner = scanner
        self.release = release
        self.usage = usage
        self.runCommand = runCommand
    }

    public func scan() async -> [CLIToolSighting] {
        await offCooperativePool { scanner.scan().map(Self.sighting) }
    }

    private static func sighting(_ install: MulticaInstall) -> CLIToolSighting {
        CLIToolSighting(
            kind: .multica, path: install.path, version: install.version,
            state: [install.executable, install.binary.architecture.rawValue,
                    "\(install.file.identity.device)", "\(install.file.identity.inode)",
                    "\(install.file.changedSeconds)", "\(install.file.changedNanoseconds)",
                    "\(install.canReplace)"].joined(separator: "|"))
    }

    public func check() async -> CLIToolReport {
        let installs = await offCooperativePool { scanner.scan() }
        let candidates = installs.filter { $0.version.map(MulticaRelease.isVersion) == true }
        let published: Result<MulticaRelease.Published, any Error>?
        if candidates.isEmpty {
            published = nil
        } else {
            do { published = .success(try await release.latest()) }
            catch { published = .failure(error) }
        }
        let outdated: [CLIToolProcesses.Target]
        if case .success(let latest)? = published {
            outdated = candidates.filter { install in
                install.version.map { VersionComparator.isNewer(latest.version, than: $0) } == true
            }.map(\.target)
        } else {
            outdated = []
        }
        let processes = outdated.isEmpty ? [:] : await offCooperativePool { usage(outdated) }
        let statuses = installs.map { Self.status($0, published: published, usage: processes[$0.target]) }
        return CLIToolReport(kind: .multica, statuses: statuses, context: .multica,
                             sightings: installs.map(Self.sighting))
    }

    private static func status(
        _ install: MulticaInstall, published: Result<MulticaRelease.Published, any Error>?, usage: CLIToolUsage?
    ) -> CLIToolStatus {
        func verdict(_ state: CLIToolState, latest: String? = nil, oneClick: CLIToolCommand? = nil,
                     withheld: CLIToolWithheld? = nil, note: String? = nil) -> CLIToolStatus {
            CLIToolStatus(
                kind: .multica, path: install.path, installedVersion: install.version, latestVersion: latest,
                channel: nil, state: state, oneClick: oneClick, withheld: withheld, note: note, detail: .multica(install))
        }

        guard let installed = install.version, MulticaRelease.isVersion(installed), let published else {
            return verdict(.unknown, withheld: .versionUnreadable, note: "No stable Multica version was recorded in this build.")
        }
        let latest: MulticaRelease.Published
        switch published {
        case .success(let release):
            latest = release
        case .failure(let error):
            let limited = GitHubRateLimitGate.isRefusal(error) || (error as? CLIToolReleaseNotesError) == .rateLimited
            return verdict(.unknown, withheld: limited ? .rateLimited : .channelUnreadable,
                           note: "Could not read Multica’s latest GitHub release: \(error.localizedDescription)")
        }
        switch VersionComparator.compare(installed, latest.version) {
        case .orderedSame: return verdict(.upToDate, latest: latest.version)
        case .orderedDescending: return verdict(.ahead, latest: latest.version)
        case .orderedAscending: break
        }

        if let usage, usage.isRunning {
            return verdict(.updateAvailable, latest: latest.version, withheld: .busy, note: busyMessage)
        }
        guard !install.linked, !install.quarantined, install.file.links == 1 else {
            return verdict(.updateAvailable, latest: latest.version, withheld: .unsupportedInstaller,
                           note: "Multica is linked or quarantined.")
        }
        guard latest.archive(for: install.binary.architecture) != nil, latest.checksums != nil else {
            return verdict(.updateAvailable, latest: latest.version, withheld: .unverified,
                           note: "The Multica release has no matching archive and checksum manifest.")
        }
        guard install.writable else {
            // The vendor command can switch to Homebrew under its prefix
            // even if the selected executable was installed from a tarball.
            return verdict(.updateAvailable, latest: latest.version, withheld: .unsupportedInstaller,
                           note: "Multica’s executable or installation directory cannot be updated by this user.")
        }
        return verdict(.updateAvailable, latest: latest.version, oneClick: command(for: install, version: installed))
    }

    private static func command(for install: MulticaInstall, version: String) -> CLIToolCommand {
        // v0.3.2 is the first published update command that verifies the archive checksum.
        guard VersionComparator.compare(version, "0.3.2") != .orderedAscending else {
            return CLIToolCommand(executable: "duo", arguments: ["install", install.path], pathPrefix: nil,
                                  shellLine: "duo install " + NvmCheck.shellQuoted(install.path))
        }
        return vendorCommand(path: install.executable)
    }

    private static func vendorCommand(path: String) -> CLIToolCommand {
        // Multica can switch to Brew based on its prefix. Use the system PATH
        // for this standalone copy and update against the same official feed we checked.
        let environment = ["-u", "MULTICA_RELEASE_API_BASE_URL", "-u", "MULTICA_RELEASE_DOWNLOAD_BASE_URL",
                           "PATH=" + CLIToolCommandRunner.systemPath]
        let shellLine = (["/usr/bin/env"] + environment + [NvmCheck.shellQuoted(path), "update"])
            .joined(separator: " ")
        return CLIToolCommand(executable: "/usr/bin/env", arguments: environment + [path, "update"],
                              pathPrefix: nil, shellLine: shellLine)
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        try await release.notes(force: force)
    }

    private enum UpdateRefusal: LocalizedError {
        case busy
        case unpublished

        var errorDescription: String? {
            switch self {
            case .busy: MulticaProvider.busyMessage
            case .unpublished: "The installed Multica executable differs from the official release."
            }
        }
    }

    static let busyMessage = "This Multica executable is in use. Close its running CLI or daemon and try again."

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        guard status.kind == .multica, let command = status.oneClick, status.state == .updateAvailable,
              case .multica(let installed) = status.detail, status.path == installed.path,
              status.installedVersion == installed.version, installed.canReplace,
              let before = installed.version, let after = status.latestVersion,
              MulticaRelease.isVersion(before), MulticaRelease.isVersion(after),
              VersionComparator.isNewer(after, than: before), command == Self.command(for: installed, version: before)
        else { return .notOffered }

        do {
            let snapshot = try await offCooperativePool {
                guard scanner.reread(installed.path) == installed else { throw StandaloneCLIReplacement.Failure.changed }
                guard usage([installed.target])[installed.target]?.isRunning != true else {
                    throw UpdateRefusal.busy
                }
                return CLIToolTrust.sha256(of: URL(fileURLWithPath: installed.executable))
            }
            progress("Verifying the installed Multica release")
            let work = try await offCooperativePool {
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("duo-multica-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                return directory
            }
            defer { await removeItemOffCooperativePool(at: work) }

            let oldBinary = try await verifiedExecutable(version: before, for: installed.binary.architecture, at: work)
            let originalMatches = await offCooperativePool {
                let digest = CLIToolTrust.sha256(of: oldBinary)
                return CLIToolTrust.matches(snapshot, published: digest)
            }
            guard originalMatches else { throw UpdateRefusal.unpublished }

            progress("Downloading and verifying Multica \(after)")
            let newBinary = try await verifiedExecutable(version: after, for: installed.binary.architecture, at: work)
            let replacement: URL
            if command.executable == "/usr/bin/env" {
                let staged = work.appendingPathComponent("multica")
                try await offCooperativePool {
                    try FileManager.default.copyItem(at: oldBinary, to: staged)
                    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: staged.path)
                }
                let run = await runCommand(Self.vendorCommand(path: staged.path), progress)
                try Task.checkCancellation()
                switch run.result {
                case .couldNotStart(let error):
                    return .failed(message: "could not run Multica update: \(error)", output: run.text)
                case .finished(let outcome) where outcome.succeeded && !outcome.timedOut:
                    let matches = await offCooperativePool {
                        CLIToolTrust.matches(CLIToolTrust.sha256(of: staged), published: CLIToolTrust.sha256(of: newBinary))
                    }
                    guard matches else {
                        return .failed(message: "Multica update did not produce the verified \(after) executable",
                                       output: run.text)
                    }
                    replacement = staged
                case .finished(let outcome) where !outcome.uncaughtSignal && !outcome.timedOut
                    && run.lines.contains(where: { line in
                        [403, 429].contains { code in
                            line.hasSuffix("release API returned \(code)") || line.hasSuffix("GitHub API returned \(code)")
                        }
                    }):
                    // The vendor command has no GitHub token option. The release
                    // fetched by Duo is already pinned and verified.
                    progress("Using the verified Multica \(after) archive because GitHub denied the vendor's request")
                    replacement = newBinary
                case .finished(let outcome):
                    return .failed(message: CLIToolCommandRunner.failureMessage(run.lines, outcome, deadline: Self.deadline),
                                   output: run.text)
                }
            } else {
                replacement = newBinary
            }
            progress("Replacing Multica \(before) with \(after)")
            return try await InstallCommit.run("Multica replacement") {
                try await offCooperativePool {
                    try StandaloneCLIReplacement.replace(
                        at: installed.executable, original: installed.file, directory: installed.directory, with: replacement
                    ) {
                        guard scanner.reread(installed.path) == installed else {
                            throw StandaloneCLIReplacement.Failure.changed
                        }
                        guard usage([installed.target])[installed.target]?.isRunning != true else {
                            throw UpdateRefusal.busy
                        }
                    }
                }
                return .updated(version: after)
            }
        } catch UpdateRefusal.busy {
            return .busy(Self.busyMessage)
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "Multica update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    private func verifiedExecutable(version: String, for architecture: MulticaBinary.Architecture, at work: URL)
        async throws -> URL
    {
        let published = try await release.tagged(version)
        let archive = work.appendingPathComponent("\(version).tar.gz")
        let binary = work.appendingPathComponent("multica-\(version)")
        try await release.verifiedArchive(published, architecture: architecture, into: archive)
        try await MulticaArchive.extract(archive, version: version, architecture: architecture, into: binary)
        return binary
    }
}
