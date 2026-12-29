import Foundation

/// What the defensive re-check right before an install concluded.
///
/// Approving an install does NOT mean the disk still needs it: the offer being
/// acted on may be minutes or hours old — the vendor may have published again,
/// the app may have updated itself, or a package may have been installed by
/// hand. So every caller re-reads the bundle off disk and re-queries the source
/// first, and decides from THAT, through `decision(for:offered:confirmed:)`
/// below. Two callers do this today: `AppListModel.performInstall` (the
/// menu-bar click) and the CLI's `Install.reconsider` (#404, added after this
/// gate already existed).
///
/// Every non-`.updateAvailable` outcome used to collapse into one branch and
/// one log line, "already current on disk" — including a source that had been
/// tried and failed, which is not a verdict about the disk at all. See
/// `docs/engine-notes/pre-install-gate.md` §1 for the three endings that used
/// to share that sentence. `UpdateStatus` already draws the line this enum
/// reads (`.unknown` = nothing covers this app, `.error` = tried and failed,
/// retryable).
public enum PreInstallDecision: Sendable, Equatable {
    /// A newer version was confirmed just now. Install it.
    case proceed
    /// The bundle on disk is already current. Nothing to do, and not a failure.
    case alreadyCurrent
    /// Something else owns this app's updates. Nothing to do, and not a failure.
    case managedElsewhere
    /// We could not establish whether an update exists. Carries the source's own
    /// message when there was one; `nil` when no source covers the app at all.
    ///
    /// Deliberately NOT folded into `alreadyCurrent`: "we didn't find out" and
    /// "there is nothing to find" are different answers, and only one of them is
    /// worth retrying.
    case cannotConfirm(String?)
    /// The re-check answered with a version OLDER than what was being offered
    /// when the install was approved, and called the app current on the
    /// strength of it. Nothing was installed and nothing is known to be wrong
    /// with the bundle — the source contradicted itself, one query apart.
    ///
    /// Its own case rather than `alreadyCurrent` because the sentence
    /// `alreadyCurrent` produces ("already current on disk") is a claim about
    /// the disk, and here it is false: the disk still carries the older build
    /// that was being offered.
    ///
    /// The incident that motivated this case — two live queries seconds apart
    /// answering different versions for the same app — is not something this
    /// gate can see the cause of, and the point of this case is that it does
    /// not have to: an answer that walks backwards is not evidence something
    /// was already installed, whatever made it walk backwards. See
    /// `docs/engine-notes/pre-install-gate.md` §2.
    ///
    /// Carries no message: the two version strings live in the `UpdateResult`s
    /// the caller already holds, and the wording belongs where the rest of the
    /// user-facing copy is.
    case answerRegressed
    /// The re-check found no readable bundle at the row's own path at all.
    ///
    /// This can mean three different things, and it cannot say which:
    /// the bundle was uninstalled, its `Info.plist` no longer parses, or the
    /// path now resolves to a bundle with a different identity.
    /// `AppScanner.readApp` returns `nil` for the first two alike and cannot
    /// distinguish them; the third is caught upstream by the id filter in
    /// `AppListModel.recheckMany` / `Install.recheckOne`, which also answers
    /// with nothing rather than with the other app's row.
    ///
    /// Carries no message, unlike `.cannotConfirm`: the CLI's sentence names
    /// the path in plain text, and the App's has to go through
    /// `String(localized:)`, so the wording belongs to each host. What is
    /// shared here is only the classification.
    case unreadable
}

public enum PreInstallGate {

    /// Classify the re-check's outcome.
    ///
    /// `offered` is what was being offered when the install was approved;
    /// `confirmed` is what the re-check just answered. Both are ``VersionSide``
    /// pairs and are compared with
    /// ``VersionComparator/isNewer(_:than:)-(VersionSide,VersionSide)``, so a
    /// vendor that freezes its marketing string is decided on its build and
    /// nothing is ever compared across namespaces. Neither is optional: a caller
    /// that does not have one passes an empty ``VersionSide``, which is
    /// incomparable and therefore never regressed — the comparator fails closed —
    /// and the answer is the one this gate always gave.
    public static func decision(
        for status: UpdateStatus,
        offered: VersionSide,
        confirmed: VersionSide
    ) -> PreInstallDecision {
        switch status {
        case .updateAvailable:
            // NOT second-guessed, deliberately. A re-check can legitimately come
            // back with a LOWER version than what was offered — e.g. the user
            // moved the app off a beta channel in its own settings between the
            // check and the approval, so the stable release it now resolves is
            // older than the beta that was offered and still newer than what is
            // installed. Refusing that would block the install just approved.
            // The `.upToDate` arm below is different: there the source is
            // claiming there is nothing to install at all.
            return .proceed
        case .upToDate:
            // The only reading of `.upToDate` this gate refuses. Every other way
            // to reach it — a manual pkg install, the app's own updater, a build
            // that landed between the check and the approval — leaves `confirmed`
            // at or above what was offered, so this comparison is false and the
            // answer is unchanged.
            return VersionComparator.isNewer(offered, than: confirmed)
                ? .answerRegressed
                : .alreadyCurrent
        case .appStoreManaged, .toolboxManaged, .testFlightManaged, .testFlightIncompatible, .homebrewSuiteManaged:
            return .managedElsewhere
        case .error(let message):
            return .cannotConfirm(message)
        case .outsideOSWindow(let refusal):
            // The vendor moved its bound (or the Mac moved macOS) between the offer
            // and the click. Must not proceed; `.cannotConfirm` with the refusal as
            // the source's message is the existing "did not install, here is why"
            // ending both hosts already word. Not `.alreadyCurrent`: the disk does
            // not carry the release, the vendor just will not give it to this Mac.
            return .cannotConfirm(refusal.logDescription)
        case .unknown:
            return .cannotConfirm(nil)
        }
    }

