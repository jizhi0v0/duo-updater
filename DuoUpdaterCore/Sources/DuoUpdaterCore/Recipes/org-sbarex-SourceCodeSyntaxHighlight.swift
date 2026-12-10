import Foundation

enum org_sbarex_SourceCodeSyntaxHighlight {
    static let set = AppRecipeSet(
        family: "org-sbarex-SourceCodeSyntaxHighlight",
        sparkleFeeds: [
            // History: docs/app-audits/org-sbarex-SourceCodeSyntaxHighlight.md#历史与实测
            // Older direct-download bundles predate the in-app updater.
            // Newer copies keep the public appcast they already declare.
            "org.sbarex.sourcecodesyntaxhighlight":
                URL(string: "https://sbarex.github.io/SourceCodeSyntaxHighlight/appcast.xml")!,
        ],
        changelogPages: [
            "org.sbarex.sourcecodesyntaxhighlight":
                URL(string: "https://github.com/sbarex/SourceCodeSyntaxHighlight/releases")!,
        ])
}
