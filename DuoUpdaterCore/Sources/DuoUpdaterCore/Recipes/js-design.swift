import Foundation

enum js_design {
    static let bundleID = "js.design"
    private static let website = URL(string: "https://js.design/download")!
    private static let base = URL(string: "https://download.js.design/assets/download/")!
    private static let version = #"(?m)^version:[ \t]+([0-9]+(?:\.[0-9]+)+)[ \t]*\r?$"#
    private static let published = #"(?m)^releaseDate:[ \t]+'([^'\r\n]+)'"#
    private static let betaDMG = NSRegularExpression.escapedPattern(for: "即时设计 Mac-Universal 版（Beta）.dmg")
    private static let digest = #"[A-Za-z0-9+/]{86}=="#

    // Both captures require the same complete DMG record. A missing checksum
    // leaves the beta version detectable without an installation offer.
    private static func betaEntry(_ file: String, _ hash: String) -> String {
        #"(?m)^[ \t]+-[ \t]+url:[ \t]+\#(file)[ \t]*\r?\n[ \t]+sha512:[ \t]+\#(hash)[ \t]*\r?$"#
    }

    // History: docs/app-audits/js-design.md#历史与实测
    // Both builds declare the same Electron base and plain numeric versions.
    // The packed source uses literal \n escapes. Include the statement boundary
    // and declaration so a line commented out in another edition cannot match.
    static func channel(in main: Data) -> ReleaseChannel {
        let stable = main.range(of: Data(#"\nif (false) {} else {\n  feedURL = "http://ds.js.design/assets/download/";\n}"#.utf8)) != nil
        let beta = main.range(of: Data(#"\nvar FEED_URL = exports.FEED_URL = "http://ds.js.design/assets/download/beta";\n"#.utf8)) != nil
        guard stable != beta else { return .undetermined }
        return beta ? .beta : .stable
    }

    static func resolve(bundleURL: URL?) -> ResolvedChannel? {
        guard let bundleURL else { return nil }
        let asar = bundleURL.appendingPathComponent("Contents/Resources/app.asar")
        // The packed main scripts are about 5–6 MB. Keep the smaller default
        // for ordinary ASAR metadata, and do not cache whole scripts.
        guard let main = try? AsarEntryReader.read(["dist", "main.js"], inAsarAt: asar,
                                                   limit: 8 * 1024 * 1024) else {
            return ResolvedChannel(channel: .undetermined)
        }
        return ResolvedChannel(channel: channel(in: main))
    }

    static let set = AppRecipeSet(
        family: "js-design",
        probes: [
            // The stable manifest hashes the Intel package. Use the separate
            // Apple silicon download linked on the vendor's site.
            VendorProbeRecipe(
                bundleID: bundleID, url: base.appendingPathComponent("latest-mac.yml"),
                mode: .responseBody, versionPattern: version, downloadURL: website,
                publishedAtPattern: published,
                install: VendorInstallSpec(
                    urlSource: .fixed(base.appendingPathComponent("即时设计 Mac-M1版.dmg")), kind: .dmg)),
            VendorProbeRecipe(
                bundleID: bundleID, url: base.appendingPathComponent("beta/latest-mac.yml"),
                mode: .responseBody, versionPattern: version, downloadURL: website,
                publishedAtPattern: published,
                install: VendorInstallSpec(
                    urlSource: .bodyPatternRelative(
                        betaEntry("(\(betaDMG))", digest), base: base.appendingPathComponent("beta", isDirectory: true)),
                    kind: .dmg, checksumPattern: betaEntry(betaDMG, "(\(digest))")),
                channel: .beta),
        ],
        channelProofs: [
            ChannelProofKey(bundleID, .beta): .recipeAnchor(#"/beta/latest-mac\.yml$"#, in: ["url"]),
        ])
}