    /// Classify the re-check's outcome when the re-check itself may have come
    /// back with nothing.
    ///
    /// This overload exists because "the re-check came back with nothing" is
    /// part of the same decision as everything `decision(for:offered:confirmed:)`
    /// already classifies, and each host used to make that call for itself —
    /// which let the two drift. The CLI grew a `.unreadable` case for it in
    /// #434; the menu bar's `recheck` kept `?? result`, silently falling back to
    /// the stale offer, which cancelled out exactly the identity guard
    /// `recheckMany` stands behind it for (#440). Both hosts now call this
    /// overload instead of branching on their own optional first, so the arm
    /// cannot be handled on one side and forgotten on the other.
    ///
    /// `nil` confirmed classifies as `.unreadable`; otherwise this delegates to
    /// `decision(for:offered:confirmed:)` with both sides' `versionSide`s (or an
    /// empty one when a result carries no remote), exactly as each host already
    /// did at its own call site — except for a lineage-ordered remote, see below.
    public static func decision(
        offered: UpdateResult,
        confirmed: UpdateResult?
    ) -> PreInstallDecision {
        guard let confirmed else { return .unreadable }
        // An up-to-date replacement can be on a lower release line. Keeping the
        // old offer in that case would put Next's update on a Classic install.
        if case .upToDate = confirmed.status,
           !offered.sharesUpdateDistribution(
               with: confirmed.app, owner: confirmed.app.checkedRecipeOwner(cask: confirmed.homebrewSourceIdentifier)) {
            return .alreadyCurrent
        }
        // Hash-shaped builds (see `BuildLineage`): whether the re-check walked
        // BACKWARDS is a question only the lineage can answer. Asked of
        // `VersionComparator`, a copy that updated itself PAST the offer between
        // the click and the re-check — the vendor's own updater runs hourly — reads
        // as the source contradicting itself on half of all pairs. Only the
        // `.upToDate` arm asks, exactly as in `decision(for:offered:confirmed:)`;
        // the re-check's lineage is the fresher one and decides. A pair it cannot
        // place falls to "already current", which is what a lineage-ordered
        // `.upToDate` has already established about the disk.
        if case .upToDate = confirmed.status,
           let lineage = confirmed.remote?.buildLineage ?? offered.remote?.buildLineage,
           let offeredBuild = offered.remote?.version ?? offered.remote?.shortVersion,
           let confirmedBuild = confirmed.remote?.version ?? confirmed.remote?.shortVersion {
            return lineage.isNewer(offeredBuild, than: confirmedBuild) == true
                ? .answerRegressed : .alreadyCurrent
        }
        return decision(
            for: confirmed.status,
            offered: offered.remote?.versionSide ?? VersionSide(),
            confirmed: confirmed.remote?.versionSide ?? VersionSide())
    }
}

/// Keep the vendor's expiry field and decoded deadline paired with the exact URL.
struct VendorPackageLink: Sendable, Hashable {
    let url: URL
    let expiryKey: String
    let expires: Date
}

/// A recipe may bind a package to the same response that supplied the version.
/// A successful fresh probe is still required before considering an earlier link.
struct VendorPackageOffer: Sendable, Hashable {
    struct Origin: Sendable, Hashable {
        let path: String
        let bundleID: String?
        let channel: ReleaseChannel
        let marketing: String?
        let build: String?

        init(_ app: InstalledApp) {
            path = app.id
            bundleID = app.bundleID
            channel = app.releaseChannel
            marketing = app.shortVersion
            build = app.buildVersion
        }
    }

    let link: VendorPackageLink
    let origin: Origin

    static func select(
        for app: InstalledApp, offered: UpdateResult, fresh: RemoteVersion, now: Date = Date()
    ) -> RemoteVersion {
        guard offered.hasUpdate, offered.homebrewSourceIdentifier == nil,
              offered.app.scannedRecipeOwner == .direct, app.scannedRecipeOwner == .direct,
              let previous = offered.remote, let prior = previous.packageOffer, prior.link.expires > now,
              let current = fresh.packageOffer, current.link.expires > now,
              // A rescan or an earlier rejected recheck may have republished
              // the same remote beside a newer local build.
              prior.origin == Origin(app), current.origin == prior.origin,
              previous.downloadURL == fresh.downloadURL,
              VersionComparator.isNewer(previous.versionSide, than: fresh.versionSide)
        else { return fresh }
        return previous
    }
}

extension UpdateResult {
    func vendorPackageBinding(now: Date = Date()) -> (url: URL?, identity: PackageInstaller.PayloadIdentity)? {
        guard let remote, let offer = remote.packageOffer, offer.origin == .init(app),
              let bundleID = app.bundleID, let version = remote.shortVersion else { return nil }
        // A queue can outlive the URL. Even the rolling endpoint must then deliver this release.
        return (offer.link.expires > now ? offer.link.url : nil,
                .init(bundleID: bundleID, marketing: version, build: remote.version))
    }
}
