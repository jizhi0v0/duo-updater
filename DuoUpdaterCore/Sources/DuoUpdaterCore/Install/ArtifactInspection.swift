import Foundation

/// Download one vendor or GitHub installer and read what it turns out to be,
/// the way the install route reads it, on a machine where the app is not
/// installed.
///
/// This is what `duo verify-install` runs for every recipe that names an
/// installer. `duo verify` stops at the URL (a HEAD at most), so anything only
/// the downloaded bytes can show is invisible to it: WorkBuddy CN shipped every
/// build from 5.5.4 (2026-09-16) under a new bundle id, and the sweep stayed
/// green for three weeks until #1030.
///
/// The steps are production's own — `Downloader`, `VendorInstaller.unpackVerified`
/// (published digests, MyGo signature, `ContentsPayload`, installer stub),
/// `SignatureVerifier.verifyPublishedDigest` and `verifyCodeSignature`. What it
/// cannot run is every gate that compares against an installed copy (Team, bundle
/// id, architecture downgrade); it records what those gates would read instead,
/// in `Identity`, for the caller to compare with what it expects.
public enum ArtifactInspection {

    /// What the identity gates read off a downloaded bundle.
    public struct Identity: Codable, Sendable, Equatable {
        /// `kSecCodeInfoIdentifier` — what gate 4 compares.
        public var signedIdentifier: String?
        /// `CFBundleIdentifier`, which is what recipes are keyed by.
        public var bundleIdentifier: String?
        /// What gate 3 compares. Nil for an ad-hoc signature.
        public var teamIdentifier: String?
        public var shortVersion: String?
        public var bundleVersion: String?
        /// The main executable's slices, as `arm64` / `x86_64`.
        public var architectures: [String]
        public var minimumSystemVersion: String?
        /// `SUPublicEDKey` when the bundle carries one.
        public var sparklePublicKey: String?
        /// `SUFeedURL` when the bundle carries one — the feed a copy of this
        /// download would be updated from.
        public var sparkleFeedURL: String?

        public init(
            signedIdentifier: String?, bundleIdentifier: String?, teamIdentifier: String?,
            shortVersion: String?, bundleVersion: String?, architectures: [String],
            minimumSystemVersion: String?, sparklePublicKey: String?, sparkleFeedURL: String? = nil
        ) {
            self.signedIdentifier = signedIdentifier
            self.bundleIdentifier = bundleIdentifier
            self.teamIdentifier = teamIdentifier
            self.shortVersion = shortVersion
            self.bundleVersion = bundleVersion
            self.architectures = architectures
            self.minimumSystemVersion = minimumSystemVersion
            self.sparklePublicKey = sparklePublicKey
            self.sparkleFeedURL = sparkleFeedURL
        }
    }

    /// Where an inspection stopped.
    public enum Stage: String, Codable, Sendable {
        case resolve, download, content, checksum, unpack, signature
    }

    public struct Failure: Error, Sendable {
        public let stage: Stage
        public let message: String
        /// What came over the network before it stopped; zero before the download
        /// finished.
        public let bytes: Int64
        /// The status a server refused the download with, when that is why it
        /// stopped — which says the installer link is wrong, not the network.
        public var httpStatus: Int? = nil
    }

    /// Static hints for the public installer report. Keep names and paths out
    /// of the report; a directory alone cannot establish process ownership.
    public struct NestedAppScan: Codable, Equatable, Sendable {
        public let candidates: Int
        public let complete: Bool
    }

    public struct Inspected: Sendable {
        public let bytes: Int64
        public let finalHost: String?
        public let kind: VendorInstallerKind
        /// The app routes. Nil for a package.
        public let identity: Identity?
        /// The pkg route: the Team of the package's Developer ID Installer
        /// certificate, which is what its gate 3 compares.
        public let packageTeamIdentifier: String?
        /// Things that were not checked, said out loud.
        public let notes: [String]
        /// Inspection reports drift; it never authorizes an installation. A
        /// changed Sparkle key is actionable even when the code seal is valid.
        public var warnings: [String] = []
        public var sparkleSignatureVerified: Bool = false
        /// Nil for packages and interactive installers, whose contents do not
        /// describe the application we would replace.
        public var nestedApps: NestedAppScan?
    }

