import Foundation
import DuoUpdaterCore

// `duo verify`'s sweep of `SparkleFeedCatalog` — the addresses we hand out for
// apps whose own bundle does not give us a usable one — and of the feeds a
// `ChannelBinding` swaps in per channel (`ChannelBinding.feedVerificationCases`).
// Those are hard-coded in their channel files for the same reason a fill-in
// is: the bundle does not state them, so nothing else would notice them move.
//
// Why it is a registry at all (#324). The other four sweeps check recipes: a
// pattern that has to keep matching a page. This one checks an ADDRESS, and an
// address that has stopped working looks like nothing. `SparkleAppcastSource`
// answers a feed with nothing left to offer — one that parsed no items, or
// whose every item the channel/OS/architecture filters removed — with nil; a
// transport failure or a non-2xx status is thrown, not returned as nil. (A
// head item that names no marketing version is neither: it still resolves,
// on its build, and this sweep reports it as a warning of its own.) A nil from one source does
// not by itself read as "up to date": `UpdateChecker` tries the next source,
// and only lands on `.unknown` once nothing else answers either — a
// `RowActionState` case of its own (`.noSourceCovers`), never `.upToDate`.
// For an app whose bundle points at nothing but this address, that is
// exactly what happens, and it is the failure the superseding entry was
// added to fix, one address further along: not the row lying, but the row
// having nothing to say. The table's two halves fail that way for different
// reasons:
//
//   - a fill-in address is one the bundle never states, so if it moves there is
//     no second source of truth to fall back on;
//   - a superseding address overrides one the bundle DOES state, so it keeps
//     asserting our reading of a vendor's infrastructure over theirs until
//     somebody checks that the reading still holds.
//
// Split into a network half (`probe`/`read`) and a pure decision half
// (`classifyFeed`), the same split `AppStoreVerify` uses, so every judgement
// here can be exercised offline against fixtures.
//
// Never downloads an enclosure. The head item's download URL is checked for
// shape, and then asked whether it is still SERVED with one `Range: bytes=0-0`
// GET that reads at most `SparkleAppcastSource.enclosureReadCap` bytes and
// stops — some servers ignore the range and start sending the whole file. Its
// verdicts are the vendor sweep's own (`installURLNotFound` for a refusal, the
// non-actionable `installURLTransient` for 5xx/408/429 or no answer), so
// `Baseline` and `Reconcile` age and file them the way they already do there.
extension Verify {

    /// What `--feed` sweeps and what `Baseline` keeps for it: the catalog's
    /// entries, then every channel feed. One list, so the sweep and the prune
    /// cannot disagree about which ids exist.
    static var feedCases: [SparkleFeedCatalog.VerificationCase] {
        SparkleFeedCatalog.verificationCases + ChannelBinding.feedVerificationCases
    }

    static func sweepFeeds(
        _ cases: [SparkleFeedCatalog.VerificationCase], options: VerifyOptions
    ) async -> [Finding] {
        guard !cases.isEmpty else { return [] }
        let source = SparkleAppcastSource()

        // Sequential with the same inter-request delay every other sweep uses,
        // applied the same way the other flat loops do (the App Store batch
        // sweep, the GitHub-rule sweep): between successive top-level items,
        // not inside one item's own requests. The channel feeds come in pairs on
        // one host (a stable and a beta address), which is what the delay is for;
        // a list this small has no parallelism worth having either.
        //
        // It does NOT cover a superseding entry's own live→declared pair
        // (`probe` below): that reads the same host twice back to back with
        // nothing in between. Today, every `perHostDelay` call site
        // (`AppStoreVerify`, `sweepGitHub` and the shared `byHost` helper in
        // `Verify.swift`, `ChangelogLinkSweep`) throttles only between
        // top-level items — none of them reaches inside one item to space
        // out its own requests. `sweepVendor`'s version read and install-URL
        // check (`VendorProbeSource.probeOutcome`'s `checkInstallURL`) are
        // the same shape, request the same host back to back, and are just
        // as unpaced. Giving this sweep its own intra-entry pacing would
        // make it the one sweep that polices something every other sweep
        // leaves alone, for a table that currently has exactly one entry the
        // gap could apply to. If that ever needs closing, it is a decision
        // for every sweep with an intra-item request pair, not a special
        // case here — see issue #432.
        var findings: [Finding] = []
        for (index, entry) in cases.enumerated() {
            if index > 0 {
                try? await Task.sleep(
                    for: options.perHostDelay + .milliseconds(Int.random(in: 0...100)))
            }
            // Requests, not probes: a retried entry has cost the endpoint every
            // one of them, and `Finding.attempts` is documented as the number
            // that cannot understate what the sweep spent. Carried forward from
            // each probe rather than multiplied out, because a probe that gave
            // up after an unreachable live read spent one request, not two.
            var attempt = 0
            var finding = await probe(entry, source: source, requestsAlready: 0)
            while attempt < options.infraRetries, finding.status == .infra {
                attempt += 1
                try? await Task.sleep(for: .seconds(attempt))
                finding = await probe(
                    entry, source: source, requestsAlready: finding.attempts)
            }
            findings.append(finding)
        }
        return findings
    }

