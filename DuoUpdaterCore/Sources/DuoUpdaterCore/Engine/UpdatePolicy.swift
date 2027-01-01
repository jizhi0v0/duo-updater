import Foundation

/// The non-preference facts an install-policy decision needs from its host —
/// helper approval, which bundle paths are running, what self-updates are
/// staged. Passed in explicitly (never reached for) so `UpdatePolicy` stays
/// pure and side-effect-free; the app snapshots its live state into one of
/// these per call, and a CLI builds the same value from its own observations.
public struct InstallEnvironment: Sendable {
    /// Whether the privileged helper (root daemon that runs `mas`) is approved.
    /// The gate for the App Store `.full` route — without it that route is
    /// offered only as a deep link, never as a one-click.
    public var isHelperEnabled: Bool
    /// The approved helper answered with the protected PKG install protocol.
    /// Separate from approval: an older running helper cannot install packages.
    public var packageInstallerAvailable: Bool
    /// Bundle paths with at least one live process, normalized through
    /// `UpdatePolicy.runtimeBundlePath` — the running side of the
    /// `defersToSelfUpdater` / running-dot decisions.
    public var runningAppPaths: Set<String>
    /// Raw staged self-updates (Squirrel ShipIt / Spotify), keyed by app id
    /// (the install path, like `InstalledApp.id`). The policy computes
    /// "actionable" itself: only a staged build that IS the latest is
    /// relaunch-only; one that trails it still gets a normal Update.
    public var stagedSelfUpdates: [String: StagedSelfUpdate]
    /// Bundle paths (normalized through `runtimeBundlePath`, like
    /// `runningAppPaths`) whose install location we cannot write, so replacing
    /// them raises an administrator prompt. A filesystem fact, so it is observed
    /// by the host — via `InPlaceSwap.needsElevatedReplace`, the same predicate
    /// the swap itself branches on — and handed in, keeping the policy pure.
    public var elevationRequiredPaths: Set<String>
    /// Bundle identifiers with at least one live process — the running side for
    /// bundles whose running copy cannot be recognised by path.
    ///
    /// A wrapped iPhone/iPad app is the case that needs this. Its process reports
    /// a per-launch shadow container as its `bundleURL`, not the bundle the user
    /// installed: measured on macOS 26 (2026-08-29) for Aqara Home, `bundleURL`
    /// was `/private/var/folders/…/X/<uuid>/d/Wrapper/AqaraHome.app` while the
    /// install lives at `/Applications/Aqara Home.app`. No amount of symlink
    /// resolution turns one into the other, so `runningAppPaths` cannot contain
    /// a running wrapped app and every path-keyed "is it running?" answers no.
    /// The identifier is unaffected (`com.lumiunited.pre.homekit` either way).
    public var runningBundleIDs: Set<String>
    /// `InstalledApp.path` → what `UpdatePolicy.runtimeBundlePath` returns for
    /// it, precomputed by the host for the installs it is about to ask about. A
    /// pure memo: an entry MUST be what that function would have answered, and a
    /// missing one simply costs the call.
    ///
    /// It exists because `runtimeBundlePath` starts with
    /// `resolvingSymlinksInPath()` — a `realpath`, a filesystem walk — and the two
    /// row-level questions that use it (`isRunning`, `requiresElevatedInstall`) are
    /// asked once or twice PER ROW PER REDRAW, while the answer can only change
    /// when the scan does. The running side has had `RunningBundlePathCache` for
    /// this since the same measurement; this is the row side of it.
    ///
    /// Keyed by the URL rather than by its `path`: a lookup here happens per row
    /// per redraw, and `URL.path` bridges to `NSURL` — the exact cost the
    /// `elevationRequiredPaths` memo was rewritten to stop paying.
    public var runtimeKeys: [URL: String]
    /// `InstalledApp.path` → what `UpdatePolicy.isInputMethod` returns for it,
    /// precomputed by the host exactly like `runtimeKeys`, and for the same
    /// reason: that function standardizes the parent directory's URL, which
    /// stats it (`_NSFileExists`, `checkResourceIsReachable`), and
    /// `canAutoInstall` and `requiresInstaller` both ask it per row per redraw.
    /// A pure memo with the same contract: an entry MUST be what that function
    /// would have answered, and a missing one costs the call.
    public var inputMethods: [URL: Bool]

    public init(
        isHelperEnabled: Bool,
        runningAppPaths: Set<String>,
        stagedSelfUpdates: [String: StagedSelfUpdate],
        elevationRequiredPaths: Set<String> = [],
        runningBundleIDs: Set<String> = [],
        runtimeKeys: [URL: String] = [:],
        inputMethods: [URL: Bool] = [:],
        packageInstallerAvailable: Bool = false
    ) {
        self.isHelperEnabled = isHelperEnabled
        self.packageInstallerAvailable = packageInstallerAvailable
        self.runningAppPaths = runningAppPaths
        self.stagedSelfUpdates = stagedSelfUpdates
        self.elevationRequiredPaths = elevationRequiredPaths
        self.runningBundleIDs = runningBundleIDs
        self.runtimeKeys = runtimeKeys
        self.inputMethods = inputMethods
    }

    /// The comparable path for one install — from `runtimeKeys` when the host
    /// precomputed it, otherwise resolved here.
    func runtimeKey(for url: URL) -> String {
        runtimeKeys[url] ?? UpdatePolicy.runtimeBundlePath(url)
    }

    /// Whether one install is an input method — from `inputMethods` when the
    /// host precomputed it, otherwise asked here.
    func isInputMethod(_ url: URL) -> Bool {
        inputMethods[url] ?? UpdatePolicy.isInputMethod(url)
    }
}

/// The filesystem-backed facts the row-level policy questions need about a list
/// of installs, observed together so a host can take them OFF the main actor
/// when the list is produced and hand them to `InstallEnvironment` as lookups.
///
/// Each field is exactly what the function it names answers — this type calls
/// those functions and nothing else — so a policy decision made from these
/// facts is the decision it would have made by asking. What it changes is only
/// *when* and *where* they are asked: the app used to build the first two
/// lazily inside the first view body that read them after the list changed, and
/// never memoized the third, all on the main actor (a cold first open of the
/// menu, profiled 2026-09-25: `docs/engine-notes/app-list-model.md` §4.5).
public struct InstallPathFacts: Sendable, Equatable {
    /// `InPlaceSwap.elevationRequiredPaths(for:)` over the observed installs.
    public private(set) var elevationRequiredPaths: Set<String> = []
    /// `UpdatePolicy.runtimeBundlePath` per observed install.
    public private(set) var runtimeKeys: [URL: String] = [:]
    /// `UpdatePolicy.isInputMethod` per observed install.
    public private(set) var inputMethods: [URL: Bool] = [:]

    public init() {}

    /// The facts for exactly `bundles` — filesystem work, so call it off the
    /// main actor.
    public static func observing(_ bundles: [URL]) -> InstallPathFacts {
        var facts = InstallPathFacts()
        facts.observe(bundles)
        return facts
    }

    /// Add the facts for `bundles`. An install observed before is observed
    /// again (its entries replaced); installs not named are left as they were.
    public mutating func observe(_ bundles: [URL]) {
        // The elevation set is keyed by runtime path, not by install, so "replaced"
        // means dropping the key each re-observed install was last filed under
        // before adding today's answer — otherwise an install that stopped needing
        // an administrator would keep answering that it does.
        for bundle in bundles {
            if let previous = runtimeKeys[bundle] { elevationRequiredPaths.remove(previous) }
        }
        elevationRequiredPaths.formUnion(InPlaceSwap.elevationRequiredPaths(for: bundles))
        for bundle in bundles {
            runtimeKeys[bundle] = UpdatePolicy.runtimeBundlePath(bundle)
            inputMethods[bundle] = UpdatePolicy.isInputMethod(bundle)
        }
    }

    /// The installs in `bundles` these facts say nothing about yet.
    public func unobserved(in bundles: [URL]) -> [URL] {
        bundles.filter { runtimeKeys[$0] == nil }
    }
}

/// The shared install-eligibility rules: which updates install seamlessly in
/// place, which need the system installer, and which are handed to the app's
/// own updater. Moved out of the app so the CLI and the menu bar decide with
/// one copy of the rules. Every function is a pure decision over
/// `(UpdateResult, UpdateSettings, InstallEnvironment)` — no I/O, no globals.
public enum UpdatePolicy {

