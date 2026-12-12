#if os(macOS)
import Foundation

/// What only Full Disk Access can read — one case per read.
///
/// Measured 2026-09-10 on macOS 27 with a never-granted probe: TestFlight's store
/// and another app's container were refused (EPERM), while other apps' preferences
/// through `CFPreferences` and files under Application Support or `~/Movies` read
/// fine. Another app's group container is refused the same way (Open Screen
/// Sharing's, measured 2026-10-17).
///
/// Adding a read that needs it means adding a case here and recording what it turns
/// away in ``FullDiskAccessNeeds`` — through `mayRead` when the apps are known before
/// the read, as they are for most; see that type for the one that is not. The explanation
/// the menu shows switches over this type, so a new case does not compile until it
/// says what it is for; the Welcome card, the Diagnostics row, the README and the
/// site's permissions page name these reads in prose and have to be edited by hand.
public enum FullDiskAccessNeed: String, CaseIterable, Sendable {
    /// TestFlight's own store: the builds it offers, for a beta installed from it.
    case testFlight
    /// CotEditor's update channel, which the sandboxed app keeps in its container.
    case cotEditorChannel
    /// Open Screen Sharing's update track, which it keeps in its group container.
    case openScreenSharingChannel
    /// Clash Mi's Auto Update Channel, stored in its app group.
    case clashMiChannel

    /// Whether this read, turned away, can change what a row says about a copy on
    /// `releaseChannel` — as detected from the copy's own version, since the read
    /// that could have said otherwise was not taken. Decides whether the row's name
    /// line carries a mark.
    ///
    /// TestFlight: never — its row already says it cannot tell, with its own
    /// question mark. CotEditor: only a stable copy; a prerelease is recognized
    /// from its version, so the setting could not change the answer. Open Screen
    /// Sharing: only a stable copy too — every copy reads as stable from its
    /// bundle, so the setting is the only thing that could say nightly.
    /// Without access Clash Mi follows stable, even on an installed preview.
    public func mayAffect(releaseChannel: ReleaseChannel) -> Bool {
        switch self {
        case .testFlight: false
        case .cotEditorChannel: releaseChannel == .stable
        case .openScreenSharingChannel, .clashMiChannel: releaseChannel == .stable
        }
    }
}

/// The record of the apps a read that only Full Disk Access can reach turned away
/// this launch — which is what the menu's explanation names, so it never guesses
/// from a list of apps that might need it.
///
/// Two ways in. A read made for known apps asks ``mayRead(_:for:fullDiskAccess:)``,
/// which decides and records in one step (CotEditor's channel). TestFlight's store
/// does not: a round decides whether to read it before its scan knows which apps are
/// TestFlight betas (`RefreshIntent.readsTestFlight(fullDiskAccess:)`), and rescans
/// decide the same way, so only the full round records them, through
/// ``recordRefusal(_:for:)`` once its scan has. A beta installed between full rounds
/// is named after the next one.
///
/// Recording only: the explanation is shown when the menu opens
/// (`FullDiskAccessGuidance`), never from here — most of these reads happen in a
/// background check, and a dialog then would interrupt whatever the user is doing.
public final class FullDiskAccessNeeds: @unchecked Sendable {
    public static let shared = FullDiskAccessNeeds()

    private let lock = NSLock()
    private var refusedApps: [FullDiskAccessNeed: Set<String>] = [:]

    public init() {}

    /// Whether `need` may be read now for `apps` (bundle ids, or paths when there
    /// is none). Yes with Full Disk Access, or when its status cannot be read
    /// (`TCCPreflight.admitsOtherAppsData`); otherwise no, and the apps are
    /// remembered.
    public func mayRead(
        _ need: FullDiskAccessNeed, for apps: [String],
        fullDiskAccess: TCCAuthStatus = TCCPreflight.fullDiskAccessStatus()
    ) -> Bool {
        let admitted = TCCPreflight.admitsOtherAppsData(fullDiskAccess: fullDiskAccess)
        if !admitted { recordRefusal(need, for: apps) }
        return admitted
    }