    /// Download `remote`'s installer into `workDir` (which the caller owns and
    /// removes) and read it. `bundleName` names the bundle a `ContentsPayload`
    /// assembles — production takes it from the installed copy.
    public static func inspect(
        _ remote: RemoteVersion, bundleName: String, workDir: URL,
        sparklePublicKey: String? = nil, expectedBundleID: String? = nil
    ) async -> Result<Inspected, Failure> {
        guard let url = remote.downloadURL,
              remote.vendorInstallerKind != nil || remote.sourceName == "Sparkle" else {
            return .failure(Failure(stage: .download, message: "no installer resolved", bytes: 0))
        }
        let downloader = Downloader(destinationDir: workDir, purpose: .other) { _ in }
        let archive: URL
        // Every attempt's bytes, the web pages `fetchArchive` threw away included.
        var bytes: Int64 = 0
        do {
            // A web page where the archive should be is fetched again, as
            // `VendorInstaller.download` does (corkmac.app, #1372).
            let downloaded = try await VendorInstaller.fetchArchive(
                maxAttempts: VendorInstaller.htmlBodyMaxAttempts
            ) {
                defer { bytes += downloader.bytesDownloaded }
                return try await downloader.download(url, headers: remote.downloadHeaders)
            }
            if let declaredKind = remote.vendorInstallerKind,
               !(declaredKind == .pkg && downloaded.pathExtension.lowercased() == "dmg") {
                archive = try VendorInstaller.normalizedArchive(downloaded, kind: declaredKind, workDir: workDir)
            } else {
                // Sparkle classifies the actual downloaded filename, after
                // redirects and Content-Disposition, just like its production
                // installer. HandBrake's enclosure is rotation.php → .dmg.
                archive = downloaded
            }
        } catch VendorInstaller.InstallError.htmlInsteadOfArchive {
            return .failure(Failure(
                stage: .content,
                message: VendorInstaller.InstallError.htmlInsteadOfArchive.localizedDescription,
                bytes: bytes))
        } catch {
            var failure = Failure(
                stage: .download, message: error.localizedDescription, bytes: bytes)
            if let downloadError = error as? Downloader.DownloadError {
                switch downloadError {
                case .httpStatus(let status), .httpStatusAfter(let status, _):
                    failure.httpStatus = status
                default:
                    break
                }
            }
            return .failure(failure)
        }
        func failure(_ stage: Stage, _ error: Error) -> Result<Inspected, Failure> {
            .failure(Failure(stage: stage, message: error.localizedDescription, bytes: bytes))
        }
        guard let kind = remote.vendorInstallerKind ?? installerKind(for: archive) else {
            return .failure(Failure(stage: .content,
                message: "unsupported downloaded installer format", bytes: bytes))
        }

        var archiveWarnings: [String] = []
        var sparkleSignatureVerified = false
        if let key = sparklePublicKey {
            do {
                let check = try await offCooperativePool {
                    let data = try Data(contentsOf: archive, options: .mappedIfSafe)
                    return Self.sparkleArchiveSignature(
                        data: data, signature: remote.edSignature, publicKey: key)
                }
                archiveWarnings = check.warnings
                sparkleSignatureVerified = check.verified
            } catch {
                return failure(.signature, error)
            }
        }
        if kind == .pkg || remote.sparklePackageEnclosure {
            if remote.requiresMatchingSparkleBuild {
                return .failure(Failure(stage: .content,
                    message: "the update needs an app archive to verify its advertised build", bytes: bytes))
            }
            let result = await inspectPackage(
                archive, remote: remote, kind: kind, bytes: bytes,
                finalHost: downloader.finalHost, bundleName: bundleName, workDir: workDir)
            if case .success(var inspected) = result {
                inspected.warnings = archiveWarnings
                inspected.sparkleSignatureVerified = sparkleSignatureVerified
                return .success(inspected)
            }
            return result
        }

        // The digest-only route's proof of origin runs before anything is
        // unpacked, as `VendorInstaller.applyVerified` runs it.
        if remote.installTrust == .publishedDigestOnly {
            let expected = remote.expectedSHA256
            do {
                _ = try await offCooperativePool {
                    try SignatureVerifier.verifyPublishedDigest(of: archive, expected: expected)
                }
            } catch { return failure(.checksum, error) }
        }

        let download = DownloadedUpdate(
            archiveURL: archive, bytesDownloaded: bytes, workDir: workDir,
            finalHost: downloader.finalHost)
        let app: URL
        do {
            app = try await VendorInstaller.unpackVerified(
                remote, download: download, bundleName: bundleName,
                recipeBundleID: expectedBundleID,
                expectedBundleID: remote.requiresMatchingSparkleBuild ? expectedBundleID : nil,
                onStage: { _ in }, vetStub: stubSealVerifies)
        } catch VendorInstaller.InstallError.checksumMismatch {
            return failure(.checksum, VendorInstaller.InstallError.checksumMismatch)
        } catch let error as SignatureVerifier.VerifyError {
            // The MyGo signature and an installer stub's seal both land here.
            return failure(.signature, error)
        } catch {
            return failure(.unpack, error)
        }

        do {
            let (identity, bundleWarnings, nestedApps) = try await offCooperativePool {
                () throws -> (Identity, [String], NestedAppScan?) in
                if let installerApp = remote.vendorInstallerApp {
                    _ = try installerApp.verify(app, version: remote.shortVersion)
                } else {
                    try SignatureVerifier.verifyCodeSignature(appAt: app)
                }
                try VendorInstaller.verifyOfferedPackage(
                    app: app, remote: remote, expectedBundleID: expectedBundleID)
                try SignatureVerifier.verifyOfferedSparkleBuild(downloadedApp: app, remote: remote)
                let identity = try identity(of: app)
                // Attribute map drift only to Anthropic's Apple-anchored Developer ID.
                let isClaudeZIP = kind == .zip
                    && identity.bundleIdentifier == ClaudeDesktopChannel.bundleID
                    && CLIToolTrust.signature(
                        of: app, teamIdentifier: ClaudeDesktopChannel.teamIdentifier,
                        signingIdentifier: ClaudeDesktopChannel.bundleID) == .vendor
                let warnings = isClaudeZIP
                    ? ClaudeDesktopChannel.installerWarnings(
                        asar: app.appendingPathComponent("Contents/Resources/app.asar"),
                        version: identity.shortVersion)
                    : []
                return (identity, warnings, remote.vendorInstallerApp == nil ? scanNestedApps(in: app) : nil)
            }
            let notes = remote.sourceName == "Sparkle" && sparklePublicKey == nil
                ? ["sparkleArchiveSignatureNotChecked: no previously audited key — "
                   + "this run establishes package identity, not signing-key continuity"] : []
            return .success(Inspected(
                bytes: bytes, finalHost: downloader.finalHost, kind: kind,
                identity: identity, packageTeamIdentifier: nil, notes: notes,
                warnings: archiveWarnings + bundleWarnings, sparkleSignatureVerified: sparkleSignatureVerified,
                nestedApps: nestedApps))
        } catch { return failure(.signature, error) }
    }

