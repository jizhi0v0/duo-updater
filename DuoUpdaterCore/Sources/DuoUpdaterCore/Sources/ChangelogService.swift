import Foundation

/// Fetches a changelog page and runs its recipe — the thin network wrapper around
/// the pure `ChangelogExtractor`. Called lazily by the detail window when the user
/// opens an app that has a recipe, so we only ever hit a vendor's changelog page
/// on demand (never during the bulk update check).
///
/// Results are cached in ``ChangelogCache/shared`` for ``ChangelogCache/ttl``
/// seconds so re-opening the same app's detail window within a session skips the
/// network entirely. Concurrent opens of the same app are coalesced onto a single
/// in-flight fetch. The cache is cleared by ``AppListModel`` on every manual refresh.
///
/// Best-effort, mirroring the vendor-probe philosophy: any failure (network,
/// non-2xx, parse miss) returns nil, and the UI falls back to embedding the page
/// in a web view. It never throws to the caller.
public enum ChangelogService {

    /// A browser-like UA — same reasoning as `VendorProbeSource`: some vendor
    /// sites reject unfamiliar agents.
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Resolve the page to parse, fetch it, and extract a `Changelog`, or nil on
    /// any failure. When `recipe.indexLinkPattern` is set the source is a
    /// newest-first index: we fetch it, follow its first link to the latest
    /// version's detail page, and parse that (see `resolveDetailURL`).
    ///
    /// Results are cached in ``ChangelogCache/shared`` for 15 minutes (keyed on the
    /// page `load` actually resolves — per-version for a templated recipe, the feed
    /// page for a `feedPagePattern` one — plus the recipe's identity and `version`
    /// as a fragment; see `cacheKeyURL`) so the detail window opens instantly on
    /// repeat visits. Concurrent callers for the same key are coalesced onto one
    /// network fetch. Cache is cleared on manual refresh — see ``AppListModel/refresh()``.
    ///
    /// `feedPage` is `ChangelogRecipeSelection.feedPage(for:recipe:)`, and has no
    /// default on purpose: a caller that omits it compiles, and every
    /// `feedPagePattern` recipe it loads silently returns nil. For any other
    /// recipe it is ignored.
    public static func load(
        _ recipe: ChangelogRecipe, version: String? = nil, feedPage: URL?,
        session: URLSession = .updates
    ) async -> Changelog? {
        // The page to fetch: the feed-resolved page for a `feedPagePattern`
        // recipe, the per-version URL when the recipe is templated and a version
        // is supplied, otherwise the fixed `source`. Cache on THIS resolved URL so
        // different versions — and, for a feed page, different languages — never
        // serve each other's notes.
        //
        // Nil only for a feed-page recipe with no accepted page, which
        // `ChangelogRecipeSelection` never offers. Not a recipe failure, so no
        // health is recorded for it.
        guard let resolved = recipe.pageURL(forVersion: version, feedPage: feedPage)
        else { return nil }
        // Delegate to the cache's fetch-through helper, which handles hit, miss,
        // and concurrent-miss coalescing in one place. The key carries the recipe's
        // identity as well as the page, so recipes that share one endpoint (Warp's
        // three channels; Antigravity's two products) never serve each other's
        // notes out of a shared slot.
        let cacheURL = cacheKeyURL(for: recipe, resolved: resolved, version: version)
        let diskCacheKey = diskKey(for: recipe, version: version, feedPage: feedPage)
        return await ChangelogCache.shared.load(for: cacheURL) {
            Log.source.debug(
                "changelog cache miss: \(resolved.host ?? "?", privacy: .public)")
            let parsed = await fetchAndParse(
                recipe, resolved: resolved, version: version, session: session)
            // Recipe health is recorded here, inside the cache-miss closure, so an
            // in-memory hit doesn't re-assert an outcome it never re-tested.
            await recordHealth(recipe, parsed: parsed, fetched: resolved)
            // Persist to the cross-launch disk cache, keyed by version (immutable
            // notes), so the next launch paints instantly and the periodic pre-warm
            // can skip the network for versions we already hold. This lives INSIDE the
            // fetch closure so it runs only on an actual network fetch (a cache miss) —
            // an in-memory hit must not re-encode + re-write + re-prune on every open.
            if let parsed, let diskCacheKey {
                await ChangelogDiskCache.shared.set(parsed, for: diskCacheKey)
            }
            return parsed
        }
    }

    /// Fetch and parse with **both** caches bypassed, for verification sweeps.
    ///
    /// `load` is the right entry point for the UI and the wrong one for a
    /// checker: a warm in-memory slot or a disk-cached entry would let a recipe
    /// that has been broken for weeks keep reporting success without a single
    /// request leaving the machine.
    public static func loadUncached(
        _ recipe: ChangelogRecipe, version: String? = nil, feedPage: URL?,
        session: URLSession = .updates
    ) async -> Changelog? {
        await loadDiagnostic(recipe, version: version, feedPage: feedPage, session: session)
            .changelog
    }

