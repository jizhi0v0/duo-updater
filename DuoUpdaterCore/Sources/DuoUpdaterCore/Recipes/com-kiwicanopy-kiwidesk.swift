import Foundation

enum com_kiwicanopy_kiwidesk {
    // History: docs/app-audits/com-kiwicanopy-kiwidesk.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-kiwicanopy-kiwidesk",
        sparkleFeeds: [
            "com.kiwicanopy.kiwidesk": URL(string: "https://kiwidesk.kiwicanopy.com/appcast.xml")!,
        ],
        changelogPages: [
            "com.kiwicanopy.kiwidesk": URL(string: "https://github.com/KiwiCanopy/KiwiDesk/releases")!,
        ])
}
