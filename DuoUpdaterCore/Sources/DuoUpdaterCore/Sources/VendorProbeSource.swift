import Foundation

/// Last-resort source for apps with a self-baked auto-updater and no App Store,
/// Sparkle, or Homebrew coverage. For each such app we maintain a bespoke
/// "probe recipe" (see `VendorProbeRecipe`) that reads the latest version
/// straight from the vendor's own download endpoint.
///
/// Wired after the standard sources (App Store, Xcode, Sparkle, Homebrew,
/// GitHub Releases — plus Alcove when the user has credentials) and before
/// `ElectronManifestSource`, which is last — so it only runs when the standard
/// sources have all missed: vendor probes are slow, fragile, and should never
/// pre-empt a reliable source.
///
/// Never reports a version it isn't confident about, so it can't produce a
/// false "update available". What it does NOT do is stay quiet about failing:
/// a recipe that applied and could not answer throws ``ProbeFailed``, which
/// `UpdateChecker` turns into an `.error` row (a retryable "Failed" badge)
/// rather than the dead "—" that means *no source covers this app at all*.
/// Only `.notApplicable` — no recipe, wrong channel, wrong host, no device
/// identity on this Mac — still degrades to nil, because there is nothing there
/// to retry. A release the vendor states is not for this macOS is not retryable
/// either, but it is not "no source" — it throws ``OSWindowRefused`` (#634).
public struct VendorProbeSource: UpdateSource {
    static let sourceName = "Vendor"
    public let name = VendorProbeSource.sourceName

    /// Keyed by bundle id → the recipes for that id, one per release channel.
    /// Most apps have a single (stable) recipe; channels that share a bundle id
    /// (e.g. Android Studio stable + Canary) list several and are disambiguated
    /// by the installed app's detected channel.
    private let recipes: [String: [VendorProbeRecipe]]

    /// Whether a `.redirect` install spec is followed to the artifact it lands
    /// on, or handed on as the entry url for `Downloader` to follow later.
    ///
    /// Not to be confused with `VendorProbeRecipe.followRedirects`, which is a
    /// per-recipe property of the VERSION endpoint (whether to read the feed or
    /// the `Location` header it answers with). This one is about the INSTALL
    /// spec's `.redirect` source, and it is per-source rather than per-recipe.
    ///
    /// `.redirect` is the only install source that makes its own request, and
    /// this is the one knob that decides who pays for it. It is asked at
    /// CONSTRUCTION rather than per call because the two callers that matter are
    /// whole programs, not moments: `SourceStack.make` builds the stack behind a
    /// user's periodic check (false), and `duo verify` builds its own to audit
    /// the registry (true, the default). `latestVersion(for:)` cannot decide it —
    /// `VendorInstallTests.vendorResolvesInstallPlans` reaches the registry
    /// through that very method and is an audit, so a flag hung off the app entry
    /// point would have silently switched the channel-crossing sweep off. It did,
    /// once, before this moved here.
    ///
    /// Defaults TRUE: every recipe unit test and both sweeps resolve install
    /// plans, and an off-by-default knob would stop 27 specs across 17 families
    /// from resolving at all while taking `RecipeSanity.crossChannelArtifact`
    /// with them — it would then be judging an entry url as if it were the
    /// artifact, which is the #669 bug from the other end.
    ///
    /// Why the app opts out (issue #671): it was making that request on EVERY
    /// round for an answer nobody had asked for, aimed at a vendor's *download*
    /// endpoint — the kind that rate-limits (#669/#670). Measured on one Mac over
    /// 17.6h at the 5-minute cadence: 3 installed redirect apps, 163 resolutions
    /// each, two wire requests apiece (the 30x plus the landing 200) — 965 HEADs,
    /// 2.32% of the app's entire request count.
    ///
    /// Nothing on the install path needs the landing url, which is what makes the
    /// opt-out safe: `vendorInstallerKind` is `spec.kind` and static, the checksum
    /// and the deltas are read out of the body, the archive's extension is
    /// normalised from `kind` (`VendorInstaller.normalizedArchive`), and
    /// `UpdatePolicy` inspects `downloadURL.pathExtension` on its Sparkle branches
    /// only. `Downloader` follows the redirect when the user presses Update, and
    /// follows it MORE strictly than the code here does —
    /// `SecureScheme.requireSecureDownload` on every hop rather than `preferHTTPS`
    /// on the last one, plus credential headers stripped when a hop crosses hosts.
    ///
    /// Two things downstream DO see the entry url rather than the artifact, and
    /// both were dealt with rather than accepted. `AppListModel`'s per-host
    /// install gate keys on `downloadURL.host`, and nine `.redirect` specs share
    /// two entry hosts (`go.microsoft.com` ×6, `discord.com` ×3) while landing on
    /// different CDNs — so its learned-host map is keyed by app, not by feed host,
    /// or one sibling's CDN would throttle all of them. And a `.redirect` spec's
    /// `requestHeaders` would now be stripped on the cross-host hop; none declares
    /// any today, and the `.redirect` branch below carries the warning.
    ///
    /// What the app gives up is that a dead `.redirect` spec no longer degrades
    /// the row to detection-only within one round. That costs less than it reads:
    /// the product ships no telemetry, so that degradation reached nobody who
    /// could fix it — it is invisible even locally (#669: the row "looked
    /// identical to a recipe that never had one-click") — while `duo verify`, the
    /// channel that DOES reach a maintainer, still resolves every time. And it
    /// never was the guarantee it looked like: at the default `every6Hours`
    /// cadence the answer is up to six hours stale, so a spec that dies after a
    /// check still yields an Update button that fails on press. Measured in the
    /// same window, eagerness cost more than it caught: 2 of 489 resolutions were
    /// bare network timeouts that silently removed a WORKING Update button for a
    /// whole round, against zero real spec deaths found.
    let resolvesInstallRedirects: Bool
    private let session: URLSession
    /// The macOS this source answers for, in `HostOS.numericVersion()` spelling.
    /// Injected so both OS gates — the recipe-pinned `hostRequirement` and the
    /// response-declared `minimum`/`maximumSystemVersionPattern` — can be tested
    /// for a Mac the tests are not running on.
    private let hostOSVersion: String
    /// Where a recipe's `RequestBody.EchoedField` is kept between requests. Nil
    /// sends the empty value every time and records nothing — what every test
    /// and the `duo verify` sweeps get; the menu bar and `duo check`/`install`
    /// pass `.shared` through `SourceStack.make`. Readable so the wiring can be
    /// pinned by tests (`EchoedFieldWiringTests`).
    public let echoedFields: EchoedFieldStore?

    /// Cancels every redirect so the 3xx response is returned as-is. No stored
    /// state, so `@unchecked Sendable` is safe and required for the static below.
    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate,
        @unchecked Sendable
    {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    /// Session that does NOT follow redirects, shared across all
    /// ``VendorProbeSource`` instances and refreshes. Allocated once — creating
    /// a new `URLSession` per `init` (which happens on every ``AppListModel``
    /// `recheck`) discarded the connection pool and forced cold TCP handshakes
    /// on every retry.
    ///
    /// Cookie acceptance is disabled: the session is process-lifetime static, so
    /// any `Set-Cookie` headers from a 3xx vendor endpoint would otherwise
    /// accumulate for the entire run.
    private static let noRedirectSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    /// Thrown by the `.redirect` install source when the vendor answered with a
    /// 5xx/429, or not at all, on every attempt — as opposed to answering with
    /// something that says the recipe is wrong.
    struct TransientInstallURL: Error {
        let status: Int?
    }

    /// Temporary responses this source may retry inside one probe. Capability,
    /// authentication and unknown server errors do not earn another request.
    static func isTransientStatus(_ code: Int) -> Bool {
        [429, 500, 502, 503, 504].contains(code)
    }

    /// How long to wait before each `.redirect` HEAD attempt, indexed by attempt
    /// number — so the count of attempts and the backoff between them are one
    /// declaration rather than two that can drift apart.
    ///
    /// Retry-After is compared with the next pause, never the sum of remaining
    /// pauses: no individual request may precede the vendor's deadline.
    static let redirectRetryBackoff: [TimeInterval] = [0, 0.7, 1.4]

    static func retryAfterDelaySeconds(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        HTTPRetryAfter.delaySeconds(response, now: now)
    }

    /// A browser-like UA — several vendor sites reject unfamiliar agents.
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    public init(
        recipes: [VendorProbeRecipe] = VendorProbeRegistry.recipes,
        session: URLSession = .updates,
        hostOSVersion: String = HostOS.numericVersion(),
        resolvesInstallRedirects: Bool = true,
        echoedFields: EchoedFieldStore? = nil
    ) {
        self.resolvesInstallRedirects = resolvesInstallRedirects
        self.echoedFields = echoedFields
        // Group by bundle id; each group holds that id's per-channel recipes.
        self.recipes = Dictionary(grouping: recipes, by: { $0.bundleID })
        self.session = session
        self.hostOSVersion = hostOSVersion
    }

    public func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        // A Mac App Store copy updates through the store, full stop. The vendor's
        // own download endpoint serves a *different distribution* that happens to
        // share a bundle id — Developer ID signed, unsandboxed, no receipt — and
        // it routinely runs ahead of the store build (WhatsApp: the store had
        // 26.32.75 while `web.whatsapp.com` redirected to `WhatsApp-2.26.33.19.dmg`).
        // Offering that as an update is a phantom update, and installing it would
        // swap away the `_MASReceipt` and the app's store entitlements.
        //
        // Same gate, same reasoning as `GitHubReleasesSource` and
        // `HomebrewCaskSource`, and it has to live here rather than in source
        // ordering for the same reason: `MacAppStoreSource` going first only wins
        // while it ANSWERS. `UpdateChecker` falls through on a thrown error too, not
        // just on a miss, so one flaky iTunes lookup hands the app to this source —
        // which is exactly how WhatsApp got pinned to 26.33.19 while a proxy was
        // down. Better "unknown" than a cross-distribution offer.
        //
        // Deliberately in `latestVersion` and not in `probeDiagnostic`: the recipe
        // sweeps (`duo verify`, the live channel tests) build synthetic apps and
        // must keep exercising every recipe regardless of how it happens to be
        // installed on the machine running them.
        guard !app.isMASApp else {
            // Only say "skip" when there was something to skip. The guard sits above
            // the recipe lookup (deliberately — it must hold whether or not one
            // exists), so without this every store app on the machine logged a line
            // per round for a source that was never going to touch it, reading as if
            // a recipe had been declined.
            if let bundleID = app.recipeBundleID, recipes[bundleID] != nil {
                Log.source.info(
                    "vendor probe skip \(bundleID, privacy: .public): App Store copy, the store owns its updates")
            }
            return nil
        }
        // nil here is the ONE thing the row's "—" is allowed to mean: no recipe for
        // this bundle id, none for its channel, none this host can use, or the app
        // is Toolbox-managed. `probeDiagnostic` decides that before any request.
        guard let bundleID = app.bundleID,
              let outcome = await probeDiagnostic(for: app) else { return nil }
        guard let remote = outcome.remote else {
            let detail = outcome.failure.map { "\($0.kind): \($0.detail)" }
                ?? "probe resolved no version"
            // Record recipe health so a vendor changing their page is attributable
            // in diagnostics and not just a row that went quiet. A transient miss is
            // cleared by the next successful check (success/miss are compared by
            // recency), so this only flags consistently-broken recipes. Recorded for
            // the `.notApplicable` case below too: "this Mac has no such identity"
            // is exactly the kind of standing miss the sweep wants to see.
            // `outcome.recipeID`, not `bundleID`: one bundle id can carry several
            // recipes (Android Studio's Stable and Canary, and every `variant`
            // recipe), and under a shared key whichever ran LAST decided the
            // verdict for all of them — a broken channel recipe reads healthy on
            // the strength of its sibling's success. Same reasoning, same fix as
            // `GitHubReleasesSource`.
            // A release the vendor states is not for this macOS is neither a
            // broken recipe nor a missing identity: the version resolved, the
            // vendor said no. Not a health miss — recorded as one, Diagnostics
            // would show a working recipe as broken for the whole cap-lag window
            // (weeks, every macOS major). See `ProbeFailure.outsideVendorOSWindow`.
            //
            // Thrown, not nil: nil is "this source does not cover the app", which
            // is what put a "no source" dash on a row whose recipe had just read
            // the vendor's answer (#634). `UpdateChecker` catches `OSWindowRefused`
            // apart from failures, so it never becomes a Retry.
            if case .outsideVendorOSWindow(let refusal, let release) = outcome.failure {
                Log.source.info(
                    "vendor probe not for this Mac \(bundleID, privacy: .public): \(detail, privacy: .public)")
                throw OSWindowRefused(refusal, release: release)
            }
            await RecipeHealth.shared.recordMiss(
                id: outcome.recipeID, source: name, detail: detail)

            // A recipe that cannot apply on THIS machine is not a failure and has
            // nothing to retry: the device-identity and rollout-track selectors
            // answer `.notApplicable` when this Mac has no such identity, which is
            // the same "this source doesn't cover you" the gates above return nil
            // for. Everything else — a timeout, a 404, a pattern that stopped
            // matching — is a check that FAILED, and a failed check is not an
            // unsupported app.
            guard outcome.failure?.classification != .notApplicable else {
                Log.source.info(
                    "vendor probe not applicable \(bundleID, privacy: .public): \(detail, privacy: .public)")
                return nil
            }
            // `.notice`, not `.info`: `.info` from a third-party subsystem is never
            // written to disk, so the one line explaining why a row stopped
            // answering would not survive to be read afterwards.
            Log.source.notice(
                "vendor probe failed \(outcome.recipeID, privacy: .public): \(detail, privacy: .public)")
            throw ProbeFailed(bundleID: bundleID, failure: outcome.failure)
        }
        // The recipe answered — clears any standing miss on the next comparison.
        await RecipeHealth.shared.recordSuccess(id: outcome.recipeID, source: name)
        return remote
    }

