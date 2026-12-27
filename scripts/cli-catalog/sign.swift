import CryptoKit
import Foundation

// Run in the restricted signer, with a separately approved SHA-256 of
// the complete input. A rehearsal uses a throwaway in-memory key. The
// signer never obtains a release key from the repository or arguments.
enum SigningError: Error { case usage, approval, format, key }

func canonical(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func publish() throws {
    let args = CommandLine.arguments
    guard args.count == 5 else { throw SigningError.usage }
    let input = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    guard sha256(input) == args[2] else { throw SigningError.approval }
    guard let approved = try JSONSerialization.jsonObject(with: input) as? [String: Any],
          Set(approved.keys) == ["artifacts", "revision", "revoked"],
          let revision = approved["revision"] as? UInt32, revision > 4,
          let revoked = approved["revoked"] as? [String], revoked.count <= 8192,
          let records = approved["artifacts"] as? [[String: Any]],
          Set(records.compactMap({ $0["platform"] as? String })) == ["macOS", "linux"]
    else { throw SigningError.format }
    let hashes = records.compactMap { $0["sha256"] as? String } + revoked
    guard Set(hashes).count == records.count + revoked.count,
          hashes.allSatisfy({ $0.count == 64 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } })
    else { throw SigningError.format }
    let manifest: [String: Any] = ["schema": 1, "revision": revision, "minimumReader": 1,
                                   "revoked": revoked, "digest": sha256(try canonical(records))]
    let key: Curve25519.Signing.PrivateKey
    if args[3] == "--rehearse" {
        key = Curve25519.Signing.PrivateKey()
    } else {
        guard let bytes = try FileHandle.standardInput.read(upToCount: 33), bytes.count == 32 else { throw SigningError.key }
        key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
        guard key.publicKey.rawRepresentation.base64EncodedString() == args[3] else { throw SigningError.key }
    }
    let message = try Data("com.duoupdater.cli-catalog.v1\0".utf8) + canonical(manifest)
    let signature = try key.signature(for: message)
    guard key.publicKey.isValidSignature(signature, for: message) else { throw SigningError.key }
    let receipt: [String: Any] = ["manifest": manifest, "signature": signature.base64EncodedString()]
    let envelope = try canonical(["receipt": receipt, "artifacts": records])
    guard envelope.count <= 8 << 20 else { throw SigningError.format }
    try envelope.write(to: URL(fileURLWithPath: args[4]), options: .withoutOverwriting)
    print(key.publicKey.rawRepresentation.base64EncodedString())
}

do {
    try publish()
} catch {
    FileHandle.standardError.write(Data("Catalog signing refused.\n".utf8))
    exit(EXIT_FAILURE)
}
