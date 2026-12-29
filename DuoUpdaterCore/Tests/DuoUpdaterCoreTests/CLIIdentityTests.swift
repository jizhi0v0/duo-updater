import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct CLIIdentityTests {
    @Test func entireBundledCatalogRetainsExactEvidenceWithoutAuthority() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let index = try BundledFingerprintIndex.load(from: [root.appending(path: "App/LinuxCLI")])
        defer { try? index.input.close() }
        let releases = index.releases.values.sorted { $0.sha256 < $1.sha256 }
        let header: [String: Any] = [
            "schemaVersion": 3, "command": "list", "platform": "linux", "source": "fingerprints",
            "indexRevision": 4, "indexState": "current", "rowCount": releases.count, "unmatched": 0
        ]
        let reader = LinuxPackageResponse(.list, schema: 3, sourceID: "fingerprints")
        func append(_ object: [String: Any]) throws {
            reader.receive(try JSONSerialization.data(withJSONObject: object) + Data([10]))
        }
        try append(header)
        for (offset, release) in releases.enumerated() {
            var row = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(release)) as? [String: Any])
            row["entryID"] = String(format: "%064x", offset)
            try append(row)
        }
        let response = try reader.finish(cli: .init(version: "0.6.0", build: nil, channel: nil),
                                         peer: .init(hostKey: "test", account: "test"))
        #expect(response.identifications.isEmpty)
        let result = try index.identified(response)
        #expect(result.identifications.count == 231)
        let products = Set(result.identifications.values.compactMap(\.product))
        #expect(products.count == 35)
        #expect(products.isSuperset(of: [.fx, .ob, .obg]))
        for row in result.packages {
            let key = try #require(row.entryID)
            guard case .exact(let record) = result.identifications[key] else {
                Issue.record("Missing release")
                continue
            }
            let original = try #require(index.releases[record.sha256])
            #expect(record.product.name == original.name)
            #expect(record.version == original.installedVersion)
            #expect(record.architecture == original.architecture)
            #expect(record.platform == .linux && record.publisher == original.publisher && record.size == original.size)
            #expect(row.candidateVersion == nil && row.fingerprint?.installation == "unknown")
        }
    }

    @Test func conflictingCatalogRecordsAreQuarantinedIndependentOfInputOrder() {
        let digest = String(repeating: "a", count: 64)
        func item(_ product: CLIProduct, _ hash: String) -> CLIArtifact {
            .init(product: product, platform: .linux, architecture: "aarch64", version: "1.2.3",
                  sha256: hash, size: 100, publisher: "example/project")
        }
        let a = item(.ob, digest), b = item(.obg, digest), c = item(.fx, String(repeating: "b", count: 64))
        for entries in [[a, b, a, c], [b, c, a, b]] {
            let store = FingerprintStore(entries)
            #expect(store.artifacts == [c.sha256: c])
            #expect(store.conflicts == [digest])
            #expect(store.match(sha256: c.sha256, platform: .macOS, architecture: "aarch64", size: 100) == nil)
            #expect(store.match(sha256: c.sha256, platform: .linux, architecture: "x86_64", size: 100) == nil)
            #expect(store.match(sha256: c.sha256, platform: .linux, architecture: "aarch64", size: 99) == nil)
        }
        #expect(CLIIdentification.resolve(artifact: a, native: .signature(.fx, version: nil)) == .conflict)
        #expect(CLIIdentification.resolve(artifact: a, native: nil, association: .fx) == .exact(a))
        #expect(CLIIdentification.resolve(artifact: nil, native: nil, association: .fx)?.version == nil)
    }

    @Test func bothSidesOfFolderAliasesRespectOwnership() throws {
        let box = try FxTests.Sandbox()
        let bin = try box.write("bin/renamed", "vercel")
        let inner = try box.write("Demo.app/Contents/renamed", "vercel")
        for file in [bin, inner] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try box.symlink("Demo.app/Contents/out", to: "../../bin")
        try box.symlink("in", to: "Demo.app/Contents")
        try box.symlink("allowed", to: "bin")
        var probe = FxTests().scanner(box)
        probe.checkIdentifier = { _ in true }
        let excluded = [box.path("Demo.app/Contents/out"), box.path("in")]
        #expect(probe.identifiedCopies(in: excluded, excluding: []).isEmpty)
        let rows = probe.identifiedCopies(in: excluded + [box.path("allowed"), box.path("bin")], excluding: [])
        #expect(rows.map(\.path) == [box.path("allowed/renamed")])
        #expect(rows.first?.executable == bin.resolvingSymlinksInPath().path)
        #expect(!FxScanner.allowsIdentityScan("/nix/store"))
        #expect(FxScanner.allowsIdentityScan("/nix/store-backup"))
    }

    @Test func renamedCopyRequiresSignatureAndNeverAcquiresProviderRights() async throws {
        let box = try FxTests.Sandbox()
        let folder = box.root.appending(path: "bin")
        let original = try box.write("bin/fx", "vercel")
        let renamed = folder.appending(path: "other")
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: original.path)
        let runs = FxTests.Runs()
        var scanner = FxTests().scanner(box, runs: runs)
        scanner.checkIdentifier = { _ in true } // even impostors pass the cheap prefilter
        let probe = scanner
        let check = FxCheck(latest: { _ in .stable(version: "0.0.12") })
        try await CLIScanFolders.$configuredFolders.withValue([folder.path]) {
            let first = try #require(await probe.scan().first)
            #expect(first.identification == .signature(.fx, version: "0.0.11"))
            #expect(await check.status(of: first, settings: FxSettings(), busy: nil).canUpdate)
            try fm.moveItem(at: original, to: renamed)
            try fm.copyItem(at: renamed, to: folder.appending(path: "copy"))
            try fm.linkItem(at: renamed, to: folder.appending(path: "z-hard-link"))
            try box.symlink("bin/link", to: "../outside")
            for path in ["bin/fx", "bin/nested/fx", "outside", "bin/wrong"] {
                let url = try box.write(path, path == "outside" || path.contains("nested") ? "vercel" : "adhoc")
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            let copies = await probe.scan()
            #expect(copies.map(\.path) == [box.path("bin/copy"), renamed.path])
            for copy in copies {
                #expect(copy.identification == .signature(.fx, version: nil))
                let status = await check.status(of: copy, settings: FxSettings(), busy: nil)
                #expect(!status.canUpdate && status.manualCommand == nil && status.latestVersion == nil)
                #expect(await probe.reread(copy) == nil)
            }
            try "adhoc".write(to: renamed, atomically: false, encoding: .utf8)
            #expect(await probe.scan().map(\.path) == [box.path("bin/copy")])
            #expect(runs.all == [original.resolvingSymlinksInPath().path])
        }
        #expect(await probe.scan().isEmpty)
    }
}