    /// The same archive suffixes `ArchiveExtractor` accepts, plus flat pkgs.
    /// Consult the downloaded file URL: an enclosure can be a redirect endpoint.
    public static func installerKind(for archive: URL) -> VendorInstallerKind? {
        switch archive.pathExtension.lowercased() {
        case "zip": return .zip
        case "dmg": return .dmg
        case "pkg": return .pkg
        case "gz", "bz2", "xz", "tar", "tbz", "tgz": return .tarGz
        default: return nil
        }
    }

    static func sparkleArchiveSignature(
        data: Data, signature: String?, publicKey: String
    ) -> (warnings: [String], verified: Bool) {
        do {
            try SignatureVerifier.verifyEdSignature(
                fileData: data, signatureBase64: signature, publicKeyBase64: publicKey)
            return ([], true)
        } catch {
            // Continue reading identity to distinguish a legitimate rotation
            // from an unrelated signer. This never authorizes an installation.
            return (["sparkleArchiveSignatureChanged: the archive does not verify with the "
                + "previously recorded or audited Sparkle key — existing copies "
                + "may need a signing-key transition (\(error.localizedDescription))"], false)
        }
    }

    /// `vetStub` with no installed Team to hold an installer stub to: its seal
    /// must still verify, and the payload is then read like any other. Outside
    /// any `async` body because it only runs in `unpackVerified`'s off-pool hop.
    private static func stubSealVerifies(_ stub: URL) throws {
        try SignatureVerifier.verifyCodeSignature(appAt: stub)
    }

