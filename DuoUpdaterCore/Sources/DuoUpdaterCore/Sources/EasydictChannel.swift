import Foundation

enum EasydictChannel {
    static let bundleID = "com.izual.Easydict"
    static let betaPreference = "EZConfiguration_kIncludeBetaUpdatesKey"

    static func resolve(includeBeta: Bool) -> ResolvedChannel {
        ResolvedChannel(channel: includeBeta ? .beta : .stable)
    }

    static func resolveCurrent() -> ResolvedChannel {
        let includesBeta = UserDefaults(suiteName: bundleID)?.bool(forKey: betaPreference) ?? false
        return resolve(includeBeta: includesBeta)
    }
}
