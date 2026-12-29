import Foundation

/// Mac App Store availability for an app, used to explain region locking.
public struct AppStoreAvailability: Sendable, Hashable {
    /// The App Store numeric track id, used to build a direct product link.
    public let trackID: Int
    /// Region whose storefront actually lists the app, e.g. "cn".
    public let availableRegion: String
    /// Region of the signed-in App Store account, e.g. "us" (nil if unknown).
    public let homeRegion: String?

    /// Whether the *latest* App Store build is installable here at all. nil =
    /// not checked / couldn't tell (assume compatible).
    ///
    /// Two different questions feed this, depending on which of `resolve()`'s
    /// three branches produced it — the row never needs to know which, only the
    /// verdict:
    ///   - For a wrapped iPhone/iPad app run on Apple Silicon (`remoteVersion
    ///     (checkMacCompat:)`): does the *iOS binary* still run on a Mac at all.
    ///     Vendors can drop Mac support in a newer release, so the newest
    ///     version may be real but uninstallable here — the App Store shows
    ///     "Not compatible with this device". This is `MacCompatibilityReading
    ///     .macSupported`.
    ///   - For a native Mac build or an iOS-on-Mac listing whose Mac build is a
    ///     separate release line (`nativeMacVersion` / `iosOnMacVersion`): does
    ///     the LISTING still publish a Mac build at all — a copy that already
    ///     IS the Mac build asks a different question than a wrapped one does.
    ///     This is `MacCompatibilityReading.publishesMacBuild`. Before issue
    ///     #545's second consequence was fixed, these two branches never set
    ///     this field, so a native-Mac listing that genuinely dropped Mac
    ///     support got no warning.
    ///
    /// ⚠️ Neither reading is a straight copy of Apple's `isIOSBinaryMacOSCompatible`
    /// flag, which answers only the first, narrower question and therefore
    /// reads `false` for every app that ships its own native Mac build. See
    /// `MacAppStoreSource.MacCompatibilityReading` for the measurements behind
    /// both readings and the second signal (`appPlatforms`) each one takes.
    public let latestMacCompatible: Bool?

    /// The macOS floor the *latest* App Store build states for its Mac build,
    /// reduced to the bare numeric run ("15.6"). nil when the page states
    /// none, or couldn't be read — `AppStoreGate.resolve` treats nil the same
    /// way it treats `latestMacCompatible == nil`: assume this Mac can run it,
    /// so a scrape failure never hides a real update.
    ///
    /// See `MacAppStoreSource.MacCompatibilityReading.minimumMacOS` for where
    /// this comes from and the storefront-localization trap its extraction
    /// avoids.
    public let latestMinimumMacOS: String?

    /// The store's own listing title, e.g. "DingDing: Redefine Work in AI" for the
    /// app whose bundle is named "DingTalk". nil when the lookup didn't supply one.
    ///
    /// It exists because the product page renders THIS name, not the bundle's, and
    /// `AppStoreAXInstaller` has to recognise the page it landed on before pressing
    /// anything. Matching on the bundle name instead was wrong in both directions
    /// (measured 2026-09-04, DingTalk): for the ~2.5 s before the page finishes
    /// rendering the hero lockup carries the *developer* line ("DingTalk (China)
    /// Information Technology Co., Ltd."), which contains the bundle name and let
    /// the press through by coincidence; once rendered, that line is replaced by the
    /// subtitle and the bundle name is nowhere on the page, so every later lookup
    /// failed and the download reported 0% for its whole run.
    public let storeName: String?

    // `storeName` has no default on purpose: it is the name the App Store renders,
    // and a producer that forgets it doesn't fail — it quietly sends the AX installer
    // back to matching on the bundle name, which is the bug this field exists to fix.
    // Every construction site should have to answer the question.
    public init(trackID: Int, availableRegion: String, homeRegion: String?,
                latestMacCompatible: Bool? = nil, latestMinimumMacOS: String? = nil, storeName: String?) {
        self.trackID = trackID
        self.availableRegion = availableRegion
        self.homeRegion = homeRegion
        self.latestMacCompatible = latestMacCompatible
        self.latestMinimumMacOS = latestMinimumMacOS
        self.storeName = storeName
    }

    /// True when we know the newest build no longer supports this Mac, so even
    /// though a newer version exists the user can't install it here.
    public var isLatestMacIncompatible: Bool { latestMacCompatible == false }

    /// True when the app isn't listed in the signed-in account's storefront, so
    /// the App Store will refuse to open/update it ("App Not Available").
    public var isRegionMismatch: Bool {
        guard let homeRegion else { return false }
        return availableRegion.lowercased() != homeRegion.lowercased()
    }

    /// Deep link straight to the product page in the App Store app. Lands on the
    /// page directly when the account's region matches; otherwise the store
    /// still shows "App Not Available".
    public var deepLink: URL? {
        URL(string: "macappstore://apps.apple.com/app/id\(trackID)")
    }
}

/// One past release a source told us about in passing — a version and the date
/// it was published. Sources that hand back a multi-entry feed (a Sparkle appcast,
/// a GitHub releases list) carry these so the release timeline can backfill an
/// app's history in one shot, instead of only ever learning the latest.
///
/// `publishedAt` and `vendorDay` are the same two tiers `RemoteVersion` and
/// `ReleaseEvent` carry (see `ReleaseTimelineStore`'s three-tier design):
/// exactly one is set for an entry that came from a source that could date the
/// release at all, and both are nil for none of the entries a compliant source
/// produces (an unparseable date simply isn't turned into an entry).
public struct ReleaseHistoryEntry: Sendable, Hashable {
    public let version: String
    /// The vendor's release moment, to the minute. nil when the source could
    /// only supply a day (see ``vendorDay``).
    public let publishedAt: Date?
    /// The vendor's calendar day (UTC start-of-day) for this release, when the
    /// source stated a day but no time of day. nil when ``publishedAt`` is set.
    public let vendorDay: Date?

    public init(version: String, publishedAt: Date? = nil, vendorDay: Date? = nil) {
        self.version = version
        self.publishedAt = publishedAt
        self.vendorDay = vendorDay
    }
}

/// A binary patch that upgrades ONE specific installed build to this release —
/// Sparkle's `<sparkle:deltas><enclosure sparkle:deltaFrom="…">`.
///
/// Not an installer: applying it needs the exact bundle it was cut against, so a
/// patch is only usable when `fromBuild` equals what is on disk right now. The
/// vendor publishes a handful per release (ChatGPT 5, Docker 13, Keka 8), so the
/// match either lands or it doesn't — and when it doesn't, the full archive is
/// the answer, not a smaller patch.
///
/// Worth having because the ratio is not marginal: measured on the real feeds,
/// Keka's 1.6.5→1.6.7 patch is 519 KB against a 32.9 MB archive, and ChatGPT's
/// consecutive-build patch is 713 KB against 605 MB.
public struct DeltaPatch: Sendable, Hashable {
    /// `sparkle:deltaFrom` — the build this patch upgrades FROM. Compared against
    /// the installed `CFBundleVersion`, which is what Sparkle cut the patch
    /// against; a marketing-version match would be wrong on any app whose two
    /// numbers differ.
    /// NSH uses the packaged SemVer instead, independently of CFBundleVersion.
    public let fromBuild: String
    public let url: URL
    /// `length` — patch size in bytes, when declared.
    public let size: Int64?
    /// The patch's own Ed25519 signature. A signed feed signs each delta
    /// separately from the archive, so this is the one to verify when the patch
    /// is what we downloaded. Sparkle: `sparkle:edSignature`, over the file.
    /// MyGo: the manifest's `signature`, over the file's SHA-256.
    public let edSignature: String?
    /// The key a MyGo patch's signature is checked against: the vendor's MyGo
    /// update key, which the recipe states (`VendorInstallSpec.myGoPublicKey`).
    /// Nil for Sparkle, whose key is the installed app's `SUPublicEDKey`.
    public let publicKey: String?
    /// Which tool can read the patch. Decides how `DeltaApplier` applies it and
    /// whether this build can at all (Sparkle's needs the bundled `BinaryDelta`).
    public let format: DeltaFormat
    var nshHashes: NSHDelta.Hashes?
    /// The version the patch builds, for formats that state it inside the patch
    /// (MyGo's index does): applying refuses a patch that builds anything else.
    /// Nil for Sparkle, whose `BinaryDelta` checks the result's hash itself.
    public let toVersion: String?

