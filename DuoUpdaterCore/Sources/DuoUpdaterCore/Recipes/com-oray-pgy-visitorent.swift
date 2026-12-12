import Foundation

enum com_oray_pgy_visitorent {
    static let bundleID = "com.oray.pgy.visitorent"
    private static let tracks: [(ReleaseChannel, String)] = [(.stable, "stable"), (.beta, "develop")]

    private static func manifest(_ track: String) -> URL {
        URL(string: "https://client-webapi.oray.com/softwares/PGY_ENT_VISITOR_MAC_LOCAL?versiontype=\(track)&x64=1&channel=0")!
    }

    // Both distributions use PgyVisitor_download.app and numeric versions.
    static func resolveChannel(bundleURL: URL?) -> ResolvedChannel? {
        guard let bundleURL else { return nil }
        let config = bundleURL.appendingPathComponent("Contents/Resources/config.txt")
        guard let data = try? ChannelBinding.readSmallPreferenceFile(at: config, limit: 16 * 1024),
              let text = String(data: data, encoding: .utf8) else {
            return ResolvedChannel(channel: .undetermined)
        }
        let flags = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("is_beta=") }
        switch flags {
        case ["is_beta=false"]: return ResolvedChannel(channel: .stable)
        case ["is_beta=true"]: return ResolvedChannel(channel: .beta)
        default: return ResolvedChannel(channel: .undetermined)
        }
    }

    static let set = AppRecipeSet(
        family: "com-oray-pgy-visitorent",
        probes: tracks.map { channel, track in
            VendorProbeRecipe(
                bundleID: bundleID,
                url: manifest(track),
                mode: .responseBody,
                versionPattern: #""versionno"\s*:\s*"([0-9]+(?:\.[0-9]+)+)"[^{}]*?"versiontype"\s*:\s*"\#(track)""#,
                downloadURL: URL(string: channel == .beta
                    ? "https://pgy.oray.com/download/beta" : "https://pgy.oray.com/download/"),
                channel: channel)
        },
        changelogs: tracks.map { channel, track in
            ChangelogRecipe(
                bundleID: bundleID,
                source: manifest(track),
                mode: .json,
                channel: channel,
                structuredFormat: .orayVisitorRelease)
        })
}
