import Testing
import Foundation
@testable import DuoKit
import DuoUpdaterCore

/// The baseline is the only part of the verifier that remembers anything, which
/// makes it the only part that can distinguish "broken" from "broken twice" and
/// "reads a version" from "reads a version that went backwards". Both of those
/// decisions gate whether a human gets paged, so both are pinned here.
@Suite struct BaselineTests {

    private func finding(
        _ id: String = "vendor:com.example.app:stable",
        status: FindingStatus, version: String? = nil, failureKind: String? = nil
    ) -> Finding {
        Finding(
            recipeID: id, registry: .vendor, bundleID: "com.example.app", channel: "stable",
            status: status, version: version, failureKind: failureKind,
            endpointHost: "example.invalid")
    }

    /// One bad sweep files nothing. Vendors have five-minute outages; issues are
    /// forever, and an issue tracker that cries wolf gets muted.
    @Test func aSingleFailureIsNotYetReportable() {
        var baseline = Baseline()
        _ = baseline.reconcile(finding(status: .broken, failureKind: "versionPatternNoMatch"))
        #expect(baseline.streak("vendor:com.example.app:stable") == 1)
        #expect(!baseline.isReportable("vendor:com.example.app:stable"))

        _ = baseline.reconcile(finding(status: .broken, failureKind: "versionPatternNoMatch"))
        #expect(baseline.isReportable("vendor:com.example.app:stable"))
    }

    /// Recovery clears the streak, so a recipe that heals stops being reported
    /// without anyone touching the state by hand.
    @Test func aSuccessfulSweepClearsTheFailureStreak() {
        var baseline = Baseline()
        _ = baseline.reconcile(finding(status: .broken, failureKind: "httpStatus404"))
        _ = baseline.reconcile(finding(status: .broken, failureKind: "httpStatus404"))
        #expect(baseline.isReportable("vendor:com.example.app:stable"))

        _ = baseline.reconcile(finding(status: .ok, version: "1.2.3"))
        #expect(baseline.streak("vendor:com.example.app:stable") == 0)
        #expect(!baseline.isReportable("vendor:com.example.app:stable"))
    }

    /// A recipe whose builds are commit hashes has no order a version string can
    /// show (`BuildLineage`), so "went BACKWARDS" must not fire for it — on hashes
    /// it would fire for every other release. Pinned with a real FORWARD step from
    /// super.engineering's history (2026-09-03 → 2026-09-07) that digit runs read
    /// as a regression, and checked against an ordinary recipe too, so the check is
    /// shown to be scoped rather than switched off.
    @Test func aLineageOrderedRecipeIsNeverReportedAsGoingBackwards() {
        let id = "vendor:com.zarifpour.superconductor:nightly"
        #expect(VendorProbeRegistry.ordersByLineage(recipeID: id))
        #expect(VersionComparator.isNewer("1f68f34a", than: "c437b979"))

        var lineageOrdered = Baseline()
        _ = lineageOrdered.reconcile(finding(id, status: .ok, version: "1f68f34a"))
        #expect(!lineageOrdered.reconcile(finding(id, status: .ok, version: "c437b979"))
            .contains { $0.contains("BACKWARDS") })

