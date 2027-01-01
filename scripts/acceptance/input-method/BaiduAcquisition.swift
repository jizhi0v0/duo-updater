import Foundation
import Synchronization

enum BaiduAcquisition {
    private enum Failure: Error { case route, write, fixture }
    private struct Observed: Sendable {
        var urls: [URL] = []
        var stash = false
    }
    private static let observed = Mutex(Observed())

    static func reset() { observed.withLock { $0 = Observed() } }
    static func stashLookup() { observed.withLock { $0.stash = true } }

    static func download(_ url: URL, into work: URL) throws -> URL {
        observed.withLock { $0.urls.append(url) }
        return try BaiduLab.transport(url, into: work)
    }

    static func verify(downloads: Int) throws {
        let expected = Array(repeating: com_baidu_inputmethod_BaiduIM.archiveURL, count: downloads)
        guard observed.withLock({ !$0.stash && $0.urls == expected }) else { throw Failure.route }
    }

    @MainActor static func run(_ remote: RemoteVersion) async throws {
        typealias Identity = BaiduBundleExchange.Identity
        let target = BaiduLab.target
        let contents = target.appending(path: "Contents")
        let files = [BaiduLab.root.appending(path: "Library/Application Support/BaiduInput/words"),
                     BaiduLab.root.appending(path: "Library/Preferences/\(BaiduLab.id).plist")]
        let profile = try files.map { try Data(contentsOf: $0) }
        guard let outer = try Identity.read(target), let before = try Identity.read(contents),
              let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target)
        else { throw Failure.fixture }
        func unchanged() throws {
            guard try Identity.read(target) == outer, try Identity.read(contents) == before,
                  try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target) == hash,
                  try files.map({ try Data(contentsOf: $0) }) == profile,
                  BaiduWriter.attempts == 0, !BaiduWriter.attemptedProcessAction else { throw Failure.write }
        }

        let coordinator = InstallCoordinator(runningProcesses: BaiduLab.snapshot, agentProcesses: { [] },
                                             signalAgent: { _, _ in BaiduWriter.processAction() })
        let vendor = VendorInstaller()
        enum Variant { case url, payload, version, delta }
        let alternate = URL(string: "https://example.invalid/preview.zip")!
        func offer(_ variant: Variant) -> UpdateResult {
            let patch = DeltaPatch(fromBuild: "6.0.3.66", url: alternate, format: .myGo)
            return BaiduLab.result(RemoteVersion(
                shortVersion: variant == .version ? "6.3" : remote.shortVersion, version: remote.version,
                downloadURL: variant == .url ? alternate : remote.downloadURL, sourceName: "Vendor",
                vendorInstallerKind: .zip, requiresExactPackageVersion: true,
                nestedArchivePath: variant == .payload ? "Contents/Resources/Other.app" : remote.nestedArchivePath,
                deltas: variant == .delta ? [patch] : []))
        }
        reset()
        defer { reset() }
        for variant in [Variant.url, .payload, .version] {
            let row = offer(variant)
            do {
                _ = try await coordinator.perform(row, route: .vendor, installedPopulation: [row.app],
                                                  digestOnlyAllowed: false, progress: { _ in })
                throw Failure.route
            } catch InPlaceSwap.SwapError.invalidTarget {}
            // The coordinator refuses these before reaching the downloader.
            // Exercise the download entry point independently as well.
            do {
                let unexpected = try await vendor.download(row, population: [row.app], onStage: { _ in })
                try FileManager.default.removeItem(at: unexpected.workDir)
                throw Failure.route
            } catch VendorInstaller.InstallError.packageEditionMismatch {}
            try verify(downloads: 0)
            try unchanged()
        }

        let row = offer(.delta)
        let full = try await vendor.download(row, population: [row.app], onStage: { _ in })
        defer { try? FileManager.default.removeItem(at: full.workDir) }
        guard full.appliedPatch == nil, full.localStash == nil, !full.usedBlockmap else { throw Failure.route }
        try verify(downloads: 1)
        try unchanged()
        print("CASE baidu-acquisition")
    }
}