    /// The network half: read the address the catalog hands out, plus — for a
    /// superseding entry with an HTTPS predecessor — the address it overrides, and hand both to
    /// `classifyFeed`. Decides nothing itself.
    private static func probe(
        _ entry: SparkleFeedCatalog.VerificationCase, source: SparkleAppcastSource,
        requestsAlready: Int
    ) async -> Finding {
        let started = Date()
        let live = await read(
            entry.feed, bundleID: entry.bundleID, resolution: entry.resolution, source: source)
        // For a version-lag replacement, the second request is
        // what makes the entry's own expiry condition mechanical rather than a
        // note in a comment: it is only justified for as long as the address it
        // overrides is genuinely behind.
        //
        // Skipped when the live read already failed: `classifyFeed` returns from
        // its `.unreachable` branch without ever looking at this one, and the
        // retry loop above would otherwise spend three extra requests on a host
        // that is down — the one moment it should be asking for less, not more.
        var declared: FeedObservation.Fetch?
        var requestsSpent = 1
        if entry.supersessionJustification != .declaredFeedUsesHTTP,
           let deadAddress = entry.declared, case .read = live {
            declared = await read(deadAddress, bundleID: entry.bundleID, source: source)
            requestsSpent += 1
        }
        // One more for the head enclosure, when there is a fetchable one to ask
        // about — the same condition `classifyFeed` reads it under.
        var enclosure: SparkleEnclosureAnswer?
        if case .read(let reading) = live, let url = fetchableEnclosure(reading) {
            enclosure = await source.probeEnclosure(url, headers: reading.headDownloadHeaders)
            requestsSpent += 1
        }

        let verdict = classifyFeed(
            entry, FeedObservation(live: live, declared: declared, enclosure: enclosure))
        return Finding(
            recipeID: entry.recipeID, registry: .feed, bundleID: entry.bundleID,
            channel: entry.resolution?.channel.rawValue ?? entry.kind.rawValue,
            status: verdict.status, version: verdict.version,
            // The LIVE address's host: it is the one an app is pointed at, and
            // the one a nightly triage should route by. The dead address is
            // named in full inside the warning that complains about it, which
            // is what a reader needs when the two share a host.
            warnings: verdict.warnings, endpointHost: entry.feed.host ?? "-",
            attempts: requestsAlready + requestsSpent,
            elapsedMs: Int(Date().timeIntervalSince(started) * 1000))
    }

    private static func read(
        _ url: URL, bundleID: String, resolution: ResolvedChannel? = nil,
        source: SparkleAppcastSource
    ) async -> FeedObservation.Fetch {
        do {
            switch try await source.readFeed(url, bundleID: bundleID, resolution: resolution) {
            case .success(let reading): return .read(reading)
            case .failure(.badStatus(let code)):
                return .unreachable(httpStatus: code, detail: "HTTP \(code)")
            }
        } catch {
            return .unreachable(httpStatus: nil, detail: error.localizedDescription)
        }
    }

