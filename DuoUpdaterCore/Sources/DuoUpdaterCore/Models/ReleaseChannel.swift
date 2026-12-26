import Foundation

/// The release channel an app is distributed on. Many apps ship the same product
/// on several parallel tracks (Stable, Beta, Dev, Canary, …). When two channels
/// share one `CFBundleIdentifier` (e.g. Android Studio's stable and Canary both
/// carry `com.google.android.studio`), keying an update purely by bundle id would
/// let a stable-channel recipe overwrite a Canary install. We detect the
/// installed app's channel and refuse any source whose channel doesn't match.
///
/// Detection is deliberately conservative: only a confident signal flips an app
/// off `.stable`. A false positive merely makes us skip the probe (the app shows
/// "unknown"), which is harmless; a false negative would let a cross-channel
/// package through, which is exactly what we must never do — so when unsure we
/// stay `.stable`, the channel every current recipe targets.
public enum ReleaseChannel: String, Codable, Sendable, Hashable, CaseIterable {
    case stable
    /// Claude Desktop's opt-in fast release track. Stable and Latest share a
    /// bundle ID and numeric versions, so only its channel binding sets this.
    case latest
    /// The installed copy has conflicting or unrecognized channel settings.
    /// Update checks wait for a channel that can be identified.
    case undetermined
    case beta
    /// A "release candidate" train that is its own published channel, not a tag on
    /// a beta build: WeChat DevTools ships 稳定版 / 预发布版(RC) / 开发版(Nightly) as
    /// three parallel downloads, and the RC one is what its own `package.json`
    /// calls `versionType=1`. Modelled separately from `.beta` so the row label
    /// matches what the vendor calls the track the user actually installed.
    ///
    /// Deliberately absent from `nonStable` and `channelWord`: no vendor we cover
    /// spells this channel in a bundle id suffix or an app name, and "rc" is short
    /// enough that a generic word/suffix match would be a false-positive machine.
    /// It is only ever set by an explicit, app-scoped signal.
    case rc
    /// Discord's "Public Test Build" — a distinct public pre-release track that
    /// ships as its own bundle id (`com.hnc.DiscordPTB`). No `<sparkle:channel>`
    /// tag or version suffix carries it, so it's detected from the standalone
    /// "PTB" word in the app's display name ("Discord PTB").
    case ptb
    case dev
    case canary
    case nightly
    case alpha
    /// Insiders / EAP / Tech-Preview / "Preview" builds.
    case preview
    /// Windscribe's third track, which the vendor calls exactly that: "Guinea
    /// Pig — sneak preview of new features and bug fixes. Can be unstable."
    /// It sits one step past Beta on a ladder the vendor documents ("if you
    /// report a bug … it will be released in the Guinea Pig channel first"),
    /// and the feed confirms the ordering — each cycle runs guinea pig → beta
    /// → release with the build number climbing across the three.
    ///
    /// Modelled as its own case rather than folded into `.canary` for the reason
    /// `.rc` exists: the row label is what the user reads, and no Windscribe
    /// surface ever says "canary". Cheap to add — nothing switches
    /// exhaustively over this enum (checked before adding it).
    ///
    /// Deliberately absent from `nonStable`'s word/suffix tables and from
    /// `channelWord`: nothing on disk spells this track. All three Windscribe
    /// builds share `com.windscribe.client`, one display name and an unsuffixed
    /// version, so this case is only ever set by `WindscribeChannel`, from the
    /// preference the user chose.
    case guineaPig
    /// Tailscale's rolling pre-release train (`pkgs.tailscale.com/unstable`),
    /// distinct from its `rc` and stable tracks. Shares the macsys bundle id
    /// `io.tailscale.ipn.macsys` with Stable, so it can't be told apart by name,
    /// bundle suffix, or version shape — only by the app's own opt-in preference
    /// `UnstableUpdatesEnabled` (read via `TailscaleChannel`/`ChannelBinding`).
    /// Tailscale's even/odd-minor convention (stable 1.98.x, unstable 1.99.x)
    /// corroborates but isn't used as a detection signal.
    case unstable
    /// Firefox/Thunderbird Extended Support Release — its own long-lived train,
    /// distinct from Stable. Shares a bundle id with Release/Beta, so it's
    /// detected from the `esr` suffix in the version string.
    case esr

