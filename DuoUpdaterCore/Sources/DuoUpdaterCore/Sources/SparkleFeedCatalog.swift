import Foundation

/// Sparkle feed addresses the bundle's own `Info.plist` does not give us: the
/// app keeps the address in code (``feeds``), or it states one the vendor has
/// stopped publishing that app's feed to (``supersededFeeds``).
///
/// `AppScanner` learns an app's feed from one key, `SUFeedURL`. An app that sets
/// it up programmatically (`SPUUpdaterDelegate.feedURLString`, or a
/// `--custom-update-server-url`-style switch) is invisible to that read, so the
/// generic `SparkleAppcastSource` never fires for it however well-formed its
/// appcast is. This table fills that one gap in.
///
/// **Fill-in only — it never overrides a feed the bundle publishes itself.** An
/// app that states an address is speaking for itself, and pointing it somewhere
/// else is a decision about which *channel* the user is on. That belongs in
/// ``ChannelBinding/feedOverride``, which exists for exactly that (Fork and Surge
/// swap feeds per channel).
///
/// **And that separation is the whole reason this type exists.** Reusing
/// `ChannelBinding` to deliver an address would have been one line — but
/// `AppScanner` sets `channelIsAuthoritative` the moment a binding resolves, and
/// `SparkleAppcastSource.allowedChannels` then stops inferring the channel from
/// the feed and takes the binding's word for it. That inference is the thing
/// worth keeping: it matches the installed build against the feed's own items, so
/// a prerelease install unlocks its train by *being* that build, with nothing
/// vendor-specific to read. Helium is the case in point — its only on-disk
/// channel signal is a `chrome://flags` entry stored as
/// `"helium-update-channel@2"`, a positional index with no label anywhere to
/// check it against, and reading the feed needs none of it. Verified against both
/// real builds on 2026-08-31: the 0.16.2.1 (default) bundle sees 8 of the feed's
/// 9 items, the 0.16.1.1 (beta-tagged) bundle sees all 9.
///
/// Deliberately NOT gated on `InstalledApp.hasSparkleUpdater`. That flag now finds
/// Helium's copy, inside its Chromium framework
/// (`Helium Framework.framework/Versions/<v>/Frameworks/Sparkle.framework`), but it
/// looks only one framework deep, and whether a vendor's feed applies is not a
/// question about where its updater happens to be packaged.
///
/// ``supersededFeeds`` is the second, narrower gap: a bundle that *does* state an
/// address, but the vendor no longer publishes that app's feed there. The old
/// address may now be stale or serve a different product. Everything above says
/// a stated address is the app speaking for itself and must be honoured — that
/// still holds, which is why replacing one is not a lookup by bundle id but a
/// match against the exact declared address, recorded here beside its replacement.
/// The moment the vendor edits `SUFeedURL` to anything else, the match fails and
/// the bundle's own word wins again.
public enum SparkleFeedCatalog {
    /// Why a superseded-feed override is still justified. Most entries redirect
    /// from a feed that serves an older version; a small number redirect away
    /// from an address that now serves a different product, whose version
    /// sequence cannot be compared with the intended app's. An HTTP-only bundle declaration
    /// can also point to its HTTPS equivalent on the vendor host.
    public enum SupersessionJustification: String, Codable, CaseIterable, Sendable, Equatable {
        case versionLag
        case declaredFeedServesDifferentProduct
        case declaredFeedUsesHTTP
    }

    /// bundleID (lowercased) → appcast. Lowercase keys only; `feed(forBundleID:)`
    /// lowercases its argument, so a key with a capital is unreachable — the same
    /// trap `ChangelogCatalog` shipped once and now guards against.
    static let feeds: [String: URL] =
        AppRecipeIndex.merged(\.sparkleFeeds, into: "SparkleFeedCatalog.feeds")

    private static let resolvedFeeds = feeds.mapValues { resolveHostOS(in: $0) }

    static func resolveHostOS(in feed: URL, version: @autoclosure () -> String = HostOS.numericVersion()) -> URL {
        let placeholder = "__HOST_OS_COMPACT_VERSION__"
        guard feed.absoluteString.contains(placeholder) else { return feed }
        return URL(string: feed.absoluteString.replacingOccurrences(
            of: placeholder, with: version().replacingOccurrences(of: ".", with: "")))!
    }

    /// A feed the bundle still declares, paired with the one the vendor publishes
    /// for that app. Both addresses and the justification are load-bearing:
    /// `declared` is the match key, while the justification controls whether the
    /// expiry check can compare versions.
    struct SupersededFeed: Sendable, Equatable {
        /// The `SUFeedURL` the bundle states verbatim today.
        let declared: URL
        /// The appcast the vendor's own updater reads instead.
        let live: URL
        /// The evidence that makes replacing the declared feed appropriate.
        /// Defaults to the historical rule: the live feed is newer.
        let justification: SupersessionJustification

