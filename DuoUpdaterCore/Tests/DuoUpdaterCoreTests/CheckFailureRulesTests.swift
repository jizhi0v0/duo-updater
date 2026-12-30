import Testing
@testable import DuoUpdaterCore

/// Streaks control automatic retry eligibility independently of the displayed error.
@Suite("CheckFailureRules")
struct CheckFailureRulesTests {

    /// The boundary is the whole content of this guard: one round short of the
    /// threshold is not chronic yet, exactly at it is. Delete the `>=` in favor
    /// of `>` and this goes red at the threshold; delete it in favor of `<` (or
    /// hardcode `true`/`false`) and one side or the other goes red.
    @Test("chronic starts exactly at the threshold, not one round early or late")
    func boundary() {
        #expect(CheckFailureRules.isChronic(consecutiveFailures: 0) == false)
        #expect(CheckFailureRules.isChronic(
            consecutiveFailures: CheckFailureRules.chronicThreshold - 1) == false)
        #expect(CheckFailureRules.isChronic(
            consecutiveFailures: CheckFailureRules.chronicThreshold) == true)
        #expect(CheckFailureRules.isChronic(
            consecutiveFailures: CheckFailureRules.chronicThreshold + 10) == true)
    }

    /// Up to one past the limit every name is shown ("and 1 more" would take the
    /// room the name would); beyond it, the first `limit` in list order and a count.
    @Test("the banner names the first apps and counts the rest, never \"and 1 more\"")
    func bannerNames() {
        #expect(CheckFailureRules.bannerNames([]) == ([], 0))
        #expect(CheckFailureRules.bannerNames(["Zed"]) == (["Zed"], 0))
        #expect(CheckFailureRules.bannerNames(["Zed", "VLC", "Warp"], limit: 2) == (["Zed", "VLC", "Warp"], 0))
        #expect(CheckFailureRules.bannerNames(["Zed", "VLC", "Warp", "UTM"], limit: 2) == (["Zed", "VLC"], 2))
        #expect(CheckFailureRules.bannerNames(["a", "b", "c", "d", "e"], limit: 1) == (["a"], 4))
    }
}
