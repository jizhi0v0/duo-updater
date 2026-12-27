import Testing
import Foundation
@testable import DuoUpdaterCore

/// `listPageSize` — how many rows a `usePrereleases: true` rule pages through on
/// GitHub's `/releases` list endpoint (see `GitHubReleaseRule.listPageSize`).
/// Get it wrong in either direction: too big and every round pays for `body`
/// (release-notes prose the version probe never reads — measured at 6%-51% of
/// the JSON, 421 KB across six installed repos at the old blanket
/// `per_page=20`, 2026-09-04); too small and the release the rule is actually
/// looking for scrolls off the page, which reads as "no update" rather than as
/// an error.
///
/// This file pins the SECOND failure mode: every `usePrereleases: true` rule's
/// `listPageSize` must be at least as deep as what was actually measured
/// against the live GitHub endpoint, not just "some number smaller than 20".
struct GitHubListPageSizeTests {

    /// Minimum safe depth measured against the LIVE endpoint (2026-09-04, and
    /// 2026-09-06 for the WhatCable row added that day; newest
    /// 100 releases per repo, independently recomputed in Python per CLAUDE.md's
    /// "合并前独立复算" — not reread out of the Swift rule). For each rule: the
    /// worst observed run-length between two releases the rule's pattern
    /// accepts, plus 1 (the minimum depth that would have still caught the
    /// worse of the two). The `listPageSize` chosen in the registry carries
    /// headroom above this floor — margin against the gap growing, not against
    /// any walk-back requirement. This table only pins the floor a value must
    /// clear, not the value itself.
    ///
    /// Keyed by `bundleID/channel` since one bundle id can carry two rules
    /// (T3 Code alpha/nightly) — `bundleID` alone
    /// would collide.
    ///
    /// UTM beta (`com.utmapp.UTM/beta`) is deliberately ABSENT: its
    /// `candidateScope` is `.installedMajorLineOrNewestStable`, which doesn't
    /// need "first pattern match" depth — `lineAnchoredCeiling` only needs to
    /// find EITHER the newest release in the installed major line OR the
    /// newest STABLE release in the fetched page. That's a different
    /// measurement (done, and left at the 20 default, in the rule's own
    /// comment), and a floor here would silently measure the wrong algorithm.
    /// `ruleWithLineAnchoredScopeIsExcludedOnPurpose` pins that this is a
    /// decision, not an oversight.
    static let measuredMinimumDepth: [String: Int] = [
        // Yaak: latest 100 releases on 2026-09-06, 72 beta tags; worst gap 5
        // (v2025.8.0-beta.1 → v2025.7.0-beta.5), so the floor is 6.
        "app.yaak.desktop/beta": 6,
        // Recordly: all 51 published tags match the experimental rule on 2026-12-05.
        // Three have no ARM64 DMG, with a maximum consecutive run of one.
        "dev.recordly.app/beta": 1,
        // Rune's 2.x Alpha releases are consecutive. Alpha.6 shipped no macOS
        // package, so the adjacent Alpha.5 brought the maximum depth to two.
        "ci.not.rune/alpha": 2,
        // The eight NipaPlay Next alpha tags interleave with at most one
        // Classic release in the latest hundred GitHub releases.
        "com.aimessoft.nipaplay/alpha": 2,
        // Tinycast Beta: newest 100 releases on 2026-09-17 (94 exist), 56 beta
        // tags; worst gap 5 (v0.9.6-beta.53 → v0.9.2-beta.49), so the floor is 6.
        "com.tinycast.app.beta/beta": 6,
        // Tropy Beta: newest 100 releases on 2026-10-22, 77 beta tags; worst
        // gap 2 (v1.18.0-beta.0 → v1.17.3-beta.1), so the floor is 3.
        "org.tropy.tropy-beta/beta": 3,
        // Old Tropy Beta (`org.tropy.tropy`, `.beta`): the same repo and the
        // same beta pattern as the row above, so the same gap and floor.
        "org.tropy.tropy/beta": 3,
        // Tag gap + 1, and nothing else. An earlier version added
        // `maxReleasesWithoutMacOSAsset` (5) to every floor, on the belief that
        // the walk past assetless releases had to fit inside the page or the
        // early stop would read as "up to date". It does not — that walk and a
        // plain page exhaustion reach the same `recordMiss` / `.unknown` exit —
        // and the arithmetic was wrong besides (5 skips need ~`1 + 5 × gap`
        // entries, not `gap + 5`). See `listPageSize`'s doc comment.
        "dev.zed.Zed-Preview/preview": 4,     // gap 3 (v1.5.1-pre→v1.5.0-pre), +1
        "com.microsoft.freehand/preview": 1, // All six public releases carry the arm64 DMG.
        "com.insomnia.app/stable": 10,        // gap 9 (core@11.0.0→core@10.3.1), +1
        "com.github.GitHubClient/beta": 5,    // gap 4 (release-3.4.16-beta1→…3.4.13-beta2), +1
        // Vorssaint: five stable releases pushed v3.4.2-beta.2 to row six (#2368).
        "com.vorssaint.utils/beta": 6,
        // Zeabur Desktop: all 6 DMG releases were consecutive and started at index 0.
        "com.zeabur.oss.desktop/beta": 1,
        "com.microsoft.Headlamp/stable": 5,   // gap 4 (v0.23.0→v0.22.0), +1
        "com.bitwarden.desktop/stable": 8,    // gap 7 (desktop-v2026.6.0→…2026.5.0), +1
        // T3 Code nightly: a LEADING-run floor too. Newest 100 releases on
        // 2026-10-09: the first nightly sat at index 5, under a burst of five
        // `-preview.` releases (v0.0.46-preview.20261009.2851 down to
        // …20261008.2800), so 6. The worst gap between two nightlies in that
        // window is 4 (2026-09-14 found 4 as well; 2026-09-04 found 2).
        "com.t3tools.t3code/nightly": 6,
        // Cua Driver: the one row here whose floor comes from the LEADING run —
        // the rows ahead of the newest match — rather than from a gap between
        // two matches. Newest 300 releases on 2026-10-03: the first
        // `cua-driver-rs-v` tag sat at index 26, under two days of a brand-new
        // `cua-spaces`/`cua-spacesd` burst plus a release of nearly every other
        // product in the monorepo, so 27. The worst gap between two matches in
        // that window is 17 (v0.20.0 → v0.19.3; 18 over the full history on
        // 2026-09-16). The deepest floor here by a wide margin, and the rule pays
        // for it in bytes; the audit carries the wire cost.
        "com.trycua.driver/stable": 27,
        // Cua Driver nightly is absent on purpose: it finds its releases by tag
        // (`tagRefPrefix`), because a held nightly train sinks down this list
        // without bound — see `depthCheckedListRules`.
        "uk.whatcable.whatcable/beta": 1,     // gap 0 (all 100 tags match), +1
        // CotEditor: gap 0 — its beta rule accepts plain tags as well as `-beta`
        // ones (a cyclical train whose copies must be able to take the release
        // that graduates from them, see the rule), so all 100 tags match and the
        // first sits at index 0. Floor 1, the same shape and number as WhatCable
        // above.
        //
        // ⚠️ This read 2 for a day, measured against a `-beta`-only pattern: 6
        // beta tags, worst gap 1 (7.1.0-beta.6 → 7.1.0-beta.5, with 7.0.9 between
        // them). Correct arithmetic on a rule that was wrong — kept visible,
        // because a floor recorded here is only ever as sound as the pattern it
        // was measured against. The pattern has since been widened again (it now
        // takes `-rc` as well as `-beta`), and this floor is UNCHANGED by that
        // rather than unreviewed: widening an accept-set can only move the first
        // hit earlier, and 1 is already the bottom.
        // FluidVoice beta uses tagRefPrefix too: its version order is selected
        // independently of both the releases list's order and its page depth.
        "com.coteditor.CotEditor/beta": 1,
        // Cindy, both editions: the beta rule takes plain tags as well as
        // `-beta` ones (the app's beta manifest serves whichever is newer), and
        // all 59 releases on 2026-10-07 match — `v1.0.0` included, which the dmg
        // anchor then walks past. First hit at index 0, gap 0, so 1, the same
        // shape as CotEditor and WhatCable.
        "com.xd.cindy/beta": 1,
        "com.xd.cindycn/beta": 1,
        // yomado: every release is flagged prerelease, so its stable rule reads
        // the list. All 3 releases on 2026-10-13 match (v0.3.3, v0.3.2, v0.3.1),
        // first hit at index 0, gap 0, so 1. The rule keeps the default 20.
        "dev.chekusu.yomado/stable": 1,
        // Zettlr: the beta rule takes plain tags as well as `-beta[.N]` ones
        // (the app's `accept-beta` endpoint serves whichever is newer). All 20
        // newest releases on 2026-10-16 match (v4.8.0 … v4.0.0-beta.5 … v3.4.4),
        // first hit at index 0, gap 0, so 1.
        "com.zettlr.app/beta": 1,
        // Heynote: the beta rule takes plain tags as well as `-beta[.N]` ones
        // (graduation, the Zettlr shape). All 109 releases on 2026-10-26 match
        // (53 `vX.Y.Z`, 56 `vX.Y.Z-beta[.N]`), first hit at index 0, gap 0, so
        // 1. The rule keeps the default 20.
        "com.heynote.app/beta": 1,
        // Mullvad Browser Alpha: newest 100 releases on 2026-10-16, 43 alpha
        // tags interleaved with stable ones; first at index 1, worst gap 6
        // (15.0a1 → 14.5a6, across the 15.0 stable cycle), so 7. The rule keeps
        // the default 20.
        "net.mullvad.mullvadbrowseralpha/alpha": 7,
        // SwitchHosts beta: the rule takes plain tags as well as `-beta.N` ones
        // (graduation, the WhatCable shape). All 60 releases on 2026-10-16: 58
        // match, first hit at index 0; the only misses are the numberless
        // `v4.2.0-beta` and `v4.1.2-beta`, one each between two matches, so gap
        // 1, +1. The rule keeps the default 20.
        "net.oldj.switchhosts/beta": 2,
        // AFFiNE beta: a LEADING-run floor, like T3 Code nightly. Newest 100
        // releases on 2026-10-26, 44 beta tags; no beta since 2026-08-26, so
        // the first sat at index 25 under 25 daily canaries, so 26. The worst
        // gap between two betas in that window is 7 (v0.27.0-beta.0 →
        // v0.26.3-beta.4). The rule takes 50: the leading run grows with every
        // canary until the next beta.
        "pro.affine.beta/beta": 26,
        // Responsively beta: the rule takes plain tags as well as `-beta.N`
        // ones (electron-updater's GitHub provider gives a beta copy the newest
        // release of either kind). All 28 releases on 2026-10-26 match
        // (v2.0.0-beta.0, v1.18.0 … v1.0.1, v1.0.0-beta.6), first hit at index
        // 0, gap 0, so 1. The rule keeps the default 20.
        "app.responsively/beta": 1,
        // Shotcut beta: the rule takes stable and prerelease tags alike (a
        // prerelease copy is offered the newest of either). All 100 newest
        // releases on 2026-11-11 match (v26.10.30, v26.9.27 … ), first hit at
        // index 0, gap 0, so 1. The rule keeps the default 20.
        "com.Meltytech.Shotcut/beta": 1,
        // TextMate beta: stable and prerelease tags alike. Of the 100 newest
        // releases on 2026-11-11, the 24 dotted `v2.0.N` ones match and sit
        // together at the top (v2.0.23 … v2.0), the older `v2.0-rc.N` /
        // `-beta.N` tags below them; first hit at index 0, gap 0, so 1.
        "com.macromates.TextMate/beta": 1,
        // Maestro RC: stable and `-RC`/`-rc` tags alike, and `.highestVersion`,
        // so the depth that matters is where the HIGHEST version sits, not the
        // first match. Replaying every prefix of all 103 releases on
        // 2026-11-11, the highest was at most at index 2 (1.1.0-RC under
        // v1.0.2 and v1.0.1), so 3. The rule keeps the default 20.
        "com.maestro.app/beta": 3,
        // Across 229 public releases, 1.7.68 begins a 32-row window before
        // the highest eligible prerelease DMG (1.7.5) for legacy Beta users.
        "niteo.co.Pareto/beta": 32,
        // Starting at 1.10.6, the highest stable DMG (1.9.16) was the
        // twentieth row. Pareto reads the vendor's default 30 on this track.
        "niteo.co.Pareto/stable": 20,
        // All five Budsy DMGs since the rename were published in version order.
        // The two earlier IDs follow the same successor for manual migration.
        "com.nivorbit.budsy/stable": 1,
        "com.nivorbit.budsapp/stable": 1,
        "com.nivorbit.galaxybuds/stable": 1,
        // All 28 Git Tree releases carried the tagged universal DMG.
        // The highest stable version was first in every historical window.
        "com.eslamfaisal.opengittree/stable": 1,
        // CleanClip Beta: among 59 public releases, the highest beta is at
        // index 7. The older beta at index 58 does not affect the offer.
        "com.antiless.cleanclip.mac/beta": 8,
        // Nagram: the five public releases carry three current-ID archives
        // followed by two legacy-ID archives. The newest matching rows are 1 and 4.
        "xyz.nextalone.nagram/stable": 1,
        "xyz.nextalone.nagram.macos/stable": 4,
        // Nagram Desktop: the highest Beta macOS ZIP is the first row.
        "xyz.nextalone.nagram.desktop/beta": 1,
        // 2026-12-12: all 20 Clash Mi tags carried the universal DMG.
        // Of 100 v2rayN releases, 98 had the arm64 DMG, with at most
        // one missing between matches. Both highest versions were first.
        // The first release is the stable successor to all four MusicFree betas.
        "fun.upup.musicfree/beta": 1,
        "com.nebula.clashmi/beta": 1,
        "2dust.v2rayN/beta": 2,
    ]

