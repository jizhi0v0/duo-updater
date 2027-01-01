import Foundation
import DuoUpdaterCore

// Compiled into DuoKit so the same classification, backup, refusal and
// settlement used by duo install run against the signed fixture.
public enum BaiduCLI {
    private enum Failure: Error { case route, outcome }

    public static func apply(_ result: UpdateResult, failure: Bool) async throws {
        let settings = Settings(updateSettings: UpdateSettings(appStoreUpdateStrategy: .full,
            vendorInstallPolicy: .deferWhenRunning), ignoredKeys: [], skippedVersions: [:],
            customScanPaths: [], maxConcurrency: 12, testFlightDetection: .off, keepBackups: true,
            githubToken: nil, alcove: nil)
        let environment = Install.liveEnvironment(for: result, plannedElevation: [result.app.path.path])
        guard case .install(let route) = Install.classify(result, settings: settings, environment: environment),
              route == .vendor else { throw Failure.route }
        var tally = Install.Tally()
        _ = await Install.apply([.init(result: result, route: route)], settings: settings,
            routes: [.vendor], json: false, keepBackups: settings.keepBackups,
            installedPopulation: [result.app], tally: &tally)
        guard tally.installed == (failure ? 0 : 1), tally.failed == (failure ? 1 : 0)
        else { throw Failure.outcome }
    }
}