    public init(
        fromBuild: String, url: URL, size: Int64? = nil, edSignature: String? = nil,
        format: DeltaFormat = .sparkle, toVersion: String? = nil, publicKey: String? = nil
    ) {
        self.fromBuild = fromBuild
        self.url = url
        self.size = size
        self.edSignature = edSignature
        self.format = format
        self.toVersion = toVersion
        self.publicKey = publicKey
    }
}

/// A MyGo Ed25519 signature of a download, over its SHA-256 (`update.Verify` in
/// `github.com/egoist/mygo`), with the key it must verify against.
public struct MyGoSignature: Sendable, Hashable {
    /// The vendor's MyGo update key, base64 (the recipe's `myGoPublicKey`).
    public let publicKey: String
    /// The manifest's `signature` for exactly this download; nil when the body
    /// published none for it, which the installer refuses.
    public let signature: String?

    public init(publicKey: String, signature: String?) {
        self.publicKey = publicKey
        self.signature = signature
    }
}

/// The patch formats `DeltaApplier` can apply.
public enum DeltaFormat: String, Sendable, Hashable {
    /// Sparkle's binary delta, applied by the bundled `BinaryDelta`.
    case sparkle
    /// MyGo's `mygo delta 1` (`github.com/egoist/mygo`, `internal/update/delta.go`),
    /// applied natively by `MyGoDelta`.
    case myGo
    /// NSH zstd prefix patch from a canonical tar to the new release tar.
    case nsh
}

/// What a downloaded build's trust rests on, as declared by the rule that
/// resolved it — so the policy and the detail pane know it before anything is
/// downloaded, and the installer knows which gate 3 to run.
public enum InstallTrust: Sendable, Hashable, CaseIterable {
    /// A Developer ID signature with the installed app's Team ID. Every route
    /// but the one below. A published SHA-256 (`RemoteVersion.expectedSHA256`),
    /// when the source has one, is checked on top of it, never instead of it.
    case developerID
    /// No Team ID on either side (ad-hoc signed): the download's only proof is
    /// that its SHA-256 equals the `digest` GitHub's API publishes for that
    /// release asset. That proves "the bytes on the release page", not who put
    /// them there — so it is offered only when the user turned on
    /// `UpdateSettings.allowsDigestOnlyInstalls`, and the installer re-checks
    /// that at click time (`VendorInstaller`).
    case publishedDigestOnly
    /// No Team ID on either side (ad-hoc signed), for an app built with MyGo
    /// (`MyGoUpdateSource`): the download's proof of origin is its MyGo Ed25519
    /// signature (`myGoSignature`), checked with the key linked into the
    /// INSTALLED binary — exactly what the app's own updater checks it with, and
    /// a key only the vendor's build step holds the private half of. Patches
    /// carry their own signature under the same key, so unlike the digest route
    /// this one may take a delta. Not behind `UpdateSettings.allowsDigestOnlyInstalls`:
    /// the anchor is the installed copy's own key, as for the app's own updater
    /// (and as for a Sparkle app without a Team ID, `SparkleInstaller`'s key-only
    /// route). Followed by the same ad-hoc identity gates as `publishedDigestOnly`.
    case myGoSignatureOnly
    /// Ad-hoc NSH bundle. Its packaged key authenticated the manifest's archive digest.
    case nshSignatureOnly
}

/// What a single update source reports as the newest available release.
public struct RemoteVersion: Sendable, Hashable {
    /// Marketing version, e.g. "1.96.0" (`sparkle:shortVersionString`).
    public let shortVersion: String?
    /// The updater answered that this installed marketing version has no offer.
    /// Kept apart from the release versions used for display and comparison.
    public var noOfferForInstalledVersion: String?
    /// Build version, e.g. "1.96.0" or "45830" (`sparkle:version`). This is
    /// Sparkle's canonical comparison key.
    public let version: String?
    /// Which of the installed bundle's build identifiers ``version`` is expressed
    /// in. `.bundle` — `CFBundleVersion` — for every source but the Mozilla
    /// pre-release probes, which report the `BuildID` Mozilla's update service and
    /// `application.ini` share. Stated rather than inferred because the two
    /// namespaces are both bare numbers: compared against each other they do not
    /// error, they answer the same thing forever.
    public let buildNamespace: InstalledApp.BuildNamespace
    /// Whether ``shortVersion`` is the app's own `CFBundleShortVersionString` —
    /// the same namespace the installed bundle reports — and may therefore be
    /// COMPARED against it. `UpdateChecker.evaluate` reads this to refuse an
    /// update that would walk the marketing version backwards.
    ///
    /// Stated rather than inferred, and **false by default meaning "not
    /// established", not "known different"** — the same discipline
    /// ``buildNamespace`` follows, for the same reason: a marketing string and a
    /// display label compared against each other do not error, they answer wrong
    /// forever. `XcodeReleasesSource` is the proof that the two exist side by
    /// side: it puts "27.0 beta 6" here against an installed "27.0", and says so
    /// in its own comment.
    ///
    /// Set where the field is the bundle's own string by construction, and only
    /// there: `SparkleAppcastSource` (`sparkle:shortVersionString` is what the
    /// vendor's own updater compares, and it was measured against every feed this
    /// machine reads) and a `VendorProbeRecipe.Mode.redirectArchiveInfoPlist`
    /// recipe (the value is read out of the artifact's own `Info.plist`). Turning
    /// it on for another source is a measurement, not a default.
    public let marketingMatchesBundle: Bool
    /// Where to download the new build (Sparkle `enclosure url`). This is the
    /// ARTIFACT — a .dmg/.pkg/.zip the installer fetches. Never surface it as a
    /// link for the user to click: opening it in a browser starts a download
    /// instead of showing a page. Use ``pageURL`` for that.
    public let downloadURL: URL?

    // Ephemeral signed URL. Keep it out of downloadURL (CLI output and persisted rows).
    var packageOffer: VendorPackageOffer?
    /// A human-facing web page for this app: the vendor's official download page,
    /// a GitHub release page, an App Store product page. This — not
    /// ``downloadURL`` — is what an "Open page" affordance opens. Nil for sources
    /// that only ever resolve an artifact (a bare Sparkle appcast has no page), in
    /// which case the UI shows no such link rather than handing the user a file.
    public let pageURL: URL?
    /// What the INSTALLED build should be called, when the source is the only thing
    /// that can name it. Xcode is the case that needs it: on disk a beta says only
    /// "27.0" and its build (`27A5194q`) is opaque — that it is *beta 1* is a fact
    /// that lives in the release index, not in the bundle. Nil for every source
    /// whose apps can name themselves, and the UI falls back to the installed
    /// marketing version as before.
    public let installedDisplayVersion: String?
    /// Declared size of the download in bytes (Sparkle `<enclosure length>`,
    /// GitHub asset `size`), when the source publishes one — lets "Update All"
    /// order the batch smallest-first instead of alphabetically. Nil when the
    /// source doesn't know.
    public let downloadSize: Int64?

    /// External electron-builder map for the exact ZIP this answer selected.
    /// A download optimization only; it never replaces the archive's digest.
    public let electronBlockmapURL: URL?
    /// EdDSA signature of the enclosure, used to verify the download later.
    public let edSignature: String?
    /// Minimum macOS version the release requires, if declared.
    ///
    /// No production code reads this; only `OSFloorIsLoadBearingTests` does, to
    /// pin that each writer carries the floor through. A row that renders
    /// "requires macOS N" would be its first consumer (#634 part 3).
    ///
    /// The floor is enforced where a source CHOOSES its candidate, before a
    /// `RemoteVersion` exists: all three writers — `SparkleAppcastSource.usableItems`,
    /// `XcodeReleasesSource.offer`, `AlcoveUpdateSource.remote(from:token:osVersion:)`
    /// — filter on it first (#640). `HostOS`'s doc comment lists the floor sites.
    ///
    /// ⚠️ Setting this is not a gate. `UpdateChecker.evaluate` deliberately
    /// asks nothing about the host (see its doc comment), so a source that sets
    /// this without filtering on it gets no detection-time refusal at all. The
    /// only backstop is install-time gate 6 (`SignatureVerifier.verifyRunnableSystemVersion`,
    /// and `PackageInstaller.verifyPayloadSystemVersion` for pkgs), which reads
    /// the downloaded artifact's own declared floor — not this property — and so
    /// refuses only after the download. It exists only on routes we download
    /// and install ourselves; a `requiresManualInstaller` source has no backstop.
    public let minimumSystemVersion: String?
    /// Human-readable name of the source that produced this ("Sparkle" etc.).
    public let sourceName: String

