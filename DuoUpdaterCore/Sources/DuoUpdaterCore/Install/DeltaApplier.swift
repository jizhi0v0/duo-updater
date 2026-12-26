import Foundation

/// Applies a Sparkle binary patch: installed bundle + `.delta` → the new bundle.
///
/// Sparkle's format is its own and has now changed twice: version 2 (xar/bzip2)
/// → version 3 (Sparkle 2.1, a custom container with lzma) → version 4 (Sparkle
/// 2.7, and the default our bundled tool cuts today — `BinaryDelta info` on one
/// reports `Patch version 4.2`). So the only correct reader is Sparkle's own
/// `BinaryDelta`, and we ship that executable rather than reimplement a format
/// that carries no compatibility promise.
///
/// Reading OLDER patches still works, which is what matters here: we apply what
/// the vendor's feed happens to carry, and that was cut by whatever Sparkle the
/// vendor builds with. Measured on 2.9.6 (2026-09-13) and again on 2.10.0
/// (2026-10-04): patches created at `--version=2`, `3` and `4` each
/// reconstructed the target bundle byte for byte.
///
/// A patch saves download, not disk. Applying one reads the installed bundle and
/// writes a complete replacement into the scratch directory, so the I/O is
/// comparable to unpacking the full archive — measured at **7.5 s for ChatGPT's
/// 1.4 GB bundle** against a 1.9 MB patch. Still a large net win there (the full
/// archive took 120 s to download alone), but a caller should not read "incremental"
/// as "free", and a nearly-full disk can fail the patch route for space.
///
/// The patch is NOT trusted on the strength of having applied cleanly. What it
/// produces is an app bundle like any other, and it goes through exactly the same
/// gates a downloaded archive does — code signature, Team ID, bundle identifier.
/// That is what makes an unverified patch safe to attempt: a tampered one cannot
/// yield a bundle that still carries the vendor's Apple-issued signature.
/// (Confirmed end to end on Keka 1.6.5 → 1.6.7: the patched bundle came out
/// `accepted / source=Notarized Developer ID`, Team 4FG648TM2A.)
public enum DeltaApplier {

    public enum DeltaError: LocalizedError {
        case toolMissing
        case applyFailed(code: Int32, message: String)
        case producedNothing
        case baselineUnreadable
        case baselineMoved(expected: String, found: String)

        public var errorDescription: String? {
            switch self {
            case .toolMissing:
                return "The delta patch tool is missing from this build."
            case .applyFailed(let code, let message):
                let detail = message.isEmpty ? "" : " — \(message)"
                return "Applying the incremental patch failed (exit \(code))\(detail)."
            case .producedNothing:
                return "The incremental patch produced no application bundle."
            case .baselineUnreadable:
                return "Could not read the installed build to apply an incremental patch."
            case .baselineMoved(let expected, let found):
                return "The installed build changed from \(expected) to \(found) while the "
                    + "incremental patch was downloading."
            }
        }
    }

    /// Where `BinaryDelta` lives, or nil when this build doesn't carry it.
    ///
    /// Two homes because two products use this. The menu-bar app finds it inside
    /// its own bundle; `duo`, which is a bare executable with no bundle of its
    /// own, borrows the installed app's copy — the same tool, and the CLI is not
    /// worth a second 1.4 MB universal binary. A build with neither simply has no
    /// delta route and every install takes the full archive.
    /// Test seam: the `BinaryDelta` to run instead of the one `toolURL` finds, so a
    /// route-level test can drive a real child process through the patch route
    /// (`reconstruct` takes no bundle). Production never binds it.
    @TaskLocal static var toolOverride: URL?

    public static func toolURL(bundle: Bundle = .main) -> URL? {
        if let toolOverride { return toolOverride }
        if let embedded = bundle.url(forAuxiliaryExecutable: "BinaryDelta"),
           FileManager.default.isExecutableFile(atPath: embedded.path) {
            return embedded
        }
        let shared = URL(fileURLWithPath:
            "/Applications/DuoUpdater.app/Contents/MacOS/BinaryDelta")
        if FileManager.default.isExecutableFile(atPath: shared.path) { return shared }
        return nil
    }

    /// Whether this build can apply Sparkle patches at all — the gate a caller
    /// checks before choosing the delta route over the full archive.
    public static var isAvailable: Bool { toolURL() != nil }

