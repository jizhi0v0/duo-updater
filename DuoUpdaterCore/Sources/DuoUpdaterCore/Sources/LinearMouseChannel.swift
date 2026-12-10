import Foundation

/// LinearMouse's Sparkle delegate admits the "beta" tag only when its
/// betaChannelOn preference is enabled. The default is off even in a beta
/// build. Both tracks use the bundle's SUFeedURL.
enum LinearMouseChannel {
    static let bundleID = "com.lujjjh.LinearMouse"

    static func resolve(betaEnabled: Bool, installedVersion: String? = nil) -> ResolvedChannel {
        resolve(installedVersion: installedVersion) { betaEnabled }
    }

    static func resolve(installedVersion: String?, preference: () -> Bool?) -> ResolvedChannel {
        // Older builds always requested untagged items, even if the shared
        // preference domain now contains an opt-in written by a newer copy.
        if let installedVersion,
           VersionComparator.compare(installedVersion, "0.5.3-beta.2") == .orderedAscending {
            return ResolvedChannel(channel: .stable)
        }
        guard let betaEnabled = preference() else { return ResolvedChannel(channel: .undetermined) }
        return ResolvedChannel(channel: betaEnabled ? .beta : .stable)
    }

    static func resolveCurrent(installedVersion: String?) -> ResolvedChannel {
        resolve(installedVersion: installedVersion) {
            let domain = bundleID as CFString
            guard CFPreferencesAppSynchronize(domain) else { return nil }
            guard let value = CFPreferencesCopyAppValue("betaChannelOn" as CFString, domain) else { return false }
            return value as? Bool
        }
    }
}
