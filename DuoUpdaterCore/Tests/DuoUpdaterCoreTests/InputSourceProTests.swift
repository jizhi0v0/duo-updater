import Foundation
import Testing
@testable import DuoUpdaterCore

struct InputSourceProTests {
    @Test func initialTrackFollowsTheBundleUntilTheUserChooses() {
        for build: String? in [nil, "stable", "beta"] {
            for choice: Bool? in [nil, false, true] {
                var strings = ["CFBundleIdentifier": "com.runjuu.Input-Source-Pro"]
                strings["ISPReleaseChannel"] = build
                let resolution = com_runjuu_Input_Source_Pro.resolve(bundleStrings: strings, preference: choice)
                let beta = build != nil && (choice == true || (choice == nil && build == "beta"))
                #expect(resolution.channel == (beta ? .beta : .stable))
                #expect(resolution.feedOverride?.absoluteString == (beta
                    ? "https://inputsource.pro/beta/appcast.xml"
                    : "https://inputsource.pro/stable/appcast.xml"))
            }
        }
    }

    @Test func watcherDistinguishesOptingOutFromAnUnsetPreference() {
        let fingerprints = [nil, false, true].map { preference in
            ChannelSwitchDetector.fingerprint(of: com_runjuu_Input_Source_Pro.resolve(
                bundleStrings: [:], preference: preference))
        }
        #expect(Set(fingerprints).count == 3)
    }
}
