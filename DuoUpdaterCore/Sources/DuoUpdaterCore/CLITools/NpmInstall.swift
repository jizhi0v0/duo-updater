import Foundation

/// One package installed with `npm install -g`, identified by **where it is**:
/// `<prefix>/lib/node_modules/<name>` (or `@scope/name`). The same package under
/// two node versions is two installs, each updated by its own prefix's npm.
///
/// Only packages that put a command on `PATH` — a `bin` in their `package.json`
/// — are listed: a global library (`docx`, 2026-10-01 on this Mac) is nothing a
/// user runs, and npm's own `npm` and `corepack` ship with node itself.
/// `@anthropic-ai/claude-code` has its own group (`ClaudeCode*`).
///
/// A package `bun add -g` installed is read into the same shape (`BunPackages`):
/// it comes from the same registry and is checked by the same rules, and `bun`
/// says which bun installs it instead of the prefix's npm.
public struct NpmInstall: Sendable, Equatable, Codable {

    /// The package directory.
    public let path: String
    /// The name npm installed it under: the directory's, `@scope/name` for a
    /// scoped package. What `npm install -g <name>@<version>` would replace.
    public let name: String
    /// `package.json`'s `version`.
    public let version: String?
    /// `package.json`'s `name`. Differs from `name` only for an alias install
    /// (`npm i -g foo@npm:bar`), whose registry package is this one.
    public let manifestName: String?
    public let prefix: NodePrefix
    public let runtime: NpmRuntime
    /// Where the package directory links to, when it is a symlink: what
    /// `npm link` and `npm install -g ./dir` leave — a working copy, not a
    /// registry release.
    public let linkTarget: String?
    /// `package.json`'s `repository`, as written (a URL or a `github:` shorthand).
    public let repository: String?
    /// A registry other than npm's own, configured for this package.
    public let customRegistry: CustomRegistry?
    /// The package's own update command, for the packages that have one.
    public let ownUpdate: NpmOwnUpdate?
    /// The npmrc whose `prefix=` names another prefix than this one: where a
    /// bare `npm i -g` from this prefix's npm would install (`NpmScanner.npmrcPrefixElsewhere`).
    public let npmrcPrefixElsewhere: String?
    /// The bun that installed it, for a package of bun's global install; nil for
    /// npm's.
    public let bun: BunManager?
    /// For a package of pnpm's or Yarn's global install: which copy changes it,
    /// and where its specifier is kept. nil for npm's and bun's.
    public let global: GlobalInstall?
    /// What the package manager's global `package.json` asks for it (`^1.5.0`,
    /// `1.5.0`), for the managers that keep one — bun's, pnpm's, Yarn's; nil for npm's, which
    /// records none (npm's `update` docs: a global package's `wanted` is
    /// `latest`). An exact version is the user's pin (`NpmPin`).
    public let specifier: String?

    /// The `registry` (or `@scope:registry`) an npmrc sets, and in which file.
    /// Only that key is read — never an auth token.
    public struct CustomRegistry: Sendable, Equatable, Codable {
        public let url: String
        public let file: String
    }

    public init(
        path: String, name: String, version: String?, manifestName: String?, prefix: NodePrefix,
        runtime: NpmRuntime, linkTarget: String? = nil, repository: String? = nil,
        customRegistry: CustomRegistry? = nil, ownUpdate: NpmOwnUpdate? = nil, npmrcPrefixElsewhere: String? = nil,
        bun: BunManager? = nil, global: GlobalInstall? = nil, specifier: String? = nil
    ) {
        self.path = path
        self.name = name
        self.version = version
        self.manifestName = manifestName
        self.prefix = prefix
        self.runtime = runtime
        self.linkTarget = linkTarget
        self.repository = repository
        self.customRegistry = customRegistry
        self.ownUpdate = ownUpdate
        self.npmrcPrefixElsewhere = npmrcPrefixElsewhere
        self.bun = bun
        self.global = global
        self.specifier = specifier
    }

    func with(runtime: NpmRuntime) -> NpmInstall {
        NpmInstall(
            path: path, name: name, version: version, manifestName: manifestName, prefix: prefix, runtime: runtime,
            linkTarget: linkTarget, repository: repository, customRegistry: customRegistry, ownUpdate: ownUpdate,
            npmrcPrefixElsewhere: npmrcPrefixElsewhere, bun: bun, global: global, specifier: specifier)
    }
}

