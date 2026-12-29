import Foundation
import Synchronization

/// Only the two UU endpoints have synthetic HTTP responses. Package contents
/// come from inert pkgbuild fixtures in the signed acceptance bundle.
public final class UUFixture: URLProtocol, @unchecked Sendable {
    private struct State: Sendable {
        var version = "4.52.1"
        var key = "key2"
        var offset = 0
        var refusal: Int?
        var publicRefusal: Int?
        var probeFailure = false
        var payload = "4.52.1"
        var requests: [URL] = []
        var opened: [URL] = []
    }
    private static let state = Mutex(State())
    private static let entry = com_netease_uuremote.set.probes[0].url
    private static let deadline = Int(Date().timeIntervalSince1970) + 7200
    private static func link(_ version: String, key: String = "key2", offset: Int = 0) -> String {
        "https://a56.gdl.netease.com/uuyc_\(version)_nochannel.pkg?key1=fixture&\(key)=\(String(deadline + offset, radix: 16))&n=uuyc_\(version).pkg"
    }

    static var downloadConfig: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UUFixture.self]
        return config
    }

    override public class func canInit(with request: URLRequest) -> Bool { true }
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override public func stopLoading() {}
    override public func startLoading() {
        guard let url = request.url else { return }
        let plan = Self.state.withLock { state in
            state.requests.append(url)
            return state
        }
        var headers: [String: String] = [:]
        var code = 400
        var data = Data()
        if url == Self.entry, request.value(forHTTPHeaderField: "User-Agent") != Downloader.userAgent {
            if plan.probeFailure {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            code = 302
            headers["Location"] = Self.link(plan.version, key: plan.key, offset: plan.offset)
        } else if url.host == "a56.gdl.netease.com", let refusal = plan.refusal {
            code = refusal
        } else if url == Self.entry, let refusal = plan.publicRefusal {
            code = refusal
        } else if url == Self.entry || url.host == "a56.gdl.netease.com",
                  let file = Bundle.main.url(forResource: "UU-" + plan.payload, withExtension: "pkg"),
                  let bytes = try? Data(contentsOf: file) {
            code = 200
            headers["Content-Disposition"] = "attachment; filename=Fixture.pkg"
            data = bytes
        }
        headers["Content-Length"] = String(data.count)
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    private struct Failure: Error, CustomStringConvertible { let description: String }
    private static func check(_ ok: Bool, _ detail: String) throws {
        if !ok { throw Failure(description: detail) }
    }

    public static func source(_ version: String) -> VendorProbeSource {
        state.withLock { $0 = State(version: version) }
        return VendorProbeSource(recipes: com_netease_uuremote.set.probes, resolvesInstallRedirects: false)
    }
    private static func app(build: String = "644") -> InstalledApp {
        InstalledApp(name: "UUAcceptance", bundleID: "com.netease.uuremote", shortVersion: "4.52.0",
                     buildVersion: build, path: URL(fileURLWithPath: "/Applications/UUAcceptance.app"),
                     isMASApp: false, sparkleFeedURL: nil)
    }

    public static func selected(_ row: UpdateResult) -> Bool {
        row.hasUpdate && row.remote?.shortVersion == "4.52.1" && row.remote?.downloadURL == entry
            && row.vendorPackageBinding()?.url?.absoluteString == link("4.52.1")
    }

    public static func checkSelection() async throws {
        let original = await UpdateChecker(sources: [source("4.52.1")]).check(app())
        let checker = UpdateChecker(sources: [source("4.52.0")])
        state.withLock { $0.offset = 3600 }
        let ordinary = await checker.check(app())
        let manual = await checker.checkingInstall(of: original).check(app())
        let automatic = await AutomaticInstall.$active.withValue(true) {
            await checker.checkingInstall(of: original).check(app())
        }
        try check(selected(manual) && PreInstallGate.decision(offered: original, confirmed: manual) == .proceed,
                  "manual release lost")
        for row in [ordinary, automatic] {
            try check(PreInstallGate.decision(offered: original, confirmed: row) == .answerRegressed,
                      "background check inherited old package")
        }
        guard let fresh = ordinary.remote, let previous = original.remote else { throw Failure(description: "probe") }
        let end = Date(timeIntervalSince1970: Double(deadline))
        guard let expired = original.vendorPackageBinding(now: end) else {
            throw Failure(description: "expired link lost payload gate")
        }
        try check(original.vendorPackageBinding(now: end.addingTimeInterval(-1))?.url != nil
                  && expired.url == nil && expired.identity == .init(bundleID: "com.netease.uuremote",
                                                                    marketing: "4.52.1", build: previous.version)
                  && ordinary.vendorPackageBinding(now: end)?.url != nil
                  && VendorPackageOffer.select(for: app(), offered: original, fresh: fresh, now: end) == fresh,
                  "expiry boundary")
        let changed = app(build: "645")
        let carried = original.carriedForward(onto: changed, remote: previous, status: original.status, proven: nil)
        let retry = await checker.checkingInstall(of: carried).check(changed)
        try check(carried.hasUpdate && carried.vendorPackageBinding() == nil && !retry.hasUpdate, "rebound build")
        var brew = original
        brew.homebrewSourceIdentifier = "uuremote"
        try check(VendorPackageOffer.select(for: app(), offered: brew, fresh: fresh) == fresh, "managed owner")
        state.withLock { $0.key = "changed" }
        let unbound = await checker.checkingInstall(of: original).check(app())
        try check(unbound.remote?.shortVersion == "4.52.0" && unbound.vendorPackageBinding() == nil
                  && PreInstallGate.decision(offered: original, confirmed: unbound) == .answerRegressed,
                  "unbound recheck authorized old link")
        state.withLock { $0.probeFailure = true }
        let failed = await checker.checkingInstall(of: original).check(app())
        try check(!failed.hasUpdate && failed.remote == nil
                  && PreInstallGate.decision(offered: original, confirmed: failed) != .proceed,
                  "failed probe authorized old link")
        let newer = await UpdateChecker(sources: [source("4.53.0")]).checkingInstall(of: original).check(app())
        try check(newer.remote?.shortVersion == "4.53.0", "newer release displaced")
    }

    public static func checkDiagnostic() async throws {
        let probe = source("4.52.1")
        for key in ["key2", "changed"] {
            state.withLock { $0.key = key }
            let answer = await probe.probeDiagnostic(com_netease_uuremote.set.probes[0])
            try check(answer.remote?.shortVersion == "4.52.1" && answer.bodySample == nil
                      && answer.warnings == (key == "key2" ? [] : [.packageLinkUnavailable]), "diagnostic drift")
            let live = await UpdateChecker(sources: [probe]).check(app())
            try check(live.remote?.downloadURL == entry && selected(live) == (key == "key2"), "public fallback")
        }
    }

    static func installer() -> PackageInstaller {
        PackageInstaller(opener: { url in state.withLock { $0.opened.append(url) } },
                         packageGate: { _, _ in }) // unsigned fixture, real payload gate remains
    }

    static var cache: URL { DuoStateDirectory.base.appendingPathComponent("ManualPackage") }

    // The manual URL lacks n. Its exact build must match the downloaded payload.
    private static func writeCache(_ url: String, build: Int) throws {
        func field(_ data: Data) -> Data {
            var n = data.count
            var prefix = Data()
            while n >= 128 {
                prefix.append(UInt8(n & 127) | 128)
                n >>= 7
            }
            prefix.append(UInt8(n))
            return prefix + data
        }
        func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let record = Data("""
        {"source":"manualUpdate","response":{"code":0,"data":{"version_name":"4.52.1",
        "version_code":\(build),"update_type":"UpdateManual","url":"\(url)"}}}
        """.utf8)
        let bytes = Data([0]) + field(Data("downloaded_package_manualUpdate".utf8)) + field(field(record))
        try (number(UInt32(bytes.count)) + bytes).write(to: cache)
        try number(RemoteZipEntry.crc32(bytes)).write(to: cache.appendingPathExtension("crc"))
    }

    public static func checkPackages() async throws {
        let row = await UpdateChecker(sources: [source("4.52.1")]).check(app())
        let signed = URL(string: link("4.52.1"))!
        guard var remote = row.remote, let offer = remote.packageOffer else { throw Failure(description: "missing link") }
        let old = URL(string: link("4.52.1", offset: -10800))!
        guard let linkAtSelection = com_netease_uuremote.packageLink(old, version: "4.52.1",
                now: Date(timeIntervalSince1970: Double(deadline - 10801))) else { throw Failure(description: "old link") }
        remote.packageOffer = VendorPackageOffer(link: linkAtSelection, origin: offer.origin)
        let queued = row.carriedForward(onto: row.app, remote: remote, status: row.status, proven: nil)
        for (candidate, refusal, payload, expected) in [
            (row, nil as Int?, "4.52.1", [signed]), (row, 403, "4.52.1", [signed, entry]),
            (row, 404, "4.52.0", [signed, entry]), (row, nil, "4.52.0", [signed]),
            (queued, nil, "4.52.1", [entry]), (queued, nil, "4.52.0", [entry]),
            (queued, nil, "wrong-bundle", [entry]), (queued, nil, "no-build", [entry])
        ] {
            state.withLock { $0 = State(refusal: refusal, payload: payload) }
            do {
                let result = try await InstallCoordinator(runningProcesses: { [] }).perform(
                    candidate, route: .installer, installedPopulation: [row.app],
                    digestOnlyAllowed: false, progress: { _ in })
                guard let file = result.stagedPackageURL else { throw Failure(description: "missing package") }
                let fingerprint = try PackageInstaller.contentFingerprint(of: file)
                let removed = PackageInstaller.discardWorkDirectory(containing: file)
                try check(removed && payload == "4.52.1" && !result.applied
                          && result.stagedPackageFingerprint == fingerprint && state.withLock { $0.opened == [file] },
                          "wrong package handoff")
            } catch PackageInstaller.PackageError.packagePayloadIdentityMismatch {
                try check(payload != "4.52.1" && state.withLock { $0.opened.isEmpty }, "unexpected payload refusal")
            }
            try check(state.withLock { $0.requests == expected }, "unexpected acquisition sequence")
        }
        state.withLock { $0 = State(refusal: 410, publicRefusal: 404) }
        do {
            _ = try await InstallCoordinator(runningProcesses: { [] }).perform(
                row, route: .installer, installedPopulation: [row.app], digestOnlyAllowed: false, progress: { _ in })
            throw Failure(description: "second refusal ignored")
        } catch Downloader.DownloadError.httpStatus(404) {}
        try check(state.withLock { $0.requests == [signed, entry] && $0.opened.isEmpty }, "retry after refusal")
        let manual = String(link("4.52.1").prefix { $0 != "&" }) + "&key2=" + String(deadline, radix: 16)
        let cached = URL(string: manual)!
        for (build, expected) in [(647, [cached, signed]), (646, [cached])] {
            try writeCache(manual, build: build)
            state.withLock { $0 = State() }
            let result = try await InstallCoordinator(runningProcesses: { [] }).perform(
                row, route: .installer, installedPopulation: [row.app], digestOnlyAllowed: false, progress: { _ in })
            guard let staged = result.stagedPackageURL else { throw Failure(description: "missing package") }
            try check(PackageInstaller.discardWorkDirectory(containing: staged), "fallback cleanup")
            try check(state.withLock { $0.requests == expected && $0.opened == [staged] }, "cached build selection")
            try FileManager.default.removeItem(at: cache)
            try FileManager.default.removeItem(at: cache.appendingPathExtension("crc"))
        }
    }
}