        var ordinary = Baseline()
        _ = ordinary.reconcile(finding(status: .ok, version: "1f68f34a"))
        #expect(ordinary.reconcile(finding(status: .ok, version: "c437b979"))
            .contains { $0.contains("BACKWARDS") })
    }

    /// The changelog cross-check has the same blind spot: between two hashes,
    /// "the changelog trails the detected version" is a coin flip. A real pair from
    /// super.engineering's history with the changelog one build AHEAD of the probe
    /// — which digit runs read as a whole release behind.
    @Test func aLineageOrderedChangelogIsNotCrossCheckedByDigitRuns() {
        #expect(VendorProbeRegistry.ordersByLineage(bundleID: "com.zarifpour.superconductor"))
        #expect(Verify.changelogLagComplaint(entry: "1f68f34a", detected: "5b73c7f4") != nil)
        #expect(Verify.changelogLagComplaint(
            entry: "1f68f34a", detected: "5b73c7f4", ordersByLineage: true) == nil)
    }

    /// #579: the exemption above was keyed on the probe's recipe id, and a
    /// changelog finding's id (`changelog:<bundle>:…`) never matches one — so the
    /// changelog sweep of the same app kept reading hashes by digit runs. Derived
    /// from the registry, so a lineage app that gains a changelog recipe is covered
    /// without anyone listing it. The pair is real: `6148a7a2` then `e9cb6e92` are
    /// adjacent 2026-09-12 builds in super.engineering's `changelog.json`, newest
    /// second, which digit runs read as a regression.
    @Test func aLineageOrderedAppsChangelogIsNeverReportedAsGoingBackwards() {
        #expect(VersionComparator.isNewer("6148a7a2", than: "e9cb6e92"))
        let recipes = ChangelogRecipeRegistry.recipes
            .filter { VendorProbeRegistry.ordersByLineage(bundleID: $0.bundleID) }
        #expect(!recipes.isEmpty)
        for recipe in recipes {
            func changelogFinding(_ version: String) -> Finding {
                Finding(
                    recipeID: recipe.recipeID, registry: .changelog, bundleID: recipe.bundleID,
                    channel: recipe.channel?.rawValue ?? "-", status: .ok, version: version,
                    endpointHost: "example.invalid")
            }
            var baseline = Baseline()
            _ = baseline.reconcile(changelogFinding("6148a7a2"))
            #expect(!baseline.reconcile(changelogFinding("e9cb6e92"))
                .contains { $0.contains("BACKWARDS") }, "\(recipe.recipeID)")
        }
    }

    /// Infrastructure trouble must be inert against the *actionable* streak in
    /// both directions: it can't push a recipe over the threshold, and it can't
    /// reset a real failure streak that is still running. Getting the second half
    /// wrong would make a genuinely broken recipe unreportable forever on a flaky
    /// network.
    @Test func infraOutcomesNeitherAccumulateNorResetTheActionableStreak() {
        var baseline = Baseline()
        _ = baseline.reconcile(finding(status: .infra))
        _ = baseline.reconcile(finding(status: .infra))
        _ = baseline.reconcile(finding(status: .infra))
        #expect(baseline.streak("vendor:com.example.app:stable") == 0)

        _ = baseline.reconcile(finding(status: .broken, failureKind: "versionPatternNoMatch"))
        _ = baseline.reconcile(finding(status: .infra))
        _ = baseline.reconcile(finding(status: .broken, failureKind: "versionPatternNoMatch"))
        #expect(baseline.streak("vendor:com.example.app:stable") == 2)
    }

    /// …but it is no longer inert against everything. A host that answers on no
    /// sweep at all, night after night, has been retired, and before this counter
    /// existed that case changed no state and so was invisible forever — the
    /// exact silent degradation the sweep was built to end.
    @Test func unreachabilityAccumulatesOnItsOwnCounter() {
        var baseline = Baseline()
        let id = "vendor:com.example.app:stable"
        let start = Date()
        for _ in 1...6 {
            _ = baseline.reconcile(finding(status: .infra, failureKind: "transport"))
        }
        // Enough sweeps, but the run is minutes old: still the network.
        #expect(!baseline.isInfraReportable(id, now: start.addingTimeInterval(3_600)),
                "a few bad sweeps in an hour is still the network")

        // Same sweeps, now five days in.
        let later = start.addingTimeInterval(Baseline.infraWindow + 60)
        #expect(baseline.isInfraReportable(id, now: later))
        #expect(baseline.infraStreak(id) == 6)
        #expect(baseline.entries[id]?.infraSince != nil)
    }

    /// The gate is wall-clock, but wall-clock alone breaks in the one case where
    /// the *sweep* is what stopped: after a week of downtime the first sweep back
    /// records `infraSince`, and the second — minutes later — would otherwise
    /// satisfy an elapsed-time test against a timestamp that is already days old.
    /// Two observations must never retire a host.
    @Test func aLongGapBetweenSweepsDoesNotRetireAHostOnTwoObservations() {
        var baseline = Baseline()
        let id = "vendor:com.example.app:stable"
        let start = Date()
        for _ in 1...2 {
            _ = baseline.reconcile(finding(status: .infra, failureKind: "transport"))
        }
        let wayLater = start.addingTimeInterval(Baseline.infraWindow * 2)
        #expect(!baseline.isInfraReportable(id, now: wayLater),
                "two sweeps is not evidence, however old the first one is")

        _ = baseline.reconcile(finding(status: .infra, failureKind: "transport"))
        #expect(baseline.isInfraReportable(id, now: wayLater),
                "the third observation clears the minimum")
    }

    /// The point of the change: the gate no longer moves when the sweep cadence
    /// does. The same five days of downtime reports either way, whether it was
    /// observed nightly or four times a day.
    @Test func theGateDoesNotMoveWithTheSweepCadence() {
        let start = Date()
        let later = start.addingTimeInterval(Baseline.infraWindow + 60)
        for sweepsOverTheWindow in [5, 20] {
            var baseline = Baseline()
            for _ in 1...sweepsOverTheWindow {
                _ = baseline.reconcile(finding(status: .infra, failureKind: "transport"))
            }
            #expect(baseline.isInfraReportable("vendor:com.example.app:stable", now: later),
                    "\(sweepsOverTheWindow) sweeps across the same five days must report")
        }
    }

    /// Any answer at all — even a broken one — is proof the host is still there,
    /// so it clears the unreachable streak. Without this a recipe that failed to
    /// parse once every few nights would eventually be reported as a dead host.
    @Test func reachingTheHostAtAllClearsTheUnreachableStreak() {
        let id = "vendor:com.example.app:stable"
        for reachable in [FindingStatus.ok, .broken, .warn] {
            var baseline = Baseline()
            let start = Date()
            let later = start.addingTimeInterval(Baseline.infraWindow + 60)
            for _ in 1...6 {
                _ = baseline.reconcile(finding(status: .infra))
            }
            #expect(baseline.isInfraReportable(id, now: later))

            _ = baseline.reconcile(finding(status: reachable, version: "1.0.0",
                                           failureKind: "versionPatternNoMatch"))
            #expect(!baseline.isInfraReportable(id, now: later),
                    "\(reachable.rawValue) proves the host is up")
            #expect(baseline.infraStreak(id) == 0)
            #expect(baseline.entries[id]?.infraSince == nil)
        }
    }

    /// `skipped` means we never looked, which is not evidence of anything. A
    /// credential-bearing recipe is skipped on every single sweep, so counting
    /// those would report every one of them as a dead host within a week.
    @Test func skippedSweepsAreNotEvidenceOfADeadHost() {
        var baseline = Baseline()
        for _ in 1...60 {
            _ = baseline.reconcile(finding(status: .skipped))
        }
        #expect(baseline.infraStreak("vendor:com.example.app:stable") == 0)
        #expect(!baseline.isInfraReportable("vendor:com.example.app:stable",
                                            now: Date().addingTimeInterval(Baseline.infraWindow * 3)))
    }

    /// An unreachable sweep in the middle of a broken streak must not make the
    /// next broken sweep look like the failure "changed shape" — that comparison
    /// drives a comment, and a comment per network blip is the noise this whole
    /// design exists to avoid.
    @Test func anInfraSweepDoesNotDisturbTheActionableSignature() {
        var baseline = Baseline()
        let id = "vendor:com.example.app:stable"
        _ = baseline.reconcile(finding(status: .broken, failureKind: "versionPatternNoMatch"))
        let signature = baseline.entries[id]?.lastSignature
        _ = baseline.reconcile(finding(status: .infra, failureKind: "transport"))
        #expect(baseline.entries[id]?.lastSignature == signature)
    }

    /// A version going backwards is the fingerprint of a pattern that started
    /// matching a different, shorter thing on the page. Nothing else detects it:
    /// the answer is well-formed, the fetch succeeded, and in isolation it looks
    /// completely healthy.
    @Test func aVersionGoingBackwardsIsFlagged() {
        var baseline = Baseline()
        #expect(baseline.reconcile(finding(status: .ok, version: "4.7.9")).isEmpty)

        let complaints = baseline.reconcile(finding(status: .ok, version: "4.7"))
        #expect(complaints.count == 1)
        #expect(complaints.first?.contains("BACKWARDS") == true)
        #expect(complaints.first?.contains("4.7.9") == true)
    }

    /// The same half `aCollapseAccumulatesAStreakAndKeepsTheGoodCount` pins for
    /// the entry count: a regression is a `.warn` in the report, so it has to be a
    /// `.warn` in the file too. Counted on the finding as it arrives (`.ok`) the
    /// streak was RESET by the very sweep that complained, and the regressed
    /// version became the yardstick — so the second sweep saw no regression at
    /// all and the complaint could never reach `Reconcile`.
    @Test func aVersionRegressionAccumulatesAStreakAndKeepsTheGoodVersion() {
        var baseline = Baseline()
        let id = "vendor:com.example.app:stable"
        _ = baseline.reconcile(finding(status: .ok, version: "4.7.9"))

        #expect(baseline.reconcile(finding(status: .ok, version: "4.7")).count == 1)
        #expect(baseline.streak(id) == 1)
        #expect(baseline.entries[id]?.lastGoodVersion == "4.7.9")

        #expect(baseline.reconcile(finding(status: .ok, version: "4.7")).count == 1)
        #expect(baseline.streak(id) == 2)
        #expect(baseline.isReportable(id))
    }

    @Test func movingForwardOrStandingStillIsNotFlagged() {
        var baseline = Baseline()
        _ = baseline.reconcile(finding(status: .ok, version: "4.7.9"))
        #expect(baseline.reconcile(finding(status: .ok, version: "4.8.0")).isEmpty)
        #expect(baseline.reconcile(finding(status: .ok, version: "4.8.0")).isEmpty)
    }

    @Test func baselineRoundTripsThroughDisk() throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("duo-baseline-\(UUID().uuidString)/baseline.json")
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }

        var baseline = Baseline()
        _ = baseline.reconcile(finding(status: .ok, version: "1.0.0"))
        _ = baseline.reconcile(finding(status: .broken, failureKind: "httpStatus404"))
        baseline.entries["vendor:com.example.app:stable"]?.issueNumber = 42
        try baseline.save(to: path)

        let reloaded = Baseline.load(from: path)
        let entry = try #require(reloaded.entries["vendor:com.example.app:stable"])
        #expect(entry.lastGoodVersion == "1.0.0")
        #expect(entry.consecutiveActionable == 1)
        #expect(entry.issueNumber == 42)
    }

    /// A missing or corrupt baseline must degrade to "no history", never crash a
    /// scheduled run.
    @Test func aMissingBaselineIsEmptyRatherThanFatal() {
        let missing = Baseline.load(
            from: URL(fileURLWithPath: "/nonexistent/duo/baseline.json"))
        #expect(missing.entries.isEmpty)
    }
}