    /// True when the host can perform the update. Packages require a helper
    /// that answered with the protected-install protocol; otherwise the host
    /// offers the interactive route through `requiresInstaller`.
    ///
    /// A Homebrew result only ever reaches us when the app was *actually*
    /// installed via Homebrew (the source gates on the local Caskroom), so
    /// `brew install --cask --force` here updates through the app's real
    /// channel — no cross-channel mixing.
    public static func canAutoInstall(
        _ result: UpdateResult,
        settings: UpdateSettings,
        environment: InstallEnvironment,
        osVersion: String = HostOS.numericVersion()
    ) -> Bool {
        if result.remote?.homebrewIncompatibility != nil { return false }
        if result.app.bundleID == com_baidu_inputmethod_BaiduIM.bundleID,
           !InputMethodHandoff.supports(result) { return false }
        if manualDeskPortUpdateReason(result, environment: environment) != nil { return false }
        // The user was asked for an administrator password for this exact install
        // and said no. Keeping the Update button would re-raise that panel on every
        // release; this is the only branch here that turns a *previously offered*
        // one-click off, and only the user can turn it back on (row context menu).
        if elevationDeclined(result, settings: settings, environment: environment) { return false }
        // No Team ID on the installed copy: a route that pins one could only
        // fail at gate 3 (CmdPalm, self-signed, 2026-10-18 user report).
        if lacksTeamIdentifierForRoute(result) { return false }
        // An input method is registered with the system, not merely copied: the
        // vendor's installer calls `TISRegisterInputSource` on the bundle PATH
        // (WeType's installer binary carries "Registered input source from
        // /Library/Input Methods/WeType.app, result:"). What that makes special is
        // the outer `.app` directory, not the code inside it — which is why both
        // vendors' own updaters keep that directory and rotate what is inside
        // (`WeType.app/.Contents.update` → `Contents` → `.Contents.old`;
        // DoubaoIme's `Contents_update` / `Contents_backup`), while only their
        // *installers* replace the whole bundle.
        //
        // So the one-click is allowed here exactly when the update can be applied
        // that same way — `InPlaceSwap.rotateContents`, reached with a plain app
        // bundle. A `.pkg`, a Homebrew cask re-run, or an App Store replay all
        // replace the outer directory instead, and none of them is a route any
        // input method on record actually has.
        //
        // History, because this was reversed once: the WeType one-click shipped in
        // 0.3.25 and was withdrawn the same day (2026-08-16) after a user's
        // settings went missing, and the evidence never convicted a specific step
        // — the elevated swap provably never ran on that machine. It came back on
        // 2026-08-28 with the two things that were actually missing: an install
        // shaped like the vendor's own update, and a snapshot of the user data the
        // incident was about (`InputMethodDataBackup`), taken with the bundle
        // rollback point and restorable with it.
        if environment.isInputMethod(result.app.path), !isContentsRotatable(result) { return false }
        // The app's own updater already staged *the latest* for relaunch — installing
        // it ourselves would re-download the same bytes and collide with the pending
        // ShipIt swap. Defer to Relaunch. (A staged build that *trails* the latest
        // isn't actionable as Relaunch, so we still offer Update — a direct jump.)
        if actionableStaged(result, staged: environment.stagedSelfUpdates[result.id]) != nil { return false }
        // A copy its recipe family keeps off the one-click (another app or
        // edition under the same id, see `OneClickGate`): detection only, every
        // source. Last of the refusals above, which are all plain `return false`
        // and so give the same answer in any order: a gate may read a file
        // (`.executableContains`), and a row they already refuse skips it.
        if OneClickGateRegistry.withholding(result.app, offering: result.remote) != nil { return false }
        if result.remote?.vendorInstallerApp != nil { return false }
        if result.remote?.homebrewManualInstaller == nil, environment.packageInstallerAvailable,
           PackageInstallTrust.teamIdentifier(for: result.app.bundleID) != nil,
           requiresInstaller(result, environment: environment) {
            return true
        }
        switch result.remote?.sourceName {
        case "Sparkle":
            guard let remote = result.remote, let url = remote.downloadURL else { return false }
            // A package is not an in-place archive. Signed Sparkle packages are
            // still installable, but `requiresInstaller` owns them so the download
            // is EdDSA-verified and then handed to macOS Installer. Keeping them out
            // of this branch prevents `SparkleInstaller` from feeding a `.pkg` to
            // `ArchiveExtractor`, which can never extract it — nor a `.dmg` that
            // only wraps one (AdGuard), which fails there as "No .app bundle".
            if Self.isSparklePackage(remote) { return false }
            // An appcast may point at a redirect with no archive extension.
            // The opt-in route checks the delivered bundle against the offered build.
            if remote.requiresMatchingSparkleBuild, remote.version?.isEmpty != false { return false }
            // Signed feed: the full EdDSA path — needs both the app's SUPublicEDKey
            // and a signature in the item.
            if result.app.sparkleEdPublicKey?.isEmpty == false {
                return result.remote?.edSignature != nil
            }
            // Unsigned feed (no SUPublicEDKey, e.g. Fork): best-effort one-click.
            // `SparkleInstaller` gates the download on code signature + same Team +
            // same bundle id instead of EdDSA (identical to Vendor/GitHub). Offer it
            // only when the enclosure is an archive we can extract and swap in place
            // — a `.pkg` is a system-installer payload, not an in-place archive, and
            // a missing URL leaves nothing to install.
            return remote.requiresMatchingSparkleBuild
                || Self.sparkleArchiveExtensions.contains(url.pathExtension.lowercased())
        case "Homebrew":
            return result.remote?.sourceIdentifier != nil
                && result.remote?.requiresManualInstaller == false
        case "Vendor", "GitHub", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName:
            // A vendor-website or GitHub-release app with a resolved installer
            // archive (zip/dmg/tar.gz), or an electron-builder manifest resolved
            // the same way — `VendorInstaller.download()` already vets all three
            // identically (see its own comment: Team-ID + bundle-id gates, same
            // pipeline). We download it, verify the code signature matches the
            // installed app's Team ID, then swap in place — same channel, no mix.
            // GitHub rules without an asset pattern, and Electron manifests whose
            // chosen artifact has no recognised extension (`ElectronManifestSource
            // .kind(of:)` returns nil), stay detection-only (vendorInstallerKind
            // nil), so they fall through here.
            //
            // Electron is deliberately NOT in `UpdateResult.licenseNeutralSources`
            // (Models/UpdateResult.swift) — see that property's comment for why.
            //
            // A digest-only GitHub rule (ad-hoc signed app, no Team ID to gate on)
            // is offered only when the user allowed it, and only with a published
            // digest to check the download against. `VendorInstaller` asks both
            // again at click time; this is the offer, not the gate.
            if result.remote?.installTrust == .publishedDigestOnly {
                guard settings.allowsDigestOnlyInstalls,
                      result.remote?.expectedSHA256 != nil,
                      result.remote?.vendorInstallerKind != .pkg else { return false }
            }
            // The MyGo ad-hoc route: a vendor signature published for the archive
            // to check it against. Not behind the setting: the key is the one in
            // the installed binary, the anchor the app's own updater uses — see
            // `InstallTrust.myGoSignatureOnly`.
            if result.remote?.installTrust == .nshSignatureOnly {
                guard result.remote?.nshArchive != nil,
                      result.remote?.vendorInstallerKind == .tarGz else { return false }
            }
            if result.remote?.installTrust == .myGoSignatureOnly {
                guard result.remote?.myGoSignature?.signature != nil,
                      result.remote?.vendorInstallerKind != .pkg else { return false }
            }
            return result.remote?.vendorInstallerKind != nil
                && result.remote?.requiresManualInstaller == false
        case "App Store":
            // Requires the adamID, and that the app is installable here — not
            // region-locked, not a newer build that dropped Mac support, and not
            // one that states a macOS floor this Mac doesn't meet
            // (`AppStoreGate.resolve`, the SAME precedence and comparison the row's
            // own badge uses, reused rather than re-derived: issue #546 was exactly
            // this guard answering "installable" from two of the three gates while
            // a THIRD, newer one silently offered an update that fails at the
            // store's last step — because `UpdateRoute.resolve` checks
            // `canAutoInstall` before it ever reaches `.appStore(gate:)`). Both
            // routes replay the store's own download, so it's the app's real update
            // channel — no mixing. Which route depends on the user's preference:
            //   • full        → mas CLI; offered only when mas is actually installed
            //     (else we fall through to the App Store deep link).
            //   • incremental → AX-driven; needs no mas. Accessibility is requested
            //     on demand at install time (mirroring App Management), so we don't
            //     gate the offer on it here.
            guard let info = result.remote?.appStore,
                  AppStoreGate.resolve(info, osVersion: osVersion) == .none else { return false }
            switch settings.appStoreUpdateStrategy {
            // `.full` routes mas through the privileged helper — offered only once
            // the helper is approved (else the row falls back to an App Store
            // redirect). Reads the observable mirror so rows re-render the moment
            // it's approved.
            //
            // iOS-on-Mac apps (wrapped iPhone/iPad bundles) are excluded from *this*
            // route only: `mas` has no Mac-store entry for them and errors "No apps
            // found for ADAM ID".
            case .full:        return environment.isHelperEnabled && !result.app.isiOSAppOnMac
            // The AX route presses the product page's own Update button, and that
            // page is structurally what a native Mac app gets: one
            // `AppStore.productPage`, one `AppStore.shelfItem.ProductLockup…` hero
            // naming the app, one `AppStore.offerButton` titled "Update" inside it.
            // Probed live on macOS 26 (Nowdex, 2026-08-29): `heroOwnsPage` true and
            // `ownButtonCount` 1 — the pair `AppStoreAXInstaller.shouldPress`
            // requires — and driving it installed the update. "Designed for iPad.
            // Not verified for macOS." is a subtitle in that hero, not a barrier;
            // the developer-opted-out case is `isLatestMacIncompatible`, guarded
            // above for both routes.
            case .incremental: return true
            }
        case "Xcode Releases":
            // An `.xip` from Apple's developer site, fetched through the host's
            // signed-in web view (`XcodeArchiveDownloading`) and applied by
            // `XcodeInstaller`: Apple package signature, then the same bundle
            // gates as every other swap. The source leaves `downloadURL` nil —
            // detection-only — whenever no archive fits this Mac or its URL is
            // not one it rewrites. A host with no downloader (the CLI) refuses
            // the `.xcode` route itself.
            return result.remote?.downloadURL != nil
                && result.remote?.requiresManualInstaller == false
        default:
            return false
        }
    }