    /// A recipe applied to this app and could not produce a version.
    ///
    /// Exists so `UpdateChecker` can tell a *failed check* from an *unsupported
    /// app*. Both used to arrive as nil, and the row rendered the same dead "—"
    /// for "nothing here covers this app" and "the vendor's endpoint timed out" —
    /// the second reads as the first, so a fixable outage looked like a permanent
    /// verdict with no retry offered. Thrown, it becomes `.error(_)`: a retryable
    /// badge, a row in the failed-check banner, and a `duo check` status that says
    /// what went wrong.
    ///
    /// Throwing does not change which source answers. `UpdateChecker` continues to
    /// the next source on a throw exactly as it does on a nil, and only
    /// `ElectronManifestSource` follows it — the error surfaces when nothing else
    /// answered.
    public struct ProbeFailed: LocalizedError {
        public let bundleID: String
        public let failure: ProbeFailure?

        /// The cause, never the app. `AppListModel.failedCheckSummary` groups
        /// failed rows by identical text to name one reason for a whole cluster
        /// ("The request timed out." across every row behind one dead network),
        /// and a message carrying the bundle id can never group with anything.
        /// The row already says which app it is.
        ///
        /// `.transport` unwraps to the bare `URLError` message so it groups with
        /// the other sources, which throw the `URLError` itself.
        public var errorDescription: String? {
            switch failure {
            case .transport(_, let message): return message
            case .some(let failure): return failure.detail
            case nil: return "the vendor probe resolved no version"
            }
        }
    }

    /// Everything that happened probing `app`, or nil when this source does not
    /// apply to it at all — no recipe for its bundle id, no recipe for its
    /// channel, or it is Toolbox-managed.
    ///
    /// The distinction nil carries is the point: `latestVersion(for:)` collapses
    /// "no recipe matched your channel" and "the vendor rewrote their page" into
    /// the same nil, which is exactly how a broken recipe hides. A caller that
    /// needs to tell those apart — the live channel tests, `duo verify` — asks
    /// here instead.
    public func probeDiagnostic(for app: InstalledApp) async -> ProbeOutcome? {
        // A Toolbox-managed JetBrains IDE updates through Toolbox. Probing the
        // vendor endpoint here would offer a cross-channel install — exactly what
        // we forbid — so defer to Toolbox even when a recipe matches the bundle.
        // The exception is an app our recipe tracks more reliably than Toolbox's
        // own verdict (Android Studio Canary/Beta, where Toolbox's local cache is
        // flaky/cross-track); see `InstalledApp.prefersVendorProbeOverToolbox`.
        guard !app.isToolboxManaged || app.prefersVendorProbeOverToolbox else {
            return nil
        }
        guard let bundleID = app.recipeBundleID, let candidates = recipes[bundleID] else {
            return nil  // no recipe for this app — not applicable
        }
        // Feishu's stable recipe needs the official Feishu manifest marker.
        // The same bundle ID's Chromium version cannot identify a release.
        if bundleID == FeishuBuild.bundleID && app.vendorBuildVersion == nil { return nil }
        // Channel gate: pick the recipe whose channel matches the installed app's,
        // and refuse if none does. When channels share a bundle id (e.g. Android
        // Studio's stable and Canary both carry `com.google.android.studio`), this
        // selects the right endpoint; when only a stable recipe exists, a detected
        // Beta/Canary install finds no match and is skipped rather than offered —
        // and one-click installed — a cross-channel build. Better "unknown" than
        // crossing channels.
        let channelMatched = candidates.filter { $0.channel == app.releaseChannel }
        guard !channelMatched.isEmpty else {
            Log.source.info(
                "vendor probe skip \(bundleID, privacy: .public): no recipe for app channel \(app.releaseChannel.rawValue, privacy: .public)")
            return nil
        }
        // Installed-version gate: a vendor can keep several MAJOR-VERSION
        // generations under one shared bundle id, each still downloadable
        // and each a separate product (Carbon Copy Cloner 5/6/7 all report
        // `com.bombich.ccc` — see `VendorProbeRecipe.installedVersionPattern`).
        // Drop the recipes that don't match the generation actually installed
        // BEFORE the multi-endpoint merge below, for the same reason the host
        // gate does: `best(of:)` takes the highest version among what's left, and
        // a newer generation's marketing string genuinely sorts higher than an
        // older one's, which would out-rank it every time otherwise — offering a
        // paid major-version upgrade as if it were the next point release.
        // Recipes with no `installedVersionPattern` — all but a handful — pass
        // unchanged.
        let installedMatched = channelMatched.filter { $0.matchesInstalled(version: app.shortVersion) }
        guard !installedMatched.isEmpty else {
            Log.source.info(
                "vendor probe skip \(bundleID, privacy: .public): no recipe for installed version \(app.shortVersion ?? "nil", privacy: .public)")
            return nil
        }
        // Host gate: a vendor can keep two trains open because the newer one
        // dropped hardware or OS versions the older one still serves (Raycast v2
        // is arm64 + macOS 26 only; v1 stays universal). Drop the recipes this Mac
        // cannot run BEFORE the multi-endpoint merge below — `best(of:)` answers
        // with the highest version and is only sound while every endpoint left in
        // the running serves a build this machine may legitimately install. Without
        // this the newer train out-ranks the older one on a machine that can only
        // use the older one, and the app is stuck reporting an update it can never
        // apply. Recipes with no `hostRequirement` — all but a handful — pass
        // unchanged.
        let matching = installedMatched.filter {
            $0.runs(onOS: hostOSVersion, arch: HostArch.current)
        }
        guard !matching.isEmpty else {
            Log.source.info(
                "vendor probe skip \(bundleID, privacy: .public): recipe(s) for channel \(app.releaseChannel.rawValue, privacy: .public) require a host this Mac isn't")
            return nil
        }
        // For a Toolbox-managed app we only borrowed the probe to learn the version
        // RELIABLY (Toolbox's cache is flaky — see `prefersVendorProbeOverToolbox`);
        // the INSTALL must still go through Toolbox, never an in-place bundle swap
        // that would desync Toolbox's state and (for Android Studio) drag a ~1.5 GB
        // dmg off a drop-prone CDN. So resolve detection-only here.
        let allowInstall = !app.prefersVendorProbeOverToolbox

        if bundleID == so_cape_app.bundleID {
            let build = await offCooperativePool { so_cape_app.Variant.installed(at: app.path) }
            // Without a readable slice table only show the version and download page.
            guard let recipe = matching.first(where: { $0.variant == (build ?? .universal).rawValue })
            else { return nil }
            let compatible = build != nil && (build != .x86_64 || HostArch.canRunIntelBuilds)
            return await probeOutcome(recipe, for: app, allowInstall: allowInstall && compatible)
        }

        guard matching.count > 1 else {
            return await probeOutcome(matching[0], for: app, allowInstall: allowInstall)
        }
        // One channel, several endpoints: probe them all and answer with the
        // highest version any of them stands behind. See `Self.best`.
        var outcomes: [ProbeOutcome] = []
        for recipe in matching {
            outcomes.append(await probeOutcome(recipe, for: app, allowInstall: allowInstall))
        }
        return Self.best(of: outcomes, installedApp: app)
    }

    /// Pick the answer when a channel has more than one endpoint.
    ///
    /// This exists because a vendor can publish two *equally legitimate* views of
    /// "latest" that disagree, and neither is a fallback for the other. Claude is
    /// the case in hand: a public GA redirect (what the download button serves)
    /// and a staged-rollout endpoint keyed by this machine's device id (what the
    /// app's own updater acts on). Which is ahead flips over the life of a
    /// release — the rollout endpoint leads while a build ramps, the GA pointer
    /// catches up at the end — so "prefer endpoint A" is wrong half the time.
    ///
    /// Taking the highest is only sound because of a precondition the recipe
    /// author must uphold: **every endpoint listed for one channel must serve a
    /// build this machine may legitimately install.** Under that rule the highest
    /// is a real, current release, and the loser is simply the staler view. It
    /// would NOT be sound for endpoints that see different audiences (a beta feed
    /// next to a stable one) — that is what `channel` is for.
    ///
    /// A failing endpoint doesn't suppress a working one: failures only win when
    /// every endpoint failed, and then the first is reported so the health record
    /// and log still name a concrete reason. Each recipe is additionally swept on
    /// its own by `duo verify`, which is where a silently-broken loser surfaces.
    ///
    /// **Ties go to the richer answer, not to registry order.** Two endpoints
    /// naming the same version are not interchangeable: for Claude only the
    /// rollout endpoint states a `pub_date`, and the whole ramp is exactly the
    /// window in which that date is obtainable. Ranking by position let the
    /// bare GA answer win the moment GA caught up, and since
    /// `ReleaseTimelineStore.record` logs each version once at first sighting,
    /// a version that converged before we looked loses its real publish time
    /// permanently — it lands in the timeline as an estimated "≈" window with no
    /// way to correct it later. (1.30096.5 was lost this way on 2026-08-15.)
    static func best(of outcomes: [ProbeOutcome], installedApp: InstalledApp? = nil) -> ProbeOutcome? {
        guard let first = outcomes.first else { return nil }
        var winner: ProbeOutcome?
        for outcome in outcomes {
            guard let candidate = Self.comparable(outcome.remote) else { continue }
            guard let incumbent = Self.comparable(winner?.remote) else {
                winner = outcome
                continue
            }
            if VersionComparator.isNewer(candidate, than: incumbent) {
                winner = outcome
            } else if candidate == incumbent, Self.isRicher(outcome, than: winner) {
                winner = outcome
            }
        }
        let preferred = winner ?? first
        guard let app = installedApp, let installed = app.shortVersion,
              let installedMajor = VersionComparator.majorComponent(installed),
              let offered = preferred.remote?.shortVersion,
              VersionComparator.isMajorUpgrade(from: installed, to: offered),
              let gate = OneClickGateRegistry.withholding(app, offering: preferred.remote),
              gate.offering != nil,
              case .installedVersion = gate.requirement else {
            return preferred
        }
        // A vendor can advertise a separate new generation while still
        // maintaining the installed one. Finish an eligible point update
        // first, then show the vendor's migration path on the next check.
        let pointUpdates = outcomes.filter { outcome in
            guard let remote = outcome.remote, let version = remote.shortVersion else { return false }
            return VersionComparator.majorComponent(version) == installedMajor
                && VersionComparator.isNewer(remote.versionSide, than: app.versionSide)
                && OneClickGateRegistry.withholding(app, offering: remote) == nil
        }
        return best(of: pointUpdates) ?? preferred
    }

    /// Tie-break between two outcomes naming the same version: keep the one that
    /// carries facts the other doesn't. An authoritative publish time first (it
    /// is the one that expires — see `best(of:)`), then a resolved installer, so
    /// a detection-only endpoint can't displace an installable one.
    private static func isRicher(_ candidate: ProbeOutcome, than incumbent: ProbeOutcome?) -> Bool {
        guard let incumbent else { return true }
        let gained = { (keep: (RemoteVersion) -> Bool) in
            candidate.remote.map(keep) == true && incumbent.remote.map(keep) != true
        }
        if gained({ $0.publishedAt != nil }) { return true }
        if incumbent.remote?.publishedAt != nil { return false }
        return gained({ $0.downloadURL != nil })
    }

    /// The string `best(of:)` ranks by. `makeRemoteVersion` puts a build-number
    /// recipe's value in `version` and a marketing recipe's in `shortVersion`, so
    /// this reads whichever the recipe filled — which is also why endpoints
    /// sharing a channel must agree on `versionIsBuild` (a build compared against
    /// a marketing string is the phantom-update bug that flag exists to prevent).
    /// `VendorInstallTests.channelProofsCoverEveryChannelRecipe` enforces that
    /// agreement.
    private static func comparable(_ remote: RemoteVersion?) -> String? {
        remote.flatMap { $0.version ?? $0.shortVersion }
    }

    /// Run one recipe and report everything that happened, including the parts
    /// `latestVersion(for:)` discards.
    ///
    /// This lives on `VendorProbeSource` rather than in a verification tool on
    /// purpose: it must share the exact same redirect-blocking session, browser
    /// user agent, cache policy and HTTPS normalization as the shipping path. A
    /// reimplementation elsewhere would drift and start reporting failures the
    /// app never sees — and, worse, passes for recipes the app can't actually
    /// resolve.
    /// Run one recipe for the sweep, which unlike an update check wants every
    /// half-broken thing named rather than worked around.
    ///
    /// `checkingInstallURL` defaults to FALSE, and the default is the whole
    /// point: this method is the entry point for the recipe unit tests as well
    /// as the nightly, and it shares `probeOutcome` with the ordinary update
    /// path. Defaulting it on would put an extra request per app on every user's
    /// every check, and would send dozens of existing tests at live download
    /// hosts. Only `duo verify` passes true.
    public func probeDiagnostic(
        _ recipe: VendorProbeRecipe, checkingInstallURL: Bool = false
    ) async -> ProbeOutcome {
        await probeOutcome(recipe, allowInstall: true, checkInstallURL: checkingInstallURL)
    }

    /// Where this machine's track value came from — read off disk, or the
    /// recipe's declared fallback. Nil when the recipe has no track, or when the
    /// expansion fails outright.
    ///
    /// Deliberately narrow. The expanded URL stays inside this type, so a caller
    /// that wants to know "are we on the cautious track by default?" gets that
    /// answer and not a string with the machine's identifier in it.
    public func trackProvenance(_ recipe: VendorProbeRecipe) -> ProbeIdentity.Provenance? {
        guard recipe.track != nil, case .success(let resolved) = resolveEndpoint(recipe)
        else { return nil }
        return resolved.trackProvenance
    }

