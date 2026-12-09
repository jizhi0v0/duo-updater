import Foundation

/// LinearMouse's Sparkle delegate admits the "beta" tag only when its
/// betaChannelOn preference is enabled. The default is off even in a beta
/// build. Both tracks use the bundle's SUFeedURL.
enum LinearMouseChannel {
    static let bundleID = "com.lujjjh.LinearMouse"

    static func resolve(betaEnabled: Bool, installedVersion: String? = nil) -> ResolvedChannel {
        // Older builds always requested untagged items, even if the shared
        // preference domain now contains an opt-in written by a newer copy.
        if let installedVersion,
           VersionComparator.compare(installedVersion, "0.5.3-beta.2") == .orderedAscending {
            return ResolvedChannel(channel: .stable)
        }
        return ResolvedChannel(channel: betaEnabled ? .beta : .stable)
    }

    static func resolveCurrent(installedVersion: String?) -> ResolvedChannel {
        CFPreferencesAppSynchronize(bundleID as CFString)
        let betaEnabled = CFPreferencesCopyAppValue("betaChannelOn" as CFString, bundleID as CFString) as? Bool
        return resolve(betaEnabled: betaEnabled ?? false, installedVersion: installedVersion)
    }
}
