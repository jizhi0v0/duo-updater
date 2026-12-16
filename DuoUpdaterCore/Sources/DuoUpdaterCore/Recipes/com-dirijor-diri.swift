import Foundation

enum com_dirijor_diri {
    static let set = AppRecipeSet(
        family: "com-dirijor-diri",
        changelogs: [
        // Both generations share the bundle ID. Sparkle builds use odin-v tags,
        // legacy builds use v tags. Ignore feed-only tags such as updates.
        // The GitHub rule below
        // carries only the newest body, and upstream releases almost daily, so a
        // copy a few versions behind would see one version's notes. Bodies are
        // Markdown: `##` sections since 0.8.3, a `## diri <ver> — …` title over
        // `###` sections for 0.6.x–0.7.x, and plain bullets in between. No
        // section is boilerplate; the download notes are trailing paragraphs.
        ChangelogRecipe(
            bundleID: "com.dirijor.diri",
            source: URL(string: "https://api.github.com/repos/cristicretu/diri/releases?per_page=40")!,
            mode: .json,
            maxEntries: 20,
            structuredFormat: .gitHubReleases,
            tagPattern: #"^(?:odin-)?v([0-9]+(?:\.[0-9]+)+)$"#),
        ],
        githubRules: [
        // Earlier updaters read only appcast.json and reject Sparkle's symlinks.
        // Follow the vendor's staged upgrade via the last universal build.
        GitHubReleaseRule(
            bundleID: "com.dirijor.diri",
            owner: "cristicretu", repo: "diri",
            versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
            installAssetPattern: #"^diri-[0-9.]+-universal\.zip$"#,
            installerKind: .zip, tagRefPrefix: "v0."),
        // The bridge builds embed the second feed's filename. appcast-v2.json
        // offers them the same Mac zip as the new Sparkle builds. New v2 tags
        // lack the universal zip. Resolve each train by its own tag prefix.
        // History: docs/app-audits/com-dirijor-diri.md#历史与实测
        GitHubReleaseRule(
            bundleID: "com.dirijor.diri",
            owner: "cristicretu", repo: "diri",
            versionPattern: #"^odin-v([0-9]+(?:\.[0-9]+)+)$"#,
            installAssetPattern: #"^diri-[0-9]+(?:\.[0-9]+)+-mac\.zip$"#,
            installerKind: .zip,
            variant: "odin",
            tagRefPrefix: "odin-v",
            installedExecutableMarker: "appcast-v2.json"),
        ])
}
