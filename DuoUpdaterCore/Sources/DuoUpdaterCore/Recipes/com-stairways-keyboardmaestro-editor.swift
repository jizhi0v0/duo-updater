import Foundation

enum com_stairways_keyboardmaestro_editor {
    static let bundleID = "com.stairways.keyboardmaestro.editor"
    private static let archive = URL(string: "https://files.stairways.com/keyboardmaestro/")!
    private static let index = archive.appendingPathComponent("index.html")
    private static let currentNotes = URL(string: "https://wiki.keyboardmaestro.com/manual/Whats_New")!
    private static let olderNotes = URL(string: "https://wiki.keyboardmaestro.com/manual10/")!

    private static let v9Notes = URL(string: "https://wiki.keyboardmaestro.com/manual9/")!

    // History: docs/app-audits/com-stairways-keyboardmaestro-editor.md#历史与实测
    static let set = AppRecipeSet(
        family: "com-stairways-keyboardmaestro-editor",
        probes: [
            probe(major: 11, notes: currentNotes),
            probe(major: 10, notes: olderNotes),
            probe(major: 9, notes: v9Notes),
        ],
        changelogs: [
            changelog(major: 11, notes: currentNotes),
            changelog(major: 10, notes: olderNotes),
            changelog(major: 9, notes: v9Notes),
        ])

    private static func probe(major: Int, notes: URL) -> VendorProbeRecipe {
        let link = #"<li><a href="(keyboardmaestro-[0-9]+\.zip)">Keyboard Maestro "#
        let version = #"\#(major)(?:\.[0-9]+)+"#
        // The archive's filename suffix is independent of the marketing version.
        // Both the package and version must come from the same newest row.
        return VendorProbeRecipe(
            bundleID: bundleID,
            url: index,
            mode: .responseBody,
            versionPattern: #"<li><a href="keyboardmaestro-[0-9]+\.zip">Keyboard Maestro (\#(version))</a></li>"#,
            downloadURL: index,
            changelogURL: notes,
            selectHighest: true,
            entryStartPattern: #"<li><a href="keyboardmaestro-"#,
            install: VendorInstallSpec(
                urlSource: .bodyPatternRelative(link + version + #"</a></li>"#, base: archive),
                kind: .zip),
            variant: "v\(major)",
            installedVersionPattern: #"\A\#(version)\z"#)
    }

    private static func changelog(major: Int, notes: URL) -> ChangelogRecipe {
        ChangelogRecipe(
            bundleID: bundleID,
            source: notes,
            entryPattern: #"<h[234]\b[^>]*>\s*(?:<a\b[^>]*>\s*)?(?:Changed in (?:Version )?)?(?<version>\#(major)(?:\.[0-9]+)+)(?:</a>)?\s*</h[234]>(?<body>.*?)(?=<h[234]\b|</body>)"#,
            itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
            minimumAppVersion: String(major),
            belowAppVersion: String(major + 1))
    }
}