    /// Sparkle `minimumAutoupdateVersion`: the vendor-declared build version
    /// below which this release must not silently auto-install. When set, it is
    /// the authoritative "is this a notable/paid-boundary upgrade?" signal — we
    /// trust it over the version-number heuristic. Expressed in build-version
    /// (`sparkle:version`) terms. Nil for non-Sparkle sources and most feeds.
    public let minimumAutoupdateVersion: String?

    /// Source-specific identifier needed to act on this update — currently the
    /// Homebrew cask token, used by `brew install --cask`.
    public let sourceIdentifier: String?

    /// Mac App Store availability/region info, when this came from the App Store.
    public let appStore: AppStoreAvailability?

    /// Installation needs a separate installer or a user-controlled handoff.
    /// Normal Homebrew PKGs use Brew; `homebrewManualInstaller` distinguishes
    /// its declared manual installers from vendor/Sparkle packages.
    public let requiresManualInstaller: Bool

    /// For a `Vendor` update we can install in place: the archive format of
    /// `downloadURL`, so `VendorInstaller` unpacks it correctly. Nil for sources
    /// that don't drive a vendor in-place install.
    public let vendorInstallerKind: VendorInstallerKind?
    public let vendorInstallerApp: VendorInstallerApp?
    /// The package must match the offered release in its signed Info.plist.
    /// Cutter's bundle appends build metadata to the published version.
    public let requiresExactPackageVersion: Bool

    /// Sparkle `sparkle:installationType="package"`: the enclosure is an archive
    /// (AdGuard ships a `.dmg`) whose root holds a `.pkg`, not an `.app`, so it
    /// goes to the system installer like a bare `.pkg` enclosure does. False for
    /// every other source, and for a Sparkle item that leaves the type out —
    /// Sparkle then decides by extension, which `UpdatePolicy` already does.
    public let sparklePackageEnclosure: Bool

    /// This feed's enclosure can change independently of its advertised build.
    /// One-click installation must inspect the app bundle and match `version`.
    public let requiresMatchingSparkleBuild: Bool

    /// Optional expected SHA-512 (base64) of the vendor download, verified before
    /// unpacking. Nil when the feed doesn't publish one.
    public let expectedSHA512: String?

    /// SHA-256 (hex) of the download. Two sources set it:
    ///  - a GitHub rule: the `digest` GitHub's API reports for the release asset,
    ///    read from the same release object as the URL; nil when the asset has none
    ///    (GitHub did not backfill assets uploaded before June 2025). For a
    ///    `.publishedDigestOnly` rule it is the whole proof of origin; for a
    ///    `.developerID` rule it is checked before the Team-ID gate, ON TOP of it,
    ///    and its absence changes nothing;
    ///  - a vendor recipe whose `checksumFormat` is `.sha256Hex`: checked before
    ///    unpacking, ON TOP of the Team-ID gate, like `expectedSHA512`.
    /// Which of the two it is follows `installTrust`, never the field's presence.
    public let expectedSHA256: String?

    /// What this download's trust rests on. See `InstallTrust`.
    public let installTrust: InstallTrust

    /// MyGo's signature of the download, set when the recipe states the vendor's
    /// MyGo key (`VendorInstallSpec.myGoPublicKey`). `VendorInstaller` checks it
    /// before unpacking, ON TOP of the Team-ID gate, and a nil `signature` inside
    /// is refused: a stated key means every archive is signed.
    public let myGoSignature: MyGoSignature?
    var nshArchive: NSHUpdateSource.Archive?

    /// Path inside the unpacked download of a second archive holding the real
    /// app, for vendors who ship an installer stub. See
    /// `VendorInstallSpec.nestedArchivePath`. Nil for every ordinary download.
    public let nestedArchivePath: String?

    /// Pattern of the inner archive carrying a bare `Contents` directory, for a
    /// vendor update shaped like an input method's own. See
    /// `VendorInstallSpec.contentsArchivePattern`. Nil for every ordinary download.
    public let contentsArchivePattern: String?

    /// Extra HTTP headers to send when downloading `downloadURL`. Empty for most
    /// sources; set by vendor recipes whose CDN sits behind a WAF that only
    /// serves the binary to browser-like requests (e.g. Oray's `dw.oray.com`
    /// needs a `Referer`, else it returns an anti-bot challenge page).
    public let downloadHeaders: [String: String]

    /// Inline release notes when the source ships them as text/HTML — Sparkle's
    /// `<description>`, a GitHub release `body`. Rendered directly in the detail
    /// window. Nil for sources that publish no notes (most vendor probes).
    public let releaseNotesHTML: String?

    /// Structured changelog parsed from a GitHub release body. When present,
    /// rendered natively via `ChangelogEntryView` instead of the flat markdown blob.
    public let structuredChangelog: Changelog?

    /// A web page with the app's changelog/release notes, for sources that don't
    /// give us inline text (vendor sites, GitHub release page). Embedded in a web
    /// view as the fallback when `releaseNotesHTML` is nil. May be set alongside
    /// `releaseNotesHTML` as an "see full changelog" link.
    public let changelogURL: URL?

    /// When the vendor *published* this release, parsed from the feed's own
    /// timestamp (Sparkle `<pubDate>`, GitHub/Alcove `published_at`), when that
    /// timestamp names a real time of day. This is the authoritative release
    /// moment — to the minute — that the release timeline records. Nil for
    /// sources that publish no trustworthy time (most vendor probes, MAS,
    /// Homebrew, and any feed that names only a day — see ``vendorDay``); those
    /// are never plotted as "when it was released", only ever as "when we
    /// noticed" (or, for `vendorDay`, "what day it was"). See `ReleaseTimelineStore`.
    public let publishedAt: Date?

    /// When the vendor published this release, to the DAY only — set when the
    /// feed's own timestamp names a calendar day but no time (e.g. a bare
    /// `"2026-08-31"` `<pubDate>`). A real vendor-stated fact, but never eligible
    /// to stand in for ``publishedAt``: we don't know the hour, and often not
    /// even the vendor's time zone, so inventing either would be a fabrication.
    /// The release timeline records this at its own tier — shown as a date only,
    /// never plotted on the release-habits heatmap. Mutually exclusive with
    /// ``publishedAt``: a source sets at most one of the two per release. See
    /// `ReleaseDate.parseWithPrecision` and `ReleaseTimelineStore`.
    public let vendorDay: Date?

    /// The publisher's version label for the release timeline, when it differs
    /// from the version inside the app. Rune's GitHub tag identifies the same
    /// release when it appears in ``releaseHistory`` on a later check.
    public let publisherVersion: String?

    /// Past releases the source surfaced alongside the latest — every dated entry
    /// in a Sparkle appcast / GitHub releases list, so the timeline can backfill
    /// an app's whole visible history at once (the latest is included too; the
    /// store dedupes on version + vendor date, and both paths read that date from
    /// the same item, so the overlap costs nothing). Empty for sources that only
    /// resolve one release.
    public let releaseHistory: [ReleaseHistoryEntry]

    /// The channel of the rule that produced this answer.
    ///
    /// Set by every GitHub rule, not only the discovering one — so it is NOT a
    /// flag meaning "discovery happened", and `UpdateChecker` deliberately tests
    /// it for nil rather than reading it as one. For every other app it merely
    /// echoes the bundle's own signals, because the rule was selected by them;
    /// the case it exists for is UTM, whose installed app cannot distinguish its
    /// tracks and whose exact release record can.
    ///
    /// A `var` because it goes STALE: it describes the copy that was on disk when
    /// the check ran, so a rescan that finds a different version there must clear
    /// it rather than carry a claim about a copy that is gone
    /// (`carriedForward(onto:remote:status:proven:)`).
    public var releaseChannel: ReleaseChannel?

