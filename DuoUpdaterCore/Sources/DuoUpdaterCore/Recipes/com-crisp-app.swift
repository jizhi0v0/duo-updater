import Foundation

enum com_crisp_app {
    static let bundleID = "com.crisp.app"
    static let releases = URL(string: "https://github.com/didriksg/Crisp/releases")!

    // Before Sparkle, Crisp used independent integer build counters. Those
    // copies can compare marketing versions and use the vendor's download page.
    static func usesLegacyBuildCounter(_ app: InstalledApp) -> Bool {
        guard app.bundleID == bundleID, !app.hasSparkleUpdater,
              let build = app.buildVersion else { return false }
        return Int(build) != nil
    }

    static let set = AppRecipeSet(
        family: "com-crisp-app",
        sparkleFeeds: [
            // History: docs/app-audits/com-crisp-app.md#历史与实测
            // The first direct releases predate Sparkle. Current releases declare this feed.
            bundleID: URL(string: "https://crispmac.app/appcast.xml")!,
        ],
        changelogPages: [
            bundleID: releases,
        ])
}
