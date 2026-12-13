import Foundation

enum com_sina_stock_desktop {
    private static let bundleID = "com.sina.stock.desktop"
    private static let page = URL(string: "https://finance.sina.com.cn/desktopapp/download/")!
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#

    // History: docs/app-audits/com-sina-stock-desktop.md#历史与实测
    // The installed Electron feed selects the release and architecture.
    // The product page also publishes a grouped desktop changelog.
    static let set = AppRecipeSet(
        family: "com-sina-stock-desktop",
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID, source: page,
                entryPattern: #"<div class="log-ver">\s*<p class="v">V(?<version>\#(version))(?=<).*?</div>\s*<div class="log-body">(?<body>.*?)</div>"#,
                itemPatterns: [#"<li>\s*<span>(?<item>.*?)</span>\s*</li>"#],
                headingPattern: #"<p class="log-group">(?<heading>[^<]+)</p>"#),
        ])
}
