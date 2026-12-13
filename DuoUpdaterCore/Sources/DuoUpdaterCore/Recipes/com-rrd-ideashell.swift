import Foundation

enum com_rrd_ideashell {
    private static let archive = "https://static.ideashell.cn/desktop/artifacts/stable/darwin/arm64/"
    private static let head = #"\A\s*\{\s*"currentRelease"\s*:\s*"([0-9]+(?:\.[0-9]+){2})""#
    private static let update = #"(?s:.*?)"updateTo"\s*:\s*\{[^{}]*?"version"\s*:\s*"\1"[^{}]*?"url"\s*:\s*""#
    private static let zip = NSRegularExpression.escapedPattern(for: archive)
        + #"\1/cn/ideaShell-darwin-arm64-\1\.zip""#

    static let set = AppRecipeSet(
        family: "com-rrd-ideashell",
        probes: [
            // History: docs/app-audits/com-rrd-ideashell.md#历史与实测
            // The array includes legacy paths and is oldest first. Bind the CN
            // archive and its enclosing update to the announced currentRelease.
            VendorProbeRecipe(
                bundleID: "com.rrd.ideashell",
                url: URL(string: "https://static.ideashell.cn/desktop/stable/darwin/arm64/RELEASES.json")!,
                mode: .responseBody,
                versionPattern: head + update + zip,
                downloadURL: URL(string: "https://ideashell.cn/download.html"),
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(archive + "{version}/cn/ideaShell-darwin-arm64-{version}.zip"),
                    kind: .zip),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
