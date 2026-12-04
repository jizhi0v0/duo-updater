import Foundation

enum RexChannel {
    static let bundleID = "com.superlogical.rex"
    static let preferenceKey = "RexAppUpdateChannel"
    static let armStableFeed = URL(string: "https://blob.superlogical.com/public/rex-app/stable-arm64/appcast.xml")!
    static let armPreviewFeed = URL(string: "https://blob.superlogical.com/public/rex-app/preview-arm64/appcast.xml")!
    static let armSnapshotFeed = URL(string: "https://blob.superlogical.com/public/rex-app/snapshot-arm64/appcast.xml")!

    static let stableFeed = URL(string: "https://blob.superlogical.com/public/rex-app/stable/appcast.xml")!
    static let previewFeed = URL(string: "https://blob.superlogical.com/public/rex-app/preview/appcast.xml")!
    static let snapshotFeed = URL(string: "https://blob.superlogical.com/public/rex-app/snapshot/appcast.xml")!
    static let armFeeds: Set<URL> = [armStableFeed, armPreviewFeed, armSnapshotFeed]
    static let universalFeeds: Set<URL> = [stableFeed, previewFeed, snapshotFeed]
    static let knownFeeds = armFeeds.union(universalFeeds)

    static func resolveCurrent(declaredFeed: URL?) -> ResolvedChannel? {
        CFPreferencesAppSynchronize(bundleID as CFString)
        let preference = CFPreferencesCopyAppValue(preferenceKey as CFString, bundleID as CFString) as? String
        return resolve(preference: preference, declaredFeed: declaredFeed)
    }

    static func resolve(preference: String?, declaredFeed: URL? = nil) -> ResolvedChannel? {
        if let declaredFeed, !knownFeeds.contains(declaredFeed) { return nil }
        let armOnly = declaredFeed.map(armFeeds.contains) ?? false
        let feed: URL
        switch preference {
        case "stable": feed = armOnly ? armStableFeed : stableFeed
        case "preview": feed = armOnly ? armPreviewFeed : previewFeed
        case "snapshot": feed = armOnly ? armSnapshotFeed : snapshotFeed
        default:
            guard let declaredFeed else { return nil }
            feed = declaredFeed
        }
        switch feed {
        case stableFeed, armStableFeed: return ResolvedChannel(channel: .stable, feedOverride: feed)
        case previewFeed, armPreviewFeed: return ResolvedChannel(channel: .preview, feedOverride: feed)
        default: return ResolvedChannel(channel: .nightly, feedOverride: feed)
        }
    }
}