    /// What an ad-hoc update's row should say about its one-click, or nil for
    /// any other row and while nothing is on offer — both ad-hoc routes, the
    /// GitHub digest (`publishedDigestOnly`), which the setting gates, and the
    /// MyGo signature (`myGoSignatureOnly`), which it does not, so that route is
    /// never `.turnedOff`. The detail pane words these per route; the decision is
    /// here so it cannot drift from `canAutoInstall`'s.
    public enum DigestOnlyOffer: Sendable, Equatable {
        /// The user has not allowed installs of apps without a developer signature.
        case turnedOff
        /// Allowed, but the proof this route checks was not published for this
        /// download: GitHub's digest, or the MyGo manifest's signature.
        case noPublishedDigest
        /// Offered, checked against that proof only.
        case offered
    }

    public static func digestOnlyOffer(
        _ result: UpdateResult, settings: UpdateSettings
    ) -> DigestOnlyOffer? {
        guard result.hasUpdate, let remote = result.remote else { return nil }
        let published: Bool
        switch remote.installTrust {
        case .developerID: return nil
        case .publishedDigestOnly:
            // Enabling digest installs cannot unlock a manual migration or another track.
            guard OneClickGateRegistry.withholding(result.app, offering: remote) == nil else { return nil }
            published = remote.expectedSHA256 != nil
        case .nshSignatureOnly:
            return remote.nshArchive != nil ? .offered : .noPublishedDigest
        case .myGoSignatureOnly:
            return remote.myGoSignature?.signature != nil ? .offered : .noPublishedDigest
        }
        guard settings.allowsDigestOnlyInstalls else { return .turnedOff }
        guard published else { return .noPublishedDigest }
        return .offered
    }

    /// Whether installing over *this exact install* has to go through an
    /// administrator prompt, because its enclosing directory is not ours to write
    /// (`/Library/Input Methods`, a root-owned `/Applications`). Matched on the
    /// bundle path, like `isRunning`, so a second copy of the same app elsewhere
    /// doesn't inherit the answer.
    public static func requiresElevatedInstall(
        _ result: UpdateResult,
        environment: InstallEnvironment
    ) -> Bool {
        if environment.packageInstallerAvailable,
           PackageInstallTrust.teamIdentifier(for: result.app.bundleID) != nil,
           requiresInstaller(result, environment: environment) { return false }
        return environment.elevationRequiredPaths.contains(environment.runtimeKey(for: result.app.path))
    }

    /// The old GUI and new display helper cannot be mixed while an
    /// administrator prompt is open. Use the path facts the host already read.
    public static func manualDeskPortUpdateReason(
        _ result: UpdateResult, environment: InstallEnvironment
    ) -> String? {
        guard io_github_keithxc_DeskPort.crossesHelperProtocol(result),
              requiresElevatedInstall(result, environment: environment)
        else { return nil }
        return VendorInstaller.InstallError.deskPortNeedsManualUpdate.errorDescription
    }

    /// The declined leg of the tri-state: this install needs an administrator
    /// prompt **and** the user has already refused one for it. Never asked and
    /// authorized both read false here, so the row keeps its Update button — we
    /// only ever demote a row the user personally said no to.
    ///
    /// Both halves are required. Without the first, a stale decline recorded when
    /// an app lived somewhere unwritable would keep suppressing its one-click
    /// after it moved somewhere we can write, with nothing in the UI explaining
    /// why. Without the second, this is just "needs a password", which is not a
    /// reason to withhold anything.
    public static func elevationDeclined(
        _ result: UpdateResult,
        settings: UpdateSettings,
        environment: InstallEnvironment
    ) -> Bool {
        requiresElevatedInstall(result, environment: environment)
            && ElevationRules.isDeclined(result.app, declinedKeys: settings.declinedElevationKeys)
    }

    /// Whether this update can be applied to an input method the only way we will
    /// apply one — by exchanging the bundle's `Contents`, which needs the download
    /// to *be* an app bundle. Deliberately stricter than the source branches
    /// below: those accept a `.pkg` for the Vendor route (`requiresInstaller` owns
    /// it), and a package is not something that can be rotated into place.
    static func isContentsRotatable(_ result: UpdateResult) -> Bool {
        switch result.remote?.sourceName {
        case "Vendor", "GitHub":
            guard let kind = result.remote?.vendorInstallerKind else { return false }
            return kind != .pkg
        case "Sparkle":
            let ext = result.remote?.downloadURL?.pathExtension.lowercased() ?? ""
            return Self.sparkleArchiveExtensions.contains(ext)
        default:
            // "Electron" deliberately falls here rather than getting its own
            // case. An electron-builder input method is a real shape (Squirrel.Mac
            // apps are ordinary `.app` bundles like any other), but we have no
            // vetted registry over that source the way Vendor is, and getting the
            // rotation wrong on a registered input source is the WeType incident
            // (see `canAutoInstall`'s comment above) — expensive to get wrong and
            // untested for this source. Closed by default is the safe direction;
            // `canAutoInstall` reads this as false, so an Electron-packaged input
            // method simply never offers the one-click. Revisit only with a
            // specific app on record (see #192).
            return false
        }
    }

    /// Whether a bundle lives in one of macOS's input-method directories, whose
    /// contents are registered with the system rather than merely present on disk.
    /// Matched on the containing directory, not the app, so it holds for any
    /// vendor — `/Library/Input Methods` (system-wide) and its per-user twin.
    public static func isInputMethod(_ bundle: URL) -> Bool {
        let parent = bundle.deletingLastPathComponent().standardizedFileURL.path
        return parent.hasSuffix("/Library/Input Methods")
    }

    /// True when this update is a `pkg` (a `pkg` cask, or a vendor pkg): we
    /// download the official package and open it in the system installer (which
    /// prompts for admin itself).
    ///
    /// For Vendor we key strictly on a `.pkg` install spec — NOT on
    /// `requiresManualInstaller`, which a *detection-only* vendor recipe also
    /// sets (meaning "send the user to download by hand"). Conflating the two
    /// made detection-only apps (LM Studio, Chrome, …) wrongly show an installer
    /// button pointed at their version-check endpoint.
    public static func requiresInstaller(
        _ result: UpdateResult,
        environment: InstallEnvironment
    ) -> Bool {
        if case .manualOnly = OneClickGateRegistry.manualVersionGate(for: result.app, offering: result.remote)?.requirement {
            return false
        }
        if result.remote?.homebrewIncompatibility != nil { return false }
        // Same as `canAutoInstall`: only a staged build that *is* the latest is
        // relaunch-only; one that trails the latest still gets a normal installer.
        if actionableStaged(result, staged: environment.stagedSelfUpdates[result.id]) != nil { return false }
        if lacksTeamIdentifierForRoute(result) { return false }
        // A checked vendor app runs in the current user's GUI and decides how
        // to register an input source. The package routes below stay excluded.
        if let installer = result.remote?.vendorInstallerApp {
            return result.remote?.expectedSHA256 != nil
                && installer.matchesDestination(result.app.path)
                && OneClickGateRegistry.withholding(result.app, offering: result.remote) == nil
        }
        // An input method is never handed to the system installer. This is not a
        // second opinion about the same question `canAutoInstall` answers — it is
        // the way AROUND that question: every caller offers the row on
        // `canAutoInstall || requiresInstaller`, so a gate that lives only in the
        // first is satisfied by the second being true. Today's three recipes are
        // `.zip`, `.zip` and `.dmg` — none of them `.pkg` — so nothing reaches
        // here; the point is that a vendor
        // switching artifact, or a one-word `kind:` edit, would otherwise turn a
        // Contents rotation into a root-run vendor package over a registered input
        // source with no code change and no gate firing. `PackageInstaller`'s
        // destination check does not close it either — it hard-refuses only inside
        // `/Applications` and falls back to matching a bundle name anywhere else.
        if environment.isInputMethod(result.app.path) { return false }
        switch result.remote?.sourceName {
        case "Homebrew":
            // A declared manual path is prepared by Brew, then handed to the
            // person. Normal PKGs use Brew directly, including its AskPass.
            return result.remote?.homebrewManualInstaller != nil
        case "Vendor", "GitHub", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName:
            // electron-builder can publish a `.pkg` alongside (or instead of) the
            // Squirrel `.zip` — `ElectronManifestSource.kind(of:)` recognises it —
            // so this needs the same route as Vendor/GitHub: system installer, not
            // an in-place swap. Never for a digest-only rule: a package has no
            // bundle for the installer's bundle-id and version gates to read.
            return result.remote?.vendorInstallerKind == .pkg
                && result.remote?.installTrust == .developerID
        case "Sparkle":
            // Sparkle permits signed package enclosures. They must retain Gate 1
            // (EdDSA over the exact enclosure bytes) before PackageInstaller applies
            // its Developer ID Installer + Team-ID gate. An unsigned package stays
            // detection-only: unlike an extracted app, it has no bundle-id gate.
            guard result.nativeUpdaterRequirementReason == nil,
                  result.remote?.requiresMatchingSparkleBuild != true,
                  Self.isSparklePackage(result.remote),
                  result.app.sparkleEdPublicKey?.isEmpty == false,
                  result.remote?.edSignature?.isEmpty == false else { return false }
            return true
        default:
            return false
        }
    }

