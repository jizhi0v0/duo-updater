import DuoUpdaterCore
import Foundation

public enum ObservationCommand {
    public static func verify(_ samples: ObservationSamples) throws {
        let row = samples.complete.packages.first!
        let release = row.fingerprint!
        let legacy = RemoteLinuxCommand.fingerprintLine(row, release: release, schema: 3)
        let current = RemoteLinuxCommand.fingerprintLine(row, release: release, schema: 4)
        let warnings = RemoteLinuxCommand.coverageLines(samples.partial.observationCoverage!)
        let complete = RemoteLinuxCommand.coverageLines(samples.complete.observationCoverage!)
        guard legacy.contains("SHA-256: " + release.sha256), !current.contains(release.sha256),
              current.contains(row.name), current.contains(release.publisher), current.contains("installed by: unknown"),
              warnings.first == "Scan coverage: partial.", warnings.count == 2,
              warnings.last == samples.partial.observationCoverage?.explanation,
              complete == ["Scan coverage: complete."] else { throw RemoteLinuxError.invalidResponse }
        print("CASE cli-private-output")
    }
}