    /// For a read decided before the apps it serves are known: a round decides
    /// whether to read TestFlight's store before its scan says which apps are
    /// TestFlight betas, so it records them once the scan has.
    public func recordRefusal(_ need: FullDiskAccessNeed, for apps: [String]) {
        guard !apps.isEmpty else { return }
        lock.withLock { refusedApps[need, default: []].formUnion(apps) }
    }

    /// Forget everything recorded for one read, because that read is no longer
    /// wanted — not because it succeeded.
    ///
    /// The record is per-launch and nothing else empties it, which is fine while a
    /// refusal means "we tried and were turned away": that stays true until the
    /// grant arrives, and the grant makes the whole record moot. A setting that
    /// switches a read OFF breaks that assumption — the entries describe attempts
    /// that will not be made again, and the menu's explanation is built from them,
    /// so it would go on asking for a permission that has stopped mattering
    /// (`TestFlightDetection`, #547).
    public func retire(_ need: FullDiskAccessNeed) {
        lock.withLock { refusedApps[need] = nil }
    }

    /// Everything turned away since launch, by read.
    public func refused() -> [FullDiskAccessNeed: Set<String>] {
        lock.withLock { refusedApps }
    }

    /// The rows to check again once Full Disk Access arrives while DuoUpdater runs:
    /// those whose name line carries the lock — a read was turned away for the app,
    /// and that read can change what the row says (`FullDiskAccessNeed.mayAffect`).
    /// Their verdict was computed without the read (CotEditor's against stable
    /// releases only), the lock is gone the moment the grant is seen, and nothing
    /// else revisits them before the next round: the channel-switch detector counts
    /// the first channel it can read as a first sighting, not a change. TestFlight
    /// rows are never among them (`mayAffect` is false for that read); they are
    /// answered from the store itself.
    public static func rowsToRecheckOnGrant(
        _ refused: [FullDiskAccessNeed: Set<String>], rows: [UpdateResult]
    ) -> [UpdateResult] {
        rows.filter { row in
            let key = row.app.bundleID ?? row.app.id
            return FullDiskAccessNeed.allCases.contains { need in
                refused[need]?.contains(key) == true
                    && need.mayAffect(releaseChannel: row.app.releaseChannel)
            }
        }
    }
}

/// When the menu explains Full Disk Access — the one permission macOS never asks
/// about on anyone's behalf.
///
/// At most twice. The second time only when an app that needs it has appeared
/// since the first: the first "Not Now" may have been a slip, but asking again
/// about the same apps is nagging. After the second, never again — the Diagnostics
/// row stays for anyone who changes their mind.
public enum FullDiskAccessGuidance {
    public static let maximumAsks = 2

    /// What has been asked so far, kept across launches.
    public struct State: Equatable, Sendable {
        public var timesAsked: Int
        /// The apps (bundle id, or path when there is none) named the last time.
        public var appsWhenLastAsked: Set<String>

        public init(timesAsked: Int = 0, appsWhenLastAsked: Set<String> = []) {
            self.timesAsked = timesAsked
            self.appsWhenLastAsked = appsWhenLastAsked
        }
    }

    /// Whether to explain it now, to someone looking at the menu, given the apps
    /// a read has turned away (`FullDiskAccessNeeds`).
    ///
    /// Not when it is granted, and not when the status cannot be read: that is no
    /// evidence it is missing, and the explanation would be a guess.
    public static func shouldAsk(
        fullDiskAccess: TCCAuthStatus, needing: Set<String>, state: State
    ) -> Bool {
        switch fullDiskAccess {
        case .granted, .unknown: return false
        case .denied, .notDetermined: break
        }
        guard !needing.isEmpty, state.timesAsked < maximumAsks else { return false }
        return state.timesAsked == 0 || !needing.isSubset(of: state.appsWhenLastAsked)
    }

    /// The state after asking about `needing`. Every showing counts, whichever
    /// button closed it: "Grant…" that never reaches the switch in System Settings
    /// is not a reason to ask forever.
    public static func recordingAsk(_ state: State, needing: Set<String>) -> State {
        State(timesAsked: state.timesAsked + 1, appsWhenLastAsked: needing)
    }
}
#endif