    /// The installed copy has no Team ID (`UpdateResult.installedLacksTeamIdentifier`)
    /// and the route would pin one: Sparkle, unless the update can take the
    /// no-Team-ID route (`sparkleKeyOnlyEligible`); a Vendor/GitHub/Electron/MyGo download on
    /// `InstallTrust.developerID`; or a Homebrew cask handed to the system
    /// installer, which goes through `PackageInstaller`'s Team check. The two
    /// ad-hoc trusts are the routes built for a copy without a Team ID and are
    /// judged on their own setting. `brew install --cask` and the App Store run
    /// none of our gates.
    static func lacksTeamIdentifierForRoute(_ result: UpdateResult) -> Bool {
        guard result.installedLacksTeamIdentifier else { return false }
        switch result.remote?.sourceName {
        case "Sparkle":
            return !sparkleKeyOnlyEligible(result)
        case "Vendor", "GitHub", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName:
            return result.remote?.installTrust == .developerID
        case "Homebrew":
            return result.remote?.requiresManualInstaller == true
        default:
            return false
        }
    }

    /// A Sparkle update over a copy without a Team ID that `SparkleInstaller`'s
    /// key-only route can take: the installed copy carries an `SUPublicEDKey`,
    /// the feed signs the enclosure, and the enclosure is an archive. A package
    /// stays withheld — `PackageInstaller` refuses a copy without a Team ID, and
    /// a package has no bundle for the identity gate to read. This is the offer;
    /// the installer re-reads the Team ID and the key from disk and decides again.
    static func sparkleKeyOnlyEligible(_ result: UpdateResult) -> Bool {
        guard let remote = result.remote, remote.sourceName == "Sparkle" else { return false }
        return !isSparklePackage(remote)
            && result.app.sparkleEdPublicKey?.isEmpty == false
            && remote.edSignature?.isEmpty == false
    }

    /// The missing Team ID is the only thing keeping this row from our own
    /// install: with the flag cleared, `canAutoInstall` or `requiresInstaller`
    /// would offer it. False for a detection-only row (no install spec, so
    /// `.developerID` by default) that happens to sit on an ad-hoc copy — it was
    /// never installable, and its refusal stays "detection only".
    public static func withheldForMissingTeamIdentifier(
        _ result: UpdateResult, settings: UpdateSettings, environment: InstallEnvironment
    ) -> Bool {
        guard lacksTeamIdentifierForRoute(result) else { return false }
        var route = result
        route.installedLacksTeamIdentifier = false
        return canAutoInstall(route, settings: settings, environment: environment)
            || requiresInstaller(route, environment: environment)
    }

    /// Whether this source appears as its own case (not the `default:` branch)
    /// in `canAutoInstall` / `requiresInstaller` — i.e. whether the policy has an
    /// opinion about it at all.
    ///
    /// NOT used to shape `duo install`'s refusal text. #193 originally used
    /// this to split that text in two — "no artefact THIS time" for a
    /// recognised source vs. "no route wired up yet" for one this function
    /// returns false for — but every source that returns false here in
    /// production (Toolbox, TestFlight; Xcode Releases too, until it gained
    /// the `.xcode` route) is permanently,
    /// deliberately artefact-less by design, not a policy gap waiting to be
    /// closed, so "not wired up yet" was never true for anything that could
    /// reach it. `Install.swift`'s follow-up review reverted the split; see
    /// its comment there.
    ///
    /// What this DOES back: `isRecognizedInstallSourceCoversEveryProductionSourceOrExplainsWhyNot`
    /// (`UpdatePolicyTests.swift`), which checks every name `SourceStack.make()`
    /// can actually produce against this function, so a source that SHOULD
    /// get install support but doesn't (Electron before #192) fails a test
    /// instead of silently offering nothing.
    public static func isRecognizedInstallSource(_ sourceName: String?) -> Bool {
        switch sourceName {
        case "Sparkle", "Homebrew", "Vendor", "GitHub", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName,
             "App Store", "Xcode Releases":
            return true
        default:
            return false
        }
    }

    private static let sparkleArchiveExtensions: Set<String> = [
        "dmg", "zip", "gz", "bz2", "xz", "tar", "tbz", "tgz", "app",
    ]

    private static let sparklePackageExtensions: Set<String> = ["pkg", "mpkg"]

    /// Sparkle's own rule (`SUAppcastItem.m`): an enclosure that declares
    /// `sparkle:installationType="package"` is a package install whatever its
    /// extension — typically an archive with a `.pkg` at its root — and one that
    /// declares nothing is a package exactly when it is a bare `.pkg`/`.mpkg`.
    private static func isSparklePackage(_ remote: RemoteVersion?) -> Bool {
        guard let remote, remote.downloadURL != nil else { return false }
        if remote.sparklePackageEnclosure { return true }
        let ext = remote.downloadURL?.pathExtension.lowercased() ?? ""
        return sparklePackageExtensions.contains(ext)
    }

    /// The web handoff for a result whose installation is already deferred.
    /// For GitHub apps that cannot install their own Mac download, link
    /// to the release. A migration must keep its own instructions.
    public static func releasePageForDeferral(_ result: UpdateResult) -> URL? {
        guard let id = result.app.bundleID,
              [re_rizin_cutter.bundleID, com_zephyr_breeze.bundleID, com_asterlink_app.bundleID,
               fun_upup_musicfree.bundleID, com_aimessoft_nipaplay.bundleID, me_hyliu_fluentreader.bundleID].contains(id)
                || com_gstory_cinetry.needsReleasePage(result.app),
              OneClickGateRegistry.withholding(result.app, offering: result.remote) == nil,
              result.remote?.sourceName == "GitHub",
              let url = result.remote?.pageURL,
              url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }

    /// A recipe may require the app's own updater for a migration. Otherwise
    /// running self-updating apps defer when the policy is `.deferWhenRunning`.
    /// Detection-only vendor apps already offer their own update path.
    public static func defersToSelfUpdater(
        _ result: UpdateResult,
        settings: UpdateSettings,
        environment: InstallEnvironment
    ) -> Bool {
        if result.nativeUpdaterRequirementReason != nil { return true }
        // Handing the update to the app's own updater runs none of our gates, so
        // a copy without a Team ID still defers: its Sparkle accepts an
        // EdDSA-signed update without one. Only our own install is withheld.
        var route = result
        route.installedLacksTeamIdentifier = false
        guard settings.vendorInstallPolicy == .deferWhenRunning,
              isRunning(result, environment: environment),
              canAutoInstall(route, settings: settings, environment: environment)
                || requiresInstaller(route, environment: environment)
        else { return false }
        switch result.remote?.sourceName {
        case "Vendor":
            return true
        case "Sparkle":
            return result.app.sparkleFeedURL != nil
        case "GitHub":
            // GitHub-sourced apps ship their own updaters just as much as the
            // vendor-probed ones do — the recipes say so themselves (Zed: "has a
            // robust built-in updater, so this is a fallback"; Zen: "a Firefox
            // fork with its own updater"; GitHub Desktop: Squirrel; Ollama:
            // "ships its own updater"). They were absent from this switch, so
            // they fell to `default: false` and had their bundles swapped under
            // them while running even when the user had explicitly asked us not
            // to — the one thing this setting exists to promise.
            return true
        case "Electron":
            // electron-builder apps are self-updating by construction: the
            // framework embeds electron-updater, which drives Squirrel.Mac on
            // macOS to fetch and stage its own releases. Same reasoning as the
            // GitHub case just above — and the same failure mode if this case is
            // ever removed: the bundle gets swapped out from under a running app
            // while the user explicitly asked us not to touch self-updating apps
            // that are open (see #192).
            return true
        case MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName:
            // A MyGo app's feed is the one its own updater reads — the source
            // answers only for apps whose binary links a feed — so it updates
            // itself from the same release, exactly like the Electron case above.
            return true
        default:
            // Homebrew (auto_updates casks are excluded upstream), App Store and
            // Toolbox all hand the install to something that manages the app
            // itself, so there is no bundle of ours to defer.
            return false
        }
    }

