import Foundation

enum com_arunbrahma_purr {
    // History: docs/app-audits/com-arunbrahma-purr.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-arunbrahma-purr",
        sparkleFeeds: [
            "com.arunbrahma.purr": URL(string: "https://github.com/iamarunbrahma/purr/releases/latest/download/appcast.xml")!,
        ],
        // The appcast includes changes omitted from the release page.
        // Keep the page as a fallback when the feed has no inline notes.
        changelogPages: [
            "com.arunbrahma.purr": URL(string: "https://github.com/iamarunbrahma/purr/releases")!,
        ])
}