    /// Binary patches this release publishes, one per build it can upgrade from.
    /// Empty for every source that doesn't publish them, which is most of them —
    /// see `DeltaPatch`, which names the feeds that do and what the patches are
    /// worth. (This used to say the same thing as a count of the feeds readable
    /// on one machine. `DeltaPatch`'s version is about the feeds themselves, so
    /// anyone can go and look.)
    public let deltas: [DeltaPatch]

    /// The vendor's own order for builds whose ids carry none a string comparison
    /// can read — set by a recipe that declares `VendorProbeRecipe.buildLineage`,
    /// and by `XcodeReleasesSource` (Apple build ids: beta `27A5237l` precedes RC
    /// `27A266a`). When present it is the whole answer to "is this newer":
    /// `UpdateChecker.evaluate` and the other direction checks ask it instead of
    /// `VersionComparator`, and a pair it cannot place is "cannot tell", never a
    /// coin flip. nil for every other source. See `BuildLineage`.
    public let buildLineage: BuildLineage?

    /// A newer release this source left out because the user's subscription does
    /// not cover it — Surge and TablePlus, see `SubscriptionWindow`. nil for every other
    /// answer.
    public let subscriptionHold: SubscriptionHold?

    /// The channel of the build this answer would INSTALL, when the source can
    /// name it independently of the copy on disk. Only `HomebrewCaskSource` sets
    /// it, to `.stable` for a standard cask (`CaskEntry.isStandardStableCask`); nil
    /// everywhere else means "not stated", never "stable".
    ///
    /// Not `releaseChannel`, which describes the INSTALLED copy. The two differ
    /// exactly when brew is about to put a stable build over a copy the user
    /// replaced with a nightly or beta — `UpdateResult.replacesChannelWithStable`.
    /// About the cask, not the copy, so `carriedForward` keeps it across a rescan.
    public var offeredChannel: ReleaseChannel?

    /// An official cask marked `auto_updates` answered: the app's own updater
    /// is its channel (`BrewFallbackPolicy`). Set by `HomebrewCaskSource` only.
    public var homebrewSelfUpdating = false

    /// The cask version Homebrew records as installed for this exact copy
    /// (`BrewLocalInventory.installedVersion`), cut at its first "," or ":" the
    /// way the cask's own version is. `UpdateChecker.evaluate` compares against it
    /// where the bundle's marketing string is older
    /// (`InstalledApp.comparedWithHomebrewRecord`).
    ///
    /// Set by `HomebrewCaskSource`, and copied by `UpdateChecker` onto the answer
    /// of a source asked after Homebrew said "up to date": that source reads the
    /// same bundle, so without it the next source re-offers what brew installed.
    /// It rides on the remote, not the app, so a rescan's re-evaluation
    /// (`ScanRowAssembly`) and the pre-install re-check compare the same way the
    /// check did.
    public var homebrewRecordedVersion: String?

    /// The official receipt token when it can supply installed-channel evidence.
    var installedCaskToken: String?

    /// Complete Cask version identities. These are opaque Brew identifiers, not
    /// CFBundleVersion values: comma/colon suffixes can be hashes or dates.
    /// `installer manual` path. Execution resolves it again through Brew;
    /// this marks a user-controlled handoff, never a direct PKG/helper route.
    public var homebrewManualInstaller: String?
    public var homebrewCaskVersion: String?
    public var homebrewInstalledCaskVersion: String?
    /// A Brew pin blocks this source alone; explicit other-source fallback keeps
    /// the user's existing policy and is not made a global application hold.
    public var homebrewPinned = false
    /// The selected owning cask's release is known not to support this host.
    /// Detection and provenance remain available; every install offer and the
    /// coordinator's entry gate refuse it.
    public var homebrewIncompatibility: CaskIncompatibility?

    public init(
        shortVersion: String?,
        version: String?,
        buildNamespace: InstalledApp.BuildNamespace = .bundle,
        marketingMatchesBundle: Bool = false,
        downloadURL: URL?,
        pageURL: URL? = nil,
        installedDisplayVersion: String? = nil,
        downloadSize: Int64? = nil,
        electronBlockmapURL: URL? = nil,
        edSignature: String? = nil,
        minimumSystemVersion: String? = nil,
        sourceName: String,
        minimumAutoupdateVersion: String? = nil,
        sourceIdentifier: String? = nil,
        appStore: AppStoreAvailability? = nil,
        requiresManualInstaller: Bool = false,
        vendorInstallerKind: VendorInstallerKind? = nil,
        vendorInstallerApp: VendorInstallerApp? = nil,
        requiresExactPackageVersion: Bool = false,
        sparklePackageEnclosure: Bool = false,
        requiresMatchingSparkleBuild: Bool = false,
        expectedSHA512: String? = nil,
        expectedSHA256: String? = nil,
        installTrust: InstallTrust = .developerID,
        myGoSignature: MyGoSignature? = nil,
        nestedArchivePath: String? = nil,
        contentsArchivePattern: String? = nil,
        downloadHeaders: [String: String] = [:],
        releaseNotesHTML: String? = nil,
        structuredChangelog: Changelog? = nil,
        changelogURL: URL? = nil,
        publishedAt: Date? = nil,
        vendorDay: Date? = nil,
        publisherVersion: String? = nil,
        releaseHistory: [ReleaseHistoryEntry] = [],
        deltas: [DeltaPatch] = [],
        releaseChannel: ReleaseChannel? = nil,
        buildLineage: BuildLineage? = nil,
        subscriptionHold: SubscriptionHold? = nil
    ) {
        self.shortVersion = shortVersion
        self.version = version
        self.buildNamespace = buildNamespace
        self.marketingMatchesBundle = marketingMatchesBundle
        self.downloadURL = downloadURL
        self.pageURL = pageURL
        self.installedDisplayVersion = installedDisplayVersion
        self.downloadSize = downloadSize
        self.electronBlockmapURL = electronBlockmapURL
        self.edSignature = edSignature
        self.minimumSystemVersion = minimumSystemVersion
        self.sourceName = sourceName
        self.minimumAutoupdateVersion = minimumAutoupdateVersion
        self.sourceIdentifier = sourceIdentifier
        self.appStore = appStore
        self.requiresManualInstaller = requiresManualInstaller
        self.vendorInstallerKind = vendorInstallerKind
        self.vendorInstallerApp = vendorInstallerApp
        self.requiresExactPackageVersion = requiresExactPackageVersion
        self.sparklePackageEnclosure = sparklePackageEnclosure
        self.requiresMatchingSparkleBuild = requiresMatchingSparkleBuild
        self.expectedSHA512 = expectedSHA512
        self.expectedSHA256 = expectedSHA256
        self.installTrust = installTrust
        self.myGoSignature = myGoSignature
        self.nestedArchivePath = nestedArchivePath
        self.contentsArchivePattern = contentsArchivePattern
        self.downloadHeaders = downloadHeaders
        self.releaseNotesHTML = releaseNotesHTML
        self.structuredChangelog = structuredChangelog
        self.changelogURL = changelogURL
        self.publishedAt = publishedAt
        self.vendorDay = vendorDay
        self.publisherVersion = publisherVersion
        self.releaseHistory = releaseHistory
        self.deltas = deltas
        self.releaseChannel = releaseChannel
        self.buildLineage = buildLineage
        self.subscriptionHold = subscriptionHold
    }

    /// Best version string to show the user.
    ///
    /// Marketing-first, which is right for DISPLAY and wrong for comparison — for
    /// a vendor that freezes its marketing string this is the same value release
    /// after release. Anything deciding "is this newer" wants ``versionSide``.
    public var displayVersion: String? {
        if sourceName == "Homebrew", !requiresManualInstaller, let full = homebrewCaskVersion,
           let recorded = homebrewInstalledCaskVersion, full != recorded,
           full.split(whereSeparator: { $0 == "," || $0 == ":" }).first
            == recorded.split(whereSeparator: { $0 == "," || $0 == ":" }).first {
            return full
        }
        return shortVersion ?? version
    }

