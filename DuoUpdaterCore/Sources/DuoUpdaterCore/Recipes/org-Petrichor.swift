import Foundation

enum org_Petrichor {
    static let set = AppRecipeSet(
        family: "org-Petrichor",
        sparkleFeeds: [
            // History: docs/app-audits/org-Petrichor.md#历史与实测
            // The first direct releases predate Sparkle. Current releases declare this feed.
            "org.petrichor": URL(string: "https://kushalpandya.github.io/Petrichor/appcast.xml")!,
        ],
        changelogPages: [
            "org.petrichor": URL(string: "https://github.com/kushalpandya/Petrichor/releases")!,
        ])
}
