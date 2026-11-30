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

                ####################### V 1.7.4.4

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
            case "https://distfiles.alpinelinux.org/distfiles/edge/socat-1.8.1.2.tar.gz":
                // This tar has a README with a different note for the same
                // version and a CHANGES member with the exact release notes.
                let archive = Data(base64Encoded: """
                H4sIAAAAAAAA/+3UwUrDQBCA4Z7zFAOeXbNpG6S3okEvKtTifUkHEygNZFfRZ/PgI/kKbkMRLYWqhOrh
                /y4zbMjOLsmMb0oXjq05NdZkJ7Nien5VDHqWRvlo1MVoO6bW2o+8W7fpeJgNJO37ILs8+ODaWP4Qtf6ho
                93kTjb/xCSZqw/16n6SiMyr2stCy+ZZYrJqgpxdTq8viluT/PVF8Cv+S/9vvmbPNfb1f2bz7f7Px0P6/x
                DeXl6Tb8yAz0NgFtOmVQmVij65Mohry6p+1Pis1aU6r+vRoN4ke7e26w1vlovuBYYIAAAAAAAAAAAAAAD
                Az70DQD9nPwAoAAA=
                """, options: .ignoreUnknownCharacters)!
                respond(with: archive, url: url)
                return
            case "https://distfiles.alpinelinux.org/distfiles/v3.21/socat-1.8.0.1.tar.gz":
                // A regular CHANGES member one byte over the output limit.
                let archive = Data(base64Encoded: """
                H4sIAAAAAAAA/+3SsYrCUBAF0NT5igfWZhMVEbsgi1Y2in1QEWExYOJ+vw93LQRLEdFzmhkuAzPFNPW6
                artFNsryrPiazMr59HuRPFYeDQeDS41uau/SFtfsLy/ieD8J+YPvuOvUtNUxrn/GrhfUuS+swv9PjNN0
                uW3a/WE3TkMow2/1s9+EQ91uszQGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
                AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAdIAAAAAAAAAHgH
                Z87BKq8AIAgA
                """, options: .ignoreUnknownCharacters)!
                respond(with: archive, url: url)
                return
            default:
                client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
                return
            }
            respond(with: Data(body.utf8), url: url)
        }

        private func respond(with data: Data, url: URL) {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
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

    @Test func readsOnlyTheExactArchiveMemberOnCatalogMiss() async throws {
        let release = await BrewSocatChangelog.release(version: "1.8.1.2", session: session)
        let changelog = try #require(release.changelog)
        let entry = try #require(changelog.entries.first)
        let note = "Restore the exact archive release notes."
        #expect(changelog.entries.count == 1)
        #expect(entry.version == "1.8.1.2")
        #expect(entry.items == [note])
        #expect(entry.content == [.heading("Testing"), .note(note)])
        #expect(release.pageURL?.absoluteString == "https://repo.or.cz/socat.git/blob/refs/tags/tag-1.8.1.2:/CHANGES")
    }

    @Test func rejectsArchiveNotesOverTheOutputLimit() async {
        let release = await BrewSocatChangelog.release(version: "1.8.0.1", session: session)
        #expect(release.changelog == nil)
        #expect(release.pageURL?.absoluteString == "https://sources.debian.org/src/socat/")
    }

    @Test(arguments: ["1.7.4", "1.8.1.3"])
    func fallsBackWhenCatalogOrReleaseHeaderDoesNotMatch(_ version: String) async {
        let release = await BrewSocatChangelog.release(version: version, session: session)
        #expect(release.changelog == nil)
        #expect(release.pageURL?.absoluteString == "https://sources.debian.org/src/socat/")
    }
}
