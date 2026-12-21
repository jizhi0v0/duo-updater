import CryptoKit
import Foundation

/// A single application discovered on disk, with the metadata we need to
/// figure out where it came from and how to check it for updates.
public struct InstalledApp: Sendable, Identifiable, Hashable {
    /// Identity is the on-disk path, which is unique per bundle. We deliberately
    /// do NOT key on `bundleID`: two copies of the same app can share one — e.g.
    /// the two JetBrains-Toolbox Android Studio installs (Otter + Koala) both
    /// carry `com.google.android.studio`. Keying on bundleID collapsed them to a
    /// single id, which made SwiftUI's `ForEach` render a blank ghost row for the
    /// collision and silently dropped one copy in `refreshLocal`'s id-keyed dict.
    public var id: String { path.path }

    /// A filesystem-safe token for scratch directories. It includes a path token
    /// because two installed copies can share one bundle id and still update at
    /// the same time. The token is a SHA-256 digest of the resolved path, NOT
    /// `String.hashValue` — that is seeded per process, so a dir named off it
    /// couldn't be reclaimed by name on a later run. `SparkleInstaller` /
    /// `VendorInstaller` name their scratch dir off this and remove a leftover
    /// one (from a hard crash mid-install) by name before reusing it, so the slug
    /// must be stable across launches.
    public var scratchSlug: String {
        let label = Self.safePathComponent(bundleID ?? path.deletingPathExtension().lastPathComponent)
        let resolved = path.resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(resolved.utf8))
        let pathToken = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(label)-\(pathToken)"
    }

    /// Display name, e.g. "Visual Studio Code".
    public let name: String

    /// Original unlocalized name retained for existing CLI selectors. Display
    /// localization must not change which installed copy an old command names.
    public let metadataName: String

    /// `CFBundleIdentifier`, e.g. "com.microsoft.VSCode". Nil if the bundle
    /// has no identifier (rare, usually a malformed app).
    public let bundleID: String?

    /// `CFBundleShortVersionString` — the user-facing "marketing" version
    /// (e.g. "1.95.3"). This is what we compare against feeds.
    ///
    /// Settable inside the module only so a comparison can read a copy whose
    /// marketing string Homebrew's record replaces (`comparedWithHomebrewRecord`).
    public internal(set) var shortVersion: String?

    /// `CFBundleVersion` — the build number (e.g. "1.95.3" or "45821").
    public let buildVersion: String?

    /// A build identifier the app's OWN updater versions by, kept somewhere in the
    /// bundle other than `CFBundleVersion`. Nil for almost every app.
    ///
    /// This is deliberately a SECOND field rather than a replacement for
    /// `buildVersion` (the shape `AppScanner.buildVersionIsOverridden` describes).
    /// Overriding would have cost a working feature: the restart badge compares the
    /// disk build against the *running* one, and `lsappinfo` can only ever report
    /// `CFBundleVersion` — so every app whose stored build is something else is
    /// skipped there, and Firefox, which self-updates in the background and then
    /// needs a restart, is precisely an app that badge is for. Keeping both means
    /// the badge keeps reading `CFBundleVersion` on both sides while a source that
    /// speaks the vendor's namespace can ask for that one instead.
    ///
    /// Mozilla is the case in hand: `Contents/Resources/application.ini` carries
    /// `BuildID=20260826090609`, which is the string Mozilla's own update service
    /// answers with, byte for byte. See ``BuildNamespace``.
    public let vendorBuildVersion: String?

    /// When the vendor built this copy, where the bundle states it and the build
    /// id alone cannot order it. Blender is the case: its `vendorBuildVersion` is
    /// a commit, and `UpdateChecker.evaluate` will not offer a track's newest
    /// build published before this copy was built (see `BuildLineage.head`) — a
    /// precaution, not an observed failure.
    /// Nil for every other app.
    public let vendorBuildDate: Date?

    /// Which of an installed bundle's two build identifiers a remote version is
    /// expressed in. A source that reports a build states this so the comparison
    /// can never be made across namespaces — the failure mode being a silent
    /// constant answer rather than a visible error.
    public enum BuildNamespace: String, Sendable, Hashable, Codable {
        /// `CFBundleVersion`. Every source but the Mozilla probes.
        case bundle
        /// The vendor's own build identifier, ``InstalledApp/vendorBuildVersion``.
        case vendor
    }

    /// The installed build to compare a remote build against, in the namespace the
    /// remote declared. Nil when this bundle carries no value in that namespace,
    /// which the engine must treat as "cannot tell" rather than falling back to the
    /// other one.
    public func buildVersion(in namespace: BuildNamespace) -> String? {
        switch namespace {
        case .bundle: return buildVersion
        case .vendor: return vendorBuildVersion
        }
    }

    /// Both version strings this bundle carries, for anything deciding "is this
    /// newer" or "has it changed". Nine sites used to open-code
    /// `buildVersion ?? shortVersion` and five more used the marketing-first
    /// order, which cannot discriminate for an app that freezes its marketing
    /// string across builds. See ``VersionSide``.
    public var versionSide: VersionSide {
        VersionSide(marketing: shortVersion, build: buildVersion)
    }

    /// Location of the `.app` bundle on disk.
    public let path: URL

    /// True when the bundle contains `Contents/_MASReceipt/receipt`, meaning
    /// it was installed from the Mac App Store.
    public let isMASApp: Bool

    /// True when this is an iPhone/iPad app running on Apple Silicon. These are
    /// "wrapped": the real bundle lives at `<App>.app/Wrapper/<Inner>.app` (a
    /// flat iOS layout with no `Contents/`), and they can only be installed from
    /// the Mac App Store. The iTunes lookup's `version` is the correct remote
    /// version for them — there is no separate Mac build to scrape.
    public let isiOSAppOnMac: Bool

    /// True when JetBrains Toolbox installed and manages this app (per Toolbox's
    /// `state.json`). Its update channel is Toolbox, so we neither probe a
    /// vendor endpoint nor offer an install — we just label it as managed.
    public let isToolboxManaged: Bool

    /// True when this build was installed via TestFlight (it appears as a macOS
    /// build in TestFlight's local DB). Updates flow through TestFlight, so — like
    /// MAS/Toolbox — we never probe another source or offer an install; we read
    /// TestFlight's cached "latest build" to show whether a newer beta exists.
    /// A TestFlight app also carries a `_MASReceipt`, so this is decided *before*
    /// the MAS flag to keep it from being mislabeled as an App Store install.
    public let isTestFlightApp: Bool

    /// `SUFeedURL` from Info.plist — present when the app ships the Sparkle
    /// auto-update framework. This is our highest-signal update source.
    public let sparkleFeedURL: URL?

    /// The electron-builder update configuration from
    /// `Contents/Resources/app-update.yml`, when the bundle carries one. The
    /// electron counterpart of ``sparkleFeedURL``: read from a file the build
    /// system generates, so it is a fact about the bundle rather than a guess
    /// about it. See `ElectronUpdateConfig`.
    public let electronUpdate: ElectronUpdateConfig?

    /// The MyGo update feed and key linked into the executable, for an app
    /// built with MyGo that publishes signed updates. The MyGo counterpart of
    /// ``electronUpdate``, read out of the binary because MyGo writes neither
    /// value to a file. See `MyGoUpdateConfig`.
    public let myGoUpdate: MyGoUpdateConfig?

    /// Extra HTTP headers to send when fetching `sparkleFeedURL`. Non-empty only
    /// for "header-keyed" apps (TablePlus) where the appcast URL is shared across
    /// channels and a request header selects which builds the server returns. Set
    /// from the app's channel preference at scan time (see `ChannelBinding`).
    public let sparkleFeedHeaders: [String: String]

    /// The `<sparkle:channel>` tags this install is opted into, when the feed
    /// spells them differently from `releaseChannel.rawValue` (BetterDisplay's
    /// `pre` / `internal`). Empty = derive the tag from `releaseChannel`, which
    /// is every other app. Set at scan time from `ChannelBinding`, and only
    /// consulted when `channelIsAuthoritative` is true.
    public let sparkleChannelNames: Set<String>

    /// `SUPublicEDKey` — the app's base64 Ed25519 public key. Used to verify
    /// the EdDSA signature on a downloaded Sparkle update.
    public let sparkleEdPublicKey: String?

    /// True when the bundle ships its own auto-updater (e.g. Squirrel, used by
    /// Electron apps). For these we defer to the app's own update channel — it's
    /// usually fresher than the Homebrew cask, and double-updating conflicts —
    /// rather than installing a cask over it. (Sparkle is handled separately via
    /// `sparkleFeedURL`, which IS the app's own channel.)
    public let hasSelfUpdater: Bool

    /// True when the bundle embeds Sparkle.
    ///
    /// Deliberately NOT folded into `hasSelfUpdater`, even though Sparkle is
    /// self-updating by any plain reading of the words. That flag decides
    /// `defersToSelfUpdater` — whether we hand a running app to its own updater
    /// instead of installing over it — and hundreds of apps here embed Sparkle
    /// while being updated perfectly well by us. Widening the flag to match its
    /// name would change install policy for every one of them.
    ///
    /// What this is for is narrower: Sparkle stages a downloaded build and applies
    /// it on the app's next quit, exactly as Squirrel does, and that state has to
    /// be visible so the row can offer Relaunch instead of re-downloading bytes
    /// already sitting in the cache. See `SelfUpdaterStaging`.
    public let hasSparkleUpdater: Bool

    /// What the app is built with — Electron, Tauri, Qt, a native AppKit/SwiftUI
    /// binary, … Nil when the bundle carries no evidence either way, which the UI
    /// must render as "no badge" rather than as "native".
    ///
    /// Purely descriptive: nothing in the update engine reads it. Mostly it is a
    /// fact read from the directory listing and Info.plist the scan is already
    /// paying for — with one exception that stopped being free in #206: proving an
    /// app is Tauri means reading its executable through, which the scan does for
    /// the handful of bundles the cheap markers admit (six of about a hundred and
    /// fifty here, half a second between them, remembered per binary afterwards).
    /// See `AppRuntimeDetector`.
    public let runtime: AppRuntime?

    /// Which of Apple's UI frameworks the executable links, and whether Swift is
    /// in there. Empty when the binary could not be read.
    ///
    /// The executable that `runtime` describes, which is not always the one the
    /// plist names: this app's own normally, a wrapper's nested bundle's, and for a
    /// launcher stub the binary beside it. What holds in all three is that the
    /// label and the link list under it are facts about one binary. Docker's are
    /// two different ones: its launcher is a Go daemon that links AppKit, its
    /// Electron stub links only the framework. See
    /// `AppRuntimeDetector.interfaceBundle(at:)`.
    ///
    /// Separate from `runtime` because it answers a different question and cannot
    /// be collapsed into one: an app that links both AppKit and SwiftUI — half of
    /// the native apps on a normal machine — has no single true label. See
    /// `LinkedFrameworks`.
    public let linkedFrameworks: LinkedFrameworks

    /// The SDK the executable was linked against, read from the same binary as
    /// `linkedFrameworks` — or, for a wrapped iOS app, from the one inside the
    /// wrapper. Nil when no executable could be read or it records none.
    /// Descriptive only; see `BuildSDK` for what the number does and does not mean.
    public let buildSDK: BuildSDK?

    /// The release channel this install is on (Stable, Beta, Canary, …),
    /// detected at scan time. A source is only allowed to update this app from a
    /// recipe that targets the SAME channel — so a stable-channel recipe can
    /// never overwrite a Canary/Beta install that happens to share a bundle id.
    /// Defaults to `.stable`, the channel every current recipe targets.
    public var releaseChannel: ReleaseChannel { detectedReleaseChannel ?? caskReleaseChannel ?? .stable }
    let detectedReleaseChannel: ReleaseChannel?
    private(set) var caskReleaseChannel: ReleaseChannel?

    /// A known channel suffix on the official owner fills a gap in the scan.
    /// Qualified third-party tokens and numeric version lines supply no channel.
    func followingCaskChannel(_ token: String?, proven: ReleaseChannel? = nil) -> Self {
        guard let token, !token.contains("/"), let separator = token.lastIndex(of: "@"),
              let channel = ReleaseChannel(rawValue: String(token[token.index(after: separator)...]))
        else { return self }
        switch channel {
        case .alpha, .beta, .canary, .dev, .nightly, .preview, .rc, .esr:
            return followingCaskChannel(channel: proven ?? channel)
        default:
            return self
        }
    }

    func followingCaskChannel(channel: ReleaseChannel?) -> Self {
        guard detectedReleaseChannel == nil, !channelIsAuthoritative else { return self }
        var copy = self
        copy.caskReleaseChannel = channel
        return copy
    }

    /// True when `releaseChannel` came from reading the app's own channel
    /// preference (see `ChannelBinding`) rather than being inferred. When set,
    /// `SparkleAppcastSource` trusts it to gate `<sparkle:channel>` items —
    /// catching a user who opted into beta but is still on a stable build, which
    /// build-inference alone can't see. Defaults to false (infer from the build).
    public let channelIsAuthoritative: Bool

    /// The build Toolbox records as installed for this app (`buildNumber` in its
    /// `state.json`, e.g. "262.132.21"), for a Toolbox-managed install. This is
    /// the same 3-part build namespace a Toolbox verdict reports as its latest,
    /// which the on-disk `shortVersion` is NOT (it's marketing for the IDEs, and a
    /// divergent runtime track for Air/Fleet) — so it's the only local value a
    /// network-free rescan can compare a cached Toolbox verdict against. Nil for
    /// everything Toolbox doesn't manage.
    public let toolboxInstalledBuild: String?

    /// The App Store numeric track id (`kMDItemAppStoreAdamID` from Spotlight),
    /// when this is a Mac App Store / TestFlight install Spotlight has indexed.
    /// Lets the UI deep-link straight to the product page without a network
    /// lookup. Nil for non-store apps, or when the metadata is absent/zero
    /// (sideloaded copies report 0).
    public let appStoreAdamID: Int?

    /// A previous section is display evidence for this build and distribution
    /// only. Descriptive metadata (notably Spotlight's optional store ID) can
    /// arrive between scans without changing the installed copy.
    public func sharesSourceSection(with other: InstalledApp) -> Bool {
        path == other.path && bundleID == other.bundleID && recipeBundleID == other.recipeBundleID
            && shortVersion == other.shortVersion && buildVersion == other.buildVersion
            && vendorBuildVersion == other.vendorBuildVersion && vendorBuildDate == other.vendorBuildDate
            && releaseChannel == other.releaseChannel && scannedRecipeOwner == other.scannedRecipeOwner
            && isiOSAppOnMac == other.isiOSAppOnMac && isTestFlightApp == other.isTestFlightApp
            && isToolboxManaged == other.isToolboxManaged && toolboxInstalledBuild == other.toolboxInstalledBuild
            && sparkleFeedURL == other.sparkleFeedURL && sparkleChannelNames == other.sparkleChannelNames
            && sparkleEdPublicKey == other.sparkleEdPublicKey
            && electronUpdate == other.electronUpdate && myGoUpdate == other.myGoUpdate
    }

    /// Only these recipes need a Caskroom lookup to distinguish a managed
    /// copy from an otherwise identical direct release at a different path.
    var recipeCaskToken: String? {
        switch bundleID {
        case com_aimessoft_nipaplay.bundleID, com_aimessoft_nipaplay.originalID:
            return BrewFormulaService.shortName(com_aimessoft_nipaplay.classicCask)
        case me_hyliu_fluentreader.bundleID: return "fluent-reader"
        default: return nil
        }
    }

    /// The publisher's cask cannot adopt the original ID or a Next Alpha
    /// installation that has replaced Classic. Other taps own their own apps.
    func acceptsCask(_ name: String) -> Bool {
        name.lowercased() != com_aimessoft_nipaplay.classicCask
            || (bundleID == com_aimessoft_nipaplay.bundleID && releaseChannel == .stable)
    }

    struct RecipeCask: Hashable, Sendable {
        let name: String
        let prefix: String?
    }
    enum RecipeOwner: Hashable { case direct, store, homebrew(Set<RecipeCask>) }

    // Two Homebrew prefixes can own the same qualified name. Only one
    // prefix can execute an upgrade, so preserve the receipts for each path.
    var scannedRecipeCasks: Set<RecipeCask> = []
    var scannedRecipeOwner: RecipeOwner {
        if isMASApp { return .store }
        return scannedRecipeCasks.isEmpty ? .direct : .homebrew(scannedRecipeCasks)
    }

    /// A completed check supplies the owner even when the user opted into
    /// a non-Homebrew update source for a managed installation.
    func checkedRecipeOwner(cask: String?) -> RecipeOwner {
        if isMASApp { return .store }
        guard let name = cask?.lowercased(), BrewFormulaService.shortName(name) == recipeCaskToken,
              acceptsCask(name) else { return .direct }
        let matches = scannedRecipeCasks.filter { $0.name == name }
        return .homebrew(matches.isEmpty ? [RecipeCask(name: name, prefix: nil)] : matches)
    }

    /// The id this copy's vendor probes, GitHub rules and changelog recipes are
    /// filed under: `bundleID`, unless the vendor has since renamed the app and this copy is
    /// still on the old id (`BundleIDMigration`). Only recipe lookups use it.
    /// `bundleID` stays the id on disk; `AppRestarter.runningInstances` widens
    /// its process query with `BundleIDMigration.relatedBundleIDs` on its own.
    public var recipeBundleID: String? {
        // Mixxx snapshots share the stable bundle ID and plist versions. A
        // missing executable verdict must not make one eligible for stable recipes.
        guard bundleID != MixxxBuild.bundleID || channelIsAuthoritative else { return nil }
        // Before 4.x this ID belonged to a different cloud drive client.
        if bundleID == com_xbyboxplayer_app.originalID {
            guard let shortVersion, shortVersion.range(
                of: #"\A4\.[0-9]+\.[0-9]+(?:-beta)?\z"#, options: [.regularExpression, .caseInsensitive]) != nil
            else { return nil }
        }
        // FinalShell uses the short ID "st"; its original bundle name identifies the copy.
        guard bundleID != finalshell.bundleID || metadataName == "FinalShell" else { return nil }
        return bundleID.map { BundleIDMigration.recipeBundleID(for: $0, installedVersion: shortVersion) }
    }

    /// A Toolbox-managed install we should route through its `VendorProbeRecipe`
    /// instead of deferring to Toolbox's own verdict.
    ///
    /// Toolbox-managed apps normally skip every other source (see
    /// `UpdateChecker.check`) and report whatever Toolbox's verdict says. But
    /// Android Studio's Canary/Beta previews are handled UNRELIABLY there: Toolbox
    /// tracks all "AI" installs under one product code, and only the newest-build
    /// install follows Google's live feed — every other preview copy falls back to
    /// Toolbox's *local channel cache*, which is frequently empty (Toolbox hasn't
    /// refreshed) and, when populated, can lag or surface the wrong build. The
    /// upshot was a flaky/missing "Canary → RC" update (the symptom the user
    /// reported). Our `VendorProbeRecipe` reads Google's release feed directly and
    /// resolves the newest preview build deterministically — see the one-train note
    /// on the Android Studio recipe — so it's the better source for these.
    ///
    /// Restricted to non-stable channels: Stable is shared by retained older majors
    /// (a kept Koala alongside the current release), and Toolbox's
    /// `isNewestOfProduct` logic is what stops those from nagging a cross-major
    /// jump — a guarantee the preview recipe doesn't make.
    public var prefersVendorProbeOverToolbox: Bool {
        isToolboxManaged
            && bundleID == "com.google.android.studio"
            && (releaseChannel == .canary || releaseChannel == .beta)
    }

    private static func safePathComponent(_ raw: String) -> String {
        let safe = raw.unicodeScalars.map { scalar -> Character in
            let c = Character(scalar)
            if c.isLetter || c.isNumber || c == "." || c == "-" || c == "_" { return c }
            return "_"
        }
        let joined = String(safe)
        return joined.isEmpty || joined.allSatisfy { $0 == "." } ? "app" : joined
    }

    public init(
        name: String,
        bundleID: String?,
        shortVersion: String?,
        buildVersion: String?,
        vendorBuildVersion: String? = nil,
        vendorBuildDate: Date? = nil,
        path: URL,
        isMASApp: Bool,
        isiOSAppOnMac: Bool = false,
        isToolboxManaged: Bool = false,
        isTestFlightApp: Bool = false,
        sparkleFeedURL: URL?,
        electronUpdate: ElectronUpdateConfig? = nil,
        myGoUpdate: MyGoUpdateConfig? = nil,
        sparkleFeedHeaders: [String: String] = [:],
        sparkleChannelNames: Set<String> = [],
        sparkleEdPublicKey: String? = nil,
        hasSelfUpdater: Bool = false,
        hasSparkleUpdater: Bool = false,
        releaseChannel: ReleaseChannel? = nil,
        channelIsAuthoritative: Bool = false,
        toolboxInstalledBuild: String? = nil,
        appStoreAdamID: Int? = nil,
        runtime: AppRuntime? = nil,
        linkedFrameworks: LinkedFrameworks = [],
        buildSDK: BuildSDK? = nil,
        metadataName: String? = nil
    ) {
        self.name = name
        self.metadataName = metadataName ?? name
        self.bundleID = bundleID
        self.shortVersion = shortVersion
        self.buildVersion = buildVersion
        self.vendorBuildVersion = vendorBuildVersion
        self.vendorBuildDate = vendorBuildDate
        self.path = path
        self.isMASApp = isMASApp
        self.isiOSAppOnMac = isiOSAppOnMac
        self.isToolboxManaged = isToolboxManaged
        self.isTestFlightApp = isTestFlightApp
        self.sparkleFeedURL = sparkleFeedURL
        self.electronUpdate = electronUpdate
        self.myGoUpdate = myGoUpdate
        self.sparkleFeedHeaders = sparkleFeedHeaders
        self.sparkleChannelNames = sparkleChannelNames
        self.sparkleEdPublicKey = sparkleEdPublicKey
        self.hasSelfUpdater = hasSelfUpdater
        self.hasSparkleUpdater = hasSparkleUpdater
        self.detectedReleaseChannel = releaseChannel
        self.channelIsAuthoritative = channelIsAuthoritative
        self.toolboxInstalledBuild = toolboxInstalledBuild
        self.appStoreAdamID = appStoreAdamID
        self.runtime = runtime
        self.linkedFrameworks = linkedFrameworks
        self.buildSDK = buildSDK
    }
}

