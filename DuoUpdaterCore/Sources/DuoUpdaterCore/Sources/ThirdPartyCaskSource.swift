import Foundation

/// A receipt and an exact installed path, not an app name, own this update.
/// Resolve before the official catalogue so a same-token cask cannot adopt it.
public actor ThirdPartyCaskSource: UpdateSource {
    public nonisolated let name = "Homebrew"

    struct Ownership: Sendable, Equatable {
        let token: String
        let tap: String
        let paths: Set<String>
        var brewPrefix: String? = nil
        /// Member apps of a registered suite. They belong to the package row,
        /// never to independent app-source update operations.
        var suitePaths: Set<String> = []
        var qualifiedName: String { "\(tap)/\(token)" }
    }

    static let officialTap = "homebrew/cask"

    struct Unavailable: LocalizedError {
        let cask: String
        var errorDescription: String? {
            "Cannot check the original Homebrew tap for \(cask). Check its availability and trust in Homebrew; other update sources were not used."
        }
    }

    /// The owner was read successfully, but `:latest` supplies no comparable version.
    struct Unversioned: LocalizedError {
        let cask: String
        let selfUpdating: Bool
        var installedToken: String? = nil
        var errorDescription: String? {
            "Homebrew does not provide a version for \(cask) (version :latest), so whether this copy is current cannot be determined."
        }
    }

    private let roots: [String]
    private let executor: BrewFormulaService.Executor
    private var ownershipTask: Task<[Ownership], Never>?
    private var reads: [String: Task<Data?, Never>] = [:]

    public init(caskroomPaths: [String] = BrewLocalInventory.defaultCaskroomPaths) {
        roots = caskroomPaths
        executor = BrewFormulaService.executor(brewPath: HomebrewInstaller.brewPath)
    }

    init(caskroomPaths: [String], executor: @escaping BrewFormulaService.Executor) {
        roots = caskroomPaths
        self.executor = executor
    }

    public func prewarm(_ apps: [InstalledApp]) async {
        ownershipTask = nil
        reads = [:]
    }

    public func invalidateMemo(for apps: [InstalledApp]) async {
        ownershipTask = nil
        reads = [:]
    }

    private func owners() async -> [Ownership] {
        if ownershipTask == nil {
            let roots = roots
            // Suite ownership is terminal before any update source is asked,
            // so include official owners here too to detect overlaps. Ordinary
            // app lookups below still accept only the non-official owners.
            ownershipTask = Task { await Self.ownership(in: roots, includeOfficial: true) }
        }
        return await ownershipTask!.value
    }

    func suiteOwner(of app: InstalledApp) async throws -> String? {
        try Self.suiteOwner(of: app, owners: await owners())
    }

    static func suiteOwner(of app: InstalledApp, owners: [Ownership]) throws -> String? {
        let path = app.path.standardizedFileURL.resolvingSymlinksInPath().path
        let matches = owners.filter { $0.paths.contains(path) }
        guard matches.contains(where: { $0.suitePaths.contains(path) }) else { return nil }
        // Neither a second suite nor an ordinary app owner may silently lose
        // the same copy. There is no independent member install to fall back to.
        guard matches.count == 1, let owner = matches.first else {
            throw Unavailable(cask: matches.map(\.qualifiedName).sorted().joined(separator: ", "))
        }
        if let prefix = owner.brewPrefix { try HomebrewInstaller.validateOwnerPrefix(prefix) }
        return owner.tap == officialTap ? owner.token : owner.qualifiedName
    }

    public func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        guard !app.isMASApp else { return nil }
        if try await suiteOwner(of: app) != nil { return nil }
        let path = app.path.standardizedFileURL.resolvingSymlinksInPath().path
        let owners = await self.owners().filter { $0.tap != Self.officialTap && $0.paths.contains(path) }
        guard let owner = owners.first else { return nil }
        guard Set(owners.map(\.qualifiedName)).count == 1 else {
            throw Unavailable(cask: owners.map(\.qualifiedName).sorted().joined(separator: ", "))
        }
        // The vendor's Sill cask is stable-only, but Sill can replace an app it
        // installed with a nightly in place. The receipt still points at it.
        if owner.tap == "saffsanity/sill", owner.token == "sill",
           app.bundleID?.lowercased() == me_saffer_sill_mac.bundleID, app.releaseChannel == .nightly {
            return nil
        }
        // An old tap receipt can outlive Classic. Neither the original ID
        // nor a Next Alpha installation at that path belongs to this cask.
        if owner.qualifiedName.lowercased() == com_aimessoft_nipaplay.classicCask {
            guard app.bundleID == com_aimessoft_nipaplay.bundleID, app.releaseChannel == .stable
            else { return nil }
        }
        for owner in owners { try HomebrewInstaller.validateOwnerPrefix(owner.brewPrefix) }
        let qualified = owner.qualifiedName
        if reads[qualified] == nil {
            let executor = executor
            reads[qualified] = Task {
                guard let result = try? await executor(["info", "--json=v2", "--cask", "--", qualified]),
                      result.status == 0 else { return nil }
                return result.stdout
            }
        }
        guard let data = await reads[qualified]!.value,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]],
              let cask = casks.first,
              let tap = cask["tap"] as? String,
              // The receipt's tap, or the official one its own `tap_migrations.json`
              // moved the cask to (brew resolves the old name there itself). A move
              // to another third-party tap is someone else's package: fail closed.
              tap == owner.tap || tap == Self.officialTap,
              tap == Self.officialTap || (cask["token"] as? String) == owner.token,
              let version = cask["version"] as? String, !version.isEmpty
        else { throw Unavailable(cask: qualified) }
        if version == "latest" {
            throw Unversioned(cask: qualified,
                selfUpdating: tap == Self.officialTap && (cask["auto_updates"] as? Bool) == true)
        }
        // The receipt owns the install even when the tap is auto_updates or its
        // current release lags GitHub. The checker owns the explicit fallback policy.
        let marketing = version.split(whereSeparator: { $0 == "," || $0 == ":" }).first.map(String.init)
        let installKind = HomebrewCaskCatalog.installKind(
            artifacts: cask["artifacts"], dependsOn: cask["depends_on"],
            conflictsWith: cask["conflicts_with"], disabled: (cask["disabled"] as? Bool) == true)
        var remote = RemoteVersion(
            shortVersion: marketing, version: nil,
            downloadURL: nil, pageURL: (cask["homepage"] as? String).flatMap(URL.init(string:)),
            sourceName: name, sourceIdentifier: qualified,
            requiresManualInstaller: installKind != .brew)
        remote.homebrewIncompatibility = CaskIncompatibility.check(
            macOS: CaskMacOSRequirement.parse(dependsOn: cask["depends_on"]),
            architectures: HomebrewCaskCatalog.architectures(dependsOn: cask["depends_on"]))
        switch installKind {
        case .manualInstaller(let path):
            remote.homebrewManualInstaller = path
        case .detectionOnly:
            break
        case .brew:
            break
        }
        // Moved to the official tap: it follows the official cask's rules from
        // here, its `auto_updates` included. Upgrades keep the old qualified
        // name, which brew follows to the new home and records there.
        if tap == Self.officialTap {
            remote.homebrewSelfUpdating = (cask["auto_updates"] as? Bool) ?? false
        }
        remote.homebrewPinned = (cask["pinned"] as? Bool) == true
        remote.homebrewCaskVersion = version
        remote.homebrewInstalledCaskVersion = BrewLocalInventory(caskroomPaths: roots)
            .installedVersion(caskToken: owner.token, brewPrefix: owner.brewPrefix)
            ?? (cask["installed"] as? String)
        return remote
    }

    /// Reuse the same link and receipt resolution during discovery so a
    /// direct clone cannot hide a cask's app.
    static func appOwners(for cask: String, in roots: [String]) -> [String: String] {
        let token = BrewFormulaService.shortName(cask)
        var owners: [String: String] = [:]
        for root in roots {
            guard let tap = BrewFormulaService.realCaskReceiptTap(token, caskroomPaths: [root]) else { continue }
            let name = BrewFormulaService.thirdPartyCaskName(token: token, tap: tap) ?? token
            let directory = URL(fileURLWithPath: root).appendingPathComponent(token)
            for path in appArtifactPaths(in: directory, token: token) where owners[path] == nil {
                owners[path] = name
            }
        }
        return owners
    }

    private static func appArtifactPaths(in directory: URL, token: String) -> Set<String> {
        let fm = FileManager.default
        var paths: Set<String> = []
        let installedVersion = BrewLocalInventory.installedVersion(inCaskDirectory: directory, token: token)
        var stagedSources: Set<String> = []
        // Walk staged artifacts only, never into an app or arbitrary deep
        // extracted trees. A real staged .app is an installer, not a copy
        // Homebrew moved into the user's Applications directory.
        if let versions = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) {
            for version in versions {
                guard let walk = fm.enumerator(at: version, includingPropertiesForKeys: nil,
                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                while let entry = walk.nextObject() as? URL {
                    if walk.level >= BrewFormulaService.stagedDepth { walk.skipDescendants() }
                    guard entry.pathExtension.lowercased() == "app",
                          (try? fm.destinationOfSymbolicLink(atPath: entry.path)) != nil else { continue }
                    paths.insert(entry.standardizedFileURL.resolvingSymlinksInPath().path)
                    if let installedVersion, version.lastPathComponent == installedVersion {
                        let source = String(entry.path.dropFirst(version.path.count + 1))
                        stagedSources.insert((source as NSString).standardizingPath)
                    }
                }
            }
        }
        // Resolve each absent artifact link from the receipt (#2036).
        // A surviving link supersedes only that same artifact's saved
        // target, so a helper cannot hide the main app's ownership, and
        // an old target is not adopted after that artifact was moved.
        if let version = installedVersion,
           let targets = BrewLocalInventory.receiptAppTargets(
               directory: directory, version: version, excludingStagedSources: stagedSources) {
            for target in targets {
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: target, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                paths.insert(URL(fileURLWithPath: target).standardizedFileURL.resolvingSymlinksInPath().path)
            }
        }
        return paths
    }

    static func ownership(in roots: [String], includeOfficial: Bool = false) async -> [Ownership] {
        let fm = FileManager.default
        var result: [Ownership] = []
        for root in roots {
            guard let tokens = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for token in tokens where !token.hasPrefix(".") {
                let directory = URL(fileURLWithPath: root).appendingPathComponent(token)
                guard let tap = BrewFormulaService.realCaskReceiptTap(token, caskroomPaths: [root]),
                      includeOfficial || tap != "homebrew/cask" else { continue }
                var paths = appArtifactPaths(in: directory, token: token)
                let receipt = (try? Data(contentsOf: directory.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))) ?? Data()
                for pattern in BrewFormulaService.pkgutilPatterns(installReceipt: receipt) {
                    for path in await BrewFormulaService.receiptApps(pkgutilPattern: pattern) ?? [] {
                        paths.insert(URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path)
                    }
                }
                let suitePaths = BrewLocalInventory.suiteAppPaths(token: token, caskroomPaths: [root])
                paths.formUnion(suitePaths)
                let prefix = BrewLocalInventory.defaultCaskroomPaths.contains(root)
                    ? URL(fileURLWithPath: root).deletingLastPathComponent().path : nil
                result.append(Ownership(token: token, tap: tap, paths: paths, brewPrefix: prefix, suitePaths: suitePaths))
            }
        }
        return result
    }
}
