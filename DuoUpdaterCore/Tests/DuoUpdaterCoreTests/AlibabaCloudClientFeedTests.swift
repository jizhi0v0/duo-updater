import Foundation
import Testing
@testable import DuoUpdaterCore

struct AlibabaCloudClientFeedTests {
    @Test func legacyAndProductionUseTheirOwnServerList() throws {
        let options = AlibabaCloudClientFeed.Options(server: "Shanghai", language: "en")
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
        let options = AlibabaCloudClientFeed.Options(server: "(Auto)", language: nil)
        let arch = Set([NSBundleExecutableArchitectureX86_64])
        let old = AlibabaCloudClientFeed.resolve(version: "2.3.8", options: options, architectures: arch, country: "CN")
        let current = AlibabaCloudClientFeed.resolve(version: "2.3.10", options: options, architectures: arch, country: "CN")
        #expect(old?.url.host == "aliyun-client-assist-cn-beijing.oss-cn-beijing.aliyuncs.com")
        #expect(current?.url.host == "aliyun-client-assist.oss-accelerate.aliyuncs.com")
        #expect(current?.url.path == "/client/releases/darwin/x64/cn/latest-mac.yml")
        #expect(AlibabaCloudClientFeed.resolve(version: "2.3.10", options: nil, architectures: [], country: "US") == nil)
        #expect(AlibabaCloudClientFeed.resolve(version: "2.3.10-beta", options: nil, architectures: arch, country: "US") == nil)
    }
    @Test func invalidSettingsUseTheClientsInitialRegionAndLanguage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("options.json")
        let fields = #""updater":{"updaterServer":"Beijing"},"general":{"language":{"current":"en"}}"#
        let valid = #"{"hotkeys":{"startup":{},"a":false,"b":null,"c":0,"d":""},\#(fields)}"#
        try Data(valid.utf8).write(to: url)
        #expect(AlibabaCloudClientFeed.Options.read(from: url)?.server == "Beijing")
        let invalid = [
            String(valid.dropLast()), "{\(fields)}", valid + String(repeating: " ", count: 1024 * 1024),
            #"{"hotkeys":{"startup":"Command+,"},\#(fields)}"#,
            #"{"hotkeys":{"startup":true},\#(fields)}"#,
            #"{"hotkeys":{"startup":1},\#(fields)}"#,
        ]
        for body in invalid {
            try Data(body.utf8).write(to: url)
            let settings = AlibabaCloudClientFeed.Options.read(from: url)
            #expect(settings == nil)
            let route = AlibabaCloudClientFeed.resolve(version: "2.3.8", options: settings,
                architectures: [NSBundleExecutableArchitectureARM64], country: "CN")
            #expect(route?.url.host == "aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com")
            #expect(route?.url.path == "/client/beta/releases/darwin/arm64/cn/latest-mac.yml")
        }
        #expect(AlibabaCloudClientFeed.Options.read(from: dir) == nil)
    }

}