    /// Whether *this exact install* currently has a running process — drives the
    /// green "live" dot in the menu and workbench, and the defer-to-self-updater
    /// decision. Matched on the bundle path so a second copy of the same app
    /// (same bundle id, different path) doesn't falsely light up when only the
    /// other copy is open.
    public static func isRunning(_ result: UpdateResult, environment: InstallEnvironment) -> Bool {
        // Path is the discriminator everywhere it can be: two copies of the same
        // app in different places are different installs, and only the one being
        // replaced should read as running.
        //
        // A wrapped iPhone/iPad app is the exception, and not by preference — its
        // running process reports a shadow container path that can never equal the
        // installed bundle (see `InstallEnvironment.runningBundleIDs`). Falling
        // back to the identifier costs nothing here: these are store-installed and
        // singular, so "another copy elsewhere" is not a state that arises.
        if result.app.isiOSAppOnMac, let bundleID = result.app.bundleID {
            return environment.runningBundleIDs.contains(bundleID)
        }
        return environment.runningAppPaths.contains(environment.runtimeKey(for: result.app.path))
    }

    /// Whether this result may join "Update All".
    ///
    /// Every source may, except Xcode Releases: its `.xip` comes from
    /// developer.apple.com through the host's signed-in web view
    /// (`XcodeArchiveDownloading`), so it can join only while that session is
    /// valid — and never while a copy of it is running, because `XcodeInstaller`
    /// refuses a running Xcode rather than quitting it (`runningRefusal`). Both
    /// are read at the click: a copy that fails either is left out of the batch
    /// and still offers its own Update, so quitting Xcode or signing in and
    /// clicking again works without a batch that fails on it.
    ///
    /// The CLI has no downloader at all and refuses the `.xcode` route itself
    /// (`InstallCoordinator`), so this decides the app's batch only.
    public static func joinsUpdateAll(
        _ result: UpdateResult,
        environment: InstallEnvironment,
        appleSignIn: AppleSignInNeed?
    ) -> Bool {
        guard result.remote?.sourceName == XcodeReleasesSource.sourceName else { return true }
        guard appleSignIn == nil else { return false }
        return !isRunning(result, environment: environment)
    }

    /// The vendor's advertised version when it is strictly *older* than what is
    /// installed — the muted "you're ahead, nothing to do" note. Returns the older
    /// version to show, or nil when there is nothing to say.
    ///
    /// Gated to **stable** installs: a beta or canary build is expected to lead the
    /// stable feed, so flagging it would cry wolf on every beta user. Managed
    /// sources (App Store, TestFlight, Toolbox) answer through laggy or regional
    /// lookups where "installed > remote" is routinely just staleness, so they are
    /// excluded too.
    ///
    /// Builds settle it whenever both sides have one. `UpdateChecker.evaluate`
    /// already prefers the build there, and a source is free to put a human label
    /// in `shortVersion` — Xcode advertises "27.0 beta 5 (27A5237l)" against an
    /// installed "27.0", and `27.0` really is newer than `27.0 beta 5` under
    /// release-versus-prerelease ordering. Comparing those two strings therefore
    /// announced a downgrade for a copy sitting on the very same build.
    public static func laggingRemoteVersion(_ result: UpdateResult) -> String? {
        guard result.effectiveReleaseChannel == .stable, !result.hasUpdate else { return nil }
        guard !result.app.isMASApp, !result.app.isTestFlightApp, !result.app.isToolboxManaged
        else { return nil }
        // Same build on both sides is the same release, whatever the labels read.
        // Read in the namespace the source declared: a build compared across
        // namespaces is never equal, so this early-out would simply stop firing.
        // Unreachable for the vendor namespace today — the only recipes in it are
        // pre-release and this is stable-only — and stated rather than left for
        // the first stable one to discover.
        if let remote = result.remote,
           let installedBuild = result.app.buildVersion(in: remote.buildNamespace),
           !installedBuild.isEmpty,
           let remoteBuild = remote.version, !remoteBuild.isEmpty,
           installedBuild == remoteBuild {
            return nil
        }
        // Hash-shaped builds are ordered by the vendor's lineage and by nothing
        // else (see `BuildLineage`): "the installed copy is ahead" is claimed only
        // where the lineage places it there. `VersionComparator` below would call
        // the installed copy ahead on half of all pairs.
        if let remote = result.remote, let lineage = remote.buildLineage {
            guard let pair = remote.lineageComparands(
                      installedMarketing: result.app.shortVersion,
                      installedBuild: result.app.buildVersion(in: remote.buildNamespace)),
                  lineage.isNewer(pair.installed, than: pair.remote) == true
            else { return nil }
            return remote.displayVersion ?? pair.remote
        }
        guard let installed = result.app.shortVersion,
              let remoteShort = result.remote?.shortVersion,
              VersionComparator.isNewer(installed, than: remoteShort) else { return nil }
        // A source that publishes fewer components than the bundle reports is not
        // behind — it is describing the same release less precisely.
        //
        // LibreOffice is the case in hand: its download index lists three-segment
        // folders (`26.8.0/`) while the installed bundle reports four (`26.8.0.3`),
        // and padding the missing component with zero makes the installed copy
        // "newer". The recipe's own note predicted the mismatch and worked through
        // the update direction, where padding is harmless; this is the other
        // direction, where it produced a row reading "26.8.0.3 ↓ 26.8.0" — a
        // downgrade notice for an app that is exactly current.
        //
        // Deliberately a *prefix* test rather than a component-count test: 4.8.8
        // against 3.7.1 is a real rollback and still says so.
        if isPrefix(remoteShort, of: installed) { return nil }
        return result.remote?.displayVersion ?? remoteShort
    }

    /// Whether `shorter` is `longer` truncated at a component boundary — "26.8.0"
    /// against "26.8.0.3", but not "26.8" against "26.80.1".
    private static func isPrefix(_ shorter: String, of longer: String) -> Bool {
        let a = shorter.split(separator: "."), b = longer.split(separator: ".")
        guard !a.isEmpty, a.count < b.count else { return false }
        return Array(b.prefix(a.count)) == a
    }

    /// Which rows have *settled* — reached a state where anything we recorded
    /// about an attempt on them no longer describes something real, and so should
    /// be dropped when the row list is rebuilt.
    ///
    /// Two callers, one question. An install error is about one attempt at one
    /// version, and every place that writes one is the *start of another action on
    /// that row* — install, rollback, the helper buttons. Nothing on the refresh
    /// path cleared one, so a failure message outlived the failure: reported
    /// against the machine-wide install lock, where `duo install` finished the
    /// update, the row went to "up to date ✓", and "another DuoUpdater install is
    /// in progress (process 76712)" stayed under it through every rescan until the
    /// app was relaunched. The in-flight *notes* ("brought it to the front so its
    /// own updater applies the update") sit in the same place in the row and had
    /// the same defect.
    ///
    /// The discriminator is the row's own verdict, and specifically NOT "the row
    /// has no update pending": a networked refresh blanks every row to `.unknown`
    /// before the check repopulates it, so that reading would quietly wipe every
    /// error on every refresh — which is the behaviour this is meant to avoid. A
    /// row that still has its update pending keeps its reason (a background check
    /// must not erase "needs App Management permission" before it has been read),
    /// and a row mid-install has not settled yet whatever its last verdict says.
    ///
    /// Only `.upToDate` settles. Every other verdict is a non-answer wearing a
    /// different label: `UpdateChecker` reaches `.appStoreManaged`,
    /// `.toolboxManaged` and `.testFlightManaged` from the *same* "no source could
    /// answer" branch that produces `.unknown` for everything else, so treating
    /// them as settlements would delete a live error on nothing more than a
    /// transient lookup miss.
    ///
    /// ⚠️ `.testFlightManaged` now has a SECOND producer where a source did answer:
    /// the checker refuses an up-to-date verdict when the installed build outruns
    /// everything TestFlight's database holds. Not settling is still right there —
    /// that row's whole point is that we could not establish it is current — but
    /// "nobody answered" is no longer what the status means, so do not build a rule
    /// (a retry, a settlement once a source is known to have replied) on that
    /// reading. That is not hypothetical for App Store rows, where
    /// the error text is also what gates the row's recovery buttons
    /// (`showsHelperApprovalFallback` and friends read `installErrors`): one
    /// unanswered check would take away the message *and* the only route to the
    /// fix, with the update still not installed.
    ///
    /// An id with no row at all is settled too — that app is no longer installed.
    ///
    /// `failedRestores` is the one kind of error the verdict says nothing about:
    /// a restore that failed, by id, with the installed version it failed on. A
    /// restore usually starts from an up-to-date row (it puts back an older copy
    /// over the newest one) and a failed one leaves it there, so `.upToDate`
    /// would take the error down on the very next write to the row list — which
    /// is how a failed Backdrop restore showed nothing anywhere. These settle
    /// only when the app is gone or its installed version is no longer that one.
    public static func settledRowIDs(
        _ ids: some Sequence<String>,
        results: [UpdateResult],
        installing: Set<String>,
        failedRestores: [String: VersionSide] = [:]
    ) -> Set<String> {
        // No rows at all is the pre-first-scan state, not "every app vanished".
        guard !results.isEmpty else { return [] }
        let byID = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var settled: Set<String> = []
        for id in ids where !installing.contains(id) {
            guard let row = byID[id] else {
                settled.insert(id)   // the app is gone from disk
                continue
            }
            if let failedOn = failedRestores[id] {
                if row.app.versionSide != failedOn { settled.insert(id) }
                continue
            }
            // Written out rather than `!hasUpdate` so a new status has to be
            // classified here instead of silently defaulting either way.
            switch row.status {
            case .upToDate:
                settled.insert(id)
            case .updateAvailable, .unknown, .error, .outsideOSWindow,
                 .appStoreManaged, .toolboxManaged, .testFlightManaged, .testFlightIncompatible, .homebrewSuiteManaged:
                break
            }
        }
        return settled
    }

