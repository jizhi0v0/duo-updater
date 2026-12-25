import Foundation

/// Update source for apps Homebrew actually installed. Matches the installed
/// bundle to a Homebrew cask by its `.app` filename (falling back to bundle
/// identifier for `pkg` casks that declare no `.app` artifact, and then to the
/// cask whose installed package receipt lists this exact bundle), then — crucially
/// — only resolves when that cask is present in the local Caskroom.
///
/// The catalog match alone is not enough: many apps share a filename with a cask
/// but were installed straight from the vendor or the App Store. Updating those
/// through `brew` would mix distribution channels — different signing, possibly
/// different data locations — so we gate on `BrewLocalInventory` (provenance).
/// Apps that match a cask but weren't brew-installed simply fall through to the
/// next source (and, lacking one, end up "unknown" until a vendor rule covers
/// them) rather than being silently adopted by Homebrew.
public actor HomebrewCaskSource: UpdateSource {
    public nonisolated let name = "Homebrew"

    private let session: URLSession
    private let catalog: HomebrewCaskCatalog
    private let inventory: BrewLocalInventory
    private var ownershipTask: Task<[ThirdPartyCaskSource.Ownership], Never>?
    /// Injected like `SignatureVerifier`'s `osVersion`, and for the same reason:
    /// the pick below must be testable off whatever Mac the tests run on.
    private let hostOSVersion: String
    private let hostArchitecture: HostArch
    /// Which cask installed which bundles, from the Caskroom's links and the
    /// packages' receipts. Injected so a test need not read this Mac's `pkgutil`.
    private let readOwnership: @Sendable ([String]) async -> [ThirdPartyCaskSource.Ownership]

    public init(
        catalog: HomebrewCaskCatalog = .shared,
        inventory: BrewLocalInventory = BrewLocalInventory(),
        hostOSVersion: String = HostOS.numericVersion(),
        hostArchitecture: HostArch = .current
    ) {
        self.init(catalog: catalog, inventory: inventory, hostOSVersion: hostOSVersion,
                  hostArchitecture: hostArchitecture) {
            await ThirdPartyCaskSource.ownership(in: $0, includeOfficial: true)
        }
    }

    init(
        catalog: HomebrewCaskCatalog,
        inventory: BrewLocalInventory,
        hostOSVersion: String = HostOS.numericVersion(),
        hostArchitecture: HostArch = .current,
        session: URLSession = .updates,
        ownership: @escaping @Sendable ([String]) async -> [ThirdPartyCaskSource.Ownership]
    ) {
        self.session = session
        self.catalog = catalog
        self.inventory = inventory
        self.hostOSVersion = hostOSVersion
        self.hostArchitecture = hostArchitecture
        self.readOwnership = ownership
    }

    public func prewarm(_ apps: [InstalledApp]) async { ownershipTask = nil }
    public func invalidateMemo(for apps: [InstalledApp]) async { ownershipTask = nil }

    private func allOwners() async -> [ThirdPartyCaskSource.Ownership] {
        if ownershipTask == nil {
            let roots = inventory.caskroomPaths
            let read = readOwnership
            ownershipTask = Task { await read(roots) }
        }
        return await ownershipTask!.value
    }

    private func owners(of app: InstalledApp) async -> [ThirdPartyCaskSource.Ownership] {
        let path = app.path.standardizedFileURL.resolvingSymlinksInPath().path
        return await allOwners().filter { $0.tap == "homebrew/cask" && $0.paths.contains(path) }
    }

    func suiteOwner(of app: InstalledApp) async throws -> String? {
        guard !inventory.isEmpty else { return nil }
        return try ThirdPartyCaskSource.suiteOwner(of: app, owners: await allOwners())
    }

    func ownsInstalledPath(_ app: InstalledApp) async -> Bool {
        !(await owners(of: app)).isEmpty
    }

    public func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        // App Store apps are managed by the store; a same-named/-id cask is a
        // different distribution channel (often with an unrelated version
        // scheme), so never resolve a MAS app to Homebrew.
        guard !app.isMASApp else { return nil }

        // Nothing in the Caskroom → the provenance gate below can never pass, so
        // decline before pulling the ~2 MB catalog over the network.
        guard !inventory.isEmpty else { return nil }
        if try await suiteOwner(of: app) != nil { return nil }

        // Provenance gate: only adopt this app if Homebrew actually installed one
        // of the matching casks here. A filename/id collision with an uninstalled
        // cask is not ours to update.
        //
        // Ask every candidate rather than only the one this Mac could install.
        // When a vendor splits an `.app` across two casks by macOS (`onyx`
        // `== 11…26`, `onyx@beta` `>= 27` — issue #638), the cask this Mac *can*
        // install and the cask it *did* install disagree for anyone who upgraded
        // macOS without switching casks, and answering "no cask" for them would
        // replace a correct row with `.unknown`. Installed beats runnable; among
        // several installed (not a shape brew allows for one `.app`, but the index
        // cannot know that) the host breaks the tie, via the one shared copy of
        // that rule.
        // Synthetic token-only inventories are a test seam. Real inventories
        // must associate this exact copy with the candidate, not just find a
        // same-named cask somewhere else on the machine.
        let owners = inventory.caskroomPaths.isEmpty ? [] : await owners(of: app)
        func installedCandidates(_ candidates: [CaskEntry]) -> [CaskEntry] {
            candidates.filter { entry in
                let names = Set(([entry.token] + entry.oldTokens).map { $0.lowercased() })
                if inventory.caskroomPaths.isEmpty {
                    return names.contains { inventory.isOfficialCandidate(caskToken: $0) }
                }
                return owners.contains { names.contains($0.token.lowercased()) }
            }
        }
        let filename = app.path.lastPathComponent  // e.g. "TablePlus.app"
        var installed = installedCandidates(try await catalog.entries(forAppFilename: filename))
        // A nonempty catalogue candidate list is not ownership. An unrelated
        // filename collision must not suppress the stronger bundle-ID or
        // installed-receipt evidence for this exact copy (#2062).
        if installed.isEmpty, let bundleID = app.bundleID {
            installed = installedCandidates(try await catalog.entries(forBundleID: bundleID))
        }
        var foundByReceipt = false
        if installed.isEmpty, !inventory.caskroomPaths.isEmpty {
            var receiptCandidates: [CaskEntry] = []
            for owner in owners {
                if let entry = try await catalog.entry(forToken: owner.token) { receiptCandidates.append(entry) }
            }
            installed = installedCandidates(receiptCandidates)
            foundByReceipt = true
        }
        guard let entry = CaskEntry.preferred(
            among: installed, hostOSVersion: hostOSVersion, hostArchitecture: hostArchitecture)
        else { return nil }
        let names = Set(([entry.token] + entry.oldTokens).map { $0.lowercased() })
        let matchingOwners = owners.filter { names.contains($0.token.lowercased()) }
        for owner in matchingOwners { try HomebrewInstaller.validateOwnerPrefix(owner.brewPrefix) }
        // A real owner supplies its historical token and prefix. Never read a
        // same-token record from another Brew when matching an exact app path.
        let owner = matchingOwners.first
        let installedToken = owner?.token
            ?? ([entry.token] + entry.oldTokens).first { inventory.isOfficialCandidate(caskToken: $0) }
            ?? entry.token
        if entry.version == "latest" {
            throw ThirdPartyCaskSource.Unversioned(cask: entry.token, selfUpdating: entry.autoUpdates, installedToken: installedToken)
        }
        let recorded = inventory.installedVersion(caskToken: installedToken, brewPrefix: owner?.brewPrefix)
        // A receipt lists every app a package wrote, helpers included, and a
        // helper's version need not follow the cask's: one below the version
        // Homebrew recorded installing would be offered the cask's version as an
        // update it can never reach, so it is left alone. One at or past the
        // record is the cask's app. Past it is the ordinary state after an update
        // that did not go through brew — the app's own updater, or this source's
        // own `.installer` route for a package cask, which leaves the Caskroom
        // record behind. Requiring equality dropped Karabiner back to "no source"
        // after the first update DuoUpdater installed (real machine, 2026-11-09).
        // A copy past the catalog reads as up to date (`evaluate`), never as a
        // downgrade; Upgrade All's safety net still requires the record exactly
        // (`BrewAppCask.isAtRecord`).
        if foundByReceipt {
            guard let installedVersion = app.shortVersion,
                  let recorded = recorded?
                    .split(whereSeparator: { $0 == "," || $0 == ":" }).first,
                  VersionComparator.compare(String(recorded), installedVersion) != .orderedDescending
            else { return nil }
        }

        // Cask versions are sometimes "version,revision" or "version:build";
        // keep the leading marketing portion for bundle comparison. The complete
        // identity below drives Brew record decisions and suffix-only displays. Split on BOTH
        // separators — keying only on "," left the ":build" form (e.g. "1.2.3:456")
        // intact, which then mis-compares against the bare installed "1.2.3" and can
        // surface a spurious update.
        var marketing = entry.version
            .split(whereSeparator: { $0 == "," || $0 == ":" }).first
            .map(String.init) ?? entry.version

        // A packaging revision the bundle never carries (#1553): MKVToolNix's
        // cask is "102.0-2" while the app inside reads 102.0 / 102.0, so no
        // install can ever reach "102.0-2" and the row offers it forever. Once
        // Homebrew records that exact cask version as installed — `brew
        // outdated`'s own test — the bundle's spelling is the release, so offer
        // that instead. Before then the revision still shows as an update, as
        // it does in `brew outdated`.
        if let installed = app.shortVersion,
           recorded == entry.version,
           let dash = marketing.lastIndex(of: "-"),
           VersionComparator.compare(String(marketing[..<dash]), installed) == .orderedSame {
            marketing = String(marketing[..<dash])
        }

        let pinned = inventory.isPinned(caskToken: installedToken, brewPrefix: owner?.brewPrefix)
        let build = pinned ? nil : await weChatBuild(for: entry, app: app, recorded: recorded)
        var remote = RemoteVersion(
            shortVersion: marketing,
            version: build,
            // No URL is what keeps a detection-only cask off the package route
            // (`UpdatePolicy.requiresInstaller`), the same way Xcode Releases
            // marks one: the download would be fetched in full only to be refused.
            downloadURL: entry.installKind == .detectionOnly ? nil : entry.url,
            // `entry.url` is the cask's artifact (a dmg/pkg on the vendor's CDN),
            // so the user-facing page is the cask's own listing instead.
            pageURL: URL(string: "https://formulae.brew.sh/cask/\(entry.token)"),
            sourceName: name,
            sourceIdentifier: entry.token,
            requiresManualInstaller: entry.installKind != .brew
        )
        if case .manualInstaller(let path) = entry.installKind {
            remote.homebrewManualInstaller = path
        }
        // What brew will put on disk, for the reminder when that is not the
        // copy's own channel (`UpdateResult.replacesChannelWithStable`). This
        // source still answers for a nightly copy, on purpose: the user chose a
        // reminder over a gate, and the cask is what brew updates either way.
        remote.installedCaskToken = installedToken
        if entry.token == installedToken, let separator = installedToken.firstIndex(of: "@"), recorded == entry.version,
           let digest = entry.sha256, digest.count == 64,
           let standard = try await catalog.entry(forToken: String(installedToken[..<separator])),
           standard.isStandardStableCask, standard.sha256 == digest, standard.version == entry.version {
            // Some alternate casks currently distribute the exact stable artifact.
            remote.installedCaskToken = nil
        }
        if entry.isStandardStableCask { remote.offeredChannel = .stable }
        switch (entry.token, app.bundleID?.lowercased()) {
        case ("linearmouse@beta", LinearMouseChannel.bundleID.lowercased()),
             ("transmission@beta", org_m0k_transmission.bundleID),
             ("pika@beta", com_superhighfives_Pika.bundleID.lowercased()):
            // This cask explicitly tracks beta even when the shared app
            // preference defaults to stable.
            remote.releaseChannel = .beta
            remote.offeredChannel = .beta
        default:
            break
        }
        remote.homebrewSelfUpdating = entry.autoUpdates
        // Marketing baseline for downstream sources allowed by Brew fallback.
        // Brew itself compares the complete identities stored separately below.
        remote.homebrewRecordedVersion = recorded?
            .split(whereSeparator: { $0 == "," || $0 == ":" }).first
            .map(String.init)
        remote.homebrewCaskVersion = entry.version
        remote.homebrewInstalledCaskVersion = recorded
        remote.homebrewPinned = pinned
        remote.homebrewIncompatibility = entry.incompatibility(
            osVersion: hostOSVersion, hostArchitecture: hostArchitecture)
        return remote
    }

    // WeChat drops the fourth component on disk. The filename suffix has
    // sometimes been a download ID (39917 for build 268853), so only the
    // matching Tencent appcast item can supply a comparable bundle build.
    private func weChatBuild(for entry: CaskEntry, app: InstalledApp, recorded: String?) async -> String? {
        guard entry.token == "wechat", entry.installKind == .brew, recorded != entry.version,
              let recipe = com_tencent_xinWeChat.set.probes.first, app.bundleID == recipe.bundleID,
              app.buildVersion?.wholeMatch(of: #/[1-9][0-9]*/#) != nil,
              let match = entry.version.wholeMatch(of: #/(([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+),[0-9]+/#),
              app.shortVersion == String(match.2),
              let dmg = entry.url, Self.isWeChatDMG(dmg),
              dmg.lastPathComponent == "xWeChatMac_universal_\(entry.version.replacingOccurrences(of: ",", with: "_")).dmg"
        else { return nil }

        if let prior = recorded?.split(separator: ",").first,
           VersionComparator.isNewer(String(prior), than: String(match.1)) { return nil }

        let request = URLRequest(url: recipe.url, cachePolicy: URLRequest.versionFeedCachePolicy, timeoutInterval: 10)
        guard let (data, response) = try? await session.versionFeedData(for: request, label: "WeChat"),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.weChatBuild(in: data, release: String(match.1), dmg: dmg)
    }

    private static func isWeChatDMG(_ url: URL) -> Bool {
        url.scheme == "https" && (url.host == "dldir1.qq.com" || url.host == "dldir1v6.qq.com")
            && url.deletingLastPathComponent().path == "/weixin/Universal/Mac"
    }

    static func weChatBuild(in data: Data, release: String, dmg: URL) -> String? {
        var build: String?
        for item in SparkleAppcastParser.parse(data, requireCompleteDocument: true) {
            guard item.shortVersionString == release, item.channel == nil,
                  let url = item.enclosureURL, isWeChatDMG(url), url.path == dmg.path else { continue }
            guard let value = item.version, value.wholeMatch(of: #/[1-9][0-9]*/#) != nil,
                  build == nil || build == value else { return nil }
            build = value
        }
        return build
    }
}