/// The noise filters. Every one of these exists because its absence produced a
/// false positive on a real sweep — an issue tracker full of correct behaviour
/// is worse than no tracker at all.
@Suite struct NoiseFilterTests {

    /// JetBrains keys release notes to the major version (`2026.2`) while the
    /// probe reads the build (`2026.2.0.1`); Toolbox publishes marketing versions
    /// against build-numbered installs. Comparing full strings flagged six
    /// recipes, five of which were working exactly as designed.
    @Test func ordinaryChangelogLagIsNotFlagged() {
        let ordinary = [
            ("2026.2", "2026.2.0.1"),           // IntelliJ: notes are per-major
            ("3.6.4", "3.6.4.86641"),           // Toolbox: marketing vs build
            ("262.132.29", "262.132.34"),       // Air: one patch behind
            ("0.2026.08.05.09.03", "0.2026.08.05.09.03.01"),
        ]
        for (entry, detected) in ordinary {
            #expect(
                Verify.changelogLagComplaint(entry: entry, detected: detected) == nil,
                "\(entry) vs \(detected) should be treated as normal lag")
        }
    }

    /// Recipes whose vendor doesn't number releases capture a headline into the
    /// version group on purpose. Comparing a sentence to a version number
    /// produces confident nonsense.
    @Test func changelogTitlesAreNotComparedAsVersions() {
        #expect(Verify.changelogLagComplaint(
            entry: "AI credit user limits and credit requests", detected: "126.7.10") == nil)
        #expect(Verify.changelogLagComplaint(
            entry: "Share context with Custom Agents", detected: "7.29.0") == nil)
    }

    /// Memoh Desktop's notes are its OSS repo's releases (`v0.20.0`) while the app
    /// is numbered by date (`2026.9.27-1`): two namespaces with no mapping between
    /// them. The recipe keeps the tag's `v` so this check leaves it alone; read as
    /// `0.20` vs `2026.9` it would file "a whole release behind" on every sweep.
    @Test func upstreamTaggedChangelogIsNotComparedToADateNumberedApp() {
        #expect(Verify.changelogLagComplaint(entry: "v0.20.0", detected: "2026.9.27-1") == nil)
        #expect(Verify.changelogLeadsProbeComplaint(
            entry: "v0.20.0", probeVersionsByChannel: ["stable": ["2026.9.27-1"]]) == nil)
        // The counterfactual: the same entry with its `v` stripped is flagged.
        #expect(Verify.changelogLagComplaint(entry: "0.20.0", detected: "2026.9.27-1") != nil)
    }

    // MARK: - phantom updates

    /// LocalSend's regression, in the shape the check sees it. v1.18.1 was
    /// published 2026-08-12 carrying only Android artifacts; Homebrew's cask
    /// stayed on 1.18.0 because there was no macOS build to package, and would
    /// have stayed there forever. Eight days in it is still ordinary brew lag;
    /// past the pickup window it is the tell that the version isn't real here.
    @Test func aVersionHomebrewNeverPicksUpIsFlaggedAsPhantom() {
        let published = Date(timeIntervalSince1970: 1_786_000_000)  // 2026-08-12
        func complain(daysLater: Int) -> String? {
            Verify.phantomVersionComplaint(
                caskToken: "localsend", caskVersion: "1.18.0", version: "1.18.1",
                publishedAt: published,
                now: published.addingTimeInterval(Double(daysLater) * 86_400))
        }
        // Inside the window this is just brew being brew — the whole reason the
        // ahead direction went unchecked for so long.
        #expect(complain(daysLater: 1) == nil)
        #expect(complain(daysLater: 8) == nil)
        // Past it, nothing else explains the gap.
        #expect(complain(daysLater: 14)?.contains("may not exist for macOS") == true)
    }

    /// The check must stay silent on the healthy case it most resembles: a cask
    /// that simply caught up, and a source that carries no publish date at all
    /// (guessing there would fire on every recipe the night it updates).
    @Test func phantomCheckStaysQuietWhenBrewAgreesOrTheDateIsUnknown() {
        let published = Date(timeIntervalSince1970: 1_786_000_000)
        #expect(Verify.phantomVersionComplaint(
            caskToken: "localsend", caskVersion: "1.18.1", version: "1.18.1",
            publishedAt: published,
            now: published.addingTimeInterval(365 * 86_400)) == nil)
        #expect(Verify.phantomVersionComplaint(
            caskToken: "localsend", caskVersion: "1.18.0", version: "1.18.1",
            publishedAt: nil, now: Date()) == nil)
        // Brew's `version,build` spelling. Flameshot's cask reads `14.0.0,14.0`
        // against our 14.0.0 — identical upstream versions that compared raw look
        // like we are a release ahead. The first full sweep with this check filed
        // exactly this, which is what the noise gate is for.
        let old = Date(timeIntervalSince1970: 1_780_000_000)
        #expect(Verify.phantomVersionComplaint(
            caskToken: "flameshot", caskVersion: "14.0.0,14.0", version: "14.0.0",
            publishedAt: old, now: old.addingTimeInterval(61 * 86_400)) == nil)
    }

    /// #559: a beta rule was cross-checked against the STABLE cask, because the
    /// bundle-id index keeps whichever cask sorts first. Tokens and versions are
    /// the live catalog's on 2026-09-13 (`utm` 4.7.5, `utm@beta` 5.0.5, both
    /// quitting `com.utmapp.UTM`, in that order); the beta rule read 5.0.5.
    @Test func aChannelRuleIsCrossCheckedOnlyAgainstItsOwnChannelsCask() {
        let utm = ["utm", "utm@beta"]
        #expect(Verify.caskIndex(for: .stable, amongTokens: utm) == 0)
        #expect(Verify.caskIndex(for: .beta, amongTokens: utm) == 1)

        // What the sweep filed, and what it says once it reads the right cask.
        let published = Date(timeIntervalSince1970: 1_786_000_000)
        let later = published.addingTimeInterval(14 * 86_400)
        #expect(Verify.phantomVersionComplaint(
            caskToken: "utm", caskVersion: "4.7.5", version: "5.0.5",
            publishedAt: published, now: later) != nil)
        #expect(Verify.phantomVersionComplaint(
            caskToken: "utm@beta", caskVersion: "5.0.5", version: "5.0.5",
            publishedAt: published, now: later) == nil)

        // No cask for the channel → no cross-check, not the stable one instead.
        // KeePassXC's real set: a nightly rule has nothing to be measured against.
        let keepassxc = ["keepassxc", "keepassxc@beta", "keepassxc@snapshot"]
        #expect(Verify.caskIndex(for: .nightly, amongTokens: keepassxc) == nil)
        #expect(Verify.caskIndex(for: .beta, amongTokens: []) == nil)
        #expect(Verify.caskIndex(for: .stable, amongTokens: []) == nil)
    }

    /// The same, through `brewComplaint` with the real UTM rules, so the channel
    /// the check uses is shown to be the rule's own. Each expectation is set up to
    /// flip under one wrong wiring: reading `.stable` for the beta rule compares
    /// 5.0.5 with `utm` 4.7.5 (first case fires); skipping non-stable rules
    /// entirely silences the `utm@beta` lag (second case goes quiet); and a stable
    /// rule that stopped reading `utm` would lose the third.
    @Test func theCrossCheckReadsTheCaskForTheRulesOwnChannel() async throws {
        let rules = GitHubReleaseRegistry.rules.filter { $0.bundleID == "com.utmapp.UTM" }
        let beta = try #require(rules.first { $0.channel == .beta })
        let stable = try #require(rules.first { $0.channel == .stable })
        let published = Date(timeIntervalSince1970: 1_786_000_000)
        let later = published.addingTimeInterval(14 * 86_400)
        func casks(beta betaVersion: String) -> @Sendable (String) async -> [CaskFacts] {
            { _ in [
                CaskFacts(token: "utm", version: "4.7.5", autoUpdates: false),
                CaskFacts(token: "utm@beta", version: betaVersion, autoUpdates: false),
            ] }
        }

        #expect(await Verify.brewComplaint(
            for: beta, version: "5.0.5", publishedAt: published, now: later,
            casks: casks(beta: "5.0.5")) == nil)
        #expect(await Verify.brewComplaint(
            for: beta, version: "5.0.5", publishedAt: published, now: later,
            casks: casks(beta: "5.0.4"))?.contains("`utm@beta`") == true)
        #expect(await Verify.brewComplaint(
            for: stable, version: "4.7.6", publishedAt: published, now: later,
            casks: casks(beta: "5.0.5"))?.contains("`utm` ") == true)
    }

    @Test func onlyVerifiedHeadingsCanLagBehindTheRelease() throws {
        for (id, heading, older, detected) in [
            ("com.macpaw.CleanMyMac5", "5.7.7", "5.7.6", "5.8.0"),
            ("com.bytedance.inputmethod.doubaoime", "1.1.3", "1.1.2", "1.2.1"),
            ("com.anthropic.claudefordesktop", "19.56994.1", "19.28495.0", "20.3155.1"),
        ] {
            let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: id))
            #expect(Verify.changelogLagWarning(recipe, entry: heading, detected: detected) == nil)
            #expect(Verify.changelogLagWarning(recipe, entry: older, detected: detected) != nil)
        }
        let typeless = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "now.typeless.desktop"))
        #expect(Verify.changelogLagWarning(typeless, entry: "2.12.0", detected: "2.17.0") != nil)
    }

    /// …but a changelog a whole release behind still is.
    @Test func aChangelogAWholeReleaseBehindIsFlagged() {
        let complaint = Verify.changelogLagComplaint(entry: "1.85", detected: "1.123.4")
        #expect(complaint?.contains("trails") == true)
    }

    /// Issue #88: the complaint that can never clear.
    ///
    /// WorkBuddy's international docs site carries two entries and stops at 5.2.7
    /// while its own endpoint ships 5.4.2 — verified live, and the identical
    /// pattern returns 58 entries from the Chinese site, so the recipe is right
    /// and the vendor is the stale one. Every sweep flagged it; every sweep
    /// re-filed a "recipe degraded" issue against working code.
    @Test func anAcknowledgedVendorLagIsNotFlagged() {
        #expect(Verify.changelogLagComplaint(
            entry: "5.2.7", detected: "5.4.2", acknowledged: "5.2.7") == nil)
    }

    /// …and the acknowledgement is deliberately NOT an off switch, which is the
    /// only reason it is safe to have. It holds for exactly the entry it names,
    /// so the check comes back the moment the page moves in either direction:
    /// backward means the pattern slipped to an older section (the failure this
    /// check exists for, now on a recipe nobody is watching), forward means the
    /// vendor published and a human should re-read the situation.
    @Test func anAcknowledgementDoesNotSilenceTheRecipeForever() {
        // The pattern slipped to an older section.
        #expect(Verify.changelogLagComplaint(
            entry: "4.7.5", detected: "5.4.2", acknowledged: "5.2.7")?.contains("trails") == true)
        // The vendor published something newer, but still not current.
        #expect(Verify.changelogLagComplaint(
            entry: "5.3.0", detected: "5.4.2", acknowledged: "5.2.7")?.contains("trails") == true)
        // And an acknowledgement never invents a complaint where there was none:
        // once the vendor catches up the check passes on its own merits.
        #expect(Verify.changelogLagComplaint(
            entry: "5.4.2", detected: "5.4.2", acknowledged: "5.2.7") == nil)
    }

    /// Derived from the registry rather than a hand-written list, so an
    /// acknowledgement added later is covered too: this field silences a real
    /// detector, so every use of it has to be an entry that some page actually
    /// serves, not a wildcard or a leftover from a vendor who has since caught up.
    @Test func everyAcknowledgedStaleEntryIsAConcreteVersion() {
        let acknowledged = ChangelogRecipeRegistry.recipes
            .compactMap { recipe in recipe.acknowledgedStaleEntry.map { (recipe.recipeID, $0) } }
        for (recipeID, entry) in acknowledged {
            #expect(entry.first?.isNumber == true,
                    "\(recipeID) acknowledges '\(entry)', which is not version-shaped — changelogLagComplaint only ever compares version-shaped entries, so this can only be a typo that silences nothing or a wildcard that silences everything")
        }
        // Keeps the loop above from passing vacuously. Pinned by bundle id rather
        // than by count, so adding a second acknowledgement elsewhere does not have
        // to touch this. (It shipped for WorkBuddy's intl page, which has since
        // caught up and dropped it, #913.)
        #expect(acknowledged.contains { $0.0.contains("notion.id") })
    }

    /// Codex numbers builds and notes alike as `YY.MDD`, so the date lands in the
    /// slot the major.minor comparison uses and one publishing cycle looks like a
    /// whole release. 26.727 → 26.803 is seven days: their notes come out weekly.
    @Test func aDateNumberedChangelogIsJudgedInDaysNotReleases() {
        #expect(Verify.changelogLagComplaint(entry: "26.727", detected: "26.803.41515") == nil)
        #expect(Verify.changelogLagComplaint(entry: "25.1215", detected: "26.103") == nil)
        // Only a gap no publishing cadence explains still counts.
        let complaint = Verify.changelogLagComplaint(entry: "26.115", detected: "26.803.41515")
        #expect(complaint?.contains("200 days") == true)
    }

    /// The date reading has to be sure of itself: a two-digit major with a
    /// three-digit minor is not a date when the minor is not a valid `MDD`.
    @Test func versionsThatOnlyLookLikeDatesAreNotReadAsDates() {
        #expect(Verify.buildDate("26.803") != nil)
        #expect(Verify.buildDate("26.1215") != nil)
        #expect(Verify.buildDate("26.099") == nil)     // month 0
        #expect(Verify.buildDate("26.1332") == nil)    // month 13
        #expect(Verify.buildDate("26.845") == nil)     // day 45
        #expect(Verify.buildDate("2026.2") == nil)     // JetBrains major.minor
        #expect(Verify.buildDate("3.6.4") == nil)
    }
}

