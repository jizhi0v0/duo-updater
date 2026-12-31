import Foundation
import Testing
@testable import DuoUpdaterCore

struct AliyunPluginTests {
    @Test func stableRemoteRowsOnly() {
        let name = "aliyun-cli-example"
        func read(_ table: String) -> String? {
            AliyunPluginAdapter.latest(table, key: name, installed: "0.9.1")
        }
        let row = "\(name)   0.9.2   No   Installed    0.9.1    Example plugin"
        #expect(read("Name   Latest Version Preview Status Local Version Description\n" + row) == "0.9.2")
        #expect(read(row + "\n" + row) == nil)
        #expect(read(row.replacingOccurrences(of: "No", with: "Yes")) == nil)
        #expect(read(row.replacingOccurrences(of: "0.9.2", with: "0.9.2-rc1")) == nil)
        #expect(read(row.replacingOccurrences(of: "0.9.1", with: "0.9.0")) == nil)
        #expect(read(row.replacingOccurrences(of: name, with: name + "-extra")) == nil)
        #expect(read("\(name) 0.9.2 No Not installed - Example") == nil)
        #expect(read("") == nil)
    }

    @Test func upgradeAlwaysNamesOnePlugin() throws {
        let adapter = AliyunPluginAdapter(home: URL(fileURLWithPath: "/fixture"))
        let root = ManagedRoot(manager: AliyunPluginAdapter.id, path: "/fixture",
                               binary: .init(path: "/fixture/aliyun", version: "3.7.7", trust: .homebrewKeg))
        func arguments(_ key: String) -> [String]? {
            let item = ManagedItem(descriptor: adapter.descriptor, root: root.path, key: key, name: key,
                                   installPath: "/fixture/plugin", shape: .package, installed: "1.0.0")
            return adapter.upgrade(item, root: root)?.command.arguments
        }
        let name = "aliyun-cli-example-2"
        #expect(arguments(name) == ["plugin", "update", "--name", name])
        for invalid in ["", "--enable-pre", "aliyun-cli-", "aliyun-cli-../other", name + " --enable-pre", name + "\n"] {
            #expect(arguments(invalid) == nil)
        }
    }
}