    /// Both halves of what the source reported, for comparison. `version` is the
    /// build (Sparkle's `sparkle:version`, its canonical comparison key); some
    /// sources report the marketing string there too, which is why the pair is
    /// passed on rather than collapsed here.
    public var versionSide: VersionSide {
        VersionSide(marketing: shortVersion, build: version)
    }
}

extension UpdateResult {
    /// The channel to present and use for channel-specific notes. Normally the
    /// installed bundle already knows it; a source may override only when it has
    /// stronger evidence tied to that exact installed release.
    ///
    /// Order matters: this check's own evidence, then what an earlier check
    /// proved about the same copy (see `provenChannel` — without it a failed
    /// check would silently repaint a Beta row as Stable), then the bundle's own
    /// signals.
    public var effectiveReleaseChannel: ReleaseChannel {
        remote?.releaseChannel ?? provenChannel ?? caskChannel ?? app.releaseChannel
    }

    /// Cached and rechecked offers can only be compared within a distribution.
    /// A Store receipt can change at the same version. A Classic cask can also
    /// remain at the same path after NipaPlay Next replaces Classic.
    func sharesUpdateDistribution(with copy: InstalledApp, owner: InstalledApp.RecipeOwner) -> Bool {
        guard app.recipeBundleID == copy.recipeBundleID else { return false }
        if app.bundleID == com_aimessoft_nipaplay.bundleID, app.releaseChannel != copy.releaseChannel {
            return false
        }
        // A failed tap or catalog lookup may have no source answer. Keep its
        // retry available while the scanned receipt still owns the same app.
        let previous: InstalledApp.RecipeOwner
        if case .error = status, homebrewSourceIdentifier == nil {
            previous = app.scannedRecipeOwner
        } else {
            previous = app.checkedRecipeOwner(cask: homebrewSourceIdentifier)
        }
        if case .homebrew(let checked) = previous, case .homebrew(let current) = owner {
            // A network check names the selected tap. A local rescan sees all
            // receipts at this path. Keep the answer only while the full set
            // is unchanged and the selected owner still matches.
            return app.scannedRecipeCasks == copy.scannedRecipeCasks && checked.isSubset(of: current)
        }
        if previous == owner { return true }
        // A wrapped beta looks like a Store app until the TestFlight inventory
        // arrives. Keep only TestFlight's own verdict through both scan passes.
        return (app.isTestFlightApp || copy.isTestFlightApp)
            && (remote?.sourceName == "TestFlight" || status == .testFlightManaged || status == .testFlightIncompatible)
    }

    /// Move this row onto a freshly-scanned copy at the same path.
    ///
    /// Exists because a rescan re-derives a row's VERDICT while its IDENTITY has
    /// to be re-established rather than assumed, and the two halves were getting
    /// mixed up one at a time. Both mistakes have been made here already: keeping
    /// a channel that no longer had evidence, and — after that was fixed with a
    /// version gate on `provenChannel` alone — keeping the same claim anyway
    /// because it was ALSO riding on the carried `remote`, which had no gate.
    ///
    /// Three inputs, in order of authority:
    ///
    ///   * `proven` — what a source established about the copy at THIS version.
    ///     Version-scoped at the store, so it is either about this copy or absent.
    ///   * the previous row's own channel, but only while the copy on disk is
    ///     unchanged. `performLocalRescan` exists because an app may replace
    ///     itself underneath us, so this is the case that has to be checked, not
    ///     the exotic one.
    ///   * nothing — the row falls back to the bundle's local signals, which for
    ///     an app that cannot name its own channel means the conservative answer.
    ///
    /// Compared with `==` on both version strings rather than through
    /// `VersionComparator`: this asks "is this the same build", not "which is
    /// newer", and an app whose marketing string never moves is exactly why the
    /// build half is included.
    public func carriedForward(
        onto rescanned: InstalledApp, remote: RemoteVersion?, status: UpdateStatus,
        proven: ReleaseChannel?
    ) -> UpdateResult {
        guard sharesUpdateDistribution(with: rescanned, owner: rescanned.scannedRecipeOwner) else {
            var row = UpdateResult(app: rescanned, remote: nil, status: .unknown, provenChannel: proven)
            row.needsDistributionCheck = true
            return row
        }
        let sameCopy = app.shortVersion == rescanned.shortVersion
            && app.buildVersion == rescanned.buildVersion
        let staleNoOffer = remote?.noOfferForInstalledVersion != nil
            && (!sameCopy || app.releaseChannel != rescanned.releaseChannel)
        // A local switch between GitHub tracks can change the release rule
        // or leave no applicable rule. Never carry the old track’s offer or
        // its notes across that switch. A cask preference alone is not one.
        let switchedTrack = remote?.sourceName == "GitHub"
            && (app.detectedReleaseChannel ?? .stable) != (rescanned.detectedReleaseChannel ?? .stable)
        let stale = staleNoOffer || switchedTrack
        var carried = stale ? nil : remote
        if !sameCopy { carried?.releaseChannel = nil }
        var row = UpdateResult(
            app: rescanned, remote: carried, status: stale ? .unknown : status,
            provenChannel: proven ?? (sameCopy && !switchedTrack ? provenChannel : nil))
        // Also about the copy, so also only while it is unchanged. A new copy
        // is read again by the next check.
        row.installedLacksTeamIdentifier = sameCopy && installedLacksTeamIdentifier
        // Brew's ownership is about the install path, which a rescan keeps; it is
        // what keeps a row that another source answered in the brew menus and in
        // the Settings default's re-check. The signing hold is about the copy.
        if sameCopy, caskChannel != nil {
            row.caskChannel = rescanned.followingCaskChannel(channel: caskChannel).caskReleaseChannel
        }
        row.needsDistributionCheck = needsDistributionCheck
        row.homebrewSourceIdentifier = homebrewSourceIdentifier
        row.homebrewSelfUpdating = homebrewSelfUpdating
        row.brewFallbackWithheldForSigning = sameCopy && brewFallbackWithheldForSigning
        return row
    }

    /// What to call the INSTALLED build in any UI — the menu bar, the workbench row,
    /// `duo check`.
    ///
    /// Normally the app's own marketing version. It defers to
    /// ``RemoteVersion/installedDisplayVersion`` when a source can name the installed
    /// build better than the bundle can: Xcode on disk says only "27.0", and which
    /// beta that is exists nowhere in it. Lives here rather than in the app so the
    /// CLI and the menu bar cannot describe the same install differently.
    public var installedDisplay: String? {
        if let named = remote?.installedDisplayVersion { return named }
        // When the source's own label IS a build, the installed side has to be
        // named out of the SAME namespace, or the row draws its arrow between two
        // different version systems and the left half matches nothing the user can
        // see anywhere else.
        //
        // CapCut's beta track is the case that exposed it. That bundle carries
        // `CFBundleShortVersionString` 9.3.4545 and `CFBundleVersion`
        // 9.4.0-beta5 — the vendor versions the beta line in the BUILD field, which
        // is why its recipe is `versionIsBuild` — so the row read
        // "9.3.4545 → 9.4.0-beta6" while the app itself, Finder, and every other
        // updater called the installed copy 9.4.0-beta5. Nothing was miscompared
        // (`evaluate` was on builds throughout, 9.4.0-beta5 → 9.4.0-beta6); only
        // the label was, which is the kind of wrong that gets reported as "it says
        // I have a version I don't have".
        //
        // Keyed on the REMOTE's own shape rather than on `recipe.versionIsBuild`,
        // so it cannot drift from what the other half of the row prints:
        // `RemoteVersion.displayVersion` is `shortVersion ?? version`, so
        // `shortVersion == nil` is exactly "the string beside the arrow is a
        // build". A `versionIsBuild` recipe that supplies a `displayVersionPattern`
        // puts a marketing string in `shortVersion` on purpose (Android Studio's
        // "2025.2.3 → 2026.1.2 RC 1") and is deliberately untouched here.
        if let remote, remote.shortVersion == nil, remote.version != nil,
           let build = app.buildVersion(in: remote.buildNamespace) {
            return build
        }
        return app.shortVersion
    }

