import Foundation

enum com_mgtv_pcclientx {
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let macButton = #"title:"Mac端下载"[^{}]*?btn1_url:"https:\\u002F\\u002Fdownload\.imgo\.tv\\u002Fapp\\u002Fmac\\u002F"#
    private static let slash = #"\\u002F"#
    private static let name = #"mgtv-mango2?"#

    static let set = AppRecipeSet(
        family: "com-mgtv-pcclientx",
        probes: [
            // History: docs/app-audits/com-mgtv-pcclientx.md#历史与实测
            // The site's Mac button stores the DMG address with escaped
            // slashes. Preserve the published filename stem and version.
            VendorProbeRecipe(
                bundleID: "com.mgtv.pcclientx",
                url: URL(string: "https://www.mgtv.com/app/")!,
                mode: .responseBody,
                versionPattern: #"\#(macButton)(\#(version))\#(slash + name)-\1\.dmg""#,
                downloadURL: URL(string: "https://www.mgtv.com/app/"),
                install: VendorInstallSpec(
                    urlSource: .bodyTemplate(
                        "https://download.imgo.tv/app/mac/{0}/{1}-{0}.dmg",
                        fields: [
                            #"\#(macButton)(\#(version))\#(slash + name)-\1\.dmg""#,
                            #"\#(macButton + version + slash)(\#(name))-\#(version)\.dmg""#,
                        ]),
                    kind: .dmg)),
        ])
}
