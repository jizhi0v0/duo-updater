import Foundation
import DuoUpdaterCore

public enum NestedAppReportProbe {
    enum Failure: Error { case fixture, report, skipped, incomplete, fullPass }

    private static func tool(_ path: String, _ args: [String]) async throws {
        let result = try await ChildProcess.run(path, args, onCancel: .terminateChild)
        guard result.succeeded else { throw Failure.fixture }
    }

    // Make a sealed fixture from a local system binary. Neither the host nor
    // its helper runs. No vendor archives, credentials or web requests.
    private static func seal(_ app: URL, id: String) async throws {
        let contents = app.appendingPathComponent("Contents")
        let bin = contents.appendingPathComponent("MacOS/Example")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: bin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Example", "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try await tool("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    }

    private static func target(_ root: URL, id: String, folder: String, resources: Int = 0) async throws -> InstallVerify.Target {
        let app = root.appendingPathComponent(id + ".app")
        try await seal(app.appendingPathComponent("Contents/" + folder + "/UnreportedName.app"), id: id + ".helper")
        if resources > 0 {
            let files = app.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
            for index in 0..<resources {
                try Data().write(to: files.appendingPathComponent(String(index)))
            }
        }
        try await seal(app, id: id)
        let zip = root.appendingPathComponent(id + ".zip")
        try await tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        let remote = RemoteVersion(
            shortVersion: "1.0", version: nil, downloadURL: zip, sourceName: "Vendor",
            vendorInstallerKind: .zip, expectedSHA256: try BundleArchive.sha256(of: zip),
            installTrust: .publishedDigestOnly)
        let recipe = "vendor:" + id + ":stable"
        return InstallVerify.Target(recipeID: recipe, registry: "vendor", bundleID: id, probeHost: "example.invalid") {
            ProbeOutcome(recipeID: recipe, bundleID: id, channel: .stable, remote: remote, failure: nil)
        }
    }

    public static func run() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            try await inspect(root)
        } catch {
            try fm.removeItem(at: root)
            throw error
        }
        try fm.removeItem(at: root)
    }

    private static func inspect(_ root: URL) async throws {
        let disk = InstallVerify.FreeSpaceWatermark()
        var target = try await Self.target(root, id: "org.example.worker", folder: "Helpers")
        var item = await InstallVerify.verify(target, disk: disk)
        var identities = InstallIdentities()
        let stamp = Date(timeIntervalSince1970: 1_790_000_000)
        InstallVerify.compare(&item, with: &identities, at: stamp)
        let other = try await Self.target(root, id: "org.example.excluded", folder: "Library/LoginItems")
        let excluded = await InstallVerify.verify(other, disk: disk)
        var report = InstallVerify.Report(generatedAt: Date(), seconds: 0, bytes: item.bytes + excluded.bytes,
                                          minimumFreeBytes: nil, hostConcurrency: 1, items: [item, excluded])
        let json = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(InstallVerify.Report.self, from: json)
        let markdown = InstallVerify.markdown(decoded)
        guard item.status == .ok, item.warnings.isEmpty, InstallVerify.finding(item).status == .ok,
              decoded.items.first?.nestedApps?.candidates == 1, item.nestedApps?.complete == true,
              markdown.contains("### Nested apps to review"),
              markdown.contains("| `vendor:org.example.worker:stable` | 1 |"),
              !String(decoding: json, as: UTF8.self).contains("UnreportedName"),
              !markdown.contains("UnreportedName") else { throw Failure.report }
        print("CASE nested-app-report")

        // A prior target has disappeared, while the live installer was read.
        let retired = "vendor:org.example.retired:stable"
        identities.entries[retired] = identities.entries[item.recipeID]
        let history = identities.entries[retired]
        var items = [item] + InstallVerify.missingInventoryItems(
            identityIDs: Set(identities.entries.keys), baselineIDs: [], live: [item.recipeID], only: [])
        InstallVerify.finishPass(&items, store: &identities, incremental: false, only: [], at: stamp)
        let path = root.appendingPathComponent("identities.json")
        try identities.save(to: path)
        var savedStore = try InstallIdentities.load(from: path)
        guard history != nil, savedStore.entries[retired] == history,
              items.last?.recipeID == retired, items.last?.status == .warn,
              items.last?.warnings.first?.hasPrefix("inventoryEntryMissing:") == true,
              savedStore.lastFullPassAt == stamp,
              !InstallVerify.fullPassOwed(lastFullPassAt: savedStore.lastFullPassAt, now: stamp.addingTimeInterval(3600))
        else { throw Failure.fullPass }
        let later = stamp.addingTimeInterval(7200)
        InstallVerify.finishPass(&items, store: &savedStore, incremental: true, only: [], at: later)
        InstallVerify.finishPass(&items, store: &savedStore, incremental: false, only: [item.recipeID], at: later)
        guard savedStore.lastFullPassAt == stamp else { throw Failure.fullPass }
        print("CASE full-pass-with-missing-history")

        target.previous = .init(recorded: identities.entries[item.recipeID], baseline: Baseline.Entry())
        let skipped = await InstallVerify.verify(target, disk: disk)
        report.items = [skipped, excluded]
        guard excluded.status == .ok, excluded.nestedApps?.candidates == 0,
              excluded.nestedApps?.complete == true, skipped.status == .skipped, skipped.bytes == 0,
              skipped.nestedApps == nil, InstallVerify.finding(skipped).status == .skipped,
              !InstallVerify.markdown(report).contains("### Nested apps to review") else { throw Failure.skipped }
        print("CASE excluded-and-skipped-payloads")

        // Exceed the shipping scan budget with real entries outside the excluded subtree.
        let large = try await Self.target(root, id: "org.example.large", folder: "Library/LoginItems", resources: 20_001)
        let partial = await InstallVerify.verify(large, disk: disk)
        report.items = [partial]
        let saved = try JSONDecoder().decode(InstallVerify.Report.self, from: JSONEncoder().encode(report))
        guard partial.status == .ok, partial.warnings.isEmpty,
              saved.items.first?.nestedApps?.complete == false, saved.items.first?.nestedApps?.candidates == 0,
              InstallVerify.markdown(saved).contains("| `vendor:org.example.large:stable` | incomplete (found 0) |"),
              InstallVerify.finding(partial).status == .ok else { throw Failure.incomplete }
        print("CASE partial-inventory")
    }
}