/// Pruning is the only operation that DELETES from the baseline, and it runs
/// unattended on every sweep, so each guard on it is pinned rather than trusted.
@Suite struct BaselinePruneTests {

    private func baseline(_ ids: [String]) -> Baseline {
        var b = Baseline()
        for id in ids { b.entries[id] = Baseline.Entry() }
        return b
    }

    @Test func dropsRowsNoRecipeProducesAnyMore() {
        var b = baseline(["vendor:a:stable", "changelog:gone:-", "github:o/r:stable"])
        let out = b.prune(keeping: ["vendor:a:stable", "github:o/r:stable"])
        #expect(out.removed == ["changelog:gone:-"])
        #expect(b.entries.keys.sorted() == ["github:o/r:stable", "vendor:a:stable"])
    }

    /// The real shape this exists for: a recipe that was re-keyed rather than
    /// deleted. Claude Desktop's split into `:ga` + `:rollout` left the bare
    /// `:stable` row behind reading as nine-days-stale.
    @Test func dropsTheOldKeyWhenARecipeIsReKeyed() {
        var b = baseline([
            "vendor:com.anthropic.claudefordesktop:stable",
            "vendor:com.anthropic.claudefordesktop:stable:ga",
            "vendor:com.anthropic.claudefordesktop:stable:rollout",
        ])
        let out = b.prune(keeping: [
            "vendor:com.anthropic.claudefordesktop:stable:ga",
            "vendor:com.anthropic.claudefordesktop:stable:rollout",
        ])
        #expect(out.removed == ["vendor:com.anthropic.claudefordesktop:stable"])
        #expect(b.entries.count == 2)
    }

