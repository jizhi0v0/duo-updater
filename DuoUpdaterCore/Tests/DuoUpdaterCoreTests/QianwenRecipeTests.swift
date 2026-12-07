import Testing
@testable import DuoUpdaterCore

struct QianwenRecipeTests {
    @Test func downloadCenterUsesTheMacBundleBuild() throws {
        let body = #"""
        <script>
        window.HTML_GLOBAL_CONFIG = {"download":{"windows":"https://qianwen-portal-cdn.tongyi.com/native/app/2.3.2/win32/x64/qwenclient_setup_2.3.2.2603032250.exe","mac":"https://qianwen-portal-cdn.tongyi.com/native/app/2.3.2/darwin/universal/qwenclient_setup_2.3.2.2603032246.dmg"}}
        </script>
        """#
        let probe = try #require(com_alibaba_tongyi.set.probes.first)
        let displayPattern = try #require(probe.displayVersionPattern)
        #expect(probe.versionIsBuild)
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "2.3.2.2603032246")
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: displayPattern) == "2.3.2")
        guard case .bodyPattern(let pattern) = try #require(probe.install).urlSource else {
            Issue.record("Expected the Mac URL from the download configuration")
            return
        }
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
                == "https://qianwen-portal-cdn.tongyi.com/native/app/2.3.2/darwin/universal/qwenclient_setup_2.3.2.2603032246.dmg")
    }
}
