import Foundation

enum com_alibaba_DingTalkMac {
    private static let bundleID = "com.alibaba.DingTalkMac"
    private static let notes = URL(string: "https://alidocs.dingtalk.com/i/p/Y7kmbokZp3pgGLq2/docs/AY39rGpMPmeVNOxkzw4DJOZkXKnaoNQ7?dontjump=true")!
    private static let prefix =
        #"https://dtapp-pub\.dingtalk\.com/dingtalk-desktop/mac_dmg/Release/DingTalk_v"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let suffix = #"-Installer_[0-9]+_arm64\.dmg"#

    static let set = AppRecipeSet(
        family: "com-alibaba-DingTalkMac",
        probes: [
            // History: docs/app-audits/com-alibaba-DingTalkMac.md#历史与实测
            // Use the GET Location: the public entry point does not accept HEAD.
            // The universal PKG rewrites sealed Tblive resources during install.
            // The official arm64 PKG leaves the installed app strictly valid.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://www.dingtalk.com/mac/d/qd=mac-arm64")!,
                mode: .redirectFilename,
                versionPattern: #"\A\#(prefix)(\#(version))\#(suffix)\z"#,
                downloadURL: URL(string: "https://www.dingtalk.com/download"),
                changelogURL: notes,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\A(\#(prefix + version + suffix))\z"#),
                    kind: .pkg),
                followRedirects: false,
                hostRequirement: .init(architectures: [.arm64])),
        ],
        changelogs: [
            // The public blackboard can list a release ahead of the Mac download.
            // Follow the requested version's portal node only.
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"<meta\s+property="og:title"\s+content="钉钉(?<version>[0-9]+(?:\.[0-9]+)+)版本新功能介绍">.*?<script id=ssr_frontend_data type="text/json">\s*\{"wordSSRContent":\{"styleTags":".*?","html":"(?<body>.*?)"\}\}\s*</script>"#,
                itemPatterns: [#"\\u003ch3\b(?:(?!\\u003e).)*\\u003e(?<item>(?:(?!\\u003c/h3\\u003e).)*)\\u003c/h3\\u003e(?=(?:(?!\\u003ch[123]\b).)*?（支持[:：](?:(?!\\u003ch[123]\b|用户使用|）).)*?\bMac\b)"#],
                mode: .json,
                escapedMarkup: true,
                maxEntries: 1,
                indexLinkPattern: #"\Q\\\"nodeId\\\":\\\"\E(?<link>[A-Za-z0-9]+)\Q\\\",\\\"title\\\":\\\"\\u9489\\u9489\E{version}\Q\\u7248\\u672c\\u65b0\\u529f\\u80fd\\u4ecb\\u7ecd\\\"\E"#,
                headingPattern: #"\\u003ch1\b.*?\\u003e(?<heading>.*?)\\u003c/h1\\u003e"#),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID,
                requirement: .installedAt(path: "/Applications/DingTalk.app"),
                reason: "the official DingTalk package replaces /Applications/DingTalk.app; use DingTalk’s own updater for a copy in another folder"),
        ])
}