    /// Whether this build can apply a patch of `format`. MyGo patches are applied
    /// in-process (`MyGoDelta`), so they need no tool.
    public static func canApply(_ format: DeltaFormat) -> Bool {
        switch format {
        case .sparkle: return isAvailable
        case .myGo, .nsh: return true
        }
    }

    /// `BinaryDelta apply <old> <new> <patch>`.
    ///
    /// - Parameters:
    ///   - installedApp: the bundle on disk the patch was cut against. Read only.
    ///   - patch: the downloaded `.delta`.
    ///   - destination: where to write the patched bundle. Must not exist; the
    ///     caller owns it and the scratch directory around it.
    ///
    /// Throws on a non-zero exit or a missing result. Never touches `installedApp`
    /// — a failed patch leaves the running app exactly as it was, which is what
    /// lets the caller fall back to the full download without cleanup.
    ///
    /// Runs to completion even if the calling task is cancelled, so the patch is
    /// never torn down partway. Two reasons, both measured:
    ///
    /// - A killed `BinaryDelta` leaves its temporary diff behind. For each changed
    ///   file Sparkle makes one with `mkstemp` under `NSTemporaryDirectory()`
    ///   (`SUBinaryDeltaCommon.m`, `temporaryFilename`) and deletes it only after a
    ///   successful patch. That directory is the per-user temporary directory, which
    ///   on macOS 27.2 does not follow `TMPDIR`, so nothing of ours can point it at
    ///   the work directory, and nothing of ours removes what a kill leaves there.
    /// - Applying is fast: an 80 MB patch took 0.46 s. Letting it finish costs a
    ///   cancel almost nothing.
    ///
    /// The bundle it writes is `destination`, inside the install's work directory
    /// (`reconstruct` passes `workDir/patched-…`). A cancel that lands during the
    /// patch stops the install right after it, before the bundle gates
    /// (`SignatureVerifier.verifyInstallArtifact` checks first thing).
    public static func apply(
        installedApp: URL,
        patch: URL,
        destination: URL,
        bundle: Bundle = .main
    ) async throws {
        guard let tool = toolURL(bundle: bundle) else { throw DeltaError.toolMissing }

        // Only stderr is used. stdout is drained and dropped rather than sent to
        // `/dev/null`: `ChildProcess` reads both pipes concurrently, so neither can
        // fill its buffer while the other is waited on.
        //
        // Watchdog: `BinaryDelta` reads the whole installed bundle and writes a new
        // one, so a wedged run has no self-imposed bound and the caller is holding
        // an apply permit throughout. SIGTERM at the cap, SIGKILL shortly after if
        // it is ignored — same ladder as `ArchiveExtractor.run`. Ten minutes is
        // deliberately far above the work: the largest patch measured here
        // reconstructs ChatGPT's 1.4 GB bundle in 7.5s, so nothing short of a hang
        // can reach it.
        let outcome = try await ChildProcess.run(
            tool.path, ["apply", installedApp.path, destination.path, patch.path],
            standardOutput: .discard,
            deadline: .init(terminateAfter: .seconds(600), killAfter: .seconds(605)),
            onCancel: .runToCompletion)

        guard outcome.terminationStatus == 0 else {
            let message = String(decoding: outcome.standardError, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\n").last.map(String.init) ?? ""
            throw DeltaError.applyFailed(code: outcome.terminationStatus, message: message)
        }
        guard FileManager.default.fileExists(atPath: destination.path) else {
            throw DeltaError.producedNothing
        }
    }

    /// Verify a downloaded patch and rebuild the app from it — the whole patch
    /// route in one place, so the two installers cannot drift apart. They had
    /// already started to: one borrowed the archive's signature for an unsigned
    /// patch, the other did not.
    ///
    /// Order matters. The baseline is checked first because it is free and it is
    /// the failure that actually happens: the patch is selected during `download`
    /// and applied after an unbounded wait for the apply permit, during which the
    /// app's own updater may have replaced the bundle (ChatGPT does exactly this).
    /// `BinaryDelta` would catch it anyway — it refuses a mismatched source with
    /// exit 1 and writes nothing, verified here — but only after reading a
    /// multi-gigabyte bundle, so catching it up front costs nothing and saves that.
    ///
    /// Then the signature, and only then the patch tool. A file that failed
    /// verification must never reach `apply`.
    ///
    /// - Parameter edPublicKey: the app's `SUPublicEDKey`, for Sparkle patches (a
    ///   MyGo patch carries its own key, `DeltaPatch.publicKey`). When present, a patch
    ///   MUST carry its own signature — never the archive's, which signs different
    ///   bytes and can only fail. When absent the patch is unverified until it
    ///   becomes a bundle, and the caller's code-signature and Team-ID gates carry
    ///   the trust, exactly as they do for any unsigned vendor archive: a tampered
    ///   patch cannot produce a bundle still bearing the vendor's Apple signature.
    static func reconstruct(
        installedApp: URL,
        patch: DeltaPatch,
        patchFile: URL,
        workDir: URL,
        edPublicKey: String?,
        onStage: @escaping @Sendable (InstallStage) -> Void
    ) async throws -> URL {
        if patch.format == .nsh {
            guard let hashes = patch.nshHashes,
                  StagedRelaunch.diskVersionSide(installedApp).marketing == patch.fromBuild
            else { throw DeltaError.baselineUnreadable }
            onStage(.extracting)
            let tar = try await offCooperativePool {
                try NSHDelta.rebuild(installedApp, patch: patchFile, hashes: hashes, workDir: workDir)
            }
            try Task.checkCancellation()
            return try await ArchiveExtractor.extractApp(from: tar, workDir: workDir)
        }
        guard let onDisk = InstalledBuild.read(at: installedApp) else {
            throw DeltaError.baselineUnreadable
        }
        guard onDisk == patch.fromBuild else {
            throw DeltaError.baselineMoved(expected: patch.fromBuild, found: onDisk)
        }

        // Each format has its own key. `SUPublicEDKey` signs Sparkle patches; a
        // MyGo patch is signed with the vendor's MyGo key, which the recipe states
        // and the patch carries. Either way, a key present means a valid
        // signature is required.
        let key = patch.format == .sparkle ? edPublicKey : patch.publicKey
        if let key, !key.isEmpty {
            onStage(.verifyingSignature)
            // Reads and hashes the whole patch, and until this function became
            // async all of it ran inside the callers' `offCooperativePool` hop —
            // so the read and the check stay on Dispatch.
            let signature = patch.edSignature, format = patch.format
            try await offCooperativePool {
                let bytes = try Data(contentsOf: patchFile, options: .mappedIfSafe)
                // Sparkle signs the file; MyGo signs its SHA-256 (`update.Verify`).
                switch format {
                case .nsh: throw DeltaError.baselineUnreadable
                case .sparkle:
                    try SignatureVerifier.verifyEdSignature(
                        fileData: bytes, signatureBase64: signature, publicKeyBase64: key)
                case .myGo:
                    try SignatureVerifier.verifyMyGoSignature(
                        fileData: bytes, signatureBase64: signature, publicKeyBase64: key)
                }
            }
        }

        onStage(.extracting)
        let destination = workDir
            .appendingPathComponent("patched-\(installedApp.lastPathComponent)")
        // A leftover here is a whole reconstructed bundle.
        await removeItemOffCooperativePool(at: destination)
        switch patch.format {
        case .nsh: throw DeltaError.baselineUnreadable
        case .sparkle:
            try await apply(installedApp: installedApp, patch: patchFile, destination: destination)
        case .myGo:
            // Reads the installed bundle and writes a whole new one, like
            // `BinaryDelta` does, so it stays off the cooperative pool.
            let from = patch.fromBuild, to = patch.toVersion
            try await offCooperativePool {
                try MyGoDelta.apply(
                    patchFile: patchFile, from: from, to: to,
                    installedApp: installedApp, destination: destination)
            }
        }
        return destination
    }

    /// The patch that upgrades `app` as it stands right now, or nil when none of
    /// the published patches match.
    ///
    /// Matched on `CFBundleVersion`, because that is the number Sparkle cuts
    /// patches against (`sparkle:deltaFrom` carries `sparkle:version`). Apps whose
    /// marketing and build numbers differ — Keka 1.6.5 is build 5715, ChatGPT
    /// 26.818.41705 is build 6971 — would match nothing, or worse the wrong thing,
    /// on the marketing string.
    ///
    /// A miss is ordinary, not an error: vendors publish a handful of patches per
    /// release (5, 8, 13 on the feeds measured here), so anyone who skipped a few
    /// versions simply takes the full archive.
    ///
    /// MyGo cuts patches against the app's version, which `mygo build` writes
    /// into both `CFBundleShortVersionString` and `CFBundleVersion`, so the build
    /// number is the right key for it too.
    public static func patch(for app: InstalledApp, in remote: RemoteVersion) -> DeltaPatch? {
        remote.deltas.first {
            $0.fromBuild == ($0.format == .nsh ? app.shortVersion : app.buildVersion)
        }
    }
}

/// Marks a failure that happened on the incremental-patch route and is therefore
/// recoverable by retrying with the full archive.
///
/// A distinct type rather than a flag because it decides whether an install gets a
/// second attempt: only failures wrapped in this are retried, so a genuine gate
/// failure on the full route still stops the install instead of looping.
/// Whether a failure on the patch route is worth retrying with the full archive.
///
/// The delta route's premise is that anything that goes wrong applying a patch
/// is recoverable by taking the full download instead — true for the TRUST gates
/// (a bad patch really can produce a bundle whose signature is broken while the
/// full archive's is fine) and false for the LIVENESS gates. An OS floor or a
/// missing architecture slice is a property of the VERSION, not of how its bytes
/// arrived: the full archive carries the same bundle and is refused for the same
/// reason. Retrying buys the user a second, full-size download — hundreds of
/// megabytes for a large app — and the identical refusal.
///
/// Lives here rather than inline in the two installers so both classify the same
/// way and the rule can be tested without running an install.
///
/// A cancellation is never worth retrying. The caller stopped the install, so the
/// full archive would be fetched only to be stopped too, and the retry would
/// start a second download the user did not ask for. The installers rethrow it as
/// itself, so `InstallCoordinator` (which catches `DeltaRouteFailure` alone) lets
/// it through.
public func deltaRouteFailureIsWorthRetrying(_ error: Error) -> Bool {
    if error is CancellationError || error is AutomaticInstall.Deferred { return false }
    // The installed copy's signing and who owns it, not the patch: the full
    // archive meets the same refusal at the same swap.
    if error is UnanchoredElevatedInstallError { return false }
    if case VendorInstaller.InstallError.deskPortNeedsManualUpdate = error { return false }
    // A running process refuses the full archive's swap just the same.
    if error is NestedAppRunningError || error is AppMustQuitBeforeUpdate { return false }
    guard let verify = error as? SignatureVerifier.VerifyError else { return true }
    switch verify {
    case .unsupportedSystemVersion, .unrunnableArchitecture, .architectureDowngrade:
        // Same shape as gate 5/6: which slices a bundle was built with is a
        // property of the VERSION, so the full archive carries the identical
        // set and would be refused for the identical reason (issue #196).
        return false
    case .bundleVersionDowngrade, .bundleVersionMissing:
        // Not a broken patch: gate 7 runs after gate 2 has verified the rebuilt
        // bundle's seal, so this is a whole vendor build that is older than the
        // installed one. The feed entry is wrong, not the bytes, and the full
        // archive comes from the same entry. Retrying only spends the download.
        return false
    case .noTeamIdentifierOrUpdateKey:
        // A property of the INSTALLED copy (no Team ID and no update key), read
        // before anything is extracted: the full archive is refused identically.
        return false
    case .edSignatureMissing, .edSignatureInvalid, .myGoSignatureMissing, .myGoSignatureInvalid,
         .codeSignatureInvalid,
         .noTeamIdentifier, .teamIdentifierMismatch,
         .noBundleIdentifier, .bundleIdentifierMismatch,
         .signingKindChanged, .designatedRequirementNotSatisfied, .updateKeyRemoved:
        return true
    // NSH signed manifests authenticate the patch by its published digest.
    case .publishedDigestMissing, .publishedDigestMismatch, .teamIdentifierAppeared,
         .notAdHocSigned, .infoPlistIdentifierMismatch, .infoPlistVersionMismatch:
        return true
    }
}

public struct DeltaRouteFailure: LocalizedError {
    public let underlying: Error
    /// Bytes the abandoned patch attempt already pulled over the network.
    ///
    /// Carried so the retry can add them to its own total. Without this the ledger
    /// records only the fallback's download and silently under-counts exactly the
    /// failed-delta case — biasing the one dataset used to judge whether the patch
    /// route is worth keeping.
    public let bytesSpent: Int64

    public init(underlying: Error, bytesSpent: Int64 = 0) {
        self.underlying = underlying
        self.bytesSpent = bytesSpent
    }

    /// Reads as the underlying problem: if the fallback also fails, the user should
    /// see what actually went wrong, not that a patch was tried first.
    public var errorDescription: String? {
        (underlying as? LocalizedError)?.errorDescription
            ?? underlying.localizedDescription
    }
}
