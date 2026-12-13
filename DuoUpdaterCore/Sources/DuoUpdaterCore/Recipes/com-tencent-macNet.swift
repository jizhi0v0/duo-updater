import Foundation

enum com_tencent_macNet {
    // History: docs/app-audits/com-tencent-macNet.md#历史与实测
    // The embedded Electron base serves a web page. The app appends the
    // architecture directory at runtime and publishes SHA-512 as hex.
    private static let base = "https://h5.news.qq.com/qqnews-desk/mac-arm64/"

    static let set = AppRecipeSet(
        family: "com-tencent-macNet",
        probes: [
            VendorProbeRecipe(
                bundleID: "com.tencent.macNet",
                url: URL(string: base + "latest-mac.yml")!,
                mode: .responseBody,
                versionPattern: #"(?m)^version: ([0-9]+(?:\.[0-9]+){2})\r?$"#,
                downloadURL: URL(string: "https://news.qq.com/"),
                publishedAtPattern: #"(?m)^releaseDate: ([0-9T:.\-]+Z)\r?$"#,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(base + "qqnews_{version}_arm64_signed.zip"),
                    kind: .zip,
                    checksumPattern: #"(?m)^  - url: qqnews_{version}_arm64_signed\.zip\r?\n"#
                        + #"    sha512: ([a-fA-F0-9]{128})\r?$"#,
                    checksumFormat: .sha512Hex),
                hostRequirement: .init(architectures: [.arm64])),
        ])
}