/// Where a package of pnpm's or Yarn's global install lives, and the copy of the
/// tool that changes it (`GlobalPackageManager`).
public struct GlobalInstall: Sendable, Equatable, Codable {
    public let tool: GlobalPackageManager.Tool
    /// The copy that would run the update; nil when none on disk fits this
    /// install (`GlobalPackageManagers.pick`).
    public let manager: GlobalPackageManager?
    /// pnpm's home (its `PNPM_HOME`), or Yarn's global folder.
    public let home: String
    /// The `package.json` whose `dependencies` name the package: pnpm's global
    /// project, Yarn's global folder's.
    public let manifest: String
    /// pnpm 11 and later: a project per package (`global/v11/<hash>`), which
    /// `pnpm add -g` replaces and `pnpm update -g <name>@<version>` leaves as it
    /// is (measured 2026-10-13, 11.28.4 and 12.9.1). pnpm 10's one shared
    /// project (`global/5`) is updated in place.
    public let isolated: Bool

    public init(tool: GlobalPackageManager.Tool, manager: GlobalPackageManager?, home: String, manifest: String, isolated: Bool) {
        self.tool = tool
        self.manager = manager
        self.home = home
        self.manifest = manifest
        self.isolated = isolated
    }
}

/// The bun binary that manages a package of bun's global install, and whether it
/// may be run (the trust rule: Oven's Team ID, no quarantine).
public struct BunManager: Sendable, Equatable, Codable {
    /// `~/.bun/bin/bun`.
    public let path: String
    public let signature: CLIToolTrust.Signature?
    public let quarantined: Bool

    public init(path: String, signature: CLIToolTrust.Signature?, quarantined: Bool = false) {
        self.path = path
        self.signature = signature
        self.quarantined = quarantined
    }

    public var isTrusted: Bool { signature == .vendor && !quarantined }
}

/// The node and npm a prefix runs on — what its packages' `engines` are held
/// against, and what an update would run.
public struct NpmRuntime: Sendable, Equatable, Codable {
    /// `<prefix>/bin/node`, when it is an executable.
    public let node: String?
    /// `<prefix>/bin/npm`, when the prefix has node too: npm is a script, and
    /// only this prefix's node is known to be the one it belongs with.
    public let npm: String?
    /// `lib/node_modules/npm/package.json`'s version.
    public let npmVersion: String?
    /// The node binary's signature, measured against the Node.js Foundation's
    /// Team ID (`NpmScanner.nodeTeamIdentifier`).
    public let nodeSignature: CLIToolTrust.Signature?
    public let nodeQuarantined: Bool
    /// From the layout (`NodePrefix.layoutNodeVersion`), or from
    /// `node --version` of a Node.js-signed binary when the layout does not say.
    public let nodeVersion: String?
    /// The Homebrew keg the node is, when it is one (`/opt/homebrew/Cellar/node/
    /// 26.10.0_1`): `bin/node` resolves into it and brew's `INSTALL_RECEIPT.json`
    /// is there. Homebrew's node is ad hoc signed, so it can never pass the
    /// Node.js Foundation's Team ID; the user chose on 2026-10-02 to trust it all
    /// the same — it is what their own package manager installed (brew checks a
    /// bottle's sha256 before pouring it), and the node their terminal runs.
    public let homebrewKeg: String?

    public init(
        node: String?, npm: String?, npmVersion: String?, nodeSignature: CLIToolTrust.Signature?,
        nodeQuarantined: Bool, nodeVersion: String?, homebrewKeg: String? = nil
    ) {
        self.node = node
        self.npm = npm
        self.npmVersion = npmVersion
        self.nodeSignature = nodeSignature
        self.nodeQuarantined = nodeQuarantined
        self.nodeVersion = nodeVersion
        self.homebrewKeg = homebrewKeg
    }

    public func with(nodeVersion: String?) -> NpmRuntime {
        NpmRuntime(node: node, npm: npm, npmVersion: npmVersion, nodeSignature: nodeSignature,
                   nodeQuarantined: nodeQuarantined, nodeVersion: nodeVersion, homebrewKeg: homebrewKeg)
    }

    /// Whether this node may be run, by the trust rule: signed by the Node.js
    /// Foundation, or Homebrew's own (`homebrewKeg`). Never when quarantined.
    public var nodeIsTrusted: Bool {
        guard node != nil, !nodeQuarantined else { return false }
        switch nodeSignature {
        case .vendor?: return true
        case .adHoc?, .unsigned?: return homebrewKeg != nil
        case .otherSigner?, .invalid?, nil: return false
        }
    }
}

