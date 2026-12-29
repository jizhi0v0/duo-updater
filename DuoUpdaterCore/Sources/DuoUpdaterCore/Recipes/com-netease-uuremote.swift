import Foundation

enum com_netease_uuremote {
    static let bundleID = "com.netease.uuremote"

    // Observed on both the public redirect and the client's manual-update link.
    // key2 encodes an absolute Unix timestamp in hex. Do not infer a lifetime
    // from the scan interval or reconstruct any part of the signed URL.
    static let expiryKey = "key2"

    static func packageLink(
        _ url: URL?, version: String, manual: Bool = false, now: Date = Date()
    ) -> VendorPackageLink? {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "a56.gdl.netease.com",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.percentEncodedPath == "/uuyc_\(version)_nochannel.pkg",
              let items = parts.queryItems else { return nil }
        let names = items.filter { $0.name == "n" }.map(\.value)
        let keys = items.filter { $0.name == "key1" }
        let expiries = items.filter { $0.name == expiryKey }
        guard (manual && names.isEmpty) || names == ["uuyc_\(version).pkg"],
              keys.count == 1, keys[0].value?.isEmpty == false,
              expiries.count == 1, let hex = expiries[0].value,
              hex.utf8.count == 8, hex.allSatisfy(\.isHexDigit),
              let seconds = UInt32(hex, radix: 16), Double(seconds) > now.timeIntervalSince1970
        else { return nil }
        return VendorPackageLink(
            url: url, expiryKey: expiryKey, expires: Date(timeIntervalSince1970: Double(seconds)))
    }

    static let set = AppRecipeSet(
        family: "com-netease-uuremote",
        probes: [
        // History: docs/app-audits/com-netease-uuremote.md#历史与实测
        // The public macOS page can lag the release selected by this redirect.
        // Its n= filename gives the marketing version. Only retain a signed
        // download when the CDN path independently agrees with that version.
        VendorProbeRecipe(
            bundleID: bundleID,
            url: URL(string: "https://api.nrd.nie.163.com/api/v1/release/dl/4?channel=gwqd")!,
            mode: .redirectFilename,
            versionPattern: #"uuyc_([0-9]+(?:\.[0-9]+)+)\.pkg"#,
            // The probe endpoint above 302s straight to the pkg, so it must never
            // be what a "download page" link opens — that just downloads a file.
            // uuyc.163.com is the product's own site (网易UU远程官网).
            downloadURL: URL(string: "https://uuyc.163.com/"),
            install: VendorInstallSpec(
                urlSource: .redirect(
                    URL(string: "https://api.nrd.nie.163.com/api/v1/release/dl/4?channel=gwqd")!),
                kind: .pkg),
            followRedirects: false),
        ])
}
