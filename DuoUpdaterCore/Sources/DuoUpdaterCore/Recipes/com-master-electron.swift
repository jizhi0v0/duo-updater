import Foundation

enum com_master_electron {
    static let bundleID = "com.master.electron"
    private static let base = "https://static.mastergo.com/plugins/desktop/macos-arm/"
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let dmg = #"^[ \t]+-[ \t]+url:[ \t]+MasterGo-"#
    private static let hashField = #"\.dmg[ \t]*\r?\n[ \t]+sha512:[ \t]+"#
    private static let digest = #"[A-Za-z0-9+/]{86}=="#

    // History: docs/app-audits/com-master-electron.md#历史与实测
    // Both arm64 packages declare the Intel feed. Use the Apple silicon
    // manifest and require the DMG's digest, distinct from the ZIP's.
    static let set = AppRecipeSet(
        family: "com-master-electron",
        probes: [
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: base + "latest-mac.yml")!,
                mode: .responseBody,
                versionPattern: #"(?ms)\Aversion:[ \t]+(\#(version))[ \t]*\r?$.*?\#(dmg)\1\#(hashField)\#(digest)[ \t]*\r?$"#,
                downloadURL: URL(string: "https://mastergo.com/resource"),
                changelogURL: URL(string: "https://mastergo.com/updateRecord"),
                publishedAtPattern: #"(?m)^releaseDate:[ \t]+'([^'\r\n]+)'"#,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(base + "MasterGo-{version}.dmg"),
                    kind: .dmg,
                    checksumPattern: #"(?m)\#(dmg){version}\#(hashField)(\#(digest))[ \t]*\r?$"#)),
        ])
}
