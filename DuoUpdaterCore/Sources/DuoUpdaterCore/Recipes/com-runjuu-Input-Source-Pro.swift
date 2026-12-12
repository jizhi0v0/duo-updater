import Foundation

enum com_runjuu_Input_Source_Pro {
    static let bundleID = "com.runjuu.Input-Source-Pro"
    static let stableFeed = URL(string: "https://inputsource.pro/stable/appcast.xml")!
    static let betaFeed = URL(string: "https://inputsource.pro/beta/appcast.xml")!

    // UpdateChannelSettings persists the build's default on first launch.
    // An explicit choice survives installing a build from the other track.
    // History: docs/app-audits/com-runjuu-Input-Source-Pro.md#历史与实测
    static func resolve(bundleStrings: [String: String], preference: Bool?) -> ResolvedChannel {
        // The switch watcher has only an ID. Keep absent, true and false
        // distinct so an opt-out on a fresh beta copy triggers a rescan.
        if bundleStrings.isEmpty {
            guard let preference else { return ResolvedChannel(channel: .undetermined) }
            return ResolvedChannel(channel: preference ? .beta : .stable)
        }
        let buildChannel = bundleStrings["ISPReleaseChannel"]
        // Releases through 2.12 have no marker or updater delegate.
        let beta = buildChannel != nil && (preference ?? (buildChannel == "beta"))
        return ResolvedChannel(channel: beta ? .beta : .stable,
                               feedOverride: beta ? betaFeed : stableFeed)
    }

    static func resolveCurrent(bundleStrings: [String: String]) -> ResolvedChannel {
        guard let defaults = UserDefaults(suiteName: bundleID) else {
            return ResolvedChannel(channel: .undetermined)
        }
        let key = "receivesBetaUpdates"
        let preference = defaults.object(forKey: key) == nil ? nil : defaults.bool(forKey: key)
        return resolve(bundleStrings: bundleStrings, preference: preference)
    }

    static let set = AppRecipeSet(
        family: "com-runjuu-Input-Source-Pro",
        bindingProofs: [
            ChannelProofKey(bundleID, .beta):
                .recipeAnchor(#"^https://inputsource\.pro/beta/appcast\.xml$"#, in: ["feedOverride"]),
        ])
}