    /// Inspect the already verified payload once, before its scratch directory
    /// disappears. Count outermost app directories only. Match the broad path
    /// exclusions of NestedAppGuard; activation policy, agent arguments and
    /// parent lifetimes still require a live check. Keep large trees bounded.
    static func scanNestedApps(in app: URL, entryLimit: Int = 20_000) -> NestedAppScan {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var complete = true
        guard let root = try? app.resourceValues(forKeys: keys),
              root.isDirectory == true, root.isSymbolicLink == false,
              let walker = FileManager.default.enumerator(
                at: app, includingPropertiesForKeys: Array(keys), options: [],
                errorHandler: { _, _ in complete = false; return false })
        else { return NestedAppScan(candidates: 0, complete: false) }

        var candidates = 0
        var remaining = entryLimit
        for case let url as URL in walker {
            guard remaining > 0, let values = try? url.resourceValues(forKeys: keys) else {
                complete = false
                break
            }
            remaining -= 1
            guard values.isDirectory == true, values.isSymbolicLink == false else { continue }
            let name = url.lastPathComponent
            if name.hasSuffix(".app") {
                candidates += 1
                walker.skipDescendants()
            } else if name.hasSuffix(".framework") || name.hasSuffix(".xpc") || name.hasSuffix(".appex") {
                walker.skipDescendants()
            } else if walker.level == 2 || walker.level == 3 {
                let relative = url.pathComponents.suffix(walker.level).joined(separator: "/")
                if relative == "Contents/Frameworks" || relative == "Contents/Library/LoginItems" {
                    walker.skipDescendants()
                }
            }
        }
        return NestedAppScan(candidates: candidates, complete: complete)
    }

    /// Read the identity of a bundle on disk. Blocking; callers stay off the pool.
    static func identity(of app: URL) throws -> Identity {
        let plistURL = BundleLayout.infoPlistURL(for: app, fileManager: .default)
        let plist = (try? Data(contentsOf: plistURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        } ?? [:]
        let archs = SignatureVerifier.executableArchitectures(ofAppAt: app).map { arch -> String in
            switch arch {
            case NSBundleExecutableArchitectureARM64: return "arm64"
            case NSBundleExecutableArchitectureX86_64: return "x86_64"
            default: return String(arch)
            }
        }.sorted()
        let bundleID = plist["CFBundleIdentifier"] as? String
        return Identity(
            signedIdentifier: try SignatureVerifier.signingIdentifier(at: app),
            bundleIdentifier: bundleID,
            teamIdentifier: try SignatureVerifier.teamIdentifier(at: app),
            shortVersion: FeishuBuild.version(in: app, bundleID: bundleID)
                ?? plist["CFBundleShortVersionString"] as? String,
            bundleVersion: plist["CFBundleVersion"] as? String,
            architectures: archs,
            minimumSystemVersion: SignatureVerifier.declaredMinimumSystemVersion(ofAppAt: app),
            sparklePublicKey: SignatureVerifier.embeddedEdPublicKey(at: app),
            sparkleFeedURL: (plist["SUFeedURL"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The pkg route's own gates, as far as they go without an installed copy:
    /// the published digests over the download, then `pkgutil --check-signature`.
    /// Disk images use the same package selection as the interactive route.
    private static func inspectPackage(
        _ archive: URL, remote: RemoteVersion, kind: VendorInstallerKind,
        bytes: Int64, finalHost: String?, bundleName: String, workDir: URL
    ) async -> Result<Inspected, Failure> {
        do {
            if let expected = remote.expectedSHA512 {
                try await offCooperativePool {
                    try VendorInstaller.verifyChecksum(archive, expectedBase64: expected)
                }
            }
            if let expected = remote.expectedSHA256 {
                try await offCooperativePool {
                    try VendorInstaller.verifySHA256(archive, expectedHex: expected)
                }
            }
        } catch {
            return .failure(Failure(stage: .checksum, message: error.localizedDescription, bytes: bytes))
        }
        let package: URL
        if isFlatPackage(archive) {
            package = archive
        } else if archive.pathExtension.lowercased() == "dmg" {
            do {
                package = try await PackageInstaller().resolveInstaller(
                    from: archive, workDir: workDir,
                    installedApp: workDir.appendingPathComponent(bundleName + ".app"))
            } catch {
                return .failure(Failure(stage: .unpack, message: error.localizedDescription, bytes: bytes))
            }
        } else {
            return .success(Inspected(
                bytes: bytes, finalHost: finalHost, kind: kind, identity: nil,
                packageTeamIdentifier: nil,
                notes: ["not a flat package — the package inside it was not opened"]))
        }
        let signature = await PackageInstaller.packageSignature(of: package)
        guard signature.isValid else {
            return .failure(Failure(
                stage: .signature, message: "pkgutil --check-signature rejected the package",
                bytes: bytes))
        }
        return .success(Inspected(
            bytes: bytes, finalHost: finalHost, kind: kind, identity: nil,
            packageTeamIdentifier: signature.teamIdentifier, notes: []))
    }

    /// A flat package is a xar archive, which starts with `xar!`.
    private static func isFlatPackage(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("xar!".utf8)
    }
}
