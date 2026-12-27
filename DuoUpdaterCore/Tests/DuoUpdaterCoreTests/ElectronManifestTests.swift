import Testing
import Foundation
@testable import DuoUpdaterCore

// Manifest bodies below are the real `*-mac.yml` shapes those vendors served.
// The architecture cases use the exact filenames that caught the original bug.

@Test func picksTheArm64ArtifactOverTheOneTheManifestCallsPrimary() {
    // ChatWise 26.8.0. Its top-level `path` names the **x64** build.
    let manifest = ElectronManifest.parse("""
        version: 26.8.0
        files:
          - url: ChatWise-26.8.0-x64.zip
            sha512: X64SHA==
            size: 100
          - url: ChatWise-26.8.0-arm64.zip
            sha512: ARM64SHA==
            size: 99
        path: ChatWise-26.8.0-x64.zip
        sha512: X64SHA==
        releaseDate: '2026-08-27T01:59:39.485Z'
        """)
    let file = try! #require(manifest?.artifact(forArch: "arm64"))
    #expect(file.url == "ChatWise-26.8.0-arm64.zip")
    #expect(file.sha512 == "ARM64SHA==")
}

@Test func quotedFileKeysKeepTheSelectedArtifactsOwnMetadata() throws {
    // Capy Stable publishes x64 first and repeats it in the top-level fallback.
    let manifest = try #require(ElectronManifest.parse("""
        version: 0.14.1
        files:
          - "url": Capy-0.14.1-x64.zip
            "sha512": X64==
            "size": 181787909
          - "url": Capy-0.14.1-arm64.zip
            "sha512": ru1rGjoUVgN5l18wLVMSWKPjtWc11ellrAs88hwR3j146RrRwbV3mtXkIwsVDRdU31v9LJupunynIg46L83ugA==
            "size": 174915290
          - "url": Capy-0.14.1-arm64.dmg
            "sha512": DMG==
            "size": 176246074
        path: Capy-0.14.1-x64.zip
        sha512: X64==
        """))
    #expect(manifest.files.count == 3)
    let native = try #require(manifest.artifact())
    #expect(native.url == "Capy-0.14.1-arm64.zip")
    #expect(native.size == 174_915_290)
    #expect(native.sha512 == "ru1rGjoUVgN5l18wLVMSWKPjtWc11ellrAs88hwR3j146RrRwbV3mtXkIwsVDRdU31v9LJupunynIg46L83ugA==")
}

@Test func mixedFileKeysDoNotBorrowMetadataFromAdjacentEntries() throws {
    let manifest = try #require(ElectronManifest.parse("""
        version: 2.0
        metadata:
          - "url": Decoy-arm64.zip
            "sha512": DECOY==
        files:
          - url: Older-x64.zip
            sha512: OLD==
          - 'size': 24
            'url': 'App-arm64.zip'
          - "url': Malformed-arm64.zip
            "sha512": OTHER==
          - url: Later-arm64.zip
            'sha512': LATER==
        """))
    #expect(manifest.files.map(\.url) == ["Older-x64.zip", "App-arm64.zip", "Later-arm64.zip"])
    #expect(manifest.artifact() == ElectronManifest.File(url: "App-arm64.zip", sha512: nil, size: 24))
    #expect(manifest.files.last?.sha512 == "LATER==")
}

@Test func quotedFileListPreservesSiblingBoundaries() throws {
    let manifest = try #require(ElectronManifest.parse("""
        version: 2.0
        "files":
          -
            url: App-arm64.zip
            metadata:
              "sha512": NESTED==
          - {url: App-x64.zip, sha512: X64==}
        """))
    #expect(manifest.files == [
        .init(url: "App-arm64.zip", sha512: nil),
        .init(url: "App-x64.zip", sha512: "X64==")
    ])
}

@Test func multilineFlowEntryKeepsItsFileListIndentation() throws {
    let manifest = try #require(ElectronManifest.parse("""
        version: 1.2.3
        files:
          - url: App-x64.zip
            sha512: X64==
          - {url: App-arm64.zip,
             sha512: ARM==, size: 42}
        path: App-x64.zip
        sha512: X64==
        """))
    #expect(manifest.artifact() == .init(url: "App-arm64.zip", sha512: "ARM==", size: 42))
}

@Test func nestedMultilineFlowListCannotSupplyAnInstaller() throws {
    let manifest = try #require(ElectronManifest.parse("""
        version: 1.2.3
        metadata:
          "files": [
            {url: Example-arm64.zip, sha512: EXAMPLE==}
          ]
        files:
          - "url": App-x64.zip
            "sha512": X64==
        path: App-x64.zip
        sha512: X64==
        """))
    #expect(manifest.files == [.init(url: "App-x64.zip", sha512: "X64==")])
    #expect(manifest.artifact() == nil)
}

@Test func fallsBackToTheUniversalArtifactWhenNoArchIsNamed() {
    let manifest = ElectronManifest.parse("""
        version: 1.124.1
        files:
          - url: Canva-1.124.1-universal-mac.zip
            sha512: ZIPSHA==
            size: 220714081
          - url: Canva-1.124.1-universal.dmg
            sha512: DMGSHA==
            size: 229488791
          - url: Canva-1.124.1-universal.dmg
            sha512: DMGSHA==
            size: 229488791
        path: Canva-1.124.1-universal-mac.zip
        sha512: ZIPSHA==
        """)
    #expect(manifest?.artifact()?.url == "Canva-1.124.1-universal-mac.zip")
}

@Test func anUnmarkedArtifactIsAccepted() {
    // An unmarked name is potentially universal; Gate 5/5b verifies the staged
    // app's executable architecture before it can replace the current bundle.
    let manifest = ElectronManifest.parse("""
        version: 7.31.3
        files:
          - url: Notion-7.31.3.zip
            sha512: ZIPSHA==
            size: 126113061
        path: Notion-7.31.3.zip
        sha512: ZIPSHA==
        """)
    #expect(manifest?.artifact()?.url == "Notion-7.31.3.zip")
}

@Test func anX64OnlyManifestOffersNoArtifactAtAll() {
    let manifest = ElectronManifest.parse("""
        version: 3.0.0
        path: App-3.0.0-x64.zip
        sha512: SHA==
        """)
    #expect(manifest?.version == "3.0.0")
    #expect(manifest?.artifact(forArch: "arm64") == nil)
}

@Test func theTopLevelScalarsAreNotConfusedByTheNestedOnes() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 7.31.3
        files:
          - url: Notion-7.31.3.zip
            sha512: FILESHA==
            size: 126113061
        path: Notion-7.31.3.zip
        sha512: TOPSHA==
        releaseDate: '2026-08-27T01:59:39.485Z'
        """))
    #expect(manifest.version == "7.31.3")
    #expect(manifest.sha512 == "TOPSHA==")
    #expect(manifest.files.count == 1)
    #expect(manifest.files[0].sha512 == "FILESHA==")
    #expect(manifest.releaseDate == "2026-08-27T01:59:39.485Z")
}

