import Foundation

enum com_jinghaoshe_qspace_pro {
    static let bundleID = "com.jinghaoshe.qspace.pro"
    private static let homepage = URL(string: "https://qspace.awehunt.com/en-us/")!
    private static let releases = URL(string: "https://qspace.awehunt.com/en-us/changelog.html")!
    private static let version = #"[0-9]+(?:\.[0-9]+)+"#
    private static let sectionStart = #"<div id="V\#(version)" class="section-title(?:-current|-beta)?">"#
    private static let date = #"[0-9]{4}/[0-9]{2}/[0-9]{2}"#
    private static let package = #"https://d\.awehunt\.com/qs/rel/QSpace%20Pro_V"#
    private static let proLink = #"<a href="\#(package)"#
    private static let afterVersion = #"\.dmg"[^>]*>\s*<img\b[^>]*>\s*</a>\s*"#
    private static let beforeProLink = #"(?:(?!<div class="section-desc|\#(proLink)).)*?"#
    private static let noteCharacter = #"(?:(?!<br\s*/?>).)"#
    private static let checksumPrefix = #"<span class="section-sha2">SHA2:\s*"#
    private static let digest = #"[0-9A-Fa-f]{64}"#

    static let set = AppRecipeSet(
        family: "com-jinghaoshe-qspace-pro",
        probes: [
            // Only the Pro "current" header can nominate a stable release.
            // Its own link has to contain that version, before any later entry.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: releases,
                mode: .responseBody,
                versionPattern: #"(?s)<div id="V(\#(version))" class="section-title-current">\s*V\1<span\b\#(beforeProLink)\#(proLink)\1\#(afterVersion)"# + checksumPrefix + digest + "</span>",
                downloadURL: homepage,
                changelogURL: releases,
                entryStartPattern: sectionStart,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate("https://d.awehunt.com/qs/rel/QSpace%20Pro_V{version}.dmg"),
                    kind: .dmg,
                    checksumPattern: proLink + version + afterVersion + checksumPrefix + "(" + digest + ")</span>",
                    checksumFormat: .sha256Hex)),
        ],
        changelogs: [
            notes(titleSuffix: #"(?:-current)?"#, label: "", channel: .stable),
            notes(titleSuffix: "-beta", label: "Beta ", channel: .beta),
        ],
        oneClickGates: [
            OneClickGate(
                bundleID: bundleID,
                requirement: .privilegedHelperAbsent(label: "com.jinghaoshe.qspace.pro.helper"),
                reason: "QSpace Pro has an installed administrator helper; update from QSpace Pro so it can manage the helper"),
        ])

    private static let betaPreference = "settings_join_beta_version"

    static func resolveCurrent() -> ResolvedChannel {
        CFPreferencesAppSynchronize(bundleID as CFString)
        guard let preferences = UserDefaults(suiteName: bundleID) else {
            return ResolvedChannel(channel: .undetermined)
        }
        return ResolvedChannel(channel: preferences.bool(forKey: betaPreference) ? .beta : .stable)
    }

    private static func notes(titleSuffix: String, label: String, channel: ReleaseChannel) -> ChangelogRecipe {
        ChangelogRecipe(
            bundleID: bundleID,
            source: releases,
            // The title names the Pro version. Newer shared notes also add a
            // separate MAS subtitle; some stable descriptions use "-beta".
            entryPattern: #"<div id="V(?<version>\#(version))" class="section-title\#(titleSuffix)">\#(label)V\1<span class="section-date\#(titleSuffix)">(?<date>\#(date))</span>(?:(?!\#(sectionStart)).)*?<div class="section-desc(?:-beta)?">(?<body>.*?)</div>"#,
            itemPatterns: [#"(?:\A|<br\s*/?>)\s*(?!\#(noteCharacter)*<img\b[^>]*\balt="MAS")(?<item>\#(noteCharacter)+)"#],
            channel: channel)
    }
}