    /// What a changelog load actually did, for a verifier that has to decide
    /// whether a human should be paged.
    ///
    /// Without this every failure looks like "the pattern stopped matching",
    /// because that's the only shape `load` can express. The first sweep flagged
    /// Typeless as a pattern failure when in fact `www.typeless.com/changelog`
    /// now returns 404 — a completely different fix, and one the report was
    /// actively pointing away from.
    public struct ChangelogDiagnostic: Sendable {
        public let changelog: Changelog?
        /// The page actually requested, after `{version}` templating.
        public let resolvedURL: URL
        /// Non-nil when the request completed; nil when it never got that far.
        public let httpStatus: Int?
        public let fetchFailed: Bool
        /// Present on a parse failure — the evidence needed to repair a pattern.
        public let bodySample: String?
        /// For a two-stage recipe (`indexLinkPattern`), the per-release page the
        /// index pointed at — the request the patterns actually run against. Nil
        /// for a one-stage recipe, and nil when the index yielded no link.
        ///
        /// A `feedPagePattern` recipe with no page handed in is two-stage the same
        /// way: `resolvedURL` is its appcast, and this is the notes link the
        /// feed's newest usable item carries, when the recipe accepts it.
        public let detailURL: URL?
        /// True when that second request failed outright. Without this a stalled
        /// or moved detail page is indistinguishable from a pattern that stopped
        /// matching: `resolvedURL` fetched fine, so the report blamed the entry
        /// pattern and quoted a regex that was never even run. (HBuilderX Alpha,
        /// 2026-08-16: a 15 s timeout on a 632 KB detail page, reported as
        /// `noEntriesExtracted` against a pattern that still matched the page.)
        public let detailFetchFailed: Bool
        /// Status of that second request, when it completed with a non-2xx.
        public let detailHTTPStatus: Int?

        public init(
            changelog: Changelog?, resolvedURL: URL, httpStatus: Int?, fetchFailed: Bool,
            bodySample: String?, detailURL: URL? = nil, detailFetchFailed: Bool = false,
            detailHTTPStatus: Int? = nil
        ) {
            self.changelog = changelog
            self.resolvedURL = resolvedURL
            self.httpStatus = httpStatus
            self.fetchFailed = fetchFailed
            self.bodySample = bodySample
            self.detailURL = detailURL
            self.detailFetchFailed = detailFetchFailed
            self.detailHTTPStatus = detailHTTPStatus
        }
    }

    /// `feedPage` as for `load`. A sweep has no update result and passes nil, and
    /// a `feedPagePattern` recipe then resolves its page from its own appcast.
    public static func loadDiagnostic(
        _ recipe: ChangelogRecipe, version: String? = nil, feedPage: URL?,
        session: URLSession = .updates
    ) async -> ChangelogDiagnostic {
        // Nil only for a feed-page recipe that was handed no page: stage one is
        // then its appcast (`source`), and stage two the page that feed links.
        let handedPage = recipe.pageURL(forVersion: version, feedPage: feedPage)
        let resolved = handedPage ?? recipe.source
        // Fetch the entry page directly so a transport/status failure is
        // distinguishable; `fetchAndParse` collapses both into nil. Pass the
        // recipe through so a POST recipe (Notion) sends its body on this,
        // its ONLY request — there is no second stage for a structured recipe.
        let fetched = await fetch(resolved, recipe: recipe, session: session)
        guard fetched.body != nil else {
            await recordHealth(recipe, parsed: nil, fetched: resolved)
            return ChangelogDiagnostic(
                changelog: nil, resolvedURL: resolved, httpStatus: fetched.status,
                fetchFailed: true, bodySample: nil)
        }
        // Reuse the body already in hand and run the second stage here, so its
        // outcome survives into the diagnostic instead of collapsing to nil.
        let indexBody = fetched.body ?? ""
        var detailURL: URL?
        var detailFetch: (body: String?, status: Int?) = (indexBody, fetched.status)
        if handedPage == nil {
            // The page the production parser picks from this feed, in this
            // host's language. A link the recipe does not accept is reported as
            // no page at all: fetching it would parse a page the patterns were
            // never written for, and the app would not fetch it either.
            detailURL = recipe.acceptedFeedPage(SparkleAppcastSource.probeReleaseNotesLink(
                in: Data(indexBody.utf8), feedURL: resolved, bundleID: recipe.bundleID))
            if let detailURL {
                detailFetch = await fetch(detailURL, session: session)
            } else {
                detailFetch = (nil, nil)
            }
        } else if recipe.structuredFormat == nil, let linkPattern = recipe.indexLinkPattern {
            detailURL = firstLink(in: indexBody, pattern: linkPattern, base: resolved, version: version)
            if let detailURL {
                detailFetch = await fetch(detailURL, session: session)
            } else {
                // The index fetched but carried no link: a real pattern failure,
                // and one about the INDEX pattern rather than the entry pattern.
                detailFetch = (nil, nil)
            }
        }
        let parsed = parse(recipe, body: detailFetch.body, version: version)
        await recordHealth(recipe, parsed: parsed, fetched: detailURL ?? resolved)
        return ChangelogDiagnostic(
            changelog: parsed, resolvedURL: resolved, httpStatus: fetched.status,
            // The body is returned even when parsing succeeded. "Extracted
            // entries, but the newest one trails the version the app is being
            // offered" is a real finding about *this page*, and answering it
            // needs the page — without it the report says a recipe is reading a
            // stale section and then withholds the section. Callers keep the
            // sample only for findings worth acting on.
            fetchFailed: false, bodySample: detailFetch.body ?? fetched.body,
            detailURL: detailURL,
            detailFetchFailed: detailURL != nil && detailFetch.body == nil,
            detailHTTPStatus: detailURL == nil ? nil : detailFetch.status)
    }

