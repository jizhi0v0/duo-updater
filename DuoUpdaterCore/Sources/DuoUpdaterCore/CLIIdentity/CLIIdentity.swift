import Foundation

/// Stable keys for the first catalog, which shipped without product IDs.
/// Only the authenticated catalog uses this migration. A discovered file's
/// name and a publisher's account are never product evidence.
public enum CLIProduct: String, CaseIterable, Codable, Sendable, Identifiable {
    case amp, antigravity = "antigravity-cli", atuin, biome, boat, bun
    case claudeCode = "claude-code", codex, deno, douyin = "douyin-open-cli"
    case ghcup, geminiAPI = "gemini-api", graff, helm, herdr, hysteria = "hysteria-2"
    case kido, leaf, lorca, lore, luvus, multica, nui, ob, obg, opencode, starship
    case fx, vitePlus = "vite-plus", flyctl, imgCLI = "img-cli", mise, rustup, uv, zoxide

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .amp: "Amp"
        case .antigravity: "Antigravity CLI"
        case .atuin: "Atuin"
        case .biome: "Biome"
        case .boat: "Boat"
        case .bun: "Bun"
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .deno: "Deno"
        case .douyin: "Douyin Open CLI"
        case .ghcup: "GHCup"
        case .geminiAPI: "Gemini API CLI"
        case .graff: "Graff"
        case .helm: "Helm"
        case .herdr: "Herdr"
        case .hysteria: "Hysteria 2"
        case .kido: "Kido"
        case .leaf: "Leaf"
        case .lorca: "Lorca"
        case .lore: "Lore"
        case .luvus: "Luvus"
        case .multica: "Multica"
        case .nui: "NanoUI"
        case .ob: "Obelus ob"
        case .obg: "Obelus obg"
        case .opencode: "OpenCode"
        case .starship: "Starship"
        case .fx: "Vercel fx"
        case .vitePlus: "Vite+"
        case .flyctl: "flyctl"
        case .imgCLI: "img-cli"
        case .mise: "mise"
        case .rustup: "rustup"
        case .uv: "uv"
        case .zoxide: "zoxide"
        }
    }
}

public struct CLIArtifact: Equatable, Codable, Sendable {
    public enum Platform: String, Codable, Sendable { case linux, macOS }

    public let product: CLIProduct
    public let platform: Platform
    public let architecture: String
    public let version: String
    public let sha256: String
    public let size: Int
    public let publisher: String
}

/// A catalog lookup can identify bytes. It never returns a command, path
/// or permission to run an installer. Conflicting records stay isolated
/// even if a third record repeats the first.
struct FingerprintStore: Sendable {
    private(set) var artifacts: [String: CLIArtifact] = [:]
    private(set) var conflicts = Set<String>()

    init(_ records: [CLIArtifact]) {
        for item in records {
            let key = item.sha256
            if conflicts.contains(key) { continue }
            if let prior = artifacts[key], prior != item {
                conflicts.insert(key)
                artifacts[key] = nil
            } else {
                artifacts[key] = item
            }
        }
    }

    func match(sha256: String, platform: CLIArtifact.Platform, architecture: String, size: Int) -> CLIArtifact? {
        guard let record = artifacts[sha256], record.platform == platform,
              record.architecture == architecture, record.size == size else { return nil }
        return record
    }
}

/// Recognition is independent of the provider's install and update decisions.
public enum CLIIdentification: Equatable, Codable, Sendable {
    case exact(CLIArtifact)
    case signature(CLIProduct, version: String?)
    case manager(CLIProduct, version: String?)
    case associated(CLIProduct)
    case conflict

    public var product: CLIProduct? {
        switch self {
        case .exact(let record): record.product
        case .signature(let product, _), .manager(let product, _), .associated(let product): product
        case .conflict: nil
        }
    }

    public var version: String? {
        switch self {
        case .exact(let record): record.version
        case .signature(_, let version), .manager(_, let version): version
        case .associated, .conflict: nil
        }
    }

    static func resolve(artifact: CLIArtifact?, native: Self?, association: CLIProduct? = nil) -> Self? {
        if let artifact {
            if let native, native.product != artifact.product { return .conflict }
            return .exact(artifact)
        }
        return native ?? association.map(Self.associated)
    }
}
