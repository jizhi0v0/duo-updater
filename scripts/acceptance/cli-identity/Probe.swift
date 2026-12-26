import Darwin
import Foundation

/// Linked into the exported Release module only. The code seal decision is
/// simulated for the positive control. The identifier lookup, rejection of
/// the wrong signer, folder policy, provider and report are production code.
public enum CLIIdentityProbe {
    public static func run() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            try catalog(root)
            try await copies(root)
        } catch {
            try FileManager.default.removeItem(at: root)
            throw error
        }
        try FileManager.default.removeItem(at: root)
    }

    private static func catalog(_ root: URL) throws {
        let url = root.appending(path: "fingerprints-r4.json")
        let bytes = Data(base64Encoded: identityCatalog)!
        try bytes.write(to: url)
        let index = try BundledFingerprintIndex.load(from: [root])
        defer { try? index.input.close() }
        let sent = try index.input.readToEnd()
        try verify(sent == bytes)
        let releases = index.releases.values.sorted { $0.sha256 < $1.sha256 }
        let header: [String: Any] = [
            "schemaVersion": 3, "command": "list", "platform": "linux", "source": "fingerprints",
            "indexRevision": 4, "indexState": "current", "rowCount": releases.count, "unmatched": 1
        ]
        func read(changed: Bool) throws -> LinuxPackageSnapshot {
            let reader = LinuxPackageResponse(.list, schema: 3, sourceID: "fingerprints")
            func append(_ row: [String: Any]) throws {
                reader.receive(try JSONSerialization.data(withJSONObject: row) + Data([10]))
            }
            try append(header)
            for (offset, release) in releases.enumerated() {
                var row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(release)) as! [String: Any]
                row["entryID"] = String(format: "%064x", offset)
                if changed && offset == 0 { row["installedVersion"] = "99.99.99" }
                try append(row)
            }
            return try reader.finish(cli: .init(version: "0.6.0", build: nil, channel: nil),
                                     peer: .init(hostKey: "test", account: "test"), wireOutput: Data())
        }
        let initial = try read(changed: false)
        let result = try index.identified(initial)
        try verify(result.wireOutput == initial.wireOutput && result.wireOutput?.isEmpty == false)
        try verify(result.identifications.count == 231)
        let products = Set(result.identifications.values.compactMap(\.product))
        try verify(products.count == 35 && products.isSuperset(of: [.fx, .ob, .obg]))
        for row in result.packages {
            guard let key = row.entryID, case .exact(let artifact) = result.identifications[key] else {
                throw Failure.unidentified
            }
            try verify(artifact.platform == .linux && artifact.product.name == row.name
                         && artifact.version == row.installedVersion && artifact.sha256 == row.fingerprint?.sha256
                         && artifact.architecture == row.architecture && artifact.size == row.fingerprint?.size
                         && artifact.publisher == row.fingerprint?.publisher && row.candidateVersion == nil)
        }
        print("CASE r4-offline-schema-three")

        let altered = try read(changed: true)
        do {
            _ = try index.identified(altered)
            throw Failure.accepted
        } catch RemoteLinuxError.invalidResponse {}
        let record = index.store.artifacts.values.first!
        let other: CLIProduct = record.product == .ob ? .obg : .ob
        let collision = CLIArtifact(product: other, platform: .linux, architecture: record.architecture,
                                    version: record.version, sha256: record.sha256, size: record.size, publisher: record.publisher)
        let store = FingerprintStore([record, collision, record])
        try verify(store.conflicts == [record.sha256] && store.artifacts.isEmpty)
        try verify(CLIIdentification.resolve(artifact: record, native: .signature(other, version: nil)) == .conflict)
        try verify(CLIIdentification.resolve(artifact: record, native: nil, association: other) == .exact(record))
        try (bytes + Data([10])).write(to: url)
        do {
            _ = try BundledFingerprintIndex.load(from: [root])
            throw Failure.accepted
        } catch RemoteLinuxError.invalidFingerprintIndex {}
        print("CASE refuse-conflicting-evidence")
    }

    private enum Failure: Error { case unidentified, accepted, assertion(Int) }

    private static func verify(_ success: Bool, line: Int = #line) throws {
        guard success else { throw Failure.assertion(line) }
    }

    private static func copies(_ root: URL) async throws {
        let fm = FileManager.default
        let bin = root.appending(path: "bin", directoryHint: .isDirectory)
        let fx = bin.appending(path: "fx")
        let renamed = bin.appending(path: "renamed")
        let copy = bin.appending(path: "copy")
        let hard = bin.appending(path: "z-hard")
        let sample = Data(base64Encoded: identityControl)!
        func write(_ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sample.write(to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try write(fx)
        try write(renamed)
        let live = FxScanner(home: root)
        try verify(FxScanner.hasFxIdentifier(fx) && FxScanner.verifyVercelSignature(fx) != .vercel)
        let wrong = await CLIScanFolders.$configuredFolders.withValue([bin.path]) { await live.scan() }
        guard wrong.isEmpty else { throw Failure.accepted }
        try fm.removeItem(at: renamed)
        print("CASE reject-wrong-signer")

        let probe = FxScanner(home: root, checkSignature: {
            (try? Data(contentsOf: $0)) == sample ? .vercel : .invalid
        }, readVersion: {
            precondition($0.path == fx.path)
            return "0.0.11"
        })
        let check = FxCheck(latest: { _ in .stable(version: "0.0.12") })
        try await CLIScanFolders.$configuredFolders.withValue([bin.path]) {
            let known = await probe.scan()
            try verify(known.count == 1 && known[0].identification == .signature(.fx, version: "0.0.11"))
            let status = await check.status(of: known[0], settings: FxSettings(), busy: nil)
            try verify(status.canUpdate)
            let quarantined = FxScanner(home: root, checkSignature: probe.checkSignature, readVersion: { _ in
                fatalError("Executed quarantined control")
            }, isQuarantined: { _ in true })
            let blocked = await quarantined.scan()
            try verify(blocked.count == 1 && blocked[0].quarantined && blocked[0].version == nil)
            let blockedStatus = await check.status(of: blocked[0], settings: FxSettings(), busy: nil)
            try verify(!blockedStatus.canUpdate)
            print("CASE provider-and-quarantine")

            let original = LocalCLIFile(fx.path)!
            try fm.moveItem(at: fx, to: renamed)
            try fm.copyItem(at: renamed, to: copy)
            // Directory enumeration can use /private/var instead of /var.
            // Use the actual file attribute on this synthetic copy.
            let tag = Data("0081;00000000;Acceptance;".utf8)
            try verify(tag.withUnsafeBytes {
                setxattr(copy.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
            } == 0)
            try fm.linkItem(at: renamed, to: hard)
            try fm.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: fx)
            let before = [renamed, copy, hard, fx].map { LocalCLIFile($0.path) }
            let rows = await probe.scan()
            try verify(rows.map(\.path) == [copy.path, renamed.path] && rows[0].quarantined && !rows[1].quarantined)
            try verify(rows.allSatisfy { $0.identification == .signature(.fx, version: nil) })
            try verify(before[0]?.object == original.object && before[1]?.object != original.object)
            try verify(before[0] == before[2] && before == [renamed, copy, hard, fx].map { LocalCLIFile($0.path) })
            try verify(FxScanner.hasQuarantine(copy) && (try? Data(contentsOf: copy)) == sample)
            print("CASE rename-copy-hard-link")

            let passive = FxCheck(latest: { _ in fatalError("Release query for passive discovery") })
            let report = await FxProvider.report(installs: rows, settings: FxSettings(), processes: [], check: passive)
            try verify(report.sightings.count == 2 && report.statuses.count == 2)
            for verdict in report.statuses {
                guard verdict.withheld == .unsupportedInstaller, case .fx(let item) = verdict.detail,
                      item.origin == .identified else { throw Failure.accepted }
                try verify(!verdict.canUpdate && verdict.latestVersion == nil && verdict.manualCommand == nil)
                try verify(CLIToolWording.reason(.unsupportedInstaller, of: verdict)
                             == "Identified by the fx signature. This copy is shown for reference only.")
                let reread = await probe.reread(item)
                try verify(reread == nil)
                let explicit = FxInstall(path: item.path, origin: .userAdded, executable: item.executable,
                                         version: nil, signature: .vercel, quarantined: item.quarantined)
                try verify(FxProvider.sighting(item) != FxProvider.sighting(explicit))
            }
            print("CASE reference-only-verdict")

            let inner = root.appending(path: "Demo.app/Contents")
            try write(inner.appending(path: "other"))
            try write(bin.appending(path: "nested/other"))
            let into = root.appending(path: "into")
            let out = inner.appending(path: "out")
            let alias = root.appending(path: "alias")
            try fm.createSymbolicLink(at: into, withDestinationURL: inner)
            try fm.createSymbolicLink(at: out, withDestinationURL: bin)
            try fm.createSymbolicLink(at: alias, withDestinationURL: bin)
            try fm.createSymbolicLink(at: bin.appending(path: "outside"), withDestinationURL: inner.appending(path: "other"))
            var denied = [into.path, out.path, inner.path]
            for name in ["node_modules", "Cellar", "Caskroom"] {
                let folder = root.appending(path: name)
                try write(folder.appending(path: "other"))
                denied.append(folder.path)
            }
            try verify(probe.identifiedCopies(in: denied, excluding: []).isEmpty)
            try verify(!FxScanner.allowsIdentityScan("/nix/store"))
            let aliased = probe.identifiedCopies(in: [alias.path, bin.path], excluding: [])
            try verify(aliased.map(\.path) == [alias.appending(path: "copy").path, alias.appending(path: "renamed").path])
            let scoped = await probe.scan()
            try verify(scoped == rows)
            try verify(CLIToolWording.scanFolderHelp.contains("Renamed copies of fx are also identified by signature and shown for reference only."))
            print("CASE scope-and-ownership")

            try Data("replacement".utf8).write(to: renamed)
            let remaining = await probe.scan()
            try verify(remaining.map(\.path) == [copy.path])
            let withdrawn = await CLIScanFolders.$configuredFolders.withValue([]) { await probe.scan() }
            try verify(withdrawn.isEmpty)
            print("CASE replacement-and-withdrawal")
        }
    }
}
