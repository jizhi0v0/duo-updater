import Foundation

enum com_tencent_qq {
    static let bundleID = "com.tencent.qq"
    private static let website = URL(string: "https://im.qq.com/index/#/macos")!
    private static let config = URL(string: "https://qq-web.cdn-go.cn/im.qq.com_new/latest/rainbow/pcConfig.json")!
    private static let notes = URL(string: "https://qq-web.cdn-go.cn/im.qq.com_new/latest/rainbow/macOSLog.js")!
    private static let entry = #""macOS"\s*:\s*\{(?:[^"{}]|"(?:[^"\\]|\\.)*")*?"#
    private static let version = #"[0-9]+(?:\.[0-9]+){2}"#
    private static let assetPrefix =
        #"https://qqdl\.gtimg\.cn/qqfile/QQNTV2/[0-9]+(?:\.[0-9]+)+/release/[a-f0-9]+/QQ_"#
    private static let assetSuffix = #"_[0-9]+_[0-9]+\.dmg"#
    private static let asset = assetPrefix + version + assetSuffix
    private static let macDownload = entry + #""downloadUrl"\s*:\s*""#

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
                versionPattern: #"\#(macDownload + assetPrefix)(\#(version))\#(assetSuffix)""#,
                downloadURL: website,
                changelogURL: website,
                publishedAtPattern: #"\#(entry)"updateDate"\s*:\s*"([0-9]{4}-[0-9]{2}-[0-9]{2})""#,
                install: VendorInstallSpec(
                    urlSource: .bodyPattern(#"\#(macDownload)(\#(asset))""#),
                    kind: .dmg)),
        ],
        changelogs: [
            ChangelogRecipe(
                bundleID: bundleID,
                source: notes,
                entryPattern: #"\{\s*"version"\s*:\s*"Version\s*(?<version>[0-9]+(?:\.[0-9]+){2})"\s*,\s*"date"\s*:\s*"(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})(?: [0-9]{2}:[0-9]{2}:[0-9]{2})?"\s*,\s*"feature"\s*:\s*\[(?<body>\s*"(?:[^"\\]|\\.)*"(?:\s*,\s*"(?:[^"\\]|\\.)*")*)\s*\]\s*\}"#,
                itemPatterns: [#""(?:-|[0-9]+、)\s*(?<item>(?:[^"\\]|\\.)+)""#],
                mode: .json,
                headingPattern: #""(?<heading>(?:本次更新|近期更新)[：:])""#),
        ])

    enum AssetAuthorizationError: LocalizedError {
        case httpStatus(Int)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .httpStatus(let status): return "QQ download signing returned HTTP \(status)."
            case .invalidResponse: return "QQ download signing did not return a valid URL for the requested asset."
            }
        }
    }

    // Vendor's public download button submits the configured URL to this service.
    // Keep the unsigned asset in the result and resolve a fresh token at download.
    static func authorizedAssetURL(
        _ url: URL, session: URLSession = .updates, purpose: RequestPurpose
    ) async throws -> URL {
        guard url.absoluteString.range(of: #"\A\#(asset)\z"#, options: .regularExpression) != nil
        else { return url }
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
            for: request, label: "QQ Mac sign installer URL", purpose: purpose)
        guard let status = (response as? HTTPURLResponse)?.statusCode
        else { throw AssetAuthorizationError.invalidResponse }
        guard status == 200 else { throw AssetAuthorizationError.httpStatus(status) }
        do {
            return try signedAsset(from: data, for: url)
        } catch {
            throw AssetAuthorizationError.invalidResponse
        }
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
              components.query?.isEmpty == false else { throw URLError(.badServerResponse) }
        components.query = nil
        guard components.url == url else { throw URLError(.badServerResponse) }
        return signed
    }
}
