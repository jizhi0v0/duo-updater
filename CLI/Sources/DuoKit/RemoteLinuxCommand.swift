import DuoUpdaterCore
import Foundation

public enum RemoteLinuxCommand {
    public enum Action: String, Sendable {
        case list, check, sync
    }

    public static func run(_ action: Action, client: RemoteLinuxClient,
                           existing: String?, manifest: URL?, source: String? = nil, json: Bool) async -> Int32 {
        do {
            if action == .sync, let manifest {
                let build = try await client.sync(LinuxCLIManifest(contentsOf: manifest))
                if json {
                    NDJSON.emit(["version": build.version, "build": build.build, "channel": build.channel,
                                 "abi": build.abi, "sha256": build.sha256])
                } else {
                    print("Linux CLI \(build.version) (\(build.build), \(build.abi)) is ready.")
                }
                return 0
            }

            let selection: RemoteLinuxClient.Selection
            if let existing {
                selection = .existing(absolutePath: existing)
            } else if let manifest {
                selection = .managed(try LinuxCLIManifest(contentsOf: manifest))
            } else {
                return 2
            }
            let operation: LinuxPackageOperation = action == .list ? .list : .check
            var catalogDirectories: [URL] = []
            if existing != nil && source == "fingerprints" {
                catalogDirectories = Doctor.appCandidates.map {
                    URL(fileURLWithPath: $0).appending(path: "Contents/Resources/LinuxCLI")
                }
            }
            let snapshot = try await client.query(operation, using: selection, sourceID: source,
                                                  captureWireOutput: json, catalogDirectories: catalogDirectories)
            try Task.checkCancellation()
            if let wire = snapshot.wireOutput {
                do {
                    try FileHandle.standardOutput.write(contentsOf: wire)
                } catch {
                    return 1
                }
            } else {
                for package in snapshot.packages {
                    if let release = package.fingerprint {
                        print(fingerprintLine(package, release: release, schema: snapshot.schema))
                        continue
                    }
                    let candidate = package.candidateVersion.map { " → " + $0 } ?? ""
                    print("\(terminalText(package.name)):\(terminalText(package.architecture))  "
                          + terminalText(package.installedVersion + candidate) + (package.held ? "  [held]" : ""))
                }
                if let inventory = snapshot.fingerprints {
                    let revision = inventory.indexRevision.map { " r\($0)" } ?? ""
                    print("\(snapshot.packages.count) matched, \(inventory.unmatched) unmatched."
                          + " Fingerprint index: \(inventory.indexState.rawValue)\(revision).")
                    if let coverage = snapshot.observationCoverage {
                        for line in coverageLines(coverage) { print(line) }
                    }
                } else if let summary = snapshot.summary {
                    let evidence = snapshot.sourceID == "apt" ? " Index coverage: \(summary.indexCoverage.rawValue)." : ""
                    print("\(snapshot.packages.count) newer candidate(s)." + evidence)
                    if !summary.complete { print("The check is incomplete.") }
                } else {
                    print("\(snapshot.packages.count) installed package(s).")
                }
            }
            return 0
        } catch is CancellationError {
            return 130
        } catch RemoteLinuxError.syncRequired(let request) {
            let build = request.build
            let reason = request.damaged ? "failed verification" : "is missing"
            report("Linux CLI \(terminalText(build.version)) \(reason). Run `duo remote sync` to deploy the selected build.")
            return 1
        } catch RemoteLinuxError.invalidFingerprintIndex where existing != nil {
            report("Could not verify the bundled fingerprint index. Install the matching DuoUpdater.app or use --manifest.")
            return 1
        } catch let error as RemoteLinuxError {
            report(error.localizedDescription)
            return 1
        } catch {
            report("Could not read the Linux CLI manifest or launch the local command.")
            return 1
        }
    }

    private static func fingerprintLine(_ row: LinuxPackageRow, release: LinuxReleaseFingerprint, schema: Int) -> String {
        let copy = row.fingerprintCopyLabel.map { "  " + $0 } ?? ""
        let digest = schema == 3 ? "  SHA-256: \(release.sha256)" : ""
        return terminalText("\(row.name):\(row.architecture)  \(row.installedVersion)\(copy)"
                            + "  release: \(release.publisher)  installed by: unknown" + digest)
    }

    private static func coverageLines(_ coverage: LinuxScanCoverage) -> [String] {
        var lines = ["Scan coverage: \(coverage.state.rawValue)."]
        if let message = coverage.explanation { lines.append(terminalText(message)) }
        return lines
    }

    private static func terminalText(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
    }

    private static func report(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data(("duo: " + text + "\n").utf8))
    }
}