/// A package whose vendor documents its own update command.
public enum NpmOwnUpdate: Sendable, Equatable, Codable {
    /// `openclaw update`, with what its config says.
    case openclaw(OpenClawSettings)
    /// `agent-browser upgrade` — not run (`NpmCheck.updateCommand`), but watched
    /// for by the busy check.
    case agentBrowser
}

/// The parts of `~/.openclaw/openclaw.json` that decide an update, and whether
/// the installed openclaw documents `--tag`.
///
/// openclaw 2026.3.28's `update` (read in its `dist/update-cli-*.js` and
/// `docs/cli/update.md`, 2026-10-02): the channel is `update.channel` —
/// `stable` (dist-tag `latest`, the default for an npm install), `beta` (dist-tag
/// `beta`, falling back to `latest` when that is newer) or `dev` (a git checkout).
/// `update.auto.enabled` turns its own auto-updater on; it is off unless set.
public struct OpenClawSettings: Sendable, Equatable, Codable {
    /// `update.channel` as written, nil when unset or unreadable.
    public let channel: String?
    /// `update.auto.enabled`, nil when unset.
    public let autoUpdate: Bool?
    /// The installed package's `docs/cli/update.md` documents `--tag <dist-tag|version|spec>`,
    /// which pins the exact version this check chose.
    public let supportsTag: Bool
    /// The directory the config was read from (`~/.openclaw`), whose
    /// `state/openclaw.sqlite` records the updates in flight (`NpmActivity.openclawUpdateRun`).
    public let stateDirectory: String?

    public init(channel: String?, autoUpdate: Bool?, supportsTag: Bool, stateDirectory: String? = nil) {
        self.channel = channel
        self.autoUpdate = autoUpdate
        self.supportsTag = supportsTag
        self.stateDirectory = stateDirectory
    }

    /// The channel openclaw itself would use: an unknown value reads as unset
    /// (`normalizeUpdateChannel`), and unset is `stable` for a package install.
    public var effectiveChannel: String {
        let normalized = channel?.trimmingCharacters(in: .whitespaces).lowercased()
        return ["stable", "beta", "dev"].contains(normalized ?? "") ? normalized! : "stable"
    }

    /// The config, read as openclaw reads it (JSON5). Unreadable or missing reads
    /// as defaults, as it does for openclaw (an invalid config has no stored channel).
    ///
    /// `--tag` is looked for in both spellings its docs have used: a list item in
    /// 2026.3.x (`` `--tag <dist-tag|version|spec>` ``), a Markdown table row in
    /// 2026.9.x, whose pipes are escaped (`` `--tag <dist-tag\|version\|spec>` ``,
    /// 2026.9.8's `docs/cli/update.md`, read 2026-10-04). Before that second
    /// spelling was known, every 2026.9 openclaw read as not documenting `--tag`
    /// and was updated by its package manager instead of `openclaw update`.
    static func read(home: URL, package: URL) -> OpenClawSettings {
        let docs = package.appendingPathComponent("docs/cli/update.md")
        let text = (try? String(contentsOf: docs, encoding: .utf8)) ?? ""
        let supportsTag = text.contains("--tag <dist-tag|version|spec>")
            || text.contains("--tag <dist-tag\\|version\\|spec>")
        let state = home.appendingPathComponent(".openclaw")
        let config = state.appendingPathComponent("openclaw.json")
        guard let data = try? Data(contentsOf: config),
              let json = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any],
              let update = json["update"] as? [String: Any]
        else { return OpenClawSettings(channel: nil, autoUpdate: nil, supportsTag: supportsTag, stateDirectory: state.path) }
        let auto = (update["auto"] as? [String: Any])?["enabled"] as? Bool
        return OpenClawSettings(channel: update["channel"] as? String, autoUpdate: auto, supportsTag: supportsTag,
                                stateDirectory: state.path)
    }
}

/// Finds globally installed npm CLIs under every node prefix (`NodePrefixes`).
///
/// Network-free and runs nothing: every fact comes from the layout, the
/// packages' `package.json`, the npmrc files and node's code signature.
public struct NpmScanner: Sendable {

    /// The Node.js Foundation's Team ID, which nodejs.org's macOS binaries carry
    /// (`codesign -dvv`, 2026-10-02: nvm's v24.13.0 and fnm's v22.21.1 and
    /// v24.12.0, all "Developer ID Application: Node.js Foundation (HX7739G8FX)").
    /// Homebrew's node is ad hoc signed (26.10.0_1, same day).
    public static let nodeTeamIdentifier = "HX7739G8FX"