    /// Detect the channel of an installed app from the strongest signals
    /// available, in priority order:
    ///   0. Mozilla's per-channel `RemotingName` from `application.ini`
    ///      (`firefox-esr`, `thunderbird-beta`, …) — authoritative for
    ///      Firefox/Thunderbird, and the ONLY reliable signal for them: the
    ///      installed `CFBundleShortVersionString` DROPS the `b`/`esr` suffix
    ///      (`152.0b7`→`152.0`, `140.11.0esr`→`140.11.0`), and Beta/ESR can share
    ///      `org.mozilla.firefox` with Stable. Verified against real bundles
    ///      2026-06-04; the version-suffix heuristic below silently misclassified
    ///      them (an ESR install read as `.stable`, then offered the stable build).
    ///   0.5/0.6. Two more bundle-id-scoped rules, checked ahead of the ones
    ///      below — Android Studio and DB Browser for SQLite, whose only on-disk
    ///      channel signal is the installed BUNDLE FILENAME (not the display
    ///      name or version string). See the block comment on each check, below,
    ///      for why.
    ///   0.7. A fourth bundle-id-scoped rule — Little Snitch, whose Nightly
    ///      channel bakes the word "nightly" straight into
    ///      `CFBundleShortVersionString` in a shape ("6.5 nightly (7301)") none
    ///      of steps 3/4 below recognize. See the block comment on the check.
    ///   0.8. A fifth bundle-id-scoped rule — Carbon Copy Cloner, whose Beta
    ///      channel abbreviates to a `-b<N>` suffix ("7.1.7-b7") distinct from
    ///      both pre-release shapes step 4 already recognizes. See the block
    ///      comment on the check.
    ///   0.9. A sixth bundle-id-scoped rule — CotEditor, whose one prerelease
    ///      train spells its two phases `-beta[.N]` and `-rc[.N]`. Step 4 reads
    ///      only the numbered beta shape, so the UNNUMBERED `7.1.0-beta` and
    ///      every `-rc` tag read as `.stable` without this. See the block
    ///      comment on the check.
    ///   0.95. A seventh bundle-id-scoped rule — Arc and Dia, whose release
    ///      candidate (Early Birds) build says so in its own `BCNYReleaseType`
    ///      plist key. See the block comment on the check.
    ///   0.97. An eighth bundle-id-scoped rule — JetBrains Air, whose nightly
    ///      build is told apart only by the train named in its own `SUFeedURL`.
    ///      See the block comment on the check.
    ///   0.98. A ninth bundle-id-scoped rule — calibre, whose preview builds are
    ///      numbered `<maj>.<min>.<N>` with N ≥ 100, a bound the vendor's release
    ///      tooling enforces. See the block comment on the check.
    ///   0.99. A tenth bundle-id-scoped rule — Secretive, whose nightly stamps
    ///      `0.0.0_nightly-<date>` (underscore, so step 4 misses it). See the
    ///      block comment on the check.
    ///   1. Chrome/Keystone's explicit `KSChannelID` plist key (the cleanest
    ///      signal — empty/`extended` mean stable; `beta`/`dev`/`canary` are
    ///      authoritative).
    ///   2. A channel suffix on the bundle id (`com.google.Chrome.canary`).
    ///   3. A standalone channel word in the display name ("Google Chrome Dev").
    ///   4. A pre-release shape in the version string: Mozilla's `b<N>`/`a<N>`/
    ///      `esr`, full-semver `-beta<N>` / `-beta.<N>` / `-preview.<N>` suffixes, and a
    ///      prerelease WORD in the version's dash-separated tail (Freelens
    ///      `-nightly-…`, VLC `-dev`, KeePassXC `-snapshot`) for apps whose
    ///      bundle id, name, and filename are all silent — see the block comment
    ///      below for the anchoring that keeps ordinary build-metadata versions
    ///      out of this.
    /// Nothing matched → `.stable`.
    public static func detect(
        name: String,
        bundleID: String?,
        keystoneChannel: String?,
        version: String? = nil,
        mozillaRemotingName: String? = nil,
        bundleFileName: String? = nil,
        browserCompanyReleaseType: String? = nil,
        sparkleFeedURL: String? = nil,
        bundleBuildVersion: String? = nil
    ) -> ReleaseChannel {
        detectedChannel(name: name, bundleID: bundleID, keystoneChannel: keystoneChannel,
                        version: version, mozillaRemotingName: mozillaRemotingName, bundleFileName: bundleFileName,
                        browserCompanyReleaseType: browserCompanyReleaseType, sparkleFeedURL: sparkleFeedURL,
                        bundleBuildVersion: bundleBuildVersion) ?? .stable
    }

