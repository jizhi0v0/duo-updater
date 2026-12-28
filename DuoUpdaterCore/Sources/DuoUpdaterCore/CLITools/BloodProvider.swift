import Foundation
import CryptoKit

public struct BloodInstall: Sendable, Equatable {
    let path: String
    let binary: URL
    let version: String
    let file: StandaloneCLIFileStamp

    var command: CLIToolCommand {
        CLIToolCommand(executable: binary.path, arguments: ["update"], pathPrefix: nil)
    }
}

/// Only the default selected by tools/install/install.sh. Project pins and
/// inactive toolchains must remain usable after changing the default.
struct BloodProvider: CLIToolProvider {
    let kind = CLIToolKind.blood
    var home = FileManager.default.homeDirectoryForCurrentUser
    var fetch: @Sendable (URL, RequestPurpose, Bool, Int) async throws -> Data = CLIGitHubDownload.get
    private var root: URL { home.appendingPathComponent(".blood") }

    static func valid(_ version: String) -> Bool {
        version.range(of: #"\A(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}\z"#,
                      options: .regularExpression) != nil
    }

    func installed() -> BloodInstall? {
        let fm = FileManager.default
        let path = root.appendingPathComponent("bin/blood").path
        guard (try? fm.destinationOfSymbolicLink(atPath: path)) == "../default/blood",
              let link = try? fm.destinationOfSymbolicLink(atPath: root.appendingPathComponent("default").path),
              link.hasPrefix("toolchains/v") else { return nil }
        let version = String(link.dropFirst("toolchains/v".count))
        let binary = root.appendingPathComponent(link).appendingPathComponent("blood")
        guard Self.valid(version), CLIToolProcesses.realpath(path) == binary.path,
              let file = StandaloneCLIFileStamp.read(at: binary.path),
              file.owner == geteuid(), file.links == 1, file.mode & 0o7022 == 0,
              !CLIToolTrust.hasQuarantine(binary),
              fm.fileExists(atPath: binary.deletingLastPathComponent().appendingPathComponent("std-store/sysroot.k2").path),
              let strings = AppRuntimeDetector.cstrings(at: binary),
              strings.range(of: Data("\0store vintage \0".utf8)) != nil,
              strings.range(of: Data("\0\(version)\0".utf8)) != nil,
              StandaloneCLIFileStamp.read(at: binary.path) == file else { return nil }
        return BloodInstall(path: path, binary: binary, version: version, file: file)
    }

    func scan() async -> [CLIToolSighting] {
        await offCooperativePool { installed().map { [sighting($0)] } ?? [] }
    }

    private func sighting(_ install: BloodInstall) -> CLIToolSighting {
        CLIToolSighting(kind: kind, path: install.path, version: install.version,
                        state: "\(install.file.identity.inode)|\(install.file.changedSeconds)|\(install.file.changedNanoseconds)")
    }

    struct Manifest: Decodable {
        struct Release: Decodable {
            struct Asset: Decodable { let sha256: String }
            let version: String
            let rollout_percent: Int?
            let targets: [String: Asset]
        }
        let schema: Int
        let app, artifact, channel: String
        let release: Release
    }

    private func stable(force: Bool) async throws -> Manifest.Release {
        let url = URL(string: "https://anoma.ly/release/blood/cli/stable.json")!
        let data = try await fetch(url, .versionCheck, force, 1024 * 1024)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.schema == 1, manifest.app == "blood", manifest.artifact == "cli",
              manifest.channel == "stable", Self.valid(manifest.release.version),
              let digest = manifest.release.targets["macos-arm64"]?.sha256,
              digest.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil
        else { throw URLError(.cannotParseResponse) }
        return manifest.release
    }

    func check() async -> CLIToolReport {
        guard let install = await offCooperativePool({ installed() }) else {
            return CLIToolReport(kind: kind, statuses: [], context: .blood)
        }
        let release = try? await stable(force: false)
        let state: CLIToolState
        let reason: CLIToolWithheld?
        if let release {
            switch VersionComparator.compare(install.version, release.version) {
            case .orderedSame: state = .upToDate; reason = nil
            case .orderedDescending: state = .ahead; reason = nil
            case .orderedAscending where (release.rollout_percent ?? 100) != 100:
                state = .unknown; reason = .limitedRollout
            case .orderedAscending: state = .updateAvailable; reason = nil
            }
        } else {
            state = .unknown
            reason = .channelUnreadable
        }
        let status = CLIToolStatus(kind: kind, path: install.path, installedVersion: install.version,
                                   latestVersion: release?.version, channel: nil, state: state,
                                   oneClick: state == .updateAvailable ? install.command : nil,
                                   withheld: reason, note: nil, detail: .blood(install, archiveDigest: release?.targets["macos-arm64"]?.sha256))
        return CLIToolReport(kind: kind, statuses: [status], context: .blood, sightings: [sighting(install)])
    }