@Test func aBodyWithNoVersionIsNotAManifest() {
    #expect(ElectronManifest.parse("files:\n  - url: x.zip\n") == nil)
    #expect(ElectronManifest.parse("") == nil)
}

@Test func foldedBlockScalarsAreReadAsTheirContent() {
    // DeepSeek Harness 0.2.1-rc.5's nightly feed, as served: the address, the
    // checksum and `path` are all YAML folded scalars (`>-`). Reading the text
    // after the colon literally made every one of them the string ">-", which
    // left a perfectly installable zip as a detection-only row.
    let manifest = try! #require(ElectronManifest.parse("""
        version: 0.2.1-rc.5
        files:
          - url: >-
              https://download.deepseek.com/dsh-desk/bin/mac-arm64/deepseek-harness-0.2.1-rc.5-mac-arm64.zip
            sha512: >-
              SPXR+TMC5+7v9R544aKgA2CkDrLr2XyNL/35/NuxGBbP5nrSTEGMurNRAi+R1RSlcWZm3KNdySAt0RS8Qizv9g==
            size: 347767892
        path: >-
          https://download.deepseek.com/dsh-desk/bin/mac-arm64/deepseek-harness-0.2.1-rc.5-mac-arm64.zip
        sha512: >-
          SPXR+TMC5+7v9R544aKgA2CkDrLr2XyNL/35/NuxGBbP5nrSTEGMurNRAi+R1RSlcWZm3KNdySAt0RS8Qizv9g==
        releaseDate: '2026-10-29T13:55:07.029Z'
        """))
    #expect(manifest.version == "0.2.1-rc.5")
    #expect(manifest.files.count == 1)
    #expect(manifest.files[0].size == 347767892)
    #expect(manifest.files[0].sha512?.hasSuffix("Qizv9g==") == true)
    #expect(manifest.path?.hasSuffix("-mac-arm64.zip") == true)
    let file = try! #require(manifest.artifact(forArch: "arm64"))
    #expect(file.url
        == "https://download.deepseek.com/dsh-desk/bin/mac-arm64/deepseek-harness-0.2.1-rc.5-mac-arm64.zip")
    #expect(file.sha512 == manifest.files[0].sha512)
    #expect(ElectronManifestSource.kind(of: file.url) == .zip)
}

@Test func aFoldedScalarEndsBeforeItsSiblingKeys() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 2.0.0
        files:
          - url: >-
              App-2.0.0-arm64.zip
            sha512: >-
              FILESHA==
            size: 42
        """))
    #expect(manifest.files[0].url == "App-2.0.0-arm64.zip")
    #expect(manifest.files[0].sha512 == "FILESHA==")
    #expect(manifest.files[0].size == 42)
}