        init(
            declared: URL, live: URL,
            justification: SupersessionJustification = .versionLag
        ) {
            self.declared = declared
            self.live = live
            self.justification = justification
        }
    }

    /// bundleID (lowercased) → the declared feed being replaced and the live one to use.
    /// Same lowercase-key rule as `feeds`.
    static let supersededFeeds: [String: SupersededFeed] =
        AppRecipeIndex.merged(\.supersededFeeds, into: "SparkleFeedCatalog.supersededFeeds")

    /// A feed that the vendor sometimes redirects to a sign-in page, and the page
    /// it redirects to. The session does not follow that one redirect (see
    /// `CrossHostCredentialStripper`), so the sign-in page is never downloaded, and
    /// `SparkleAppcastSource` reports the 3xx as `notAFeed`, the same error the
    /// downloaded page used to produce. The next source then answers as before.
    ///
    /// Declared per feed rather than recognised by a rule. Muse is the one case
    /// seen (#892). A path rule such as "contains `login`" would also match
    /// AweSun's `/softwares/SUNLOGIN_X_MAC_ARM`, which is a real download.
    /// If the vendor moves the page, the match fails and the redirect is
    /// followed again. That is the old behaviour: the page downloads and is
    /// still reported as `notAFeed`.
    struct LoginWall: Sendable, Equatable {
        /// The feed. Scheme, host and path must match; the query is ignored.
        let feed: URL
        /// The sign-in page. Scheme and host must match, and the path must start
        /// with this path. The trailing slash counts.
        let login: URL

        /// Whether a redirect from `from` to `target` is this wall.
        func matches(redirectFrom from: URL?, to target: URL?) -> Bool {
            guard let from = from.flatMap(Self.parts), let target = target.flatMap(Self.parts),
                  let feed = Self.parts(feed), let login = Self.parts(login)
            else { return false }
            return from == feed
                && target.scheme == login.scheme && target.host == login.host
                && target.path.hasPrefix(login.path)
        }

        /// Lowercased scheme and host, and the path with its trailing slash kept.
        /// `URL.path` drops the slash, which would let `/login` match `/loginfoo`.
        private static func parts(_ url: URL) -> Parts? {
            guard let c = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased()
            else { return nil }
            return Parts(scheme: scheme, host: host, path: c.percentEncodedPath)
        }

        private struct Parts: Equatable {
            let scheme: String
            let host: String
            let path: String
        }
    }

    /// bundleID (lowercased) → the login wall on that app's feed. Only the values
    /// are used: the session matches redirects by URL.
    static let loginWalls: [LoginWall] =
        Array(AppRecipeIndex.merged(\.loginWalls, into: "SparkleFeedCatalog.loginWalls").values)

    /// The wall a redirect from `from` to `target` runs into, if one is declared.
    static func loginWall(
        redirectFrom from: URL?, to target: URL?, in walls: [LoginWall] = loginWalls
    ) -> LoginWall? {
        walls.first { $0.matches(redirectFrom: from, to: target) }
    }

    /// One catalog entry, in the shape `duo verify` sweeps registries in.
    ///
    /// The catalog is not a recipe registry — there is no pattern to re-derive
    /// and no version to parse out of a page. What it publishes is an ADDRESS,
    /// and the thing that rots is whether that address still answers with a
    /// feed a default-channel install can use. A case carries the address and how
    /// we came to hand it out; a superseded entry also carries its justification.
    public struct VerificationCase: Sendable, Equatable {
        public enum Kind: String, Sendable {
            /// From ``feeds``: an address the bundle never states.
            case fillIn = "fill-in"
            /// From ``supersededFeeds``: an address that overrides one the
            /// bundle does state.
            case superseded
            /// Not from this table: a `ChannelBinding` resolution's
            /// `feedOverride` — see ``ChannelBinding/feedVerificationCases``.
            case channel
        }
        public let bundleID: String
        public let kind: Kind
        /// The address `AppScanner` would write onto the row.
        public let feed: URL
        /// Superseded entries only: the declared address this entry replaces and
        /// matches exactly. It may be stale or now serve a different product.
        /// Nil for a fill-in, which overrides nothing.
        public let declared: URL?
        /// Why this superseded entry is justified. Nil for a fill-in or channel
        /// entry. Feed validation is still performed for every justification.
        public let supersessionJustification: SupersessionJustification?
        /// Channel entries only: the resolution that hands `feed` out, so the
        /// sweep reads the feed as the bound install reads it (`AppScanner`
        /// makes that channel authoritative). Nil for this table's own entries.
        public var resolution: ResolvedChannel? = nil

        init(
            bundleID: String, kind: Kind, feed: URL, declared: URL?,
            supersessionJustification: SupersessionJustification? = nil,
            resolution: ResolvedChannel? = nil
        ) {
            self.bundleID = bundleID
            self.kind = kind
            self.feed = feed
            self.declared = declared
            self.supersessionJustification = supersessionJustification
            self.resolution = resolution
        }

