import Darwin
import Foundation

extension OpencodeUpdater {
    // The published 2.4.3 arm64 binary is 240,574,528 bytes. Bound both
    // extraction and the replacement's file checks.
    private static let secondBinaryLimit = 512 * 1024 * 1024

    static func secondOriginal(at path: String) -> StandaloneCLIFileStamp? {
        guard let file = StandaloneCLIFileStamp.read(at: path, maxBytes: off_t(secondBinaryLimit)),
              file.links == 1, file.owner == geteuid(), file.flags == 0, file.mode & 0o7000 == 0,
              access(path, W_OK) == 0, access((path as NSString).deletingLastPathComponent, W_OK | X_OK) == 0,
              StandaloneCLIReplacement.canReplaceMetadata(at: path)
        else { return nil }
        return file
    }

    func updateSecond(
        _ install: OpencodeInstall, command: CLIToolCommand, before: String, architecture: String,
        progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        let limit = Self.secondBinaryLimit
        let parent = scanner.location.deletingLastPathComponent()
        do {
            let (path, original, directoryID) = try await offCooperativePool {
                let directory = parent.resolvingSymlinksInPath()
                let path = directory.appendingPathComponent(scanner.location.lastPathComponent).path
                guard let directoryID = CLIToolProcesses.fileID(directory.path),
                      CLIToolProcesses.fileID(parent.path) == directoryID,
                      let original = Self.secondOriginal(at: path),
                      let now = scanner.scan(), now.path == install.path, now.problem == nil,
                      now.version == before, now.architecture == architecture,
                      Self.secondOriginal(at: path) == original,
                      CLIToolProcesses.fileID(parent.path) == directoryID
                else { throw StandaloneCLIReplacement.Failure.changed }
                return (path, original, directoryID)
            }

            let newest = await check.second()
            try Task.checkCancellation()
            guard let target = newest else {
                return .failed(message: "not run: could not read OpenCode 2's release channel", output: "")
            }
            guard OpencodeRelease.major(of: before) == 2, OpencodeRelease.isVersion(target),
                  OpencodeRelease.major(of: target) == 2,
                  OpencodeRelease.compare(before, target) == .orderedAscending,
                  architecture == "arm64" || architecture == "x64"
            else {
                return .failed(message: "not run: no newer OpenCode release on the installed major line", output: "")
            }

            let work = try await offCooperativePool {
                let work = FileManager.default.temporaryDirectory
                    .appendingPathComponent("duo-opencode-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                return work
            }
            defer { await removeItemOffCooperativePool(at: work) }
            let staged = OpencodeScanner(home: work, checkSignature: scanner.checkSignature,
                                         readArchitecture: scanner.readArchitecture)
            try await offCooperativePool {
                try FileManager.default.createDirectory(at: staged.location.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
            }
            let output: String
            if command.executable == install.path {
                guard architecture == "arm64",
                      command == OpencodeCheck.secondCommand(path: install.path, version: target) else {
                    return .failed(message: "not run: OpenCode's offered version changed; check again", output: "")
                }
                // The vendor installer owns its staging home, including its
                // opencode2 compatibility shim and any shell configuration.
                try await offCooperativePool {
                    try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: staged.location)
                    guard Self.secondOriginal(at: path) == original,
                          let copy = staged.scan().map(staged.withSignature),
                          copy.version == before, copy.architecture == architecture, copy.signature == .vendor,
                          !CLIToolTrust.hasQuarantine(staged.location)
                    else { throw StandaloneCLIReplacement.Failure.changed }
                }
                var childEnvironment = environment()
                for key in Self.overrides + ["NPM_CONFIG_REGISTRY", "npm_config_registry"] { childEnvironment[key] = nil }
                childEnvironment["HOME"] = staged.home.path
                childEnvironment["PATH"] = CLIToolCommandRunner.systemPath
                childEnvironment["TMPDIR"] = staged.home.path + "/"
                let run = await CLIToolCommandRunner.run(
                    OpencodeCheck.secondCommand(path: staged.location.path, version: target),
                    environment: childEnvironment, deadline: deadline, staging: true, progress: progress)
                try Task.checkCancellation()
                switch run.result {
                case .couldNotStart(let error):
                    return .failed(message: "could not run OpenCode upgrade: \(error)", output: run.text)
                case .finished(let outcome) where !outcome.succeeded || outcome.timedOut:
                    return .failed(message: Self.failureMessage(run.lines, outcome, deadline: deadline), output: run.text)
                case .finished:
                    output = run.text
                }
            } else {
                progress("Downloading OpenCode \(target)")
                let archive: URL
                do {
                    archive = try await downloadSecond(Self.secondArchive(target, architecture: architecture, scope: "@opencode"), work)
                } catch Downloader.DownloadError.httpStatus(404) {
                    archive = try await downloadSecond(Self.secondArchive(target, architecture: architecture, scope: "@opencode-ai"), work)
                }
                let bytes = try await StandaloneCLIArchive.executable(named: "package/bin/opencode", in: archive, limit: limit)
                try await offCooperativePool { try bytes.write(to: staged.location) }
                output = ""
            }

            let candidate = await offCooperativePool { staged.scan().map(staged.withSignature) }
            let verdict = Self.verdict(after: candidate, target: target, output: output)
            guard case .updated = verdict else { return verdict }
            guard candidate?.architecture == architecture else {
                return .failed(message: "OpenCode \(target) has the wrong architecture", output: output)
            }
            return try await InstallCommit.run("OpenCode replacement") {
                try await offCooperativePool {
                    try StandaloneCLIReplacement.replace(
                        at: path, original: original, directory: directoryID, with: staged.location,
                        maxBytes: off_t(limit)
                    ) {
                        guard settings().autoUpdate else { throw SecondRefusal.disabled }
                        if let active = busy() { throw SecondRefusal.busy(active.description) }
                        guard CLIToolProcesses.fileID(parent.path) == directoryID else {
                            throw StandaloneCLIReplacement.Failure.changed
                        }
                    }
                }
                return verdict
            }
        } catch SecondRefusal.disabled {
            return .notOffered
        } catch SecondRefusal.busy(let message) {
            return .busy(message)
        } catch StandaloneCLIReplacement.Failure.inProgress {
            return .busy(StandaloneCLIReplacement.Failure.inProgress.localizedDescription)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .stopped(message: "OpenCode update cancelled", output: "", complete: true)
            }
            return .failed(message: error.localizedDescription, output: "")
        }
    }

    private enum SecondRefusal: Error {
        case disabled
        case busy(String)
    }

    /// The macOS package and fallback scope used by the vendor's pinned 2.x installer.
    private static func secondArchive(_ version: String, architecture: String, scope: String) -> URL {
        let name = "cli-darwin-\(architecture)"
        return URL(string: "https://registry.npmjs.org/\(scope)/\(name)/-/\(name)-\(version).tgz")!
    }
}
