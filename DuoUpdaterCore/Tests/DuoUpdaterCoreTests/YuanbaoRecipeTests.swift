import Foundation
import Testing
@testable import DuoUpdaterCore

struct YuanbaoRecipeTests {
    @Test func officialMacDownloadUsesTheBundleMarketingVersion() throws {
        // The public download response also advertises a different Windows build.
        let body = #"""
        {"pcDownloadUrl":{
            "browserPlugin":"https://hy-openapi-pulbic.hunyuan.tencent.com/app/plugin/%E5%85%83%E5%AE%9D%E6%8F%92%E4%BB%B6.zip",
            "mac":"https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/51d9ac5d9ce57067ce614583b2f22eaa/yuanbao_2.96.0.604_universal.dmg",
            "windows":"https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/cce12553d50c571b1d9f8d0c8132e0ee/yuanbao_2.96.0.603_x64.exe"
        }}
        """#
        let probe = try #require(com_tencent_yuanbao.set.probes.first)
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "2.96.0")
        guard case .bodyPattern(let pattern) = try #require(probe.install).urlSource else {
            Issue.record("Expected the DMG URL from the same response")
            return
        }
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: pattern)
                == "https://cdn-hybrid-prod.hunyuan.tencent.com/Desktop/official/51d9ac5d9ce57067ce614583b2f22eaa/yuanbao_2.96.0.604_universal.dmg")
    }
}