    /// Issues close when a recipe verifies clean. A removed recipe never
    /// verifies again, so dropping its row would strand the issue with nothing
    /// left that could ever close it.
    @Test func keepsAnOrphanWhoseIssueIsStillOpen() {
        var b = baseline(["changelog:gone:-"])
        b.entries["changelog:gone:-"]?.issueNumber = 42
        let out = b.prune(keeping: ["vendor:other:stable"])
        #expect(out.removed.isEmpty)
        #expect(out.keptWithOpenIssue == ["changelog:gone:-"])
        #expect(b.entries["changelog:gone:-"] != nil)
    }

    @Test func dropsAnOrphanWhoseIssueWasAlreadyClosed() {
        var b = baseline(["changelog:gone:-"])
        b.entries["changelog:gone:-"]?.issueNumber = 42
        b.entries["changelog:gone:-"]?.closedAt = Date()
        #expect(b.prune(keeping: ["vendor:other:stable"]).removed == ["changelog:gone:-"])
        #expect(b.entries.isEmpty)
    }

    /// A caller that fails to build the live set must not wipe the file. This is
    /// the difference between a bug and a data loss.
    @Test func anEmptyLiveSetPrunesNothing() {
        var b = baseline(["vendor:a:stable", "changelog:b:-"])
        let out = b.prune(keeping: [])
        #expect(out.removed.isEmpty)
        #expect(b.entries.count == 2)
    }