    /// Ask one recipe's endpoint twice — once as this machine, once as
    /// `RolloutTrack.contrastValue` — and report whether the vendor is serving
    /// two different answers right now. Nil for a recipe with no track.
    ///
    /// **Verification-time only.** It doubles the requests for the recipe, which
    /// is nothing inside a sweep that already makes ~150 and wrong inside the
    /// app's periodic check. It is also the only thing that can tell a healthy
    /// track selection from an irrelevant one: while a vendor's tracks are
    /// converged, every value gives the same answer, so our own answer looking
    /// right proves nothing about whether we chose right.
    public func rolloutTrackVerdict(_ recipe: VendorProbeRecipe) async -> RolloutTrackVerdict? {
        guard let track = recipe.track else { return nil }
        guard case .success(let mine) = resolveEndpoint(recipe),
              case .success(let contrast) = resolveEndpoint(
                recipe, trackOverride: track.contrastValue)
        else { return .indeterminate }
        // This machine already sits on the contrast track, so asking again as
        // the contrast establishes nothing. Not a finding — being an enterprise
        // account is not a defect.
        guard mine.url != contrast.url else { return .indeterminate }

        // Sequential on purpose. `Verify.byHost` walks one host's recipes one at
        // a time with a delay and jitter so "a host serving several recipes
        // doesn't see a metronome"; firing these two together would make the one
        // endpoint we ask about a track also the one endpoint we burst. The cost
        // is a single extra round trip on a path that only runs in a sweep.
        guard let ours = await trackVersion(recipe, at: mine.url),
              let theirs = await trackVersion(recipe, at: contrast.url)
        else { return .indeterminate }
        return ours == theirs
            ? .converged(ours)
            : .diverged(ours: ours, contrast: theirs)
    }

    /// The version one already-expanded endpoint reports, by the same extractor
    /// AND the same entry-scoping (`scopedBody`) a real probe uses — so a
    /// divergence means the tracks differ, not that two code paths read the body
    /// differently. No registry recipe carries both `track` and
    /// `entryStartPattern` today, but nothing should stop one from doing so
    /// safely, and a `rolloutTrackVerdict` that read the wrong slice would
    /// report a phantom `.diverged` straight into `duo verify`.
    private func trackVersion(_ recipe: VendorProbeRecipe, at endpoint: URL) async -> String? {
        guard case .success(let body) = await fetchBody(recipe, endpoint: endpoint)
        else { return nil }
        let extractor = recipe.selectHighest
            ? VendorProbeRecipe.highestVersion
            : VendorProbeRecipe.extractVersion
        return extractor(scopedBody(recipe, body.text).text, recipe.versionPattern)
    }

    /// The text a recipe's first-match patterns (`versionPattern`,
    /// `displayVersionPattern`, `publishedAtPattern`, and the install spec's
    /// `.bodyPattern`-family URL) should actually run against: the winning
    /// entry when `entryStartPattern` slices the body and a version-pattern
    /// match picks one (see `VendorProbeRecipe.highestVersionEntry`), or the
    /// release selected from a vendor-specific manifest. Ordinary body recipes and
    /// unsuccessful regex slicing use `body` verbatim.
    ///
    /// The single choke point every reader of the fetched body goes through,
    /// so a recipe with `entryStartPattern` set can't have one reader (say, a
    /// future addition) forget to scope while the others do.
    private func scopedBody(_ recipe: VendorProbeRecipe, _ body: String) -> Scope {
        if recipe.bundleID == ClaudeDesktopChannel.bundleID, case .responseBody = recipe.mode {
            let release = com_anthropic_claudefordesktop.releaseBody(from: body, channel: recipe.channel)
            return Scope(text: release ?? "", fellBack: false)
        }
        if recipe.bundleID == so_cape_app.bundleID {
            let release = so_cape_app.releaseBody(from: body, variant: recipe.variant)
            return Scope(text: release ?? "", fellBack: false)
        }
        if case .longbridgeManifest = recipe.mode {
            let release = com_longbridge_app_desktop.releaseBody(from: body, channel: recipe.channel)
            return Scope(text: release ?? "", fellBack: false)
        }
        if case .opencodeRuneManifest = recipe.mode {
            let release = anomaly_opencode_rune.releaseBody(from: body)
            return Scope(text: release?.text ?? "", fellBack: false, isTrackClosed: release?.isTrackClosed ?? false)
        }
        if case .sillNightlyManifest = recipe.mode {
            let version = me_saffer_sill_mac.verifiedNightlyVersion(from: body)
            return Scope(text: version == nil ? "" : body, fellBack: false, bundleVersion: version)
        }
        if case .dockerAppcast = recipe.mode {
            let release = com_docker_docker.releaseBody(
                from: body, channel: recipe.channel, hostOSVersion: hostOSVersion)
            return Scope(text: release?.text ?? "", fellBack: false, bundleVersion: release?.version)
        }
        if case .jetBrainsIdeaEAP = recipe.mode {
            let release = com_jetbrains_intellij.eapReleaseBody(from: body)
            return Scope(text: release ?? "", fellBack: false)
        }
        if case .hostCompatibleEntries = recipe.mode {
            guard let start = recipe.entryStartPattern, let minimum = recipe.minimumSystemVersionPattern
            else { return Scope(text: "", fellBack: false) }
            let entry = VendorProbeRecipe.highestVersionEntry(
                in: body, entryStartPattern: start, versionPattern: recipe.versionPattern,
                selectHighest: recipe.selectHighest,
                compatibleOn: (hostOSVersion, minimum, recipe.maximumSystemVersionPattern))
            return Scope(text: entry ?? "", fellBack: false)
        }
        guard let pattern = recipe.entryStartPattern else {
            return Scope(text: body, fellBack: false)
        }
        guard let entry = VendorProbeRecipe.highestVersionEntry(
            in: body, entryStartPattern: pattern, versionPattern: recipe.versionPattern,
            selectHighest: recipe.selectHighest)
        else { return Scope(text: body, fellBack: true) }
        return Scope(text: entry, fellBack: false)
    }

    /// The text every reader runs against, plus whether getting it meant giving
    /// up on `entryStartPattern`.
    ///
    /// `fellBack` is the whole reason this isn't a bare `String`: reverting to
    /// whole-body first-match is a silent revert to the pre-#76 bug, and the
    /// caller turns it into `ProbeWarning.entryPatternNoMatch` so the nightly
    /// sweep sees it the first time a vendor reformats their feed rather than
    /// whenever two release trains next happen to overlap. False for a recipe
    /// that sets no `entryStartPattern` at all — that is not a fallback, it is
    /// the normal path for the large majority of the registry — only a handful of
    /// recipes set one at all.
    private struct Scope {
        let text: String
        let fellBack: Bool
        var bundleVersion: VersionSide? = nil
        var isTrackClosed = false
    }

    /// What a mode's fetch step yields on success: the text the version pattern
    /// runs against, the download URL that text resolved to, and the status code.
    private struct FetchedBody {
        let text: String
        let resolvedDownload: URL?
        let status: Int?
    }

    private struct UpdateURLResponse: Decodable {
        let url: String
    }

    /// Run one recipe. `allowInstall` false forces a detection-only result even
    /// when the recipe carries an install spec — used for apps whose install
    /// another channel owns (Toolbox-managed), where we want the version but not
    /// an in-place swap.
    ///
    /// Never throws, and never answers with nothing at all: every non-confident
    /// outcome comes back as an outcome carrying a `ProbeFailure`. That pairing is
    /// a precondition the rest of the file relies on — `ProbeOutcome.failure` is
    /// non-nil exactly when `remote` is nil — so a new early return here needs a
    /// `ProbeFailure` naming its reason, never a bare "no version".
    ///
    /// Deciding what that reason MEANS is `latestVersion(for:)`'s job, and it is
    /// not the old best-effort nil: only `.notApplicable` still degrades to nil
    /// (the silent "—"), and every other classification is thrown and rendered as
    /// a retryable `.error` row. See ``ProbeFailure``.
    /// How many candidate builds `selectsHighestPublishedBuild` may ask about
    /// before giving up on one-click. Three is enough for a vendor that has not
    /// yet packed the newest build (the gap this was written for was one build
    /// wide) and small enough that a mis-set flag cannot turn a periodic check
    /// into a download-site crawl.
    static let publishedWalkLimit = 3

