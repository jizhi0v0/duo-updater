import Foundation

enum com_crisp_app {
    static let set = AppRecipeSet(
        family: "com-crisp-app",
        sparkleFeeds: [
            // History: docs/app-audits/com-crisp-app.md#历史与实测
            // The first direct releases predate Sparkle. Current releases declare this feed.
            "com.crisp.app": URL(string: "https://crispmac.app/appcast.xml")!,
        ],
        changelogPages: [
            "com.crisp.app": URL(string: "https://github.com/didriksg/Crisp/releases")!,
        ])
}
