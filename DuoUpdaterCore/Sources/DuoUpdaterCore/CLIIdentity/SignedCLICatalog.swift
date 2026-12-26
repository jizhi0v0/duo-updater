import CryptoKit
import Foundation

/// The signing domain is independent of app updates, SSH and vendor
/// signatures. The exact canonical manifest commits to every platform.
struct CLICatalogManifest: Codable, Equatable, Sendable {
    let schema: Int
    let revision: UInt32
    let minimumReader: Int
    let digest: String
    let revoked: [String]

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func digest(_ records: [CLIArtifact]) throws -> String {
        try SHA256.hash(data: encode(records)).map { String(format: "%02x", $0) }.joined()
    }

    func signingBytes() throws -> Data {
        try Data("com.duoupdater.cli-catalog.v1\0".utf8) + Self.encode(self)
    }
}

enum CLICatalogError: Error {
    case invalid, rollback, unsupported, storage, unavailable
}

struct CLICatalogReceipt: Codable, Equatable, Sendable {
    let manifest: CLICatalogManifest
    var signature: Data

    func verify(_ key: Data) throws {
        let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: key)
        guard signature.count == 64, manifest.revoked.count <= 8192,
              try verifier.isValidSignature(signature, for: manifest.signingBytes()),
              LinuxCLIManifest.isSHA256(manifest.digest), manifest.revoked.allSatisfy(LinuxCLIManifest.isSHA256),
              Set(manifest.revoked).count == manifest.revoked.count else { throw CLICatalogError.invalid }
        guard manifest.schema == 1, manifest.minimumReader == 1 else { throw CLICatalogError.unsupported }
        guard manifest.revision > BundledFingerprintIndex.revision else { throw CLICatalogError.rollback }
    }

    /// A revision has one meaning. Re-fetching exactly the same signed
    /// revision may repair a damaged body without replacing the recovery copy.
    func succeeds(_ earlier: Self) -> Bool {
        manifest.revision > earlier.manifest.revision
            && Set(manifest.revoked).isSuperset(of: earlier.manifest.revoked)
    }
}

struct CLICatalogEnvelope: Codable, Sendable {
    static let limit = 8 << 20
    var receipt: CLICatalogReceipt
    let artifacts: [CLIArtifact]

    static func verified(_ bytes: Data, key: Data) throws -> Self {
        guard !bytes.isEmpty, bytes.count <= limit else { throw CLICatalogError.invalid }
        let file = try JSONDecoder().decode(Self.self, from: bytes)
        try file.receipt.verify(key)
        let manifest = file.receipt.manifest
        guard try CLICatalogManifest.encode(file) == bytes,
              try CLICatalogManifest.digest(file.artifacts) == manifest.digest,
              file.artifacts.contains(where: { $0.platform == .linux }),
              file.artifacts.contains(where: { $0.platform == .macOS }) else { throw CLICatalogError.invalid }
        var digests = Set(manifest.revoked)
        let format = LinuxReleaseFingerprint.Format()
        for item in file.artifacts {
            guard digests.insert(item.sha256).inserted else { throw CLICatalogError.invalid }
            try item.validateCatalogEntry(using: format)
        }
        return file
    }
}

extension CLIArtifact {
    /// Reuse the wire limits for both platforms. Only known product IDs
    /// map to display names. A catalog cannot provide a command or URL.
    func validateCatalogEntry(using format: LinuxReleaseFingerprint.Format) throws {
        switch platform {
        case .linux:
            try linuxRelease.validate(using: format)
        case .macOS:
            guard ["arm64", "x86_64", "universal"].contains(architecture),
                  LinuxCLIManifest.isSHA256(sha256), (64...512 * 1024 * 1024).contains(size),
                  version.wholeMatch(of: format.version) != nil,
                  publisher.wholeMatch(of: format.publisher) != nil
            else { throw CLICatalogError.invalid }
        }
    }

    var linuxRelease: LinuxReleaseFingerprint {
        LinuxReleaseFingerprint(publisher: publisher, sha256: sha256, size: size, name: product.name,
                                architecture: architecture, installedVersion: version, installation: "unknown")
    }
}