    /// Ship with node, or have their own group.
    static let excluded: Set<String> = ["npm", "corepack", "@anthropic-ai/claude-code"]

    static let defaultRegistry = "https://registry.npmjs.org/"

    public typealias SignatureCheck = @Sendable (URL) -> CLIToolTrust.Signature

    let home: URL
    let prefixes: [NodePrefix]
    let checkSignature: SignatureCheck

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        prefixes: [NodePrefix]? = nil,
        checkSignature: @escaping SignatureCheck = { CLIToolTrust.signature(of: $0, teamIdentifier: NpmScanner.nodeTeamIdentifier) }
    ) {
        self.home = home
        self.prefixes = prefixes ?? NodePrefixes(home: home).discover()
        self.checkSignature = checkSignature
    }

    /// Every CLI package in every prefix, each prefix once (by its resolved path,
    /// first source wins). Blocking file-system and Security work: keep it off
    /// the cooperative pool.
    public func scan() -> [NpmInstall] {
        var seen = Set<String>()
        var found: [NpmInstall] = []
        for prefix in prefixes {
            let resolved = prefix.url.resolvingSymlinksInPath().path
            guard seen.insert(resolved).inserted else { continue }
            let modules = prefix.url.appendingPathComponent("lib/node_modules")
            let names = Self.packageNames(in: modules)
            guard !names.isEmpty else { continue }
            // A prefix with only npm and corepack yields no rows. Verify node
            // once per prefix and scan, when the first command needs it.
            lazy var runtime = self.runtime(of: prefix)
            let registries = Self.registryConfig(home: home, prefix: prefix.url)
            let elsewhere = Self.npmrcPrefixElsewhere(home: home, prefix: prefix)
            for name in names {
                if let install = package(name, in: modules, prefix: prefix, runtime: runtime, registries: registries,
                                         npmrcPrefixElsewhere: elsewhere) {
                    found.append(install)
                }
            }
        }
        return found
    }

    /// `name` and `@scope/name` entries of a `node_modules`, sorted; dot entries
    /// (npm's `.package-lock.json`, its `.<name>-<hash>` staging directories)
    /// are not packages.
    static func packageNames(in modules: URL) -> [String] {
        let fm = FileManager.default
        let top = ((try? fm.contentsOfDirectory(atPath: modules.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        return top.flatMap { entry -> [String] in
            guard entry.hasPrefix("@") else { return [entry] }
            let scoped = ((try? fm.contentsOfDirectory(atPath: modules.appendingPathComponent(entry).path)) ?? [])
            return scoped.filter { !$0.hasPrefix(".") }.sorted().map { entry + "/" + $0 }
        }
    }

    func package(
        _ name: String, in modules: URL, prefix: NodePrefix, runtime: @autoclosure () -> NpmRuntime,
        registries: [(key: String, value: String, file: String)], npmrcPrefixElsewhere: String?,
        bun: BunManager? = nil, global: GlobalInstall? = nil, specifier: String? = nil, ownLinks: [URL] = []
    ) -> NpmInstall? {
        guard !Self.excluded.contains(name) else { return nil }
        let directory = modules.appendingPathComponent(name)
        // pnpm links every package into its own store: those links are how it
        // installs, not `npm link` (`ownLinks`, the store roots).
        let resolved = directory.resolvingSymlinksInPath().path
        let ownLink = ownLinks.contains { resolved.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
        let link = ownLink ? nil : try? FileManager.default.destinationOfSymbolicLink(atPath: directory.path)
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("package.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Self.hasBin(json)
        else { return nil }
        let manifestName = json["name"] as? String
        if let manifestName, Self.excluded.contains(manifestName) { return nil }
        let repository: String? = (json["repository"] as? String)
            ?? ((json["repository"] as? [String: Any])?["url"] as? String)
        let ownUpdate: NpmOwnUpdate?
        switch manifestName ?? name {
        case "openclaw": ownUpdate = .openclaw(OpenClawSettings.read(home: home, package: directory))
        case "agent-browser": ownUpdate = .agentBrowser
        default: ownUpdate = nil
        }
        return NpmInstall(
            path: directory.path, name: name, version: json["version"] as? String, manifestName: manifestName,
            prefix: prefix, runtime: runtime(),
            linkTarget: link.map { URL(fileURLWithPath: $0, relativeTo: directory.deletingLastPathComponent()).standardizedFileURL.path },
            repository: repository,
            customRegistry: Self.customRegistry(for: manifestName ?? name, in: registries),
            ownUpdate: ownUpdate, npmrcPrefixElsewhere: npmrcPrefixElsewhere, bun: bun, global: global,
            specifier: specifier)
    }

    /// A command on `PATH`: `bin` as a path or a non-empty map, or the older
    /// `directories.bin`, which npm turns into links the same way.
    static func hasBin(_ json: [String: Any]) -> Bool {
        if let bin = json["bin"] as? String, !bin.isEmpty { return true }
        if let bin = json["bin"] as? [String: Any], !bin.isEmpty { return true }
        if let directories = json["directories"] as? [String: Any], directories["bin"] is String { return true }
        return false
    }

    func runtime(of prefix: NodePrefix) -> NpmRuntime {
        let fm = FileManager.default
        let bin = prefix.url.appendingPathComponent("bin")
        let nodeURL = bin.appendingPathComponent("node")
        let node = fm.isExecutableFile(atPath: nodeURL.path) ? nodeURL.path : nil
        let npmURL = bin.appendingPathComponent("npm")
        let npm = node != nil && fm.fileExists(atPath: npmURL.path) ? npmURL.path : nil
        let npmManifest = prefix.url.appendingPathComponent("lib/node_modules/npm/package.json")
        let npmVersion = (try? Data(contentsOf: npmManifest))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["version"] as? String
        let resolved = nodeURL.resolvingSymlinksInPath()
        return NpmRuntime(
            node: node, npm: npm, npmVersion: npmVersion,
            nodeSignature: node == nil ? nil : checkSignature(resolved),
            nodeQuarantined: node == nil ? false : CLIToolTrust.hasQuarantine(resolved),
            nodeVersion: prefix.layoutNodeVersion,
            homebrewKeg: node == nil ? nil : NodePrefixes.homebrewKeg(ofNode: resolved, prefix: prefix.url))
    }

    /// The npmrc that sets a `prefix` other than `prefix`, or nil. The user's
    /// `~/.npmrc` is read before the prefix's own global `etc/npmrc`, as npm does.
    /// A bare `npm i -g` — what openclaw's own update runs — installs there.
    static func npmrcPrefixElsewhere(home: URL, prefix: NodePrefix) -> String? {
        let own = prefix.url.resolvingSymlinksInPath().path
        for file in [home.appendingPathComponent(".npmrc"), prefix.url.appendingPathComponent("etc/npmrc")] {
            guard let set = NodePrefixes.npmrcPrefix(in: file, home: home) else { continue }
            return URL(fileURLWithPath: set).resolvingSymlinksInPath().path == own ? nil : file.path
        }
        return nil
    }

    // MARK: - Registry configuration

    /// The `registry` and `@scope:registry` keys of the npmrc files a global
    /// install of this prefix reads, in npm's precedence: the user's `~/.npmrc`,
    /// then the prefix's global `etc/npmrc`, then npm's own builtin `npmrc`.
    /// Every other key — tokens included — is left where it is.
    static func registryConfig(home: URL, prefix: URL) -> [(key: String, value: String, file: String)] {
        let files = [
            home.appendingPathComponent(".npmrc"),
            prefix.appendingPathComponent("etc/npmrc"),
            prefix.appendingPathComponent("lib/node_modules/npm/npmrc"),
        ]
        return files.flatMap { file in
            NodePrefixes.npmrcEntries(in: file)
                .filter { $0.key == "registry" || ($0.key.hasPrefix("@") && $0.key.hasSuffix(":registry")) }
                .reversed()  // the last one in a file wins
                .map { ($0.key, $0.value, file.path) }
        }
    }

    /// The first configured registry that applies to `name`, unless it is npm's own.
    static func customRegistry(
        for name: String, in entries: [(key: String, value: String, file: String)]
    ) -> NpmInstall.CustomRegistry? {
        let scopeKey = name.hasPrefix("@") ? name.split(separator: "/").first.map { "\($0):registry" } : nil
        let entry = entries.first { $0.key == scopeKey } ?? entries.first { $0.key == "registry" }
        guard let entry else { return nil }
        let normalized = entry.value.hasSuffix("/") ? entry.value : entry.value + "/"
        guard normalized.lowercased() != defaultRegistry else { return nil }
        return NpmInstall.CustomRegistry(url: entry.value, file: entry.file)
    }
}
