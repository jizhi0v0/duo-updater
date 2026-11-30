import Foundation
import Testing
@testable import DuoUpdaterCore

struct GradleChangelogTests {
    // Trimmed from the official 9.9.2 and 9.9.0 release notes.
    private static let patch = """
    <title>Gradle 9.9.2 Release Notes</title>
    <h1>Gradle Release Notes</h1>
    <p>Gradle 9.9.2 is the second patch release for Gradle 9.9.0 (released <a href="https://gradle.org/releases/">2026-11-19</a>).</p>
    <p>This release addresses four security vulnerabilities:</p>
    <ul>
      <li><a href="https://github.com/gradle/gradle/security/advisories/GHSA-4mf6-7pm2-6wm8">SFTP repositories do not verify host keys</a> - 8.9 High</li>
    </ul>
    <p>The following issues were resolved:</p>
    <ul>
      <li><a href="https://github.com/gradle/gradle/issues/36332"><code>GenerateModuleMetadata</code> / <code>GenerateMavenPom</code> triggers slow graph traversal during configuration cache serialisation with <code>fromResolutionResult()</code></a></li>
    </ul>
    <p>Issues fixed in the first patch release:</p>
    <ul>
      <li><a href="https://github.com/gradle/gradle/issues/39685">KotlinNativeBundleArtifactsTypes deprecation</a></li>
    </ul>
    <hr>
    <p>In this release, Kotlin DSL scripts benefit from <a href="#performance-improvements">incremental compilation</a>.</p>
    """

    @Test func extractsOnlyTheRequestedPatch() throws {
        let changelog = try #require(GradleChangelog.parse(Self.patch, version: "9.9.2"))
        let entry = try #require(changelog.entries.first)
        #expect(changelog.entries.count == 1)
        #expect(entry.version == "9.9.2")
        #expect(entry.date == "2026-11-19")
        #expect(entry.items.count == 2)
        #expect(entry.items.first == "SFTP repositories do not verify host keys - 8.9 High")
        #expect(entry.items.last?.hasPrefix("GenerateModuleMetadata / GenerateMavenPom") == true)
        #expect(entry.content.contains(.heading("The following issues were resolved")))
        #expect(GradleChangelog.parse(Self.patch, version: "9.9.1") == nil)
    }