        /// Stable sweep key, same shape as every other registry's, so the
        /// baseline and the issue history key on it the same way.
        ///
        /// A channel entry carries its channel — `feed:<bundle id>:<channel>`,
        /// the shape `Reconcile.qualifier` reads — because one app can hand out
        /// one address per channel. This table's ids never have that third
        /// part, so the two kinds cannot share an id.
        public var recipeID: String {
            guard let resolution else { return "feed:\(bundleID)" }
            let id = "feed:\(bundleID):\(resolution.channel.rawValue)"
            // The original Rex IDs carry the arm64 feeds' baseline and issue history.
            if bundleID == RexChannel.bundleID, RexChannel.universalFeeds.contains(feed) {
                return id + ":universal"
            }
            return id
        }
    }

    /// Every entry, both halves, sorted so a run's output and the baseline it
    /// writes do not reorder themselves with the dictionaries' hashing.
    ///
    /// Derived from the tables rather than written out again beside them: a
    /// second list is a list that can be short by one, and a catalog entry
    /// nothing sweeps is precisely the state #324 was filed about.
    public static var verificationCases: [VerificationCase] {
        let fillIns = resolvedFeeds.map {
            VerificationCase(bundleID: $0.key, kind: .fillIn, feed: $0.value, declared: nil)
        }
        let superseded = supersededFeeds.map {
            VerificationCase(bundleID: $0.key, kind: .superseded,
                             feed: $0.value.live, declared: $0.value.declared,
                             supersessionJustification: $0.value.justification)
        }
        return (fillIns + superseded).sorted { $0.recipeID < $1.recipeID }
    }

    /// The curated feed for an app that publishes none of its own, if we have one.
    /// Case-insensitive on bundle id, matching `ChangelogCatalog`'s convention.
    public static func feed(forBundleID bundleID: String?, installedVersion: String? = nil) -> URL? {
        guard let bundleID else { return nil }
        let key = bundleID.lowercased()
        let current = resolvedFeeds[key]
        guard let installedVersion else { return current }
        return RogueAmoebaAppcast.installedFeed(bundleID: key, version: installedVersion, current: current)
    }

    /// The live feed to use in place of `declaredFeed`, when that is an address we
    /// have recorded as abandoned for this app.
    ///
    /// Nil unless `declaredFeed` matches the recorded dead address exactly. A
    /// bundle-id-only lookup would pin the app to our copy of the truth and keep
    /// pinning it after the vendor fixes their plist; matching the address means
    /// the entry expires by itself the moment the app stops naming the dead feed.
    /// Transmit also needs the installed generation: releases with different
    /// licenses name the same bare address, which needs a product query.
    public static func replacement(
        forBundleID bundleID: String?, declaredFeed: URL?, installedVersion: String? = nil
    ) -> URL? {
        if bundleID?.lowercased() == com_panic_Transmit.bundleID.lowercased() {
            return com_panic_Transmit.replacement(for: declaredFeed, installedVersion: installedVersion)
        }
        guard let bundleID, let declaredFeed,
              let entry = supersededFeeds[bundleID.lowercased()],
              entry.declared.absoluteString == declaredFeed.absoluteString
        else { return nil }
        return entry.live
    }

    /// A recorded GitHub feed move can leave absolute release links inside the
    /// appcast pointing at the old repository. Move those links with the feed,
    /// only for this app, this exact replacement feed and the old repository's
    /// release paths. The archive's signature, size and version stay unchanged.
    static func relocatedReleaseURL(_ url: URL, forBundleID bundleID: String?, feedURL: URL) -> URL {
        guard let bundleID, let entry = supersededFeeds[bundleID.lowercased()],
              feedURL == entry.live,
              let oldRoot = githubReleaseFeedRoot(entry.declared),
              let newRoot = githubReleaseFeedRoot(entry.live),
              var parts = githubComponents(url)
        else { return url }
        let path = parts.percentEncodedPath
        guard ["download", "tag"].contains(where: {
            path.hasPrefix(oldRoot + "/releases/\($0)/")
        }) else { return url }
        parts.percentEncodedPath = newRoot + path.dropFirst(oldRoot.count)
        return parts.url ?? url
    }

    private static func githubReleaseFeedRoot(_ url: URL) -> String? {
        guard let parts = githubComponents(url), parts.query == nil, parts.fragment == nil else { return nil }
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 7, path[0].isEmpty,
              Array(path.dropFirst(3)) == ["releases", "latest", "download", "appcast.xml"]
        else { return nil }
        return "/\(path[1])/\(path[2])"
    }

    private static func githubComponents(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host?.lowercased() == "github.com",
              parts.port == nil, parts.user == nil, parts.password == nil
        else { return nil }
        return parts
    }
}
