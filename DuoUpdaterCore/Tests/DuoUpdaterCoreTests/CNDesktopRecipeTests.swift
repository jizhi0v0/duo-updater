import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CNDesktopRecipeTests {
    @Test func yuqueReadsOnlyTheCurrentMacBuildAndUsesItsShortVersion() async throws {
        let stable = "%22macDownLoadURL%22%3A%22https%3A%2F%2Fapp.nlark.com%2Fyuque-desktop%2F4.2.1.1333%2FBJ573111a41a6d47e0a380a8cac832ae49%2FYuque-4.2.1.1333.dmg%22"
        let legacy = stable.replacingOccurrences(of: "macDownLoadURL", with: "macLowDownLoadURL")
            .replacingOccurrences(of: "4.2.1.1333", with: "3.4.7.1215")
        let recipe = try #require(com_yuque_app.set.probes.first)
        let server = try RecipeVerificationTests.StubServer(body: legacy + "%2C" + stable)
        defer { server.stop() }
        let result = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(result.remote)
        #expect(remote.shortVersion == "4.2.1")
        #expect(remote.downloadURL?.absoluteString ==
            "https://app.nlark.com/yuque-desktop/4.2.1.1333/BJ573111a41a6d47e0a380a8cac832ae49/Yuque-4.2.1.1333.dmg")
        try await checkPackage(remote, recipe.bundleID, current: "4.2.1", previous: "4.1.7")
        let current = stable.replacingOccurrences(of: "4.2.1.1333", with: "4.2.7")
        let modern = try RecipeVerificationTests.StubServer(body: legacy + "%2C" + current)
        defer { modern.stop() }
        let latest = await VendorProbeSource().probeOutcome(recipe.with(url: modern.url))
        #expect(latest.remote?.shortVersion == "4.2.7")
        #expect(latest.remote?.downloadURL?.absoluteString ==
            "https://app.nlark.com/yuque-desktop/4.2.7/BJ573111a41a6d47e0a380a8cac832ae49/Yuque-4.2.7.dmg")
        let repack = stable.replacingOccurrences(of: "Yuque-4.2.1.1333", with: "Yuque-4.2.1.1334")
        let revised = try RecipeVerificationTests.StubServer(body: repack)
        defer { revised.stop() }
        let next = await VendorProbeSource().probeOutcome(recipe.with(url: revised.url))
        #expect(next.remote?.shortVersion == "4.2.1")
        #expect(next.remote?.downloadURL?.absoluteString ==
            "https://app.nlark.com/yuque-desktop/4.2.1.1333/BJ573111a41a6d47e0a380a8cac832ae49/Yuque-4.2.1.1334.dmg")
        let mismatched = stable.replacingOccurrences(of: "Yuque-4.2.1.1333", with: "Yuque-4.1.7.1320")
        #expect(VendorProbeRecipe.extractVersion(from: legacy + mismatched, pattern: recipe.versionPattern) == nil)
    }

    @Test func mobileCloudSelectsOnlyTheAppleSiliconLink() async throws {
        let recipe = try #require(com_cmic_mcloudformacosv2.set.probes.first)
        let arm = "https://yun.mcloud.139.com/mCloudPc/macV433/mCloud-4.3.3-001-arm.dmg"
        let intel = "https://yun.mcloud.139.com/mCloudPc/macV432/mCloud-4.3.2-001-intel.dmg"
        let response = #"{"adLink":"{name:\"Intel 芯片版\",link:\"\#(intel)\"},{name:\"Apple 芯片版\",link:\"\#(arm)\"}"}"#
        let result = try TraeProbeRecipeTests.read(recipe, response)
        #expect(result.version == "4.3.3")
        #expect(result.url == arm)
        #expect(try TraeProbeRecipeTests.read(recipe, intel).url == nil)
        let server = try RecipeVerificationTests.StubServer(body: response)
        defer { server.stop() }
        let probe = await VendorProbeSource().probeOutcome(recipe.with(url: server.url))
        let remote = try #require(probe.remote)
        try await checkPackage(remote, recipe.bundleID, current: "4.3.3", previous: "4.3.2")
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

    @Test func yinxiangSeparatesTheMacReleaseSections() throws {
        let recipe = try #require(com_yinxiang_mac.set.changelogs.first)
        let notes = """
            <h3>Version 9.8.8</h3>
            <h4>【会议录音全新上线】</h4>
            <ul><li>边录边转写，会议内容实时查看</li></ul>
            <h3>Version 9.8.7</h3>
            <h4>一、AI助理全新升级：</h4>
            <ul><li>可以同时进行</li></ul></body>
            """
        let log = try #require(ChangelogService.parse(recipe, body: notes))
        #expect(log.entries.map(\.version) == ["9.8.8", "9.8.7"])
        #expect(log.entries.first?.content.first == .heading("【会议录音全新上线】"))
        #expect(log.entries.first?.items == ["边录边转写，会议内容实时查看"])
    }
}