    func probeOutcome(
        _ recipe: VendorProbeRecipe,
        for app: InstalledApp? = nil,
        allowInstall: Bool = true,
        checkInstallURL: Bool = false
    ) async -> ProbeOutcome {
        let started = DispatchTime.now()
        func elapsed() -> Int {
            Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
        }
        // `warnings` is for a failure reached AFTER the version resolved (the OS
        // window refusal): the warnings collected on the way there — a bound
        // pattern that stopped matching, entry slicing that fell back — are the
        // only trace of WHY the refusal read the value it did, and the sweep is
        // the only thing that will ever look. Dropping them made a vendor's
        // reformatting indistinguishable from the vendor's decision.
        func fail(
            _ failure: ProbeFailure, status: Int? = nil, sample: String? = nil,
            warnings: [ProbeWarning] = []
        ) -> ProbeOutcome {
            ProbeOutcome(
                recipeID: recipe.recipeID, bundleID: recipe.bundleID, channel: recipe.channel,
                remote: nil, failure: failure, warnings: warnings, httpStatus: status,
                bodySample: sample, elapsedMs: elapsed())
        }

        let installedVersion: String?
        if case .installedVersionJSONURL = recipe.mode, let app {
            guard let version = app.shortVersion, !version.isEmpty else {
                return fail(.notApplicable("the installed copy has no marketing version"))
            }
            installedVersion = version
        } else {
            installedVersion = nil
        }

        let body: FetchedBody
        switch await fetchBody(recipe, installedVersion: installedVersion) {
        case .failure(let failure):
            // A status-code failure is worth keeping the code for even though
            // there's no body to sample.
            if case .httpStatus(let code) = failure { return fail(failure, status: code) }
            return fail(failure)
        case .success(let fetched):
            body = fetched
        }
        // These manifests bind several fields from the same artifact to the offer.
        if recipe.bundleID == app_uniclipboard_desktop.bundleID || recipe.bundleID == com_dbx_app.bundleID {
            let offer = recipe.bundleID == com_dbx_app.bundleID
                ? com_dbx_app.offer : app_uniclipboard_desktop.offer
            guard let remote = offer(body.text, recipe.channel, allowInstall) else {
                return fail(.versionPatternNoMatch(sampleBytes: body.text.utf8.count), status: body.status)
            }
            var warnings: [ProbeWarning] = []
            if checkInstallURL, let url = remote.downloadURL, let spec = recipe.install,
               let warning = Self.warning(for: await installURLReachability(url, spec: spec), host: url.host) {
                warnings.append(warning)
            }
            return ProbeOutcome(
                recipeID: recipe.recipeID, bundleID: recipe.bundleID, channel: recipe.channel,
                remote: remote, failure: nil, warnings: warnings, httpStatus: body.status, elapsedMs: elapsed())
        }
        if body.status == 204, let installedVersion {
            var current = RemoteVersion(
                shortVersion: nil, version: nil, downloadURL: nil,
                pageURL: recipe.downloadURL, sourceName: Self.sourceName, changelogURL: recipe.changelogURL)
            current.noOfferForInstalledVersion = installedVersion
            return ProbeOutcome(
                recipeID: recipe.recipeID, bundleID: recipe.bundleID, channel: recipe.channel,
                remote: current, failure: nil, httpStatus: body.status, elapsedMs: elapsed())
        }

        // A recipe with `entryStartPattern` set names a feed that lists several
        // entries and is ordered by something other than version (publication
        // date, for Android Studio's preview feed): slice the body at that
        // pattern and narrow every first-match read below to the ONE entry whose
        // own version compares highest, so `version`, `display`, `publishedAt`
        // and the install URL can never land on different releases. Falls back
        // to the whole body — today's behaviour — when the recipe sets no such
        // pattern, or when slicing/matching doesn't produce a winner.
        // Sliced once: `fellBack` says slicing was asked for and produced no
        // winner, so everything below just reverted to whole-body first-match.
        // See `ProbeWarning.entryPatternNoMatch` for why that must not stay silent.
        let scoped = scopedBody(recipe, body.text)
        let scope = scoped.text

        // The sample a human (or `duo triage`) sees to fix a broken pattern must
        // be the SAME text the extractors below actually ran against — sampling
        // `body.text` here would show a scoped recipe's reader a slice that isn't
        // where its answer came from, and worse, silently hand `duo triage` the
        // pre-#76 whole-body semantics for exactly the recipes this fix changed
        // (`Triage.swift` validates a proposed pattern with
        // `VendorProbeRecipe.extractVersion(from: finding.bodySample, ...)`).
        // UU's redirect includes a signed query. Never publish it in a nightly finding.
        let sample = recipe.bundleID == com_netease_uuremote.bundleID
            ? nil : ProbeOutcome.sample(scope.isEmpty ? body.text : scope)

        // Default to the first match (the app's own field, which structured
        // bodies list first); only ascending-order feeds opt into highest-wins.
        let extractor = recipe.selectHighest
            ? VendorProbeRecipe.highestVersion
            : VendorProbeRecipe.extractVersion
        guard var version = extractor(scope, recipe.versionPattern) else {
            // Before accusing the recipe: is this the vendor's own error envelope?
            // A body that says "I could not compute your answer" is not a schema
            // change, and reporting it as one puts a red Failed row on every
            // affected Mac and files an issue under a recipe that is fine. Infra
            // instead — which `duo verify` retries, and only reports once it has
            // persisted for `Baseline.infraWindow`. Checked against `body.text`
            // rather than `scope` deliberately: the envelope is a property of the
            // whole response, and a scoped recipe whose slicing found no winner
            // has `scope == body.text` anyway.
            //
            // Says "in N bytes" and NOT "after a retry", because reaching here
            // does not prove one happened: `versionFeedData` spends its single
            // retry on a gateway 5xx first (a 503 whose retry returns the envelope
            // has seen the envelope exactly once), refuses to repeat a POST at
            // all, and is not on the `.redirectFilename`/`.zipEntryPlist` paths.
            // A log line asserting a retry nobody made is the kind of evidence
            // that sends the next outage's triage the wrong way.
            //
            // Only a recipe that declares `transientBodyPattern` can reach this;
            // for every other one the guard is false and nothing below changes.
            if recipe.matchesTransientBody(body.text) {
                // `.notice`, not `.error`: nobody has to go fix anything, but the
                // line has to survive to disk (`.info` from a third-party subsystem
                // does not) or a user asking why their row went red finds nothing.
                Log.source.notice(
                    "vendor probe \(recipe.bundleID, privacy: .public) [\(recipe.channel.rawValue, privacy: .public)]: vendor error envelope in \(body.text.utf8.count) bytes")
                return fail(
                    .vendorErrorEnvelope(sampleBytes: body.text.utf8.count),
                    status: body.status, sample: sample)
            }
            // Ask the vendor before blaming the recipe. A track between releases
            // and a recipe that stopped working both arrive here with no version,
            // and only the vendor can tell them apart — CapCut states it by
            // emptying `lastest_beta_number` when no beta is open. Reported as
            // `.notApplicable`, which returns nil rather than throwing: no red
            // row and no Retry button, because there is nothing to retry until
            // the vendor opens the track again.
            //
            // Checked here, after the pattern already failed, so a publishing
            // track can never be talked into looking closed.
            if scoped.isTrackClosed || recipe.matchesTrackClosed(body.text) {
                Log.source.notice(
                    "vendor probe \(recipe.bundleID, privacy: .public) [\(recipe.channel.rawValue, privacy: .public)]: vendor publishes no current build on this track")
                return fail(
                    .notApplicable(
                        "no current build on the \(recipe.channel.rawValue) track"),
                    status: body.status, sample: sample)
            }
            // Symmetric with `GitHubReleasesSource`, which has logged its
            // pattern misses since day one. A probe that fetched fine and matched
            // nothing is the exact shape of a vendor rewriting their page, and
            // until now it left no trace in the log at all.
            Log.source.error(
                "vendor probe \(recipe.bundleID, privacy: .public) [\(recipe.channel.rawValue, privacy: .public)]: \(body.text.utf8.count) bytes fetched, none matched /\(recipe.versionPattern, privacy: .public)/")
            // Before reporting a bare miss, try the one diagnosis that is cheap
            // and accounts for the most common way these die: the vendor changed
            // the number of segments in their version string. Saying so — with the
            // value the pattern would have read — turns a "go read the page"
            // investigation into a one-line fix.
            if let would = VendorProbeRecipe.versionIfSegmentCountRelaxed(
                from: scope, pattern: recipe.versionPattern) {
                return fail(
                    .versionSegmentCountChanged(
                        wouldMatch: would, sampleBytes: body.text.utf8.count),
                    status: body.status, sample: sample)
            }
            return fail(
                .versionPatternNoMatch(sampleBytes: body.text.utf8.count),
                status: body.status, sample: sample)
        }

        // `.redirectArchiveInfoPlist`: the filename matched, so the redirect still
        // lands on the vendor's archive — now ask that archive which bundle it
        // holds. Failing here fails the probe: answering with the filename instead
        // is the phantom update (or the missed one) this mode exists to end.
        var bundleVersion = scoped.bundleVersion
        if case .redirectArchiveInfoPlist(let entry, let pattern) = recipe.mode {
            guard let artifact = body.resolvedDownload else {
                return fail(.malformedResolvedURL("the redirect resolved no artifact URL"),
                            status: body.status, sample: sample)
            }
            switch await archiveBundleVersion(
                recipe, artifact: artifact, entry: entry, marketingFromBuildPattern: pattern
            ) {
            case .failure(let failure):
                Log.source.notice(
                    "vendor probe \(recipe.bundleID, privacy: .public): \(version, privacy: .public) resolved, its archive's \(entry, privacy: .public) did not: \(failure.detail, privacy: .public)")
                if case .httpStatus(let code) = failure {
                    return fail(failure, status: code, sample: sample)
                }
                return fail(failure, status: body.status, sample: sample)
            case .success(let side):
                bundleVersion = side
            }
        }

        // Optional clean marketing string to show instead of an ugly build id
        // (e.g. Android Studio's "2026.1.2 RC 1" vs "AI-261.…"). Display only; the
        // build still drives the comparison. From the same scope, so first-match
        // within it belongs to the entry `versionPattern` matched.
        let display = recipe.displayVersionPattern.flatMap {
            VendorProbeRecipe.extractVersion(from: scope, pattern: $0)
        }
        // Optional authoritative publish time, from the same scope (first match,
        // so it belongs to the entry `versionPattern` matched). A recipe that
        // declares no `publishedAtPattern` at all is not a failure — the
        // Release Log falls back to its estimated "≈" window, quietly. A
        // recipe that DOES declare one but gets no match, or a match
        // `ReleaseDate` can't parse at either tier, hits the same fallback but
        // warns: both silently disable `duo verify`'s age-gated phantom-update
        // check, and without the warning a declared-but-dead pattern reads
        // identically to never having declared one at all (issue #288).
        //
        // #300: routed through `publishedFields`, the same day/minute split
        // every other source uses, so a recipe whose pattern captures a bare
        // calendar day (Kiro's and Shottr's `publishedAtPattern` candidates,
        // both `"2025-12-17"`-shaped — see `VendorProbeRecipe`) gets a real
        // `vendorDay` instead of being warned about as unreadable.
        let publishedAtValue = recipe.publishedAtPattern.flatMap {
            VendorProbeRecipe.extractVersion(from: scope, pattern: $0)
        }
        let publishedFields = ReleaseDate.publishedFields(from: publishedAtValue)

        var warnings: [ProbeWarning] = []
        if scoped.fellBack { warnings.append(.entryPatternNoMatch) }
        // A display pattern that found nothing leaves the row showing the raw
        // build id — and, for a recipe whose changelog URL is templated off that
        // string, a 404 where the release notes were. See `.displayPatternNoMatch`.
        if recipe.displayVersionPattern != nil, display == nil {
            warnings.append(.displayPatternNoMatch)
        }
        if recipe.publishedAtPattern != nil, publishedAtValue == nil {
            warnings.append(.publishedAtPatternNoMatch)
        } else if let publishedAtValue,
                  publishedFields.publishedAt == nil, publishedFields.vendorDay == nil {
            warnings.append(.publishedAtUnreadable(publishedAtValue))
        }
        // A vendor can write release notes for a build it never packaged. The
        // version `versionPattern` just read is then the newest build IN NAME
        // ONLY, and offering it is a phantom update whose install 404s — the
        // failure `duo verify` catches a week later, if at all. For a recipe that
        // opts in, confirm against the artifact before reporting:
        // walk DOWN from the highest version (bounded) and take the first whose
        // URL answers. A lower published build is the honest answer for a copy
        // that is behind; none at all leaves detection intact and drops only
        // one-click.
        //
        // The extra HEAD per check is the price of that certainty, and only a
        // recipe that declares `selectsHighestPublishedBuild` pays it.
        // The walk stops at the first TRANSIENT answer rather than stepping over
        // it: "gone" is a fact about that one build (the vendor never packed it,
        // walked past), while a 5xx or a dead connection is a fact about the
        // vendor RIGHT NOW. Stepping over it would (a) offer an older build with
        // no sign that the newest went unchecked, and (b) — worse — let a later
        // 404 overwrite the 503 in `lastReachability`, so the sweep would file
        // "the vendor deleted this artifact" against what is actually an outage.
        // So: `.ok` selects, `.gone` continues, `.transient` stops with the
        // version we read and one-click off.
        var artifactUnreachable = false
        var publishedPlan: (url: URL, checksum: String?)?
        if allowInstall, recipe.selectsHighestPublishedBuild, let spec = recipe.install,
           case .versionTemplate = spec.urlSource {
            let candidates = VendorProbeRecipe.versions(in: scope, pattern: recipe.versionPattern)
            var chosen: String?
            var lastGone: (reachability: InstallURLReachability, host: String?)?
            var stop: (reachability: InstallURLReachability, host: String?)?
            for candidate in candidates.prefix(Self.publishedWalkLimit) {
                guard let plan = try? await resolveInstall(spec, body: scope, version: candidate)
                else { continue }
                var urls = [plan.url]
                if recipe.bundleID == "com.deepseek.dsh" {
                    urls.insert(com_deepseek_dsh.channelArtifact(plan.url, version: candidate), at: 0)
                }
                for url in urls {
                    let reachability = await installURLReachability(url, spec: spec)
                    switch reachability {
                    case .ok:
                        chosen = candidate
                        publishedPlan = (url, plan.checksum)
                    case .gone(status: 404), .gone(status: 410):
                        lastGone = (reachability, url.host)
                        continue
                    case .gone(let status):
                        // A refused ranged GET does not establish that a build is missing.
                        stop = (.transient(status: status), url.host)
                    case .transient, .authorizationFailed:
                        stop = (reachability, url.host)
                    }
                    break
                }
                if chosen != nil || stop != nil { break }
            }
            if let chosen {
                if chosen != version {
                    Log.source.notice(
                        "vendor probe \(recipe.bundleID, privacy: .public) [\(recipe.channel.rawValue, privacy: .public)]: \(version, privacy: .public) has no published artifact; offering \(chosen, privacy: .public) instead")
                    version = chosen
                }
            } else {
                // Nothing in the walk could be used. Keep the version — detection
                // still reads, and the row is honest about what the vendor wrote —
                // but install nothing: a row that says "up to date" is a bug report
                // about a missing button, while a row whose Update button 404s is
                // a bug report about us. The warning names which of the two
                // happened: an outage (transient) or builds nobody packed (gone).
                artifactUnreachable = true
                if let reported = stop ?? lastGone,
                   let warning = Self.warning(for: reported.reachability, host: reported.host) {
                    warnings.append(warning)
                }
            }
        }

        // The OS window the vendor states for THIS release, from the same scope
        // (so it belongs to the entry `versionPattern` matched, never a sibling
        // entry's). Read after the version resolved, so a dead version endpoint
        // still reports as itself.
        //
        // Outside the window is classified `.notApplicable`: no red row, no Retry
        // — there is nothing to retry until the vendor moves the bound. It is
        // not a nil, though: `latestVersion(for:)` throws the refusal so the row
        // can say the vendor refused this macOS (`OSWindowRefused`), the same
        // answer the Sparkle path gives when its feed has nothing else to offer.
        // A declared pattern that matched nothing warns and admits the release:
        // the version already resolved, and a pattern the vendor's reformatting
        // broke must not read as "this build is not for you" (issue #634).
        let minOS = recipe.minimumSystemVersionPattern.flatMap {
            VendorProbeRecipe.extractVersion(from: scope, pattern: $0)
        }
        let maxOS = recipe.maximumSystemVersionPattern.flatMap {
            VendorProbeRecipe.extractVersion(from: scope, pattern: $0)
        }
        if (recipe.minimumSystemVersionPattern != nil && minOS == nil)
            || (recipe.maximumSystemVersionPattern != nil && maxOS == nil) {
            warnings.append(.osBoundPatternNoMatch)
        }
        let refusal = OSWindowRefusal.evaluate(
            minimum: minOS, maximum: maxOS, osVersion: hostOSVersion, version: display ?? version)
        // A recipe whose build ids carry no order of their own reads that order
        // from a second document. Fetched only after the version read succeeded, so
        // a dead version endpoint still reports as itself. Failing here fails the
        // probe: a remote without its lineage would be compared by
        // `VersionComparator`, which on hashes is a coin flip — no answer is better
        // than that one. See `BuildLineage`.
        //
        // A lineage failure carries the LINEAGE document as its sample, not the
        // version body: that is the text a human (or `duo triage`) needs to see.
        var lineage: BuildLineage?
        if let spec = recipe.buildLineage {
            let text: String
            switch await fetchLineage(spec, recipe: recipe) {
            case .failure(let failure):
                Log.source.notice(
                    "vendor probe \(recipe.bundleID, privacy: .public): release-order document failed: \(failure.detail, privacy: .public)")
                if case .buildLineageUnavailable(.httpStatus(let code)) = failure {
                    return fail(failure, status: code)
                }
                return fail(failure)
            case .success(let fetched):
                text = fetched
            }
            // Sampled on the failure paths only: the document is a whole release
            // history, and condensing it on every successful check would be work
            // nobody reads.
            guard let fetched = BuildLineage.extract(from: text, pattern: spec.entryPattern) else {
                Log.source.error(
                    "vendor probe \(recipe.bundleID, privacy: .public): \(text.utf8.count) bytes of release order, none matched /\(spec.entryPattern, privacy: .public)/")
                return fail(
                    .buildLineagePatternNoMatch(sampleBytes: text.utf8.count),
                    sample: ProbeOutcome.sample(text))
            }
            guard fetched.position(of: version) != nil else {
                Log.source.notice(
                    "vendor probe \(recipe.bundleID, privacy: .public): release order does not list \(version, privacy: .public) yet")
                return fail(
                    .buildLineageMissesVersion(version), status: body.status,
                    sample: ProbeOutcome.sample(text))
            }
            lineage = fetched
        }

        // The head's build id, from the same entry the version came from. Missing
        // it fails the probe: the remote would otherwise be ordered by a marketing
        // string the track freezes across builds. See `headBuildPattern`.
        if let pattern = recipe.headBuildPattern {
            guard let head = VendorProbeRecipe.extractVersion(from: scope, pattern: pattern) else {
                Log.source.error(
                    "vendor probe \(recipe.bundleID, privacy: .public): \(version, privacy: .public) resolved, no build id matched /\(pattern, privacy: .public)/")
                return fail(
                    .headBuildPatternNoMatch(sampleBytes: scope.utf8.count), status: body.status,
                    sample: sample)
            }
            lineage = .head(head)
        }

        // Refused only now, after the lineage: the refusal carries the release as
        // this source would have reported it, and `UpdateChecker` asks whether that
        // release is newer than the installed copy before the row says anything.
        // For a lineage-ordered recipe that question has no answer without the
        // lineage (`VersionComparator` on two hashes is a coin flip). The cost is a
        // second request for a refused release of such a recipe; no recipe declares
        // both today.
        if let refusal {
            Log.source.notice(
                "vendor probe \(recipe.bundleID, privacy: .public) [\(recipe.channel.rawValue, privacy: .public)]: \(version, privacy: .public) not for this Mac — \(refusal.logDescription, privacy: .public)")
            let release = Self.makeRemoteVersion(
                recipe: recipe, version: version, install: nil, plan: nil,
                resolvedDownload: body.resolvedDownload, display: display,
                publishedAt: publishedFields.publishedAt, vendorDay: publishedFields.vendorDay,
                bundle: bundleVersion, lineage: lineage)
            return fail(
                .outsideVendorOSWindow(refusal, release: release), status: body.status,
                sample: sample, warnings: warnings)
        }

        var remote: RemoteVersion

        // If this recipe knows how to install in place, resolve the installer URL
        // (and any checksum) now — from the same scope we already narrowed the
        // version to (so a `.bodyPattern` install URL can't resolve against a
        // different entry than the version it's paired with). A failure here
        // just falls back to detection-only; it never blocks the version.
        if allowInstall, !artifactUnreachable, let spec = recipe.install,
           spec.installerApp == nil || !scoped.fellBack {
            // The version GET already supplied the signed redirect. Nightly's
            // separate installer HEAD can fail independently of its format.
            var packageLink: VendorPackageLink?
            if recipe.bundleID == com_netease_uuremote.bundleID, spec.kind == .pkg {
                packageLink = com_netease_uuremote.packageLink(body.resolvedDownload, version: version)
                if packageLink == nil { warnings.append(.packageLinkUnavailable) }
            }
            var resolved: (url: URL, checksum: String?)?
            var transient: TransientInstallURL?
            if let publishedPlan {
                resolved = publishedPlan
            } else {
                do {
                    resolved = try await resolveInstall(spec, body: scope, version: version)
                } catch let error as TransientInstallURL {
                    transient = error
                } catch {
                    resolved = nil
                }
            }
            if let plan = resolved {
                // The archive's MyGo signature, paired with exactly `plan.url`.
                // A stated key without one found still installs nothing unsigned:
                // the installer refuses it. Flag it so the sweep sees it first.
                let myGoSignature = spec.myGoPublicKey.map { key in
                    MyGoSignature(publicKey: key, signature: MyGoManifest.archiveSignature(
                        inBody: body.text, forVersion: version, url: plan.url, feedURL: recipe.url))
                }
                if let myGoSignature, myGoSignature.signature == nil {
                    warnings.append(.myGoSignatureNoMatch)
                }
                let deltas: [DeltaPatch]
                switch recipe.mode {
                case .dockerAppcast, .jetBrainsIdeaEAP, .opencodeRuneManifest, .sillNightlyManifest:
                    // These feeds authorize only the full archive in the scoped release.
                    deltas = []
                default:
                    // These parsers read a whole Sparkle or MyGo document and
                    // match the version themselves. An entry fragment can be
                    // invalid XML even when the original feed is valid.
                    deltas = VendorAppcastDeltas.patches(
                        inBody: body.text, forVersion: version, feedURL: recipe.url)
                        + MyGoManifest.patches(
                            inBody: body.text, forVersion: version, feedURL: recipe.url,
                            publicKey: spec.myGoPublicKey)
                }
                remote = Self.makeRemoteVersion(
                    recipe: recipe, version: version, install: spec, plan: plan,
                    resolvedDownload: body.resolvedDownload, display: display,
                    publishedAt: publishedFields.publishedAt, vendorDay: publishedFields.vendorDay,
                    deltas: deltas, myGoSignature: myGoSignature,
                    bundle: bundleVersion, lineage: lineage)
                if let app, let packageLink {
                    remote.packageOffer = .init(link: packageLink, origin: .init(app))
                }
                // Flag a missing digest even when the recipe can still install.
                if spec.checksumPattern != nil, plan.checksum == nil {
                    warnings.append(.checksumPatternNoMatch)
                }
                // Resolving proved the URL is well-formed, not that the vendor
                // still serves it. For every source but `.redirect` those are
                // different claims, and the difference is invisible until a user
                // presses Update — the install-time signature gates never even
                // run, because a 404 delivers no bytes for them to judge.
                //
                // Note the URL probed is `plan.url`, i.e. AFTER `preferHTTPS` — the
                // same string the installer would download. Probing the pre-rewrite
                // URL would be testing something nobody fetches.
                //
                // No source is exempt, `.redirect` included. Resolving a redirect
                // DOES prove its final URL answered — but it proves it with THIS
                // type's browser-like agent and without `spec.requestHeaders`
                // (see the resolve above), and the installer sends
                // `Downloader.userAgent` plus those headers. SourceForge answers
                // 403 to one and 200 to the other, so "already proven" was a proof
                // about a request nobody makes: precisely the bug this probe was
                // written to catch, one boolean away from being blessed. 26 extra
                // HEADs a night is the cheaper side of that trade.
                if checkInstallURL,
                   let warning = Self.warning(
                       for: await installURLReachability(plan.url, spec: spec),
                       host: plan.url.host) {
                    warnings.append(warning)
                }
            } else {
                // Version still reads, one-click is dead. The app shows this app
                // as up-to-date-detectable but no longer installable, with no
                // signal anywhere — so name it.
                let warning: ProbeWarning =
                    transient.map { .installURLTransient(status: $0.status) }
                        ?? .installURLUnresolved
                warnings.append(warning)
                // The warning reaches `duo verify`, but `latestVersion` returns the
                // remote and drops the warnings, so in the app this row went
                // detection-only for the round with nothing written anywhere —
                // a vendor's 429 and a dead install spec looked identical, and
                // both looked like a recipe that never had one-click. `.notice`
                // for the same reason as the probe-failure line: `.info` from a
                // third-party subsystem is not persisted.
                Log.source.notice(
                    "vendor probe \(recipe.recipeID, privacy: .public): version \(version, privacy: .public) resolved, install URL did not (\(warning.display, privacy: .public)) — detection-only this round")
                remote = Self.makeRemoteVersion(
                    recipe: recipe, version: version, install: nil, plan: nil,
                    resolvedDownload: body.resolvedDownload, display: display,
                    publishedAt: publishedFields.publishedAt, vendorDay: publishedFields.vendorDay,
                    bundle: bundleVersion, lineage: lineage)
            }
        } else {
            remote = Self.makeRemoteVersion(
                recipe: recipe, version: version, install: nil, plan: nil,
                resolvedDownload: body.resolvedDownload, display: display,
                publishedAt: publishedFields.publishedAt, vendorDay: publishedFields.vendorDay,
                bundle: bundleVersion, lineage: lineage)
        }

        return ProbeOutcome(
            recipeID: recipe.recipeID, bundleID: recipe.bundleID, channel: recipe.channel,
            remote: remote, failure: nil, warnings: warnings,
            httpStatus: body.status, bodySample: sample, elapsedMs: elapsed())
    }