    /// A restore that failed: the text it wrote into `installErrors`, and the
    /// installed version it failed on. See `settledRowIDs`.
    public struct FailedRestore: Sendable, Equatable {
        public let message: String
        public let failedOn: VersionSide

        public init(message: String, failedOn: VersionSide) {
            self.message = message
            self.failedOn = failedOn
        }
    }

    /// One pass of `AppListModel.pruneSettledInstallErrors`: take down the
    /// errors `settledRowIDs` counts as settled, and keep `failedRestores` to
    /// the holds whose own text is still the error on screen.
    ///
    /// - Parameters:
    ///   - errors: `installErrors`, pruned in place.
    ///   - failedRestores: the failed restores' holds, pruned in place.
    ///   - exempt: ids with a retraction of their own, left alone here.
    public static func pruneInstallErrors(
        _ errors: inout [String: String],
        failedRestores: inout [String: FailedRestore],
        exempt: Set<String>,
        results: [UpdateResult],
        installing: Set<String>
    ) {
        // A hold lives exactly as long as its own text is the error on screen.
        // Checked on every pass, empty `errors` included: an action that cleared
        // the last error leaves nothing else to end it. And checked again after
        // settling, so an error this pass took down takes its hold with it. A
        // hold that outlived its error would adopt the next error with the same
        // text — the machine-lock refusal reads the same for an install — and
        // judge it by the old restore's version.
        func live() { failedRestores = failedRestores.filter { errors[$0.key] == $0.value.message } }
        live()
        guard !errors.isEmpty else { return }
        for id in settledRowIDs(
            errors.keys.filter { !exempt.contains($0) },
            results: results, installing: installing,
            failedRestores: failedRestores.mapValues(\.failedOn)
        ) {
            errors[id] = nil
        }
        live()
    }

    /// Which of the row notes this app wrote to describe *an action still in
    /// progress* should now be retracted.
    ///
    /// `installNotes` carries two kinds of text that read the same in the row but
    /// age in opposite directions:
    ///
    ///   * an action in flight — "brought it to the front so its own updater
    ///     applies the update", "opened the installer … finish it there". True
    ///     only until the thing it describes happens; afterwards it is a claim
    ///     about the present that the user has no way to dismiss.
    ///   * a standing fact about an install that already happened — "this update
    ///     was applied without a rollback point". The row settling is exactly when
    ///     that becomes *readable*, and clearing it then is how it once became
    ///     unreadable to everyone (see `AppListModel.inFlightNotes`).
    ///
    /// Nothing about the text distinguishes them, so the caller registers the
    /// in-flight ones as it writes them and passes that registry here. Matching on
    /// the text and not just the id is what keeps this from retracting a note some
    /// other writer put there in the meantime.
    public static func retractableNoteIDs(
        notes: [String: String],
        writtenByUs inFlight: [String: String],
        results: [UpdateResult],
        installing: Set<String>,
        stagedSelfUpdates: [String: StagedSelfUpdate] = [:]
    ) -> Set<String> {
        guard !inFlight.isEmpty else { return [] }
        let settled = settledRowIDs(inFlight.keys, results: results, installing: installing)
        // The feed can roll back while a newer local build is being prepared.
        // `.upToDate` then describes the feed, not the staged Relaunch action.
        let stillStaged = Set(results.compactMap { result in
            actionableStaged(result, staged: stagedSelfUpdates[result.id]) != nil ? result.id : nil
        })
        return settled.filter { notes[$0] == inFlight[$0] && !stillStaged.contains($0) }
    }

    /// The staged self-update that makes installing pointless right now, or nil.
    ///
    /// Distinct from `actionableStaged`, and deliberately laxer: that one asks "is
    /// a relaunch enough to get current?", which requires the staged build to be
    /// the latest. This asks "will anything we install survive?", and the answer is
    /// no for **any** staged build, including one that trails what is on disk. The
    /// parked installer applies it on the next quit regardless of which way the
    /// version comparison goes, so an install performed in the meantime is undone.
    ///
    /// That a trailing staged build still gets applied is established: on 2026-08-22
    /// the mini installed 6971 and ChatGPT's own updater applied 6962 at 14:53,
    /// finishing on the OLDER version. That particular collision was not preventable
    /// from here — the staging happened after our install, so nothing was visible to
    /// check — but it is why this must not filter on "newer": when a trailing build
    /// IS already staged, installing over it is just as futile.
    ///
    /// Callers pass the staged build from
    /// `SelfUpdaterStaging.staged(for:requireNewerThanInstalled: false)`.
    public static func stagedBlocksInstall(
        _ result: UpdateResult,
        staged: StagedSelfUpdate?
    ) -> StagedSelfUpdate? {
        guard let staged else { return nil }
        // Mozilla is decided on its own terms: its staged side carries a `BuildID`,
        // not a `CFBundleVersion`, and its launch has a version check of its own.
        if staged.updater == .mozilla {
            if mozillaStagingApplied(result, staged) { return nil }
            guard mozillaStagingSurvivesInstall(result, staged) else { return nil }
            return routeCollidesWithSelfUpdater(result) ? staged : nil
        }
        // A staged build EQUAL to what is on disk has already been applied; the
        // directory just hasn't been swept yet. Dropping the "must be newer" filter
        // to catch trailing builds would otherwise let such leftovers block installs
        // forever, which is worse than the collision this prevents. Trailing-but-
        // different still blocks: that one has not been applied and will be.
        //
        // Compared as PAIRS. Picking one string per side compares whatever the two
        // `??`s happen to land on, and they do not have to land in the same
        // namespace: Spotify's staged update carries no build number at all
        // (`SelfUpdaterStaging` builds it with `buildVersion: nil`, because
        // `update.json` states only a marketing `version_to`), so that pick put the
        // staged MARKETING string against the installed BUILD number — never equal,
        // so an applied-and-not-yet-swept staging directory went on blocking
        // installs. `isSame` compares only the fields both sides carry, and
        // `buildIsDerived` covers the scanner's substituted builds (Xcode, 豆包),
        // whose build is not `CFBundleVersion` and cannot be compared to a staged
        // bundle's at all.
        if VersionComparator.isSame(
            result.app.versionSide, as: staged.versionSide,
            buildIsDerived: AppScanner.buildVersionIsOverridden(bundleID: result.app.bundleID)
        ) { return nil }
        return routeCollidesWithSelfUpdater(result) ? staged : nil
    }

    /// Whether a staged build that `stagedBlocksInstall` returned should be cleared
    /// (`StagedBuildClearance`) so our install can go ahead, rather than yielded
    /// to.
    ///
    /// Only a Sparkle or magpie staging, and only one that is not the latest. A staged build
    /// that IS the latest is a Relaunch away (`actionableStaged`) — nothing to
    /// download, so it is yielded to. One that trails the latest is a hop the app
    /// will never get past on its own while it runs: Sparkle does not re-check with
    /// an installer armed (see `SparkleStagingClearance`), so relaunching lands the
    /// stale build and the rest takes another download and another quit anyway.
    /// That includes a staged build older than what is installed, which is only
    /// ever a downgrade waiting for the quit. magpie is the same shape: it swaps
    /// whatever it staged in on quit without a version check, and stages only on
    /// its own clock (every six hours by default) while it publishes several builds
    /// a day — measured 2026-10-06, a staged 0.1.1082 replaced our 0.1.1084 on
    /// `duo restart`. A Mozilla staging that is not the latest likewise (see
    /// `StagedUpdater.mozilla`): `stagedBlocksInstall` only returns one the launch
    /// would still apply. Squirrel's ShipIt and Spotify stage differently and keep
    /// yielding.
    public static func clearsStagedBuild(
        _ result: UpdateResult,
        staged: StagedSelfUpdate
    ) -> Bool {
        if staged.updater == .mozilla { return !mozillaStagedIsLatest(result, staged) }
        guard staged.updater == .sparkle || staged.updater == .magpie,
              let latest = result.remote?.versionSide, !latest.isEmpty
        else { return false }
        return VersionComparator.isNewer(latest, than: staged.versionSide)
    }

