import Foundation

/// Feishu's official releases can share both Chromium version fields.
/// Read the signed framework's product version for the mainland stable client.
public enum FeishuBuild {
    public static let bundleID = "com.electron.lark"
    static let versionPattern = #"[0-9]+(?:\.[0-9]+){2}"#

    private struct Manifest: Decodable {
        let appIdName: String
        let isOfficialRelease: Bool
        let appVersion: String
    }

    public static func version(in bundle: URL, bundleID: String?) -> String? {
        guard bundleID == Self.bundleID else { return nil }
        let url = bundle.appendingPathComponent(
            "Contents/Frameworks/Lark Framework.framework/Resources/manifest.json")
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.appIdName == "Feishu",
              manifest.isOfficialRelease,
              manifest.appVersion.range(
                of: #"\A"# + versionPattern + #"\z"#, options: .regularExpression) != nil
        else { return nil }
        return manifest.appVersion
    }
}