@Test func aLiteralBlockScalarKeepsItsSpelling() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 3.0.0
        path: |
          App-3.0.0-arm64.zip
        sha512: SHA==
        """))
    #expect(manifest.path == "App-3.0.0-arm64.zip")
}

@Test func aUTF8BOMDoesNotHideTheVersion() {
    // Windows-generated YAML may start with a BOM. js-yaml strips it; a reader
    // that does not ends up with the key `\u{FEFF}version` and no manifest at all.
    let manifest = ElectronManifest.parse(
        "\u{FEFF}version: 1.2.3\r\npath: App-1.2.3.zip\r\nsha512: SHA==\r\n")
    #expect(manifest?.version == "1.2.3")
    #expect(manifest?.path == "App-1.2.3.zip")
    #expect(manifest?.artifact()?.url == "App-1.2.3.zip")
}

@Test func inlineCommentsAreRemovedOutsideQuotes() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 1.2.3  # bumped today
        files:
          - url: "https://example.test/App#frag.zip"  # quoted, keep the hash
            sha512: SHA==  # digest
            size: 42  # bytes
        path: https://example.test/App#frag.zip  # no space before the # above
        """))
    #expect(manifest.version == "1.2.3")
    #expect(manifest.files.count == 1)
    #expect(manifest.files[0].url == "https://example.test/App#frag.zip")
    #expect(manifest.files[0].sha512 == "SHA==")
    #expect(manifest.files[0].size == 42)
    #expect(manifest.path == "https://example.test/App#frag.zip")
    // Inside quotes a `" # "` is content, not a comment.
    let quoted = ElectronManifest.parse("""
        version: 1.2.3
        path: "App #2.zip"
        """)
    #expect(quoted?.path == "App #2.zip")
}

@Test func yamlNullIsAbsentRatherThanTheStringNull() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 2.0.0
        files:
          - url: App-2.0.0-arm64.zip
            sha512: null
            size: 42
        path: App-2.0.0-arm64.zip
        sha512: ~
        releaseDate: Null
        """))
    #expect(manifest.files[0].sha512 == nil)
    #expect(manifest.sha512 == nil)
    #expect(manifest.releaseDate == nil)
    #expect(manifest.files[0].size == 42)
    // Quoted, `"null"` is the four-character string it says it is.
    let quoted = ElectronManifest.parse("""
        version: 2.0.0
        path: App.zip
        sha512: "null"
        """)
    #expect(quoted?.sha512 == "null")
}

@Test func explicitBlockScalarIndicatorsAreAccepted() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 3.0.0
        files:
          - url: >2-
              App-3.0.0-arm64.zip
            sha512: |2-
              SHA==
        path: |-2
          App-3.0.0-arm64.zip
        """))
    #expect(manifest.files[0].url == "App-3.0.0-arm64.zip")
    #expect(manifest.files[0].sha512 == "SHA==")
    #expect(manifest.path == "App-3.0.0-arm64.zip")
}