    @Test func extractsFeatureReleaseHighlightsWithoutNavigation() throws {
        let html = """
        <title>Gradle 9.9.0 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <p>We are excited to announce Gradle 9.9.0 (released <a href="https://gradle.org/releases/">2026-11-06</a>).</p>
        <p>In <a href="#cli-logging-and-problem-reporting">CLI, logging, and problem reporting</a>, the Problems API groups problems by area, such as <code>Compilation &gt; Java</code>.</p>
        <p>We would like to thank the following community members for their contributions to this release of Gradle.</p>
        <p>Be sure to check out the <a href="https://roadmap.gradle.org">public roadmap</a>.</p>
        <section class="table-of-contents">
          <h2>Table Of Contents</h2>
          <ul><li><a href="#upgrade-instructions">Upgrade instructions</a></li></ul>
        </section>
        """
        let changelog = try #require(GradleChangelog.parse(html, version: "9.9.0"))
        #expect(changelog.entries.count == 1)
        #expect(changelog.entries.first?.date == "2026-11-06")
        #expect(changelog.entries.first?.items == [
            "In CLI, logging, and problem reporting, the Problems API groups problems by area, such as Compilation > Java."
        ])
    }

    @Test func keepsFeatureHighlightsAndSecurityFixesOnTheSamePage() throws {
        let html = """
        <title>Gradle 9.3.0 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <p>We are excited to announce Gradle 9.3.0 (released <a href="https://gradle.org/releases/">2026-01-16</a>).</p>
        <p>This release brings <a href="#test-reporting-improvements">test reporting improvements</a>.</p>
        <p>Finally, this release addresses two security vulnerabilities:</p>
        <ul>
          <li><a href="https://github.com/gradle/gradle/security/advisories/GHSA-w78c-w6vf-rw82">Failure to disable repositories with an unknown host can expose builds to malicious artifacts</a></li>
          <li><a href="https://github.com/gradle/gradle/security/advisories/GHSA-mqwm-5m85-gmcv">Failure to disable repositories failing to answer can expose builds to malicious artifacts</a></li>
        </ul>
        <p>Review the advisories above for mitigation strategies if an immediate upgrade is not feasible.</p>
        <section class="table-of-contents">
        """
        let entry = try #require(GradleChangelog.parse(html, version: "9.3.0")?.entries.first)
        #expect(entry.items.count == 4)
        #expect(entry.items.first == "This release brings test reporting improvements.")
        #expect(entry.items.dropFirst().first?.contains("unknown host") == true)
        #expect(entry.content.dropFirst().first == .heading("Finally, this release addresses two security vulnerabilities"))
        #expect(entry.items.last?.hasPrefix("Review the advisories") == true)
    }

    @Test func readsOlderReleaseWithoutPublicationDate() throws {
        let html = """
        <title>Gradle 7.6.6 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <h3 class="releaseinfo">Version 7.6.6</h3>
        <p>The Gradle team is excited to announce Gradle 7.6.6.</p>
        <p>This is the sixth patch release for Gradle 7.6.</p>
        <p>Issues fixed in this release:</p>
        <ul><li>[Backport 7.x] Missing dependency even if all paths do not exclude it</li></ul>
        <p>Issues fixed in the fifth patch release:</p>
        <ul><li>Backport dependency updates</li></ul>
        """
        let entry = try #require(GradleChangelog.parse(html, version: "7.6.6")?.entries.first)
        #expect(entry.date == nil)
        #expect(entry.items == ["[Backport 7.x] Missing dependency even if all paths do not exclude it"])
    }

    @Test func excludesPriorPatchWhenHeadingOmitsArticle() throws {
        let html = """
        <title>Gradle 7.3.3 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <h3 class="releaseinfo">Version 7.3.3</h3>
        <p>The Gradle team is excited to announce Gradle 7.3.3.</p>
        <p>This is the third patch release for Gradle 7.3.</p>
        <p>It fixes the following issue:</p>
        <ul><li><a href="https://github.com/gradle/gradle/issues/19360">#19360</a> Upgrade checks to Log4j 2.17.0</li></ul>
        <p>Issues fixed in second patch release:</p>
        <ul><li>Mitigations for log4j vulnerability in Gradle builds</li></ul>
        <hr>
        """
        let entry = try #require(GradleChangelog.parse(html, version: "7.3.3")?.entries.first)
        #expect(entry.items == ["#19360 Upgrade checks to Log4j 2.17.0"])
    }

    @Test func leavesCopiedFeatureHighlightsOnTheOfficialPatchPage() {
        let html = """
        <title>Gradle 7.3.2 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <h3 class="releaseinfo">Version 7.3.2</h3>
        <p>The Gradle team is excited to announce Gradle 7.3.2.</p>
        <p>This release <a href="#test-suites">introduces a declarative test suite API</a> for JVM projects.</p>
        <section class="table-of-contents">
        """
        #expect(GradleChangelog.parse(html, version: "7.3.2") == nil)
    }

    @Test func readsPublicationDateWhenReleasedPrecedesTheParenthesis() throws {
        let html = """
        <title>Gradle 9.3.1 Release Notes</title>
        <h1>Gradle Release Notes</h1>
        <p>Gradle 9.3.1 has been released (<a href="https://gradle.org/releases/">2026-01-29</a>).</p>
        <p>This patch release includes bug fixes and improvements.</p>
        <p>The following issues were resolved:</p>
        <ul><li>Excluding dependencies from included builds doesn't work in Gradle 9.3.0</li></ul>
        <hr>
        """
        let entry = try #require(GradleChangelog.parse(html, version: "9.3.1")?.entries.first)
        #expect(entry.date == "2026-01-29")
        #expect(entry.items.count == 1)
    }

    private final class Document: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let url = request.url else { return }
            let page: String?
            switch url.absoluteString {
            case "https://docs.gradle.org/9.9.2/release-notes.html", "https://docs.gradle.org/9.9.1/release-notes.html":
                page = GradleChangelogTests.patch
            case "https://docs.gradle.org/8.14.8/release-notes.html":
                page = """
                <title>Gradle 8.14.8 Release Notes</title>
                <h1>Gradle Release Notes</h1>
                <p>Gradle 8.14.8 is the eighth patch release for Gradle 8.14 (released <a href="https://gradle.org/releases/">2026-11-19</a>).</p>
                <p>This release addresses four security vulnerabilities:</p>
                <ul><li>SFTP repositories do not verify host keys - 8.9 High</li></ul>
                <p>Issues fixed in the seventh patch release:</p>
                """
            default:
                page = nil
            }
            let response = HTTPURLResponse(url: url, statusCode: page == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let page { client?.urlProtocol(self, didLoad: Data(page.utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    @Test func routesFormulaVersionAndReplacesCachedHomepage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Document.self]
        let session = URLSession(configuration: configuration)
        let service = BrewFormulaReleaseService(session: session, cacheDirectory: directory)
        let version = "9.9.2_1"
        let old = FormulaRelease(changelog: nil, pageURL: URL(string: "https://gradle.org/"))
        await service.persist(old, name: "gradle", version: version)
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json.removeValue(forKey: "dedicatedSource")
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let release = await service.release(for: "gradle", version: version, token: nil)
        #expect(release.pageURL?.absoluteString == "https://docs.gradle.org/9.9.2/release-notes.html")
        #expect(release.changelog?.entries.first?.version == "9.9.2")
        #expect(await service.cached(for: "gradle", version: version) == release)
        #expect(!BrewFormulaReleaseService.hasCaskNotes(for: "gradle"))
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/gradle"))
        #expect(!BrewFormulaReleaseService.hasDedicatedNotes(for: "other/tap/gradle@8"))

        let versioned = await service.release(for: "gradle@8", version: "8.14.8_1", token: nil)
        #expect(versioned.pageURL?.absoluteString == "https://docs.gradle.org/8.14.8/release-notes.html")
        #expect(versioned.changelog?.entries.first?.version == "8.14.8")

        let mismatched = await service.release(for: "gradle", version: "9.9.1", token: nil)
        #expect(mismatched.changelog == nil)
        #expect(mismatched.pageURL?.absoluteString == "https://docs.gradle.org/9.9.1/release-notes.html")

        let missing = await service.release(for: "gradle", version: "99.99.99", token: nil)
        #expect(missing.changelog == nil)
        #expect(missing.pageURL?.absoluteString == "https://gradle.org/releases/")
        #expect(await service.cached(for: "gradle", version: "99.99.99") == nil)
    }
}
