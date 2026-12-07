import Foundation
import Testing
@testable import DuoUpdaterCore

struct CNOfficialAppRecipeTests {
    @Test func officialVersionsAndAssets() throws {
        // Trimmed official download responses from the supported release tracks.
        let douyin = #"<a href="https://www.douyin.com/download/pc/obj/douyin-pc-web/douyin-pc-client/7044145585217083655/releases/540056698/8.8.0/darwin-universal/douyin-v8.8.0-darwin-universal.dmg" class="RZuwF26I thTEP5oh ALink-a" download="douyin-v8.8.0-darwin-universal-wid-.dmg"><button>下载Mac客户端</button></a>"#
        let ding = "https://dtapp-pub.dingtalk.com/dingtalk-desktop/mac_dmg/Release/DingTalk_v9.0.10-Installer_60047162_arm64.dmg"
        let work = "https://dldir1.qq.com/foxmail/wecom-mac/updatebzl/WeCom_5.0.16.95149_Apple.dmg"
        let qq = #"{"macOS":{"version":"7.0.5 (Intel+Apple Silicon)","updateDate":"2026-12-02","downloadUrl":"https://qqdl.gtimg.cn/qqfile/QQNTV2/9.9.38/release/618e80d9/QQ_7.0.5_261202_01.dmg"}}"#
        let meeting = #"{"code":0,"info-list":[{"channel":"0300000000","platform":"mac_arm64","md5":"41413ccd4ad522415222033c11034d22","size":257138333,"url":"https://updatecdn.meeting.qq.com/cos/41413ccd4ad522415222033c11034d22/TencentMeeting_0300000000_3.49.4.405.publish.arm64.officialwebsite.dmg","version":"3.49.4.405","sub-date":"2026-12-04"}]}"#
        let jianying = #"{"lastest_url":"https://lf3-package.vlabstatic.com/obj/faceu-packages/Jianying_12_0_0-beta6_13660_jianyingpro_beta_creatortool_nosandbox.dmg","lastest_stable_url":"https://lf3-package.vlabstatic.com/obj/faceu-packages/Jianying_11_9_3_13630_jianyingpro_0_creatortool_nosandbox.dmg"}"#
        let fixtures: [(String, String, String, String)] = [
            ("com.bytedance.douyin.desktop", douyin, "8.8.0", "douyin-v8.8.0-darwin-universal.dmg"),
            ("com.alibaba.DingTalkMac", ding, "9.0.10", "DingTalk_v9.0.10-Installer_60047162_arm64.dmg"),
            ("com.tencent.WeWorkMac", work, "5.0.16", "WeCom_5.0.16.95149_Apple.dmg"),
            ("com.tencent.qq", qq, "7.0.5", "QQ_7.0.5_261202_01.dmg"),
            ("com.tencent.meeting", meeting, "3.49.4", "TencentMeeting_0300000000_3.49.4.405.publish.arm64.officialwebsite.dmg"),
            ("com.lemon.lvpro", jianying, "11.9.3", "Jianying_11_9_3_13630_jianyingpro_0_creatortool_nosandbox.dmg"),
        ]
        for (bundleID, body, version, filename) in fixtures {
            let probe = try #require(VendorProbeRegistry.recipes.first { $0.bundleID == bundleID && $0.channel == .stable })
            #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == version)
            guard case .bodyPattern(let pattern) = try #require(probe.install).urlSource else {
                Issue.record("Expected an asset on the same release response")
                continue
            }
            let asset = try #require(VendorProbeRecipe.extractVersion(from: body, pattern: pattern))
            #expect(URL(string: asset)?.lastPathComponent == filename)
        }
    }

    @Test func stableJianyingNotesUseTheStableField() throws {
        let feed = #"{"lastest_stable_update_content":"\n剪映专业版 11.9.3最新版来啦！\n- 修复了一些已知的体验问题，让剪辑更顺畅","lastest_update_content":"\n剪映专业版 12.0.0最新版来啦！\n- 修复了一些已知的体验问题，让剪辑更顺畅"}"#
        let recipe = try #require(com_lemon_lvpro.set.changelogs.first)
        let notes = try #require(ChangelogExtractor.extract(from: feed, using: recipe))
        #expect(notes.entries.map(\.version) == ["11.9.3"])
        #expect(notes.entries.first?.items == ["修复了一些已知的体验问题，让剪辑更顺畅"])
    }

    @Test func qqSigningResponseKeepsTheRequestedAsset() throws {
        let path = "https://qqdl.gtimg.cn/qqfile/QQNTV2/9.9.38/release/618e80d9/QQ_7.0.5_261202_01.dmg"
        let original = try #require(URL(string: path))
        // The live response adds sign and t to the requested URL. Values omitted.
        let reply = Data(#"{"retcode":0,"data":{"url":"\#(path)?sign=fixture&t=1"}}"#.utf8)
        let other = Data(#"{"retcode":0,"data":{"url":"\#(path.replacingOccurrences(of: "7.0.5", with: "7.0.3"))?sign=fixture&t=1"}}"#.utf8)
        #expect(try com_tencent_qq.signedAsset(from: reply, for: original).absoluteString
                == path + "?sign=fixture&t=1")
        #expect(throws: URLError.self) {
            try com_tencent_qq.signedAsset(from: other, for: original)
        }
    }

    @Test func qqHistoryAcceptsTimestampedAndNumberedOfficialEntries() throws {
        let feed = #"""
        [
          {"version":"Version7.0.1","date":"2026-09-02 11:00:25","feature":["本次更新：","- 修复了一些已知问题。"]},
          {"version":"Version6.9.20","date":"2023-10-11","feature":["1、修复了一些已知bug；"]}
        ]
        """#
        let recipe = try #require(com_tencent_qq.set.changelogs.first)
        let notes = try #require(ChangelogExtractor.extract(from: feed, using: recipe))
        #expect(notes.entries.map(\.version) == ["7.0.1", "6.9.20"])
        #expect(notes.entries.first?.date == "2026-09-02")
        #expect(notes.entries.last?.items == ["修复了一些已知bug；"])
    }

    @Test func tencentMeetingBoldOnlyNoteAppearsOnce() throws {
        let page = #"""
        <a id="Mac">macOS</a><div class="mt-tabs-panel is-active"><div class="mt-tabs-panel-inner"><div class="mt-version-detail-list"><div class="mt-version-detail"><div class="mt-version-detail__title">V3.46.0 版本更新<span class="mt-version-detail__release">发布于：<!-- -->2026-09-15</span></div><div class="mt-version-detail__features"><div class="mt-version-detail__feature none-title"><div class="mt-markdown"><ul><li><p><strong>修复部分已知问题并优化体验</strong>  </p></li></ul></div></div></div></div><div class="mt-tabs-panel"></div>
        """#
        let recipe = try #require(com_tencent_meeting.set.changelogs.first)
        let notes = try #require(ChangelogExtractor.extract(from: page, using: recipe))
        let entry = try #require(notes.entries.first)
        #expect(entry.version == "3.46.0")
        #expect(entry.items == ["修复部分已知问题并优化体验"])
    }

    @Test func dingTalkDoesNotOfferTheUniversalPackage() throws {
        // Its postinstall changes the Apple Silicon bundle's sealed Tblive resources.
        let location = "https://dtapp-pub.dingtalk.com/dingtalk-desktop/mac_dmg/Release/DingTalk_v9.0.10-Installer_60047162_universal.dmg"
        let probe = try #require(com_alibaba_DingTalkMac.set.probes.first)
        #expect(VendorProbeRecipe.extractVersion(from: location, pattern: probe.versionPattern) == nil)
    }

    @Test func dingTalkBlackboardResolvesTheVersionsOwnDocument() throws {
        let index = #"\\\"nodeId\\\":\\\"ZgpG2NdyVXrOE2Qmu5j9yMaO8MwvDqPk\\\",\\\"title\\\":\\\"\\u9489\\u94899.0.15\\u7248\\u672c\\u65b0\\u529f\\u80fd\\u4ecb\\u7ecd\\\",\\\"nodeId\\\":\\\"N7dx2rn0JbZ943aOubxQEGOdJMGjLRb3\\\",\\\"title\\\":\\\"\\u9489\\u94899.0.10\\u7248\\u672c\\u65b0\\u529f\\u80fd\\u4ecb\\u7ecd\\\""#
        let recipe = try #require(com_alibaba_DingTalkMac.set.changelogs.first)
        let pattern = try #require(recipe.indexLinkPattern)
        let page = ChangelogService.firstLink(
            in: index, pattern: pattern, base: recipe.source, version: "9.0.10")
        #expect(page?.lastPathComponent == "N7dx2rn0JbZ943aOubxQEGOdJMGjLRb3")
    }
}
