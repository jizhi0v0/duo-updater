import Foundation
import Testing
@testable import DuoUpdaterCore

struct UURemotePackageCacheTests {
    private let key = "downloaded_package_manualUpdate"
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let packageURL =
        "https://a56.gdl.netease.com/uuyc_4.48.0_nochannel.pkg?key1=fixture&key2=7fffffff"

    private struct Probe: UpdateSource {
        let name = VendorProbeSource.sourceName
        let remote: RemoteVersion
        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? { remote }
    }

    private func release(_ version: String, app: InstalledApp = UURemotePackageCacheTests.installed()) throws -> RemoteVersion {
        let recipe = try #require(com_netease_uuremote.set.probes.first)
        let link = packageURL.replacingOccurrences(of: "4.48.0", with: version) + "&n=uuyc_\(version).pkg"
        var remote = VendorProbeSource.makeRemoteVersion(
            recipe: recipe, version: version, install: recipe.install,
            plan: (recipe.url, nil), resolvedDownload: URL(string: link))
        let parsed = try #require(com_netease_uuremote.packageLink(URL(string: link), version: version))
        remote.packageOffer = .init(link: parsed, origin: .init(app))
        return remote
    }

    @Test func manualRecheckKeepsTheSignedPackageWhenTheRolloutRegresses() async throws {
        let app = Self.installed()
        let original = try release("4.48.0")
        let offered = await UpdateChecker(sources: [Probe(remote: original)]).check(app)
        let checker = UpdateChecker(sources: [Probe(remote: try release("4.47.0"))])
        let ordinary = await checker.check(app)
        #expect(PreInstallGate.decision(offered: offered, confirmed: ordinary) == .answerRegressed)
        let recheck = await checker.checkingInstall(of: offered).check([app], freshening: true)
        let confirmed = try #require(recheck.first)
        #expect(PreInstallGate.decision(offered: offered, confirmed: confirmed) == .proceed)
        #expect(confirmed.remote?.shortVersion == "4.48.0")
        #expect(confirmed.remote?.downloadURL == Self.vendor().downloadURL)
        let binding = try #require(confirmed.vendorPackageBinding())
        #expect(binding.url?.absoluteString == packageURL + "&n=uuyc_4.48.0.pkg")
        #expect(binding.identity.version == VersionSide(marketing: "4.48.0", build: nil))
        let automatic = await AutomaticInstall.$active.withValue(true) {
            await checker.checkingInstall(of: offered).check(app)
        }
        #expect(PreInstallGate.decision(offered: offered, confirmed: automatic) == .answerRegressed)
    }

    @Test func republishingAnOfferDoesNotRebindItToANewInstalledBuild() async throws {
        let original = try release("4.48.0")
        let offered = await UpdateChecker(sources: [Probe(remote: original)]).check(Self.installed())
        let changed = Self.installed(build: "632")
        let checker = UpdateChecker(sources: [Probe(remote: try release("4.47.0", app: changed))])
        let first = await checker.checkingInstall(of: offered).check(changed)
        #expect(PreInstallGate.decision(offered: offered, confirmed: first) == .answerRegressed)
        let row = first.carriedForward(
            onto: changed, remote: original, status: UpdateChecker.evaluate(installed: changed, remote: original),
            proven: nil)
        #expect(row.hasUpdate)
        #expect(row.vendorPackageBinding() == nil)
        let retry = await checker.checkingInstall(of: row).check(changed)
        #expect(PreInstallGate.decision(offered: row, confirmed: retry) == .answerRegressed)
    }