    // The compiler is ad-hoc signed. Compare it with the executable from
    // the checksummed upstream archive before allowing it to run.
    private func verify(_ install: BloodInstall, expected: String? = nil) async throws {
        let version = install.version
        let base = URL(string: "https://github.com/anomalyco/blood/releases/download/v\(version)/")!
        let name = "blood-\(version)-macos-arm64.tar.gz"
        let sums = try await fetch(base.appendingPathComponent("SHA256SUMS.txt"), .install, true, 65536)
        let lines = String(decoding: sums, as: UTF8.self).split(separator: "\n").filter { $0.hasSuffix("  " + name) }
        guard lines.count == 1, let digest = lines.first?.prefix(64), lines[0] == digest + "  " + name,
              expected == nil || expected == String(digest) else { throw URLError(.cannotParseResponse) }
        let archive = try await fetch(base.appendingPathComponent(name), .install, true, 256 << 20)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { await removeItemOffCooperativePool(at: work) }
        let file = work.appendingPathComponent(name)
        guard await offCooperativePool({
            SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined() == digest
        }) else { throw URLError(.cannotDecodeContentData) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        try archive.write(to: file)
        try await UvVerifier.untar(file, work)
        guard await offCooperativePool({
            CLIToolTrust.matches(CLIToolTrust.sha256(of: install.binary),
                                 published: CLIToolTrust.sha256(of: work.appendingPathComponent("blood")))
        }) else { throw URLError(.cannotDecodeContentData) }
    }

    func update(_ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void) async -> CLIToolUpdateOutcome {
        guard case .blood(let before, let digest?) = status.detail, status.oneClick == before.command,
              status.path == before.path, let latest = status.latestVersion,
              VersionComparator.compare(before.version, latest) == .orderedAscending,
              await offCooperativePool({ installed() }) == before else { return .notOffered }
        do {
            try await verify(before)
            let release = try await stable(force: true)
            guard release.version == latest, release.targets["macos-arm64"]?.sha256 == digest,
                  (release.rollout_percent ?? 100) == 100,
                  await offCooperativePool({ installed() }) == before, !Task.isCancelled else { return .notOffered }
            let target = CLIToolProcesses.Target(executable: before.binary.path)
            if CLIToolProcesses.usage(of: [target])[target]?.isRunning == true { return .busy("Blood is running") }
            let env = ["HOME": home.path, "BLOOD_HOME": root.path, "PATH": CLIToolCommandRunner.systemPath]
            // Nesting the command suppresses its own commit accounting. Keep
            // the same handoff rule even if post-install verification fails.
            let result: (outcome: CLIToolUpdateOutcome, landed: Bool) = try await InstallCommit.run(
                "blood update", landed: { $0.landed }
            ) {
                let run = await CLIToolCommandRunner.run(before.command, environment: env,
                    deadline: .init(terminateAfter: .seconds(600), killAfter: .seconds(630)),
                    workingDirectory: URL(fileURLWithPath: "/"), progress: progress)
                guard case .finished(let outcome) = run.result else {
                    return (.failed(message: "Could not start Blood", output: run.text), false)
                }
                guard outcome.succeeded else {
                    return (.failed(message: "Blood update failed", output: run.text),
                            outcome.uncaughtSignal || outcome.timedOut)
                }
                InstallCommit.handedOver()
                guard let after = await offCooperativePool({ self.installed() }), after.version == latest else {
                    return (.failed(message: "Blood did not activate \(latest)", output: run.text), true)
                }
                try await self.verify(after, expected: digest)
                guard await offCooperativePool({ self.installed() }) == after else {
                    return (.failed(message: "The default Blood toolchain changed during verification", output: run.text), true)
                }
                return (.updated(version: latest), true)
            }
            return result.outcome
        } catch {
            return .failed(message: "Could not verify Blood", output: error.localizedDescription)
        }
    }

    func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        let url = URL(string: "https://api.github.com/repos/anomalyco/blood/releases?per_page=30")!
        let data = try await fetch(url, .changelog, force, 8 << 20)
        guard let notes = StructuredChangelogDecoder.decode(String(decoding: data, as: UTF8.self),
            format: .gitHubReleases, channel: .stable, maxEntries: nil, tagPattern: #"\Av([0-9]+\.[0-9]+\.[0-9]+)\z"#)
        else { throw CLIToolReleaseNotesError.noSections }
        return notes
    }
}