    /// The set the sweep actually passes has to cover every row the sweep writes,
    /// or the next run deletes what this one recorded. Derived from the
    /// registries, never a literal list.
    @Test func everyRegistryRecipeIDIsInTheLiveSet() {
        let live = Set(
            VendorProbeRegistry.recipes.map(\.recipeID)
                + ChangelogRecipeRegistry.recipes.map(\.recipeID)
                + GitHubReleaseRegistry.rules.map(\.recipeID))
        #expect(live.count > 250, "only \(live.count) ids — a registry stopped contributing?")
        var b = Baseline()
        for id in live { b.entries[id] = Baseline.Entry() }
        #expect(b.prune(keeping: live).removed.isEmpty)
    }
    // MARK: - what the signature must NOT move on

    /// `installURLTransient` is kept out of the signature for the same reason
    /// `Verify` keeps it out of `actionable`: it accuses nobody.
    ///
    /// It is also inherently flappy — any CDN 5xx, any timeout — and the sweep
    /// now probes all ~129 install URLs rather than only the 26 redirect ones, so
    /// it flaps on five times as many recipes. Left in the signature, a recipe
    /// that already has an open issue for some OTHER warning flips its signature
    /// in and out every sweep, and `Reconcile` returns `.comment` on a changed
    /// signature BEFORE it reaches the weekly `mayComment` rate limit. The
    /// user-visible result is a "the failure changed shape" comment every night,
    /// forever, on an issue nothing new has happened to.
    @Test func aFlappingInstallTransientDoesNotMoveTheSignature() {
        let steady = Finding(
            recipeID: "vendor:com.example.app:stable", registry: .vendor,
            bundleID: "com.example.app", channel: "stable", status: .warn,
            warnings: ["displayPatternNoMatch"], endpointHost: "example.invalid")
        let flapping = Finding(
            recipeID: "vendor:com.example.app:stable", registry: .vendor,
            bundleID: "com.example.app", channel: "stable", status: .warn,
            warnings: ["displayPatternNoMatch", "installURLTransient: HTTP 503"],
            endpointHost: "example.invalid")

        #expect(steady.signature == flapping.signature,
                "a vendor's bad minute must not read as the failure changing shape")

