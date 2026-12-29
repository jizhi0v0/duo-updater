import Darwin
import DuoUpdaterCore
import Foundation

public enum ObservationCommand {
    public static func verify(_ manifest: LinuxCLIManifest) async throws {
        let legacy = try await output(manifest, .legacy)
        let complete = try await output(manifest, .initial)
        let partial = try await output(manifest, .partial)
        let line = "Graff:aarch64  0.302.74.110  release: justrach/codegraff  installed by: unknown"
        let counts = "1 matched, 1 unmatched. Fingerprint index: current r4."
        let reason = String(localized: "Some files or links could not be checked within the CLI folder.")
        let rows = legacy.split(separator: "\n")
        guard rows.count == 2, rows[0].hasPrefix(line + "  SHA-256: "),
              LinuxCLIManifest.isSHA256(String(rows[0].suffix(64))), rows[1] == counts,
              complete == "\(line)\n\(counts)\nScan coverage: complete.\n",
              partial == "\(line)\n\(counts)\nScan coverage: partial.\n\(reason)\n"
        else { throw RemoteLinuxError.invalidResponse }

        let copies = try await output(manifest, .copies)
        let labeled = ["#1", "#2"].map { line.replacingOccurrences(of: "  release:", with: "  \($0)  release:") }
        guard copies == labeled.joined(separator: "\n") + "\n2 matched, 1 unmatched. Fingerprint index: current r4.\nScan coverage: complete.\n"
        else { throw RemoteLinuxError.invalidResponse }
        print("CASE cli-independent-copy-labels")

        let json = try await output(manifest, .partial, json: true)
        let records = try json.split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
        guard records.count == 2, let header = records.first as? [String: Any], header["schemaVersion"] as? Int == 4,
              let coverage = header["coverage"] as? [String: Any], coverage["state"] as? String == "partial",
              let row = records.last as? [String: String], row["observation"] == "matched",
              row["artifactID"].map(LinuxCLIManifest.isSHA256) == true,
              !json.contains(rows[0].suffix(64)), !json.contains("private-"), !json.contains("scopeSalt")
        else { throw RemoteLinuxError.invalidResponse }
        print("CASE cli-private-output")

        let message = try await output(manifest, .futureLedger)
        guard message == "duo: The local fingerprint catalog is unavailable or changed during the query. Retry the query.\n"
        else { throw RemoteLinuxError.invalidResponse }
        print("CASE cli-catalog-failure-guidance")

        let candidates = ["/Applications/DuoUpdater.app", NSHomeDirectory() + "/Applications/DuoUpdater.app"]
        guard Doctor.appCandidates == candidates,
              Doctor.installedAppPath() == candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let command = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "duo-cli")
        else { throw RemoteLinuxError.invalidResponse }
        let result = try await ChildProcess.run(command.path, ["--help"],
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(12)), onCancel: .terminateChild)
        let help = String(decoding: result.standardOutput, as: UTF8.self)
        guard result.succeeded, help.contains("against the verified local catalog. A newer signed catalog takes precedence."),
              help.contains("For the bundled fallback, --manifest looks beside the manifest"),
              help.contains("--existing looks in DuoUpdater.app in /Applications or ~/Applications.")
        else { throw RemoteLinuxError.invalidResponse }
        print("CASE cli-catalog-selection-help")
    }

    /// The exported probe is single-purpose. Capture the command's real
    /// output serially, restoring the case-report stream before any assertion.
    private static func output(_ manifest: LinuxCLIManifest, _ scenario: LinuxTrace.Scenario,
                               json: Bool = false) async throws -> String {
        let invalid = RemoteLinuxError.invalidResponse
        guard let file = tmpfile() else { throw invalid }
        defer { fclose(file) }
        let existing = scenario == .futureLedger
        let stream = existing ? STDERR_FILENO : STDOUT_FILENO
        let saved = dup(stream)
        guard saved >= 0 else { throw invalid }
        defer { close(saved) }
        guard fflush(nil) == 0, dup2(fileno(file), stream) >= 0 else { throw invalid }
        let status: Int32
        do {
            defer { fflush(nil); dup2(saved, stream) }
            status = try await LinuxTrace.withCommand(manifest, scenario: scenario) { client, url in
                await RemoteLinuxCommand.run(.list, client: client, existing: existing ? "/fixture/duo" : nil,
                                             manifest: existing ? nil : url, source: "fingerprints", json: json)
            }
        }
        let handle = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        try handle.seek(toOffset: 0)
        guard status == (existing ? 1 : 0), let data = try handle.readToEnd(), let text = String(data: data, encoding: .utf8)
        else { throw invalid }
        return text
    }
}