    /// Keep an explicit Stable signal distinct from the default for an unidentified copy.
    static func detectedChannel(
        name: String,
        bundleID: String?,
        keystoneChannel: String?,
        version: String? = nil,
        mozillaRemotingName: String? = nil,
        bundleFileName: String? = nil,
        browserCompanyReleaseType: String? = nil,
        sparkleFeedURL: String? = nil,
        bundleBuildVersion: String? = nil
    ) -> ReleaseChannel? {
        // 0. Mozilla `RemotingName` — authoritative for Firefox/Thunderbird.
        if let remoting = mozillaRemotingName?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !remoting.isEmpty,
           let channel = mozillaChannel(fromRemoting: remoting) {
            return channel
        }

        // Screen Studio's Native beta uses the Electron app's bundle ID.
        // Match its signed bundle name so a Finder rename cannot change tracks.
        if bundleID == com_timpler_screenstudio.bundleID, name == "Screen Studio Beta" {
            return .beta
        }

        // 0.5 Android Studio — Stable, Canary, and Beta ALL ship one bundle id
        //     (`com.google.android.studio`) with the same `CFBundleName`
        //     ("Android Studio") and a marketing version truncated to "2026.1"
        //     (no channel suffix). The only on-disk channel signal is the app's
        //     BUNDLE FILENAME, which Homebrew's casks set per channel
        //     ("Android Studio Preview Canary" / "… Beta"; Stable stays
        //     "Android Studio"). It can't go through the display-name `channelWord`
        //     path below: the scanner's display name is `CFBundleName`
        //     ("Android Studio" — no word), and the filename also carries Google's
        //     umbrella "Preview" token, which `channelWord` ranks ABOVE "beta", so
        //     "… Preview Beta" would mis-resolve to `.preview`. Hence this scoped
        //     canary>beta>preview match. A bare "Android Studio Preview.app" (the
        //     raw DMG name — channel-ambiguous, could be either track) maps to
        //     `.preview`: no recipe targets it, so it's safely skipped rather than
        //     misdetected as Stable and offered a cross-channel Stable build.
        if bundleID == "com.google.android.studio",
           let fn = bundleFileName?.lowercased() {
            if fn.contains("canary") { return .canary }
            if fn.contains("beta") { return .beta }
            if fn.contains("preview") { return .preview }
            return .stable
        }

        // 0.6 DB Browser for SQLite — its nightly is the second app whose only
        //     on-disk channel signal is the BUNDLE FILENAME. It ships the stable
        //     bundle id (`net.sourceforge.sqlitebrowser`), a clean `CFBundleName`
        //     ("DB Browser for SQLite" — the scanner's display name, so
        //     `channelWord` sees no word), and a version that is not a channel
        //     token. Homebrew's `@nightly` cask installs it as
        //     "DB Browser for SQLite Nightly.app", alongside stable rather than
        //     over it (cask artifact read 2026-08-27).
        //
        //     Why this matters even though we can never UPDATE a nightly: the
        //     vendor hardcodes `CFBundleShortVersionString`/`CFBundleVersion` to
        //     `3.13.99` in the checked-in `src/app.plist`, and has since
        //     2023-11-11 ("Update version number to 3.13.99 (new nightly)"). The
        //     build date lives in a separate `BUILD_VERSION` compile define that
        //     never reaches the plist, which is why even Homebrew has to version
        //     that cask by the asset date. So a nightly's version never moves and
        //     no update can be offered for it — but STABLE is covered here with a
        //     one-click install spec, and a nightly install currently reads as
        //     `.stable`, which puts it in that recipe's reach. It is masked today
        //     only by the accident that the frozen `3.13.99` sorts above stable's
        //     `3.13.1`; the day stable ships 3.14.x the stable dmg starts being
        //     offered — and installed — over a nightly.
        //
        //     Unlike Android Studio above this does NOT return `.stable` in the
        //     negative case. Android Studio has to, because its other signals are
        //     actively misleading; DB Browser's are merely absent, so falling
        //     through keeps the normal path available to a track we have not
        //     characterised yet (the repo's `continuous` prereleases ship as
        //     `DB.Browser.for.SQLite-dev-<sha>.dmg` — unverified, see #94).
        if bundleID == "net.sourceforge.sqlitebrowser",
           bundleFileName?.lowercased().contains("nightly") == true {
            return .nightly
        }

        // 0.7 Little Snitch — Stable and Nightly share bundle id
        //     `at.obdev.littlesnitch` and `CFBundleName` ("Little Snitch" — no
        //     channel word for step 3 to find), and Nightly ships no bundle-id
        //     suffix. Unlike every app above, Object Development bakes the
        //     channel word straight into `CFBundleShortVersionString` itself:
        //     verified against a real mounted nightly build (2026-08-29), it
        //     reports "6.5 nightly (7301)" while the same-day Stable reports a
        //     plain "6.4.1". That shape — space before the word, a parenthesized
        //     build number after — is neither the Mozilla `a<N>`/`b<N>`/`esr`
        //     shape nor the dash-tail shape (`versionTailPattern`) step 4 already
        //     recognizes, so neither would catch it; the version would silently
        //     read as `.stable` without this rule. Object Development's own
        //     version feed (`sw-update.obdev.at/update-feeds/littlesnitch6.plist`)
        //     strips this suffix back down to a bare "6.5" — the trap this
        //     function's notes warn about throughout: never trust a feed's shape
        //     over a real installed bundle.
        if bundleID == "at.obdev.littlesnitch",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           !version.isEmpty,
           hasStandaloneWord("nightly", in: version) {
            return .nightly
        }

        // 0.8 Carbon Copy Cloner — Stable and Beta share bundle id
        //     `com.bombich.ccc` and `CFBundleName` ("Carbon Copy Cloner" — no
        //     channel word for step 3), and Beta ships no bundle-id suffix. The
        //     channel signal is a short `-b<N>` suffix on
        //     `CFBundleShortVersionString` ("7.1.7-b7", confirmed against a real
        //     downloaded beta build, 2026-08-29) — a THIRD shape distinct from
        //     both patterns step 4 already recognizes: it isn't the Mozilla
        //     `<maj>.<min>b<n>` shape (that requires exactly one dot before the
        //     bare `b`, no dash — "155.0b5"), and it isn't the full-word
        //     `-beta<N>` shape GitHub Desktop uses ("3.5.12-beta2") — Bombich
        //     abbreviates to `-b7`, not `-beta7`. Without this rule the version
        //     would silently read as `.stable`.
        if bundleID == "com.bombich.ccc",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+-b[0-9]+"#, version) {
            return .beta
        }