    /// The fetch + parse half, shared by the cached and uncached entry points so
    /// a sweep exercises exactly the path the app does.
    private static func fetchAndParse(
        _ recipe: ChangelogRecipe, resolved: URL, version: String?, session: URLSession
    ) async -> Changelog? {
        if recipe.structuredFormat != nil {
            return parse(recipe, body: await fetchBody(resolved, recipe: recipe, session: session))
        }
        guard let pageURL = await resolveDetailURL(recipe, source: resolved, version: version, session: session)
        else { return nil }
        return parse(
            recipe, body: await fetchBody(pageURL, recipe: recipe, session: session),
            version: version)
    }

    /// Turn a fetched page into entries, by whichever route the recipe declares.
    /// Pure: both the cached path and the diagnostic path go through it, so a
    /// sweep can never parse differently from the app. `version` is the one the
    /// page was resolved for (see `ChangelogRecipe.versionFromTemplate`).
    static func parse(
        _ recipe: ChangelogRecipe, body: String?, version: String? = nil
    ) -> Changelog? {
        guard let body else { return nil }
        if let format = recipe.structuredFormat {
            if format == .gitHubReleases,
               let rule = GitHubReleaseRegistry.rules.first(where: {
                   $0.bundleID == recipe.bundleID && $0.channel == (recipe.channel ?? .stable)
               }), rule.taggedMacImageNames != nil {
                let releases = GitHubReleasesSource.releases(from: Data(body.utf8), list: true)
                let tags = releases.filter { !rule.taggedMacImages(in: $0).isEmpty }.map(\.tag)
                return StructuredChangelogDecoder.decodeGitHubReleases(
                    body, channel: recipe.channel, maxEntries: recipe.maxEntries, skipSections: recipe.skipSections,
                    tagPattern: recipe.tagPattern, rankedAssetTags: Set(tags), rewritingBody: rule.releaseNotes)
            }
            return StructuredChangelogDecoder.decode(
                body, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries,
                skipSections: recipe.skipSections,
                includesPromotedStable: recipe.includesPromotedStable,
                tagPattern: recipe.tagPattern,
                ordersByPublishedDate: recipe.ordersByPublishedDate)
        }
        return ChangelogExtractor.extract(from: body, using: recipe, version: version)
    }

    /// A changelog recipe is as fragile as a probe recipe and, until now,
    /// recorded nothing at all: a vendor restyling their release-notes page made
    /// `extract` return nil, the UI quietly fell back to embedding the raw page
    /// in a web view, and no diagnostic anywhere said the recipe had died.
    ///
    /// `fetched` names the host in the miss: `recipe.source` is not the page for
    /// a `feedPagePattern` recipe (it is an appcast on a different host), so
    /// reading it here would blame a host that was never asked for the notes.
    private static func recordHealth(
        _ recipe: ChangelogRecipe, parsed: Changelog?, fetched: URL
    ) async {
        let id = recipe.recipeID
        if parsed != nil {
            await RecipeHealth.shared.recordSuccess(id: id, source: "Changelog")
        } else if isGitHubAPI(fetched), await GitHubRateLimitGate.active?.isHoldingBack() == true {
            // The rate-limit gate held the request back unsent (or GitHub has
            // just said the budget is spent): that says nothing of the recipe,
            // and a miss would show it broken in Diagnostics for an hour.
        } else {
            await RecipeHealth.shared.recordMiss(
                id: id, source: "Changelog",
                detail: "fetched \(fetched.host ?? "?") but extracted no entries")
        }
    }

