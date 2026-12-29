import Foundation

enum com_netease_uuremote {
    static let bundleID = "com.netease.uuremote"

    static func packageOffer(
        for app: InstalledApp, version: String, redirect: URL?, now: Date = Date()
    ) -> VendorPackageOffer? {
        guard let redirect,
              let link = UURemotePackageCache.packageURL(redirect, versionName: version, now: now),
              let items = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems,
              items.filter({ $0.name == "n" }).map(\.value) == ["uuyc_\(version).pkg"]
        else { return nil }
        return VendorPackageOffer(
            url: link.url, expires: min(link.expiry, now.addingTimeInterval(600)), origin: .init(app))
    }

    static let set = AppRecipeSet(
        family: "com-netease-uuremote",
        probes: [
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
