import Foundation

enum com_airstat_AirStats {
    // History: docs/app-audits/com-airstat-AirStats.md#历史与实测
    // The earliest releases predate the embedded Sparkle feed.
    static let set = AppRecipeSet(
        family: "com-airstat-AirStats",
        sparkleFeeds: [
            "com.airstat.airstats": URL(string: "https://airstats.app/appcast.xml")!,
        ],
        changelogPages: [
            "com.airstat.airstats": URL(string: "https://github.com/byrencheema/airstats/releases")!,
        ])
}
