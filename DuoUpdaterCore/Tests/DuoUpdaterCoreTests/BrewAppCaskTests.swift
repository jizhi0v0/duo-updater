import Testing
import Foundation
@testable import DuoUpdaterCore

/// An official cask whose apps have rows is a package row only while none of
/// those rows found an update source (`BrewAppCask.unclaimed`).
@Suite struct BrewAppCaskTests {
    let elements = "/Applications/Karabiner-Elements.app"
    let viewer = "/Applications/Karabiner-EventViewer.app"

    var cask: BrewAppCask {
        BrewAppCask(
            row: BrewInstalledFormula(
                name: "karabiner-elements", installedVersion: "16.3.0", availableVersion: nil, kind: .cask),
            appPaths: [elements, viewer])
    }

    func row(_ path: String, source: String? = nil, status: UpdateStatus = .unknown, version: String = "16.3.0") -> UpdateResult {
        let app = InstalledApp(
            name: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
            bundleID: "org.pqrs.\(path.count)", shortVersion: version, buildVersion: version,
            path: URL(fileURLWithPath: path), isMASApp: false, sparkleFeedURL: nil)
        let remote = source.map {
            RemoteVersion(shortVersion: "16.3.0", version: nil, downloadURL: nil, sourceName: $0)
        }
        return UpdateResult(app: app, remote: remote, status: status)
    }

    func unclaimed(_ rows: [UpdateResult], checked: Bool = true, ignoring: String? = nil) -> Set<String> {
        BrewAppCask.unclaimed([cask], rows: rows, checked: checked) { $0.path.path == ignoring }
    }

    @Test func listedWhenEveryAppFoundNoSource() {
        #expect(unclaimed([row(elements), row(viewer)]) == ["karabiner-elements"])
    }

    /// Before a round answers, every row is an unchecked `.unknown`.
    @Test func notBeforeACheckHasAnswered() {
        #expect(unclaimed([row(elements), row(viewer)], checked: false).isEmpty)
    }

    /// Mutation: require only one app to be sourceless → a Sparkle-updated app's
    /// stale cask joins Upgrade All and brew reinstalls over it.
    @Test func notWhenAnyAppHasItsOwnRoute() {
        #expect(unclaimed([row(elements), row(viewer, source: "Sparkle", status: .upToDate)]).isEmpty)
        #expect(unclaimed([row(elements, source: "Homebrew", status: .upToDate), row(viewer)]).isEmpty)
    }

    /// A source that applied and failed is a route, retried by the next round.
    @Test func notWhenACheckFailed() {
        #expect(unclaimed([row(elements, status: .error("timed out")), row(viewer)]).isEmpty)
    }

    /// Mutation: drop the record check → an app its own updater moved past the
    /// Caskroom record (which the receipt match declines, so it has no source)
    /// lists the cask, and Upgrade All reinstalls an older release under sudo.
    @Test func notWhenAnAppMovedPastTheRecord() {
        #expect(unclaimed([row(elements, version: "16.5.0"), row(viewer)]).isEmpty)
    }

    @Test func recordIsCutLikeTheReceiptMatch() {
        let app = row(elements).app
        #expect(BrewAppCask.isAtRecord(app, "16.3.0,abc123"))
        #expect(!BrewAppCask.isAtRecord(app, "16.4.0"))
    }

    /// The comparison a brew run makes against the disk. (Its two call sites in
    /// `AppListModel` are not in this target.)
    @Test func brewRunReadsTheDiskNotTheScan() {
        #expect(BrewAppCask.onDiskAtRecord(cask) { _ in "16.3.0" })
        #expect(!BrewAppCask.onDiskAtRecord(cask) { $0 == elements ? "16.5.0" : "16.3.0" })
        #expect(!BrewAppCask.onDiskAtRecord(cask) { $0 == viewer ? nil : "16.3.0" })
    }

