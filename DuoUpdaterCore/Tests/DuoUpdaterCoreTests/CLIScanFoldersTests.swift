import Foundation
import Testing
@testable import DuoUpdaterCore

struct CLIScanFoldersTests {
    @Test func selectedFoldersFindOnlyRecognizedDirectChildren() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        let bin = root.appendingPathComponent("My Tools")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let tool = bin.appendingPathComponent("leaf")
        try Data("leaf 1.2.3\n".utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: bin)
        let scanner = LeafScanner(home: root, directories: [], quarantine: { _ in false }, target: { _ in nil })
        #expect(CLIScanFolders.$configuredFolders.withValue([root.path]) { scanner.scan().isEmpty })
        CLIScanFolders.$configuredFolders.withValue([alias.path, bin.path]) {
            #expect(scanner.scan().map(\.path) == [tool.path])
        }
        try Data("other program".utf8).write(to: tool)
        #expect(CLIScanFolders.$configuredFolders.withValue([bin.path]) { scanner.scan().isEmpty })
    }
}
