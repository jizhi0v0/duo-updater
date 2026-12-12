import Foundation

/// Resolves updates for apps that ship an electron-builder `app-update.yml`, by
/// reading the same `*-mac.yml` manifest the app's own updater reads.
///
/// This is the electron counterpart of `SparkleAppcastSource`, and it is a
/// *mechanism*. Most bundles supply the full base address. Alibaba Cloud Client
/// replaces its build-time base at runtime (see `AlibabaCloudClientFeed`).
///
/// **Placed last in `SourceStack`, after the vendor probe.** That is deliberate
/// and temporary. Eight of the nine Electron apps on the development machine
/// already have hand-written recipes whose install specs pick a particular asset
/// (an arm64 zip, a universal dmg), and jumping ahead of them would silently swap
/// the artifact those installs fetch. Sitting last, this source can only add
/// coverage where nothing else answers; a recipe is retired by *deleting it* once
/// this source has been shown to resolve that app correctly, one at a time, which
/// is the same order Bartender/ImageOptim/Vivaldi arrived at when their bundles
/// turned out to declare their own Sparkle feeds.
///
/// The generic provider requires a stated base address. `provider: github` and
/// `provider: s3` state no URL, and Termius is the reason guessing one is not
/// allowed — see `ElectronUpdateConfig.manifestURL`.
///
/// Runtime addresses still come from installed bundles. The hosted
/// `duo verify-install` job independently enumerates public configurations from
/// reviewed app audits (`AuditedUpdateFeeds` in DuoKit), resolves them through
/// `probeDiagnostic`, and inspects changed archives. That diagnostic inventory
/// never overrides this source's runtime routing.
public struct ElectronManifestSource: UpdateSource {
    public let name = Self.sourceName

    /// `name`, for a caller holding no instance — `supersede(for:)`'s.
    static let sourceName = "Electron"

    private let session: URLSession

    public init(session: URLSession = .updates) {
        self.session = session
    }

    /// This host's architecture for `ElectronManifest.artifact(forArch:)`.
    /// Hard-coded rather than read from the environment: DuoUpdater is arm64-only
    /// (`App/project.yml`, `ARCHS:
    /// arm64` — a product decision, not a build detail), so there is no Intel
    /// host to branch on.
    private static let hostArch = "arm64"

