import Testing
import Foundation
@testable import DuoUpdaterCore

/// Which sources may answer for a copy installed from the Mac App Store — as a
/// table that is executed, rather than as prose that has to be kept accurate.
///
/// **Why this exists as a test.** The same rule was learned three times, one
/// source at a time: Homebrew carried `guard !app.isMASApp` from the first
/// commit, GitHub got it 2026-08-20 (LocalSend), the vendor probe 2026-08-23
/// (WhatsApp offered 26.32.75 → 26.33.19 — the store build against the direct
/// dmg, which Update would have installed over the store copy, `_MASReceipt`
/// and sandbox entitlements included). Four sources were never revisited,
/// because each fix went where the bite was.
///
/// The prose left behind was an inventory of who carried the guard, and it went
/// wrong three times. It justified `SparkleAppcastSource`'s exemption with "Keka
/// is a store copy carrying a `SUFeedURL`"; that was then "corrected" to "Keka is
/// Developer ID-signed with no `Contents/_MASReceipt`, and `AppScanner`'s `isMAS`
/// derivation is byte-identical then and now" — and the correction is the third
/// error. Measured 2026-09-12, two Macs, Keka 1.6.7 on both: one has a
/// 2026-07-01 `_MASReceipt` and `Authority=Apple Mac OS Application Signing`
/// alongside `SUFeedURL = https://u.keka.io`; the other is Developer ID with no
/// receipt.
///
/// Both sentences were true of the machine their author was sitting at, and both
/// were written as facts about the app. A store copy carrying its own feed is a
/// real arrangement — so the hole the original sentence described is real, and
/// the "correction" argued it away on the strength of a different laptop.
///
/// That is the whole reason this file exists: a per-source reason checked against
/// what the type declares can be re-run by anyone, and a sentence about what is
/// installed on one Mac cannot.
///
/// So: a registered reason per source, checked against what the type actually
/// declares, plus a behavioural case that runs the real `UpdateChecker`.
struct SourceStorePolicyTests {

    /// Every source in `SourceStack`, and why it may or may not answer a store
    /// copy. Registered by type name so a rename fails here rather than
    /// silently matching nothing.
    static let policy: [String: (answers: Bool, reason: String)] = [
        "MacAppStoreSource": (true,
            "it IS the store's lookup — the one place answering a store copy is the job"),
        "XcodeReleasesSource": (false,
            "gates on bundle id only, and Xcode ships on the store. THE ONE SKIP THAT COSTS "
            + "SOMETHING: it cannot install a store Xcode over itself even in principle — its "
            + "downloadURL is nil because the endpoint 302s to developer.apple.com/unauthorized/ "
            + "without an Apple ID session, and its pageURL sends the user to the store — so what "
            + "the gate removes is a version readout and release notes when the iTunes lookup is "
            + "flaky, not a bad install. Skipped anyway, because the alternative is keeping a "
            + "per-source exemption whose justification lives in prose, which is exactly the "
            + "arrangement that produced the Keka sentence"),
        "SparkleAppcastSource": (false,
            "gates on the feed URL only, so any store copy declaring SUFeedURL reached it"),
        "ThirdPartyCaskSource": (false,
            "a third-party tap receipt must not take ownership of a store copy"),
        "HomebrewCaskSource": (false,
            "a same-id cask is a different distribution with its own version scheme"),
        "GitHubReleasesSource": (false,
            "store and GitHub releases routinely sit a release apart (LocalSend)"),
        "AlcoveUpdateSource": (false,
            "a licensed vendor channel with an installable download"),
        "VendorProbeSource": (false,
            "cross-distribution installs — the WhatsApp case above"),
        "ElectronManifestSource": (false,
            "an electron-builder feed is the vendor's own distribution, not the store's"),
        "SetappCatalogSource": (false,
            "answers only the editions Setapp ships, from Setapp's catalogue — a store copy is "
            + "the store's, and this source's own action hands the app to Setapp"),
        "NSHUpdateSource": (false,
            "a packaged NSH feed replaces the whole app and cannot preserve an App Store receipt"),
        "MyGoUpdateSource": (false,
            "a MyGo feed linked into the binary is the vendor's own distribution: its archive "
            + "would replace a store copy, receipt and sandbox entitlements included"),
    ]