    /// Drop a leading product-code run like "IU-"/"AI-" from a build number; plain
    /// builds ("11270", "262.7132.23", "1.2.3-beta") pass through untouched — only a
    /// pure-letter segment before the first hyphen is treated as a prefix. JetBrains
    /// stamps CFBundleVersion as "IU-262.6653.22" while the Toolbox/API build id has
    /// no prefix, so this aligns the two sides into one namespace.
    public static func strippingBuildPrefix(_ build: String) -> String {
        guard let dash = build.firstIndex(of: "-"), dash != build.startIndex,
              build[..<dash].allSatisfy(\.isLetter) else { return build }
        return String(build[build.index(after: dash)...])
    }

    /// The two sides of the update line, before ``buildBump(latest:)`` adds the
    /// builds of a same-marketing bump: `installedDisplay` and `latest`, each
    /// without a trailing " (<its own build>)" when only ONE side carries one.
    ///
    /// A build on one side only reads as a mismatch. Arc's feed writes
    /// `shortVersionString` "1.169.0 (88758)" beside `sparkle:version` 88758,
    /// while its bundle says "1.169.0": "1.168.0 → 1.169.0 (88758)". The scanner
    /// names Xcode "27.0 (27A266a)" so two Xcodes side by side can be told apart,
    /// and the App Store answers "27.1": "27.0 (27A266a) → 27.1". When both sides
    /// carry their build, as Xcode Releases' "27.0 beta 1 (…) → 27.0 beta 5 (…)"
    /// does on purpose, both stay. Display only: the comparison and the skip keys
    /// keep the strings the source sent.
    public func updateLineSides(latest: String) -> (installed: String, offered: String) {
        Self.updateLineSides(
            installed: installedDisplay ?? "?",
            installedBuild: app.buildVersion(in: remote?.buildNamespace ?? .bundle),
            offered: latest, offeredBuild: remote?.version)
    }

    /// Both sides of the update line as text, as the row spells them: the sides
    /// ``updateLineSides(latest:)`` keeps, with ``buildBump(latest:)``'s builds put
    /// back when only the build changed ("1.169.0 (88700) → 1.169.0 (88758)").
    /// The rows style the two parts apart, so they compose them themselves; this
    /// is for the plain-text labels that must name the same thing.
    public func updateLineText(latest: String) -> (installed: String, offered: String) {
        let sides = updateLineSides(latest: latest)
        guard let bump = buildBump(latest: latest) else { return sides }
        return ("\(sides.installed) (\(bump.installed))", "\(sides.offered) (\(bump.remote))")
    }

    /// The offered version as every label beside the row names it ("Update …",
    /// "Skip …"): the update line's offered side, so a label names what the line
    /// does — without a build the line dropped ("Update 1.169.0 (88758)" under
    /// "1.168.0 → 1.169.0"), and with one it put back ("Update 1.169.0 (88758)"
    /// under "1.169.0 (88700) → 1.169.0 (88758)"). Nil when nothing is offered.
    public var offeredDisplay: String? {
        remote?.displayVersion.map { updateLineText(latest: $0).offered }
    }

    /// ``updateLineSides(latest:)`` for a host that holds the strings rather than
    /// an `UpdateResult` (`duo check`'s row).
    public static func updateLineSides(
        installed: String, installedBuild: String?, offered: String, offeredBuild: String?
    ) -> (installed: String, offered: String) {
        let bareInstalled = droppingTrailingBuild(installed, build: installedBuild)
        let bareOffered = droppingTrailingBuild(offered, build: offeredBuild)
        guard (bareInstalled != installed) != (bareOffered != offered) else {
            return (installed, offered)
        }
        return (bareInstalled, bareOffered)
    }

    /// `version` without a trailing " (<build>)" naming exactly `build`.
    public static func droppingTrailingBuild(
        _ version: String, build: String?, allowUnspaced: Bool = false
    ) -> String {
        guard let build, !build.isEmpty else { return version }
        let suffix = allowUnspaced ? "(\(build))" : " (\(build))"
        guard version.hasSuffix(suffix) else { return version }
        let prefix = String(version.dropLast(suffix.count))
        let marketing = allowUnspaced ? prefix.trimmingCharacters(in: .whitespaces) : prefix
        return marketing.isEmpty ? version : marketing
    }

    /// When an update keeps the same marketing version but bumps the build — Surge
    /// "6.6.0 (11270)" over "6.6.0 (11260)", or a JetBrains EAP "2026.2 → 2026.2"
    /// that's really 262.6653.22 → 262.7132.23 — return the cleaned (installed,
    /// latest) build pair so the UI can surface what actually changed. nil when the
    /// marketing version itself moved (the normal case) or there's no build to show.
    public func buildBump(latest: String) -> (installed: String, remote: String)? {
        // The installed build has to be the one the source is speaking in. A
        // Firefox nightly is the case that makes this visible: `latest` and
        // `app.shortVersion` are both "157.0a1" so this line always renders, and
        // its remote half is `application.ini`'s BuildID — beside a
        // `CFBundleVersion` it would read "15726.8.29 → 20260829211045", two
        // numbers with nothing to do with each other.
        guard Self.droppingTrailingBuild(latest, build: remote?.version) == app.shortVersion,
              let remote, let remoteBuild = remote.version,
              let installedBuild = app.buildVersion(in: remote.buildNamespace)
        else { return nil }
        let installed = UpdateResult.strippingBuildPrefix(installedBuild)
        let remoteClean = UpdateResult.strippingBuildPrefix(remoteBuild)
        guard installed != remoteClean else { return nil }
        return (installed, remoteClean)
    }

    /// One end of a **relaunch** line — the running process on the left, the bundle
    /// already on disk on the right — before it is decided whether its build number
    /// is worth the width.
    ///
    /// The two ends are formatted together (see ``UpdateResult/relaunchLine(from:to:)``)
    /// rather than each on its own, which is the whole point: a side cannot tell on
    /// its own whether its build is the interesting part.
    /// Promoted to a top-level type (`Version/VersionSide.swift`) so the decision
    /// sites outside this file can share it. Kept as a nested name because that is
    /// what the display code and its tests already spell.
    public typealias VersionSide = DuoUpdaterCore.VersionSide

    /// The on-disk side of a relaunch line: the version a relaunch will land.
    public var relaunchTargetSide: VersionSide {
        VersionSide(marketing: app.shortVersion,
                    build: app.buildVersion.map(Self.strippingBuildPrefix))
    }

    /// Format both ends of a relaunch line, keeping the build numbers only when they
    /// are what tells the two versions apart.
    ///
    /// This is ``buildBump(latest:)``'s rule, which the *update* line has always
    /// applied, finally reaching the relaunch line. Each side used to format itself,
    /// so both kept their build whatever the other looked like, and Chrome — whose
    /// marketing version already ends in its build — rendered as
    /// `151.0.7922.174 (7922.17… → 152.0.7977.65 (7977.65)`: the side the user is
    /// leaving got truncated in order to repeat digits the marketing version had
    /// already spelled out.
    ///
    /// Kept when the marketing versions match, because then the build is the only
    /// thing that moved: Surge shipped four separate releases as "6.9.0", and
    /// "6.9.0 → 6.9.0" says nothing at all.
    ///
    /// **Both** marketing versions have to be present before a build is dropped.
    /// `lsappinfo` exposes only the running *build*, and when nothing recovered a
    /// marketing version to pair with it that side is a bare number — dropping the
    /// target's build there would leave "3965 → 1.7.3", two values from different
    /// namespaces with no way to read one against the other.
    public static func relaunchLine(
        from: VersionSide, to: VersionSide
    ) -> (from: String, to: String) {
        let bothNamed = from.marketing != nil && to.marketing != nil
        let withBuild = !(bothNamed && from.marketing != to.marketing)
        return (from.text(withBuild: withBuild), to.text(withBuild: withBuild))
    }

