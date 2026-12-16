import Foundation

enum com_yuque_app {
    static let bundleID = "com.yuque.app"
    private static let page = URL(string: "https://www.yuque.com/download/")!
    private static let prefix = #"%22macDownLoadURL%22%3A%22https%3A%2F%2Fapp\.nlark\.com%2Fyuque-desktop%2F"#
    private static let version = #"[0-9]+\.[0-9]+\.[0-9]+"#
    private static let revision = #"(?:\.[0-9]+)?"#
    private static let release = version + revision
    private static let token = #"[A-Za-z0-9]+"#

    // The web page embeds URL-encoded JSON. Only macDownLoadURL is the
    // current Mac product. macLowDownLoadURL names the legacy OS build.
    // Both Info.plist versions omit the optional fourth (package) number. Copy
    // each path component from the same link, including both revisions.
    static let set = AppRecipeSet(
        family: "com-yuque-app",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: page,
                mode: .responseBody,
                versionPattern: prefix + #"(\#(version))\#(revision)%2F\#(token)%2FYuque-\1\#(revision)\.dmg%22"#,
                downloadURL: page,
                entryStartPattern: prefix,
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://app.nlark.com/yuque-desktop/{0}/{1}/Yuque-{2}.dmg",
                        fields: [
                            prefix + #"(\#(release))%2F"#,
                            prefix + #"\#(release)%2F(\#(token))%2F"#,
                            prefix + #"\#(release)%2F\#(token)%2FYuque-(\#(release))\.dmg%22"#,
                        ]),
                    kind: .dmg)),
        ])
}