    /// Drop every in-memory ``ChangelogCache`` slot this recipe could occupy, by
    /// the recipe's own identity rather than by any one URL. Called after an app
    /// updates on disk so the next open re-fetches fresh notes instead of serving
    /// the prior version's from the still-warm in-memory cache.
    ///
    /// By identity because a URL is not enough to name them. `load` keys on
    /// `resolvedSource(forVersion:)`, and a templated recipe (Thunderbird, WeChat,
    /// Opera, Inkscape, …) resolves to a DIFFERENT page per version — so it holds
    /// one slot per version the user has opened, and this used to compute its key
    /// from the un-templated `recipe.source`, a URL `load` never stored anything
    /// under. The invalidation missed every time, for exactly the recipes where it
    /// matters most: the ones whose page changes when the app does.
    ///
    /// `cache` is a parameter only so a test can watch the fetch closure run again;
    /// production always passes the shared instance.
    public static func invalidateMemoryCache(
        for recipe: ChangelogRecipe, in cache: ChangelogCache = .shared
    ) async {
        await cache.invalidate(fragment: cacheKeyFragment(for: recipe))
    }

    /// The cross-launch disk-cached notes for this recipe+version, with no network
    /// fetch. The workbench reads this for an instant first paint before kicking off
    /// the stale-while-revalidate network load. nil when nothing is cached (or no
    /// version is known to key on).
    public static func diskCached(
        _ recipe: ChangelogRecipe, version: String?, feedPage: URL?
    ) async -> Changelog? {
        await diskHit(recipe, version: version, feedPage: feedPage)?.changelog
    }

    /// The same read, for the caller that decides whether to go to the network:
    /// carries `needsReread` for a provisional entry the vendor has had long
    /// enough to catch up on (``ChangelogDiskCache/provisionalWindow``). The notes
    /// come back either way — a re-read is something to do IN ADDITION to painting
    /// them, never instead.
    public static func diskHit(
        _ recipe: ChangelogRecipe, version: String?, feedPage: URL?
    ) async -> ChangelogDiskCache.Hit? {
        guard let key = diskKey(for: recipe, version: version, feedPage: feedPage)
        else { return nil }
        return await ChangelogDiskCache.shared.hit(for: key)
    }

    /// The in-memory cache slot for a recipe and target version: the resolved page
    /// URL with the recipe's own identity, plus the version when there is one,
    /// appended as a fragment, so no two recipes can land in the same slot. The
    /// fragment never reaches the network — `load` always fetches the
    /// un-fragmented `resolved`.
    ///
    /// The identity is folded in for EVERY recipe, not just the structured
    /// per-channel ones this started out covering (Warp's `channel_versions.json`).
    /// One page can carry several products as easily as several channels:
    /// Antigravity's hub and IDE are two regex recipes with no channel reading two
    /// panels of one `antigravity.google/changelog`, and on the bare page URL they
    /// shared a slot — whichever detail window opened first served its releases to
    /// the other app for a TTL window, and the loser, short-circuited before the
    /// fetch closure, wrote no disk cache entry and recorded no `RecipeHealth`
    /// outcome either.
    ///
    /// `recipeID` (not the bundle id) because two recipes for one bundle id and
    /// channel that differ only in their version window are also distinct readers
    /// of distinct pages — it is the same identity the health store and `duo
    /// verify`'s baseline key on. Percent-encoded so the fragment can't fail to
    /// parse: a nil `URL(string:)` here would silently reinstate the collision.
    static func cacheKeyURL(for recipe: ChangelogRecipe, resolved: URL, version: String? = nil) -> URL {
        URL(string: resolved.absoluteString + "#" + cacheKeyFragment(for: recipe, version: version))
            ?? resolved
    }

    /// Separates the recipe identity from the target version inside the fragment.
    /// `@` cannot occur in either half — both are percent-encoded to
    /// `.alphanumerics` — so a slot's fragment splits unambiguously, which is what
    /// `ChangelogCache.invalidate(fragment:)` relies on to find every version slot
    /// one recipe owns.
    static let versionTagSeparator = "@"

    /// The recipe-identity half of the key, on its own — what
    /// `invalidateMemoryCache` matches on to find every version-resolved slot this
    /// recipe owns.
    ///
    /// With a `version`, the identity is suffixed with it. That is not decoration:
    /// for a recipe with a fixed `source` (no `sourceTemplate`), `resolved` is the
    /// same URL for every version, so keying on the page alone made a *new*
    /// version's request an in-memory HIT of the previous version's fetch. Inside
    /// the 15-minute TTL — two minutes of it is enough, since the check can run
    /// every 5 (`Preferences`) — the notes pane then showed the previous release's
    /// entries beside a row offering the new one, and because the caller that
    /// triggered the read marks the key confirmed and the disk write lives inside
    /// the fetch closure, nothing re-read it for the rest of the session. The doc
    /// comment on `load` already promised this ("Cache on THIS resolved URL so
    /// different versions … never serve each other's notes"); this is what makes it
    /// true for the fixed-source case too.
    static func cacheKeyFragment(for recipe: ChangelogRecipe, version: String? = nil) -> String {
        let identity = recipe.recipeID
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? recipe.recipeID
        guard let version, !version.isEmpty else { return identity }
        let tag = version.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? version
        return identity + versionTagSeparator + tag
    }