    private static func key(_ rule: GitHubReleaseRule) -> String {
        "\(rule.bundleID)/\(rule.channel.rawValue)"
    }

    /// The rules this whole mechanism is about: every rule that reads the list
    /// endpoint EXCEPT the line-anchored one, which measures a different
    /// question (see the table's doc comment above), and a rule with
    /// `tagRefPrefix`, which never reads the list page at all.
    private static var depthCheckedListRules: [GitHubReleaseRule] {
        GitHubReleaseRegistry.rules.filter {
            $0.startsWithReleaseList && $0.candidateScope != .installedMajorLineOrNewestStable
                && $0.tagRefPrefix == nil
        }
    }

    /// The one judgement this file makes, factored out so the real test and the
    /// mutation test below run the SAME code rather than two copies of the same
    /// inequality. Returns the keys of every rule sitting below its measured
    /// floor — empty means all clear. A rule with no floor on record is
    /// reported too: a missing measurement is not a satisfied one.
    static func rulesBelowTheirMeasuredFloor(_ rules: [GitHubReleaseRule]) -> [String] {
        rules.compactMap { rule in
            guard let floor = measuredMinimumDepth[key(rule)] else { return key(rule) }
            return rule.listPageSize >= floor ? nil : key(rule)
        }
    }

    /// Every depth-checked rule's `listPageSize` clears its measured floor.
    @Test func everyListRuleMeetsItsMeasuredDepth() {
        let offenders = Self.rulesBelowTheirMeasuredFloor(Self.depthCheckedListRules)
        #expect(offenders.isEmpty,
                "these rules' listPageSize is below the depth measured against the live endpoint: \(offenders.sorted())")
    }

    /// Drift guard, both directions — the same shape as
    /// `GitHubAssetSelectionTests.multiCandidatePatternsAreAllCovered`: a rule
    /// added to the registry without a matching table entry must fail here
    /// rather than have `everyListRuleMeetsItsMeasuredDepth` quietly skip it
    /// (a missing floor is not the same as a satisfied one), and a table entry
    /// whose rule has been removed or reworked must fail too, so a stale
    /// measurement can't linger as if it still applied to something.
    @Test func measuredMinimumDepthCoversEveryDepthCheckedRule() {
        let ruleKeys = Set(Self.depthCheckedListRules.map(Self.key))
        let tableKeys = Set(Self.measuredMinimumDepth.keys)
        for key in ruleKeys {
            #expect(tableKeys.contains(key),
                    "\(key) uses the list endpoint (and isn't line-anchored) but has no entry in measuredMinimumDepth")
        }
        for key in tableKeys {
            #expect(ruleKeys.contains(key),
                    "measuredMinimumDepth names '\(key)', which no longer matches a depth-checked registry rule")
        }
    }

    /// The line-anchored exclusion is a decision, not an accident: if UTM beta
    /// ever stops being `.installedMajorLineOrNewestStable`, it becomes a
    /// depth-checked rule and `measuredMinimumDepthCoversEveryDepthCheckedRule`
    /// will demand a floor for it that this file doesn't have — which is the
    /// point (a different measurement is owed, not a silent default).
    @Test func ruleWithLineAnchoredScopeIsExcludedOnPurpose() {
        let utmBeta = GitHubReleaseRegistry.rules.first {
            $0.bundleID == "com.utmapp.UTM" && $0.channel == .beta
        }
        #expect(utmBeta?.candidateScope == .installedMajorLineOrNewestStable)
        #expect(utmBeta?.usePrereleases == true)
        #expect(Self.measuredMinimumDepth[Self.key(utmBeta!)] == nil)
    }

    /// A rule that starts from `/releases/latest` has no
    /// measured depth on record, so its `listPageSize` should stay at the
    /// untouched default. **Not because it never reads it** — an earlier version
    /// of this comment said that and it is wrong: `resolve()`'s
    /// missing-macOS-asset fallback fetches the list endpoint for exactly those
    /// rules. It stays at 20 because nobody has measured what it needs there — carrying a non-default value there would
    /// mean nothing and would be a sign the field was set on the wrong rule.
    @Test func nonListRulesKeepTheUntouchedDefault() {
        for rule in GitHubReleaseRegistry.rules where !rule.startsWithReleaseList {
            #expect(rule.listPageSize == 20,
                    "\(rule.bundleID)/\(rule.channel.rawValue) doesn't use the list endpoint, so listPageSize should be the untouched default")
        }
    }

    /// Mutation check (CLAUDE.md: a new guard needs one).
    ///
    /// The first version of this test asserted `!(floor - 1 >= floor)`, which is
    /// true for every Int and touches no production code at all — it could not
    /// fail, so it was decoration rather than a gate. This one runs the real
    /// judgement (`rulesBelowTheirMeasuredFloor`, the same function
    /// `everyListRuleMeetsItsMeasuredDepth` calls) over a registry list with one
    /// real rule rebuilt one below its floor, and demands that the function name
    /// exactly that rule.
    ///
    /// Measured, not asserted: replacing the helper's
    /// `rule.listPageSize >= floor ? nil : key(rule)` with a bare `return nil`
    /// turns THIS test red and leaves `everyListRuleMeetsItsMeasuredDepth`
    /// green. That asymmetry is the whole reason this test exists — the real
    /// test is green on a healthy registry by construction, so it cannot notice
    /// its own judgement being deleted. Only a case that supplies a known-bad
    /// rule can.
    @Test func theFloorCheckNamesARuleThatSitsBelowItsFloor() {
        let victim = "dev.zed.Zed-Preview/preview"
        let floor = Self.measuredMinimumDepth[victim]!
        let mutated = GitHubReleaseRule(
            bundleID: "dev.zed.Zed-Preview", owner: "zed-industries", repo: "zed",
            usePrereleases: true, listPageSize: floor - 1,
            versionPattern: #"v([0-9]+\.[0-9]+\.[0-9]+)-pre"#,
            channel: .preview)

        // The healthy registry is clean...
        #expect(Self.rulesBelowTheirMeasuredFloor(Self.depthCheckedListRules).isEmpty)
        // ...and swapping in the under-sized rule is caught, by name.
        let withMutant = Self.depthCheckedListRules.filter { Self.key($0) != victim } + [mutated]
        #expect(Self.rulesBelowTheirMeasuredFloor(withMutant) == [victim])
    }
}
