import Foundation
import Testing
@testable import DuoUpdaterCore

@Suite struct ThirdPartyCaskSourceTests {
    private func fixture(
        tap: String = "example/tap", version: String = "1.0", token: String = "example",
        bundleID: String = "example.app", channel: ReleaseChannel = .stable
    ) throws -> (URL, InstalledApp) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("Applications/Nested/Example.app")
        let cask = root.appendingPathComponent("Caskroom/\(token)")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cask.appendingPathComponent(".metadata"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cask.appendingPathComponent("1.0"), withIntermediateDirectories: true)
        try Data("{\"source\":{\"tap\":\"\(tap)\"}}".utf8)
            .write(to: cask.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))
        try FileManager.default.createSymbolicLink(at: cask.appendingPathComponent("1.0/Example.app"), withDestinationURL: app)
        return (root, InstalledApp(name: "Example", bundleID: bundleID, shortVersion: version, buildVersion: nil,
                                   path: app, isMASApp: false, sparkleFeedURL: nil, releaseChannel: channel))
    }

    @Test(arguments: [ReleaseChannel.stable, .nightly])
    func sillStableTapDoesNotOverrideANightlyBundle(channel: ReleaseChannel) async throws {
        let (root, app) = try fixture(tap: "saffsanity/sill", version: "0.6.1", token: "sill",
                                      bundleID: me_saffer_sill_mac.bundleID, channel: channel)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            #expect(channel == .stable)
            return (0, Data(#"{"casks":[{"token":"sill","tap":"saffsanity/sill","version":"0.6.2","auto_updates":true}]}"#.utf8))
        }
        let remote = try await source.latestVersion(for: app)
        #expect(remote?.shortVersion == (channel == .stable ? "0.6.2" : nil))
    }

    @Test(arguments: [
        ("com.aimessoft.nipaplay", "1.11.12", ReleaseChannel.stable, true),
        ("com.aimessoft.nipaplay", "2.0.0.7", .alpha, false),
        ("com.example.nipaplay", "0.0.1", .stable, false),
    ])
    func nipaPlayClassicTapRequiresAClassicInstallation(_ copy: (String, String, ReleaseChannel, Bool)) async throws {
        let (bundleID, version, channel, classic) = copy
        let (root, app) = try fixture(
            tap: "aimessoft/nipaplay-reload", version: version,
            token: "nipaplay-reload", bundleID: bundleID, channel: channel)
        defer { try? FileManager.default.removeItem(at: root) }
        let roots = [root.appendingPathComponent("Caskroom").path]
        let direct = InstalledApp(name: app.name, bundleID: bundleID, shortVersion: version, buildVersion: nil,
                                  path: root.appendingPathComponent("Direct.app"),
                                  isMASApp: false, sparkleFeedURL: nil, releaseChannel: channel)
        let copies = AppScanner.dedupeIdenticalInstalls([app, direct], caskroomPaths: roots)
        #expect(copies.map(\.path) == (classic ? [app.path, direct.path] : [app.path]))
        let source = ThirdPartyCaskSource(caskroomPaths: roots) { _ in
            #expect(classic)
            return (0, Data(#"{"casks":[{"token":"nipaplay-reload","tap":"aimessoft/nipaplay-reload","version":"1.11.13","artifacts":[{"app":["NipaPlay.app"]}]}]}"#.utf8))
        }
        let results = await UpdateChecker(sources: [source, Vendor()]).check(copies)
        let result = try #require(results.first { $0.app.path == app.path })
        #expect(result.remote?.sourceName == (classic ? "Homebrew" : "GitHub"))
        #expect(result.remote?.shortVersion == (classic ? "1.11.13" : "99.0"))
        if classic {
            #expect(OneClickGateRegistry.withholding(app, offering: result.remote) == nil)
            #expect(InstallCoordinator.route(for: result, requiresInstaller: false) == .homebrew)
        }
    }

    @Test func unchangedOverlappingFluentReceiptsKeepTheCheckedTapAnswer() async throws {
        let (native, app) = try fixture(tap: "other/reader", version: "1.3.1",
                                       token: "fluent-reader", bundleID: me_hyliu_fluentreader.bundleID)
        defer { try? FileManager.default.removeItem(at: native) }
        let (intel, _) = try fixture(tap: "homebrew/cask", version: "1.3.1",
                                     token: "fluent-reader", bundleID: me_hyliu_fluentreader.bundleID)
        defer { try? FileManager.default.removeItem(at: intel) }
        let link = intel.appendingPathComponent("Caskroom/fluent-reader/1.0/Example.app")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app.path)
        let roots = [native, intel].map { $0.appendingPathComponent("Caskroom").path }
        func rescan() throws -> InstalledApp {
            try #require(AppScanner.dedupeIdenticalInstalls([app], caskroomPaths: roots).first)
        }
        let source = ThirdPartyCaskSource(caskroomPaths: roots) { _ in
            (0, Data(#"{"casks":[{"token":"fluent-reader","tap":"other/reader","version":"1.3.2","artifacts":[{"app":["Fluent Reader.app"]}]}]}"#.utf8))
        }
        let rows = await UpdateChecker(sources: [source, Vendor()]).check([try rescan()])
        let checked = try #require(rows.first)
        #expect(checked.homebrewSourceIdentifier == "other/reader/fluent-reader")
        #expect(checked.hasUpdate)
        func refreshed() throws -> UpdateResult {
            checked.carriedForward(onto: try rescan(), remote: checked.remote, status: checked.status, proven: nil)
        }
        #expect(try refreshed().hasUpdate)
        var unrelated = checked
        unrelated.homebrewSourceIdentifier = "unrelated/tap/fluent-reader"
        let snapshot = try rescan()
        #expect(unrelated.carriedForward(
            onto: snapshot, remote: checked.remote, status: checked.status, proven: nil).status == .unknown)
        func confirm(_ owner: String) -> PreInstallDecision {
            let current = RemoteVersion(shortVersion: "1.3.1", version: nil, downloadURL: nil,
                                        sourceName: "Homebrew", sourceIdentifier: owner)
            var answer = UpdateResult(app: snapshot, remote: current, status: .upToDate)
            answer.homebrewSourceIdentifier = owner
            return PreInstallGate.decision(offered: checked, confirmed: answer)
        }
        #expect(confirm("other/reader/fluent-reader") == .answerRegressed)
        #expect(confirm("fluent-reader") == .alreadyCurrent)
        try FileManager.default.removeItem(at: link)
        #expect(try refreshed().status == .unknown)
        let onlyNative = try rescan()
        let current = await UpdateChecker(sources: [source, Vendor()]).check([onlyNative])
        let active = try #require(current.first)
        #expect(active.hasUpdate)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app.path)
        let both = try rescan()
        #expect(active.carriedForward(
            onto: both, remote: active.remote, status: active.status, proven: nil).status == .unknown)
    }

    @Test func classicCopiesUnderDifferentPrefixesKeepTheirOwnRowsAndAnswers() throws {
        func owned() throws -> (URL, InstalledApp) {
            try fixture(tap: "aimessoft/nipaplay-reload", version: "1.11.12", token: "nipaplay-reload",
                        bundleID: com_aimessoft_nipaplay.bundleID)
        }
        let (first, intel) = try owned()
        defer { try? FileManager.default.removeItem(at: first) }
        let (second, native) = try owned()
        defer { try? FileManager.default.removeItem(at: second) }
        let roots = [second, first].map { $0.appendingPathComponent("Caskroom").path }
        let direct = InstalledApp(name: native.name, bundleID: native.bundleID,
                                  shortVersion: native.shortVersion, buildVersion: nil,
                                  path: second.appendingPathComponent("Direct.app"),
                                  isMASApp: false, sparkleFeedURL: nil)
        for copies in [[intel, native, direct], [direct, native, intel]] {
            let found = AppScanner.dedupeIdenticalInstalls(copies, caskroomPaths: roots)
            #expect(found.map(\.path) == copies.map(\.path))
        }
        let initial = try #require(AppScanner.dedupeIdenticalInstalls([native], caskroomPaths: roots).first)
        let failure = UpdateResult(app: initial, remote: nil, status: .error("tap unavailable"))
        let link = "Caskroom/nipaplay-reload/1.0/Example.app"
        try FileManager.default.removeItem(at: first.appendingPathComponent(link))
        try FileManager.default.createSymbolicLink(at: first.appendingPathComponent(link), withDestinationURL: native.path)
        try FileManager.default.removeItem(at: second.appendingPathComponent(link))
        let changed = try #require(AppScanner.dedupeIdenticalInstalls([native], caskroomPaths: roots).first)
        #expect(failure.carriedForward(onto: changed, remote: nil, status: failure.status, proven: nil).status == .unknown)
    }

    @Test func nextKeepsOtherTapOwnershipButIgnoresTheClassicReceipt() async throws {
        let (root, managed) = try fixture(
            tap: "other/nipaplay-reload", version: "2.0.0.7", token: "nipaplay-reload",
            bundleID: com_aimessoft_nipaplay.bundleID, channel: .alpha)
        defer { try? FileManager.default.removeItem(at: root) }
        let roots = [root.appendingPathComponent("Caskroom").path]
        let direct = InstalledApp(
            name: managed.name, bundleID: managed.bundleID, shortVersion: managed.shortVersion,
            buildVersion: nil, path: root.appendingPathComponent("Next.app"),
            isMASApp: false, sparkleFeedURL: nil, releaseChannel: .alpha)
        for copies in [[managed, direct], [direct, managed]] {
            #expect(AppScanner.dedupeIdenticalInstalls(copies, caskroomPaths: roots).map(\.path) == copies.map(\.path))
        }
        let source = ThirdPartyCaskSource(caskroomPaths: roots) { _ in
            (0, Data(#"{"casks":[{"token":"nipaplay-reload","tap":"other/nipaplay-reload","version":"2.0.0.8","artifacts":[{"app":["NipaPlay.app"]}]}]}"#.utf8))
        }
        let copies = AppScanner.dedupeIdenticalInstalls([managed, direct], caskroomPaths: roots)
        let rows = await UpdateChecker(sources: [source, Vendor()]).check(copies)
        #expect(rows.first { $0.app.path == direct.path }?.remote?.sourceName == "GitHub")
        let other = try #require(rows.first { $0.app.path == managed.path })
        #expect(other.homebrewSourceIdentifier == "other/nipaplay-reload/nipaplay-reload")
        #expect(OneClickGateRegistry.withholding(other.app, offering: other.remote) != nil)
        let receipt = root.appendingPathComponent("Caskroom/nipaplay-reload/.metadata/INSTALL_RECEIPT.json")
        try Data(#"{"source":{"tap":"aimessoft/nipaplay-reload"}}"#.utf8).write(to: receipt)
        let rescanned = AppScanner.dedupeIdenticalInstalls([managed, direct], caskroomPaths: roots)
        #expect(rescanned.map(\.path) == [managed.path])
        let reverted = try #require(rescanned.first)
        #expect(other.carriedForward(onto: reverted, remote: other.remote, status: other.status, proven: nil).remote == nil)
        try FileManager.default.removeItem(at: receipt)
        let removed = try #require(AppScanner.dedupeIdenticalInstalls([managed], caskroomPaths: roots).first)
        #expect(other.carriedForward(onto: removed, remote: other.remote, status: other.status, proven: nil).remote == nil)
    }

    @Test func identicalClassicBuildsKeepTheVendorTapCopyAndOneDirectCopy() async throws {
        let (root, managed) = try fixture(
            tap: "aimessoft/nipaplay-reload", version: "1.11.12",
            token: "nipaplay-reload", bundleID: com_aimessoft_nipaplay.bundleID)
        defer { try? FileManager.default.removeItem(at: root) }
        let roots = [root.appendingPathComponent("Caskroom").path]
        func directCopy(_ name: String) -> InstalledApp {
            InstalledApp(name: managed.name, bundleID: managed.bundleID, shortVersion: managed.shortVersion,
                         buildVersion: managed.buildVersion, path: root.appendingPathComponent(name),
                         isMASApp: false, sparkleFeedURL: nil)
        }
        let direct = directCopy("NipaPlay.app")
        let clone = directCopy("Archive/NipaPlay.app")
        let copies = AppScanner.dedupeIdenticalInstalls([direct, managed, clone], caskroomPaths: roots)
        #expect(copies.map(\.path) == [direct.path, managed.path])
        #expect(AppScanner.dedupeIdenticalInstalls([managed, direct, clone], caskroomPaths: roots)
            .map(\.path) == [managed.path, direct.path])
        let source = ThirdPartyCaskSource(caskroomPaths: roots) { _ in
            (0, Data(#"{"casks":[{"token":"nipaplay-reload","tap":"aimessoft/nipaplay-reload","version":"1.11.13","artifacts":[{"app":["NipaPlay.app"]}]}]}"#.utf8))
        }
        let results = await UpdateChecker(sources: [source, Vendor()]).check(copies)
        #expect(results.first { $0.app.path == direct.path }?.remote?.sourceName == "GitHub")
        #expect(results.first { $0.app.path == managed.path }?.remote?.sourceName == "Homebrew")
        let receipt = root.appendingPathComponent("Caskroom/nipaplay-reload/.metadata/INSTALL_RECEIPT.json")
        try Data(#"{"source":{"tap":"other/nipaplay-reload"}}"#.utf8).write(to: receipt)
        let otherCopies = AppScanner.dedupeIdenticalInstalls([managed, direct, clone], caskroomPaths: roots)
        #expect(otherCopies.map(\.path) == [managed.path, direct.path])
        let otherSource = ThirdPartyCaskSource(caskroomPaths: roots) { _ in
            (0, Data(#"{"casks":[{"token":"nipaplay-reload","tap":"other/nipaplay-reload","version":"1.11.13","artifacts":[{"app":["NipaPlay.app"]}]}]}"#.utf8))
        }
        let otherRows = await UpdateChecker(sources: [otherSource, Vendor()]).check(otherCopies)
        #expect(otherRows.first { $0.app.path == direct.path }?.remote?.sourceName == "GitHub")
        let other = try #require(otherRows.first { $0.app.path == managed.path })
        #expect(other.homebrewSourceIdentifier == "other/nipaplay-reload/nipaplay-reload")
        #expect(OneClickGateRegistry.withholding(other.app, offering: other.remote) != nil)
        let vendor = try #require(results.first { $0.app.path == managed.path })
        #expect(vendor.carriedForward(onto: other.app, remote: vendor.remote, status: vendor.status, proven: nil).remote == nil)
        #expect(other.carriedForward(onto: managed, remote: other.remote, status: other.status, proven: nil).remote == nil)
    }

    @Test(arguments: [
        ("com.aimessoft.nipaplay", "aimessoft/nipaplay-reload", "nipaplay-reload", "1.11.12", "1.11.13"),
        ("me.hyliu.fluentreader", "homebrew/cask", "fluent-reader", "1.3.1", "1.3.2"),
    ])
    func aReplacementUsesItsOwnCaskReceipt(
        _ fixtureInfo: (String, String, String, String, String)
    ) throws {
        let (id, tap, token, version, latest) = fixtureInfo
        let (root, app) = try fixture(tap: tap, version: version, token: token, bundleID: id)
        defer { try? FileManager.default.removeItem(at: root) }
        let roots = [root.appendingPathComponent("Caskroom").path]
        let owner = tap == "homebrew/cask" ? token : "\(tap)/\(token)"
        let direct = InstalledApp(
            name: app.name, bundleID: id, shortVersion: version, buildVersion: nil,
            path: root.appendingPathComponent("Direct.app"), isMASApp: false, sparkleFeedURL: nil)
        let found = AppScanner.dedupeIdenticalInstalls([direct, app], caskroomPaths: roots)
        #expect(found.map(\.path) == [direct.path, app.path])
        let scanned = try #require(AppScanner.dedupeIdenticalInstalls([app], caskroomPaths: roots).first)
        let update = RemoteVersion(shortVersion: latest, version: nil, downloadURL: nil, sourceName: "GitHub")
        let current = RemoteVersion(shortVersion: version, version: nil, downloadURL: nil,
                                    sourceName: "Homebrew", sourceIdentifier: owner)
        let offered = UpdateResult(app: app, remote: update, status: .updateAvailable(latest: latest))
        var confirmed = UpdateResult(app: scanned, remote: current, status: .upToDate)
        confirmed.homebrewSourceIdentifier = owner
        #expect(PreInstallGate.decision(offered: offered, confirmed: confirmed) == .alreadyCurrent)
        #expect(offered.carriedForward(onto: scanned, remote: update, status: offered.status, proven: nil).remote == nil)
        var alsoOwned = UpdateResult(app: scanned, remote: update, status: offered.status)
        alsoOwned.homebrewSourceIdentifier = owner
        #expect(PreInstallGate.decision(offered: alsoOwned, confirmed: confirmed) == .answerRegressed)
        #expect(alsoOwned.carriedForward(onto: scanned, remote: update, status: offered.status, proven: nil).remote != nil)
        let unmanaged = try #require(AppScanner.dedupeIdenticalInstalls([app], caskroomPaths: []).first)
        #expect(alsoOwned.carriedForward(onto: unmanaged, remote: update, status: offered.status, proven: nil).remote == nil)

        let failed = UpdateResult(app: scanned, remote: nil, status: .error("tap unavailable"))
        #expect(failed.carriedForward(onto: scanned, remote: nil, status: failed.status, proven: nil).status == failed.status)
        #expect(failed.carriedForward(onto: unmanaged, remote: nil, status: failed.status, proven: nil).status == .unknown)
    }

    @Test func storeAndDirectClassicBuildsKeepTheirOwnRows() {
        func copy(_ name: String, store: Bool) -> InstalledApp {
            InstalledApp(name: "NipaPlay", bundleID: com_aimessoft_nipaplay.bundleID,
                         shortVersion: "1.11.13", buildVersion: "1.11.13",
                         path: URL(fileURLWithPath: "/Applications/\(name).app"),
                         isMASApp: store, sparkleFeedURL: nil)
        }
        let store = copy("Store", store: true)
        let direct = copy("Direct", store: false)
        let clone = copy("Direct Clone", store: false)
        #expect(AppScanner.dedupeIdenticalInstalls([store, direct, clone], caskroomPaths: [])
            .map(\.path) == [store.path, direct.path])
    }

    private struct Vendor: UpdateSource {
        let name = "GitHub"
        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
            RemoteVersion(shortVersion: "99.0", version: nil, downloadURL: URL(string: "https://example.com/app.dmg"),
                          sourceName: name, vendorInstallerKind: .dmg)
        }
    }

    @Test func originalTapWinsOverNewerGitHub() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let inventory = BrewLocalInventory(caskroomPaths: [root.appendingPathComponent("Caskroom").path])
        #expect(inventory.isInstalled(caskToken: "example"))
        #expect(!inventory.isOfficialCandidate(caskToken: "example"))
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { args in
            #expect(args == ["info", "--json=v2", "--cask", "--", "example/tap/example"])
            return (0, Data(#"{"casks":[{"token":"example","tap":"example/tap","version":"2.0","auto_updates":true,"artifacts":[{"app":["Example.app"]}]}]}"#.utf8))
        }
        let result = await UpdateChecker(sources: [source, Vendor()]).check([app])[0]
        #expect(result.remote?.sourceName == "Homebrew")
        #expect(result.remote?.sourceIdentifier == "example/tap/example")
        #expect(result.remote?.shortVersion == "2.0")
        #expect(InstallCoordinator.route(for: result, requiresInstaller: false) == .homebrew)
    }

    /// The tap moved its cask to homebrew/cask through `tap_migrations.json`:
    /// `brew info --cask example/tap/example` then answers with the official
    /// cask (checked on brew 5, 2026-11-07, with a local tap migrating `iina`).
    /// The copy follows the official cask's rules, its `auto_updates` included.
    @Test(arguments: [true, false])
    func aTapMigratedToTheOfficialTapFollowsTheOfficialRules(autoUpdates: Bool) async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data("{\"casks\":[{\"token\":\"example\",\"tap\":\"homebrew/cask\",\"version\":\"1.0\",\"auto_updates\":\(autoUpdates)}]}".utf8))
        }
        let downstream = CountingVendor()
        let result = await UpdateChecker(sources: [source, downstream]).check([app])[0]
        #expect(result.homebrewSelfUpdating == autoUpdates)
        #expect(result.remote?.sourceName == (autoUpdates ? "GitHub" : "Homebrew"))
        #expect(result.homebrewSourceIdentifier == "example/tap/example")
        #expect(await downstream.calls == (autoUpdates ? 1 : 0))
    }

    /// A move to another third-party tap is someone else's package.
    @Test func aTapMigratedToAnotherThirdPartyTapFailsClosed() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data(#"{"casks":[{"token":"example","tap":"someone/else","version":"1.0","auto_updates":true}]}"#.utf8))
        }
        let downstream = CountingVendor()
        let result = await UpdateChecker(sources: [source, downstream],
            brewFallback: BrewFallbackPolicy(checksOtherSourcesByDefault: true)).check([app])[0]
        guard case .error = result.status else { Issue.record("Expected a failed check, got \(result.status)"); return }
        #expect(await downstream.calls == 0)
    }

    /// How the copy under test reached its fallback choice.
    enum FallbackSetup: CaseIterable, Sendable {
        case off, perCopy, byDefault, byDefaultButHomebrewOnly, perCopyBeatsBlockedDefault

        func policy(_ key: String) -> BrewFallbackPolicy {
            switch self {
            case .off: return BrewFallbackPolicy()
            case .perCopy: return BrewFallbackPolicy(allowedKeys: [key])
            case .byDefault: return BrewFallbackPolicy(checksOtherSourcesByDefault: true)
            case .byDefaultButHomebrewOnly:
                return BrewFallbackPolicy(checksOtherSourcesByDefault: true, blockedKeys: [key])
            case .perCopyBeatsBlockedDefault:
                return BrewFallbackPolicy(checksOtherSourcesByDefault: false, allowedKeys: [key])
            }
        }

        var enabled: Bool {
            switch self {
            case .off, .byDefaultButHomebrewOnly: return false
            case .perCopy, .byDefault, .perCopyBeatsBlockedDefault: return true
            }
        }
    }

    @Test(arguments: FallbackSetup.allCases, ["0.5", "1.0", "2.0"])
    func fallbackRequiresOptInAndNoBrewUpdate(setup: FallbackSetup, brewVersion: String) async throws {
        for tap in ["example/tap", "homebrew/cask"] { for autoUpdates in [true, false] {
            // Only an official cask's `auto_updates` stands in for the opt-in,
            // and only for a copy without its own choice.
            let selfUpdating = tap == "homebrew/cask" && autoUpdates
            let enabled = setup == .off ? selfUpdating : setup.enabled
            let (root, app) = try fixture(tap: tap)
            defer { try? FileManager.default.removeItem(at: root) }
            let json = Data("[{\"token\":\"example\",\"tap\":\"\(tap)\",\"version\":\"\(brewVersion)\",\"auto_updates\":\(autoUpdates),\"artifacts\":[{\"app\":[\"Example.app\"]}]}]".utf8)
            let source: any UpdateSource
            if tap == "homebrew/cask" {
                source = HomebrewCaskSource(
                    catalog: HomebrewCaskCatalog(testIndex: try HomebrewCaskCatalog.index(fromCatalogJSON: json)),
                    inventory: BrewLocalInventory(installedTokens: ["example"]))
            } else {
                source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
                    (0, Data("{\"casks\":".utf8) + json + Data("}".utf8))
                }
            }
            let downstream = CountingVendor()
            let result = await UpdateChecker(sources: [source, downstream],
                brewFallback: setup.policy(InstallPreferenceKey.key(for: app))).check([app])[0]
            let fallsThrough = enabled && brewVersion != "2.0"
            #expect(result.remote?.sourceName == (fallsThrough ? "GitHub" : "Homebrew"))
            #expect(await downstream.calls == (fallsThrough ? 1 : 0))
            #expect(result.homebrewSourceIdentifier != nil)
            #expect(result.homebrewSelfUpdating == selfUpdating, "\(tap) auto_updates=\(autoUpdates)")
            if !fallsThrough && brewVersion != "2.0" { #expect(!result.hasUpdate) }
        } }
    }

    @Test func homebrewOnlyWinsWhenBothChoicesAreRecorded() {
        let policy = BrewFallbackPolicy(checksOtherSourcesByDefault: true, allowedKeys: ["k"], blockedKeys: ["k"])
        #expect(policy.override(for: "k") == .homebrewOnly)
        #expect(!policy.checksOtherSources("k", selfUpdating: true))
        #expect(policy.checksOtherSources("other", selfUpdating: false))
    }

    private actor CountingVendor: UpdateSource {
        nonisolated let name = "GitHub"
        var calls = 0
        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
            calls += 1
            return try await Vendor().latestVersion(for: app)
        }
    }

    private func latestSource(root: URL, tap: String = "example/tap") -> ThirdPartyCaskSource {
        ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data("{\"casks\":[{\"token\":\"example\",\"tap\":\"\(tap)\",\"version\":\"latest\",\"auto_updates\":true}]}".utf8))
        }
    }

    @Test(arguments: FallbackSetup.allCases)
    func latestVersionFollowsTheFallbackChoice(setup: FallbackSetup) async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let downstream = CountingVendor()
        let result = await UpdateChecker(sources: [latestSource(root: root), downstream],
            brewFallback: setup.policy(InstallPreferenceKey.key(for: app))).check(app)
        #expect(result.homebrewSourceIdentifier == "example/tap/example")
        #expect(!result.homebrewSelfUpdating) // A third-party auto_updates is not an opt-in.
        #expect(await downstream.calls == (setup.enabled ? 1 : 0))
        if setup.enabled {
            #expect(result.remote?.sourceName == "GitHub")
            #expect(result.hasUpdate)
            #expect(InstallCoordinator.route(for: result, requiresInstaller: true) != .homebrew)
        } else {
            guard case .error(let message) = result.status else { Issue.record("Latest cannot prove up to date"); return }
            #expect(message.contains("version :latest"))
            #expect(!message.contains("trust"))
            #expect(result.remote == nil)
        }
    }

    @Test func latestWithoutAnotherSourceDoesNotClaimUpToDate() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = await UpdateChecker(sources: [latestSource(root: root)],
            brewFallback: BrewFallbackPolicy(checksOtherSourcesByDefault: true)).check(app)
        guard case .error(let message) = result.status else { Issue.record("No comparable version was found"); return }
        #expect(message.contains("version :latest"))
        #expect(result.homebrewSourceIdentifier == "example/tap/example")
        #expect(result.remote == nil)
    }

    @Test func latestFromAnotherTapStillFailsClosed() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let downstream = CountingVendor()
        let result = await UpdateChecker(sources: [latestSource(root: root, tap: "someone/else"), downstream],
            brewFallback: BrewFallbackPolicy(checksOtherSourcesByDefault: true)).check(app)
        guard case .error(let message) = result.status else { Issue.record("Wrong owner must fail closed"); return }
        #expect(message.contains("trust"))
        #expect(await downstream.calls == 0)
    }

    @Test func latestMigratedToOfficialTapKeepsSelfUpdatingPolicy() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let downstream = CountingVendor()
        let result = await UpdateChecker(sources: [latestSource(root: root, tap: "homebrew/cask"), downstream]).check(app)
        #expect(result.remote?.sourceName == "GitHub")
        #expect(result.homebrewSelfUpdating)
        #expect(result.homebrewSourceIdentifier == "example/tap/example")
        #expect(await downstream.calls == 1)
    }

    @Test(arguments: [false, true])
    func latestRetainsSigningGuards(recordedRefusal: Bool) async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        struct Downstream: UpdateSource {
            let name = "GitHub"
            let trust: InstallTrust
            func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
                RemoteVersion(shortVersion: "2.0", version: nil, downloadURL: URL(string: "https://example.com/app.dmg"),
                    sourceName: name, vendorInstallerKind: .dmg, installTrust: trust)
            }
        }
        let key = InstallPreferenceKey.key(for: app)
        let policy = BrewFallbackPolicy(checksOtherSourcesByDefault: true,
            signingRefusals: recordedRefusal ? [key: .init(team: "TEAMBREW01", version: "2.0")] : [:])
        let result = await UpdateChecker(sources: [latestSource(root: root), Downstream(
            trust: recordedRefusal ? .developerID : .publishedDigestOnly)], brewFallback: policy,
            installedTeam: { _ in "TEAMBREW01" }).check(app)
        guard case .error = result.status else { Issue.record("No eligible source answered"); return }
        #expect(result.remote == nil)
        #expect(result.homebrewSourceIdentifier == "example/tap/example")
        #expect(result.brewFallbackWithheldForSigning)
    }

    @Test func enabledFallbackWithoutAnotherSourceKeepsBrew() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data(#"{"casks":[{"token":"example","tap":"example/tap","version":"1.0"}]}"#.utf8))
        }
        let result = await UpdateChecker(sources: [source],
            brewFallback: BrewFallbackPolicy(allowedKeys: [InstallPreferenceKey.key(for: app)])).check([app])[0]
        #expect(result.remote?.sourceName == "Homebrew")
        #expect(result.status == .upToDate)
    }

    private final class OfflineProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }

    @Test func officialCatalogueFailureDoesNotAuthorizeFallbackOrBlockUnrelatedCopy() async throws {
        let (root, app) = try fixture(tap: "homebrew/cask")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineProtocol.self]
        let source = HomebrewCaskSource(catalog: HomebrewCaskCatalog(session: URLSession(configuration: config)),
            inventory: BrewLocalInventory(caskroomPaths: [root.appendingPathComponent("Caskroom").path]))
        let downstream = CountingVendor()
        let checker = UpdateChecker(sources: [source, downstream],
            brewFallback: BrewFallbackPolicy(allowedKeys: [InstallPreferenceKey.key(for: app)]))
        let result = await checker.check(app)
        guard case .error = result.status else { Issue.record("Known owner must fail closed"); return }
        #expect(await downstream.calls == 0)
        let unrelated = InstalledApp(name: "Example", bundleID: "example.app", shortVersion: "1.0", buildVersion: nil,
            path: root.appendingPathComponent("Other/Example.app"), isMASApp: false, sparkleFeedURL: nil)
        #expect(await checker.check(unrelated).remote?.sourceName == "GitHub")
    }

    @Test func officialAutoUpdatingCaskOnlyOwnsItsRecordedPath() async throws {
        let (root, app) = try fixture(tap: "homebrew/cask")
        defer { try? FileManager.default.removeItem(at: root) }
        let json = Data(#"[{"token":"example","version":"2.0","auto_updates":true,"artifacts":[{"app":["Example.app"]}]}]"#.utf8)
        let source = HomebrewCaskSource(
            catalog: HomebrewCaskCatalog(testIndex: try HomebrewCaskCatalog.index(fromCatalogJSON: json)),
            inventory: BrewLocalInventory(caskroomPaths: [root.appendingPathComponent("Caskroom").path]))
        let copy = InstalledApp(name: "Example", bundleID: "example.app", shortVersion: "0.5", buildVersion: nil,
            path: root.appendingPathComponent("Manual/Example.app"), isMASApp: false, sparkleFeedURL: nil)
        #expect(try await source.latestVersion(for: app)?.sourceIdentifier == "example")
        #expect(try await source.latestVersion(for: copy) == nil)
        let result = await UpdateChecker(sources: [source, Vendor()]).check(copy)
        #expect(result.remote?.sourceName == "GitHub")
    }

    @Test func officialReceiptContinuesToOtherSources() async throws {
        let (root, app) = try fixture(tap: "homebrew/cask")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            Issue.record("Official receipts must not enter the third-party route")
            return nil
        }
        let result = await UpdateChecker(sources: [source, Vendor()]).check([app])[0]
        #expect(result.remote?.sourceName == "GitHub")
        #expect(result.remote?.shortVersion == "99.0")
    }

    /// An official answer is a migration the tap declared, and is followed
    /// (`aTapMigratedToTheOfficialTapFollowsTheOfficialRules`); any other tap
    /// is not this copy's package.
    @Test(arguments: ["null", #""someone/else""#])
    func unreadableOrWrongTapCannotFallThrough(tap: String) async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data("{\"casks\":[{\"token\":\"example\",\"tap\":\(tap),\"version\":\"2.0\"}]}".utf8))
        }
        let result = await UpdateChecker(sources: [source, Vendor()],
            brewFallback: BrewFallbackPolicy(allowedKeys: [InstallPreferenceKey.key(for: app)])).check([app])[0]
        guard case .error = result.status else { Issue.record("Must fail closed, got \(result.status)"); return }
        #expect(result.remote == nil)
    }

    @Test func commandFailureCannotFallThrough() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in (1, Data()) }
        let result = await UpdateChecker(sources: [source, Vendor()],
            brewFallback: BrewFallbackPolicy(allowedKeys: [InstallPreferenceKey.key(for: app)])).check([app])[0]
        guard case .error = result.status else { Issue.record("Must fail closed"); return }
    }

    @Test func sameNamedCopyIsNotOwned() async throws {
        let (root, original) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = InstalledApp(name: original.name, bundleID: original.bundleID, shortVersion: "1.0", buildVersion: nil,
                                path: root.appendingPathComponent("Other/Example.app"), isMASApp: false, sparkleFeedURL: nil)
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            Issue.record("An unrelated copy must not query the tap"); return nil
        }
        #expect(try await source.latestVersion(for: copy) == nil)
    }

    @Test func qualifiedInstallerKeepsTapAndUsesUpgrade() {
        #expect(HomebrewInstaller.installArguments(caskToken: "example/tap/example") ==
                ["upgrade", "--cask", "--greedy", "--", "example/tap/example"])
        #expect(HomebrewInstaller.installArguments(caskToken: "example/tap/example", dryRun: true) ==
                ["upgrade", "--cask", "--greedy", "--dry-run", "--", "example/tap/example"])
        #expect(HomebrewInstaller.installArguments(caskToken: "official") ==
                ["install", "--cask", "--force", "--", "official"])
    }

    @Test func retainsFullCaskIdentityAndPinStateFromTheOwningTap() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = ThirdPartyCaskSource(caskroomPaths: [root.appendingPathComponent("Caskroom").path]) { _ in
            (0, Data(#"{"casks":[{"token":"example","tap":"example/tap","version":"1.0,102","installed":"1.0,101","pinned":true}]}"#.utf8))
        }
        let remote = try await source.latestVersion(for: app)
        #expect(remote?.homebrewCaskVersion == "1.0,102")
        #expect(remote?.homebrewInstalledCaskVersion == "1.0,101")
        #expect(remote?.homebrewPinned == true)
        #expect(remote?.shortVersion == "1.0")
        #expect(remote?.version == nil)
    }


    @Test(arguments: ["homebrew/cask", "example/tap"])
    func missingStagedLinkUsesOnlyTheExistingVersionMatchedReceiptTarget(tap: String) async throws {
        let (root, app) = try fixture(tap: tap)
        defer { try? FileManager.default.removeItem(at: root) }
        let cask = root.appendingPathComponent("Caskroom/example")
        let metadata = cask.appendingPathComponent(".metadata/1.0/20261117000000/Casks")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        try Data().write(to: metadata.appendingPathComponent("example.rb"))
        let receipt: [String: Any] = [
            "source": ["tap": tap, "version": "1.0"],
            "uninstall_artifacts": [["app": ["Example.app", ["target": app.path.path]]]],
        ]
        try JSONSerialization.data(withJSONObject: receipt).write(to: cask.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))
        try FileManager.default.removeItem(at: cask.appendingPathComponent("1.0/Example.app"))
        let roots = [root.appendingPathComponent("Caskroom").path]
        let owners = await ThirdPartyCaskSource.ownership(in: roots, includeOfficial: true)
        #expect(owners.count == 1)
        #expect(owners.first?.paths == [app.path.standardizedFileURL.resolvingSymlinksInPath().path])

        // Matching a filename somewhere else is insufficient.
        let copy = root.appendingPathComponent("Other/Example.app")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        #expect(owners.first?.paths.contains(copy.path) == false)
        var wrongVersion = receipt
        wrongVersion["source"] = ["tap": tap, "version": "0.9"]
        try JSONSerialization.data(withJSONObject: wrongVersion).write(to: cask.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))
        let stale = await ThirdPartyCaskSource.ownership(in: roots, includeOfficial: true)
        #expect(stale.first?.paths.isEmpty == true)
    }


    @Test func migratedTokenDirectoryAliasDoesNotClaimTheCanonicalApp() async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let caskroom = root.appendingPathComponent("Caskroom")
        try FileManager.default.createSymbolicLink(at: caskroom.appendingPathComponent("old-example"),
            withDestinationURL: caskroom.appendingPathComponent("example"))
        let owners = await ThirdPartyCaskSource.ownership(in: [caskroom.path])
        let appPath = app.path.standardizedFileURL.resolvingSymlinksInPath().path
        let appOwners = owners.filter { $0.paths.contains(appPath) }
        #expect(Set(appOwners.map(\.token)) == ["example"])
    }


    enum PartialLinks: CaseIterable, Sendable, Equatable {
        case missingMain, relocatedMain, missingHelper
    }

    @Test(arguments: PartialLinks.allCases)
    func receiptFallbackIsPerArtifactAndDoesNotAdoptARelocatedArtifactsOldTarget(state: PartialLinks) async throws {
        let (root, app) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let cask = root.appendingPathComponent("Caskroom/example")
        let staged = cask.appendingPathComponent("1.0")
        let metadata = cask.appendingPathComponent(".metadata/1.0/20261117000000/Casks")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        try Data().write(to: metadata.appendingPathComponent("example.rb"))
        let helper = root.appendingPathComponent("Applications/Helper.app")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        // Equal basenames in different artifact source folders must remain
        // independent. Matching only lastPathComponent would hide the main app.
        let helperLink = staged.appendingPathComponent("Tools/Example.app")
        try FileManager.default.createDirectory(at: helperLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: helperLink, withDestinationURL: helper)
        let receipt: [String: Any] = [
            "source": ["tap": "example/tap", "version": "1.0"],
            "uninstall_artifacts": [
                ["app": ["Example.app", ["target": app.path.path]]],
                ["app": ["Tools/Example.app", ["target": helper.path]]],
            ],
        ]
        try JSONSerialization.data(withJSONObject: receipt).write(to: cask.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))
        let mainLink = staged.appendingPathComponent("Example.app")
        var expectedMain = app.path
        switch state {
        case .missingMain:
            try FileManager.default.removeItem(at: mainLink)
        case .relocatedMain:
            let moved = root.appendingPathComponent("Moved/Example.app")
            try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
            try FileManager.default.removeItem(at: mainLink)
            try FileManager.default.createSymbolicLink(at: mainLink, withDestinationURL: moved)
            expectedMain = moved
        case .missingHelper:
            try FileManager.default.removeItem(at: helperLink)
        }
        let owners = await ThirdPartyCaskSource.ownership(in: [root.appendingPathComponent("Caskroom").path])
        #expect(owners.count == 1)
        #expect(owners.first?.paths == Set([expectedMain, helper].map {
            $0.standardizedFileURL.resolvingSymlinksInPath().path
        }))
        if state == .relocatedMain {
            #expect(owners.first?.paths.contains(app.path.standardizedFileURL.resolvingSymlinksInPath().path) == false)
        }
    }

}