    /// What a recipe's placeholders expand to, and where the track value came
    /// from. `trackProvenance` is nil for a recipe with no `track`.
    struct ResolvedEndpoint {
        let url: URL
        let trackProvenance: ProbeIdentity.Provenance?
    }

    /// The one place a `ProbeIdentity` or a `RolloutTrack` is expanded. The
    /// result stays local to the caller so the machine's identifier reaches the
    /// request and nothing else — `recipe.url` (the placeholders) is what every
    /// log line, finding and outcome keeps carrying.
    ///
    /// `trackOverride` substitutes a literal for the track's own value instead
    /// of reading it, which is how the verification sweep asks the endpoint what
    /// a *different* track would be told. It is held to the same pattern and
    /// character gate as a read value; a recipe author's typo must not reach the
    /// wire either.
    func resolveEndpoint(
        _ recipe: VendorProbeRecipe, trackOverride: String? = nil, installedVersion: String? = nil
    ) -> Result<ResolvedEndpoint, ProbeFailure> {
        var endpoint = recipe.url
        let osVersionPlaceholder = "__HOST_OS_VERSION__"
        if endpoint.absoluteString.contains(osVersionPlaceholder) {
            guard let expanded = URL(string: endpoint.absoluteString.replacingOccurrences(
                of: osVersionPlaceholder, with: hostOSVersion))
            else { return .failure(.malformedResolvedURL("invalid host OS version in endpoint")) }
            endpoint = expanded
        }
        for identity in recipe.identities {
            guard let resolved = identity.resolve(endpoint) else {
                return .failure(.notApplicable("no device identity at \(identity.displayPath)"))
            }
            endpoint = resolved
        }

        if case .installedVersionJSONURL(let parameter) = recipe.mode, let installedVersion {
            guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
                return .failure(.malformedResolvedURL("invalid installed-version endpoint"))
            }
            var items = components.queryItems ?? []
            items.removeAll { $0.name == parameter }
            items.append(URLQueryItem(name: parameter, value: installedVersion))
            components.queryItems = items
            // The vendor parses its query as form data, where + means a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
            guard let resolved = components.url else {
                return .failure(.malformedResolvedURL("invalid installed-version query"))
            }
            endpoint = resolved
        }