    /// Both ends of the *staged* relaunch line: the bundle installed now on the
    /// left, the build a relaunch would install on the right.
    ///
    /// The sibling of `relaunchLine(from:to:)`'s other caller, and it exists
    /// because that rule reached only one of the two relaunch lines. The staged
    /// line formatted each side as a bare `CFBundleShortVersionString`, so an app
    /// whose marketing version does not move rendered as "1.0 → 1.0" — a line
    /// that names no difference at all. Amp is the extreme case: it stayed on
    /// "1.0" through ten builds in the six hours after it shipped, and every one
    /// of them offered a relaunch that said nothing.
    ///
    /// Both sides come from a bundle's own `Info.plist` — `staged.buildVersion`
    /// is read from the staged bundle by `SelfUpdaterStaging`, which already
    /// compares it against the installed build to decide the row is offerable at
    /// all — so the number was on hand the whole time; only this line did not ask
    /// for it. `strippingBuildPrefix` on both, matching `relaunchTargetSide`, so a
    /// vendor that prefixes its build (`v1234`) is compared and shown in one
    /// namespace.
    public func stagedRelaunchLine(_ staged: StagedSelfUpdate) -> (from: String, to: String) {
        Self.relaunchLine(
            from: VersionSide(marketing: app.shortVersion,
                              build: app.buildVersion.map(Self.strippingBuildPrefix)),
            to: VersionSide(marketing: staged.version,
                            build: staged.buildVersion.map(Self.strippingBuildPrefix)))
    }

    /// Both ends of the *update* line when the process still running is older than
    /// the bundle on disk: the running version on the left, the offered one on the
    /// right. Nil when the line should keep the on-disk version instead.
    ///
    /// The left side used to be the bundle on disk whatever was running. Chrome's
    /// updater lands each build beside the running one and waits for a relaunch, so
    /// a Chrome launched on 155.0.8059.85 kept running it for a day and a half with
    /// .86 on disk — and once 156.0.8078.48 shipped, the row read
    /// "155.0.8059.86 → 156.0.8078.48" while Chrome's own About page said .85.
    /// The .86 the row named had never run at all. The left side is now what the
    /// user is actually using, the same version Chrome's own About page shows.
    ///
    /// Only when the running side has a marketing version: `lsappinfo` reports a
    /// bare build, and "8059.85 → 156.0.8078.48" pairs two namespaces. Builds follow
    /// ``relaunchLine(from:to:)``'s rule, and the offered build counts only when it
    /// is a `CFBundleVersion` like the running one; with nothing left to tell the
    /// two apart ("6.9.0 → 6.9.0") the on-disk line is kept.
    ///
    /// A source that offers only a build (`shortVersion == nil`) puts that build
    /// beside the arrow, and ``installedDisplay`` answers it with the installed
    /// build for the same reason. The running side follows: its build when that is
    /// a `CFBundleVersion` like the offer — Opera's "135.0.5973.100 → 135.0.5973.133",
    /// not "135.0 → …" — and the on-disk line when the offer is in the vendor's
    /// namespace, where the running build cannot be read against it.
    public func runningUpdateLine(latest: String, running: VersionSide?) -> (from: String, to: String)? {
        guard let running else { return nil }
        if let remote, remote.shortVersion == nil, remote.version != nil {
            guard remote.buildNamespace == .bundle, let runningBuild = running.build,
                  runningBuild != Self.strippingBuildPrefix(latest) else { return nil }
            return (runningBuild, latest)
        }
        guard let runningMarketing = running.marketing else { return nil }
        let offeredMarketing = Self.droppingTrailingBuild(latest, build: remote?.version)
        let offeredBuild = remote?.buildNamespace == .bundle
            ? remote?.version.map(Self.strippingBuildPrefix) : nil
        let differs = runningMarketing != offeredMarketing
            || (offeredBuild != nil && running.build != nil && offeredBuild != running.build)
        guard differs else { return nil }
        return Self.relaunchLine(
            from: running, to: VersionSide(marketing: offeredMarketing, build: offeredBuild))
    }

}

public enum UpdateStatus: Sendable, Equatable {
    /// Installed version is current.
    case upToDate
    /// A newer version exists. `latest` is the display string.
    case updateAvailable(latest: String)
    /// No source *covers* this app — no feed, not on MAS, no cask, no recipe.
    /// Nothing was tried and failed here: a source that applied and then couldn't
    /// answer is `.error(_)`, which is retryable and says so. Keeping the two
    /// apart is the whole point of the distinction — the row renders this one as
    /// a dead "—", and a transient timeout wearing that badge reads as a
    /// permanent verdict the user has no way to act on.
    case unknown
    /// The app came from the Mac App Store, which manages its updates. We can't
    /// read a trustworthy Mac version (the public lookup reports the iOS track
    /// for these), so rather than show it as "unknown" we mark it as handled by
    /// the App Store — informational, not actionable here.
    case appStoreManaged
    /// JetBrains Toolbox installed and updates this app. Probing a vendor
    /// endpoint would risk a cross-channel install, so we defer to Toolbox and
    /// label it as managed — informational, not actionable here.
    case toolboxManaged
    /// A member of a registered Homebrew suite. The cask's package row owns
    /// the update; this app row carries no independently installable release.
    case homebrewSuiteManaged(cask: String)
    /// TestFlight installed this beta and owns its updates. We read TestFlight's
    /// local cache for the latest build but never install it ourselves — the
    /// action is "open TestFlight". Used when no newer build is known (or the
    /// cache is empty); a known newer build surfaces as `.updateAvailable`.
    case testFlightManaged
    /// TestFlight's response for the exact newest beta build says it cannot be
    /// installed on this device. A failed/unknown compatibility read never
    /// produces this state. No update is offered for this build.
    case testFlightIncompatible
    /// A source read the newest release and the vendor states it is not for the
    /// macOS this Mac runs. Neither `.unknown` (a source DID cover the app) nor
    /// `.error` (nothing failed, and a Retry changes nothing) — see
    /// `OSWindowRefusal`. `remote` is nil: there is no release we would offer.
    case outsideOSWindow(OSWindowRefusal)
    /// A source was tried but failed (network, parse, etc.).
    case error(String)

    /// True when an `.error` looks like GitHub's unauthenticated 60/hour rate
    /// limit — the common transient when checking GitHub-sourced apps without a
    /// token. Drives the inline "Rate-limited" row badge and the aggregate
    /// "add a token" banner. Matches the message produced by
    /// `GitHubReleasesSource.GitHubError.rateLimited` (kept in sync with that
    /// string) — and deliberately NOT the one a 403 with budget left produces,
    /// since a token cannot fix a repo that went private.
    public var isRateLimitError: Bool {
        if case .error(let message) = self {
            return message.localizedCaseInsensitiveContains("rate limit")
        }
        return false
    }
}

/// The outcome of checking one installed app for updates.
public struct UpdateResult: Sendable, Identifiable, Equatable {
    public let app: InstalledApp
    public let remote: RemoteVersion?
    public let status: UpdateStatus

    /// Original brew owner, retained when an opted-in downstream source answers.
    public var homebrewSourceIdentifier: String?

    /// Brew answered and other sources were allowed, but this copy stays on
    /// Homebrew because another source's build is signed by someone else
    /// (`BrewFallbackPolicy`): seen before download, or refused at install.
    public var brewFallbackWithheldForSigning = false

    /// A rescan discarded the previous distribution's answer. Until the
    /// replacement is checked, its unknown status cannot authorize a cask.
    var needsDistributionCheck = false

    /// The brew owner is an official cask marked `auto_updates`, retained like
    /// `homebrewSourceIdentifier`: without a per-copy choice it checks other
    /// sources even with the Settings default off.
    public var homebrewSelfUpdating = false

    /// What a source proved about this copy's channel on some earlier, successful
    /// check — read back from `ResolvedChannelStore` by `UpdateChecker`.
    ///
    /// `remote` is nil for `.error`, `.unknown` and `.outsideOSWindow`, so an app whose channel can
    /// only be proven remotely (UTM) would otherwise lose its identity on any
    /// failed check: the Beta badge would vanish and the changelog cache key
    /// would flip to `:stable`. This field is what a failed row falls back to.
    public var provenChannel: ReleaseChannel?
    var caskChannel: ReleaseChannel?

    /// For an `.error` row: at least one source failed in a way a retry a moment
    /// later routinely clears (`CheckFailureRules.isTransientNetworkError`).
    /// False for every other status, and for any row that did not come straight
    /// out of `UpdateChecker`.
    ///
    /// Carried beside the status rather than read off it because the message
    /// cannot say: it is `localizedDescription`, in whatever language the Mac
    /// runs, and the URL error code it came from is gone by the time it is a
    /// row. Only
    /// `CheckFailureRules.automaticRetryTargets` reads it.
    public var failureIsTransient = false

