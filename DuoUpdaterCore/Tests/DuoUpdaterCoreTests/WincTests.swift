import Testing
import DuoUpdaterCore

struct WincTests {
    @Test func installedFeedSelectsNotes() throws {
        let id = "com.deeix.winc"
        for arch in ["arm64", "x86_64"] {
            for nightly in [false, true] {
                let path = nightly ? "nightly/" : ""
                let channel = ReleaseChannel.detect(
                    name: "winc", bundleID: id, keystoneChannel: nil,
                    version: nightly ? "0.3.1031-nightly.2" : "0.3.978",
                    sparkleFeedURL: "https://winc.si/releases/\(path)appcast-macos-\(arch).xml")
                #expect(channel == (nightly ? .nightly : .stable))
                let recipe = ChangelogRecipeRegistry.recipe(forBundleID: id, channel: channel)
                #expect((recipe == nil) == nightly)
            }
        }
    }
}
