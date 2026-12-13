import Testing
@testable import DuoUpdaterCore

struct SurgeNativeUpgradeTests {
    @Test func helpRequiresTheExactCommand() {
        #expect(SurgeNativeUpgrade.supportsUpgrade("  unattended-upgrade - Perform an unattended Surge upgrade if available"))
        #expect(SurgeNativeUpgrade.supportsUpgrade("Control  reload, stop, unattended-upgrade\n"))
        #expect(!SurgeNativeUpgrade.supportsUpgrade("Control  reload, stop, check-unattended-upgrade"))
        #expect(!SurgeNativeUpgrade.supportsUpgrade("Control  reload, stop"))
    }

    @Test func vendorMayAdvanceDuringTheDownload() {
        #expect(!SurgeNativeUpgrade.reached("9999", target: "10000"))
        #expect(SurgeNativeUpgrade.reached("13080", target: "13080"))
        #expect(SurgeNativeUpgrade.reached("13090", target: "13080"))
        #expect(!SurgeNativeUpgrade.reached("unknown", target: "13080"))
    }

    @Test func runningBuildMustMatchEvenWhenMarketingVersionDidNotChange() {
        let status = "Surge 6.13.0 (13080)\nCore: 6013000\nController Protocol: 47"
        #expect(SurgeNativeUpgrade.reports("13080", status: status))
        #expect(!SurgeNativeUpgrade.reports("13070", status: status))
        #expect(!SurgeNativeUpgrade.reports("13080", status: "Surge 6.13.0 (13070)\nUpdate (13080)"))
        #expect(!SurgeNativeUpgrade.reports("13080", status: ""))
    }
}
