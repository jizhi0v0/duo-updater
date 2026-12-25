import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct NestedAppScanTests {
    @Test(arguments: [
        "Contents/SogouTaskManager.app", "Contents/MacOS/WeTypeSettings.app",
        "Contents/Applications/DoubaoImeSettings.app", "Contents/Helpers/QianwenIMEService.app",
        "Contents/Resources/Other/Worker.app", "Contents/Resources/Foo.xpc/Worker.app",
        "Contents/Frameworks/Worker.app", "Contents/Library/LoginItems/Worker.app",
        "Contents/PlugIns/Foo.appex/Worker.app", "Contents/Plugins/Foo.framework/Worker.app",
        "Contents/frameworks/Worker.app", "Contents/Library/loginitems/Worker.app",
        "Contents/Resources/Foo.XPC/Worker.app", "Contents/Helpers/Worker.APP",
    ])
    func matchesTheGuardsDirectoryScope(path: String) throws {
        let app = TestScratch.directory("inventory").appendingPathExtension("app")
        let worker = app.appendingPathComponent(path)
        let fm = FileManager.default
        try fm.createDirectory(at: worker, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: app) }
        let scan = ArtifactInspection.scanNestedApps(in: app)
        let name = NestedAppGuard.nestedAppName(
            executablePath: worker.appendingPathComponent("Contents/MacOS/Worker").path,
            insideBundle: app.path + "/")
        #expect(scan.complete)
        #expect(scan.candidates == (name == nil ? 0 : 1))
    }

    @Test func countsOutermostDirectoriesAndReportsTruncation() throws {
        let root = TestScratch.directory("inventory")
        let app = root.appendingPathComponent("Product.app")
        let fm = FileManager.default
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for path in ["Contents/Helpers/First.app/Inside.app", "Contents/Resources/Other/Second.app"] {
            try fm.createDirectory(at: app.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data().write(to: app.appendingPathComponent("File.app"))
        let external = root.appendingPathComponent("Elsewhere")
        try fm.createDirectory(at: external.appendingPathComponent("Outside.app"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: app.appendingPathComponent("Link.app"), withDestinationURL: external)
        try fm.createSymbolicLink(at: app.appendingPathComponent("Link"), withDestinationURL: external)
        let scan = ArtifactInspection.scanNestedApps(in: app)
        #expect(scan.candidates == 2)
        #expect(scan.complete)
        #expect(!ArtifactInspection.scanNestedApps(in: app, entryLimit: 1).complete)
        #expect(!ArtifactInspection.scanNestedApps(in: app.appendingPathComponent("Link")).complete)
    }
}
