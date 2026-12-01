import Foundation
import Testing
@testable import DuoUpdaterCore

struct AlibabaCloudClientFeedTests {
    @Test func legacyAndProductionUseTheirOwnServerList() throws {
        let options = try JSONDecoder().decode(AlibabaCloudClientFeed.Options.self, from: Data(
            #"{"updater":{"updaterServer":"Shanghai"},"general":{"language":{"current":"en"}}}"#.utf8))
        let arch = Set([NSBundleExecutableArchitectureARM64])
        let old = AlibabaCloudClientFeed.resolve(version: "2.3.8", options: options, architectures: arch, country: "CN")
        let current = AlibabaCloudClientFeed.resolve(version: "2.3.10", options: options, architectures: arch, country: "CN")
        #expect(old?.headers == ["Referer": "cloud-assist/2.3.8"])
        for version in ["2.3.3", "2.3.6"] {
            #expect(AlibabaCloudClientFeed.resolve(version: version, options: options, architectures: arch, country: "CN")?.url == old?.url)
        }
        #expect(AlibabaCloudClientFeed.resolve(version: "2.3.2", options: options, architectures: arch, country: "CN") == nil)
        #expect(old?.url.host == "aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com")
        #expect(old?.url.path == "/client/beta/releases/darwin/arm64/en/latest-mac.yml")
        #expect(current?.url.host == old?.url.host)
        #expect(current?.url.path == "/client/releases/darwin/arm64/en/latest-mac.yml")
    }

    @Test func autoServerAndArchitectureBelongToTheInstalledBuild() throws {
        let options = try JSONDecoder().decode(AlibabaCloudClientFeed.Options.self, from: Data(
            #"{"updater":{"updaterServer":"(Auto)"}}"#.utf8))
        let arch = Set([NSBundleExecutableArchitectureX86_64])
        let old = AlibabaCloudClientFeed.resolve(version: "2.3.8", options: options, architectures: arch, country: "CN")
        let current = AlibabaCloudClientFeed.resolve(version: "2.3.10", options: options, architectures: arch, country: "CN")
        #expect(old?.url.host == "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com")
        #expect(current?.url.host == "aliyun-client-assist.oss-accelerate.aliyuncs.com")
        #expect(current?.url.path == "/client/releases/darwin/x64/cn/latest-mac.yml")
        #expect(AlibabaCloudClientFeed.resolve(version: "2.3.10", options: nil, architectures: [], country: "US") == nil)
        #expect(AlibabaCloudClientFeed.resolve(version: "2.3.10-beta", options: nil, architectures: arch, country: "US") == nil)
    }

}
