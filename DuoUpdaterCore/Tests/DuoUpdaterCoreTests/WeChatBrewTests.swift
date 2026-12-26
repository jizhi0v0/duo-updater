import Foundation
import Testing
@testable import DuoUpdaterCore

struct WeChatBrewTests {
    private let dmg = URL(string: "https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.10.53_39917.dmg")!

    private func item(_ build: String, release: String = "4.1.10.53", file: String = "4.1.10.53_39917") -> String {
        """
        <item><sparkle:shortVersionString>\(release)</sparkle:shortVersionString>
        <sparkle:version>\(build)</sparkle:version>
        <enclosure url="https://dldir1v6.qq.com/weixin/Universal/Mac/xWeChatMac_universal_\(file).dmg?t=1"/>
        </item>
        """
    }

    private func build(_ items: String, closed: Bool = true) -> String? {
        let xml = #"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>"#
            + items + (closed ? "</channel></rss>" : "")
        return HomebrewCaskSource.weChatBuild(in: Data(xml.utf8), release: "4.1.10.53", dmg: dmg)
    }

    @Test func matchesOneArtifactAcrossTencentMirrors() {
        let decoy = item("268851", file: "4.1.10.31_39618") + item("268850", release: "4.1.10.31")
        #expect(build(decoy) == nil)
        #expect(build(decoy + item("268853") + item("268853")) == "268853")
        #expect(build(item("268853") + item("268854")) == nil)
        #expect(build(item("268853"), closed: false) == nil)
        #expect(build(item("beta")) == nil)
        #expect(build(item("268853").replacingOccurrences(of: "dldir1v6.qq.com", with: "other.invalid")) == nil)
    }

    private final class Offline: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
        override func stopLoading() {}
    }

    @Test func unavailableFeedKeepsBrewOffer() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Offline.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let json = """
        [{"token":"wechat","version":"4.1.10.53,39917","url":"\(dmg.absoluteString)","artifacts":[{"app":["WeChat.app"]}]}]
        """
        let source = HomebrewCaskSource(
            catalog: HomebrewCaskCatalog(testIndex: try HomebrewCaskCatalog.index(fromCatalogJSON: Data(json.utf8))),
            inventory: BrewLocalInventory(installedTokens: ["wechat"], installedVersions: ["wechat": "4.1.10.31,39618"]),
            session: session, ownership: { _ in [] })
        let app = InstalledApp(name: "WeChat", bundleID: "com.tencent.xinWeChat", shortVersion: "4.1.10",
                               buildVersion: "268853", path: URL(fileURLWithPath: "/Applications/WeChat.app"),
                               isMASApp: false, sparkleFeedURL: nil)
        let row = await UpdateChecker(sources: [source]).check(app)
        #expect(row.remote?.version == nil)
        #expect(row.status == .updateAvailable(latest: "4.1.10.53"))
    }
}
