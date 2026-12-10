import Foundation

enum br_com_damascenorafael_reminders_menubar {
    static let set = AppRecipeSet(
        family: "br-com-damascenorafael-reminders-menubar",
        sparkleFeeds: [
            // History: docs/app-audits/br-com-damascenorafael-reminders-menubar.md#历史与实测
            // The first direct releases predate Sparkle. Current releases declare this feed.
            "br.com.damascenorafael.reminders-menubar": URL(string: "https://raw.githubusercontent.com/DamascenoRafael/reminders-menubar/master/appcast.xml")!,
        ],
        changelogPages: [
            "br.com.damascenorafael.reminders-menubar": URL(string: "https://github.com/DamascenoRafael/reminders-menubar/releases")!,
        ])
}