        // But a genuinely dead install URL IS new information and must move it.
        let dead = Finding(
            recipeID: "vendor:com.example.app:stable", registry: .vendor,
            bundleID: "com.example.app", channel: "stable", status: .warn,
            warnings: ["displayPatternNoMatch",
                       "installURLNotFound: HTTP 404 from dl.example.invalid"],
            endpointHost: "example.invalid")
        #expect(dead.signature != steady.signature)

        // And a transient on its own must not masquerade as a known failure.
        let onlyTransient = Finding(
            recipeID: "vendor:com.example.app:stable", registry: .vendor,
            bundleID: "com.example.app", channel: "stable", status: .warn,
            warnings: ["installURLTransient: HTTP 503"], endpointHost: "example.invalid")
        #expect(onlyTransient.signature == "unknown")
    }

    // NOTE this is NOT a test of `ProbeWarning.publishedAtUnreadable`'s own
    // `oneLine`/160-character truncation (added alongside the case itself):
    // both captured values below are short, whitespace-free, and well under
    // that 160-character window, so that logic never engages here — deleting
    // it entirely leaves this test green. What actually keeps the two
    // signatures equal is `Finding.signature`'s OWN, older `prefix(40)`
    // window (`Baseline.swift`), which is shorter than the fixed
    // `"publishedAtUnreadable: captured value did not parse: "` preamble
    // (53 characters) and so cuts every `publishedAtUnreadable` warning
    // before any captured text — however that text was formatted — ever
    // enters the signature. This test demonstrates the CLI's stability
    // survives even without `.display`'s own truncation, not that the
    // truncation is what does the work.
    @Test func aChangingUnreadablePublishDateDoesNotMoveTheSignature() {
        func finding(_ captured: String) -> Finding {
            Finding(
                recipeID: "vendor:com.example.app:stable", registry: .vendor,
                bundleID: "com.example.app", channel: "stable", status: .warn,
                warnings: [ProbeWarning.publishedAtUnreadable(captured).display],
                endpointHost: "example.invalid")
        }

        #expect(finding("yesterday").signature == finding("last Tuesday").signature,
                "the captured value is evidence, not a new warning kind")
    }

    /// A changelog finding, which is what both guards below are about — the
    /// version-shape one fires on `version`, the page one on `entryVersions`.
    private func changelogFinding(
        _ id: String = "changelog:com.example.app:-",
        version: String, entryVersions: [String]? = nil
    ) -> Finding {
        Finding(
            recipeID: id, registry: .changelog, bundleID: "com.example.app", channel: "-",
            status: .ok, version: version, endpointHost: "example.invalid",
            entryVersions: entryVersions)
    }

    /// #736: plenty of recipes capture a HEADLINE into the `version` group,
    /// because the vendor doesn't number their notes. `VersionComparator` still
    /// answers for two sentences and the answer is nonsense — Figma's atom feed
    /// filed an issue for having published a post, and would have filed one for
    /// every post after it.
    ///
    /// The pair is the real one off `www.figma.com/release-notes/feed/atom.xml`:
    /// "Publish Weave tools…" (2026-09-16) was the baseline when "Create on-brand
    /// content…" (2026-09-17) landed above it. The first `#expect` pins that the
    /// comparator really does call that a regression, so this test cannot pass by
    /// the two titles happening to compare the harmless way.
    @Test func aHeadlineTitledChangelogIsNeverReportedAsGoingBackwards() {
        let older = "Publish Weave tools to the Figma Community"
        let newer = "Create on-brand content with your Figma designs in Weave workflows"
        #expect(VersionComparator.isNewer(older, than: newer),
                "if this stops holding the test below proves nothing")

        var baseline = Baseline()
        _ = baseline.reconcile(changelogFinding(version: older))
        #expect(!baseline.reconcile(changelogFinding(version: newer))
            .contains { $0.contains("BACKWARDS") })

        // Scoped, not switched off: one digit anywhere and the same recipe is
        // judged again.
        var numbered = Baseline()
        _ = numbered.reconcile(changelogFinding(version: "2.0"))
        #expect(numbered.reconcile(changelogFinding(version: "1.0"))
            .contains { $0.contains("BACKWARDS") })
    }

    /// The guard above is "contains a digit", NOT "leads with one", because both
    /// sides here are one recipe's own readings and six of them carry a real,
    /// orderable version behind a prefix. Leading-digit would have switched the
    /// check off for all six without saying so.
    ///
    /// The strings are the live `lastGoodVersion` values those rows held in
    /// `verify/baseline.json` on 2026-09-18, and the regressions are the shape the
    /// check exists to catch: a pattern slipping to an older section of the page.
    @Test func aVersionBehindAWordPrefixIsStillJudged() {
        let regressions = [
            ("Build 4200", "Build 4100"),       // Sublime Text
            ("Build 2130", "Build 2100"),       // Sublime Merge
            ("V16.6.0.32198", "V16.5.0.30000"), // SunLogin
            ("v2.0.11.1", "v2.0.10.1"),         // rpi-imager
            ("Xcode 27", "Xcode 26"),
        ]
        for (older, newer) in regressions {
            var baseline = Baseline()
            _ = baseline.reconcile(changelogFinding(version: older))
            #expect(baseline.reconcile(changelogFinding(version: newer))
                .contains { $0.contains("BACKWARDS") },
                "\(older) → \(newer) is a regression the prefix must not hide")
        }
    }

    /// #698: a page ordered by DATE across two trains moves its newest entry
    /// backwards in version with nothing wrong. TypeWhisper lists macOS stable and
    /// daily builds in one list, so shipping 1.6.1 took the top card from
    /// 1.7.0-daily.20260916 and the newest entry went 1.7.0-daily.20260912 → 1.6.1.
    ///
    /// The versions are the real ones read off `www.typewhisper.com/en/changelog/`
    /// on 2026-09-18, in the page's own order. What parts the two cases is whether
    /// the baseline's version is STILL on the page: the vendor publishing above it
    /// keeps it, a pattern slipping to an older section drops it off the top.
    @Test func aBackwardsEntryIsNotReportedWhileThePageStillCarriesTheOldOne() {
        let onThePage = ["1.6.1", "1.7.0-daily.20260916", "1.7.0-daily.20260913",
                         "1.7.0-daily.20260912", "1.7.0-daily.20260911"]
        #expect(VersionComparator.isNewer("1.7.0-daily.20260912", than: "1.6.1"),
                "if this stops holding the test below proves nothing")

        var published = Baseline()
        _ = published.reconcile(changelogFinding(
            version: "1.7.0-daily.20260912", entryVersions: ["1.7.0-daily.20260912"]))
        #expect(!published.reconcile(changelogFinding(
            version: "1.6.1", entryVersions: onThePage))
            .contains { $0.contains("BACKWARDS") })

        // The failure the check exists for: the pattern slipped to an older
        // section, so the version the baseline holds is exactly what fell off.
        var slipped = Baseline()
        _ = slipped.reconcile(changelogFinding(
            version: "1.7.0-daily.20260912", entryVersions: ["1.7.0-daily.20260912"]))
        #expect(slipped.reconcile(changelogFinding(
            version: "1.6.1", entryVersions: onThePage.filter { !$0.hasPrefix("1.7.0") }))
            .contains { $0.contains("BACKWARDS") })

        // A report written before `entryVersions` existed, and every probe row,
        // send nil — which must keep the check rather than silence it.
        var unrecorded = Baseline()
        _ = unrecorded.reconcile(changelogFinding(version: "1.7.0-daily.20260912"))
        #expect(unrecorded.reconcile(changelogFinding(version: "1.6.1"))
            .contains { $0.contains("BACKWARDS") })
    }

}