extension InstalledApp {
    /// This copy as a version comparison should read it, given the cask version
    /// Homebrew records as installed for it (`RemoteVersion.homebrewRecordedVersion`).
    ///
    /// Homebrew's record takes the marketing string's place only where it is
    /// NEWER than the bundle's own. That is the shape of a bundle that does not
    /// name its release: WezTerm says `0.1.0` in every build while brew records
    /// `20240203-110809,5046fc22`, and compared as is the row offers the release
    /// brew has just installed, forever. Where the bundle is newer instead, the app
    /// updated itself past what brew installed (IINA: brew records 1.5.0, the
    /// bundle says 1.5.1), and the bundle stays the answer; a stale record must not
    /// pull a copy backwards and re-offer what it already has.
    ///
    /// A trailing `-<digits>` packaging revision does not count toward "newer":
    /// MKVToolNix's record `102.0-2` is the bundle's 102.0 repackaged, and read as
    /// one string it would rank as 102.0.2 and hide a real 102.0.1. Where the
    /// rest of the record is newer, the whole record is used (WezTerm's
    /// `20240203-110809`).
    ///
    /// Only the marketing string moves, and `UpdateChecker.evaluate` applies this
    /// only where it compares marketing strings alone — never beside a build.
    func comparedWithHomebrewRecord(_ recorded: String?) -> InstalledApp {
        guard let recorded = VersionComparator.comparableMarketingVersion(recorded),
              let own = shortVersion
        else { return self }
        let release = recorded.replacingOccurrences(
            of: #"-[0-9]+$"#, with: "", options: .regularExpression)
        guard VersionComparator.isNewer(release, than: own) else { return self }
        var copy = self
        copy.shortVersion = recorded
        return copy
    }
}