    /// The disk-cache key for a recipe+version, or nil when no version is known
    /// (the disk layer is keyed by the immutable per-version notes, so a versionless
    /// load can't be cached there — it still uses the in-memory cache).
    ///
    /// A `feedPagePattern` recipe is also keyed on its page, which carries the
    /// reader's language (see `ChangelogDiskCache.Key.page`), and has no key at
    /// all without an accepted page. Every other recipe's key is unchanged.
    static func diskKey(
        for recipe: ChangelogRecipe, version: String?, feedPage: URL?
    ) -> ChangelogDiskCache.Key? {
        guard let version, !version.isEmpty else { return nil }
        let page: URL?
        if recipe.feedPagePattern != nil {
            guard let accepted = recipe.acceptedFeedPage(feedPage) else { return nil }
            page = accepted
        } else {
            page = nil
        }
        return ChangelogDiskCache.Key(
            bundleID: recipe.bundleID,
            channel: recipe.channel?.rawValue ?? "default",
            version: version,
            page: page)
    }

    /// The page the entry/item patterns run against, given the already-resolved
    /// source. Without an `indexLinkPattern` that's just `source`; with one, it's
    /// the first link on the index page (= the latest release), resolved to an
    /// absolute URL. Nil when the index can't be fetched or yields no link — the
    /// caller then falls back.
    static func resolveDetailURL(
        _ recipe: ChangelogRecipe, source: URL, version: String? = nil, session: URLSession = .updates
    ) async -> URL? {
        guard let pattern = recipe.indexLinkPattern else { return source }
        guard let indexBody = await fetchBody(source, session: session) else { return nil }
        return firstLink(in: indexBody, pattern: pattern, base: source, version: version)
    }

    /// Pure (no network): the first `link` named group (else capture group 1) of
    /// `pattern` in `body`, resolved against `base`. Matched with the same options
    /// as `ChangelogExtractor` so a single pattern behaves identically here.
    /// Unit-testable against a saved index fixture.
    static func firstLink(in body: String, pattern: String, base: URL, version: String? = nil) -> URL? {
        let resolvedPattern: String
        if pattern.contains("{version}") {
            guard let version, !version.isEmpty else { return nil }
            resolvedPattern = pattern.replacingOccurrences(
                of: "{version}", with: NSRegularExpression.escapedPattern(for: version))
        } else {
            resolvedPattern = pattern
        }
        guard let regex = try? NSRegularExpression(
            pattern: resolvedPattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return nil }
        let range = NSRange(body.startIndex..., in: body)
        guard let match = regex.firstMatch(in: body, range: range) else { return nil }
        let named = match.range(withName: "link")
        let nsRange = named.location != NSNotFound
            ? named
            : (match.numberOfRanges > 1 ? match.range(at: 1) : match.range(at: 0))
        guard nsRange.location != NSNotFound, let r = Range(nsRange, in: body) else { return nil }
        return URL(string: String(body[r]), relativeTo: base)?.absoluteURL
    }


    /// STRICTLY api.github.com. The Authorization header must never ride along to
    /// some other vendor's changelog host just because a recipe happens to point
    /// at a URL containing "github" (raw.githubusercontent.com hosts TablePro's
    /// appcast, for one) — a credential leak is a much worse failure than a rate
    /// limit.
    static func isGitHubAPI(_ url: URL) -> Bool {
        // Scheme checked too: `URL.host` is scheme-agnostic, so without this an
        // `http://api.github.com/…` recipe would send the token in the clear. No
        // such recipe exists and ATS would refuse the load anyway — but a CLI
        // binary's ATS posture is not the app's, and this is one comparison.
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "api.github.com"
    }

    /// The token the user pasted into Settings ▸ GitHub, pushed down by the app.
    ///
    /// `GitHubToken.resolve()` on its own reads only the process environment and
    /// `gh auth token`. Neither exists for the shipped app: launchd starts it with
    /// no shell environment, and a machine without `gh` installed keeps the token
    /// in the Keychain, where only `Preferences` can reach it. Resolving without
    /// an explicit value therefore came back nil for exactly the users who
    /// configured a token the supported way, leaving the whole Authorization path
    /// dead while Settings showed the token verified green. `duo` has no Settings
    /// pane; it reads the same Keychain item in `Settings.load()` and sets it here.
    private nonisolated(unsafe) static var explicitToken: String?

