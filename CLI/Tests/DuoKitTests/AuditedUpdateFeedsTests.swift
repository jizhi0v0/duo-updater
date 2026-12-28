import Foundation
import Testing
@testable import DuoKit
@testable import DuoUpdaterCore

@Suite struct AuditedUpdateFeedsTests {

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func isElectron(_ entry: AuditedUpdateFeeds.Entry) -> Bool {
        if case .electron = entry.source { return true }
        return false
    }

    private func sparkleDetails(
        _ entry: AuditedUpdateFeeds.Entry
    ) -> (feed: URL, publicKey: String?, channelNames: Set<String>)? {
        guard case .sparkle(let feed, let publicKey, let channelNames) = entry.source else {
            return nil
        }
        return (feed, publicKey, channelNames)
    }

    private func entry(_ bundleID: String, trackID: String) -> AuditedUpdateFeeds.Entry? {
        AuditedUpdateFeeds.entries.first {
            $0.bundleID == bundleID && $0.trackID == trackID
        }
    }

    /// Reads only the authoritative section's app-audit links, stopping at the
    /// next level-two heading so later audit categories do not inflate coverage.
    private func indexedAuditDocuments(in section: String) throws -> Set<String> {
        let readmeURL = repositoryRoot.appending(path: "docs/app-audits/README.md")
        let lines = try String(contentsOf: readmeURL, encoding: .utf8)
            .components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("## \(section) ") }) else {
            Issue.record("Missing README section: \(section)")
            return []
        }

        var documents = Set<String>()
        for line in lines.dropFirst(start + 1) {
            if line.hasPrefix("## ") { break }
            guard line.hasPrefix("- [x] "),
                  let linkStart = line.range(of: "](")?.upperBound,
                  let linkEnd = line[linkStart...].firstIndex(of: ")")
            else { continue }
            let target = String(line[linkStart..<linkEnd])
            guard target.hasSuffix(".md") else { continue }
            documents.insert("docs/app-audits/\(target)")
        }
        return documents
    }

    private func fileExists(_ repoRelativePath: String) -> Bool {
        FileManager.default.fileExists(
            atPath: repositoryRoot.appending(path: repoRelativePath).path)
    }

    @Test func recipeIDsAreUniqueAndCopyGroupsRemainDistinct() {
        let ids = AuditedUpdateFeeds.entries.map(\.recipeID)
        #expect(ids.count == Set(ids).count, "duplicate recipe IDs: \(ids)")

        let douchat = AuditedUpdateFeeds.entries.filter {
            $0.bundleID == "ai.thinkany.douchat"
        }
        #expect(douchat.count == 2)
        #expect(Set(douchat.map(\.recipeID)) == [
            "electron:ai.thinkany.douchat:stable:legacy-root",
            "electron:ai.thinkany.douchat:stable:thinkany",
        ])
    }

    @Test func linearMouseCatalogPreservesBothTracksAndDeclaredFeedAddresses() {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.lujjjh.LinearMouse" }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.lujjjh.LinearMouse:stable",
            "sparkle:com.lujjjh.LinearMouse:beta",
            "sparkle:com.lujjjh.LinearMouse:stable:legacy-feed",
            "sparkle:com.lujjjh.LinearMouse:beta:legacy-feed",
        ])
        for entry in entries {
            let details = sparkleDetails(entry)
            let host = entry.copyGroup == "legacy-feed" ? "app.linearmouse.org" : "linearmouse.app"
            #expect(details?.feed == URL(string: "https://\(host)/appcast.xml"))
            #expect(details?.channelNames == (entry.trackID == "beta" ? ["beta"] : []))
            #expect(details?.publicKey == nil)
        }
    }

    @Test func allCatalogURLsArePublicHTTPSWithoutCredentials() {
        for entry in AuditedUpdateFeeds.entries {
            let url: URL?
            if case .electron(let config) = entry.source {
                url = config.url.flatMap(URL.init(string:))
            } else {
                url = sparkleDetails(entry)?.feed
            }
            guard let url else {
                Issue.record("Missing or invalid URL for \(entry.recipeID)")
                continue
            }
            #expect(url.scheme == "https", "non-HTTPS URL: \(entry.recipeID)")
            #expect(url.host != nil, "URL without public host: \(entry.recipeID)")
            #expect(url.user == nil && url.password == nil,
                    "credentials in URL: \(entry.recipeID)")
            #expect(url.fragment == nil, "fragment in catalog URL: \(entry.recipeID)")
            if entry.recipeID == "sparkle:com.rogueamoeba.audiohijack:stable" {
                #expect(url == SparkleFeedCatalog.feed(forBundleID: entry.bundleID))
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                #expect(items == [
                    URLQueryItem(name: "format", value: "sparkle"),
                    URLQueryItem(name: "bundleid", value: entry.bundleID),
                    URLQueryItem(name: "platform", value: "osx"),
                    URLQueryItem(name: "arch", value: "arm64"),
                    URLQueryItem(name: "system", value: HostOS.numericVersion().replacingOccurrences(of: ".", with: "")),
                ])
            } else if entry.auditDocument == "docs/app-audits/com-rogueamoeba-airfoil.md" {
                #expect(url == SparkleFeedCatalog.feed(forBundleID: entry.bundleID))
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                #expect(items?.first(where: { $0.name == "bundleid" })?.value == entry.bundleID)
                #expect(items?.first(where: { $0.name == "version" })?.value != nil)
            } else if entry.recipeID == "sparkle:studio.fireball.OneSwitch:beta" {
                #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                    URLQueryItem(name: "beta", value: "1"),
                ])
            } else if entry.recipeID == "sparkle:com.panic.Transmit:stable" {
                #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                    URLQueryItem(name: "appName", value: "Transmit 5"),
                    URLQueryItem(name: "appVersion", value: "5"),
                ])
            } else if entry.recipeID == "sparkle:com.gifox.gifox2:stable" {
                #expect(url == SparkleFeedCatalog.feed(forBundleID: entry.bundleID))
                #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                    URLQueryItem(name: "prereleases", value: "false"),
                ])
            } else {
                #expect(url.query == nil, "query in catalog URL: \(entry.recipeID)")
            }
        }
    }

    @Test func oneSwitchMonitorsBothOfficialFeeds() throws {
        let bundleID = "studio.fireball.OneSwitch"
        let entries = AuditedUpdateFeeds.entries.filter {
            $0.bundleID.lowercased().hasPrefix(bundleID.lowercased())
        }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:studio.fireball.OneSwitch:stable", "sparkle:studio.fireball.OneSwitch:beta",
        ])
        let stable = try #require(entries.first { $0.channel == .stable }.flatMap(sparkleDetails))
        let beta = try #require(entries.first { $0.channel == .beta }.flatMap(sparkleDetails))
        let bindings = ChannelBinding.feedVerificationCases.filter { $0.bundleID == bundleID }
        #expect(Set(bindings.map(\.feed)) == [stable.feed, beta.feed])
        #expect(bindings.contains { $0.resolution?.channel == .stable && $0.feed == stable.feed })
        #expect(bindings.contains { $0.resolution?.channel == .beta && $0.feed == beta.feed })
        #expect(stable.publicKey == "z2lwSPpfFZuIZGl/+GHlMOyf7SmeKV0IbVvvs6rF4Xg=")
        #expect(stable.publicKey == beta.publicKey)
        #expect(stable.channelNames.isEmpty && beta.channelNames.isEmpty)
    }

    @Test func pikaNightlyUsesBothPreferenceResolvedFeeds() throws {
        let bundleID = "com.superhighfives.Pika"
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.superhighfives.Pika:stable", "sparkle:com.superhighfives.Pika:beta",
        ])
        let bindings = ChannelBinding.feedVerificationCases.filter { $0.bundleID == bundleID }
        for entry in entries {
            let feed = try #require(sparkleDetails(entry))
            #expect(feed.publicKey == "+hHTCW8zfGxSQeowmFxlZzE4N/fxolLQRpA7zLlzBvk=")
            #expect(bindings.contains { $0.resolution?.channel == entry.channel && $0.feed == feed.feed })
        }
    }

    @Test func cnP2MonitorsEachObservedGenericTrack() throws {
        let expected: Set<String> = [
            "electron:cn.apifox.app:stable", "electron:cn.apifox.app:alpha",
            "sparkle:com.izual.Easydict:stable", "sparkle:com.izual.Easydict:beta",
            "sparkle:com.ripperhe.Bob:stable",
        ]
        let ids: Set<String> = ["cn.apifox.app", "com.izual.Easydict", "com.ripperhe.Bob"]
        let rows = AuditedUpdateFeeds.entries.filter { ids.contains($0.bundleID) }
        #expect(Set(rows.map(\.recipeID)) == expected)
        let alpha = try #require(entry("cn.apifox.app", trackID: "alpha"))
        #expect(alpha.app.electronUpdate?.manifestURL?.lastPathComponent == "alpha-mac.yml")
        let beta = try #require(entry("com.izual.Easydict", trackID: "beta").flatMap(sparkleDetails))
        #expect(beta.channelNames == ["beta"])
    }

    @Test func wolaiNightlyFollowsEachInstalledManifest() throws {
        let id = "com.wolai.app"
        let targets = InstallVerify.auditedTargets(only: [id])
        #expect(Set(targets.map(\.recipeID)) == [
            "electron:com.wolai.app:stable", "electron:com.wolai.app:beta",
        ])

        // Only the beta bundle declares a channel. Omitting it on both
        // inventory rows would fetch the stable ZIP twice.
        let declaration = "provider: generic\nurl: https://cdn.wostatic.cn/dist/installers/\n"
        for (track, suffix) in [("stable", ""), ("beta", "channel: beta\n")] {
            let installed = try #require(ElectronUpdateConfig.parse(declaration + suffix)?.manifestURL)
            let monitor = try #require(entry(id, trackID: track))
            #expect(monitor.app.electronUpdate?.manifestURL == installed)
        }
    }

    @Test func catalogCoversEveryIndexedRowOrNamesAWholeRowGap() throws {
        let electronRows = try indexedAuditDocuments(in: "Electron-covered")
        let sparkleRows = try indexedAuditDocuments(in: "Sparkle-covered")
        let electronEntries = AuditedUpdateFeeds.entries.filter(isElectron)
        let sparkleEntries = AuditedUpdateFeeds.entries.filter { sparkleDetails($0) != nil }
        let electronDocuments = Set(electronEntries.map(\.auditDocument))
        let sparkleDocuments = Set(sparkleEntries.map(\.auditDocument))
        let excludedDocuments = Set(AuditedUpdateFeeds.uncoveredRows.map(\.auditDocument))

        #expect(electronDocuments == electronRows)
        #expect(sparkleDocuments.isDisjoint(with: excludedDocuments))
        #expect(sparkleDocuments.union(excludedDocuments) == sparkleRows)
        #expect(excludedDocuments == [
            "docs/app-audits/now-typeless-desktop.md",
            "docs/app-audits/com-openai-atlas.md",
        ])

        for document in electronDocuments.union(sparkleDocuments)
            .union(excludedDocuments)
        {
            #expect(fileExists(document), "missing audit document: \(document)")
        }

        let allIndexedDocuments = electronRows.union(sparkleRows)
        #expect(AuditedUpdateFeeds.uncoveredTracks.allSatisfy {
            !allIndexedDocuments.isDisjoint(with: [$0.auditDocument])
                && !$0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && fileExists($0.auditDocument)
        })
        let trackGapIDs = AuditedUpdateFeeds.uncoveredTracks.map(\.id)
        #expect(trackGapIDs.count == Set(trackGapIDs).count)
    }

    @Test func inputSourceProTracksUseSeparateAppcasts() throws {
        let bundleID = "com.runjuu.Input-Source-Pro"
        #expect(Set(InstallVerify.auditedTargets(only: [bundleID]).map(\.recipeID)) == [
            "sparkle:com.runjuu.Input-Source-Pro:stable",
            "sparkle:com.runjuu.Input-Source-Pro:beta",
        ])
        for track in ["stable", "beta"] {
            let details = try #require(entry(bundleID, trackID: track).flatMap(sparkleDetails))
            #expect(details.feed.absoluteString == "https://inputsource.pro/\(track)/appcast.xml")
            #expect(details.channelNames.isEmpty)
            #expect(details.publicKey == "oVx6o5OjVhhAmgHLxajfyBWZL+aU0C27ncWAaDl1nXI=")
        }
    }

    @Test func yesPlayMusicUsesItsSignedAppleSiliconFeed() throws {
        let bundleID = "com.0xtangerine.yesplaymusic"
        let details = try #require(entry(bundleID, trackID: "stable").flatMap(sparkleDetails))
        #expect(details.feed.absoluteString ==
            "https://github.com/qier222/YesPlayMusic/releases/latest/download/appcast-macos.xml")
        #expect(details.publicKey == "kszgacVkHhM83zL9mwuPcWoFUbbGWtO0+P77AQPYV/s=")
        #expect(SparkleFeedCatalog.feed(forBundleID: "com.electron.yesplaymusic") == nil)
        #expect(SparkleFeedCatalog.feed(forBundleID: "app.r3play") == nil)
    }

    @Test func dockDoorUsesTheSameSignedFeedForBothPreferences() throws {
        let bundleID = "com.ethanbills.DockDoor"
        let targets = InstallVerify.auditedTargets(only: [bundleID])
        #expect(Set(targets.map(\.recipeID)) == [
            "sparkle:com.ethanbills.DockDoor:stable",
            "sparkle:com.ethanbills.DockDoor:beta",
        ])
        let stable = try #require(entry(bundleID, trackID: "stable").flatMap(sparkleDetails))
        let beta = try #require(entry(bundleID, trackID: "beta").flatMap(sparkleDetails))
        #expect(stable.feed == beta.feed)
        #expect(stable.publicKey == "ANSWtGdda5j5Jgr53GvK7uE4KLaVs2cNFD8nKWXWrlI=")
        #expect(stable.publicKey == beta.publicKey)
        #expect(stable.channelNames.isEmpty && beta.channelNames == ["beta"])
    }

    @Test func transmissionMonitorsTheSignedAndLegacyTrustGroups() throws {
        let bundleID = "org.m0k.transmission"
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(InstallVerify.auditedTargets(only: [bundleID]).map(\.recipeID)) == [
            "sparkle:org.m0k.transmission:stable",
            "sparkle:org.m0k.transmission:stable:legacy-dsa",
            "sparkle:org.m0k.transmission:stable:legacy-http-dsa",
            "sparkle:org.m0k.transmission:beta",
            "sparkle:org.m0k.transmission:beta:legacy-dsa",
            "sparkle:org.m0k.transmission:beta:legacy-http-dsa",
        ])
        #expect(Set(entries.map(\.channel)) == [.stable, .beta])
        #expect(Set(entries.compactMap { sparkleDetails($0)?.feed.absoluteString }) == [
            "https://update.transmissionbt.com/appcast.xml",
        ])
        let keyed = entries.filter(\.usesRecordedSparkleKey)
        #expect(Set(keyed.map(\.channel)) == [.stable, .beta])
        #expect(Set(keyed.compactMap { sparkleDetails($0)?.publicKey }) == [
            "7z50Cf3+j+rhWuwFKn6C5T+SEeZoqoQ3E02Xkj+cyN8=",
        ])
        let legacy = entries.filter { !$0.usesRecordedSparkleKey }
        #expect(legacy.count == 4)
        #expect(legacy.allSatisfy { sparkleDetails($0)?.publicKey == nil })
    }

    @Test func scappleInventoryKeepsStableFeedsAndTrustGroupsSeparate() throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.literatureandlatte.scapple" }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.literatureandlatte.scapple:stable",
            "sparkle:com.literatureandlatte.scapple:stable:legacy-feed",
            "sparkle:com.literatureandlatte.scapple:stable:legacy-dsa",
        ])
        #expect(Set(entries.compactMap { sparkleDetails($0)?.feed.path }) == [
            "/updates/mac-scapple/scapple.xml",
            "/downloads/scapple/scapple.xml",
        ])
        let legacyDSA = try #require(entries.first { $0.copyGroup == "legacy-dsa" })
        let legacyEdDSA = try #require(entries.first { $0.copyGroup == "legacy-feed" })
        #expect(sparkleDetails(legacyDSA)?.publicKey == nil)
        #expect(!legacyDSA.usesRecordedSparkleKey)
        #expect(sparkleDetails(legacyEdDSA)?.publicKey != nil)
    }

    @Test func transmitInventoryMonitorsOnlyThePublishedTransmit5Track() {
        let bundleID = "com.panic.Transmit"
        let targets = InstallVerify.auditedTargets(only: [bundleID])
        #expect(Set(targets.map(\.recipeID)) == ["sparkle:com.panic.Transmit:stable"])
        let gaps = AuditedUpdateFeeds.uncoveredTracks.filter { $0.bundleID == bundleID }
        #expect(Set(gaps.map(\.trackID)) == ["legacy-4", "transmit-6-beta"])
    }

    @Test func towerTracksMatchTheirRuntimeFeeds() throws {
        let bundleID = "com.fournova.Tower3"
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.fournova.Tower3:stable", "sparkle:com.fournova.Tower3:beta",
        ])
        let bindings = ChannelBinding.feedVerificationCases.filter { $0.bundleID == bundleID }
        for entry in entries {
            let details = try #require(sparkleDetails(entry))
            #expect(bindings.contains { $0.feed == details.feed && $0.resolution?.channel == entry.channel })
            #expect(details.publicKey == nil)
        }
    }

    @Test func acornInventoryCoversBothBindingFeeds() {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.flyingmeat.Acorn8" }
        let bindings = ChannelBinding.feedVerificationCases.filter { $0.bundleID == "com.flyingmeat.Acorn8" }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.flyingmeat.Acorn8:stable", "sparkle:com.flyingmeat.Acorn8:beta",
        ])
        for entry in entries {
            #expect(bindings.contains {
                $0.resolution?.channel == entry.channel && $0.feed == sparkleDetails(entry)?.feed
            })
            #expect(sparkleDetails(entry)?.publicKey == nil)
        }
    }

    @Test func rexInventoryCoversUniversalAndArm64Feeds() {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.superlogical.rex" }
        let bindings = ChannelBinding.feedVerificationCases.filter { $0.bundleID == "com.superlogical.rex" }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.superlogical.rex:stable", "sparkle:com.superlogical.rex:preview", "sparkle:com.superlogical.rex:snapshot",
            "sparkle:com.superlogical.rex:stable:universal", "sparkle:com.superlogical.rex:preview:universal", "sparkle:com.superlogical.rex:snapshot:universal",
        ])
        for entry in entries {
            #expect(bindings.contains {
                $0.resolution?.channel == entry.channel && $0.feed == sparkleDetails(entry)?.feed
            })
        }
    }

    @Test func ukeleleInventoryMonitorsThePublicStablePackage() throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "org.sil.ukelele" }
        #expect(Set(entries.map(\.recipeID)) == ["sparkle:org.sil.ukelele:stable"])
        let stable = try #require(entries.first)
        let details = try #require(sparkleDetails(stable))
        #expect(details.feed == SparkleFeedCatalog.feed(forBundleID: stable.bundleID))
        #expect(details.publicKey == "akGj2v0tJZhSIxt8IgV4Xx5lr7paN6sIshhWKJLPkVw=")
        #expect(AuditedUpdateFeeds.uncoveredTracks.contains { $0.id == "org.sil.ukelele:beta" })
    }

    @Test(arguments: ["li.zihua.medis2", "com.mowglii.ItsycalApp"])
    func legacyCopiesUseTheCurrentFeedWithoutInheritingItsKey(_ bundleID: String) throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:\(bundleID):stable", "sparkle:\(bundleID):stable:legacy-no-key",
        ])
        let current = try #require(entries.first { $0.copyGroup == nil })
        let legacy = try #require(entries.first { $0.copyGroup == "legacy-no-key" })
        #expect(legacy.app.sparkleFeedURL == current.app.sparkleFeedURL)
        #expect(current.app.sparkleEdPublicKey != nil && current.usesRecordedSparkleKey)
        #expect(legacy.app.sparkleEdPublicKey == nil && !legacy.usesRecordedSparkleKey)
    }

    @Test(arguments: [
        ("local.splat", false), ("dev.farol.Farol", false),
        ("com.arunbrahma.purr", false), ("rs.in.olujic.dimmerly", true),
    ])
    func feedlessCopiesKeepTheirOwnTrustGroup(bundleID: String, requiresSignedFeed: Bool) throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:\(bundleID):stable", "sparkle:\(bundleID):stable:legacy-no-key",
        ])
        let current = try #require(entries.first { $0.copyGroup == nil })
        let legacy = try #require(entries.first { $0.copyGroup == "legacy-no-key" })
        let fallback = try #require(SparkleFeedCatalog.feed(forBundleID: bundleID))
        #expect(current.app.sparkleFeedURL == fallback)
        #expect(legacy.app.sparkleFeedURL == fallback)
        #expect(current.app.sparkleEdPublicKey != nil && current.usesRecordedSparkleKey)
        #expect(legacy.app.sparkleEdPublicKey == nil && !legacy.usesRecordedSparkleKey)
        #expect(current.signedFeedPublicKey == (requiresSignedFeed ? current.app.sparkleEdPublicKey : nil))
        #expect(legacy.signedFeedPublicKey == nil)
    }

    @Test func magicQuitInventoryKeepsLegacyAndEd25519TrustSeparate() throws {
        let bundleID = "com.MagicQuit"
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.MagicQuit:stable:ed25519",
            "sparkle:com.MagicQuit:stable:legacy-no-key",
        ])
        let current = try #require(entries.first { $0.copyGroup == "ed25519" })
        let legacy = try #require(entries.first { $0.copyGroup == "legacy-no-key" })
        let currentSource = try #require(sparkleDetails(current))
        let legacySource = try #require(sparkleDetails(legacy))
        #expect(currentSource.publicKey == "wFrCgZt+qwG6/UbxYscLbW9m2ttAS5AvQMC9ROCZr7g=")
        #expect(legacySource.publicKey == nil)
        #expect(currentSource.feed == SparkleFeedCatalog.feed(forBundleID: bundleID))
        #expect(legacySource.feed == currentSource.feed)
        #expect(currentSource.channelNames.isEmpty && legacySource.channelNames.isEmpty)
    }

    @Test(arguments: ["com.crisp.app", "br.com.damascenorafael.reminders-menubar", "org.Petrichor"])
    func supplementalSparkleTargetsKeepLegacyTrustSeparate(_ bundleID: String) throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:\(bundleID):stable", "sparkle:\(bundleID):stable:legacy-no-key",
        ])
        let current = try #require(entries.first { $0.copyGroup == nil })
        let legacy = try #require(entries.first { $0.copyGroup == "legacy-no-key" })
        let currentSource = try #require(sparkleDetails(current))
        let legacySource = try #require(sparkleDetails(legacy))
        #expect(currentSource.feed == SparkleFeedCatalog.feed(forBundleID: bundleID))
        #expect(legacySource.feed == currentSource.feed)
        #expect(currentSource.publicKey != nil && current.usesRecordedSparkleKey)
        #expect(legacySource.publicKey == nil && !legacy.usesRecordedSparkleKey)
        #expect(current.signedFeedPublicKey == (bundleID == "com.crisp.app" ? currentSource.publicKey : nil))
        #expect(legacy.signedFeedPublicKey == nil)
    }

    @Test func nodaAndKuvoKeepTheirDistinctInstallerSources() throws {
        let ids = Set(InstallVerify.auditedTargets(only: ["app.noda.mac", "run.kuvo.code"]).map(\.recipeID))
        #expect(ids == [
            "sparkle:app.noda.mac:stable", "sparkle:run.kuvo.code:stable",
            "sparkle:run.kuvo.code:beta", "sparkle:run.kuvo.code:beta:beta-feed",
        ])
        let noda = try #require(entry("app.noda.mac", trackID: "stable").flatMap(sparkleDetails))
        #expect(noda.feed.absoluteString == "https://woodui.com/noda/appcast.xml")
        #expect(noda.publicKey == "y35yAT45nOPHTEkzdXLCeBbDmhIWHQLarFlMRaMUOVA=")
        for row in AuditedUpdateFeeds.entries where row.bundleID == "run.kuvo.code" {
            let details = try #require(sparkleDetails(row))
            let path = row.copyGroup == "beta-feed" ? "kuvo/releases/download/beta" : "kuvo-code/releases/latest/download"
            #expect(details.feed.absoluteString == "https://github.com/serhatandic/\(path)/appcast.xml")
            #expect(details.channelNames == (row.channel == .beta ? ["beta"] : []))
            #expect(details.publicKey == "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=")
        }
    }

    @Test func royalTSXInventoryKeepsTheTwoDeclaredFeedsSeparate() throws {
        let bundleID = "com.lemonmojo.RoyalTSX.App"
        let rows = AuditedUpdateFeeds.entries.filter { $0.bundleID == bundleID }
        #expect(Set(rows.map(\.recipeID)) == [
            "sparkle:com.lemonmojo.RoyalTSX.App:stable",
            "sparkle:com.lemonmojo.RoyalTSX.App:stable:v26",
            "sparkle:com.lemonmojo.RoyalTSX.App:beta",
        ])

        let stable = try #require(rows.first { $0.channel == .stable && $0.copyGroup == nil })
        let beta = try #require(entry(bundleID, trackID: "beta"))
        let stableDetails = try #require(sparkleDetails(stable))
        let betaDetails = try #require(sparkleDetails(beta))
        let current = try #require(rows.first { $0.copyGroup == "v26" })
        let details = try #require(sparkleDetails(current))
        #expect(current.channel == .stable && details.channelNames.isEmpty)
        #expect(details.feed == betaDetails.feed && details.publicKey == betaDetails.publicKey)
        #expect(stableDetails.feed.absoluteString == "https://royaltsx-v6.royalapps.com/updates_stable")
        #expect(stableDetails.channelNames.isEmpty)
        #expect(stableDetails.publicKey == nil)
        #expect(betaDetails.feed.absoluteString == "https://royaltsx-v26.royalapps.com/app/updates")
        #expect(betaDetails.channelNames == ["beta"])
        #expect(betaDetails.publicKey != nil)
    }

    @Test func criticalElectronAndSparkleConfigurationsKeepTheirTracks() throws {
        let legacyDouchat = try #require(entry("ai.thinkany.douchat", trackID: "stable"))
        let currentDouchat = try #require(AuditedUpdateFeeds.entries.first {
            $0.bundleID == "ai.thinkany.douchat" && $0.copyGroup == "thinkany"
        })
        guard case .electron(let legacyConfig) = legacyDouchat.source,
              case .electron(let currentConfig) = currentDouchat.source
        else {
            Issue.record("Douchat should remain an Electron feed")
            return
        }
        #expect(legacyDouchat.copyGroup == "legacy-root")
        #expect(legacyConfig.url == "https://cdn.douchat.ai")
        #expect(currentConfig.url == "https://cdn.douchat.ai/thinkany")
        #expect(legacyConfig.channel == "latest" && currentConfig.channel == "latest")
        #expect(legacyDouchat.recipeID != currentDouchat.recipeID)

        let dsh = try #require(entry("com.deepseek.dsh", trackID: "stable"))
        guard case .electron(let dshConfig) = dsh.source else {
            Issue.record("DeepSeek Harness should remain an Electron feed")
            return
        }
        #expect(dsh.channel == .stable)
        #expect(dshConfig.channel == "nightly")
        #expect(dshConfig.url == "https://download.deepseek.com/dsh-desk/feeds/mac-arm64/")

        let testRelease = try #require(entry(
            "com.googlecode.iterm2", trackID: "test-release"))
        let testReleaseDetails = try #require(sparkleDetails(testRelease))
        #expect(testRelease.channel == .beta)
        #expect(testReleaseDetails.feed.absoluteString
            == "https://iterm2.com/appcasts/testing_modern.xml")
        #expect(testReleaseDetails.channelNames.isEmpty)
        #expect(testReleaseDetails.publicKey
            == "xdqAa0KXBPhMbUrutVTe87i6U7yWf7WKaCeRG7AAZ0w=")

        let rc = try #require(entry("com.typewhisper.mac", trackID: "release-candidate"))
        let rcDetails = try #require(sparkleDetails(rc))
        #expect(rc.channel == .rc)
        #expect(rcDetails.channelNames == ["release-candidate"])
        let daily = try #require(entry("com.typewhisper.mac", trackID: "daily"))
        let dailyDetails = try #require(sparkleDetails(daily))
        #expect(daily.channel == .nightly)
        #expect(dailyDetails.channelNames == ["daily"])

        let snapshot = try #require(entry(
            "com.vivaldi.Vivaldi.snapshot", trackID: "snapshot"))
        #expect(snapshot.channel == .preview)

        let pdfExpert = try #require(entry("com.readdle.PDFExpert-Mac", trackID: "stable"))
        #expect(sparkleDetails(pdfExpert)?.feed.absoluteString
            == "https://downloads.pdfexpert.com/pem3/release/appcast.xml")
        #expect(sparkleDetails(pdfExpert)?.publicKey
            == "K5sdt9UTWp/TcP48oRVycKUqWUbi0Tp37zrWtFYCCfw=")

        let kuvoCode = try #require(entry("run.kuvo.code", trackID: "stable"))
        #expect(sparkleDetails(kuvoCode)?.publicKey
            == "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=")
    }

    @Test func syntheticAppsCarryAnExplicitNonInstalledChannel() throws {
        let beta = try #require(entry("com.colliderli.iina", trackID: "beta"))
        let app = beta.app
        #expect(app.bundleID == beta.bundleID)
        #expect(app.releaseChannel == .beta)
        #expect(app.channelIsAuthoritative)
        #expect(app.path.path.hasPrefix("/__duo_audited_feed_catalog__/"))
        #expect(!FileManager.default.fileExists(atPath: app.path.path))
        #expect(app.shortVersion == "0" && app.buildVersion == "0")
        #expect(app.hasSparkleUpdater && app.electronUpdate == nil)
        #expect(app.sparkleFeedURL?.absoluteString == "https://www.iina.io/appcast-beta.xml")
    }

    @Test func pawKeepsTheLegacyAndCurrentKeyGroups() throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.luckymarmot.Paw" }
        #expect(Set(entries.map(\.recipeID)) == [
            "sparkle:com.luckymarmot.Paw:stable:ed25519",
            "sparkle:com.luckymarmot.Paw:stable:legacy-dsa",
        ])
        let current = try #require(entries.first { $0.copyGroup == "ed25519" })
        let legacy = try #require(entries.first { $0.copyGroup == "legacy-dsa" })
        #expect(sparkleDetails(current)?.publicKey == "EbtjNsFuPe0o0UZDSFr/514GIusvouXngkfdmiKApHY=")
        #expect(sparkleDetails(legacy)?.publicKey == nil)
        for entry in entries {
            #expect(sparkleDetails(entry)?.feed.absoluteString == "https://paw.cloud/api/v2/updates/appcast")
            #expect(sparkleDetails(entry)?.channelNames.isEmpty == true)
        }
    }

    @Test func adGuardMonitorsCurrentTracksAndHistoricalSignedFeeds() throws {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "com.adguard.mac.adguard" }
        let expected = [
            "sparkle:com.adguard.mac.adguard:stable": "https://static.adtidy.org/mac/release/adguard-release-appcast.xml",
            "sparkle:com.adguard.mac.adguard:beta": "https://static.adtidy.org/mac/beta/adguard-beta-appcast.xml",
            "sparkle:com.adguard.mac.adguard:nightly": "https://static.adtidy.org/mac/nightly/adguard-nightly-appcast.xml",
            "sparkle:com.adguard.mac.adguard:stable:legacy-feed": "https://static.adtidy.org/mac/adguard-release-appcast.xml",
            "sparkle:com.adguard.mac.adguard:beta:legacy-feed": "https://static.adtidy.org/mac/adguard-beta-appcast.xml",
            "sparkle:com.adguard.mac.adguard:stable:legacy-adguard-cdn": "https://static.adguard.com/mac/adguard-release-appcast.xml",
        ]
        #expect(Set(entries.map(\.recipeID)) == Set(expected.keys))
        for entry in entries {
            let feed = try #require(entry.app.sparkleFeedURL)
            #expect(feed.absoluteString == expected[entry.recipeID])
            #expect(entry.usesRecordedSparkleKey && entry.app.sparkleEdPublicKey != nil)
        }
    }

    @Test func onlyofficeUsesSeparateSparkleTargetsForAllThreeInstalledFeedGroups() {
        let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == "asc.onlyoffice.ONLYOFFICE" }
        let expectedFeeds = [
            "sparkle:asc.onlyoffice.ONLYOFFICE:stable:arm64": "/install/desktop/editors/mac/arm/onlyoffice.xml",
            "sparkle:asc.onlyoffice.ONLYOFFICE:stable:intel": "/install/desktop/editors/mac/x86_64/onlyoffice.xml",
            "sparkle:asc.onlyoffice.ONLYOFFICE:stable:legacy-intel": "/install/desktop/editors/mac/onlyoffice.xml",
        ]
        #expect(Set(entries.map(\.recipeID)) == Set(expectedFeeds.keys))
        for entry in entries {
            let details = sparkleDetails(entry)
            #expect(details?.feed.path == expectedFeeds[entry.recipeID])
            #expect(details?.publicKey == "N2LfKoNN6LkD5qNMjt+lEh6LYrQMEFNCEXQ3Kk6nTlM=")
            #expect(details?.channelNames.isEmpty == true)
        }
    }

    @Test func everyKnownPublicKeyIsAValidSparkleKeyAndEveryMissingOneIsExplained() {
        let sparkleEntries = AuditedUpdateFeeds.entries.filter { sparkleDetails($0) != nil }
        let missingBundleIDs = Set(sparkleEntries.compactMap { item -> String? in
            sparkleDetails(item)?.publicKey == nil ? item.bundleID : nil
        })
        let gaps = AuditedUpdateFeeds.unavailablePublicKeys
        let gapBundleIDs = Set(gaps.map(\.bundleID))

        #expect(gapBundleIDs == missingBundleIDs)
        #expect(gaps.count == gapBundleIDs.count)

        for item in sparkleEntries {
            guard let key = sparkleDetails(item)?.publicKey else { continue }
            #expect(Data(base64Encoded: key)?.count == 32,
                      "invalid EdDSA public key for \(item.recipeID)")
        }
        for gap in gaps {
            #expect(!gap.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(fileExists(gap.auditDocument), "missing key audit: \(gap.auditDocument)")
            #expect(sparkleEntries.contains { $0.bundleID == gap.bundleID })
        }
    }
}
