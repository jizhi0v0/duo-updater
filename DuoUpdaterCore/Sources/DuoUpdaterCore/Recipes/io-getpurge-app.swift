import Foundation

enum io_getpurge_app {
    // History: docs/app-audits/io-getpurge-app.md#历史与实测
    // The earliest releases predate the embedded Sparkle feed.
    static let set = AppRecipeSet(
        family: "io-getpurge-app",
        sparkleFeeds: [
            "io.getpurge.app": URL(string: "https://updates.purgemac.com/appcast.xml")!,
        ],
        changelogPages: [
            "io.getpurge.app": URL(string: "https://github.com/jithin-sabu/purge-app/releases")!,
        ])
}
