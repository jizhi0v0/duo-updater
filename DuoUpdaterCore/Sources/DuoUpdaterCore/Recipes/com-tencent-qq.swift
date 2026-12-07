import Foundation

enum com_tencent_qq {
    static let bundleID = "com.tencent.qq"
    private static let website = URL(string: "https://im.qq.com/index/#/macos")!
    private static let config = URL(string: "https://qq-web.cdn-go.cn/im.qq.com_new/latest/rainbow/pcConfig.json")!
    private static let notes = URL(string: "https://qq-web.cdn-go.cn/im.qq.com_new/latest/rainbow/macOSLog.js")!
    private static let entry = #""macOS"\s*:\s*\{\s*"version"\s*:\s*""#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let asset =
        #"https://qqdl\.gtimg\.cn/qqfile/QQNTV2/[0-9.]+/release/[a-f0-9]+/QQ_"#
        + version + #"_[0-9]+_[0-9]+\.dmg"#

    static let set = AppRecipeSet(
        family: "com-tencent-qq",
        probes: [
            // History: docs/app-audits/com-tencent-qq.md#历史与实测
            // The Mac version comes from the Mac object of the desktop site.
            // Windows QQNT's version is an independent namespace.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: config,
                mode: .responseBody,
                versionPattern: #"\#(entry)(\#(version))\s+\("#,
                downloadURL: website,
                changelogURL: website,
                publishedAtPattern: #"\#(entry)[^"]+"\s*,\s*"updateDate"\s*:\s*"([0-9]{4}-[0-9]{2}-[0-9]{2})""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(entry)[^"]+"\s*,\s*"updateDate"\s*:\s*"[^"]+"\s*,\s*"downloadUrl"\s*:\s*"(\#(asset))"\s*\}"#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"\{\s*"version"\s*:\s*"Version\s*(?<version>[0-9]+(?:\.[0-9]+){2})"\s*,\s*"date"\s*:\s*"(?<date>[0-9-]+)"\s*,\s*"feature"\s*:\s*\[(?<body>\s*"(?:[^"\\]|\\.)*"(?:\s*,\s*"(?:[^"\\]|\\.)*")*)\s*\]\s*\}"#,
                itemPatterns: [#""-\s*(?<item>(?:[^"\\]|\\.)+)""#],
                mode: .json,
                headingPattern: #""(?<heading>(?:本次更新|近期更新)[：:])""#),
        ])

    // Vendor's public download button submits the configured URL to this service.
    // Keep the unsigned asset in the result and resolve a fresh token at download.
    static func signedDownloadURL(_ url: URL, session: URLSession = .shared) async throws -> URL {
        guard url.absoluteString.range(of: #"\A\#(asset)\z"#, options: .regularExpression) != nil
        else { throw URLError(.badURL) }
        let origin = "https://im.qq.com"
        var request = URLRequest(url: URL(string: origin
            + "/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(#"{"uint32_command":"0x9b8e","uint32_service_type":1}"#, forHTTPHeaderField: "x-oidb")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/index/", forHTTPHeaderField: "Referer")
        request.httpBody = try JSONEncoder().encode(["url": url.absoluteString])
        let (data, response) = try await session.versionFeedData(
            for: request, label: "QQ Mac sign installer URL", purpose: .install)
        guard (response as? HTTPURLResponse)?.statusCode == 200
        else { throw URLError(.badServerResponse) }
        return try signedAsset(from: data, for: url)
    }

    static func signedAsset(from data: Data, for url: URL) throws -> URL {
        struct Response: Decodable {
            struct Asset: Decodable { let url: URL }
            let retcode: Int
            let data: Asset?
        }
        let reply = try JSONDecoder().decode(Response.self, from: data)
        guard reply.retcode == 0, let signed = reply.data?.url,
              var components = URLComponents(url: signed, resolvingAgainstBaseURL: false),
              components.query != nil else { throw URLError(.badServerResponse) }
        components.query = nil
        guard components.url == url else { throw URLError(.badServerResponse) }
        return signed
    }
}
