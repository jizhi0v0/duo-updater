import Foundation

enum org_grunenberg_EasyFind {
    static let set = AppRecipeSet(
        family: "org-grunenberg-EasyFind",
        probes: [
        // History: docs/app-audits/org-grunenberg-EasyFind.md#历史与实测
        // EasyFind (DEVONtechnologies) — no Sparkle at all: the app carries
        // neither `Sparkle.framework` nor an `SUFeedURL` (verified 2026-08-16 by
        // unpacking the shipped zip), so a copy installed from the vendor's site
        // has no source whatsoever. Homebrew's cask is `auto_updates:false` and
        // therefore covers brew-installed copies already — this recipe is for the
        // direct-download ones.
        //
        // The freeware index links to the product page, which holds the Standard
        // download. Read its version and installer from the same EasyFind ZIP link.
        // The app still uses the existing bundle ID and Developer ID team.
        VendorProbeRecipe(
            bundleID: "org.grunenberg.EasyFind",
            url: URL(string: "https://www.devontechnologies.com/apps/freeware/easyfind")!,
            mode: .responseBody,
            versionPattern:
                #"/download/freeware/easyfind/([0-9]+(?:\.[0-9]+)+)/EasyFind\.app\.zip"#,
            downloadURL: URL(string: "https://www.devontechnologies.com/apps/freeware/easyfind"),
            install: VendorInstallSpec(
                urlSource: .bodyPattern(
                    #"(https://download\.devontechnologies\.com/download/freeware/easyfind/[0-9.]+/EasyFind\.app\.zip)"#),
                kind: .zip)),
        ])
}