    /// What one entry's live reads mean, as a verdict the report can carry.
    ///
    /// Warnings are written `<claim> — <explanation>`: `Reconcile.reason` takes
    /// the claim as the issue title, and `Finding.signature` keys on the first
    /// 40 characters, so every claim here is fixed text long enough that a
    /// version or a count moving cannot change the signature.
    static func classifyFeed(
        _ entry: SparkleFeedCatalog.VerificationCase, _ observation: FeedObservation
    ) -> (status: FindingStatus, version: String?, warnings: [String]) {
        let live: SparkleFeedReading
        switch observation.live {
        case .read(let reading):
            live = reading
        case .unreachable(_, let detail):
            // Never `.broken`. An address that does not answer is the network's
            // word until it has been the network's word for a week, which is
            // what `Baseline.isInfraReportable` is for.
            return (.infra, nil, [
                "feedUnreachable — the address this catalog entry hands out did not answer "
                    + "(\(detail))",
            ])
        }

        // The feed answered. Everything below is about whether what came back
        // can still do the job the entry was added to do.
        var warnings: [String] = []

        if live.itemCount == 0 {
            return (.broken, nil, [
                "feedParsedToZeroItems — the address answered, with a body carrying no "
                    + "appcast items at all (\(live.byteCount) bytes). An app fed this "
                    + "address sees no update and no error.",
            ])
        }

        guard live.usableCount > 0 else {
            // The silent one. `latestVersion` returns nil here, and `UpdateChecker`
            // reads that as a miss rather than an error — the same shape as the
            // frozen feed that made a superseding entry necessary in the first
            // place. An app with another source still gets a correct answer from
            // it; an app with none lands on `.unknown`, not `.upToDate` — or on
            // `.outsideOSWindow` when the OS bounds alone filtered every item,
            // which is a vendor's answer and still this sweep's business: a
            // feed that refuses every current macOS is broken for its users.
            let capped = live.itemsDeclaringMaximumSystemVersion
            return (.broken, nil, [
                "everyItemFilteredOut — the feed parsed \(live.itemCount) items and none of "
                    + "them survive the channel, OS-bound and architecture filters for a "
                    + "default-channel install on macOS \(live.osVersion)"
                    + (capped > 0
                        ? " — \(capped) of them declare a maximum system version"
                        : ""),
            ])
        }

        // The marketing string is what the baseline's monotonicity check reads,
        // and it is the only field on this side that may be compared against the
        // installed copy's own `CFBundleShortVersionString` (`SparkleAppcastSource`
        // sets `marketingMatchesBundle` on what it returns). A feed that
        // stops publishing it moves `evaluate` onto its build branch and leaves
        // the baseline nothing it may record without changing namespaces
        // mid-history, so the version goes nil rather than silently becoming a
        // build number.
        //
        // A channel feed is exempt from the warning, not from the nil. Its
        // address is the vendor's own updater's, read at runtime as it is, and
        // Fork's and iTerm2's have never named a marketing string (see
        // `SparkleAppcastSource.isMarketingDowngrade`), so "no longer" would be
        // false and it would warn every night about the format, not a change.
        let marketing = live.headShortVersion.flatMap { $0.isEmpty ? nil : $0 }
        if marketing == nil, entry.kind != .channel {
            warnings.append(
                "headItemNamesNoMarketingVersion — the newest usable item declares no "
                    + "sparkle:shortVersionString, so this feed can no longer be compared "
                    + "against an installed copy's marketing version"
                    + (live.headBuildVersion.map { " (build \($0))" } ?? ""))
            return (.warn, nil, warnings)
        }

        // Detection still works without a usable enclosure; installing does not.
        // Same call as the vendor sweep's `installURLUnresolved`, which is a
        // warning for the same reason.
        if let enclosure = live.headEnclosure {
            if let url = fetchableEnclosure(live) {
                if let answer = observation.enclosure,
                   let warning = enclosureWarning(answer, host: url.host) {
                    warnings.append(warning)
                }
            } else {
                warnings.append(
                    "headEnclosureIsNotAbsolute — the newest usable item's download URL did "
                        + "not resolve to an absolute http(s) address, so the update can be "
                        + "detected but never installed (\(enclosure.absoluteString))")
            }
        } else {
            warnings.append(
                "headItemHasNoEnclosure — the newest usable item carries no download URL, so "
                    + "the update can be detected but never installed")
        }

        // A version-lag entry's expiry condition, made mechanical: it is only
        // justified while the address it overrides is behind the one it points
        // at. When the declared address now serves a different product, these
        // versions belong to separate sequences and this comparison has no
        // meaning. A transport upgrade serves the same feed over HTTPS, so
        // equal version sequences are expected there.
        //
        // An empty dead side is NOT that condition failing — it is the condition
        // at its strongest. A dead address that has stopped offering anything a
        // default-channel install could use (a retired path answering with a
        // landing page, or a vendor capping its last uncapped build the way PDF
        // Expert's feed already caps three of four) offers strictly less than
        // when the entry was written. Reading `isNewer`'s fail-closed `false`
        // as a complaint there would file an issue every night against the one
        // entry behaving perfectly.
        //
        // For version-lag entries, two non-empty sides that cannot be ranked
        // still complain — a dead feed naming only a build against a live feed
        // naming only a marketing string. `VersionComparator` refuses to cross
        // those namespaces, and "we can no longer show this entry is justified"
        // is worth being told however it became true.
        if (entry.supersessionJustification ?? .versionLag) == .versionLag,
           case .read(let dead)? = observation.declared {
            let liveSide = VersionSide(marketing: marketing, build: live.headBuildVersion)
            let deadSide = VersionSide(
                marketing: dead.headShortVersion, build: dead.headBuildVersion)
            if !deadSide.isEmpty, !VersionComparator.isNewer(liveSide, than: deadSide) {
                // Named in full, not by host. `Finding.endpointHost` carries
                // the LIVE address's host, and nothing requires the two halves
                // of an entry to differ in more than their path — today's pair
                // shares a host and differs only there — so the host alone
                // would not tell a reader which address this is about.
                warnings.append(
                    "supersededAddressIsNoLongerBehind — the address this entry redirects "
                        + "away from can no longer be shown to be older than the one it "
                        + "redirects to, which is the entry's whole justification "
                        + "(\(entry.declared?.absoluteString ?? "?") at "
                        + "\(deadSide.text(withBuild: true)), "
                        + "live \(liveSide.text(withBuild: true)))")
            }
        }

        // A transient enclosure answer accuses nobody, so it does not make the
        // finding actionable — the vendor sweep's rule (`classify`), and the
        // reason `Baseline` ages it on a counter of its own.
        let transientKind = ProbeWarning.installURLTransient(status: nil).kind
        let actionable = warnings.filter { !$0.hasPrefix(transientKind) }
        return (actionable.isEmpty ? .ok : .warn, marketing, warnings)
    }