    /// Hand the Settings token to the changelog fetcher. Called on load and from
    /// `Preferences.githubToken`'s `didSet`, so pasting or clearing a token takes
    /// effect without a relaunch (the next resolve sees a different explicit value
    /// and re-resolves rather than serving the cached one).
    public static func setExplicitGitHubToken(_ token: String?) {
        let normalized = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        tokenLock.lock()
        defer { tokenLock.unlock() }
        explicitToken = (normalized?.isEmpty ?? true) ? nil : normalized
    }

    /// A resolved token, remembered so `gh auth token` isn't re-spawned on every
    /// changelog open. Keyed by the explicit value it was resolved from, and aged
    /// out: a token revoked mid-session (`gh auth logout`, a rotated PAT) makes
    /// GitHub answer 401, which is *worse* than sending nothing — the pane went
    /// empty where anonymous would still have rendered. `countedData` now asks
    /// again without it (`GitHubCredentials`), but each 401 still costs a round
    /// trip. A menubar app runs for weeks, so "resolved once per process" would
    /// strand it there until relaunch.
    ///
    /// Keyed by `GitHubToken.usesCLI` too: turning the GitHub CLI's sign-in off in
    /// Settings must stop the next request sending the `gh` token it resolved.
    private struct ResolvedToken {
        let generation: Int
        let explicit: String?
        let usesCLI: Bool
        let token: String?
        let at: Date
    }
    private nonisolated(unsafe) static var cachedToken: ResolvedToken?
    private static let tokenLock = NSLock()
    /// Long enough that a burst of changelog opens shares one resolve, short
    /// enough that a rotation recovers on its own within a coffee break.
    static let tokenTTL: TimeInterval = 600

    /// Lock-taking halves kept out of the async function on purpose: `NSLock`'s
    /// `unlock()` is unavailable from an async context (holding a lock across a
    /// suspension point is exactly the bug this whole change is about), so the
    /// critical sections are these two synchronous calls with the `await` between
    /// them, never inside them.
    static func rememberedToken(now: Date, generation: Int = GitHubCredentials.current.generation) -> (explicit: String?, usesCLI: Bool, hit: String??) {
        let usesCLI = GitHubToken.usesCLI
        tokenLock.lock()
        defer { tokenLock.unlock() }
        let explicit = explicitToken
        if let cached = cachedToken, cached.generation == generation,
           cached.explicit == explicit, cached.usesCLI == usesCLI,
           now.timeIntervalSince(cached.at) < tokenTTL {
            return (explicit, usesCLI, .some(cached.token))
        }
        return (explicit, usesCLI, nil)
    }

    private static func rememberToken(_ token: String?, generation: Int, explicit: String?, usesCLI: Bool, at now: Date) {
        tokenLock.withLock {
            cachedToken = ResolvedToken(generation: generation, explicit: explicit, usesCLI: usesCLI, token: token, at: now)
        }
        // `.notice`, not `.debug`: a third-party subsystem's debug/info lines are
        // not persisted, and this one answers "am I exposed to the 60/hour
        // unauthenticated limit right now?" — exactly what you want to be able to
        // read back after the fact. At most once per TTL, so it costs nothing.
        Log.source.notice(
            "changelog GitHub auth: \(token != nil ? "token" : "anonymous", privacy: .public)")
    }