    public func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        await probeDiagnostic(for: app).remote
    }

    /// The same manifest read as `latestVersion`, with the reason for a miss
    /// retained for unattended verification. The interactive source stays
    /// best-effort; an audited feed that returns nil must not look like a
    /// successfully checked installer in the nightly job.
    public func probeDiagnostic(for app: InstalledApp) async -> ProbeOutcome {
        let started = Date()
        func outcome(
            remote: RemoteVersion? = nil, failure: ProbeFailure? = nil, httpStatus: Int? = nil
        ) -> ProbeOutcome {
            ProbeOutcome(
                recipeID: "electron:\(app.bundleID ?? "?"):\(app.releaseChannel.rawValue)",
                bundleID: app.bundleID ?? "?", channel: app.releaseChannel,
                remote: remote, failure: failure, httpStatus: httpStatus,
                elapsedMs: Int(Date().timeIntervalSince(started) * 1000))
        }
        guard let config = app.electronUpdate else {
            return outcome(failure: .notApplicable("the bundle states no Electron configuration"))
        }
        let runtimeFeed: AlibabaCloudClientFeed?
        if AlibabaCloudClientFeed.needsRuntimeURL(app, config: config) {
            runtimeFeed = await offCooperativePool { AlibabaCloudClientFeed.resolve(for: app) }
        } else {
            runtimeFeed = nil
        }
        guard let manifestURL = runtimeFeed?.url ?? config.manifestURL else {
            return outcome(failure: .notApplicable("the bundle states no fetchable Electron manifest"))
        }
        let healthID = Self.healthID(bundleID: app.bundleID, manifestURL: manifestURL)

        // Fetch the same address plus electron-updater's
        // `noCache` query, the only thing that gets past a CDN's edge copy — see
        // `ElectronUpdateConfig.manifestRequestURL` for the Kimi measurement.
        var request = URLRequest(url: ElectronUpdateConfig.noCacheURL(for: manifestURL))
        let headers = runtimeFeed?.headers ?? [:]
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.timeoutInterval = 15
        // Same reasoning as `SparkleAppcastSource`: a static manifest behind a CDN
        // that stamps a long max-age would otherwise stay "fresh" forever and the
        // app would go quietly blind to new releases. That covers OUR cache; the
        // query above covers the CDN's. With a new query on every fetch there is
        // never anything here to revalidate, so each check is a full body — a few
        // hundred bytes, the same cost the app's own updater pays. The session's
        // memory cache still stores each one-off response under a key nothing asks
        // for again; at that size against its cap (`updatesCacheCapacity`) it is noise.
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue("DuoUpdater/0.1", forHTTPHeaderField: "User-Agent")

        // Degrade rather than throw, which is where this parts company with
        // `SparkleAppcastSource`. A `SUFeedURL` is an address the app states and
        // expects to work, so a fault reaching it is worth surfacing. An
        // `app-update.yml` `url` is a build-time constant that vendors routinely
        // outgrow — Antigravity, BaiduNetdisk and OpenLens all point at addresses
        // that 404 today while their apps update fine by other means. Sitting
        // last in the stack, throwing would put an error row on apps whose real
        // state is "no coverage yet".
        //
        // Covers the TRANSPORT failure (timeout, DNS, TLS, connection refused —
        // anything `data(for:)` itself throws for) as well as the non-2xx status
        // handled just below. Only the status branch used to degrade: a plain
        // timeout reaching `manifestURL` propagated out of `latestVersion`
        // untouched and produced exactly the error row this paragraph says it
        // avoids — the two failure shapes read identically to a vendor (this
        // source could not reach their manifest) and must read identically here.
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.versionFeedData(
                for: request, label: "Electron \(app.name)")
        } catch {
            // `.notice`, not `.info`: `.info` from a third-party subsystem is
            // never written to disk (see `Log.swift`).
            Log.source.notice(
                "electron: \(app.bundleID ?? "?", privacy: .public) manifest fetch failed: \(error.localizedDescription, privacy: .public)")
            await RecipeHealth.shared.recordMiss(
                id: healthID, source: name,
                detail: "manifest fetch failed: \(error.localizedDescription)")
            return outcome(failure: .transport(
                urlErrorCode: (error as NSError).code, error.localizedDescription))
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // `RecipeHealth` gets told too — this source went unrepresented there
            // entirely (#195); a manifest address that has drifted onto a 404 is
            // exactly the standing miss the diagnostics sweep exists to surface.
            Log.source.notice(
                "electron: \(app.bundleID ?? "?", privacy: .public) manifest returned \(http.statusCode, privacy: .public)")
            await RecipeHealth.shared.recordMiss(
                id: healthID, source: name, detail: "manifest returned HTTP \(http.statusCode)")
            return outcome(failure: .httpStatus(http.statusCode), httpStatus: http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8),
              let manifest = ElectronManifest.parse(text) else {
            Log.source.notice(
                "electron: \(app.bundleID ?? "?", privacy: .public) manifest body did not parse")
            await RecipeHealth.shared.recordMiss(
                id: healthID, source: name, detail: "manifest fetched but did not parse")
            return outcome(
                failure: .versionPatternNoMatch(sampleBytes: data.count),
                httpStatus: (response as? HTTPURLResponse)?.statusCode)
        }
        // Read exactly the manifest this bundle names. electron-updater does not
        // choose macOS manifests by architecture: Provider returns `-mac` for
        // darwin, and MacUpdater selects an arm64 entry from THIS manifest's
        // `files:` list. An adjacent `arm64-mac.yml` is therefore another channel,
        // read only by a build whose own `app-update.yml` says `channel: arm64`.
        // Probing that sibling moved a `channel: latest` install across release
        // trains whenever the two happened to publish the same version (#204).
        //
        // And the bare address, without the cache token: that is what electron-updater
        // resolves artifacts against. A relative reference drops the base's query
        // anyway (RFC 3986 §5.2.2), so this is the clear spelling of that, not the
        // only thing keeping the token out of a download URL.
        let resolvedURL = manifestURL

        // MARKETING ONLY, and `version:` is the one string the manifest carries.
        // Leaving the build side nil is the point: an Electron bundle's
        // `CFBundleVersion` is whatever the packager felt like (Canva's is
        // `3601922.398772706` against a marketing `1.124.1`), so offering it as a
        // build to compare would invite exactly the cross-namespace read
        // `VersionComparator` refuses to make. Marketing-to-marketing is the only
        // comparison this manifest can support, and it is the one electron-updater
        // itself makes.
        //
        // The artifact is chosen by ARCHITECTURE, never by the manifest's
        // top-level `path` — see `ElectronManifest.artifact(forArch:)` and the
        // ChatWise case that made it necessary. A nil artifact means "we can
        // detect this release but cannot install it", which is an honest row.
        var file = manifest.artifact(forArch: runtimeFeed?.architecture ?? Self.hostArch)

        // The three install fields below (`downloadURL` / `vendorInstallerKind` /
        // `expectedSHA512`) are meant to move together — all present or all nil —
        // so a download can never be offered without the checksum and kind that
        // gate it. That claim used to be stated but not enforced: each field was
        // derived independently from `file`, which does not actually guarantee
        // it (flagged in #201's review). Two ways they can drift apart:
        //
        // - VERIFIED, and the reachable one: a `files:` entry can name a `url:`
        //   with no `sha512:` line under it, which leaves `expectedSHA512` nil
        //   while `downloadURL`/`vendorInstallerKind` still resolve —
        //   `VendorInstaller`'s `if let expected` then silently skips the
        //   integrity check it would otherwise run. See
        //   `aFilesEntryMissingItsChecksumWithholdsAllThreeFields` for a fixture
        //   that reaches this through the real code path.
        // - DEFENSIVE, not currently reachable: in principle `URL(string:
        //   relativeTo:)` failing on `file.url` would leave `downloadURL` nil
        //   while `vendorInstallerKind` still resolves from the raw string's
        //   extension — `VendorInstaller` then throws `noDownloadURL` for a row
        //   `UpdatePolicy` read as installable. Checked anyway: this Foundation's
        //   URL parser turned out to be far more lenient than that reasoning
        //   assumed (percent-encodes spaces, NUL bytes, even most malformed
        //   percent sequences on this toolchain — only an EMPTY string reliably
        //   returns nil, and `artifact(forArch:)`'s own guards already keep an
        //   empty string from ever becoming the chosen `file.url`). Kept as a
        //   guard against relying on URL-parser leniency as a contract rather
        //   than an observation, not because it is known to fire today.
        //
        // Either half-complete combination reads as "installable" to
        // `UpdatePolicy` and then fails downstream, so both preconditions are
        // checked up front and `file` itself withheld as "detection-only, not an
        // error", rather than let three independently-derived optionals drift
        // apart below.
        let resolvedDownloadURL = file.flatMap {
            URL(string: $0.url, relativeTo: resolvedURL.deletingLastPathComponent())?.absoluteURL
        }.map { url in
            if app.bundleID == com_eusoft_ting_en.bundleID {
                return com_eusoft_ting_en.archiveURL(url, version: manifest.version)
            }
            return app.bundleID == cn_apifox_app.bundleID ? cn_apifox_app.secureAssetURL(url) : url
        }
        if let candidate = file, resolvedDownloadURL == nil || candidate.sha512 == nil {
            Log.source.notice(
                "electron: \(app.bundleID ?? "?", privacy: .public) chosen artifact is missing a URL that resolves or a checksum — withholding install fields rather than offer a half-verified download")
            file = nil
        }

        // The manifest resolved to a real version either way — that is what
        // `RecipeHealth` tracks. Withholding the artifact above is a safety
        // decision about the artifact record, not a sign the recipe (the manifest
        // read) is broken, so it does not affect the health verdict — same reasoning
        // `GitHubReleasesSource` gives its own `archIncompatible` rows no miss.
        await RecipeHealth.shared.recordSuccess(id: healthID, source: name)
        // #300: `manifest.releaseDate` is electron-builder's own `releaseDate`
        // field (normally a full ISO8601 timestamp), routed through the same
        // day/minute split every other source uses rather than the old
        // `ReleaseDate.parse`, which had no honest place to put a bare
        // calendar day and so silently dropped one.
        let fields = ReleaseDate.publishedFields(from: manifest.releaseDate)
        return outcome(remote: RemoteVersion(
            shortVersion: manifest.version,
            version: nil,
            downloadURL: file == nil ? nil : resolvedDownloadURL,
            downloadSize: file?.size,
            sourceName: name,
            vendorInstallerKind: Self.kind(of: file?.url),
            expectedSHA512: file?.sha512.map(Self.base64Checksum),
            downloadHeaders: headers,
            publishedAt: fields.publishedAt,
            vendorDay: fields.vendorDay), httpStatus: (response as? HTTPURLResponse)?.statusCode)
    }

    /// Alibaba's updater writes SHA-512 as 128 hex digits. All install and stash
    /// callers compare against base64, the usual electron-builder representation.
    static func base64Checksum(_ checksum: String) -> String {
        guard checksum.count == 128, checksum.allSatisfy(\.isHexDigit) else { return checksum }
        var bytes = Data()
        var index = checksum.startIndex
        while index != checksum.endIndex {
            let end = checksum.index(index, offsetBy: 2)
            guard let byte = UInt8(checksum[index..<end], radix: 16) else { return checksum }
            bytes.append(byte)
            index = end
        }
        return bytes.base64EncodedString()
    }

    /// A bundle id when the scanner found one, the manifest address otherwise
    /// (mirrors the `?` this source already logs) — either way a stable key
    /// `RecipeHealth`'s diagnostics can list this manifest under.
    static func healthID(bundleID: String?, manifestURL: URL) -> String {
        bundleID ?? manifestURL.absoluteString
    }

    /// An earlier source in the stack answered for `app`, so this read of its
    /// manifest is not what the row rests on: drop whatever `RecipeHealth` holds
    /// for it.
    ///
    /// Sitting last, this source runs for an app only on a round where every
    /// earlier source missed or threw. A bundle whose `app-update.yml` names a
    /// dead address (Antigravity's and OpenLens's both 404 while their vendor
    /// probe and GitHub rule answer) records a miss on that round, and the next
    /// round, where the earlier source answers again, never reaches this source,
    /// so nothing could clear it: the diagnostics panel flagged a manifest the
    /// app does not depend on until the process exited. Forgetting the entry
    /// rather than recording a success, because this read did not succeed; it
    /// was not needed.
    static func supersede(for app: InstalledApp) async {
        guard let manifestURL = app.electronUpdate?.manifestURL else { return }
        await RecipeHealth.shared.forget(
            id: healthID(bundleID: app.bundleID, manifestURL: manifestURL), source: sourceName)
    }

    /// The archive kind, from the chosen artifact's own extension.
    /// electron-builder publishes `.zip` as the primary macOS artifact
    /// (Squirrel.Mac requires it), with a `.dmg` beside it for humans.
    static func kind(of path: String?) -> VendorInstallerKind? {
        // The manifest can name a relative URL such as ting_en.zip?v=1796954212542.
        guard let path, let url = URL(string: path) else { return nil }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "dmg": return .dmg
        case "pkg": return .pkg
        default: return nil
        }
    }
}
