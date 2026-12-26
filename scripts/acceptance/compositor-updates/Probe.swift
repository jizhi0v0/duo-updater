import Foundation
import DuoUpdaterCore

public enum CompositorAcceptanceProbe {
    private struct ProbeFailure: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw ProbeFailure(description: message)
        }
    }

    public static func run() throws {
        try CompositorCoreProbe.run()

        let bundleID = "com.wonderassembly.compositor"
        let expectedFeed = "https://raw.githubusercontent.com/robbietilton/Compositor/main/appcast.xml"
        let expectedLegacyFeed = "https://raw.githubusercontent.com/RobbieOnGithub/Compositor/main/appcast.xml"
        let expectedKey = "KZvD724t8QpzTR4OGrHrsCWt538TJ/g/qrTZii+o214="

        // 3. compositor-sparkle-monitors
        let expectedFeedsByID = [
            "sparkle:com.wonderassembly.compositor:stable": expectedFeed,
            "sparkle:com.wonderassembly.compositor:stable:legacy-feed": expectedLegacyFeed,
        ]
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        try expect(Set(entries.map(\.recipeID)) == Set(expectedFeedsByID.keys),
                   "Unexpected AuditedUpdateFeeds recipe IDs: \(entries.map(\.recipeID))")
        for entry in entries {
            try expect(entry.auditDocument == "docs/app-audits/com-wonderassembly-compositor.md",
                       "Unexpected audit document: \(entry.auditDocument)")
            guard case .sparkle(let feed, let publicKey, _) = entry.source else {
                throw ProbeFailure(description: "Expected Sparkle source for \(entry.recipeID)")
            }
            try expect(publicKey == expectedKey, "Unexpected public key for \(entry.recipeID): \(String(describing: publicKey))")
            try expect(feed.absoluteString == expectedFeedsByID[entry.recipeID],
                       "Unexpected feed for \(entry.recipeID): \(feed.absoluteString)")
        }
        try expect(AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.wonderassembly.unknown" }.isEmpty,
                   "Unexpected monitor for unknown bundle ID")
        print("CASE compositor-sparkle-monitors")
    }
}
