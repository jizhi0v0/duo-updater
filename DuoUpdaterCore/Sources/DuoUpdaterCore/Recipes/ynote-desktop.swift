import Foundation

enum ynote_desktop {
    static let set = AppRecipeSet(
        family: "ynote-desktop",
        changelogs: [
            // The arm64 stable manifest uses ___ as a line separator and
            // closes the notes with a sign-off outside the list.
            ChangelogRecipe(
                bundleID: "ynote-desktop",
                source: URL(string: "https://artifact.lx.netease.com/download/ynote-electron/latest-arm64-mac.yml")!,
                entryPattern: #"(?m)\Aversion:[ \t]+(?<version>[0-9]+(?:\.[0-9]+)+)[ \t]*\r?$.*?^releaseNotes:[ \t]+\|[ \t]*\r?\n(?<body>(?:(?:[ \t][^\r\n]*)?\r?\n)+)^releaseDate:[ \t]+'(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})T"#,
                itemPatterns: [#"(?m)^[ \t]+-[ \t]+(?<item>[^\r\n]+?)(?:___)?\r?$"#],
                channel: .stable,
                headingPattern: #"(?m)^[ \t]+【(?<heading>[^】\r\n]+)】(?:___)?\r?$"#),
        ])
}
