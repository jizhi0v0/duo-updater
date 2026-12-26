import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CNCloudInputRecipeTests {
    @Test func pan123RequiresTheMacArmPackage() async throws {
        let recipe = try #require(com_mac123_mfy.set.probes.first)
        let arm = "https://app.123pan.com/pc-pro/darwin/arm64/332/123pan-3.3.2-arm64.dmg"
        let intel = "https://app.123pan.com/pc-pro/darwin/amd64/331/123pan-3.3.1-x64.dmg"
        let body = #"{"amd":"\#(intel)","arm":"\#(arm)"}"#
        #expect(recipe.requestHeaders["platform"] == "web")
        let server = try RecipeVerificationTests.StubServer(body: body)
        defer { server.stop() }
        let probe = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(probe.remote)
        #expect(remote.shortVersion == "3.3.2")
        #expect(remote.downloadURL?.absoluteString == arm)
        #expect(VendorProbeRecipe.extractVersion(
            from: body.replacingOccurrences(of: arm, with: intel), pattern: recipe.versionPattern) == nil)
        try await checkPackage(remote, recipe.bundleID, current: "3.3.2", previous: "3.3.1")
    }

    @Test func cloud189KeepsTheMacNotesTogether() throws {
        let windows = #"{"clientType":"TELEPC","clientVersion":"7.2.4","upgradeTip":"Windows"}"#
        let mac = #"{"clientType":"TELEMAC","clientVersion":"1.1.0","upgradeTip":"新增家庭共享\n拖拽文件上传"}"#
        let probe = try #require(cloud189.set.probes.first)
        let notes = try #require(cloud189.set.changelogs.first)
        #expect(VendorProbeRecipe.extractVersion(from: windows + mac, pattern: probe.versionPattern) == "1.1.0")
        let log = try #require(ChangelogService.parse(notes, body: windows + mac))
        #expect(log.entries.map(\.version) == ["1.1.0"])
        #expect(log.entries.first?.items == ["新增家庭共享", "拖拽文件上传"])
        #expect(ChangelogService.parse(notes, body: #"{"clientType":"TELEMAC","clientVersion":"1.1.1"}"# + windows) == nil)
    }

    @Test func baiduReadsTheFullInputMethodBuild() throws {
        let recipe = try #require(com_baidu_inputmethod_BaiduIM.set.probes.first)
        let url = "https://imeres.baidu.com/mac/baiduinput_mac_v6.0.3.66_1000e.dmg"
        let signed = "https://imeresvrf.baidu.com/mac/baiduinput_mac_v6.0.3.66_1000e.dmg?auth_key=123-0-0-abc"
        #expect(recipe.versionIsBuild)
        #expect(VendorProbeRecipe.extractVersion(from: signed, pattern: recipe.versionPattern) == "6.0.3.66")
        for decoy in [
            signed.replacingOccurrences(of: "imeresvrf.", with: "other."),
            signed.replacingOccurrences(of: "/mac/", with: "/win/"),
            signed.replacingOccurrences(of: "6.0.3.66", with: "6.0.3"),
            signed.replacingOccurrences(of: ".dmg?", with: ".dmg.zip?"),
            signed + "&version=9.9.9.9",
        ] {
            #expect(VendorProbeRecipe.extractVersion(from: decoy, pattern: recipe.versionPattern) == nil)
        }
        #expect(VendorProbeRecipe.extractVersion(from: url, pattern: recipe.versionPattern) == "6.0.3.66")
    }

    @Test func iflytekRequiresAnAvailablePublicMacRelease() async throws {
        let recipe = try #require(com_iflytek_inputmethod_iFlytekIME.set.probes.first)
        let mac = #"{"operatingSystem":"macos","distribution":"default","architecture":"default","channel":"default","version":"1.1.1012","downloadUrl":"https://example.invalid/installer.zip","available":true}"#
        let other = mac.replacingOccurrences(of: "1.1.1012", with: "9.0.0")
        var decoys = [other.replacingOccurrences(of: "true", with: "false"),
                      other.replacingOccurrences(of: "macos", with: "ios")]
        for field in ["distribution", "architecture", "channel"] {
            decoys.append(other.replacingOccurrences(of: #""\#(field)":"default""#, with: #""\#(field)":"other""#))
        }
        let rejected = decoys.joined(separator: ",")
        #expect(VendorProbeRecipe.extractVersion(from: rejected, pattern: recipe.versionPattern) == nil)

        // A download URL without a published digest is not an installer handoff.
        let server = try RecipeVerificationTests.StubServer(body: #"{"data":[\#(rejected),\#(mac)]}"#)
        defer { server.stop() }
        let probe = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(probe.remote)
        #expect(remote.shortVersion == "1.1.1012")
        #expect(remote.downloadURL?.absoluteString == "https://srf.xunfei.cn/")
        #expect(remote.pageURL == remote.downloadURL)
        #expect(remote.requiresManualInstaller)
        #expect(remote.vendorInstallerApp == nil && remote.vendorInstallerKind == nil)
    }

    @Test func visitorUsesTheTopLevelVersionAndAllChanges() throws {
        let probe = try #require(com_oray_pgy_visitorent.set.probes.first)
        let notes = try #require(com_oray_pgy_visitorent.set.changelogs.first)
        let stable = #"{"versionno":"6.15.8","memo":"1、 支持 AI访问加速\r\n2、 登录流程优化","versiontype":"stable","updatedate":"2026-08-18 00:00:00"}"#
        #expect(VendorProbeRecipe.extractVersion(from: stable, pattern: probe.versionPattern) == "6.15.8")
        let log = try #require(ChangelogService.parse(notes, body: stable))
        #expect(log.entries.first?.version == "6.15.8")
        #expect(log.entries.first?.items == ["1、 支持 AI访问加速", "2、 登录流程优化"])
        let beta = stable.replacingOccurrences(of: "stable", with: "develop")
        #expect(VendorProbeRecipe.extractVersion(from: beta, pattern: probe.versionPattern) == nil)
        #expect(ChangelogService.parse(notes, body: beta) == nil)
        let betaNotes = try #require(com_oray_pgy_visitorent.set.changelogs.first { $0.channel == .beta })
        #expect(ChangelogService.parse(betaNotes, body: beta)?.entries.first?.version == "6.15.8")
    }

    @Test func visitorChecksTheInstalledTrackBeforeSelectingAnEndpoint() throws {
        let bundle = try DigestOnlyInstallTests.scratch("visitor-channel")
        defer { try? FileManager.default.removeItem(at: bundle) }
        let resources = bundle.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let config = resources.appendingPathComponent("config.txt")
        func channel() -> ReleaseChannel? {
            ChannelBinding.resolve(bundleID: com_oray_pgy_visitorent.bundleID, bundleURL: bundle)?.channel
        }
        #expect(channel() == .undetermined)
        try Data("is_beta=false\ndisplay_version=6.15.8".utf8).write(to: config)
        #expect(channel() == .stable)
        try Data("is_beta=true\ndisplay_version=6.17.1".utf8).write(to: config)
        #expect(channel() == .beta)
        try Data("is_beta=true\nis_beta=false".utf8).write(to: config)
        #expect(channel() == .undetermined)
    }

    private func checkPackage(_ remote: RemoteVersion, _ id: String, current: String, previous: String) async throws {
        let dir = try DigestOnlyInstallTests.scratch("cn-desktop")
        defer { try? FileManager.default.removeItem(at: dir) }
        let latest = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Current.app"), bundleID: id,
            version: current, build: current, signing: .sealed(identifier: nil))
        let old = try await DigestOnlyInstallTests.makeApp(
            at: dir.appendingPathComponent("Previous.app"), bundleID: id,
            version: previous, build: previous, signing: .sealed(identifier: nil))
        try VendorInstaller.verifyOfferedPackageVersion(app: latest, remote: remote, expectedBundleID: id)
        do {
            try VendorInstaller.verifyOfferedPackageVersion(app: old, remote: remote, expectedBundleID: id)
            Issue.record("Accepted an older release of \(id)")
        } catch VendorInstaller.InstallError.packageVersionMismatch(let expected, let downloaded) {
            #expect(expected.marketing == current)
            #expect(downloaded.marketing == previous)
        }
    }
}