    /// The head enclosure, when it is an address a download could be asked of:
    /// absolute, http(s), with a host. Shared by the network half, which only
    /// spends a request on such an address, and the decision half, which warns
    /// about any other.
    static func fetchableEnclosure(_ reading: SparkleFeedReading) -> URL? {
        guard let url = reading.headEnclosure,
              url.scheme?.hasPrefix("http") == true, url.host != nil else { return nil }
        return url
    }

    /// What one enclosure answer says, as the vendor sweep would say it, or nil
    /// when the file is served.
    ///
    /// Any 2xx or 3xx is served — a 200 to a ranged request included: the
    /// server ignored the range, and the file is there. 5xx, 408, 429 and no
    /// answer are the moment, not the vendor (`InstallVerify` draws the same
    /// line). 416 refuses the RANGE, not the file, so it cannot show it is gone
    /// either (`VendorProbeSource.installURLReachability` reads it, and 501, the
    /// same way; 501 is a 5xx here already). Anything else in 4xx is a refusal.
    static func enclosureWarning(_ answer: SparkleEnclosureAnswer, host: String?) -> String? {
        switch answer {
        case .noAnswer:
            return ProbeWarning.installURLTransient(status: nil).display
        case .answered(let status, _):
            if (200..<400).contains(status) { return nil }
            if status >= 500 || [408, 416, 429].contains(status) {
                return ProbeWarning.installURLTransient(status: status).display
            }
            return ProbeWarning.installURLNotFound(status: status, host: host).display
        }
    }
}

/// What the live reads of one catalog entry saw — fetch only, no verdict. See
/// `Verify.classifyFeed(_:_:)`.
struct FeedObservation: Sendable {
    enum Fetch: Sendable {
        case read(SparkleFeedReading)
        /// Nothing parseable came back. `httpStatus` is nil when the request
        /// never got an answer at all.
        case unreachable(httpStatus: Int?, detail: String)
    }

    /// The address `AppScanner` writes onto the row.
    let live: Fetch
    /// The dead address a superseding entry matches on. Nil for a fill-in,
    /// which overrides nothing and so has no second address to read.
    let declared: Fetch?
    /// The live head item's enclosure. Nil when it was not asked: the live read
    /// failed, or the head item has no fetchable enclosure.
    var enclosure: SparkleEnclosureAnswer? = nil
}
