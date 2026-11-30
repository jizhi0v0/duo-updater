import Foundation
import Testing
@testable import DuoUpdaterCore

struct BrewSocatChangelogTests {
    private final class SourcesProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            let body: String
            switch url.absoluteString {
            case "https://sources.debian.org/api/src/socat/":
                body = """
                {"package":"socat","versions":[
                  {"area":"main","version":"1.7.4.40-2"},
                  {"area":"main","version":"1.7.4.4-4/../../foreign"},
                  {"area":"other","version":"1.7.4.4-9"},
                  {"area":"main","version":"1.7.4.4-2"},
                  {"area":"main","version":"1.7.4.4-1"},
                  {"area":"main","version":"1.8.1.3-2+deb13u1"}
                ]}
                """
            case "https://sources.debian.org/data/main/s/socat/1.7.4.4-2/CHANGES":
                let release = """
                ####################### V 1.7.4.40:

                Corrections:
                  A later release.

                ####################### V 1.7.4.4:

                Corrections:
                  Retry receiving packets when the
                  interrupted call can be resumed.

                  Respect the connection timeout.

                Testing:
                  Add coverage for <stdio>.

                ####################### V 1.7.4.3:

                Corrections:
                  An earlier release.
                """
                body = "\u{FEFF}" + release.replacingOccurrences(of: "\n", with: "\r\n")
            case "https://sources.debian.org/data/main/s/socat/1.8.1.3-2+deb13u1/CHANGES":
                body = """
                ####################### V 1.8.1.30:

                Testing:
                  An unrelated release.
                """
            default:
                client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
                return
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SourcesProtocol.self]
        return URLSession(configuration: config)
    }()

    @Test func resolvesExactDebianVersionAndPreservesWrappedNotes() async throws {
        let release = await BrewSocatChangelog.release(version: "1.7.4.4", session: session)
        let changelog = try #require(release.changelog)
        let entry = try #require(changelog.entries.first)
        let fix = "Retry receiving packets when the interrupted call can be resumed."
        #expect(changelog.entries.count == 1)
        #expect(entry.version == "1.7.4.4")
        #expect(entry.items == [fix, "Respect the connection timeout.", "Add coverage for <stdio>."])
        #expect(entry.content == [
            .heading("Corrections"), .note(fix), .note("Respect the connection timeout."),
            .heading("Testing"), .note("Add coverage for <stdio>.")
        ])
        #expect(release.pageURL?.absoluteString == "https://sources.debian.org/src/socat/1.7.4.4-2/CHANGES/")
    }

    @Test(arguments: ["1.7.4", "1.8.1.3"])
    func fallsBackWhenCatalogOrReleaseHeaderDoesNotMatch(_ version: String) async {
        let release = await BrewSocatChangelog.release(version: version, session: session)
        #expect(release.changelog == nil)
        #expect(release.pageURL?.absoluteString == "https://sources.debian.org/src/socat/")
    }
}
