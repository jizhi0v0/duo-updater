import Foundation

enum com_soda_music {
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let darwinARM = #""darwin"\s*:\s*\{(?:\s*"[^"]+"\s*:\s*\{[^{}]*\}\s*,)*?"#
        + #"\s*"arm64"\s*:\s*\{\s*"url"\s*:\s*""#
    private static let prefix = #"https://lf-luna-release\.qishui\.com/obj/luna-release/"#
    private static let build = #"/[0-9]+/SodaMusic-v"#
    private static let suffix = #"-official-darwin_arm64\.dmg"#

    static let set = AppRecipeSet(
        family: "com-soda-music",
        probes: [
            // History: docs/app-audits/com-soda-music.md#历史与实测
            // This is the Apple Silicon button's full DMG. The adjacent digest
            // is for the updater ZIP, so it cannot authenticate the DMG.
            VendorProbeRecipe(
                bundleID: "com.soda.music",
                url: URL(string: "https://is.snssdk.com/service/settings/v3/?caller_name=luna_home_page")!,
                mode: .responseBody,
                versionPattern: #"\#(darwinARM + prefix)(\#(version))\#(build)\1\#(suffix)""#,
                downloadURL: URL(string: "https://www.qishui.com/download"),
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(darwinARM)(\#(prefix + version + build + version + suffix))""#),
                    kind: .dmg)),
        ])
}
