import Foundation
import CryptoKit

// This file is compiled inside the exported Core target to exercise its internal provider.
public enum BloodAcceptance {
    public static func hasNSHFeed(_ app: InstalledApp) -> Bool {
        NSHUpdateSource.Config.read(app)?.feed != nil
    }

    private static func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Keep the fixture inputs intact. Only the copy's executable path changes.
    private static func replaceLink(_ link: URL, with target: URL) throws {
        let staged = link.appendingPathExtension("pending")
        try FileManager.default.createSymbolicLink(at: staged, withDestinationURL: target)
        precondition(rename(staged.path, link.path) == 0)
    }

    public static func checkEmbeddedFeed(in bundle: URL, config: MyGoUpdateConfig) {
        let image = RuntimeImage(bundle.appendingPathComponent("Contents/MacOS/blood"))!
        precondition(image.myGoUpdate == config)
        precondition(image.goBuildInfo?.module(AppRuntimeDetector.myGoModule)?.builtVersion == "0.11.1")
        precondition(image.goBuildInfo?.module("github.com/wailsapp/wails/v2")?.builtVersion == "2.17.8")
    }

    public static func checkTauriGroups(bundle: URL, expected: AppRuntime, version: String?) {
        let bin = bundle.appendingPathComponent("Contents/MacOS/blood")
        let images = AppRuntimeDetector.Images()
        let image = images.image(at: bin)!
        let key = image.identity.cacheKey
        let file = TauriProofStore.shared.resolvedFileURL
        func persisted() -> String?? {
            TauriProofStore(fileURL: file).lookup(forBundleAt: bundle.path, identity: key)
        }
        // The initial scanner may settle a badge before reaching a second
        // complete group. No detail answer should be on disk yet.
        precondition(persisted() == nil)
        precondition(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == nil)
        precondition(MachOImports.links(images.linkedLibraries(at: bin)!, framework: "WebKit"))
        let crates = RustSourceLocations.confirmed(
            in: image, candidates: images.markers(at: bin)!, constants: nil, legacyTauri: { _ in false })
        precondition(crates.contains(.tauriWry) && crates.contains(.tauri) == (expected == .tauri))
        precondition(persisted() == nil)
        for scan in [true, true, false] {
            precondition(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: scan) == version)
            precondition(persisted() == .some(version))
        }
        precondition(image.isCurrent)
    }

    public static func goReplacement(home: URL, first: URL, second: URL, owner: URL) throws {
        let bundle = home.appendingPathComponent(UUID().uuidString + ".app")
        let bin = "Contents/MacOS/blood"
        try FileManager.default.copyItem(at: first, to: bundle)
        let path = bundle.appendingPathComponent(bin)
        let scanner = AppScanner(locations: [home])
        let info = ["CFBundleExecutable": "blood"]
        let next = second.appendingPathComponent(bin)
        func checkConflict() {
            let rows = scanner.scan(bundlesAt: [bundle])
            precondition(rows.count == 1 && rows[0].runtime == .native && rows[0].myGoUpdate == nil)
            precondition(MyGoUpdateConfig.read(bundleAt: bundle) == nil)
        }
        checkConflict()
        var replaced = false
        // MyGo + Wails and MyGo + NSGo each have conflicting entries.
        // Combining the old modules with the new names would leave MyGo.
        let during = AppRuntimeDetector.read(bundleAt: bundle, isiOSAppOnMac: false, infoPlist: info,
            goBuildInfo: { url in
                let modules = GoBuildInfo.read(at: url)
                precondition(modules != nil && !replaced)
                try! replaceLink(path, with: next)
                replaced = true
                return modules
            })
        precondition(replaced && during.runtime == nil && during.binary == nil)
        checkConflict()

        let original = first.appendingPathComponent(bin)
        try replaceLink(path, with: original)
        let image = RuntimeImage(path)!
        let modules = image.goBuildInfo!
        try replaceLink(path, with: next)
        let mixed = AppRuntimeDetector.goRuntime(modules, image: image)
        try replaceLink(path, with: original)
        precondition(image.isCurrent && mixed == nil)
        // An earlier MyGo decision must not read the replacement's config.
        try replaceLink(path, with: owner.appendingPathComponent(bin))
        let images = AppRuntimeDetector.Images()
        let selected = AppRuntimeDetector.read(bundleAt: bundle, isiOSAppOnMac: false, infoPlist: info,
            images: images, linkedLibraries: images.linkedLibraries,
            goBuildInfo: images.goBuildInfo, markers: images.markers)
        let chosen = images.image(at: selected.binary!)!
        precondition(selected.runtime == .mygo && chosen.myGoUpdate != nil)
        try replaceLink(path, with: next)
        precondition(chosen.myGoUpdate == nil && images.validated(selected).runtime == nil)
        checkConflict()
    }

    public static func tauriReplacement(home: URL, registry: URL, workspace: URL) throws {
        let bundle = home.appendingPathComponent(UUID().uuidString + ".app")
        try FileManager.default.copyItem(at: registry, to: bundle)
        let bin = "Contents/MacOS/blood"
        let path = bundle.appendingPathComponent(bin)
        let first = registry.appendingPathComponent(bin)
        try replaceLink(path, with: first)
        let a = RuntimeImage(path)!
        try replaceLink(path, with: workspace.appendingPathComponent(bin))
        let b = RuntimeImage(path)!
        precondition(!a.isCurrent && b.isCurrent)
        try replaceLink(path, with: first)
        precondition(!a.isCurrent && !b.isCurrent)
        // Neither invalidated descriptor can answer a new question, even
        // though A is now back. Only a fresh read may cache a verdict.
        precondition(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true, pinned: a) == nil)
        precondition(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true, pinned: b) == nil)
        let fresh = RuntimeImage(path)!
        let next = RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: true, pinned: fresh)
        let advanced = try fresh.file.offset()
        precondition(next == "2.13.1" && advanced > 0)
        precondition(RuntimeVersion.read(.tauri, bundleAt: bundle, scanningBinaries: false) == next)
        let row = AppScanner(locations: [home]).scan(bundlesAt: [bundle]).first
        precondition(row?.runtime == .tauri)
    }

    public static func tauriRestoredPath(home: URL, mixed: URL, replacement: URL) throws {
        let bundle = home.appendingPathComponent(UUID().uuidString + ".app")
        try FileManager.default.copyItem(at: mixed, to: bundle)
        let bin = "Contents/MacOS/blood"
        let path = bundle.appendingPathComponent(bin)
        let first = mixed.appendingPathComponent(bin)
        try replaceLink(path, with: first)
        let info: [String: Any] = ["CFBundleExecutable": "blood", "LSRequiresCarbon": true,
                                   "CSResourcesFileMapped": true]
        func stable(_ proof: AppRuntimeDetector.TauriProof? = nil) -> AppRuntime? {
            AppRuntimeDetector.read(bundleAt: bundle, isiOSAppOnMac: false, infoPlist: info,
                                    carriesTauriCrate: proof).runtime
        }
        // A real veto would leave GPUI. An identity failure must discard
        // the entire reading, even if the path recovers before publication.
        precondition(stable() == .tauri && stable { _ in false } == .gpui)
        let images = AppRuntimeDetector.Images()
        let pinned = images.image(at: path)!
        var attempted = false
        let reading = AppRuntimeDetector.read(bundleAt: bundle, isiOSAppOnMac: false, infoPlist: info,
            images: images, linkedLibraries: images.linkedLibraries, carriesTauriCrate: { url in
                attempted = true
                try! replaceLink(path, with: replacement.appendingPathComponent(bin))
                let version = RuntimeVersion.read(.tauri, bundleAt: url, scanningBinaries: true, pinned: pinned)
                try! replaceLink(path, with: first)
                return version != nil
            }, goBuildInfo: images.goBuildInfo, markers: images.markers)
        let result = images.validated(reading)
        precondition(attempted && result.runtime == nil && result.binary == nil && result.frameworks.isEmpty)
        precondition(stable() == .tauri)
    }

    public static func tauriCacheUpgrade(home: URL) throws {
        let file = home.appendingPathComponent("old-tauri-proofs.json")
        let entries: [String: Any] = [
            "mixed": ["identity": "a", "version": "9.9.9"],
            "switched": ["identity": "b"],
        ]
        let old: [String: Any] = ["generation": 2, "entries": entries]
        try JSONSerialization.data(withJSONObject: old).write(to: file)
        let store = TauriProofStore(fileURL: file)
        precondition(store.lookup(forBundleAt: "mixed", identity: "a") == nil)
        precondition(store.lookup(forBundleAt: "switched", identity: "b") == nil)
        store.record("2.13.1", forBundleAt: "switched", identity: "b")
        store.record(nil, forBundleAt: "mixed", identity: "a")
        let reopened = TauriProofStore(fileURL: file)
        precondition(reopened.lookup(forBundleAt: "switched", identity: "b") == .some("2.13.1"))
        precondition(reopened.lookup(forBundleAt: "mixed", identity: "a") == .some(nil))
    }

    public static func run(home: URL, fixtures: URL) async throws -> CLIToolStatus {
        let fm = FileManager.default
        let root = home.appendingPathComponent(".blood")
        let active = root.appendingPathComponent("default")
        let old = root.appendingPathComponent("toolchains/v0.0.24")
        let new = root.appendingPathComponent("toolchains/v0.0.25")
        let marker = root.appendingPathComponent("invoked")
        let shim = root.appendingPathComponent("bin/blood")
        let pin = home.appendingPathComponent("project/package.blood")
        let archive = try Data(contentsOf: fixtures.appendingPathComponent("old.tgz"))
        let target = try Data(contentsOf: fixtures.appendingPathComponent("new.tgz"))
        for (folder, name) in [(old, "old"), (new, "new")] {
            try fm.createDirectory(at: folder.appendingPathComponent("std-store"), withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("std-store/sysroot.k2"))
            try await UvVerifier.untar(fixtures.appendingPathComponent(name + ".tgz"), folder)
        }
        let original = try Data(contentsOf: old.appendingPathComponent("blood"))
        try fm.createDirectory(at: pin.deletingLastPathComponent(), withIntermediateDirectories: true)
        let manifest = #"Package { name: "sample" version: "0.1.0" toolchain: "0.0.24" }"#
        try Data(manifest.utf8).write(to: pin)
        try Data().write(to: root.appendingPathComponent("acceptance-only"))
        try fm.createDirectory(at: shim.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: shim.path, withDestinationPath: "../default/blood")

        func provider(rollout: Int = 100, changed: Bool = false, wrongTarget: Bool = false, offline: Bool = false) -> BloodProvider {
            BloodProvider(home: home) { url, purpose, force, _ in
                if offline { throw URLError(.notConnectedToInternet) }
                switch url.absoluteString {
                case "https://anoma.ly/release/blood/cli/stable.json":
                    let digest = sha(wrongTarget || (force && changed) ? archive : target)
                    return Data("""
                    {"schema":1,"app":"blood","artifact":"cli","channel":"stable","release":{
                    "version":"0.0.25","rollout_percent":\(rollout),"targets":{"macos-arm64":{"sha256":"\(digest)"}}}}
                    """.utf8)
                case "https://api.github.com/repos/anomalyco/blood/releases?per_page=30":
                    return Data(#"[{"tag_name":"v0.0.25","name":"v0.0.25","body":"- Window fix","published_at":"2026-12-27T06:47:55Z","prerelease":false,"draft":false}]"#.utf8)
                default:
                    for (version, bytes) in [("0.0.24", archive), ("0.0.25", target)] {
                        let base = "https://github.com/anomalyco/blood/releases/download/v" + version + "/"
                        let name = "blood-\(version)-macos-arm64.tar.gz"
                        if url.absoluteString == base + name { return bytes }
                        if url.absoluteString == base + "SHA256SUMS.txt" {
                            return Data("\(sha(bytes))  \(name)\n".utf8)
                        }
                    }
                    throw URLError(.badURL)
                }
            }
        }

        let live = provider()
        precondition(CLITools.providers().filter { $0 is BloodProvider }.count == 1)
        let inactive = await live.scan()
        precondition(inactive.isEmpty)
        try fm.createSymbolicLink(atPath: active.path, withDestinationPath: "toolchains/v0.0.24")
        let scan = await live.scan()
        precondition(scan.count == 1 && scan[0].path == shim.path && scan[0].version == "0.0.24")
        print("CASE default-install")
        let report = await live.check()
        let row = report.statuses[0]
        precondition(report.sightings == scan && report.statuses.count == 1 && row.kind == .blood)
        precondition(row.installedVersion == "0.0.24" && row.latestVersion == "0.0.25")
        precondition(row.state == .updateAvailable && row.oneClick?.arguments == ["update"])
        precondition(row.oneClick?.executable == old.appendingPathComponent("blood").path)
        let notes = try await live.releaseNotes(for: row, force: true)
        precondition(notes.entries.first?.version == "0.0.25" && notes.entries.first?.items.joined().contains("Window fix") == true)
        print("CASE release-notes")
        for percent in [0, 50] {
            let held = await provider(rollout: percent).check().statuses[0]
            precondition(held.oneClick == nil && held.withheld == .limitedRollout)
            precondition(!CLIToolWording.reason(.limitedRollout, of: held).isEmpty)
        }
        print("CASE rollout")
        let disconnected = await provider(offline: true).check().statuses[0]
        precondition(disconnected.installedVersion == "0.0.24" && disconnected.oneClick == nil &&
                     disconnected.withheld == .channelUnreadable)
        print("CASE offline")
        try fm.removeItem(at: active)
        try fm.createSymbolicLink(atPath: active.path, withDestinationPath: "toolchains/v0.0.25")
        let stale = await live.update(row) { _ in }
        precondition(stale == .notOffered && !fm.fileExists(atPath: marker.path))
        precondition(CLIToolProcesses.realpath(active.path) == new.path)
        try fm.removeItem(at: active)
        try fm.createSymbolicLink(atPath: active.path, withDestinationPath: "toolchains/v0.0.24")
        print("CASE stale-default")
        let rebound = await provider(changed: true).update(row) { _ in }
        precondition(rebound == .notOffered && !fm.fileExists(atPath: marker.path))
        precondition(CLIToolProcesses.realpath(active.path) == old.path)
        print("CASE changed-digest")

        // Present the real compiler with the wrong published bytes, without
        // changing its local file stamp or the release manifest.
        var mismatch = live
        mismatch.fetch = { url, purpose, force, limit in
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return Data("\(sha(target))  blood-0.0.24-macos-arm64.tar.gz\n".utf8)
            }
            if url.lastPathComponent.hasSuffix(".tar.gz") { return target }
            return try await live.fetch(url, purpose, force, limit)
        }
        guard case .failed = await mismatch.update(row, progress: { _ in }) else { fatalError("compiler accepted") }
        precondition(!fm.fileExists(atPath: marker.path) && CLIToolProcesses.realpath(active.path) == old.path)
        print("CASE untrusted-compiler")
        let cancelled = UUID().uuidString
        InstallJobs.register(cancelled, cancel: {})
        precondition(InstallJobs.cancel(cancelled) == .cancelled)
        let refused = await InstallJobs.$currentID.withValue(cancelled) { await live.update(row) { _ in } }
        InstallJobs.unregister(cancelled)
        guard case .failed = refused else { fatalError("cancel ignored") }
        precondition(!fm.fileExists(atPath: marker.path) && CLIToolProcesses.realpath(active.path) == old.path)
        print("CASE cancel-before-update")
        let noop = root.appendingPathComponent("no-change")
        try Data().write(to: noop)
        guard case .failed = await live.update(row, progress: { _ in }) else { fatalError("no-op accepted") }
        precondition(fm.fileExists(atPath: marker.path) && CLIToolProcesses.realpath(active.path) == old.path)
        try fm.removeItem(at: noop)
        try fm.removeItem(at: marker)
        print("CASE unchanged-after-exit")
        // Offer and recheck agree, but the activated release and its published
        // checksum do not match the manifest. The command has already run.
        let bad = provider(wrongTarget: true)
        let offered = await bad.check().statuses[0]
        let job = UUID().uuidString
        let failed = await InstallJobs.run(job) {
            let result = await bad.update(offered) { _ in }
            precondition(InstallJobs.phase(of: job) == .committing)
            guard case .tooLate = InstallJobs.cancel(job) else { fatalError("activation lost") }
            return result
        }
        guard case .failed = failed else { fatalError("wrong archive accepted") }
        precondition(fm.fileExists(atPath: marker.path) && CLIToolProcesses.realpath(active.path) == new.path)
        print("CASE verify-activated-archive")
        try fm.removeItem(at: marker)
        try fm.removeItem(at: active)
        try fm.createSymbolicLink(atPath: active.path, withDestinationPath: "toolchains/v0.0.24")
        // Running the compiler can change its ctime. After restoring the
        // default, use a fresh offer for this independent success case.
        let fresh = await live.check().statuses[0]
        precondition(fresh.state == .updateAvailable && fresh.oneClick == row.oneClick)
        let outcome = await live.update(fresh) { _ in }
        let checked = await live.check().statuses[0]
        precondition(outcome == .updated(version: "0.0.25") && checked.installedVersion == "0.0.25")
        precondition(checked.state == .upToDate && checked.oneClick == nil && fm.fileExists(atPath: marker.path))
        precondition(CLIToolProcesses.realpath(shim.path) == new.appendingPathComponent("blood").path)
        let preserved = try Data(contentsOf: old.appendingPathComponent("blood"))
        let pinned = try String(contentsOf: pin, encoding: .utf8)
        precondition(preserved == original && pinned == manifest)
        print("CASE update-default")
        return row
    }
}