    /// - Parameter timeout: how long the `gh auth token` subprocess gets. A test
    ///   seam as well as a knob: setting it to nothing is how
    ///   `anExplicitTokenDoesNotRaceTheDeadline` proves the settings token is
    ///   answered without entering the race at all.
    static func gitHubToken(
        now: Date = Date(), timeout: Duration = GitHubToken.cliDeadline,
        environment: [String: String]? = nil,
        sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await Task.sleep(until: $0, clock: .continuous)
        },
        cli: (@Sendable () async -> String?)? = nil
    ) async -> String? {
        let generation = GitHubCredentials.current.generation
        let (explicit, usesCLI, hit) = rememberedToken(now: now, generation: generation)
        if let hit { return hit }

        let resolved: String?
        if let cheap = GitHubToken.preresolved(
            explicit: explicit, usesCLI: usesCLI, environment: environment ?? ProcessInfo.processInfo.environment) {
            // A settings value or an env var: two memory reads, no subprocess, so
            // no hop and no deadline. Racing it was a real regression — on a
            // loaded 3-core runner the hop's queue admission lost to the 2s
            // timeout and a valid settings token resolved to nil. See
            // `GitHubToken.preresolved`.
            resolved = cheap
        } else if !usesCLI {
            resolved = nil
        } else {
            let answer = await cliLookup.load(
                generation: generation, now: now, timeout: timeout, sleepUntil: sleepUntil
            ) {
                if let cli { return await cli() }
                return await GitHubToken.resolve(explicit: explicit, usesCLI: usesCLI)
            }
            // The helper may have started under the previous settings, or
            // settings changed while this request was waiting (#1064).
            if GitHubCredentials.current.generation == generation {
                switch answer {
                case .resolved(let source, let token) where source == generation:
                    return token
                case .timeout:
                    // A deadline is not a completed "no token" answer. Do not cache it.
                    Log.source.error("changelog GitHub token resolve timed out — continuing anonymous")
                    return nil
                default: break
                }
            }
            return await gitHubToken(now: now, timeout: timeout, environment: environment,
                                     sleepUntil: sleepUntil, cli: cli)
        }

        rememberToken(resolved, generation: generation, explicit: explicit, usesCLI: usesCLI, at: now)
        return resolved
    }

    static let cliLookup = CLILookup()

    /// One helper and one deadline for a burst of changelog requests. A task
    /// group would join the blocked helper even after its deadline won. Instead,
    /// release the callers and keep the slot occupied until the helper exits:
    /// a stuck Keychain prompt must not start one process per subsequent request.
    actor CLILookup {
        enum Answer: Sendable {
            case resolved(generation: Int, token: String?)
            case timeout
            case settingsChanged
        }

        private var waiters: [CheckedContinuation<Answer, Never>] = []
        private(set) var isRunning = false
        var waiterCount: Int { waiters.count }

        func load(
            generation: Int, now: Date, timeout: Duration,
            sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void,
            resolve: @escaping @Sendable () async -> String?
        ) async -> Answer {
            // Another lookup can finish between the caller's miss and this turn.
            // Its answer is published here, before the slot becomes available.
            let credentials = GitHubCredentials.current
            let state = rememberedToken(now: now, generation: generation)
            guard credentials.generation == generation, state.explicit == nil, state.usesCLI
            else { return .settingsChanged }
            if let hit = state.hit { return .resolved(generation: generation, token: hit) }
            if isRunning && waiters.isEmpty { return .timeout }
            return await withCheckedContinuation { waiter in
                waiters.append(waiter)
                guard !isRunning else { return }
                isRunning = true
                let deadline = ContinuousClock.now + timeout
                let alarm = Task {
                    try? await sleepUntil(deadline)
                    if !Task.isCancelled { resumeAll(.timeout) }
                }
                Task.detached(priority: .utility) {
                    let token = await resolve()
                    await self.finished(token, generation: generation, credentials: credentials,
                                        now: now, deadline: deadline, alarm: alarm)
                }
            }
        }

        private func finished(
            _ token: String?, generation: Int, credentials: GitHubCredentials, now: Date,
            deadline: ContinuousClock.Instant, alarm: Task<Void, Never>
        ) {
            alarm.cancel()
            defer { isRunning = false }
            guard !waiters.isEmpty else { return }
            // The timer can be ready but still waiting for its actor turn.
            guard ContinuousClock.now < deadline else { return resumeAll(.timeout) }
            let state = rememberedToken(now: now, generation: generation)
            guard credentials.generation == generation, state.explicit == nil, state.usesCLI
            else { return resumeAll(.settingsChanged) }
            rememberToken(token, generation: generation, explicit: nil, usesCLI: true, at: now)
            resumeAll(.resolved(generation: generation, token: token))
        }

        private func resumeAll(_ answer: Answer) {
            for waiter in waiters { waiter.resume(returning: answer) }
            waiters.removeAll()
        }
    }

    /// Test seam: the normalized explicit token, without resolving anything.
    static var explicitGitHubTokenForTesting: String? {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        return explicitToken
    }

    /// Test seam: forget any resolved token so the next call re-resolves.
    static func resetGitHubTokenCache() {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        cachedToken = nil
    }

    /// Fetch a URL with the browser-like UA and return its body as a string, or
    /// nil on network error / non-2xx. Shared by the index and detail fetches.
    /// `recipe` is nil for a plain GET (every regex/HTML recipe, and both stages
    /// of a two-stage index/detail recipe); pass it only for the single request a
    /// structured recipe makes, so a `.post` recipe's method/body actually rides
    /// along (see `fetch(_:recipe:session:)`).
    private static func fetchBody(
        _ url: URL, recipe: ChangelogRecipe? = nil, session: URLSession
    ) async -> String? {
        await fetch(url, recipe: recipe, session: session).body
    }

    /// The same request, but keeping the status code so a verifier can tell a
    /// moved page from a restyled one.
    ///
    /// `recipe` supplies the HTTP method and body (see `ChangelogRecipe.httpMethod`/
    /// `requestBody`) — nil means the plain-GET default every recipe used before
    /// Notion. Only the one request a caller explicitly threads a recipe through
    /// can ever be a POST; every other fetch in this file (the two-stage index
    /// page, its detail page) is hard-coded to GET by simply not passing one.
    static func fetch(
        _ url: URL, recipe: ChangelogRecipe? = nil, session: URLSession
    ) async -> (body: String?, status: Int?) {
        // The same gate the web view applies to a changelog URL. The URL here can
        // come from a recipe, from a link scraped off an index page, or from a
        // template, and the app has no ATS exception to catch what it names.
        guard ChangelogURLPolicy.isDisplayable(url) else { return (nil, nil) }
        // Notes embedded in an Electron manifest need the same CDN refresh
        // as the version check. Ting otherwise served 26.9.1 for 26.11.2.
        let requestURL = url.lastPathComponent == "latest-mac.yml"
            ? ElectronUpdateConfig.noCacheURL(for: url) : url
        var request = URLRequest(url: requestURL)
        request.timeoutInterval = 15
        // Same reason as a version feed: a changelog *index* page gains its newest
        // entry in place, so a cached copy held "fresh" silently hides the release
        // we're trying to show notes for. (Per-version detail pages are immutable
        // and just 304 here.)
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let acceptLanguage = recipe?.acceptLanguage {
            request.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language")
        }
        if let recipe, recipe.httpMethod == .post {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = recipe.requestBody
        }
        // A recipe may read the GitHub API (Zed's notes come from the same
        // `/releases` endpoint the version check already uses). Unauthenticated
        // that is 60 requests/hour PER IP, shared with every GitHub-sourced
        // version check on the machine — and a full `duo verify` sweep spends two
        // of them on Zed alone, so the recipes turned up as HTTP 403 "BROKEN"
        // while a perfectly good token sat in `gh` unused. Same token the
        // GitHub source sends; 5000/hour once attached.
        if isGitHubAPI(url) {
            // The same two headers `GitHubReleasesSource` sends: without them the
            // API answers from whatever version it currently defaults to, which is
            // exactly the kind of silent drift a pinned version exists to prevent.
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            if let token = await gitHubToken() {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        // And across redirects: the session's delegate returns the 3xx rather than
        // follow it to a URL the policy refuses.
        guard let (data, response) = try? await session.countedData(
            for: ChangelogURLPolicy.confine(request), purpose: .changelog)
        else {
            return (nil, nil)
        }
        guard let http = response as? HTTPURLResponse else { return (nil, nil) }
        guard (200..<300).contains(http.statusCode) else { return (nil, http.statusCode) }
        return (decodeBody(data, declaredCharset: http.textEncodingName), http.statusCode)
    }

    /// The body as text, in the charset the response's `Content-Type` declares.
    ///
    /// UTF-8 unless the server names something else: an undeclared or `utf-8`
    /// body takes exactly the lossy UTF-8 decode every page always had, so only a
    /// page that says it is NOT UTF-8 is read any differently. Sogou's update log
    /// is the case that needed it: `Content-Type: text/html;charset=gbk`, and read
    /// as UTF-8 every Chinese character turned into U+FFFD.
    ///
    /// The GB family (`gbk`, `gb2312`, `gb18030`) decodes as GB18030, which is a
    /// superset of the other two, so a page that says `gb2312` but uses a GBK-only
    /// character still decodes. A charset Foundation doesn't know, or bytes that
    /// aren't valid in the declared one, fall back to the UTF-8 decode rather than
    /// to nil: a page that fetched fine stays a page.
    static func decodeBody(_ data: Data, declaredCharset: String?) -> String {
        guard let name = declaredCharset?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else { return String(decoding: data, as: UTF8.self) }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return String(decoding: data, as: UTF8.self) }
        let gbFamily: Set<CFStringEncoding> = [
            CFStringEncoding(CFStringEncodings.GBK_95.rawValue),
            CFStringEncoding(CFStringEncodings.GB_2312_80.rawValue),
            CFStringEncoding(CFStringEncodings.EUC_CN.rawValue),
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue),
        ]
        let effective = gbFamily.contains(cf)
            ? CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue) : cf
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(effective))
        guard encoding != .utf8, let text = String(data: data, encoding: encoding)
        else { return String(decoding: data, as: UTF8.self) }
        return text
    }

    /// Convenience: look up a recipe by bundle id (and channel, for apps whose
    /// channels share a bundle id — Thunderbird Stable/ESR) and run it. Nil when
    /// there's no recipe for the app or the load fails.
    ///
    /// `version` reaches the LOOKUP as well as the load: an app can fork its notes
    /// across two pages that share a bundle id and a channel, and then the version
    /// is the only thing that says which page describes this build (Raycast v1/v2).
    ///
    /// Always nil for a `feedPagePattern` recipe: with only a bundle id there is
    /// no update result to take the page from.
    public static func load(
        forBundleID bundleID: String?,
        channel: ReleaseChannel? = nil,
        version: String? = nil,
        session: URLSession = .updates
    ) async -> Changelog? {
        guard let recipe = ChangelogRecipeRegistry.recipe(
            forBundleID: bundleID, channel: channel, version: version)
        else { return nil }
        return await load(recipe, version: version, feedPage: nil, session: session)
    }
}