    /// The disk read trims as the scan does: a version with a trailing newline
    /// would otherwise refuse every upgrade, and checking again never clears it.
    @Test func diskReadTrimsLikeTheScan() throws {
        let app = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("brew-app-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "16.3.0\n"], format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(BrewAppCask.bundleShortVersion(app.path) == "16.3.0")
    }

    @Test func notWhenAnAppHasNoRow() {
        #expect(unclaimed([row(elements)]).isEmpty)
    }

    @Test func notWhenThePersonIgnoredAnApp() {
        #expect(unclaimed([row(elements), row(viewer)], ignoring: viewer).isEmpty)
    }

    @Test func replacedFluentReaderWaitsForItsOwnCheckBeforePackageFallback() {
        let path = "/Applications/Fluent Reader.app"
        let cask = BrewAppCask(
            row: BrewInstalledFormula(name: "fluent-reader", installedVersion: "1.3.1",
                                      availableVersion: "1.3.2", kind: .cask), appPaths: [path])
        let app = InstalledApp(
            name: "Fluent Reader", bundleID: me_hyliu_fluentreader.bundleID, shortVersion: "1.3.1",
            buildVersion: nil, path: URL(fileURLWithPath: path), isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "1.3.2", version: nil, downloadURL: nil, sourceName: "Homebrew")
        let previous = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "1.3.2"))
        let checked = row(path, version: "1.3.1")
        var pending = previous
        for _ in 0..<2 {
            pending = pending.carriedForward(
                onto: checked.app, remote: pending.remote, status: pending.status, proven: nil)
            #expect(BrewAppCask.unclaimed([cask], rows: [pending], checked: true) { _ in false }.isEmpty)
        }
        #expect(BrewAppCask.unclaimed([cask], rows: [checked], checked: true) { _ in false } == ["fluent-reader"])
    }

    @Test(arguments: [true, false])
    func storeOwnershipExcludesASameVersionReceipt(testFlight: Bool) {
        let app = InstalledApp(
            name: "Viewer", bundleID: "org.pqrs.viewer", shortVersion: "16.3.0", buildVersion: "16.3.0",
            path: URL(fileURLWithPath: viewer), isMASApp: !testFlight, isTestFlightApp: testFlight, sparkleFeedURL: nil)
        let pending = UpdateResult(app: app, remote: nil, status: .unknown)
        #expect(unclaimed([row(elements), pending]).isEmpty)
    }

    @Test(arguments: [true, false])
    func nipaPlayClassicOnlyUsesTheAppRoute(scanned: Bool) {
        let token = "nipaplay-reload"
        let app = BrewFormulaService.CaskFacts(
            installsAnApp: scanned, appPaths: scanned ? ["/Applications/NipaPlay.app"] : [], needsSudo: false)
        func info(_ owner: String) -> BrewFormulaService.InstalledInfo? {
            BrewFormulaService.InstalledInfo(Data("""
            {"casks":[{"token":"nipaplay-reload","tap":"\(owner)/nipaplay-reload","installed":"1.11.12"}]}
            """.utf8))
        }
        let facts = [token: app]
        let vendor = info("aimessoft")
        #expect(BrewFormulaService.appLessCasks(installedInfo: vendor, facts: facts).isEmpty)
        #expect(BrewFormulaService.appCasks(installedInfo: vendor, facts: facts).isEmpty)
        #expect(BrewFormulaService.appLessCasks(installedInfo: info("other"), facts: facts).first?.name
            == "other/nipaplay-reload/nipaplay-reload")
        let official = BrewFormulaService.InstalledInfo(Data("""
        {"casks":[{"token":"nipaplay-reload","tap":"homebrew/cask","installed":"1.11.12"}]}
        """.utf8))
        let rows = BrewFormulaService.appLessCasks(installedInfo: official, facts: facts)
            + BrewFormulaService.appCasks(installedInfo: official, facts: facts).map(\.row)
        #expect(rows.map(\.name) == [token])
    }

    /// Ordinary third-party casks keep their own package rows. An untrusted
    /// tap has an unchecked row.
    @Test func appCasksAreTheOfficialCasksWithAppRows() {
        let info = BrewFormulaService.InstalledInfo(Data(#"""
        {"casks":[
          {"token":"karabiner-elements","tap":"homebrew/cask","installed":"16.3.0"},
          {"token":"codex","tap":"homebrew/cask","installed":"0.163.0"},
          {"token":"aerospace","tap":"nikitabobko/tap","installed":"0.21.3-Beta"},
          {"token":"untrusted","tap":null,"installed":"1.0"}]}
        """#.utf8))
        let app = BrewFormulaService.CaskFacts(installsAnApp: true, appPaths: [elements], needsSudo: true)
        let none = BrewFormulaService.CaskFacts(installsAnApp: false, needsSudo: false)
        let casks = BrewFormulaService.appCasks(
            installedInfo: info,
            facts: ["karabiner-elements": app, "codex": none, "aerospace": app, "untrusted": app])
        #expect(casks.map(\.row.name) == ["karabiner-elements"])
        #expect(casks.first?.appPaths == [elements])
        #expect(casks.first?.row.needsSudo == true)
        #expect(casks.first?.row.kind == .cask)
    }
}
