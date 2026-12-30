import Foundation

/// Persistent failures, such as a retired update feed, should not trigger
/// automatic retries (#264). They remain visible in the menu header and
/// can be retried manually, individually or from the failure details.
public enum CheckFailureRules {
    /// Only consecutive completed rounds count toward this threshold.
    public static let chronicThreshold = 3

    public static func isChronic(consecutiveFailures: Int) -> Bool {
        consecutiveFailures >= chronicThreshold
    }

    /// What produced a set of check results, for the one question the streak
    /// asks of it: does this count as a round?
    public enum CheckPass: Sendable, Equatable {
        /// A completed full refresh (`AppListModel.performRefresh`), of any intent.
        case round
        /// A re-check of rows that failed — the menu's Retry, or the automatic
        /// retry a scheduled round can earn (`automaticRetryTargets`).
        case retry
    }

    /// The streaks after `pass` produced `checked`.
    ///
    /// A round replaces the streaks outright: a row that failed gains one, and a
    /// row that did not fail — or is gone — drops out. A retry changes nothing.
    /// Counting a retry would turn one failed round into two and suppress
    /// the next scheduled retry too early.
    public static func streaks(
        _ previous: [String: Int], after pass: CheckPass, checked: [UpdateResult]
    ) -> [String: Int] {
        guard pass == .round else { return previous }
        var next: [String: Int] = [:]
        for result in checked {
            if case .error = result.status {
                next[result.id] = (previous[result.id] ?? 0) + 1
            }
        }
        return next
    }

    // MARK: - Naming the failed rows

    /// How many failed apps the popover's banner names before it counts the rest.
    public static let namedInBanner = 2

    /// The names the failed-check banner shows, in list order, and how many it
    /// leaves to "and N more" (#1622: "1 app could not be checked" said nothing
    /// about which app). Never "and 1 more": naming that one costs no more room
    /// than counting it.
    public static func bannerNames(_ names: [String], limit: Int = namedInBanner) -> (named: [String], more: Int) {
        guard names.count > limit + 1 else { return (names, 0) }
        return (Array(names.prefix(limit)), names.count - limit)
    }

    // MARK: - Automatic retry

    /// How long after a scheduled round ends its one automatic retry fires.
    ///
    /// Measured 2026-09-27 on one Mac checking every 5 minutes through a local
    /// proxy (issue #899). In 24 hours of the request ledger, ten rounds had five
    /// or more failed version-check requests (all but six of them timeouts). In
    /// nine the failures stopped 8–63 s before the round ended and every request
    /// after the last one succeeded; the tenth ended on a failure. The app's log,
    /// which reached back about five of those hours, shows 101 rows ending
    /// `.error` there, and 97 of them not failing again the next round. Nothing
    /// was measured between
    /// the end of a round and the next one, five minutes later, so this is not
    /// the shortest delay that works, only one past everything that was seen to
    /// work. It is also under half the shortest check interval (5 minutes), so
    /// the retry lands before the next round at every frequency.
    public static let automaticRetryDelay: Duration = .seconds(120)

    /// The rows a completed round's single automatic retry should re-check. Empty
    /// means no retry.
    ///
    /// Only a scheduled check earns an unattended retry. Take transient
    /// failures that remain below the threshold after counting this round.
    /// The caller checks ignore and rate-limit state again before sending.
    public static func automaticRetryTargets(
        afterRound checked: [UpdateResult], intent: RefreshIntent, streaks: [String: Int]
    ) -> Set<String> {
        guard intent == .scheduled else { return [] }
        return Set(checked.lazy.filter { result in
            guard case .error = result.status, result.failureIsTransient else { return false }
            return !isChronic(consecutiveFailures: streaks[result.id] ?? 0)
        }.map(\.id))
    }

    /// Whether a source's thrown error is one a retry a moment later routinely
    /// clears: the transport gave up (timeout, dropped or refused connection, no
    /// network) without the server saying anything about the request.
    ///
    /// Deliberately narrow. Everything else counts as not transient, including
    /// errors a source wrapped in its own type: a missed retry costs the row
    /// nothing it does not already have, while a wrong "transient" spends a
    /// request on an answer that will not change. Left out on purpose:
    /// `cannotFindHost` (also what a retired feed's domain answers forever), TLS
    /// failures (a certificate problem does not fix itself in two minutes), and
    /// `cancelled` (we cancelled it).
    public static func isTransientNetworkError(_ error: any Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }
}