        var provenance: ProbeIdentity.Provenance?
        if let track = recipe.track {
            if let override = trackOverride {
                guard let resolved = track.selector.resolve(endpoint, substituting: override)
                else {
                    return .failure(.notApplicable(
                        "'\(override)' is not a value \(recipe.bundleID)'s track accepts"))
                }
                endpoint = resolved
                provenance = nil
            } else {
                guard let resolved = track.selector.resolved(endpoint) else {
                    return .failure(.notApplicable(
                        "no rollout track at \(track.selector.displayPath)"))
                }
                endpoint = resolved.url
                provenance = resolved.provenance
            }
        }
        return .success(ResolvedEndpoint(url: endpoint, trackProvenance: provenance))
    }

    /// The per-mode fetch half of a probe, with each `return nil` in the original
    /// replaced by the specific reason it happened.
    private func fetchBody(
        _ recipe: VendorProbeRecipe, installedVersion: String?
    ) async -> Result<FetchedBody, ProbeFailure> {
        switch resolveEndpoint(recipe, installedVersion: installedVersion) {
        case .failure(let failure): return .failure(failure)
        case .success(let resolved): return await fetchBody(recipe, endpoint: resolved.url)
        }
    }

    /// `fetchBody` against an endpoint whose placeholders are already expanded.
    private func fetchBody(
        _ recipe: VendorProbeRecipe, endpoint: URL
    ) async -> Result<FetchedBody, ProbeFailure> {
        switch recipe.mode {
        // `.redirectArchiveInfoPlist` fetches exactly this; the archive read comes
        // after `versionPattern` has accepted the filename (`probeOutcome`).
        case .redirectFilename, .redirectArchiveInfoPlist:
            var request = URLRequest(url: endpoint)
            request.timeoutInterval = 15
            request.cachePolicy = URLRequest.versionFeedCachePolicy
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            Self.apply(recipe.requestHeaders, to: &request)

            if recipe.followRedirects {
                // HEAD + follow: the version lives in the final resolved URL's
                // filename (e.g. "ToDesk_4.7.6.0.dmg").
                request.httpMethod = "HEAD"
                let response: URLResponse
                do { (_, response) = try await session.versionFeedData(
                    for: request, label: "VendorProbe HEAD \(recipe.bundleID)") }
                catch { return .failure(Self.transportFailure(error)) }
                guard let http = response as? HTTPURLResponse else {
                    return .failure(.nonHTTPResponse)
                }
                guard (200..<400).contains(http.statusCode) else {
                    return .failure(.httpStatus(http.statusCode))
                }
                guard let finalURL = response.url else {
                    return .failure(.malformedResolvedURL("response carried no final URL"))
                }
                return .success(FetchedBody(
                    text: finalURL.lastPathComponent, resolvedDownload: finalURL,
                    status: http.statusCode))
            } else {
                // GET + don't follow: read the version out of the 3xx `Location`
                // header itself (following would just download the target). Some
                // endpoints — e.g. Claude's `dmg/latest/redirect` — 307 only on
                // GET, reject HEAD with 405, and expose the version nowhere but
                // the Location path, so `text` is the full redirect target.
                request.httpMethod = "GET"
                let response: URLResponse
                do { (_, response) = try await Self.noRedirectSession.versionFeedData(
                    for: request, label: "VendorProbe redirect \(recipe.bundleID)") }
                catch { return .failure(Self.transportFailure(error)) }
                guard let http = response as? HTTPURLResponse else {
                    return .failure(.nonHTTPResponse)
                }
                guard (300..<400).contains(http.statusCode) else {
                    return .failure(.httpStatus(http.statusCode))
                }
                guard let location = http.value(forHTTPHeaderField: "Location") else {
                    return .failure(.redirectMissingLocation)
                }
                guard let finalURL = URL(string: location, relativeTo: endpoint)?.absoluteURL
                else {
                    let detail = recipe.bundleID == com_netease_uuremote.bundleID ? "redacted redirect" : location
                    return .failure(.malformedResolvedURL(detail))
                }
                return .success(FetchedBody(
                    text: finalURL.absoluteString, resolvedDownload: finalURL,
                    status: http.statusCode))
            }

        case .responseBody, .hostCompatibleEntries, .installedVersionJSONURL, .longbridgeManifest,
             .opencodeRuneManifest, .sillNightlyManifest, .dockerAppcast, .jetBrainsIdeaEAP:
            return await fetchResponseBody(recipe, endpoint: endpoint)

        case .flatPackageMetadata:
            do {
                let head = try await Self.archiveBytes(
                    endpoint, .span(0, FlatPackageMetadata.headerLength - 1),
                    headers: recipe.requestHeaders, session: session)
                func fetch(_ start: Int, _ end: Int) async throws -> Data {
                    let chunk = try await Self.archiveBytes(
                        endpoint, .span(start, end), headers: recipe.requestHeaders, session: session)
                    guard chunk.identity == head.identity, chunk.totalLength == head.totalLength else {
                        throw RemoteZipEntry.ArchiveChanged(detail: "the package changed between range reads")
                    }
                    return chunk.data
                }
                let metadata = try await FlatPackageMetadata(header: head.data, fetch: fetch)
                guard let bytes = try await metadata.member(named: "PackageInfo", fetch: fetch),
                      let xml = String(data: bytes, encoding: .utf8) else {
                    return .failure(.archiveExtractionFailed("package has no readable PackageInfo"))
                }
                return .success(FetchedBody(text: xml, resolvedDownload: nil, status: 206))
            } catch let changed as RemoteZipEntry.ArchiveChanged {
                return .failure(.archiveChangedDuringRead(changed.detail))
            } catch let unreadable as FlatPackageMetadata.Unreadable {
                return .failure(.archiveExtractionFailed(unreadable.detail))
            } catch let refused as ArchiveRangeRefused {
                if (200..<300).contains(refused.status) {
                    return .failure(.archiveExtractionFailed(refused.detail))
                }
                return .failure(.httpStatus(refused.status))
            } catch {
                return .failure(Self.transportFailure(error))
            }

        case .versionedDirectory(let pattern):
            guard recipe.requestBody == nil, endpoint.hasDirectoryPath,
                  endpoint.query == nil, endpoint.fragment == nil else {
                return .failure(.malformedResolvedURL("versioned directory requires a GET directory endpoint"))
            }
            let index: FetchedBody
            switch await fetchResponseBody(recipe, endpoint: endpoint) {
            case .failure(let failure): return .failure(failure)
            case .success(let body): index = body
            }
            guard let child = Self.highestVersionedDirectory(
                in: index.text, pattern: pattern, root: endpoint) else {
                return .failure(.versionPatternNoMatch(sampleBytes: index.text.utf8.count))
            }
            let listing = await fetchResponseBody(recipe, endpoint: child)
            if case .success(let body) = listing,
               recipe.entryStartPattern != nil, scopedBody(recipe, body.text).fellBack {
                return .failure(.versionPatternNoMatch(sampleBytes: body.text.utf8.count))
            }
            return listing

        case .linkedReleasePage(let linkPattern):
            switch await fetchResponseBody(recipe, endpoint: endpoint) {
            case .failure(let failure):
                return .failure(failure)
            case .success(let index):
                guard let path = VendorProbeRecipe.extractVersion(from: index.text, pattern: linkPattern),
                      let page = URL(string: path, relativeTo: endpoint)?.absoluteURL,
                      CrossHostCredentialStripper.sameOrigin(endpoint, page) else {
                    return .failure(.versionPatternNoMatch(sampleBytes: index.text.utf8.count))
                }
                return await fetchResponseBody(recipe, endpoint: page)
            }

        case .zipEntryPlist(let entry, let key):
            // The version lives in a bundled Info.plist inside a (small) zip —
            // see `Mode.zipEntryPlist`. We extract the one entry and read `key`;
            // `text` becomes that value so the shared `versionPattern` validates
            // it exactly like any other mode.
            return await zipEntryPlistValue(url: endpoint, entry: entry, key: key)
                .map { FetchedBody(
                    text: $0, resolvedDownload: recipe.downloadURL ?? recipe.url,
                    status: nil) }
        }
    }

    /// Shared GET/POST body path: both directory requests retain the same cache
    /// policy, request headers, retry accounting and cancellation behavior.
    private func fetchResponseBody(
        _ recipe: VendorProbeRecipe, endpoint: URL
    ) async -> Result<FetchedBody, ProbeFailure> {
        if recipe.requestBody?.echoedField != nil, let echoedFields {
            do {
                return try await echoedFields.withAssignment {
                    await requestResponseBody(recipe, endpoint: endpoint)
                }
            } catch { return .failure(Self.transportFailure(error)) }
        }
        return await requestResponseBody(recipe, endpoint: endpoint)
    }

    private func requestResponseBody(
        _ recipe: VendorProbeRecipe, endpoint: URL
    ) async -> Result<FetchedBody, ProbeFailure> {
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        Self.apply(recipe.requestHeaders, to: &request)
        // An update service that only answers a POST (Omaha). The body is
        // fixed by the recipe — nothing about this machine goes into it —
        // except an echoed field, which carries back what the service itself
        // assigned last time (`RequestBody.EchoedField`).
        if let body = recipe.requestBody {
            request.httpMethod = "POST"
            var json = body.json
            if let field = body.echoedField {
                json = field.body(json, stored: await echoedFields?.value(for: recipe.recipeID))
            }
            request.httpBody = Data(json.utf8)
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        }

        // When not following redirects we want the 3xx itself (its small body
        // / Location), so widen the accepted range and use the blocking session.
        let activeSession = recipe.followRedirects ? session : Self.noRedirectSession
        let okRange = recipe.followRedirects ? (200..<300) : (200..<400)
        // A vendor that reports its own outage inside a 200 gets the same one
        // retry a gateway 5xx gets, through the same helper — so the delay, the
        // "never retry a POST" guard and the sweep's request tally stay in one
        // place instead of growing a second copy here. Nil for every recipe that
        // declares no envelope, which is all of them but CapCut's: the predicate
        // is not built and `versionFeedData` never consults it.
        var transientBody: (@Sendable (Data) -> Bool)?
        if recipe.transientBodyPattern != nil {
            transientBody = { data in
                recipe.matchesTransientBody(String(decoding: data, as: UTF8.self))
            }
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await activeSession.versionFeedData(
            for: request, label: "VendorProbe \(recipe.bundleID)",
            retryableBody: transientBody) }
        catch { return .failure(Self.transportFailure(error)) }
        guard let http = response as? HTTPURLResponse else {
            return .failure(.nonHTTPResponse)
        }
        guard okRange.contains(http.statusCode) else {
            return .failure(.httpStatus(http.statusCode))
        }
        if case .installedVersionJSONURL = recipe.mode {
            switch http.statusCode {
            case 200:
                guard let offer = try? JSONDecoder().decode(UpdateURLResponse.self, from: data) else {
                    return .failure(.versionPatternNoMatch(sampleBytes: data.count))
                }
                return .success(FetchedBody(text: offer.url, resolvedDownload: nil, status: 200))
            case 204:
                return .success(FetchedBody(text: "", resolvedDownload: nil, status: 204))
            default:
                return .failure(.httpStatus(http.statusCode))
            }
        }
        if case .dockerAppcast = recipe.mode, http.url != endpoint {
            return .failure(.malformedResolvedURL("Docker appcast redirected from its channel endpoint"))
        }
        let text = String(decoding: data, as: UTF8.self)
        // Stored before the reply is even parsed: the assignment is a fact
        // about the service's state whatever this recipe goes on to make of
        // the rest, and the next request must carry it either way.
        if let field = recipe.requestBody?.echoedField, let echoedFields {
            if let assigned = field.assigned(in: text) {
                await echoedFields.record(assigned, for: recipe.recipeID)
            } else if VendorProbeRecipe.extractVersion(
                from: text, pattern: field.responsePattern) != nil {
                // The reply named a value and we refused it. Nothing is
                // stored, so every request goes on being asked as a fresh
                // client — #1621 again, silently, unless this is said. The
                // value itself stays out of the log.
                Log.source.error(
                    "\(recipe.recipeID, privacy: .public): the reply assigned a \(field.placeholder, privacy: .public) value that fails the recipe's validation; it was not stored")
            }
        }
        return .success(FetchedBody(
            text: text,
            resolvedDownload: recipe.downloadURL ?? recipe.url,
            status: http.statusCode))
    }

    /// Version-order the index, never its lexical/page order. Captured links are
    /// untrusted: only a literal immediate child is allowed, with no URL syntax,
    /// encoded separators, dot traversal, query or fragment. A malformed matched
    /// entry refuses the index rather than silently selecting an older release.
    static func highestVersionedDirectory(in text: String, pattern: String, root: URL) -> URL? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              regex.numberOfCaptureGroups == 2 else { return nil }
        let ns = text as NSString
        var best: (path: String, version: String)?
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.range(at: 1).location != NSNotFound,
                  match.range(at: 2).location != NSNotFound else { return nil }
            let path = ns.substring(with: match.range(at: 1))
            let version = ns.substring(with: match.range(at: 2))
            guard path.range(of: #"^[A-Za-z0-9_-][A-Za-z0-9._-]*/$"#, options: .regularExpression) != nil,
                  version.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil else { return nil }
            if best == nil || VersionComparator.isNewer(version, than: best!.version) {
                best = (path, version)
            }
        }
        guard let best else { return nil }
        return root.appendingPathComponent(String(best.path.dropLast()), isDirectory: true)
    }

    /// Layer a recipe's own headers over the defaults set just above, so a recipe
    /// can override even `User-Agent` (SourceForge 403s the browser-like default
    /// — see `VendorProbeRecipe.requestHeaders`).
    /// What one reachability probe of a resolved installer URL concluded.
    enum InstallURLReachability: Sendable, Equatable {
        case ok
        /// The vendor answered 4xx to both a HEAD and a ranged GET.
        case gone(status: Int?)
        case authorizationFailed(status: Int?)
        /// 5xx/429, or the request never completed. The vendor's problem, not
        /// the recipe's — aged by the same machinery as `installURLTransient`.
        case transient(status: Int?)
    }

    /// The verdict a reachability result carries into the sweep, or nil when the
    /// URL is fine.
    ///
    /// Pulled out as a pure function on purpose: the probe itself can only be
    /// exercised over a live socket, and a mapping that decides whether an issue
    /// gets filed should be checkable without one.
    static func warning(
        for result: InstallURLReachability, host: String? = nil
    ) -> ProbeWarning? {
        switch result {
        case .ok: return nil
        case .gone(let status): return .installURLNotFound(status: status, host: host)
        case .authorizationFailed(let status): return .installURLAuthorizationFailed(status: status)
        case .transient(let status): return .installURLTransient(status: status)
        }
    }

    /// Ask whether a resolved installer URL is still served, without downloading
    /// it. Sweep-only: see `probeDiagnostic(_:checkingInstallURL:)`.
    ///
    /// Two requests deep on purpose. A bare HEAD is not enough evidence to accuse
    /// a vendor of moving an artifact: some download hosts answer HEAD with 403 or
    /// 405 and serve the same URL perfectly to a GET, so a HEAD-only rule would
    /// file issues against recipes that work. So a 4xx HEAD is downgraded to a
    /// question, and a ranged GET answers it — `bytes=0-0` because these URLs are
    /// installers and a plain GET would pull hundreds of megabytes per recipe per
    /// sweep.
    ///
    /// A server that ignores `Range` and starts streaming the whole file is
    /// handled by taking the response head from `bytes(for:)` and cancelling the
    /// task before the stream is ever iterated, so the body is never read.
    ///
    /// The request must be byte-for-byte the request `Downloader` would make, or
    /// it is not answering the question. That is not a nicety — it is the one
    /// thing this method got wrong first, and the mistake was invisible in a
    /// curl spot check:
    ///
    /// Probing with this type's browser-like `userAgent` (right for VERSION
    /// endpoints, several of which reject unfamiliar agents) accused TigerVNC
    /// and GrandPerspective of losing their installers. Both were fine.
    /// SourceForge's edge answers **403 to a browser-like UA and 200 to
    /// `DuoUpdater/0.1`** — the reverse of the usual WAF, measured 2026-08-30 on
    /// the same URL in the same second with the UA as the only variable — and
    /// `Downloader` sends `DuoUpdater/0.1`. So the download works and the probe
    /// said it was gone.
    ///
    /// Hence: mirror `Downloader.swift` — its UA, its `Accept-Encoding: identity`
    /// — and then `spec.requestHeaders`, which is what it layers on top and what
    /// carries the per-vendor WAF workarounds — in the registry today that is
    /// Oray's `Referer`, and nothing else. (Not Alcove's `Authorization`: that
    /// lives on `RemoteVersion.downloadHeaders` in a source that is in no
    /// registry and never swept, so it does not reach here and does not need to.)
    /// Deliberately NOT `recipe.requestHeaders`: those belong to
    /// the version endpoint and the downloader never sends them, so honouring
    /// them here would make the probe pass URLs the real install cannot fetch.
    func installURLReachability(
        _ url: URL, spec: VendorInstallSpec
    ) async -> InstallURLReachability {
        let requestURL: URL
        do {
            requestURL = try await com_tencent_qq.authorizedAssetURL(
                url, session: session, purpose: .versionCheck)
        } catch com_tencent_qq.AssetAuthorizationError.httpStatus(let status) {
            return status == 429 || status >= 500
                ? .transient(status: status) : .authorizationFailed(status: status)
        } catch com_tencent_qq.AssetAuthorizationError.invalidResponse {
            return .authorizationFailed(status: nil)
        } catch {
            return .transient(status: nil)
        }
        func request(_ method: String, range: Bool) -> URLRequest {
            var request = URLRequest(url: requestURL)
            request.httpMethod = method
            request.timeoutInterval = 20
            request.cachePolicy = URLRequest.versionFeedCachePolicy
            request.setValue(Downloader.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if range { request.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
            Self.apply(spec.requestHeaders, to: &request)
            return request
        }

        var lastStatus: Int?
        let cooldowns = HTTPRetryAfter.cooldowns
        let headRequest = request("HEAD", range: false)
        let rangeRequest = request("GET", range: true)
        if let failure = cooldowns.failure(for: headRequest, in: session) { return .transient(status: failure.statusCode) }
        // A known cooling fallback also ends this composite probe before its
        // HEAD: a new scan must not keep paying a method-refusal request while
        // the range check it would need is still unavailable.
        if let failure = cooldowns.failure(for: rangeRequest, in: session) { return .transient(status: failure.statusCode) }
        // Same shape as the `.redirect` resolve above: retry the transient kinds a
        // few times before believing them, so one 502 in a burst does not cost a
        // recipe its green.
        for attempt in Self.redirectRetryBackoff.indices {
            guard !Task.isCancelled else { return .transient(status: lastStatus) }
            let pause = Self.redirectRetryBackoff[attempt]
            if pause > 0 {
                do { try await Task.sleep(for: .seconds(pause)) }
                catch { return .transient(status: lastStatus) }
            }
            guard !Task.isCancelled else { return .transient(status: lastStatus) }
            if let failure = cooldowns.failure(for: headRequest, in: session) { return .transient(status: failure.statusCode) }
            guard let (_, response) = try? await session.countedData(
                for: headRequest, purpose: .versionCheck),
                  let http = response as? HTTPURLResponse
            else { lastStatus = nil; continue }
            lastStatus = http.statusCode
            cooldowns.observe(http, for: headRequest, in: session)
            if (200..<400).contains(http.statusCode) { return .ok }
            if Self.isTransientStatus(http.statusCode) {
                guard Self.permitsInstallRetry(http, afterAttempt: attempt) else {
                    return .transient(status: lastStatus)
                }
                continue
            }
            // A server/capability failure is not evidence that the artifact is
            // gone, but another identical request cannot repair it either.
            if http.statusCode >= 500 || http.statusCode == 416 {
                return .transient(status: lastStatus)
            }
            // The HEAD→GET fallback has no scheduled pause. Respect a positive
            // Retry-After here too instead of changing methods and asking early.
            guard cooldowns.permitsRetry(http, after: .zero), !Task.isCancelled else {
                return .transient(status: lastStatus)
            }
            if let failure = cooldowns.failure(for: rangeRequest, in: session) { return .transient(status: failure.statusCode) }

            // 4xx. Could be a real 404, could be a host that simply refuses HEAD.
            //
            // `countedBytes`, not `countedData`: this returns once the response HEAD
            // is in, leaving the body unread, and we cancel before touching the
            // stream. `countedData` buffers the whole response first — so a host
            // that answers 4xx to HEAD and then IGNORES `Range` would have pulled
            // an entire installer into memory, which is both a hundreds-of-MB
            // stall and a straight violation of this sweep's "never downloads an
            // installer" contract (`Verify.swift`'s header).
            guard let (stream, ranged) = try? await session.countedBytes(
                    for: rangeRequest, purpose: .versionCheck),
                  let rangedHTTP = ranged as? HTTPURLResponse
            else {
                // No answer at all. NOT `.gone`: the asymmetry matters, because
                // `.gone` files a public issue accusing a vendor of deleting an
                // artifact. A timeout, a reset or a TLS failure here is the same
                // event the HEAD path above treats as transient, and the honest
                // verdict for "we never got an answer" is that we do not know.
                // `lastStatus` still holds the HEAD's status for the report.
                continue
            }
            stream.task.cancel()
            cooldowns.observe(rangedHTTP, for: rangeRequest, in: session)
            if (200..<400).contains(rangedHTTP.statusCode) { return .ok }
            if Self.isTransientStatus(rangedHTTP.statusCode) {
                lastStatus = rangedHTTP.statusCode
                guard Self.permitsInstallRetry(rangedHTTP, afterAttempt: attempt) else {
                    return .transient(status: lastStatus)
                }
                continue
            }
            // 416 means the range was refused, not that the artifact is missing —
            // the URL plainly exists to have rejected a range against it. 501 is
            // the same answer from a server that will not implement `Range` at
            // all. Either way this probe has run out of ways to ask, and guessing
            // "deleted" from a Range complaint is exactly the false accusation the
            // GET fallback exists to prevent.
            if rangedHTTP.statusCode == 416 || rangedHTTP.statusCode >= 500 {
                return .transient(status: rangedHTTP.statusCode)
            }
            return .gone(status: rangedHTTP.statusCode)
        }
        return .transient(status: lastStatus)
    }

    private static func permitsInstallRetry(_ response: HTTPURLResponse, afterAttempt attempt: Int) -> Bool {
        let next = attempt + 1
        guard redirectRetryBackoff.indices.contains(next) else { return false }
        return HTTPRetryAfter.cooldowns.permitsRetry(response, after: .seconds(redirectRetryBackoff[next]))
    }

    private static func apply(_ headers: [String: String], to request: inout URLRequest) {
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
    }

    /// Classify a thrown networking error. `URLError` covers DNS, TLS, timeouts
    /// and dropped connections — all "try again", never "fix the recipe".
    private static func transportFailure(_ error: Error) -> ProbeFailure {
        let urlError = error as? URLError
        return .transport(
            urlErrorCode: urlError?.errorCode ?? (error as NSError).code,
            urlError?.localizedDescription ?? error.localizedDescription)
    }

    /// Assemble the `RemoteVersion` a recipe yields from an already-extracted
    /// version (and, when installing, a resolved download plan). Pure and offline
    /// so the version-routing contract — in particular `versionIsBuild`, which
    /// decides whether the engine compares against the installed marketing or
    /// build version — is unit-testable without hitting the network.
    static func makeRemoteVersion(
        recipe: VendorProbeRecipe,
        version: String,
        install spec: VendorInstallSpec?,
        plan: (url: URL, checksum: String?)?,
        resolvedDownload: URL?,
        display: String? = nil,
        publishedAt: Date? = nil,
        vendorDay: Date? = nil,
        deltas: [DeltaPatch] = [],
        myGoSignature: MyGoSignature? = nil,
        bundle: VersionSide? = nil,
        lineage: BuildLineage? = nil
    ) -> RemoteVersion {
        // A build-number recipe routes the value into `version` (compared against
        // the installed `CFBundleVersion`); `shortVersion` stays nil so a build
        // string can never be mismatched against a shorter marketing version —
        // UNLESS the recipe supplies an explicit display string (a clean marketing
        // version), in which case it rides in `shortVersion` for the UI only. The
        // engine still compares builds: `evaluate` prefers `version` whenever the
        // installed app has a `buildVersion`, which a `versionIsBuild` app always
        // does — so a display marketing string here never drives the comparison.
        //
        // A `bundle` pair replaces both: it carries the app's own marketing
        // version and build, either from its Info.plist or from Docker's appcast.
        let shortVersion = bundle.map(\.marketing) ?? (recipe.versionIsBuild ? display : version)
        // The Xmind redirect names both the exact bundle marketing version and
        // the archive timestamp. A later repack cannot demote the marketing version.
        let requiresExactPackageVersion = switch recipe.mode {
        case .opencodeRuneManifest, .sillNightlyManifest: true
        default:
            // Rolling DMGs can lag the website's advertised version.
            // The release named by a download page or enclosure must match the sealed payload.
            recipe.bundleID == com_peacockmedia_integrity.bundleID
                || recipe.bundleID == com_baidu_inputmethod_BaiduIM.bundleID
                || recipe.bundleID == com_quark_clouddrive_desktop.bundleID
                || recipe.bundleID == com_github_wox.bundleID
                || recipe.bundleID == com_gemd_iting.bundleID
                || recipe.bundleID == com_quark_desktop.bundleID
                || recipe.bundleID == com_tencent_yuanbao.bundleID
                || recipe.bundleID == dev_kdrag0n_MacVirt.bundleID
                || recipe.bundleID == com_yuque_app.bundleID
                || recipe.bundleID == com_cmic_mcloudformacosv2.bundleID
                || recipe.bundleID == com_tencent_Foxmail.bundleID
                || recipe.bundleID == FeishuBuild.bundleID
                || recipe.bundleID == org_freedownloadmanager_fdm6.bundleID
                || recipe.bundleID == com_dejal_timeout.bundleID
                || recipe.bundleID == com_mac123_mfy.bundleID
                || recipe.bundleID == com_seafile_seafile_client.bundleID
                || recipe.bundleID == jp_plentycom_app_SteerMouse.bundleID
                || recipe.bundleID == jp_plentycom_CursorSense_app.bundleID
                || recipe.bundleID == info_pkpk_inkdrop.bundleID
                || recipe.bundleID == com_stairways_keyboardmaestro_editor.bundleID
                || recipe.bundleID == com_omnigroup_OmniDiskSweeper.bundleID
                || recipe.bundleID == com_jinghaoshe_qspace_pro.bundleID
                || recipe.bundleID == com_titanium_OnyX.bundleID
                || recipe.bundleID == com_syntevo_smartgit.bundleID
                || recipe.bundleID == so_cape_app.bundleID
        }
        let marketingMatchesBundle = bundle != nil || requiresExactPackageVersion
            || (recipe.bundleID == net_xmind_vana_app.bundleID && display != nil)
        // A `headBuildPattern` recipe keeps its marketing version in `shortVersion`
        // and puts the head's build id beside it; that id is the one `lineage`
        // lists (`BuildLineage.head`), set by the caller from the same entry.
        let headBuild = recipe.headBuildPattern != nil ? lineage?.newestFirst.first : nil
        let buildVersion = bundle.map(\.build) ?? headBuild ?? (recipe.versionIsBuild ? version : nil)
        // Only meaningful alongside a build. A detection-only marketing answer is
        // in no build namespace at all, and stamping one on it would let a future
        // reader think the comparison was namespaced when it wasn't.
        let namespace: InstalledApp.BuildNamespace =
            recipe.versionIsBuild || headBuild != nil ? recipe.buildNamespace : .bundle

        let page: URL? = if case .hostCompatibleEntries(let base) = recipe.mode {
            base.hasDirectoryPath ? base.appendingPathComponent(version, isDirectory: true) : base
        } else {
            recipe.downloadURL
        }

        let sha512: String? = switch spec?.checksumFormat {
        case .sha512Base64: plan?.checksum
        case .sha512Hex: plan?.checksum.flatMap(SHA512Checksum.base64(fromHex:))
        case .sha256Hex, nil: nil
        }
        if let spec, let plan,
           spec.installerApp == nil || plan.checksum != nil,
           spec.checksumFormat != .sha512Hex || sha512 != nil {
            return RemoteVersion(
                shortVersion: shortVersion,
                version: buildVersion,
                buildNamespace: namespace,
                marketingMatchesBundle: marketingMatchesBundle,
                downloadURL: plan.url,
                // The install plan's URL is the artifact we fetch — handing it to
                // a browser downloads a pkg instead of opening a page. Keep the
                // curated human-facing page for "Open page" (ToDesk, UU Remote).
                pageURL: page,
                sourceName: sourceName,
                requiresManualInstaller: spec.kind == .pkg || spec.installerApp != nil,
                vendorInstallerKind: spec.kind,
                vendorInstallerApp: spec.installerApp,
                requiresExactPackageVersion: requiresExactPackageVersion,
                expectedSHA512: sha512,
                expectedSHA256: spec.checksumFormat == .sha256Hex ? plan.checksum : nil,
                myGoSignature: myGoSignature,
                nestedArchivePath: spec.nestedArchivePath,
                contentsArchivePattern: spec.contentsArchivePattern,
                downloadHeaders: spec.requestHeaders,
                changelogURL: recipe.changelogURL,
                publishedAt: publishedAt,
                vendorDay: vendorDay,
                // Only on the installable branch: a patch is an alternative route
                // to an artifact we are going to fetch, so it is meaningless on a
                // detection-only result that has no artifact to begin with.
                deltas: deltas,
                // On BOTH branches: a lineage recipe's remote without its lineage
                // would be ordered by `VersionComparator` — see `BuildLineage`.
                buildLineage: lineage
            )
        }

        return RemoteVersion(
            shortVersion: shortVersion,
            version: buildVersion,
            buildNamespace: namespace,
            marketingMatchesBundle: marketingMatchesBundle,
            downloadURL: page ?? resolvedDownload,
            // `resolvedDownload` can be an API or artifact redirect. Only use
            // the curated download page for "Open page".
            pageURL: page,
            sourceName: sourceName,
            // No install spec: detection only — the user downloads by hand.
            requiresManualInstaller: true,
            changelogURL: recipe.changelogURL,
            publishedAt: publishedAt,
            vendorDay: vendorDay,
            buildLineage: lineage
        )
    }

    /// Fetch a recipe's `buildLineage` document. Same request shape as a
    /// `.responseBody` probe — the recipe's headers, the version-feed cache
    /// policy, the one gateway retry — so the lineage is asked exactly the way the
    /// version was. The cache policy matters more here than anywhere: the lineage
    /// is a whole release history (Superconductor's is ~850 KB), and the vendor
    /// answers a revalidation with 304 (measured 2026-09-10), so a copy still in
    /// the memory cache costs a few hundred bytes. Whether it is still there at the
    /// next check was not measured.
    ///
    /// Every failure is wrapped in `.buildLineageUnavailable`, so nothing
    /// downstream can mistake it for the version endpoint's.
    private func fetchLineage(
        _ spec: VendorProbeRecipe.BuildLineageSpec, recipe: VendorProbeRecipe
    ) async -> Result<String, ProbeFailure> {
        var request = URLRequest(url: spec.url)
        request.timeoutInterval = 15
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        Self.apply(recipe.requestHeaders, to: &request)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.versionFeedData(
            for: request, label: "VendorProbe lineage \(recipe.bundleID)") }
        catch { return .failure(.buildLineageUnavailable(Self.transportFailure(error))) }
        guard let http = response as? HTTPURLResponse else {
            return .failure(.buildLineageUnavailable(.nonHTTPResponse))
        }
        guard (200..<300).contains(http.statusCode) else {
            return .failure(.buildLineageUnavailable(.httpStatus(http.statusCode)))
        }
        return .success(String(decoding: data, as: UTF8.self))
    }

    /// Resolve an install spec into a concrete (url, checksum) pair. The body is
    /// the probe response we already fetched, reused for `bodyPattern` extraction.
    private func resolveInstall(
        _ spec: VendorInstallSpec, body: String, version: String
    ) async throws -> (url: URL, checksum: String?)? {
        let checksum = spec.checksumPattern.flatMap { template in
            let pattern = template.replacingOccurrences(
                of: "{version}", with: NSRegularExpression.escapedPattern(for: version))
            return VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
        }

        switch spec.urlSource {
        case .fixed(let url):
            return (Self.preferHTTPS(url), checksum)

        case .versionTemplate(let template):
            // `version` is what the probe resolved (after `selectHighest`), so the
            // URL always names the release that was actually compared.
            let filled = template.replacingOccurrences(of: "{version}", with: version)
            guard let url = URL(string: filled) else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .bodyPattern(let pattern):
            guard
                let raw = VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
            else { return nil }
            let decoded = spec.installerApp == nil ? raw : raw.replacingOccurrences(of: #"\/"#, with: "/")
            guard let url = URL(string: decoded) else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .bodyPatternLast(let pattern):
            guard
                let raw = VendorProbeRecipe.lastMatch(from: body, pattern: pattern),
                let url = URL(string: raw)
            else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .bodyPatternHighestVersioned(let pattern):
            guard
                let raw = VendorProbeRecipe.highestVersionedURL(from: body, pattern: pattern),
                let url = URL(string: raw)
            else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .bodyPatternRelative(let pattern, let base):
            guard
                let raw = VendorProbeRecipe.extractVersion(from: body, pattern: pattern),
                let url = URL(string: raw, relativeTo: base)?.absoluteURL
            else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .bodyTemplate(let template, let fields):
            var filled = template
            for (i, pattern) in fields.enumerated() {
                guard let value = VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
                else { return nil }
                filled = filled.replacingOccurrences(of: "{\(i)}", with: value)
            }
            guard let url = URL(string: filled) else { return nil }
            return (Self.preferHTTPS(url), checksum)

        case .redirect(let url):
            // The app's periodic check does not follow it: `Downloader` will, at
            // the moment the user presses Update, and it is the only moment the
            // answer is wanted. See the `resolvesInstallRedirects` property for the
            // measurement and for why nothing downstream needs the landing url.
            //
            // The entry url still goes through `preferHTTPS` — same treatment the
            // resolved one gets below, and `Downloader` re-checks every hop.
            //
            // ⚠️ A `.redirect` spec must not rely on `requestHeaders` reaching the
            // server that serves the bytes. Deferring means the download now STARTS
            // at this entry and crosses a host boundary to reach the artifact, and
            // `Downloader` strips `Authorization` / `Cookie` / `Proxy-Authorization`
            // on any cross-host hop — where before, it fetched the already-resolved
            // artifact url directly and made no hop at all. No `.redirect` spec
            // declares `requestHeaders` today (checked 2026-09-16, all 27), so this
            // is a trap for the next one rather than a live bug; a vendor that
            // needs a credential on its artifact wants `.bodyPattern` or
            // `.versionTemplate`, which resolve without a hop. (`Referer`, the one
            // such header in the registry today — AweSun — is not stripped, so the
            // symptom would vary by vendor rather than fail cleanly.)
            guard resolvesInstallRedirects else { return (Self.preferHTTPS(url), checksum) }
            // The only install source that makes its own request, so it is the only
            // one that can fail for reasons that have nothing to do with the recipe.
            // `td.telegram.org` returns 502 to this HEAD in bursts — verified by
            // interleaving it with curl against the same URL in the same seconds,
            // which also came back 502, so it is the vendor and not URLSession.
            // Retry a few times, then say which kind of failure it was.
            var lastStatus: Int?
            let cooldowns = HTTPRetryAfter.cooldowns
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = 15
            request.cachePolicy = URLRequest.versionFeedCachePolicy
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            if let failure = cooldowns.failure(for: request, in: session) {
                throw TransientInstallURL(status: failure.statusCode)
            }
            for attempt in Self.redirectRetryBackoff.indices {
                guard !Task.isCancelled else { throw TransientInstallURL(status: lastStatus) }
                let pause = Self.redirectRetryBackoff[attempt]
                if pause > 0 {
                    do { try await Task.sleep(for: .seconds(pause)) }
                    catch { throw TransientInstallURL(status: lastStatus) }
                }
                guard !Task.isCancelled else { throw TransientInstallURL(status: lastStatus) }
                if let failure = cooldowns.failure(for: request, in: session) {
                    throw TransientInstallURL(status: failure.statusCode)
                }
                guard let (_, response) = try? await session.countedData(for: request, purpose: .versionCheck),
                      let http = response as? HTTPURLResponse
                else { lastStatus = nil; continue }
                lastStatus = http.statusCode
                cooldowns.observe(http, for: request, in: session)
                guard (200..<400).contains(http.statusCode) else {
                    guard Self.isTransientStatus(http.statusCode) else {
                        if http.statusCode >= 500 { throw TransientInstallURL(status: http.statusCode) }
                        return nil
                    }
                    // Even a wait that fits the *total* budget may be longer
                    // than the next pause. Stop this round instead of asking
                    // early or keeping a scan slot asleep for the vendor.
                    if !Self.permitsInstallRetry(http, afterAttempt: attempt) {
                        throw TransientInstallURL(status: http.statusCode)
                    }
                    continue
                }
                guard let finalURL = response.url else { return nil }
                return (Self.preferHTTPS(finalURL), checksum)
            }
            throw TransientInstallURL(status: lastStatus)
        }
    }

    /// Download a (small) zip and read one property-list entry's string value —
    /// the runtime behind `Mode.zipEntryPlist`. Used for vendors (Spotify) whose
    /// only cheap version surface is a stub-installer archive whose bundled app's
    /// Info.plist tracks the latest client version. Every failure degrades the
    /// probe to "unknown" rather than guessing; the `Result` says which one.
    private func zipEntryPlistValue(
        url: URL, entry: String, key: String
    ) async -> Result<String, ProbeFailure> {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.versionFeedData(
            for: request, label: "VendorProbe zip \(url.host ?? "?")") }
        catch { return .failure(Self.transportFailure(error)) }
        guard let http = response as? HTTPURLResponse else {
            return .failure(.nonHTTPResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            return .failure(.httpStatus(http.statusCode))
        }

        // The archive is already in memory, so read the entry the way the
        // `Range`-based mode does: through `RemoteZipEntry`, with the same bounds —
        // an entry larger than `maxEntryBytes`, or that inflates past the size its
        // directory declares, is refused rather than extracted.
        let plistData: Data
        do {
            plistData = try await RemoteZipEntry.read(entry, fetch: RemoteZipEntry.fetch(from: data))
        } catch let error as RemoteZipEntry.Unreadable {
            return .failure(.archiveExtractionFailed(error.detail))
        } catch {
            return .failure(.archiveExtractionFailed("cannot read '\(entry)': \(error.localizedDescription)"))
        }

        // Parse as a property list (Spotify's is a binary plist, `bplist00`) and
        // read the requested key as a string.
        guard
            let obj = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil),
            let dict = obj as? [String: Any]
        else { return .failure(.archiveExtractionFailed("'\(entry)' is not a property list")) }
        guard let value = dict[key] as? String else {
            return .failure(.plistKeyMissing(entry: entry, key: key))
        }
        return .success(value)
    }

    /// The marketing version and build of the bundle inside a remote zip, read
    /// with `Range` requests — the runtime behind `Mode.redirectArchiveInfoPlist`.
    ///
    /// Classified like the rest of the probe: a transport error or a 5xx/429 is
    /// infra, anything else a recipe fault — including a host that answers a range
    /// with the whole archive, since the recipe then cannot work at all.
    private func archiveBundleVersion(
        _ recipe: VendorProbeRecipe, artifact: URL, entry: String, marketingFromBuildPattern: String?
    ) async -> Result<VersionSide, ProbeFailure> {
        let url = Self.preferHTTPS(artifact)
        let session = self.session
        let plistData: Data
        do {
            plistData = try await RemoteZipEntry.read(entry) { range in
                try await Self.archiveBytes(url, range, headers: recipe.requestHeaders, session: session)
            }
        } catch let error as RemoteZipEntry.Unreadable {
            return .failure(.archiveExtractionFailed(error.detail))
        } catch let error as RemoteZipEntry.ArchiveChanged {
            return .failure(.archiveChangedDuringRead(error.detail))
        } catch let error as ArchiveRangeRefused {
            // 5xx/429 stay a status, so they classify as infra. Anything else is
            // worded as the ARCHIVE's answer: a bare `.httpStatus` would be reported
            // against `recipe.url`'s host, which answered its redirect just fine.
            return .failure((error.status >= 500 || error.status == 429)
                ? .httpStatus(error.status)
                : .archiveExtractionFailed(error.detail))
        } catch {
            return .failure(Self.transportFailure(error))
        }

        guard
            let object = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil),
            let plist = object as? [String: Any]
        else { return .failure(.archiveExtractionFailed("'\(entry)' is not a property list")) }
        guard let identifier = plist["CFBundleIdentifier"] as? String else {
            return .failure(.plistKeyMissing(entry: entry, key: "CFBundleIdentifier"))
        }
        // The recipe names the app it covers; an archive holding a different one
        // (a renamed product, a bundled helper listed at this path) says nothing
        // about that app's version.
        guard identifier == recipe.bundleID else {
            return .failure(.archiveExtractionFailed(
                "'\(entry)' is \(identifier), not \(recipe.bundleID)"))
        }
        guard let marketing = VersionSide.plistVersionField(plist["CFBundleShortVersionString"]) else {
            return .failure(.plistKeyMissing(entry: entry, key: "CFBundleShortVersionString"))
        }
        guard let build = VersionSide.plistVersionField(plist["CFBundleVersion"]) else {
            return .failure(.plistKeyMissing(entry: entry, key: "CFBundleVersion"))
        }
        if let pattern = marketingFromBuildPattern,
           VendorProbeRecipe.extractVersion(from: build, pattern: pattern) != marketing {
            return .failure(.archiveExtractionFailed(
                "'\(entry)' has an unexpected build format or a mismatched marketing version"))
        }
        return .success(VersionSide(marketing: marketing, build: build))
    }

    /// A range the host did not answer with `206 Partial Content` (or a 206 that
    /// does not describe the bytes asked for).
    struct ArchiveRangeRefused: Error {
        let status: Int
        let detail: String
    }

    /// One `RemoteZipEntry.Fetch`: exactly the requested bytes, or an error.
    ///
    /// `countedBytes`, not `countedData`, for `PackageArchitectureProbe.bytes`'s
    /// reason: a host that ignores `Range` answers 200 with the whole archive,
    /// and `countedData` would have it in memory before anything could refuse it.
    /// Here the status is checked on the response head and the stream is dropped
    /// unread. `Accept-Encoding: identity` because a range of a compressed
    /// transfer is a range of different bytes; no cache, because a cached 200 is
    /// not a range.
    ///
    /// A gateway 5xx gets the one retry `versionFeedData` gives every other probe
    /// request, counted the same way — without it each of these reads would be a
    /// new place where a single edge hiccup turns the row red.
    static func archiveBytes(
        _ url: URL, _ range: RemoteZipEntry.ByteRange, headers: [String: String],
        session: URLSession, retryDelay: Duration = URLSession.gatewayRetryDelay
    ) async throws -> RemoteZipEntry.Chunk {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        Self.apply(headers, to: &request)
        let expected: Int
        switch range {
        case .suffix(let count):
            request.setValue("bytes=-\(count)", forHTTPHeaderField: "Range")
            expected = count
        case .span(let start, let end):
            request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            expected = end - start + 1
        }
        let host = url.host ?? "the archive host"
        let cooldowns = HTTPRetryAfter.cooldowns

        var attempt = 0
        while true {
            guard !Task.isCancelled else { throw URLError(.cancelled) }
            // Range changes between the ZIP tail and entry reads must not bypass
            // the endpoint's deadline, including on a later scan.
            if let failure = cooldowns.failure(for: request, in: session) {
                throw ArchiveRangeRefused(
                    status: failure.statusCode,
                    detail: "\(host) is waiting for its Retry-After deadline (HTTP \(failure.statusCode))")
            }
            let (stream, response) = try await session.countedBytes(for: request, purpose: .versionCheck)
            guard let http = response as? HTTPURLResponse else {
                stream.task.cancel()
                throw URLError(.badServerResponse)
            }
            cooldowns.observe(http, for: request, in: session)
            if attempt == 0, URLSession.retryableGatewayStatuses.contains(http.statusCode),
               cooldowns.permitsRetry(http, after: retryDelay) {
                stream.task.cancel()
                Log.source.info(
                    "archive range \(host, privacy: .public): HTTP \(http.statusCode) — retrying once")
                GatewayRetry.tally?.record()
                do { try await Task.sleep(for: retryDelay) } catch { throw URLError(.cancelled) }
                attempt += 1
                continue
            }
            guard http.statusCode == 206 else {
                stream.task.cancel()
                throw ArchiveRangeRefused(
                    status: http.statusCode,
                    detail: "\(host) answered a byte range with HTTP \(http.statusCode), not 206")
            }
            // "bytes <first>-<last>/<total>"
            let contentRange = http.value(forHTTPHeaderField: "Content-Range") ?? ""
            let parts = contentRange.split(whereSeparator: { " -/".contains($0) })
            guard parts.count == 4, parts[0] == "bytes",
                  let first = Int(parts[1]), let last = Int(parts[2]), let total = Int(parts[3]),
                  first <= last, last < total
            else {
                stream.task.cancel()
                throw ArchiveRangeRefused(
                    status: 206, detail: "\(host)'s Content-Range '\(contentRange)' is not readable")
            }
            switch range {
            case .span(let start, _) where first != start:
                stream.task.cancel()
                throw ArchiveRangeRefused(
                    status: 206, detail: "asked \(host) for bytes from \(start), it sent from \(first)")
            case .suffix where last != total - 1:
                stream.task.cancel()
                throw ArchiveRangeRefused(
                    status: 206, detail: "asked \(host) for the archive's tail, it sent bytes \(first)-\(last) of \(total)")
            default:
                break
            }
            let length = min(expected, last - first + 1)
            var data = Data()
            data.reserveCapacity(length)
            // Read to the end of the body rather than breaking out at `length`:
            // leaving the sequence early cancels the task, and the request ledger then
            // files every one of these reads as a cancelled request (-999). A 206 body
            // is exactly the range, so the loop ends on its own; one longer than asked
            // is refused instead of buffered.
            for try await byte in stream {
                guard data.count < length else {
                    stream.task.cancel()
                    throw ArchiveRangeRefused(
                        status: 206, detail: "\(host) sent more than the \(length) bytes asked for")
                }
                data.append(byte)
            }
            guard data.count == length else { throw URLError(.networkConnectionLost) }
            let identity = http.value(forHTTPHeaderField: "ETag")
                ?? http.value(forHTTPHeaderField: "Last-Modified")
            return RemoteZipEntry.Chunk(data: data, totalLength: total, identity: identity)
        }
    }

    /// Upgrade/normalize download URLs to HTTPS. Our vendor hosts all support TLS,
    /// and App Transport Security blocks plain-http loads anyway; if a host
    /// somehow lacked https the download would just fail and degrade to
    /// detection-only — never wrong data. VLC's appcast points at the
    /// `get.videolan.org` mirror gateway, which may redirect to plaintext mirrors;
    /// the same archive is available directly from VideoLAN's HTTPS archive host.
    private static func preferHTTPS(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        if comps.host?.lowercased() == "get.videolan.org",
           comps.path.hasPrefix("/vlc/") {
            comps.host = "downloads.videolan.org"
            comps.path = "/pub/videolan" + comps.path
        }
        guard comps.scheme == "http" else { return comps.url ?? url }
        comps.scheme = "https"
        return comps.url ?? url
    }
}
