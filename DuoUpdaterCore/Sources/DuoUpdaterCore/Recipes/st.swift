import Foundation

enum finalshell {
    static let bundleID = "st"
    private static let notes = URL(string: "https://www.hostbuf.com/t/989.html")!

    // The download URL stays fixed, and the website version can lag the PKG.
    // Use the actual application record in PackageInfo. The PKG is unsigned,
    // so the recipe offers the vendor's product page.
    // History: docs/app-audits/st.md#历史与实测
    static let set = AppRecipeSet(
        family: "st",
        probes: [
            VendorProbeRecipe(
                bundleID: "st",
                url: URL(string: "https://dl.hostbuf.com/finalshell3/finalshell_macos_arm64.pkg")!,
                mode: .flatPackageMetadata,
                versionPattern: #"<bundle\b(?=[^>]*\bpath="\./FinalShell\.app")(?=[^>]*\bid="st")[^>]*\bCFBundleShortVersionString="([0-9]+(?:\.[0-9]+)+)""#,
                downloadURL: URL(string: "https://www.hostbuf.com/t/988.html"),
                changelogURL: notes,
                hostRequirement: VendorHostRequirement(architectures: [.arm64])),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"(?<=/>)\s*(?<date>\d{4}\.\d{1,2}\.\d{1,2})\s+版本号\s*(?<version>\d+(?:\.\d+)+)[^<]*<br\s*/?>(?<body>.*?)(?=\d{4}\.\d{1,2}\.\d{1,2}\s+版本号|</p>|\z)"#,
                itemPatterns: [#"(?<item>[^<>]+)<br\s*/?>"#],
                maxEntries: 40),
        ])
}