        // 0.9 CotEditor — Stable and its prerelease train share bundle id
        //     `com.coteditor.CotEditor` and `CFBundleName` ("CotEditor" — no
        //     channel word for step 3), so the version string is the only local
        //     signal, and step 4 reads only PART of the shapes this vendor ships.
        //
        //     The train is one train with two phases, and the tag history says so:
        //     every minor cycle back to 2.0.0 runs `-beta` → `-rc` → the plain
        //     release, with the counter optional in both phases (measured over all
        //     365 tags, `git ls-remote --tags`, 2026-09-14: 87 `-beta*`, 38 `-rc*`,
        //     e.g. `7.1.0-beta`, `7.1.0-beta.6`, `7.1.0-rc`, `7.0.0-rc.2`). Of
        //     those four shapes step 4 catches exactly ONE — `-beta\.[0-9]+` — so
        //     `7.1.0-beta` and every `-rc` build read as `.stable` and are served
        //     the stable rule, which names the PREVIOUS stable release. Replayed,
        //     not observed on a machine: during the `7.1.0-rc` window (published
        //     2026-09-10, two days before 7.1.0) that path resolves 7.0.9 from
        //     `/releases/latest` and `evaluate` calls an rc copy up to date beside
        //     it — so the row would have read "7.0.9", with an Update button
        //     nowhere in sight.
        //
        //     `.beta` and not `.rc`, deliberately. `ReleaseChannel.rc` is for a
        //     train the vendor publishes as its own channel (WeChat DevTools ships
        //     稳定版/预发布版/开发版 as three parallel downloads); CotEditor
        //     publishes one. Its own updater subscribes to a single Sparkle
        //     channel for the whole train — `Bundle.main.version.isPrerelease ||
        //     checksUpdatesForBeta` → `["prerelease"]` — and `CotEditorChannel`
        //     restores exactly that line. `.rc` here would name a channel no
        //     `GitHubReleaseRule` serves, so an rc copy would be offered nothing at
        //     all: strictly worse than the bug it would be fixing.
        if bundleID == "com.coteditor.CotEditor",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+-(beta|rc)(\.[0-9]+)?"#, version) {
            return .beta
        }

        // Zeabur's updater and tap put release candidates on the Beta track.
        if bundleID == com_zeabur_oss_desktop.bundleID,
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+"#, version) {
            return .beta
        }

        // 0.91 Zettlr — its weekly nightly (nightly.zettlr.com, built from
        //     `develop`) ships the stable bundle id and name and stamps the
        //     version `<package.json version>+nightly` (`build.yml`; the real
        //     2026-10-12 dmg reads `4.8.0+nightly` in both plist fields). As
        //     build metadata the token is neither a dash tail step 4 reads nor
        //     anything `VersionComparator` ranks above the bare number, so the
        //     copy read as stable and was offered 4.8.0 — the release its own
        //     code had already moved past. The app itself never offers that
        //     (semver ignores build metadata). No rule serves `.nightly`: the
        //     nightly keeps one version string from build to build, so there
        //     is nothing to order.
        if bundleID == "com.zettlr.app",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+(-beta(\.[0-9]+)?)?\+nightly"#, version) {
            return .nightly
        }

        // RawTherapee's automated Mac builds use the legacy stable bundle ID
        // and a git-describe version. Official stable bundles use dotted numbers.
        if bundleID == com_rawtherapee_rawtherapee5.legacyID,
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(?:\.[0-9]+)+-[0-9]+-g[0-9a-f]{7,40}"#, version) {
            return .nightly
        }

        // 0.95 Arc and Dia (The Browser Company) — each ships its release
        //     candidate, the build its Early Birds program runs, under the stable
        //     bundle id, the stable `CFBundleName` and a plain version
        //     (`1.52.0` / `88244`), so steps 1–4 all read it as stable. The
        //     build says what it is in its own Info.plist: `BCNYReleaseType` is
        //     `Release Candidate` there and `Release` in every stable build.
        //     Read off six real packages on 2026-10-08 — Arc 1.167.0 (88045),
        //     1.167.1 (88217) and RC 1.168.0 (88345); Dia 1.51.0 (88065),
        //     1.51.1 (88214) and RC 1.52.0 (88244) — and each RC's `SUFeedURL`
        //     is its `release-candidate/` feed, so the key and the train agree.
        //
        //     `.rc`, not `.beta`: this is a train the vendor publishes as its
        //     own channel, with its own feed, and calls a release candidate —
        //     the case `.rc` exists for (see its doc). It changes what the row
        //     says, not what is offered: nothing binds these apps, so
        //     `SparkleAppcastSource` still takes the channel from the feed item
        //     matching the installed build, and the RC copy reads its own
        //     package's RC feed either way.
        //
        //     Only the one value we have seen maps. Their updater also knows
        //     internal feeds (`canary`, `prototype`, `pullRequest`, `test` in
        //     `SoftwareUpdaterFeed`), but what such a build writes here has never
        //     been observed; guessing it would be a channel signal with no
        //     evidence, so any other value falls through to the steps below.
        if bundleID == "company.thebrowser.Browser" || bundleID == "company.thebrowser.dia",
           browserCompanyReleaseType?.trimmingCharacters(in: .whitespacesAndNewlines)
               == "Release Candidate" {
            return .rc
        }

        // 0.97 JetBrains Air — nightly and Public Preview share bundle id
        //     `com.jetbrains.air`, the name "Air" and the Team, and neither
        //     version shape names a channel (nightly `262.1054`, Public Preview
        //     `262.1037.6`). What differs is the feed each package bakes into its
        //     own `SUFeedURL`: `…/fleet-feed/AIR/nightly/<arch>/feed.xml` in a
        //     nightly, `…/fleet-feed/AIR/eap/<arch>/feed.xml` in Public Preview.
        //     The segment after `fleet-feed/AIR/` is the train, so `nightly` there
        //     is a nightly build; anything else falls through and Public Preview
        //     keeps reading as stable.
        //
        //     This changes the row's label and which changelog recipe applies, not
        //     the version check: `SparkleAppcastSource` already reads the feed in
        //     the package, so a nightly copy follows its own nightly feed either way.
        if bundleID == "com.jetbrains.air",
           let feed = sparkleFeedURL.flatMap(URL.init(string:)),
           isJetBrainsAirNightlyFeed(feed) {
            return .nightly
        }

        // Winc shares its name and bundle ID across both signed appcasts.
        if bundleID == "com.deeix.winc",
           let feed = sparkleFeedURL.flatMap(URL.init(string:)),
           feed.host == "winc.si",
           ["/releases/nightly/appcast-macos-arm64.xml",
            "/releases/nightly/appcast-macos-x86_64.xml"].contains(feed.path) {
            return .nightly
        }

        // 0.98 calibre — its preview builds (`download.calibre-ebook.com/preview/`,
        //     typically weekly) ship the stable bundle id `net.kovidgoyal.calibre`,
        //     the name "calibre", the Team and the stable plist keys, so the
        //     version is the only local signal. The vendor's release tooling
        //     states the rule: `setup/publish.py`'s `publish` refuses a version
        //     whose third component is above 99 ("The version number … indicates
        //     a preview release, did you mean to run ./setup.py publish_preview?")
        //     and `publish_preview` refuses one below 100. So `<maj>.<min>.<N>`
        //     with N ≥ 100 (`9.15.101`) is a preview, and a normal release never
        //     carries one.
        //
        //     Scoped to this bundle id: a three-digit patch is an ordinary
        //     release number elsewhere.
        if bundleID == "net.kovidgoyal.calibre",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           isCalibrePreviewVersion(version) {
            return .preview
        }

        // 0.99 Secretive — its nightly is a GitHub Actions artifact, not a release,
        //     built with the stable bundle id `com.maxgoedjen.Secretive.Host`, the
        //     name "Secretive" and the Team. `.github/workflows/nightly.yml` stamps
        //     `CFBundleShortVersionString` as `0.0.0_nightly-<YYYY-MM-DD>` (read off
        //     the real 2026-10-13 artifact: `0.0.0_nightly-2026-10-13`). The
        //     separator is an UNDERSCORE, so step 4's dash-tail pattern misses it
        //     and the copy read as stable 0.0.0 — and was offered the stable
        //     release as an update.
        //
        //     Scoped to this bundle id rather than widening step 4: that rule was
        //     landed only after replaying it over the whole corpus, and one
        //     vendor's underscore is not evidence that the shape generalizes.
        if bundleID == "com.maxgoedjen.Secretive.Host",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+_nightly(-[0-9]+)*"#, version.lowercased()) {
            return .nightly
        }

        // 0.995 Loop — its Development channel is one rolling GitHub prerelease
        //     under the constant tag `prerelease`, built with the stable bundle id
        //     `com.MrKai77.Loop`, the name "Loop" and the Team. `dev-build.yml`
        //     stamps `CFBundleShortVersionString` as "🧪 <version>" (read off the
        //     real 2026-10-13 build: "🧪 1.4.3", build 1783), and no stable
        //     release carries the emoji. Without this the copy read as stable
        //     and the comparator put "🧪 1.4.3" below 1.4.2, so the stable rule
        //     offered 1.4.2 to a newer build — a downgrade, with the Team gate
        //     passing.
        if bundleID == "com.MrKai77.Loop",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           version.hasPrefix("🧪") {
            return .dev
        }

        // Clash Party's rolling dev build is newer than the plain tag
        // it extends. Treating its -dMMDD.commit suffix as a prerelease
        // would replace it with the older stable PKG signed by the same Team.
        if bundleID == "party.mihomo.app", let version,
           fullyMatches(#"[0-9]+(\.[0-9]+)+-d[0-9]{2,4}\.([0-9a-f]{7,40}|unknown)"#, version) {
            return .dev
        }

        // 0.997 Requestly — ONE release train, shipped as the plain app
        //     "Requestly" (CFBundleName and CFBundleDisplayName, no "Beta"
        //     token), whose bundle id nevertheless ends in `.beta`
        //     (`io.requestly.beta`, from the product's beta-only beginnings).
        //     The vendor publishes no non-stable artifact at all: its own updater
        //     config says `releaseType: release`, and every GitHub release is
        //     `prerelease: false`. So the suffix names no channel here, and
        //     without this step 2 read the copy as `.beta` — where the stable
        //     GitHub rule could not answer for it (the app read `unknown`) and a
        //     `.beta` rule would owe a channel proof that its single artifact
        //     cannot carry.
        if bundleID == "io.requestly.beta" { return .stable }

        // Mattermost's product version retains -rc.N (older tags -rcN),
        // restored from app.asar when its plist drops the suffix. It must select
        // the RC rule even when the installed release's GitHub tag disappears
        // or cannot be fetched. Scoped to this app: DeepSeek's -rc.N builds
        // intentionally share its ordinary stable updater train below.
        if bundleID == "Mattermost.Desktop",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+-rc\.?[0-9]+"#, version.lowercased()) {
            return .rc
        }

        // The public Mattermost nightly uses a dotted date suffix, likewise
        // restored from package.json instead of the coerced plist version.
        if bundleID == "Mattermost.Desktop",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+-nightly\.[0-9]{8}"#, version.lowercased()) {
            return .nightly
        }

        // 0.999 DeepSeek Harness (official) — `com.deepseek.dsh` runs TWO trains
        //     behind ONE bundle id, one Team (NAN929V4UM) and one display name:
        //     the `-rc.N`/plain builds its electron-updater feed serves, and a
        //     parallel `-alpha.N` preview train the vendor hands out as DMGs. An
        //     alpha build carries no channel field either — its own
        //     `app-update.yml` still says `channel: nightly`, read off the real
        //     2026-11-03 `0.2.2-alpha.3` DMG (268,883,910 B, the same object as
        //     `…/dsh-desk/bin/mac-arm64/deepseek-harness-0.2.2-alpha.3-mac-arm64.dmg`)
        //     — so the version string is the only local signal, exactly as it is
        //     for CotEditor and Secretive above.
        //
        //     Scoped rather than widened into step 4's `versionTailChannelWords`
        //     table: `-alpha.N` is a generic semver shape, and a new word there
        //     re-labels EVERY installed app whose version ends that way — most of
        //     which have no `.alpha` recipe, so they would drop to `unknown`
        //     instead of being offered the stable build they are on.
        //     `verify/baseline.json` carries no `<numbers>-alpha.<n>` version at all
        //     (measured 2026-11-03), so no covered app changes classification.
        //
        //     What the value BUYS: `Recipes/com-deepseek-dsh.swift` declares an
        //     `.alpha` probe and an `.alpha` changelog recipe; `VendorProbeSource`
        //     refuses a recipe whose channel differs from the install's, so the
        //     stable/`-rc.N` copies keep reading `.stable` and keep being answered
        //     by `ElectronManifestSource`'s feed. Without this rule an alpha
        //     install read `.stable` and was handed the feed's older `-rc.N`
        //     build's notes.
        if bundleID == "com.deepseek.dsh",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
           fullyMatches(#"[0-9]+(\.[0-9]+)+-alpha\.[0-9]+"#, version.lowercased()) {
            return .alpha
        }

        // Kodi's previews use a dot before the stage (22.0.rc2), while stable
        // packages can end with a bare dot (21.3.). Scope the stage to Kodi so
        // this does not reinterpret another app's version format.
        if bundleID == "org.xbmc.kodi",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           fullyMatches(#"[0-9]+(?:\.[0-9]+)+\.(?:alpha|beta|rc)[0-9]+"#, version),
           let stage = version.split(separator: ".").last {
            if stage.hasPrefix("rc") { return .rc }
            return stage.hasPrefix("beta") ? .beta : .alpha
        }

        // Rune shares its direct bundle ID between Stable and Alpha. The
        // vendor warns that the 2.x Alpha database can be incompatible with Stable.
        if bundleID == ci_not_rune.bundleID, let version, ci_not_rune.isAlpha(version) {
            return .alpha
        }

        // The BoxPlayer 4 betas retained a bare -beta suffix across their ID change.
        if bundleID == com_xbyboxplayer_app.originalID || bundleID == com_xbyboxplayer_app.bundleID,
           let version, fullyMatches(#"4\.[0-9]+\.[0-9]+-beta"#, version.lowercased()) {
            return .beta
        }

        // NipaPlay Next 2.x signs both version fields as 2.x.y.N for Alpha N.
        if bundleID == com_aimessoft_nipaplay.bundleID, let version,
           fullyMatches(com_aimessoft_nipaplay.nextBundleVersion, version) {
            return .alpha
        }

        // Cinetry distributes its four-part previews separately. Its GitHub
        // releases use three components and cannot answer for that track.
        if bundleID == com_gstory_cinetry.bundleID, let version,
           fullyMatches(#"[0-9]+(?:\.[0-9]+){3}"#, version) {
            return .preview
        }

        // The TaskPaper preview shares the direct stable bundle ID and name;
        // its marketing version is the signal (3.9.4 Preview).
        if bundleID == "com.hogbaysoftware.TaskPaper3.direct",
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           fullyMatches(#"[0-9]+(?:\.[0-9]+)+\s+preview"#, version) {
            return .preview
        }

        // Xmind's beta keeps the stable ID and app name, and appends bare
        // `-beta` to the marketing version without a numeric counter.
        if bundleID == net_xmind_vana_app.bundleID,
           let version = version?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           fullyMatches(net_xmind_vana_app.betaVersion, version) {
            return .beta
        }

        // 1. Keystone's own channel id — authoritative when present.
        if let ks = keystoneChannel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ks.isEmpty {
            switch ks.lowercased() {
            case "beta": return .beta
            case "dev": return .dev
            case "canary": return .canary
            // "extended" is a slower stable track; treat as stable.
            case "stable", "extended": return .stable
            default: break  // unknown id → fall through to name/bundle heuristics
            }
        }

        // 2. A channel suffix on the bundle id, separated by `.` or `-`, e.g.
        //    `com.google.Chrome.canary` or Warp's `dev.warp.Warp-Preview`.
        if let bundleID = bundleID?.lowercased() {
            for channel in nonStable
            where bundleID.hasSuffix("." + channel.rawValue)
               || bundleID.hasSuffix("-" + channel.rawValue) {
                return channel
            }
            if bundleID.hasSuffix(".insiders") || bundleID.hasSuffix("-insiders") {
                return .preview
            }
            // JetBrains ships Early Access Program builds under a `-EAP` bundle-id
            // suffix (`com.jetbrains.intellij-EAP`) — its own pre-release track,
            // which we model as `.preview` (alongside Insiders/Tech-Preview). The
            // generic loop above misses it because the channel word is "preview",
            // not "eap".
            if bundleID.hasSuffix(".eap") || bundleID.hasSuffix("-eap") {
                return .preview
            }
            // Vivaldi Snapshot ships under `com.vivaldi.Vivaldi.snapshot` — a
            // pre-release track distinct from Stable. The channel word is "snapshot",
            // not "preview", so the generic loop above misses it.
            if bundleID.hasSuffix(".snapshot") || bundleID.hasSuffix("-snapshot") {
                return .preview
            }
        }

        // 3. A standalone channel word in the display name. Word-boundary matched
        //    so "Codealpha.app" or a product literally named "Canary" code editor
        //    isn't swept up — only a separate token like "… Beta" / "… Canary".
        if let word = channelWord(in: name) { return word }

        // 4. A Mozilla-style pre-release/esr suffix in the version string. Tightly
        //    anchored (whole-string match) so an ordinary "1.2.3" stable version
        //    can never trip it — only the exact "<maj>.<min>b<n>" / "a<n>" / "esr"
        //    shapes Firefox & Thunderbird use. Jianying's signed beta has a
        //    numeric marketing version (11.9.13660) and carries its channel in
        //    CFBundleVersion (12.0.0-beta6).
        let versionForChannel = bundleID == com_lemon_lvpro.bundleID ? bundleBuildVersion : version
        if let version = versionForChannel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !version.isEmpty {
            if version.lowercased().contains("esr") { return .esr }
            if fullyMatches(#"[0-9]+\.[0-9]+b[0-9]+"#, version) { return .beta }
            if fullyMatches(#"[0-9]+\.[0-9]+a[0-9]+"#, version) { return .nightly }
            // GitHub Desktop-style explicit `-betaN` suffix on a full semver
            // (`3.5.12-beta2`): same bundle id (`com.github.GitHubClient`) and app
            // name as Stable, so the version string is the ONLY channel signal.
            // Require the trailing digits to be the whole tail (`-beta[0-9]+$`) so
            // build-metadata shapes other apps use for non-channel builds —
            // `0.3.377-beta.1429+sha`, `0.1.1251-beta+sha` — don't trip it (verified
            // against the real installed bundles 2026-06-06).
            if fullyMatches(#"[0-9]+(\.[0-9]+)+-beta[0-9]+"#, version) { return .beta }
            // Electron-style dotted beta counter (`3.3.3-beta.3`), verified from
            // Vorssaint's real beta dmg on 2026-08-30. The WHOLE string still has
            // to end at the counter. In particular, the stable build-metadata
            // shape `0.3.377-beta.1429+sha` must remain stable: the `+sha` makes
            // this pattern fail rather than turning a packaging label into a
            // release-channel signal.
            if fullyMatches(#"[0-9]+(\.[0-9]+)+-beta\.[0-9]+"#, version) { return .beta }
            // The same dotted counter on the word `preview` (`2.0.0-preview.8`):
            // OpenChamber's `v2-preview` test builds ship the stable bundle id,
            // name and Team, so this string is their only local channel signal.
            // Anchored like the `-beta.N` rule above: the whole string must end at
            // the counter, so `-preview+sha` or `-preview.8.x` stays stable. The
            // dash-tail table below does not cover it, because its counters are
            // dash-separated.
            if fullyMatches(#"[0-9]+(\.[0-9]+)+-preview\.[0-9]+"#, version) { return .preview }

            // A prerelease WORD in the version's dash-separated tail — the only
            // local channel signal some nightly/snapshot builds have. Freelens
            // nightly (`2.0.0-0-nightly-2026-08-26`), VLC nightly (`4.0.0-dev`)
            // and the KeePassXC snapshot (`2.8.0-snapshot`) each ship the STABLE
            // bundle id, the stable app filename and a clean `CFBundleName`, so
            // steps 0–3 all see nothing and every one of them used to read as
            // `.stable` (measured off the real packages 2026-08-27).
            //
            // Anchored the same way the rules above are, and for the same reason:
            // the tail may contain only the word itself plus numeric components,
            // so build metadata that is NOT a channel keeps reading as stable —
            // `0.3.377-beta.1429+sha` (the shape the `-betaN` rule above already
            // guards), `2026.8.190756-latest`, `6.5.2-366`, `3.22.3+105`. The
            // word must also be a whole dash-delimited component, so
            // `1.2.3-development` and `4.0.0-devmate` do not trip it.
            //
            // `dev` is the risky one — short, and a common non-channel token —
            // which is why `ChannelProofRegistry.preReleaseTokens` deliberately
            // spells it `devedition` rather than matching it bare. It is safe
            // HERE only because this pattern is anchored to a whole version
            // string with a dotted-numeric prefix, not matched as a substring.
            //
            // Verified before landing: replayed over every version in
            // `verify/baseline.json` (272 covered recipes, swept 2026-08-27) and
            // over the short AND build version of all 205 apps installed on the
            // dev machine (406 strings). Zero of them change classification.
            let lowered = version.lowercased()
            for (word, channel) in versionTailChannelWords
            where fullyMatches(versionTailPattern(word), lowered) {
                return channel
            }
        }

        return nil
    }

    /// Map a Mozilla `RemotingName` (from `application.ini`) to its channel.
    /// Real values seen 2026-06-04: `firefox` / `thunderbird` (stable),
    /// `firefox-esr`, `firefox-beta`, `firefox-dev` (Developer Edition),
    /// `firefox-nightly`, and the `thunderbird-*` equivalents. A present name with
    /// no recognized channel suffix is the release build → `.stable`. Returns nil
    /// only for an empty/garbage value so the caller falls through to other signals.
    private static func mozillaChannel(fromRemoting name: String) -> ReleaseChannel? {
        if name.hasSuffix("-esr") { return .esr }
        if name.hasSuffix("-beta") { return .beta }
        if name.hasSuffix("-nightly") { return .nightly }
        if name.hasSuffix("-dev") { return .dev }
        // A bare product name ("firefox"/"thunderbird"/"librewolf"/…) is stable.
        return name.allSatisfy { $0.isLetter || $0 == "." } ? .stable : nil
    }

    /// True if `feed` is `…/fleet-feed/AIR/nightly/…`: the train is the path
    /// segment right after `fleet-feed/AIR`, the layout `ToolboxSource`
    /// rewrites as well.
    private static func isJetBrainsAirNightlyFeed(_ feed: URL) -> Bool {
        let segments = feed.pathComponents
        guard let i = segments.firstIndex(of: "fleet-feed"), i + 2 < segments.count
        else { return false }
        return segments[i + 1] == "AIR" && segments[i + 2] == "nightly"
    }

    /// True for calibre's preview numbering: exactly three numeric components,
    /// the third at least 100 — the bound its `setup/publish.py` enforces.
    private static func isCalibrePreviewVersion(_ version: String) -> Bool {
        guard fullyMatches(#"[0-9]+\.[0-9]+\.[0-9]+"#, version),
              let patch = version.split(separator: ".").last.flatMap({ Int($0) })
        else { return false }
        return patch >= 100
    }

    /// True if `text` matches `pattern` in its entirety (anchored both ends).
    private static func fullyMatches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "^" + pattern + "$") else {
            return false
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    /// Prerelease words recognized in a version string's dash-separated tail
    /// (step 4). `snapshot` maps to `.preview` to agree with the two places that
    /// already rule on that word — `channelWord`'s table and the
    /// `.snapshot`/`-snapshot` bundle-id suffix (Vivaldi Snapshot) — so a build
    /// cannot land on a different channel depending on which signal saw it first.
    /// Ordered most-specific-first like `channelWord` for the same reason.
    /// Internal, not private, so the cross-signal agreement test can iterate the
    /// REAL table instead of a hand-copied list that would silently stop covering
    /// a word added here.
    static let versionTailChannelWords: [(word: String, channel: ReleaseChannel)] = [
        ("nightly", .nightly),
        ("snapshot", .preview),
        ("dev", .dev),
    ]

    /// Whole-string pattern for `<dotted numeric>[-<digits>…]-<word>[-<digits>…]`.
    private static func versionTailPattern(_ word: String) -> String {
        #"[0-9]+(\.[0-9]+)+(-[0-9]+)*-"# + word + #"(-[0-9]+)*"#
    }

    private static let nonStable: [ReleaseChannel] =
        [.canary, .nightly, .preview, .beta, .alpha, .dev, .ptb]

    /// Map a recognized standalone word in `text` to its channel, or nil.
    private static func channelWord(in text: String) -> ReleaseChannel? {
        // Order matters: more specific first (so "canary" wins before a generic).
        let table: [(word: String, channel: ReleaseChannel)] = [
            ("canary", .canary),
            ("nightly", .nightly),
            ("insiders", .preview),
            ("preview", .preview),
            ("snapshot", .preview),
            ("ptb", .ptb),
            ("beta", .beta),
            ("alpha", .alpha),
            ("dev", .dev),
        ]
        for (word, channel) in table where hasStandaloneWord(word, in: text) {
            return channel
        }
        return nil
    }

    /// True if `word` appears in `text` as a separate, case-insensitive token
    /// (bounded by non-alphanumeric characters or the string ends).
    private static func hasStandaloneWord(_ word: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(
            pattern: "(?<![A-Za-z0-9])\(word)(?![A-Za-z0-9])",
            options: [.caseInsensitive]
        ) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