    @Test func rolloutLinkFollowsItsOwnDeadlineAcrossScanIntervals() throws {
        let app = Self.installed()
        let expiry = now.addingTimeInterval(7200)
        let hex = String(Int(expiry.timeIntervalSince1970), radix: 16)
        let raw = packageURL.replacingOccurrences(of: "7fffffff", with: hex) + "&n=uuyc_4.48.0.pkg"
        let url = try #require(URL(string: raw))
        let link = try #require(com_netease_uuremote.packageLink(url, version: "4.48.0", now: now))
        let mismatch = URL(string: raw.replacingOccurrences(of: "n=uuyc_4.48.0", with: "n=uuyc_4.47.0"))
        #expect(com_netease_uuremote.packageLink(mismatch, version: "4.48.0", now: now) == nil)
        #expect(link.expiryKey == "key2")
        #expect(link.expires == expiry)
        #expect(com_netease_uuremote.packageLink(url, version: "4.48.0", now: expiry) == nil)
        var remote = try release("4.48.0")
        remote.packageOffer = .init(link: link, origin: .init(app))
        let row = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "4.48.0"))
        let fresh = try release("4.47.0")
        let later = now.addingTimeInterval(3600)
        #expect(VendorPackageOffer.select(for: app, offered: row, fresh: fresh, now: later) == remote)
        #expect(row.vendorPackageBinding(now: later)?.url == url)
        #expect(VendorPackageOffer.select(for: app, offered: row, fresh: fresh, now: expiry) == fresh)
        #expect(row.vendorPackageBinding(now: expiry)?.url == nil)
        #expect(row.vendorPackageBinding(now: expiry)?.identity.version.marketing == "4.48.0")
        let newer = try release("4.49.0")
        #expect(VendorPackageOffer.select(for: app, offered: row, fresh: newer, now: now) == newer)
        let unbound = Self.vendor(version: "4.47.0")
        #expect(VendorPackageOffer.select(for: app, offered: row, fresh: unbound, now: now) == unbound)
    }

    @Test(arguments: ["key2=7fffffff", "newKey=7fffffff", "key2=7fffffff&key2=ffffffff",
                      "key2=not-a-ts", "key2=00000001"])
    func redirectDriftWarnsWithoutBreakingDetectionOrExposingTheQuery(query: String) async throws {
        let raw = packageURL.replacingOccurrences(of: "key2=7fffffff", with: query) + "&n=uuyc_4.48.0.pkg"
        let response = HTTPDownloadLoopbackServer.Response(status: 302, headers: ["Location": raw])
        let server = try HTTPDownloadLoopbackServer([response, response])
        defer { server.stop() }
        let uu = try #require(com_netease_uuremote.set.probes.first)
        let recipe = VendorProbeRecipe(
            bundleID: uu.bundleID, url: server.url, mode: uu.mode, versionPattern: uu.versionPattern,
            install: uu.install, followRedirects: false)
        let source = VendorProbeSource(recipes: [recipe], resolvesInstallRedirects: false)
        let diagnostic = await source.probeDiagnostic(recipe)
        let live = try #require(await source.probeDiagnostic(for: Self.installed()))
        let valid = query == "key2=7fffffff"
        #expect(diagnostic.remote?.shortVersion == "4.48.0")
        #expect(diagnostic.bodySample == nil)
        #expect(diagnostic.warnings == (valid ? [] : [.packageLinkUnavailable]))
        #expect(live.remote?.downloadURL == uu.url)
        #expect(live.remote?.packageOffer?.link.url.absoluteString == (valid ? raw : nil))
    }

    @Test func linkDriftIsVisibleEvenWhenInstallerHeadIsTransient() async throws {
        let raw = packageURL.replacingOccurrences(of: "key2=", with: "changed=") + "&n=uuyc_4.48.0.pkg"
        let server = try HTTPDownloadLoopbackServer([
            .init(status: 302, headers: ["Location": raw]),
            .init(status: 503, headers: ["Retry-After": "3000"])
        ])
        defer { server.stop() }
        let uu = try #require(com_netease_uuremote.set.probes.first)
        let recipe = VendorProbeRecipe(
            bundleID: uu.bundleID, url: server.url, mode: uu.mode, versionPattern: uu.versionPattern,
            install: VendorInstallSpec(urlSource: .redirect(server.url), kind: .pkg), followRedirects: false)
        let outcome = await HTTPRetryAfter.$cooldowns.withValue(HTTPRetryAfter.CooldownStore()) {
            await VendorProbeSource().probeDiagnostic(recipe)
        }
        #expect(outcome.remote?.shortVersion == "4.48.0")
        #expect(outcome.remote?.vendorInstallerKind == nil)
        #expect(outcome.warnings.contains(.installURLTransient(status: 503)))
        #expect(outcome.warnings.contains(.packageLinkUnavailable))
        #expect(outcome.bodySample == nil)
    }

    @Test func cacheOnlySuppliesThePublicProbeRelease() throws {
        let snapshot = cache([("downloaded_package_forceUpdate", response(code: 1151)), (key, response())])
        let candidate = try #require(try preferred(snapshot))
        #expect(candidate.url == URL(string: packageURL))
        #expect(candidate.identity == .init(bundleID: "com.netease.uuremote", marketing: "4.48.0", build: "632"))
        #expect(try preferred(snapshot, remote: Self.vendor(version: "4.49.0")) == nil)
        #expect(try preferred(snapshot, remote: Self.vendor(version: "4.47.0")) == nil)
        #expect(try preferred(snapshot, remote: nil) == nil)
        #expect(try preferred() == nil)
    }

    @Test func onlyVendorPackageRouteCanUseTheCache() throws {
        let snapshot = cache([(key, response())])
        #expect(try preferred(snapshot, app: Self.installed(bundleID: "com.example.other")) == nil)
        #expect(try preferred(snapshot, app: Self.installed(isMASApp: true)) == nil)
        #expect(try preferred(snapshot, remote: Self.vendor(source: "Homebrew")) == nil)
        #expect(try preferred(snapshot, remote: Self.vendor(kind: nil)) == nil)
    }

    @Test func anOverwrittenOrDeletedOfferDoesNotSurvive() throws {
        #expect(try preferred(cache([(key, response()), (key, response(code: 1151))])) == nil)
        #expect(try preferred(cache([(key, response()), (key, nil)])) == nil)
        #expect(try preferred(cache([("green_tip", response())])) == nil)
    }

    @Test func refusesInvalidSnapshotsAndExpiredOrDifferentPackages() throws {
        let snapshot = cache([(key, response())])
        #expect(try preferred((snapshot.file, Data(repeating: 0, count: 4))) == nil)
        #expect(try preferred((Data(snapshot.file.dropLast()), snapshot.checksum)) == nil)
        #expect(try preferred(snapshot, now: Date(timeIntervalSince1970: 2_147_483_647)) == nil)
        #expect(try preferred(snapshot, app: Self.installed(build: "632")) == nil)
        #expect(try preferred(cache([(key,
            response(url: packageURL.replacingOccurrences(of: "4.48.0", with: "4.47.0")))])) == nil)
        #expect(try preferred(cache([(key,
            response(url: packageURL.replacingOccurrences(of: "a56.gdl.netease.com", with: "example.com")))])) == nil)
    }

    private static func installed(bundleID: String = "com.netease.uuremote",
                                  build: String = "631", isMASApp: Bool = false) -> InstalledApp {
        InstalledApp(name: "UU Remote", bundleID: bundleID, shortVersion: "4.47.0", buildVersion: build,
                     path: URL(fileURLWithPath: "/Applications/UURemote.app"),
                     isMASApp: isMASApp, sparkleFeedURL: nil)
    }

    private static func vendor(version: String = "4.48.0", source: String = VendorProbeSource.sourceName,
                               kind: VendorInstallerKind? = .pkg) -> RemoteVersion {
        RemoteVersion(shortVersion: version, version: nil,
                      downloadURL: URL(string: "https://api.nrd.nie.163.com/api/v1/release/dl/4?channel=gwqd"),
                      sourceName: source, requiresManualInstaller: true, vendorInstallerKind: kind)
    }

    private func preferred(_ snapshot: (file: Data, checksum: Data)? = nil,
                           app: InstalledApp? = nil, remote: RemoteVersion? = UURemotePackageCacheTests.vendor(),
                           now: Date? = nil) throws -> (url: URL, identity: PackageInstaller.PayloadIdentity)? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("HomeTopUpdatePackage")
        if let snapshot {
            try snapshot.file.write(to: file)
            try snapshot.checksum.write(to: file.appendingPathExtension("crc"))
        }
        return UURemotePackageCache(cache: file).preferredPackage(
            for: app ?? Self.installed(), remote: remote, now: now ?? self.now)
    }

    private func response(code: Int = 0, url: String? = nil) -> Data {
        Data("""
        {"source":"manualUpdate","response":{"code":\(code),"data":{
          "version_name":"4.48.0","version_code":632,"update_type":"UpdateManual","url":"\(url ?? packageURL)"
        }}}
        """.utf8)
    }

    private func cache(_ entries: [(String, Data?)]) -> (file: Data, checksum: Data) {
        var payload = Data([0]) // MMKV's reserved initial varint.
        for (key, value) in entries {
            payload.append(field(Data(key.utf8)))
            payload.append(field(value.map(field) ?? Data()))
        }
        return (littleEndian(UInt32(payload.count)) + payload, littleEndian(RemoteZipEntry.crc32(payload)))
    }

    private func field(_ value: Data) -> Data {
        var length = value.count
        var prefix = Data()
        while length >= 128 {
            prefix.append(UInt8(length & 0x7f) | 0x80)
            length >>= 7
        }
        prefix.append(UInt8(length))
        return prefix + value
    }

    private func littleEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