    /// For a row with an update: the installed copy carries no Team Identifier
    /// (self-signed, ad-hoc or unsigned). Every route that pins the download to
    /// the installed app's Team ID then refuses at gate 3
    /// (`SignatureVerifier.verifyTeamIdentifierMatch`) or at the package route's
    /// own Team check, so `UpdatePolicy` does not offer them. Which routes those
    /// are is `UpdatePolicy.lacksTeamIdentifierForRoute`.
    ///
    /// Read by `UpdateChecker.check(_:)` only when there is an update, because a
    /// cold read costs up to ~77 ms per bundle (measured 2026-10-18 over 248
    /// installed apps: 19.2 s cold, 0.7 s warm). False for every row that did
    /// not come out of `UpdateChecker`, which leaves the offer as it was.
    public var installedLacksTeamIdentifier = false

    public var id: String { app.id }

    public init(
        app: InstalledApp, remote: RemoteVersion?, status: UpdateStatus,
        provenChannel: ReleaseChannel? = nil
    ) {
        self.app = app
        self.remote = remote
        self.status = status
        self.provenChannel = provenChannel
    }

    public var hasUpdate: Bool {
        if case .updateAvailable = status { return true }
        return false
    }

    /// The newer release the user's subscription keeps off this row, when there is
    /// nothing else to offer — Surge and TablePlus (`SubscriptionWindow`). nil while an
    /// update IS on offer: that one is covered, and it is what the row is about.
    public var heldBySubscription: SubscriptionHold? {
        hasUpdate ? nil : remote?.subscriptionHold
    }

    /// Source channels whose updates carry no "expired paid license" risk, so a
    /// major-number bump arriving through them is just a release, not a boundary:
    ///  - "Vendor": our hand-curated probe registry — vetted free GA builds we
    ///    already one-click install (Postman, Chrome, VLC, …).
    ///  - "GitHub": open-source release feeds.
    ///  - "App Store": the store enforces entitlements itself; we never warn.
    /// Deliberately excludes "Homebrew" (some casks wrap paid apps) and a Sparkle
    /// feed that merely set no `minimumAutoupdateVersion` (a paid app may simply
    /// omit it), both of which keep the warning — the conservative direction.
    ///
    /// Also deliberately excludes "Electron" (#192): an electron-builder manifest
    /// can belong to a commercial app we've done no license review of, unlike
    /// Vendor (our own hand-curated, vetted registry) or GitHub (open-source
    /// feeds) — so a major-version jump arriving through this source still
    /// raises the "may need a new license" warning. Same conservative treatment
    /// as Homebrew, not an oversight. `UpdatePolicy.canAutoInstall`'s
    /// `"Vendor", "GitHub", "Electron"` case (Engine/UpdatePolicy.swift) points
    /// back here rather than repeating this.
    private static let licenseNeutralSources: Set<String> = ["Vendor", "GitHub", "App Store"]

    /// True when this copy is the old app of a vendor rewrite
    /// (`BundleIDMigration.isRewrite`), so the update offered replaces it with the
    /// rewrite. `isMajorUpgrade` is then true whatever the source, which puts the
    /// row behind the existing confirmation: it prompts, it never blocks. The UI
    /// reads this to say "rewrite" instead of "license".
    ///
    /// Only when the offer is the rewrite itself (at or above the migration's
    /// `firstToVersion`): an old-line point release from another source (Homebrew
    /// answering 8.0.47 to an 8.0.46 copy) is an ordinary update.
    public var isVendorRewrite: Bool {
        guard case .updateAvailable = status, let id = app.bundleID,
              let offered = remote?.displayVersion,
              let migration = BundleIDMigration.rewrite(installed: id, installedVersion: app.shortVersion)
        else { return false }
        return VersionComparator.compare(offered, migration.firstToVersion) != .orderedAscending
    }

    /// The non-stable channel this copy is on when the update offered would put a
    /// STABLE build over it — a cask brew installed, which the user then replaced
    /// with a nightly or beta of the same app (Lapce: `brew install --cask lapce`,
    /// then the nightly dragged over it; `LapceBuild` reads it as `.nightly`, and
    /// the `lapce` cask has no other track). nil for every other row.
    ///
    /// A reminder only — the user decided so (2026-10-20): stay consistent with
    /// Homebrew, whose own `brew upgrade` makes the same switch (measured with
    /// Homebrew 7.0.10: it moved the nightly aside and installed 0.4.6 without
    /// looking inside the bundle). So this changes nothing about the update: not
    /// `isMajorUpgrade`, not the route, not Update All. The rows show a hint
    /// beside their usual button and `duo` prints a note.
    ///
    /// Only the source can say what it installs (`RemoteVersion.offeredChannel`),
    /// and only Homebrew does; the copy's side is the channel the row shows.
    public var replacesChannelWithStable: ReleaseChannel? {
        guard case .updateAvailable = status, remote?.offeredChannel == .stable else { return nil }
        let installed = effectiveReleaseChannel
        return installed == .stable ? nil : installed
    }

    /// True when the available update is a notable/major upgrade — the signal we
    /// surface to warn that a commercial app may require a new license (the same
    /// heuristic MacUpdater surfaces).
    ///
    /// Three tiers, authoritative-first:
    ///  1. If the feed declares `minimumAutoupdateVersion`, trust it in BOTH
    ///     directions: the vendor has explicitly drawn the line, so a fast-cadence
    ///     app that bumps its major number but sets no floor (Postman-style) is
    ///     correctly NOT flagged, and one whose floor we sit below IS — regardless
    ///     of how the marketing numbers move. Compared in build-version terms,
    ///     which is what Sparkle's own `majorUpgrade` uses.
    ///  2. Otherwise fall back to the marketing-major-bump guess, but suppress the
    ///     two shapes where that guess is reliably wrong: updates from a
    ///     license-neutral source, and CalVer (year-led) version schemes.
    ///  3. We do NOT suppress on a high major number alone — Parallels (v26) and
    ///     Office 2024 are high-major yet paid per major, so magnitude is unsafe.
    public var isMajorUpgrade: Bool {
        guard case .updateAvailable = status else { return false }

        // Ahead of every tier below, the license-neutral sources included: the
        // question here is not a license but a different app.
        if isVendorRewrite { return true }

        if let floor = remote?.minimumAutoupdateVersion?
            .trimmingCharacters(in: .whitespacesAndNewlines), !floor.isEmpty,
           let installed = app.buildVersion ?? app.shortVersion {
            return VersionComparator.compare(installed, floor) == .orderedAscending
        }

        guard let from = app.shortVersion, let to = remote?.displayVersion,
              VersionComparator.isMajorUpgrade(from: from, to: to) else { return false }

        if requiresSeparateGenerationInstall { return true }
        if let source = remote?.sourceName, Self.licenseNeutralSources.contains(source) {
            return false
        }
        if VersionComparator.isCalendarVersion(to) { return false }

        return true
    }

    /// A generation boundary can require a separate install and migration.
    /// The offer still deserves the major-version warning, with the vendor's
    /// instructions taking the place of an in-place install action.
    public var manualMajorUpgradePage: URL? {
        guard isMajorUpgrade, !isVendorRewrite, requiresSeparateGenerationInstall else { return nil }
        return remote?.pageURL
    }

    /// Migration instructions for an offer that must use the app's own updater.
    public var nativeUpdaterRequirementReason: String? {
        guard case .updateAvailable = status,
              let gate = OneClickGateRegistry.withholding(app, offering: remote),
              case .migratedMajor = gate.requirement else { return nil }
        return gate.reason
    }

    public var manualPackageReason: String? {
        if case .updateAvailable = status, remote?.sourceName == "GitHub", remote?.requiresManualInstaller == true {
            switch app.bundleID {
            case sparkle_app.bundleID: return sparkle_app.manualReason
            case www_itdp_cn.bundleID: return www_itdp_cn.manualReason
            case com_auto_plugin_milkup.bundleID: return com_auto_plugin_milkup.manualReason
            default: break
            }
        }
        return nil
    }

    private var requiresSeparateGenerationInstall: Bool {
        guard remote?.pageURL != nil,
              let gate = OneClickGateRegistry.withholding(app, offering: remote),
              gate.offering != nil,
              case .installedVersion = gate.requirement else {
            return false
        }
        return true
    }
}
