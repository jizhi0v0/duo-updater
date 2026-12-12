import Foundation

enum com_tuguidragos_Peel {
    // History: docs/app-audits/com-tuguidragos-Peel.md#历史与实测
    // The earliest releases predate the embedded Sparkle feed.
    static let set = AppRecipeSet(
        family: "com-tuguidragos-Peel",
        sparkleFeeds: [
            "com.tuguidragos.peel": URL(string: "https://github.com/TuguiDragos/Peel/releases/latest/download/appcast.xml")!,
        ],
        changelogPages: [
            "com.tuguidragos.peel": URL(string: "https://github.com/TuguiDragos/Peel/releases")!,
        ])
}
