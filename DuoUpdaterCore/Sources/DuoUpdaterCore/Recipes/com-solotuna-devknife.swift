import Foundation

enum com_solotuna_devknife {
    static let set = AppRecipeSet(
        family: "com-solotuna-devknife",
        changelogs: [
            // History: docs/app-audits/com-solotuna-devknife.md#历史与实测
            ChangelogRecipe(
                bundleID: "com.solotuna.devknife",
                source: URL(string: "https://files.solotuna.com/devknife/appcast.xml")!,
                entryPattern: #"<h2>(?<version>[0-9.]+) \((?<date>[0-9-]+)\)</h2>(?<body>.*?)(?=<h2>|</body>)"#,
                itemPatterns: [#"<li>(?<item>.*?)</li>"#],
                feedPagePattern: #"^https://files\.solotuna\.com/devknife/DevKnife-[0-9.]+\.html$"#),
        ])
}
