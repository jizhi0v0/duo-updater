import Foundation
import Testing
@testable import DuoUpdaterCore

struct QSpaceProRecipeTests {
    private static let digest = String(repeating: "a", count: 64)
    private static let latest = """
        <div id="V7.0.4" class="section-title-current">V7.0.4<span class="section-date-current">2026/10/07</span>
        <span class="section-mas-subtitle"><i>MAS V7.0.3</i></span>
        <div><a href="https://d.awehunt.com/qs/rel/QSpace%20Pro_V7.0.4.dmg" class="app-dl"><img src="download.svg"></a>
        <span class="section-sha2">SHA2: \(digest)</span></div></div>
        <div class="section-desc-beta">[Fixed] Key mappings.<br>[Fixed] Shop permissions.<img src="mas.png" alt="MAS"><br>[Improved] Drag handling.<br></div>
        """
    private static let beta = """
        <div id="V7.0.4.024" class="section-title-beta">Beta V7.0.4.024<span class="section-date-beta">2026/11/30</span>
        <div><span>Switch to Beta in Settings.</span></div></div>
        <div class="section-desc-beta">[New] Gallery view.<br>[Fixed] Column widths.<br></div>
        """
    private static let history = """
        <div id="V7.0.2" class="section-title">V7.0.2<span class="section-date">2026/10/02</span>
        <div><a href="https://d.awehunt.com/qs/rel/QSpace%20Pro_V7.0.2.dmg" class="app-dl"><img src="download.svg"></a>
        <span class="section-sha2">SHA2: \(String(repeating: "b", count: 64))</span></div></div>
        <div class="section-desc-beta">[New] Settings pages.<br></div>
        """

    @Test func selectsProVersionAndItsOwnInstaller() throws {
        let probes = com_jinghaoshe_qspace_pro.set.probes
        let stable = try #require(probes.first { $0.channel == .stable })
        #expect(probes.map(\.channel) == [.stable])
        let page = Self.beta + Self.latest + Self.history
        let stableEntry = try #require(Self.entry(for: stable, in: page))
        #expect(VendorProbeRecipe.extractVersion(from: stableEntry, pattern: stable.versionPattern) == "7.0.4")
        let checksum = try #require(stable.install?.checksumPattern)
        #expect(VendorProbeRecipe.extractVersion(from: stableEntry, pattern: checksum) == Self.digest)

        let siblingDigest = #"<span class="section-sha2">SHA2: \#(String(repeating: "b", count: 64))</span>"#
        let withSibling = Self.latest.replacingOccurrences(of: "<div><a", with: siblingDigest + "<div><a")
        let proEntry = try #require(Self.entry(for: stable, in: Self.beta + withSibling + Self.history))
        #expect(VendorProbeRecipe.extractVersion(from: proEntry, pattern: checksum) == Self.digest)

        let mismatchedURL = Self.latest.replacingOccurrences(of: "Pro_V7.0.4.dmg", with: "Pro_V7.0.2.dmg")
        #expect(Self.entry(for: stable, in: Self.beta + mismatchedURL + Self.history) == nil)
        let missingDigest = Self.latest.replacingOccurrences(of: Self.digest, with: "")
        #expect(Self.entry(for: stable, in: Self.beta + missingDigest + Self.history) == nil)
    }

    @Test func notesKeepProTitlesAndTrackSpecificDescriptions() throws {
        let changelogs = com_jinghaoshe_qspace_pro.set.changelogs
        let stable = try #require(changelogs.first { $0.channel == .stable })
        let beta = try #require(changelogs.first { $0.channel == .beta })
        let page = Self.beta + Self.latest + Self.history
        let stableEntries = try #require(ChangelogExtractor.extract(from: page, using: stable)).entries
        #expect(stableEntries.map(\.version) == ["7.0.4", "7.0.2"])
        #expect(stableEntries.first?.date == "2026/10/07")
        #expect(stableEntries.first?.items == ["[Fixed] Key mappings.", "[Improved] Drag handling."])
        let betaEntries = try #require(ChangelogExtractor.extract(from: page, using: beta)).entries
        #expect(betaEntries.map(\.version) == ["7.0.4.024"])
        #expect(betaEntries.first?.items == ["[New] Gallery view.", "[Fixed] Column widths."])
    }

    @Test func optedInCopyDoesNotReceiveStableCaskOffer() async {
        let checker = UpdateChecker(sources: [StableCaskOffer()])
        func copy(channel: ReleaseChannel) -> InstalledApp {
            InstalledApp(
                name: "QSpace Pro", bundleID: com_jinghaoshe_qspace_pro.bundleID,
                shortVersion: "7.0.2", buildVersion: "531",
                path: FileManager.default.temporaryDirectory.appendingPathComponent("QSpace Pro.app"),
                isMASApp: false, sparkleFeedURL: nil,
                releaseChannel: channel, channelIsAuthoritative: true)
        }
        let stable = await checker.check(copy(channel: .stable))
        #expect(stable.remote?.sourceName == "Homebrew")
        #expect(stable.hasUpdate)

        let beta = await checker.check(copy(channel: .beta))
        #expect(beta.remote == nil)
        #expect(beta.status == .unknown)
        #expect(beta.effectiveReleaseChannel == .beta)
    }

    private struct StableCaskOffer: UpdateSource {
        let name = "Homebrew"

        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
            var remote = RemoteVersion(shortVersion: "7.0.4", version: nil, downloadURL: nil, sourceName: name,
                                       sourceIdentifier: "qspace-pro")
            remote.offeredChannel = .stable
            return remote
        }
    }

    @Test func requiresAbsenceOfBothInstalledHelperArtifacts() throws {
        let gate = try #require(com_jinghaoshe_qspace_pro.set.oneClickGates.first)
        guard case .privilegedHelperAbsent(let label) = gate.requirement else {
            Issue.record("QSpace Pro must withhold swaps when its privileged helper is installed")
            return
        }

        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tools = library.appendingPathComponent("PrivilegedHelperTools")
        let daemons = library.appendingPathComponent("LaunchDaemons")
        defer { try? FileManager.default.removeItem(at: library) }
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: daemons, withIntermediateDirectories: true)

        #expect(OneClickGate.privilegedHelperIsAbsent(label: label, systemLibrary: library))
        let tool = tools.appendingPathComponent(label)
        try Data().write(to: tool)
        #expect(!OneClickGate.privilegedHelperIsAbsent(label: label, systemLibrary: library))
        try FileManager.default.removeItem(at: tool)

        let daemon = daemons.appendingPathComponent(label + ".plist")
        try FileManager.default.createSymbolicLink(at: daemon, withDestinationURL: library.appendingPathComponent("missing"))
        #expect(!OneClickGate.privilegedHelperIsAbsent(label: label, systemLibrary: library))
    }

    private static func entry(for recipe: VendorProbeRecipe, in page: String) -> String? {
        guard let sectionStart = recipe.entryStartPattern else { return nil }
        return VendorProbeRecipe.highestVersionEntry(
            in: page, entryStartPattern: sectionStart, versionPattern: recipe.versionPattern)
    }
}