    /// The full stack, with Alcove present — it is omitted unless credentials
    /// exist, and a source that is absent from the array cannot be checked.
    static func fullStack() -> [any UpdateSource] {
        SourceStack.make(
            githubToken: nil,
            alcove: AlcoveUpdateSource.Credentials(licenseKey: "k", instanceID: "i"))
    }

    /// Mutation: add a source to `SourceStack` without registering it here.
    @Test func everySourceInTheStackIsRegistered() {
        let stack = Self.fullStack()
        #expect(stack.count == Self.policy.count,
                "the stack has \(stack.count) sources and the table has \(Self.policy.count)")
        for source in stack {
            let type = String(describing: Swift.type(of: source))
            #expect(Self.policy[type] != nil, """
                \(type) is in SourceStack but not registered above. Say whether it may answer \
                an App Store copy and why — the default is no, and it is the safe answer.
                """)
        }
    }

    /// The registration is a claim about the type; this is what makes it one.
    ///
    /// Mutation: flip `MacAppStoreSource.answersAppStoreCopies`, or the protocol
    /// extension's default, or any `answers:` in the table.
    ///
    /// ⚠️ Only two of those are independent. The seven declining sources declare
    /// nothing of their own — they read the extension default — so there is one
    /// mutation for all seven, not seven. That IS the design (the default is what
    /// covers a source nobody has thought about), but do not read this case as
    /// seven separate pins.
    @Test func theRegisteredPolicyIsWhatTheTypeDeclares() {
        let stack = Self.fullStack()
        var matched = 0
        for source in stack {
            let type = String(describing: Swift.type(of: source))
            guard let entry = Self.policy[type] else { continue }  // the case above owns this
            matched += 1
            #expect(source.answersAppStoreCopies == entry.answers,
                    "\(type) declares \(source.answersAppStoreCopies), registered as \(entry.answers)")
            #expect(!entry.reason.isEmpty)
        }
        // Without this the whole case passes having asserted NOTHING, should
        // `String(describing:)` ever start module-qualifying and miss every key.
        // Its two siblings would still catch that, but a case that can run empty
        // is not one you want to be relying on them for.
        #expect(matched == stack.count)
    }

    /// Exactly one source is allowed to answer, and it is the store's.
    ///
    /// Separate from the case above because that one would still pass if every
    /// source declined — an all-false table is self-consistent and useless.
    @Test func exactlyOneSourceAnswersStoreCopies() {
        let answering = Self.fullStack()
            .filter(\.answersAppStoreCopies)
            .map { String(describing: Swift.type(of: $0)) }
        #expect(answering == ["MacAppStoreSource"])
    }

    // MARK: - Behaviour, through the real checker

    /// Records whether it was asked, so "was this source consulted" is observed
    /// rather than inferred from the verdict.
    private actor Ledger {
        private(set) var asked = false
        private(set) var prewarmed: [String]?
        private(set) var invalidated: [String]?
        func mark() { asked = true }
        func record(prewarmed apps: [InstalledApp]) { prewarmed = apps.map(\.name) }
        func record(invalidated apps: [InstalledApp]) { invalidated = apps.map(\.name) }
    }

    private final class Spy: UpdateSource, Sendable {
        let name: String
        let answersAppStoreCopies: Bool
        let ledger = Ledger()

        init(name: String, answersAppStoreCopies: Bool) {
            self.name = name
            self.answersAppStoreCopies = answersAppStoreCopies
        }
        func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
            await ledger.mark()
            return RemoteVersion(shortVersion: "9.0", version: nil, downloadURL: nil,
                                 sourceName: name)
        }
        func prewarm(_ apps: [InstalledApp]) async { await ledger.record(prewarmed: apps) }
        func invalidateMemo(for apps: [InstalledApp]) async { await ledger.record(invalidated: apps) }
    }

    private static func app(name: String, isMASApp: Bool) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: "com.example.\(name)", shortVersion: "1.0",
            buildVersion: "1", path: URL(fileURLWithPath: "/Applications/\(name).app"),
            isMASApp: isMASApp, sparkleFeedURL: URL(string: "https://example.invalid/appcast.xml"))
    }

    /// Mutation: delete the `if app.isMASApp, !source.answersAppStoreCopies`
    /// block in `UpdateChecker` and the declining spy is asked, and answers.
    @Test func aStoreCopyIsNotOfferedByANonStoreSource() async {
        let declining = Spy(name: "Elsewhere", answersAppStoreCopies: false)
        let store = Spy(name: "App Store", answersAppStoreCopies: true)
        // Declining source FIRST, so the gate is what stops it rather than the
        // store simply answering earlier. With the gate deleted this ordering is
        // what lets it win, which is exactly the WhatsApp shape.
        let checker = UpdateChecker(sources: [declining, store])
        let result = await checker.check(Self.app(name: "StoreCopy", isMASApp: true))
        #expect(await declining.ledger.asked == false, "a non-store source was consulted for a store copy")
        #expect(await store.ledger.asked)
        #expect(result.remote?.sourceName == "App Store")
    }

    /// The other direction. Without this, "the gate works" is also satisfied by
    /// a gate that declines everything, which would take every non-store app in
    /// the list down with it.
    @Test func aDirectCopyStillReachesEverySource() async {
        let declining = Spy(name: "Elsewhere", answersAppStoreCopies: false)
        let checker = UpdateChecker(sources: [declining])
        let result = await checker.check(Self.app(name: "DirectCopy", isMASApp: false))
        #expect(await declining.ledger.asked)
        #expect(result.remote?.sourceName == "Elsewhere")
    }

    /// The bulk hooks are the OTHER way a source touches a row, and the gate in
    /// the loop does not cover them. A declining source must not be handed a
    /// store copy to prewarm or to invalidate either — otherwise it can make a
    /// request on behalf of a row it is forbidden to answer.
    ///
    /// Mutation: drop the `visibleTo:` filter from either call site and the
    /// declining spy is handed "StoreCopy".
    @Test func aDecliningSourceIsNotEvenHandedAStoreCopyInBulk() async {
        let declining = Spy(name: "Elsewhere", answersAppStoreCopies: false)
        let store = Spy(name: "App Store", answersAppStoreCopies: true)
        let apps = [Self.app(name: "StoreCopy", isMASApp: true),
                    Self.app(name: "DirectCopy", isMASApp: false)]
        _ = await UpdateChecker(sources: [declining, store]).check(apps, freshening: true)

        #expect(await declining.ledger.prewarmed == ["DirectCopy"])
        #expect(await declining.ledger.invalidated == ["DirectCopy"])
        // The store's own source keeps the whole list — it is the one allowed to
        // act on both, and its prewarm is what batches the iTunes lookups.
        #expect(await store.ledger.prewarmed == ["StoreCopy", "DirectCopy"])
        #expect(await store.ledger.invalidated == ["StoreCopy", "DirectCopy"])
    }

    /// A store copy nothing answered is "managed by the store", not "unknown" —
    /// the label the gate now produces for every row it silences.
    @Test func aStoreCopyNoSourceAnsweredReadsAsManaged() async {
        let declining = Spy(name: "Elsewhere", answersAppStoreCopies: false)
        let checker = UpdateChecker(sources: [declining])
        let result = await checker.check(Self.app(name: "StoreCopy", isMASApp: true))
        #expect(await declining.ledger.asked == false)
        #expect(result.status == .appStoreManaged)
    }
}