    // MARK: - Mozilla's own staging

    /// Whether `staged` is the build `result` offers. Pre-release tracks are
    /// compared on the `BuildID` (their remote is in the `.vendor` namespace, and
    /// one `Version` covers a whole beta or Nightly cycle); release and ESR on the
    /// version, which moves with every release there. ESR is offered in its
    /// display form (`140.17.0esr`) while `update.version` is the bare `Version`
    /// (`140.17.0`), so the suffix is dropped before comparing.
    static func mozillaStagedIsLatest(_ result: UpdateResult, _ staged: StagedSelfUpdate) -> Bool {
        guard let remote = result.remote else { return false }
        if remote.buildNamespace == .vendor {
            guard let build = staged.vendorBuild, let latest = remote.version else { return false }
            return build == latest
        }
        guard var latest = remote.shortVersion else { return false }
        if latest.hasSuffix("esr") { latest.removeLast(3) }
        return VersionComparator.isSame(
            VersionSide(marketing: latest, build: nil),
            as: VersionSide(marketing: staged.version, build: nil))
    }

    /// Whether `staged` is the build already on disk: the launch that applied it
    /// has not cleaned up yet.
    static func mozillaStagingApplied(_ result: UpdateResult, _ staged: StagedSelfUpdate) -> Bool {
        guard let build = staged.vendorBuild, let installed = result.app.vendorBuildVersion
        else { return false }
        return build == installed
    }

    /// Whether Mozilla's next launch would still apply `staged` once the latest is
    /// installed. It skips an update whose `update.version` is older than the
    /// app's `Version` (`IsOlderVersion`, `nsUpdateDriver.cpp`), and nothing else;
    /// so within one beta or Nightly cycle, where `Version` does not move, it
    /// applies whatever was staged. Unknown answers true, the side that protects
    /// our install.
    static func mozillaStagingSurvivesInstall(_ result: UpdateResult, _ staged: StagedSelfUpdate) -> Bool {
        guard let offered = result.remote?.shortVersion.flatMap(mozillaVersionNumber),
              let stagedVersion = mozillaVersionNumber(staged.version)
        else { return true }
        return !VersionComparator.isNewer(offered, than: stagedVersion)
    }