@Test func flowStyleFilesAreRead() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 4.0.0
        files: [
          {url: "App-4.0.0-arm64.zip", sha512: "SHA==", size: 42},
          {url: App-4.0.0-x64.zip, sha512: X64==, size: 41}
        ]
        """))
    #expect(manifest.files.count == 2)
    #expect(manifest.files[0].url == "App-4.0.0-arm64.zip")
    #expect(manifest.files[0].sha512 == "SHA==")
    #expect(manifest.files[0].size == 42)
    #expect(manifest.files[1].url == "App-4.0.0-x64.zip")
    #expect(manifest.artifact()?.url == "App-4.0.0-arm64.zip")
}

@Test func aFlowMappingIsOneFile() {
    let single = try! #require(ElectronManifest.parse("""
        version: 4.0.1
        files: {url: App-4.0.1-arm64.zip, sha512: SHA==, size: 7}
        """))
    #expect(single.files.count == 1)
    #expect(single.files[0].sha512 == "SHA==")

    let list = try! #require(ElectronManifest.parse("""
        version: 4.0.2
        files:
          - {url: App-4.0.2-arm64.zip, sha512: SHA==, size: 8}
        """))
    #expect(list.files.count == 1)
    #expect(list.files[0].url == "App-4.0.2-arm64.zip")
}

@Test func scalarAnchorsAndAliasesResolve() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 5.0.0
        files:
          - url: &app App-5.0.0-arm64.zip
            sha512: &digest SHA==
            size: 42
        path: *app
        sha512: *digest
        """))
    #expect(manifest.files[0].url == "App-5.0.0-arm64.zip")
    #expect(manifest.files[0].sha512 == "SHA==")
    #expect(manifest.path == "App-5.0.0-arm64.zip")
    #expect(manifest.sha512 == "SHA==")

    let inFlow = try! #require(ElectronManifest.parse("""
        version: 5.1.0
        files: &all [{url: &app App-5.1.0-arm64.zip, sha512: &digest SHA==}]
        path: *app
        sha512: *digest
        """))
    #expect(inFlow.files[0].url == "App-5.1.0-arm64.zip")
    #expect(inFlow.path == "App-5.1.0-arm64.zip")
    #expect(inFlow.sha512 == "SHA==")
}

@Test func aBlockScalarBodyIsNotScannedForCommentsOrBrackets() {
    let manifest = try! #require(ElectronManifest.parse("""
        version: 6.0.0
        releaseNotes: | # notes follow
          - [link](https://example.test) # not a comment
          version: 9.9.9
          files: [{url: fake.zip}]
        files:
          - url: App-6.0.0-arm64.zip
            sha512: SHA==
        """))
    #expect(manifest.version == "6.0.0")
    #expect(manifest.files.count == 1)
    #expect(manifest.files[0].url == "App-6.0.0-arm64.zip")
}

@Test func existingVendorShapesAreUnchanged() {
    // Real bodies kept as a net: each parsed before the YAML hardening above and
    // must parse identically after it.
    let notion = try! #require(ElectronManifest.parse("""
        version: 7.31.3
        files:
          - url: Notion-7.31.3.zip
            sha512: FILESHA==
            size: 126113061
        path: Notion-7.31.3.zip
        sha512: TOPSHA==
        releaseDate: '2026-08-27T01:59:39.485Z'
        """))
    #expect(notion.files[0].url == "Notion-7.31.3.zip")
    #expect(notion.sha512 == "TOPSHA==")
    #expect(notion.releaseDate == "2026-08-27T01:59:39.485Z")

    let chatwise = try! #require(ElectronManifest.parse("""
        version: 26.8.0
        files:
          - url: ChatWise-26.8.0-x64.zip
            sha512: X64SHA==
            size: 100
          - url: ChatWise-26.8.0-arm64.zip
            sha512: ARM64SHA==
            size: 99
        path: ChatWise-26.8.0-x64.zip
        sha512: X64SHA==
        """))
    #expect(chatwise.artifact()?.url == "ChatWise-26.8.0-arm64.zip")
    #expect(chatwise.artifact()?.sha512 == "ARM64SHA==")

    let kimi = try! #require(ElectronManifest.parse("""
        version: 3.2.23
        files:
          - url: Kimi-3.2.23-arm64-mac.zip
            sha512: SHA==
            size: 405166938
        releaseDate: '2026-10-30T05:39:32.645Z'
        releaseNotes: |-
          ### 新增
          - 新增任务中心
        """))
    #expect(kimi.version == "3.2.23")
    #expect(kimi.files[0].size == 405166938)
    #expect(kimi.releaseDate == "2026-10-30T05:39:32.645Z")

    let qoder = try! #require(ElectronManifest.parse("""
        version: 0.5.1
        files:
          - url: https://download.qoder.example/0.5.1/Qoder-mac-arm64.zip
            sha512: SHA==
            sha256: ABC
            size: 327829991
        path: Qoder-mac-arm64.zip
        sha512: SHA==
        releaseDate: 2026-10-30T05:43:45.104Z
        differential:
          blockmapUrl: https://download.qoder.example/Qoder.zip.blockmap
          size: 341681
        releaseNotes: {}
        """))
    #expect(qoder.version == "0.5.1")
    #expect(qoder.files[0].url
        == "https://download.qoder.example/0.5.1/Qoder-mac-arm64.zip")
    #expect(qoder.files[0].size == 327829991)
    #expect(qoder.artifactURL(forArch: "arm64",
        relativeTo: URL(string: "https://download.qoder.example/latest-mac.yml")!)
        == URL(string: "https://download.qoder.example/0.5.1/Qoder-mac-arm64.zip"))
}

@Test func anAppUpdateConfigWithBOMAndCommentIsRead() {
    let cfg = ElectronUpdateConfig.parse("""
        \u{FEFF}provider: generic  # how it ships
        url: 'https://example.test/feed'
        channel: nightly
        """)
    #expect(cfg?.provider == "generic")
    #expect(cfg?.url == "https://example.test/feed")
    #expect(cfg?.manifestURL == URL(string: "https://example.test/feed/nightly-mac.yml"))
}

@Test func artifactURLsResolveAgainstTheManifestsOwnDirectory() {
    let manifest = ElectronManifest.parse("""
        version: 2.4.0
        path: Typeless-2.4.0-arm64.zip
        sha512: SHA==
        """)
    let url = manifest?.artifactURL(
        relativeTo: URL(string: "https://typeless-static.com/desktop-release/arm64-mac.yml")!)
    #expect(url == URL(string: "https://typeless-static.com/desktop-release/Typeless-2.4.0-arm64.zip"))
}

// MARK: - the source's own rules

@Test func eachDeclaredChannelResolvesToItsOwnManifest() {
    func manifest(_ channel: String) -> URL? {
        ElectronUpdateConfig(
            provider: "generic", url: "https://example.invalid/releases",
            owner: nil, repo: nil, channel: channel).manifestURL
    }
    #expect(manifest("latest") == URL(string: "https://example.invalid/releases/latest-mac.yml"))
    #expect(manifest("arm64") == URL(string: "https://example.invalid/releases/arm64-mac.yml"))
    #expect(manifest("beta") == URL(string: "https://example.invalid/releases/beta-mac.yml"))
}

@Test func theManifestIsRequestedTheWayElectronUpdaterRequestsIt() {
    let cfg = ElectronUpdateConfig(
        provider: "generic", url: "https://example.invalid/app/upgrade/",
        owner: nil, repo: nil, channel: "latest")
    #expect(cfg.manifestRequestURL(noCache: "k3v9")
        == URL(string: "https://example.invalid/app/upgrade/latest-mac.yml?noCache=k3v9"))
    // What artifacts resolve against stays bare.
    #expect(cfg.manifestURL == URL(string: "https://example.invalid/app/upgrade/latest-mac.yml"))

    // A query already in the address is left alone, not overwritten. (Not parity
    // with electron-updater for this config — `manifestURL` concatenates the
    // channel file into the query; see `manifestRequestURL`.)
    let stated = ElectronUpdateConfig(
        provider: "generic", url: "https://example.invalid/feed?token=abc",
        owner: nil, repo: nil, channel: "latest")
    #expect(stated.manifestRequestURL(noCache: "k3v9") == stated.manifestURL)

    // No address, no request — `github`/`s3` are still never constructed.
    let github = ElectronUpdateConfig(
        provider: "github", url: nil, owner: "o", repo: "r", channel: "latest")
    #expect(github.manifestRequestURL(noCache: "k3v9") == nil)

    // electron-updater's spelling: epoch milliseconds in base 32.
    #expect(ElectronUpdateConfig.noCacheToken(now: Date(timeIntervalSince1970: 1_757_570_000.5))
        == String(1_757_570_000_500, radix: 32))
}

@Test func theInstallerKindComesFromTheChosenArtifact() {
    #expect(ElectronManifestSource.kind(of: "Notion-arm64-7.31.3.zip") == .zip)
    #expect(ElectronManifestSource.kind(of: "Canva-1.124.1-universal.dmg") == .dmg)
    #expect(ElectronManifestSource.kind(of: "ting_en.zip?v=1796954212542") == .zip)
    #expect(ElectronManifestSource.kind(of: "App.dmg?mirror=App.zip") == .dmg)
    #expect(ElectronManifestSource.kind(of: "manifest.yml?next=App.zip") == nil)
    #expect(ElectronManifestSource.kind(of: nil) == nil)
    #expect(ElectronManifestSource.kind(of: "manifest.yml") == nil)
}

@Test func anAppWithNoElectronConfigIsNotThisSourcesBusiness() async throws {
    let app = InstalledApp(
        name: "Nothing", bundleID: "com.example.nothing", shortVersion: "1.0",
        buildVersion: "1", path: URL(fileURLWithPath: "/Applications/Nothing.app"),
        isMASApp: false, sparkleFeedURL: nil)
    #expect(try await ElectronManifestSource().latestVersion(for: app) == nil)
}

@Test func aCRLFManifestIsReadLineWiseLikeAnyOther() {
    let cfg = ElectronUpdateConfig.parse(
        "provider: generic\r\nurl: https://example.invalid\r\nchannel: latest\r\n")
    #expect(cfg?.url == "https://example.invalid")
    #expect(cfg?.manifestURL == URL(string: "https://example.invalid/latest-mac.yml"))

    let manifest = ElectronManifest.parse(
        "version: 1.2.3\r\nfiles:\r\n  - url: A-1.2.3-arm64.zip\r\n"
        + "    sha512: S==\r\npath: A-1.2.3-arm64.zip\r\n")
    #expect(manifest?.version == "1.2.3")
    #expect(manifest?.files.count == 1)
    #expect(manifest?.artifact()?.url == "A-1.2.3-arm64.zip")
    #expect(manifest?.artifact()?.sha512 == "S==")
}

// MARK: - source integration and health

@Suite(.serialized)
struct ElectronManifestSourceTests {
    private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
        struct Response {
            let status: Int
            let body: String?
            let transportFailure: Bool
        }

        nonisolated(unsafe) static var routes: [String: Response] = [:]
        /// Served INSTEAD of `routes` to a request that carries no query: the stale
        /// copy a CDN edge holds for the bare address, which only a query gets past.
        nonisolated(unsafe) static var edgeCopies: [String: Response] = [:]
        /// Recorded and routed WITHOUT the query — the source puts a fresh
        /// `noCache` token on every manifest fetch, and a random token cannot be a
        /// route key. `requestedQueries` keeps what was stripped, index for index.
        nonisolated(unsafe) static var requestedURLs: [String] = []
        nonisolated(unsafe) static var requestedQueries: [String?] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            var bare = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let query = bare?.query
            bare?.query = nil
            let key = bare?.url?.absoluteString ?? url.absoluteString
            Self.requestedURLs.append(key)
            Self.requestedQueries.append(query)
            let served = query == nil ? (Self.edgeCopies[key] ?? Self.routes[key]) : Self.routes[key]
            guard let route = served else {
                let response = HTTPURLResponse(
                    url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            if route.transportFailure {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let response = HTTPURLResponse(
                url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let body = route.body {
                client?.urlProtocol(self, didLoad: body.data(using: .utf8)!)
            }
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func electronApp(
        bundleID: String, domain: String, channel: String = "latest"
    ) -> InstalledApp {
        InstalledApp(
            name: bundleID, bundleID: bundleID, shortVersion: "0.0.0", buildVersion: "1",
            path: URL(fileURLWithPath: "/Applications/\(bundleID).app"),
            isMASApp: false, sparkleFeedURL: nil,
            electronUpdate: ElectronUpdateConfig(
                provider: "generic", url: domain, owner: nil, repo: nil, channel: channel))
    }

    @Test func theBundleDeclaredManifestIsTheOnlyTrackRead() async throws {
        // Current Notion-shaped pair (2026-09-02). Both manifests can publish the
        // same version, but `channel: latest` reads only `latest-mac.yml`.
        let domain = "https://desktop-release.notion-static.com"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 7.32.0
                files:
                  - url: Notion-7.32.0.zip
                    sha512: LATESTSHA==
                    size: 127948435
                path: Notion-7.32.0.zip
                sha512: LATESTSHA==
                """, transportFailure: false),
            "\(domain)/arm64-mac.yml": .init(status: 200, body: """
                version: 7.32.0
                files:
                  - url: Notion-arm64-7.32.0.zip
                    sha512: ARMSHA==
                    size: 122788925
                path: Notion-arm64-7.32.0.zip
                sha512: ARMSHA==
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.declaredTrack"
        let source = ElectronManifestSource(session: fixtureSession())

        let remote = try #require(await source.latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain)))
        #expect(remote.shortVersion == "7.32.0")
        #expect(remote.downloadURL == URL(string: "\(domain)/Notion-7.32.0.zip"))
        #expect(remote.expectedSHA512 == "LATESTSHA==")
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/latest-mac.yml"])

        let entry = await RecipeHealth.shared.snapshot().first { $0.id == bundleID }
        #expect(entry?.isHealthy == true)
    }

    @Test func theManifestIsReadPastACDNsEdgeCopy() async throws {
        // Kimi's shape, 2026-09-11 (real bodies, trimmed): the bare address is an
        // edge copy days behind the origin, and only a request carrying a query
        // reaches the origin. electron-updater always sends `noCache`, so the app
        // itself saw 3.2.7 while a bare fetch saw 3.2.5.
        let domain = "https://kimi-img.example.test/app/upgrade"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.requestedQueries = []
        FixtureProtocol.edgeCopies = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 3.2.5
                files:
                  - url: Kimi-3.2.5-arm64-mac.zip
                    sha512: STALESHA==
                    size: 419681752
                """, transportFailure: false),
        ]
        defer { FixtureProtocol.edgeCopies = [:] }
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 3.2.7
                files:
                  - url: Kimi-3.2.7-arm64-mac.zip
                    sha512: FRESHSHA==
                    size: 430688879
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.cdnEdgeCopy"

        let remote = try #require(await ElectronManifestSource(session: fixtureSession())
            .latestVersion(for: electronApp(bundleID: bundleID, domain: domain)))
        #expect(remote.shortVersion == "3.2.7")
        #expect(remote.expectedSHA512 == "FRESHSHA==")
        // No token in the download URL.
        #expect(remote.downloadURL == URL(string: "\(domain)/Kimi-3.2.7-arm64-mac.zip"))
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/latest-mac.yml"])
        #expect(FixtureProtocol.requestedQueries.count == 1)
        #expect(FixtureProtocol.requestedQueries.first??.hasPrefix("noCache=") == true)
    }

    // MARK: - #291: end-to-end coverage for real vendor shapes, without the
    // arm64-mac.yml sibling routing #280 removed. These two used to be named
    // `aRealCanvaShapedManifestIsUnaffectedByItsForbiddenSibling` and
    // `aNativeArm64FilesEntryIsUnaffectedBySiblingProbeOutcome` — they carried
    // "sibling" in their names because they were originally written to prove
    // a real vendor's behavior was UNCHANGED by a sibling probe outcome. #280
    // deleted the sibling probe itself and took these two down with it on the
    // theory that "sibling" in the name meant they tested sibling-probing
    // machinery. They didn't: what they actually exercise is the full
    // `latestVersion(for:)` pipeline (URL resolution, SHA512 extraction,
    // RecipeHealth) against a real vendor body — coverage the surviving
    // `fallsBackToTheUniversalArtifactWhenNoArchIsNamed` and
    // `picksTheArm64ArtifactOverTheOneTheManifestCallsPrimary` above do NOT
    // provide, since those two call `ElectronManifest.parse` and
    // `artifact(forArch:)` directly and never touch `latestVersion(for:)`,
    // `resolvedDownloadURL`, or `RecipeHealth` at all.

    @Test func aRealCanvaShapedManifestResolvesEndToEnd() async throws {
        // Canva's ACTUAL shape, end to end (2026-09-01, real body): its default
        // manifest names a `universal` artifact, which `artifact(forArch:)`
        // picks before ever considering the top-level `path` fallback branch.
        let domain = "https://desktop-release.canva.com"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 1.124.1
                files:
                  - url: Canva-1.124.1-universal-mac.zip
                    sha512: ZIPSHA==
                    size: 220714081
                  - url: Canva-1.124.1-universal.dmg
                    sha512: DMGSHA==
                    size: 229488791
                path: Canva-1.124.1-universal-mac.zip
                sha512: ZIPSHA==
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.canvaReal"
        let source = ElectronManifestSource(session: fixtureSession())

        let remote = try #require(await source.latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain)))
        #expect(remote.shortVersion == "1.124.1")
        #expect(remote.downloadURL == URL(string: "\(domain)/Canva-1.124.1-universal-mac.zip"))
        #expect(remote.vendorInstallerKind == .zip)
        #expect(remote.expectedSHA512 == "ZIPSHA==")
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/latest-mac.yml"])

        let entry = await RecipeHealth.shared.snapshot().first { $0.id == bundleID }
        #expect(entry?.isHealthy == true)
    }

    @Test func aFoldedScalarManifestResolvesEndToEnd() async throws {
        // DeepSeek Harness 0.2.1-rc.5's nightly feed (2026-10-30, real body): the
        // address, checksum and `path` are all YAML folded scalars (`>-`). They
        // must still come out as the three install fields — this is the shape
        // that used to resolve to a detection-only row.
        let domain = "https://download.deepseek.example.test/dsh-desk/feeds/mac-arm64"
        let zip = "https://download.deepseek.com/dsh-desk/bin/mac-arm64"
            + "/deepseek-harness-0.2.1-rc.5-mac-arm64.zip"
        let digest = "SPXR+TMC5+7v9R544aKgA2CkDrLr2XyNL/35/NuxGBbP5nrSTEGMurNRAi"
            + "+R1RSlcWZm3KNdySAt0RS8Qizv9g=="
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/nightly-mac.yml": .init(status: 200, body: """
                version: 0.2.1-rc.5
                files:
                  - url: >-
                      \(zip)
                    sha512: >-
                      \(digest)
                    size: 347767892
                path: >-
                  \(zip)
                sha512: >-
                  \(digest)
                releaseDate: '2026-10-29T13:55:07.029Z'
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.foldedScalars"

        let remote = try #require(await ElectronManifestSource(session: fixtureSession())
            .latestVersion(for: electronApp(
                bundleID: bundleID, domain: domain, channel: "nightly")))
        #expect(remote.shortVersion == "0.2.1-rc.5")
        #expect(remote.downloadURL == URL(string: zip))
        #expect(remote.vendorInstallerKind == .zip)
        #expect(remote.expectedSHA512 == digest)
        #expect(remote.downloadSize == 347_767_892)
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/nightly-mac.yml"])
    }

    @Test func aNativeArm64FilesEntryResolvesEndToEnd() async throws {
        // ChatWise 26.8.0's shape (2026-09-01, real body): `files:` already
        // carries a native arm64 entry, and the top-level `path` names x64.
        // `artifact(forArch:)` picks the native entry before ever reaching the
        // `path` fallback branch.
        let domain = "https://cdn-chatwise.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 26.8.0
                files:
                  - url: ChatWise-26.8.0-x64.zip
                    sha512: X64SHA==
                    size: 100
                  - url: ChatWise-26.8.0-arm64.zip
                    sha512: ARM64SHA==
                    size: 99
                path: ChatWise-26.8.0-x64.zip
                sha512: X64SHA==
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.nativeArm64Entry"
        let source = ElectronManifestSource(session: fixtureSession())

        let remote = try #require(await source.latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain)))
        #expect(remote.shortVersion == "26.8.0")
        #expect(remote.downloadURL == URL(string: "\(domain)/ChatWise-26.8.0-arm64.zip"))
        #expect(remote.vendorInstallerKind == .zip)
        #expect(remote.expectedSHA512 == "ARM64SHA==")
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/latest-mac.yml"])

        let entry = await RecipeHealth.shared.snapshot().first { $0.id == bundleID }
        #expect(entry?.isHealthy == true)
    }

    /// An earlier source in the stack whose answer the test switches on and off.
    private final class SwitchableSource: UpdateSource, @unchecked Sendable {
        let name = "Switchable"
        private let lock = NSLock()
        private var answer: String?

        func answer(with version: String?) { lock.withLock { answer = version } }

        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
            guard let version = lock.withLock({ answer }) else { return nil }
            return RemoteVersion(
                shortVersion: version, version: nil, downloadURL: nil, sourceName: name)
        }
    }

    /// Antigravity and OpenLens: a bundle whose `app-update.yml` names a dead
    /// address, covered by an earlier source. One round where that source misses
    /// lets the manifest read run and record its 404; the rounds after, where the
    /// earlier source answers, never reach it again. The miss has to go then, or
    /// the diagnostics panel keeps flagging a manifest the row does not use.
    @Test func anEarlierAnswerClearsAMissTheManifestReadLeftBehind() async throws {
        let domain = "https://cdn-superseded.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 404, body: nil, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.superseded"
        let app = electronApp(bundleID: bundleID, domain: domain)
        let earlier = SwitchableSource()
        let checker = UpdateChecker(sources: [
            earlier, ElectronManifestSource(session: fixtureSession()),
        ])
        func electronEntry() async -> RecipeHealth.Entry? {
            await RecipeHealth.shared.snapshot().first { $0.id == bundleID && $0.source == "Electron" }
        }

        _ = await checker.check(app)
        #expect(FixtureProtocol.requestedURLs == ["\(domain)/latest-mac.yml"])
        #expect(await electronEntry()?.isHealthy == false)

        earlier.answer(with: "2.0.0")
        let result = await checker.check(app)
        #expect(result.remote?.sourceName == "Switchable")
        #expect(FixtureProtocol.requestedURLs.count == 1, "the manifest read must not run again")
        #expect(await electronEntry() == nil)
    }

    /// The other side of the above: when the manifest read IS the answer, what it
    /// recorded is what the row rests on and stays.
    @Test func theManifestReadsOwnAnswerKeepsItsEntry() async throws {
        let domain = "https://cdn-answers.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 3.1.0
                files:
                  - url: Answers-3.1.0-arm64.zip
                    sha512: ANSWERSHA==
                    size: 1000
                path: Answers-3.1.0-arm64.zip
                sha512: ANSWERSHA==
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.answers"
        let result = await UpdateChecker(sources: [
            SwitchableSource(), ElectronManifestSource(session: fixtureSession()),
        ]).check(electronApp(bundleID: bundleID, domain: domain))

        #expect(result.remote?.shortVersion == "3.1.0")
        let entry = await RecipeHealth.shared.snapshot().first { $0.id == bundleID && $0.source == "Electron" }
        #expect(entry?.isHealthy == true)
    }

    @Test func aNon200ManifestRecordsAMiss() async throws {
        let domain = "https://cdn-404.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 404, body: nil, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.manifest404"
        let remote = try await ElectronManifestSource(session: fixtureSession()).latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain))
        #expect(remote == nil)

        let entry = try #require(await RecipeHealth.shared.snapshot().first { $0.id == bundleID })
        #expect(entry.isHealthy == false)
        #expect(entry.lastMissDetail == "manifest returned HTTP 404")
    }

    @Test func anUnparseableManifestBodyRecordsAMiss() async throws {
        let domain = "https://cdn-garbage.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(
                status: 200, body: "not a manifest at all", transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.manifestGarbage"
        let remote = try await ElectronManifestSource(session: fixtureSession()).latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain))
        #expect(remote == nil)

        let entry = try #require(await RecipeHealth.shared.snapshot().first { $0.id == bundleID })
        #expect(entry.isHealthy == false)
        #expect(entry.lastMissDetail == "manifest fetched but did not parse")
    }

    @Test func aTransportFailureOnTheManifestFetchDegradesInsteadOfThrowing() async throws {
        let domain = "https://cdn-transport-failure.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 0, body: nil, transportFailure: true),
        ]
        let bundleID = "com.duoupdater.test.electron.manifestTransportFailure"
        let remote = try await ElectronManifestSource(session: fixtureSession()).latestVersion(
            for: electronApp(bundleID: bundleID, domain: domain))
        #expect(remote == nil)

        let entry = try #require(await RecipeHealth.shared.snapshot().first { $0.id == bundleID })
        #expect(entry.isHealthy == false)
        #expect(entry.lastMissDetail?.hasPrefix("manifest fetch failed:") == true)
    }

    @Test func tingRetainsThePublishedQueryAndChecksumWhileRefreshingTheArchive() async throws {
        let domain = "https://static.frdic.com/pkg/ting_en"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/latest-mac.yml": .init(status: 200, body: """
                version: 26.11.2
                path: ting_en.zip?v=1796954212542
                sha512: K6eau1e5+xE9Skz5TEzcsR5ptmoNnUtNCVG2NAI4+iAWBFN2a3teGFnXcdmwEB7tZHD5/+CWjgDd/SS+yql+LA==
                """, transportFailure: false),
        ]
        let remote = try #require(await ElectronManifestSource(
            session: fixtureSession()).latestVersion(
                for: electronApp(bundleID: "com.eusoft.ting.en", domain: domain)))
        #expect(remote.vendorInstallerKind == .zip)
        #expect(remote.downloadURL?.absoluteString == "\(domain)/ting_en.zip?v=1796954212542&noCache=26.11.2")
        #expect(remote.expectedSHA512 == "K6eau1e5+xE9Skz5TEzcsR5ptmoNnUtNCVG2NAI4+iAWBFN2a3teGFnXcdmwEB7tZHD5/+CWjgDd/SS+yql+LA==")
    }

    @Test func aFilesEntryMissingItsChecksumWithholdsAllThreeFields() async throws {
        let domain = "https://cdn-missing-checksum.example.test"
        FixtureProtocol.requestedURLs = []
        FixtureProtocol.routes = [
            "\(domain)/arm64-mac.yml": .init(status: 200, body: """
                version: 6.0.0
                files:
                  - url: App-6.0.0-arm64.zip
                path: App-6.0.0-arm64.zip
                sha512: TOPSHA==
                """, transportFailure: false),
        ]
        let bundleID = "com.duoupdater.test.electron.missingChecksum"
        let remote = try #require(await ElectronManifestSource(
            session: fixtureSession()).latestVersion(
                for: electronApp(bundleID: bundleID, domain: domain, channel: "arm64")))
        #expect(remote.shortVersion == "6.0.0")
        #expect(remote.downloadURL == nil)
        #expect(remote.vendorInstallerKind == nil)
        #expect(remote.expectedSHA512 == nil)

        let entry = await RecipeHealth.shared.snapshot().first { $0.id == bundleID }
        #expect(entry?.isHealthy == true)
    }
}
