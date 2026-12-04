import Foundation

enum phpstudy_xpfme_com {
    static let slug = "xpf0000/FlyEnv"

    static let set = AppRecipeSet(
        family: "phpstudy-xpfme-com",
        changelogs: [
        // FlyEnv — the release body, which is a written release-notes document:
        // `# **FlyEnv v4.20.2 Update Release Notes**`, then
        // `## **🚀 New Features**` / `## **🛠️ Improvements & Bug Fixes**`, then
        // numbered `### **1. <title>**` subsections explained in prose, with
        // bullets under some of them. `GitHubMarkdownParser` handles arbitrary
        // headings and bullet styles (that is its hand-written-body half), and
        // keeps its normal bullet path on older releases. The longer, prose-only
        // release documents use the existing full Markdown renderer.
        // The tag is the version (`v4.20.2`), so no `tagPattern` is needed.
        ChangelogRecipe(
            bundleID: "phpstudy.xpfme.com",
            source: URL(string: "https://api.github.com/repos/xpf0000/FlyEnv/releases?per_page=40")!,
            mode: .json,
            maxEntries: 20,
            channel: .stable,
            structuredFormat: .flyEnvReleases),
        ],
        githubRules: [
        // FlyEnv — Electron environment manager for PHP/Node/local servers, with
        // the vendor's own domain as its bundle id (`phpstudy.xpfme.com`; the
        // Homebrew cask's zap list still names the app's earlier PhpWebStudy
        // paths). It updates itself with electron-updater: `app-update.yml` says
        // `provider: github`, this owner/repo, and `updaterCacheDirName:
        // flyenv-updater`. Owner/repo is the shape `ElectronManifestSource` may
        // not construct an address from, so this rule is the route.
        //
        // Tags read `v4.20.2`; the bundle says 4.20.2. Each release carries
        // `FlyEnv-<version>-arm64-mac.zip` and `FlyEnv-<version>-arm64.dmg`
        // (electron-updater's own artifacts, with `.blockmap` beside them)
        // among the .deb/.rpm/windows packages. This rule installs the zip,
        // which is the artifact the app's updater and the Homebrew cask both
        // take: phpstudy.xpfme.com, Team 956BZQ2F2P, notarized.
        GitHubReleaseRule(
            bundleID: "phpstudy.xpfme.com",
            owner: "xpf0000", repo: "FlyEnv",
            versionPattern: #"^v([0-9]+(?:\.[0-9]+)+)$"#,
            installAssetPattern: #"^FlyEnv-[0-9]+(?:\.[0-9]+)+-arm64-mac\.zip$"#,
            installerKind: .zip),
        ])

    static func proseReleaseNotes(body: String, version: String, date: String?) -> Changelog.Entry? {
        let text = GitHubMarkdownParser.withoutEarlierReleases(
            in: GitHubMarkdownParser.firstLanguage(of: body), version: version)
        guard let markdown = AppcastMarkdownParser.renderableMarkdown(from: text, version: version),
              markdown.range(of: #"(?m)^###[ \t]+\*\*[0-9]+\.[ \t]+\S"#, options: .regularExpression) != nil
        else { return nil }
        return Changelog.Entry(version: version, date: date,
                               items: AppcastMarkdownParser.items(from: markdown), markdown: markdown)
    }
}