    /// The leading dotted number of a Mozilla version: `159.0` for `159.0b2` (the
    /// display form a beta is offered as; its `Version` is `159.0`), `157.0` for
    /// `157.0a1` (Nightly, whose `Version` keeps the suffix), `153.5.0` for
    /// `153.5.0esr`. Both sides are cut the same way, so a cycle's suffix never
    /// decides the comparison: within a cycle they compare equal, which is the
    /// case `IsOlderVersion` lets through.
    static func mozillaVersionNumber(_ offered: String) -> String? {
        guard let range = offered.range(of: #"^[0-9]+(\.[0-9]+)*"#, options: .regularExpression)
        else { return nil }
        return String(offered[range])
    }

    /// Whether an installer parked on this app's quit, whose staged build could not
    /// be read, makes installing pointless right now.
    ///
    /// The version-less sibling of `stagedBlocksInstall`, for
    /// `SelfUpdaterStaging.sparkleInstallerArmedWithUnreadableStaging`. It has no
    /// "already applied" escape because it has nothing to compare, and needs none:
    /// that one exists for staging directories Sparkle has not swept yet, while
    /// this signal is a live parked installer, whose agent exits after the
    /// installer does.
    public static func armedInstallerBlocksInstall(
        _ result: UpdateResult,
        armed: Bool
    ) -> Bool {
        armed && routeCollidesWithSelfUpdater(result)
    }

    /// Nothing to protect on routes we do not swap ourselves — Homebrew, the App
    /// Store and Toolbox hand the install to something that owns the bundle, so a
    /// stale staging directory belonging to a different mechanism must not block
    /// them.
    private static func routeCollidesWithSelfUpdater(_ result: UpdateResult) -> Bool {
        switch result.remote?.sourceName {
        case "Vendor", "GitHub", "Sparkle", "Electron", MyGoUpdateSource.sourceName, NSHUpdateSource.sourceName: return true
        // Electron belongs on the protected side, not the excluded one: an
        // electron-builder app's own self-updater (electron-updater / Squirrel
        // .Mac, see `defersToSelfUpdater`) parks its staged build the same way
        // Sparkle's ShipIt does, so a stale staging directory here is exactly
        // the collision this function exists to catch, not a leftover from a
        // mechanism we don't swap ourselves.
        default:                            return false
        }
    }

    /// The staged self-update to surface as **Relaunch** — but only when the staged
    /// build is actually the version the app's channel now offers. Apps download
    /// releases one at a time, so a staged build can already trail a newer release;
    /// relaunching to it would still leave the user a download behind. In that case
    /// we return nil so the row falls back to the normal **Update** (a direct jump
    /// to the latest) instead of a Relaunch that doesn't get you current. "Relaunch"
    /// thus means exactly: the latest is already downloaded, just restart — zero
    /// extra download.
    public static func actionableStaged(
        _ result: UpdateResult,
        staged: StagedSelfUpdate?
    ) -> StagedSelfUpdate? {
        guard let staged else { return nil }
        if staged.updater == .mozilla {
            return mozillaStagedIsLatest(result, staged) && !mozillaStagingApplied(result, staged)
                ? staged : nil
        }
        // Relaunching must move the app FORWARD. A staged build at or below what is
        // installed would apply a downgrade, and `relaunchStagedUpdate` waits for the
        // on-disk version to advance — so it would spin for its full timeout and
        // report failure for a swap that did happen.
        //
        // Callers have always filled the staged map through
        // `staged(requireNewerThanInstalled:)` at its default of `true`, which made
        // this true by construction. It is asserted here because that is no longer
        // the only way to get a `StagedSelfUpdate`: the install gate deliberately
        // asks for trailing builds too (`stagedBlocksInstall`), and handing one of
        // those to this function must not produce a Relaunch.
        if !result.app.versionSide.isEmpty,
           !VersionComparator.isNewer(staged.versionSide, than: result.app.versionSide) {
            return nil
        }
        // Compared as PAIRS, not as `displayVersion` against `staged.version`.
        // Both of those are marketing strings, so for an app that ships many
        // builds under one name they are equal every time and this gate passed a
        // staged build that trailed the latest — measured on Amp 2026-08-28,
        // which offered Relaunch to build 129 while 130 was out. See
        // `VersionComparator.isNewer(_:than:)` for why the build only decides
        // when the marketing versions tie.
        if let latest = result.remote?.versionSide, !latest.isEmpty,
           VersionComparator.isNewer(latest, than: staged.versionSide) {
            return nil  // staged trails the latest — show Update, not Relaunch
        }
        return staged
    }

    /// What the user must confirm, one app at a time, before this update installs.
    ///
    /// The app asks in a popover on the row (`.majorUpgrade` route) and leaves the
    /// row out of Update All; `duo install` leaves it out of `--all` and `--yes`
    /// and asks per app at a terminal. One answer for both, so neither host can
    /// install across one of these silently while the other asks.
    public enum InstallConfirmation: Sendable, Equatable {
        /// The update replaces this app with the vendor's rewrite
        /// (`UpdateResult.isVendorRewrite`).
        case vendorRewrite
        /// A major version that may need a new license (`UpdateResult.isMajorUpgrade`).
        case licenseBoundary
    }

    /// nil when the update needs no confirmation of its own.
    public static func installConfirmation(for result: UpdateResult) -> InstallConfirmation? {
        guard result.isMajorUpgrade else { return nil }
        return result.isVendorRewrite ? .vendorRewrite : .licenseBoundary
    }

    /// A staged self-update the user still wants to hear about.
    ///
    /// `actionableStaged` answers one question — is the staged build the latest?
    /// — and knows nothing about the user's own verdict on the app. The periodic
    /// "Relaunch to apply it" reminder used it directly, so an **ignored** app
    /// kept posting a banner every reminder tick while its row showed nothing but
    /// the Ignored tag: hidden in the app, still nagging in Notification Center.
    /// Ignore and skip both mean "stop telling me about this", so both are gates
    /// here, not just on the updates-available path.
    /// A pending update the user hasn't ignored or skipped — what the badge counts
    /// and what "Update All" acts on.
    public static func isActionableUpdate(
        _ result: UpdateResult,
        isIgnored: Bool,
        isVersionSkipped: (VersionSide?) -> Bool,
        isOrphanedStoreCopy: Bool
    ) -> Bool {
        guard result.hasUpdate else { return false }
        if isIgnored { return false }
        // Its update lands on another copy (`AppStoreLeftoverCopy`): nothing a
        // click here can install, so nothing to count or batch.
        if isOrphanedStoreCopy { return false }
        if isVersionSkipped(result.remote?.versionSide) { return false }
        return true
    }

    /// A row that still has something for the user to do: a pending update, or a
    /// relaunch that finishes one already on disk.
    ///
    /// The badge counts these, not the actionable updates alone. The
    /// version-comparison half of `needsRestart` is only reached when the row has
    /// nothing newer to install (a row with an update shows Update instead), so
    /// counting updates alone put the menu bar at "no updates" while the list
    /// underneath showed apps running old code with a Relaunch button each.
    ///
    /// **The ignored check is deliberately NOT first.** An actionable update wins
    /// over it — `isActionableUpdate` has already applied ignore and skip itself,
    /// so reaching the guard means the row has no offerable update, and only then
    /// does hiding the app suppress its relaunch and staged-nudge terms. Hoisting
    /// the guard above the first line changes nothing today for the same reason,
    /// which is exactly why it is worth pinning: the two orders are only equivalent
    /// while `isActionableUpdate` keeps applying both preferences.
    ///
    /// `staged` is the RAW per-row entry and is checked for nil before
    /// `nudgeableStaged` is consulted. ⚠️ **That check is behaviour-neutral here,
    /// and no test pins it** — `nudgeableStaged(_:staged:isIgnored:…)` reaches
    /// `actionableStaged`, which returns nil for a nil entry without touching a
    /// preference. It is kept as a cheap call-avoidance on a path that runs per
    /// row on every render, nothing more.
    ///
    /// It is written down because the version this replaced needed it for a
    /// stronger reason that no longer applies: in `AppListModel` the call was
    /// `nudgeableStaged(result)`, which computed `prefs.isIgnored(result.app)`
    /// itself — building a sanitised preference key out of the full bundle path
    /// before it could answer "nothing is staged". Here the caller has already
    /// resolved `isIgnored` to a `Bool`, so that cost is gone. Do not restore the
    /// old justification if you touch this.
    ///
    /// An uninstalled app cannot strand the badge even though a package-restart
    /// entry can be carried across a blind pass indefinitely: the caller filters
    /// its own rows, and a deleted app has none.
    public static func needsAction(
        _ result: UpdateResult,
        isIgnored: Bool,
        isVersionSkipped: (VersionSide?) -> Bool,
        isOrphanedStoreCopy: Bool,
        needsRestart: Bool,
        hasPendingBatchRestart: Bool,
        staged: StagedSelfUpdate?
    ) -> Bool {
        if isActionableUpdate(
            result, isIgnored: isIgnored, isVersionSkipped: isVersionSkipped,
            isOrphanedStoreCopy: isOrphanedStoreCopy) {
            return true
        }
        guard !isIgnored else { return false }
        return needsRestart
            || hasPendingBatchRestart
            || (staged != nil && nudgeableStaged(
                result, staged: staged, isIgnored: isIgnored,
                isVersionSkipped: { isVersionSkipped($0) }) != nil)
    }

    public static func nudgeableStaged(
        _ result: UpdateResult,
        staged: StagedSelfUpdate?,
        isIgnored: Bool,
        isVersionSkipped: (VersionSide) -> Bool
    ) -> StagedSelfUpdate? {
        guard !isIgnored else { return nil }
        guard let staged = actionableStaged(result, staged: staged) else { return nil }
        return isVersionSkipped(staged.versionSide) ? nil : staged
    }

    /// Whether "Update All", with restart-after-update on, relaunches this row's
    /// staged self-update once the batch has finished installing.
    ///
    /// That sweep used to ask `actionableStaged`, so an app the user had ignored,
    /// or whose staged version they had skipped, was quit and relaunched by a
    /// button that is meant to act only on what the user still wants — the same
    /// "stop telling me about this" verdict `isActionableUpdate` already applies
    /// to the batch's install targets. `nudgeableStaged` is exactly that verdict
    /// for a staged build.
    ///
    /// Asked per row as the caller's loop reaches it, but only partly live: that
    /// loop (`for result in results where …`) iterates the array as it stood when
    /// the loop started, so `result` — its installed version, remote and status —
    /// is that snapshot, not what the relaunches before it have rescanned since.
    /// Only `staged` (read from `pendingSelfUpdate` at that point) and the
    /// ignore/skip preferences are current.
    public static func batchRelaunchesStaged(
        _ result: UpdateResult,
        staged: StagedSelfUpdate?,
        isIgnored: Bool,
        isVersionSkipped: (VersionSide) -> Bool
    ) -> Bool {
        nudgeableStaged(
            result, staged: staged, isIgnored: isIgnored,
            isVersionSkipped: isVersionSkipped) != nil
    }

    /// Normalize app bundle paths reported by running processes back to the live
    /// installed bundle. The premise: macOS *can* keep a process mapped to
    /// DuoUpdater's temporary `replaceItemAt` staging name after a hot swap;
    /// treating that hidden/deleted path as distinct would make running detection
    /// and Relaunch miss the exact app.
    ///
    /// ⚠️ That premise is asserted at every one of this function's callers and
    /// measured at none of them (issue #242). The one existing measurement in this
    /// repo of a related question points the other way:
    /// `docs/app-audits/com-eusoft-eudic.md` records that after moving a bundle
    /// aside by hand, both `NSRunningApplication.bundleURL` and `lsappinfo` kept
    /// reporting the ORIGINAL path, not the moved-aside one — overturning a prior
    /// assumption to the contrary.
    ///
    /// Measured here specifically, 2026-09-03 on macOS 27.0 (26A5425a, arm64): a
    /// throwaway `.app` was launched, then put through this file's *actual*
    /// unprivileged swap — `FileManager.moveItem` to `.duoupdater-staged-<name>`
    /// followed by `FileManager.replaceItemAt`, the same two calls
    /// `InPlaceSwap.replace(newApp:over:)` makes for an unelevated target. The
    /// still-running old process's `NSRunningApplication.bundleURL` and
    /// `lsappinfo`'s `bundle path` both kept reporting the pre-swap path
    /// throughout and after the swap — no `.duoupdater-staged-` component ever
    /// appeared. Repeated for the nested shape below (an inner app, itself
    /// untouched, running out of an outer bundle that gets swapped from under
    /// it): same result, original path throughout for the inner app too.
    ///
    /// So on the one route measured — unprivileged in-place swap, flat and
    /// nested — this function's rewrite is a no-op on the input it actually
    /// receives here: nothing in that route ever hands it a path carrying a
    /// staged/-old/-new component. UNMEASURED: the privileged (administrator
    /// prompt) swap route (`privilegedReplace`) and the Contents-rotation route
    /// input methods use (`rotateContents`) — either could behave differently,
    /// and the commit that added the nested-path rewrite below (1d08b62,
    /// 2026-08-26) narrates a real Surge incident as if `bundleURL` had shown
    /// the staged component for the nested Dashboard process, but the commit
    /// and its tests only ever construct that path as a string literal — no
    /// raw captured value from the incident backs the claim.
    /// Don't delete this rewrite on the strength of one route's measurement;
    /// see issue #242 for what measuring the other two routes would take.
    ///
    /// Rewrites **every** component, not just the last one, in case the staged
    /// name ever does leak through: an app nested inside another app's bundle —
    /// Surge ships `Surge.app/Contents/Applications/Surge Dashboard.app`, and it
    /// is a full app with its own bundle id, not a helper the parent process
    /// owns — would report a path whose staged component is in the middle:
    ///
    ///     /Applications/.duoupdater-staged-Surge.app/Contents/Applications/Surge Dashboard.app
    ///
    /// Normalising the leaf alone would leave that string untouched, so nothing
    /// could tell that the process belonged to Surge at all.
    public static func runtimeBundlePath(_ url: URL) -> String {
        let resolved = url.resolvingSymlinksInPath()
        let stagedPrefix = ".duoupdater-staged-"
        var components = resolved.pathComponents
        var rewrote = false
        for index in components.indices {
            let name = components[index]
            if name.hasPrefix(stagedPrefix) {
                components[index] = String(name.dropFirst(stagedPrefix.count))
                rewrote = true
                continue
            }
            for suffix in [".duoupdater-old", ".duoupdater-new"] where name.hasSuffix(suffix) {
                components[index] = String(name.dropLast(suffix.count))
                rewrote = true
                break
            }
        }
        guard rewrote else { return resolved.path }
        return URL(fileURLWithPath: NSString.path(withComponents: components))
            .resolvingSymlinksInPath().path
    }
}
