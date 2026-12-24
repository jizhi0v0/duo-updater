import Testing
import Foundation
import CryptoKit
@testable import DuoUpdaterCore

@Test func screenSharingNightlyReadsTheTopLevelMacVersion() throws {
    let probe = try #require(io_nekohasekai_screensharing.set.probes.first)
    let displayVersionPattern = try #require(probe.displayVersionPattern)
    let macFirst = #"{"version":"1.0.13","build":91,"nightly":93,"windows":{"version":"1.0.14","build":92}}"#
    let windowsFirst = #"{"windows":{"version":"1.0.14","build":92},"build":91,"version":"1.0.13","nightly":93}"#
    let macOnly = #"{"version":"1.0.13","build":91}"#
    let windowsOnly = #"{"nightly":93,"windows":{"version":"1.0.14","build":92}}"#

    for body in [macFirst, windowsFirst, macOnly] {
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: probe.versionPattern) == "91")
        #expect(VendorProbeRecipe.extractVersion(from: body, pattern: displayVersionPattern) == "1.0.13")
    }
    #expect(VendorProbeRecipe.extractVersion(from: windowsOnly, pattern: probe.versionPattern) == nil)
    #expect(VendorProbeRecipe.extractVersion(from: windowsOnly, pattern: displayVersionPattern) == nil)
}

/// Live verification of the vendor in-place install pipeline — WITHOUT the final
/// swap, so it never touches the installed apps. Confirms the two things that
/// can't be unit-tested offline: that each recipe resolves a real installer URL,
/// and that a downloaded build passes the mandatory code-signature + Team ID gate.

/// Every recipe with an install spec must resolve a concrete download URL + kind
/// from its live feed — on ITS OWN channel. Prints the plan to stderr.
///
/// The stable half is a curated smoke list: `duo verify` sweeps all ~55 stable
/// install recipes nightly (with per-host throttling, retries and a baseline), so
/// there is no reason to re-run that breadth on every `swift test`.
///
/// The non-stable half is NOT curated — it is derived from the registry, so every
/// channel recipe is covered and a new one cannot be added without appearing here.
/// Channels get the stricter treatment for two reasons. They are the ones written
/// by copying a stable sibling, which is how Signal Beta ended up reusing stable's
/// dmg filename pattern: the version still resolved, one-click silently degraded
/// to detection-only, and nothing anywhere reported it. And they are the ones
/// where "it resolved something" is not enough — resolving the STABLE artifact
/// for a Beta install passes every other check, including the Team-ID gate, so
/// each one is held to `ChannelProofRegistry`'s marker for its own train.
///
/// The channel is load-bearing in the fixture too: `VendorProbeSource` only picks
/// a recipe whose channel matches the app's, and `InstalledApp.releaseChannel`
/// defaults to `.stable` — a bundleID-only list exercised nothing but stable.
/// Setting it directly deliberately bypasses scan-time detection (Mozilla's
/// `RemotingName`, Android Studio's channel-marked bundle filename, Tailscale's
/// `UnstableUpdatesEnabled`); `ChannelGuardTests` covers that half. It also leaves
/// `isToolboxManaged` false, so JetBrains/Android Studio are exercised on their
/// website-install path — the Toolbox gate is pinned separately in
/// `toolboxManagedCopiesResolveDetectionOnly`.
@Test func vendorResolvesInstallPlans() async {
    let err = FileHandle.standardError
    func log(_ s: String) { err.write((s + "\n").data(using: .utf8)!) }

    // The stable bundles we've enabled for one-click install (zip/dmg/tarGz swap,
    // or pkg → system installer).
    let stable: [(id: String, channel: ReleaseChannel)] = [
        ("com.microsoft.VSCode", .stable), ("app.chatwise", .stable),
        ("com.openai.codex", .stable), ("com.conductor.app", .stable),
        ("org.videolan.vlc", .stable), ("dev.kdrag0n.MacVirt", .stable),
        ("io.tailscale.ipn.macsys", .stable), ("com.anthropic.claudefordesktop", .stable),
        ("ai.elementlabs.lmstudio", .stable), ("dev.warp.Warp-Stable", .stable),
        ("com.google.android.studio", .stable),  // website-install path (Toolbox copies are gated)
        ("com.oray.sunlogin.macclient", .stable),  // AweSun: pkg → system installer (WAF Referer)
        ("com.postmanlabs.mac", .stable),          // Postman: zip → in-place (self-updater, same Team)
        // Signal stable's sibling is derived below; keep stable here so the pair is
        // always resolved together — the two feeds are what got confused.
        ("org.whispersystems.signal-desktop", .stable),
        // Outlook: pkg → system installer. Absent from this list, the 2026-08-09
        // breakage (Microsoft dropped the key the install spec read) showed up
        // nowhere — the version kept resolving and one-click just stopped
        // existing. This live check is what makes that loud.
        ("com.microsoft.Outlook", .stable),
    ]
    let targets =
        stable.map { ChannelProofKey($0.id, $0.channel) }
        + ChannelProofRegistry.channelRecipesWithInstall.sorted {
            ($0.bundleID, $0.channel.rawValue) < ($1.bundleID, $1.channel.rawValue)
        }
    let byKey = Dictionary(
        VendorProbeRegistry.recipes.filter { $0.install != nil }
            .map { (ChannelProofKey($0.bundleID, $0.channel), $0) },
        uniquingKeysWith: { a, _ in a })

    let hostOSVersion = HostOS.numericVersion()
    let source = VendorProbeSource(hostOSVersion: hostOSVersion)
    // `probeDiagnostic`, not `latestVersion`: the latter returns a bare remote and
    // drops the probe's warnings, so a detection-only fallback (its install URL
    // 429'd, 404'd, or stopped matching) arrived here indistinguishable from an
    // installable result that happened to have no kind — and was reported as
    // three unrelated failures, one of them a channel crossing. Discord PTB and
    // Canary, rate-limited during `make release` on 2026-09-15.
    func probe(_ key: ChannelProofKey) async -> ProbeOutcome? {
        // Both recipes require the version suffix found on their own installed copies.
        let installedVersion = switch (key.bundleID, key.channel) {
        case (net_xmind_vana_app.bundleID, .beta): "25.07.01031-beta"
        case ("anomaly.opencode-rune", .dev): "0.0.0-dev-502"
        default: "0.0.0"
        }
        let app = InstalledApp(
            name: key.bundleID, bundleID: key.bundleID,
            shortVersion: installedVersion, buildVersion: "0",
            path: URL(fileURLWithPath: "/Applications/\(key.bundleID).app"),
            isMASApp: false, sparkleFeedURL: nil,
            releaseChannel: key.channel)
        // This sweep verifies real installer URLs, including plans for a
        // supported OS newer than the runner. Each recipe keeps its host gate
        // in production, exercised independently from this network check.
        if let minimum = byKey[key]?.hostRequirement?.minimumSystemVersion,
           VersionComparator.isNewer(minimum, than: hostOSVersion) {
            return await VendorProbeSource(hostOSVersion: minimum).probeDiagnostic(for: app)
        }
        return await source.probeDiagnostic(for: app)
    }

    // Bounded fan-out: firing all ~45 feed fetches at once is both rude to the
    // vendors and enough contention to time a probe out while the rest of this
    // suite is downloading, which showed up as a spurious "resolved no URL". A
    // miss is retried ONCE and the retry is logged — the breakage this guards
    // against is deterministic and fails both attempts; a network blip does not.
    var results: [ChannelProofKey: ProbeOutcome?] = [:]
    for chunk in stride(from: 0, to: targets.count, by: 12).map({
        Array(targets[$0..<min($0 + 12, targets.count)])
    }) {
        await withTaskGroup(of: (ChannelProofKey, ProbeOutcome?).self) { group in
            for key in chunk { group.addTask { (key, await probe(key)) } }
            for await (key, outcome) in group { results[key] = outcome }
        }
    }
    var retried: [ChannelProofKey] = []
    // Keyed on the installer kind, not `downloadURL`: a detection-only fallback
    // still carries a URL (a page, or the probe endpoint), so a first-pass install
    // miss used to skip the retry that exists for exactly that blip.
    for key in targets where (results[key] ?? nil)?.remote?.vendorInstallerKind == nil {
        retried.append(key)
        results[key] = await probe(key)
    }

    log("\n=== vendor install plans (\(targets.count) recipes) ===")
    if !retried.isEmpty {
        log("↻ retried after a first-pass miss: \(retried.map(\.description).joined(separator: ", "))")
    }
    // Recipes whose probe cannot even be addressed from this machine, because the
    // endpoint is keyed by an identifier the vendor's own app writes locally —
    // Codex reads an `installationId` out of Application Support, and without it
    // `VendorProbeSource` answers `.notApplicable("no device identity at …")`
    // rather than failing. That is the recipe working as designed, and on a
    // machine where the app is not installed it is the ONLY possible answer.
    //
    // The first CI run failed here for exactly that reason and it read like a
    // vendor outage: `com.openai.codex [stable]: v?  [nil] — NO URL`. It is the
    // same shape as CleanShot's resolver — a test that passes for whoever has the
    // app installed and fails for everyone else — and the same shape as running
    // this suite anywhere but the author's Mac.
    //
    // Derived from the registry, and — following what 0113017 fixed for track
    // closure — exempt by RESULT, not by declaration: a recipe is skipped only
    // when its identity is actually absent here. A machine that has the app must
    // go on being covered, or the exemption quietly deletes the coverage it was
    // meant to preserve.
    // `localReads`, not `identities`. That property exists precisely so guards
    // derive from ONE list — its own doc records that splitting the rollout track
    // out of `identities` broke two guards the day it happened, and enumerating
    // `identities` here would have made this the third. A track selector with no
    // fallback answers `.notApplicable("no rollout track at …")` the same way.
    //
    // The file being absent is NOT on its own the production rule. Production asks
    // `identity.resolve(endpoint)`, which stands a declared `fallback` in for an
    // unreadable value — so an identity with a fallback is fully addressable on a
    // machine that has no such file, and exempting it for that would hand a
    // genuine vendor breakage a free pass.
    //
    // ANY unaddressable read, not all of them. `resolveEndpoint` substitutes the
    // reads in order and returns `.notApplicable` at the FIRST one that resolves
    // to nil, so one such read decides the whole probe and the rest are never
    // consulted. `allSatisfy` was the first version of this line and it was wrong
    // in the direction that costs a green build: codex declares two reads, and the
    // second one — the plan_type claim — carries `fallback: "unknown"` by design,
    // so "every read is unaddressable" is false on a machine that has neither
    // file. CI failed on exactly that (2026-09-05, run 33946637714:
    // `com.openai.codex [stable] resolved no installer URL`) while the author's
    // Mac, which has both files, stayed green — the same everyone-but-me shape
    // this exemption exists to remove. Measured on both sides:
    //
    //   author's Mac : bootstrap.json value=SET fallback=nil |
    //                  ~/.codex/auth.json value=SET fallback=unknown  → probed
    //   hosted runner: both value=nil                                 → exempt
    let unaddressableKeys = Set(
        byKey.values
            .filter { recipe in
                recipe.localReads.contains { $0.value() == nil && $0.fallback == nil }
            }
            .map { ChannelProofKey($0.bundleID, $0.channel) })

    // When the nightly `duo verify` last resolved each recipe, per the committed
    // baseline. Unreadable means empty, which excuses nothing.
    let lastGood = committedLastGoodDates()
    // How many recipes still timed out after their retry. A runner that lost its
    // network times out everywhere, so `excusesVendorOutage` stops excusing
    // timeouts once there are more than a handful.
    let timedOutInSweep = targets.filter { isTimeout((results[$0] ?? nil)?.failure) }.count
    // Balrog's emergency shutoffs, fetched at most once and only if needed.
    var balrogShutoffs: Set<BalrogTrack>?
    // Balrog's rules per product, fetched at most once each and only if needed.
    // A product whose list could not be read is cached as nil.
    var balrogRules: [String: Data?] = [:]

    for key in targets {
        let outcome = results[key] ?? nil
        let remote = outcome?.remote
        if LiveProbe.isDormantTrack(outcome?.failure, channel: key.channel) {
            log("• \(key): dormant — vendor publishes no current build on this track")
            continue
        }
        if remote?.downloadURL == nil, unaddressableKeys.contains(key) {
            log("• \(key): no device identity on this machine — the vendor's app is not installed here, so this probe has nothing to address and proved nothing")
            continue
        }
        let kind = remote?.vendorInstallerKind.map { "\($0)" } ?? "nil"
        let sum = remote?.expectedSHA512 != nil ? "sha512✓" : "—"
        // `versionIsBuild` recipes (Outlook) put the build in `version` and leave
        // `shortVersion` nil unless they carry a display pattern — fall back so the
        // sweep never prints a bare "v?" for a recipe that did resolve.
        let shown = remote?.shortVersion ?? remote?.version ?? "?"
        log("• \(key): v\(shown)  [\(kind)] \(sum)")
        // Labelled, because a row with no installer still has a `downloadURL` —
        // the page, or the probe endpoint. Printing it bare under `[nil]` would
        // repeat, in this sweep's own output, the conflation it exists to catch.
        let artifact = remote?.vendorInstallerKind != nil
        log("    " + (remote?.downloadURL.map {
            artifact ? $0.absoluteString : "no installer — detection-only fallback: \($0.absoluteString)"
        } ?? "NO URL"))
        // No installer resolved: ONE finding, in the probe's own words. The
        // detection-only fallback's `downloadURL` is not an installer, so the
        // kind/routing/channel checks below would only restate this as three
        // unrelated failures — one of them accusing the recipe of crossing
        // channels over what was, on 2026-09-15, a 429 from the vendor.
        // (No separate `downloadURL != nil` assertion: `makeRemoteVersion` takes
        // both the kind and the URL off the same install plan, so the kind check
        // below already covers it and a URL assertion here could never fail.)
        guard let remote, remote.vendorInstallerKind != nil else {
            let why = outcome?.failure.map { "\($0.kind): \($0.detail)" }
                ?? outcome?.warnings.map(\.display).joined(separator: "; ")
                ?? "no recipe applied"
            let message = "\(key) resolved no installer — \(why.isEmpty ? "no reason recorded" : why)"
            // Asked only for a pattern miss on an AUS recipe, so the sweep adds a
            // request only on the day it would otherwise fail.
            var shutOff = false
            if case .versionPatternNoMatch? = outcome?.failure,
               let track = byKey[key].flatMap({ BalrogTrack(updateURL: $0.url) }) {
                if balrogShutoffs == nil { balrogShutoffs = await fetchBalrogShutoffs() }
                shutOff = balrogShutoffs?.contains(track) ?? false
            }
            if !shutOff, case .versionPatternNoMatch? = outcome?.failure,
               let request = byKey[key].flatMap({ BalrogRequest(updateURL: $0.url) }) {
                if balrogRules[request.product] == nil {
                    balrogRules[request.product] = .some(await fetchBalrogRules(product: request.product))
                }
                if let rules = balrogRules[request.product] ?? nil {
                    shutOff = balrogPausesUpdates(for: request, rules: rules) ?? false
                }
            }
            if let lastGoodAt = outcome.flatMap({ lastGood[$0.recipeID] }),
               excusesVendorOutage(outcome?.failure, lastGoodAt: lastGoodAt,
                                   timedOutInSweep: timedOutInSweep,
                                   balrogShutoff: shutOff) {
                withKnownIssue("vendor outage on a recipe the nightly sweep resolved on \(lastGoodAt) — see excusesVendorOutage") {
                    Issue.record(Comment(rawValue: message))
                }
            } else if let outcome, temporarilyKnownJanNightly403(
                outcome, inActions: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
            ) {
                withKnownIssue("Jan Nightly feed HTTP 403 (#2632), expires 2026-12-31 06:20 UTC") {
                    Issue.record(Comment(rawValue: message))
                }
            } else if !LiveProbe.recordTracked(outcome, message) {
                Issue.record(Comment(rawValue: message))
            }
            continue
        }
        let handsOff = remote.vendorInstallerKind == .pkg || remote.vendorInstallerApp != nil
        #expect(remote.requiresManualInstaller == handsOff,
                "\(key) install routing disagrees with its kind or declared installer app")
        // …and that the build came off this channel's train. Same rule the nightly
        // `duo verify` sweep applies, read from the core registry so the two can't
        // drift (see `RecipeSanity.crossChannelArtifact`).
        if let recipe = byKey[key] {
            let complaint = RecipeSanity.crossChannelArtifact(recipe: recipe, remote: remote)
            #expect(complaint == nil, "\(key): \(complaint ?? "")")
        }
    }
}

/// Whether the live sweep above may report a miss as a known issue instead of
/// failing: the vendor's version endpoint answered 5xx/429 or timed out (after
/// the sweep's retry), AND the nightly sweep resolved this recipe within its
/// infra window.
///
/// The sweep is `test`, the check every PR needs to merge, and it probes vendors
/// the PR did not touch. On 2026-09-17 Termius's beta feed answered 503
/// (`x-cache: LambdaExecutionError from cloudfront`, for every path under
/// `mac-beta-universal/`, while the stable feed answered 200) and every open PR
/// went red for it.
///
/// The status alone does not excuse a miss: a new recipe whose URL a server
/// 500s on must not pass a PR on it. The anchor is evidence the recipe worked —
/// `lastGoodAt` from `verify/baseline.json`, which the nightly sweep sets only
/// when the recipe resolved a version. No entry excuses nothing. An EDITED recipe
/// keeps its ID and so its anchor; that gap is left to the nightly.
///
/// The window is `Baseline.infraWindow`'s 5 days (DuoKit, not importable here).
/// The nightly counts it from the first unreachable sweep, this from the last
/// good one, which is earlier — so this stops excusing no later than the nightly
/// starts reporting the recipe as gone.
/// A timeout (`URLError.timedOut`, -1001) is the one transport error excused.
/// On 2026-09-24 WeChat DevTools' feeds on `devtools.wxqcloud.qq.com.cn` timed
/// out on hosted runners in run 35962546489 (PR #841, which touched no recipe):
/// nightly and rc after their retry on attempt 1, nightly again on attempt 2.
/// The same URL answered 200 in under 0.2s from a Mac at the same time. A
/// typo'd host is -1003, not a timeout (measured with no proxy, as on a hosted
/// runner — through a local proxy it can surface as -1200 instead), so this
/// does not reopen that hole. A runner that lost its network may report -1009
/// or -1003, never excused, or — if packets are dropped silently — time out on
/// every host at once. So timeouts are excused only while at most
/// `maxExcusedTimeouts` recipes in the sweep hit one, and past that none are.
///
/// A pattern that stopped matching is excused only while Mozilla has an
/// emergency shutoff on the recipe's own AUS product and channel
/// (`balrogShutoff`). AUS then answers every anchor with an empty `<updates>`,
/// which the fixed-anchor recipes read as a miss. On 2026-09-24 a Firefox
/// `nightly` shutoff ("Bug 2075059: crashes") failed `test` on every PR, as a
/// 13-hour one had on 2026-09-16 (PR #695).
/// Mozilla also pauses a track with an ordinary rule instead of a shutoff: on
/// 2026-11-10 rule 18119 ("Bug 2091237 - Pause Darwin Nightly updates: build
/// 20261109214446 fails to launch", priority 1000, `nightly`, `Darwin`) mapped
/// to `No-Update`. The shutoff list was empty, Windows Nightly still got the
/// build, and `test` failed on every PR. So `balrogShutoff` is also true when
/// the highest-priority rule that can match the recipe's own request is such a
/// pause (`balrogPausesUpdates`).
///
/// A `vendorErrorEnvelope` is excused: the body matched the recipe's own
/// `transientBodyPattern`, the vendor's error written down per recipe, so it is
/// not a guess about what a pattern miss means. On 2026-10-15
/// builder.blender.org's JSON listing answered 200 with a PHP fatal and failed
/// `test` on every PR.
///
/// Other 4xx responses need separate tracked issue evidence in CI. Other
/// pattern misses and every other transport error are never
/// excused. Neither is `installURLTransient`: `lastGoodAt` proves the
/// version resolved, not the installer.
func excusesVendorOutage(
    _ failure: ProbeFailure?, lastGoodAt: Date?, timedOutInSweep: Int,
    balrogShutoff: Bool = false, now: Date = Date()
) -> Bool {
    let transient: Bool
    switch failure {
    case .httpStatus(let code)?: transient = VendorProbeSource.isTransientStatus(code)
    case let f? where isTimeout(f): transient = timedOutInSweep <= maxExcusedTimeouts
    case .versionPatternNoMatch?: transient = balrogShutoff
    case .vendorErrorEnvelope?: transient = true
    default: transient = false
    }
    guard transient, let lastGoodAt else { return false }
    return now.timeIntervalSince(lastGoodAt) < 5 * 24 * 60 * 60
}

/// More timeouts than this in one sweep reads as the runner's network, not a
/// vendor's. The 2026-09-24 case was two: one host, two channels.
let maxExcusedTimeouts = 3

func isTimeout(_ failure: ProbeFailure?) -> Bool {
    guard case .transport(let code, _)? = failure else { return false }
    return code == URLError.timedOut.rawValue
}

/// The product and channel of an AUS update request, which is what a Balrog
/// emergency shutoff names. Only `aus5.mozilla.org`: that is the Balrog
/// instance `aus-api.mozilla.org` reports on. Path shape:
/// `/update/6/<product>/<version>/<buildID>/<target>/<locale>/<channel>/…`.
struct BalrogTrack: Hashable {
    let product: String
    let channel: String

    init(product: String, channel: String) {
        self.product = product
        self.channel = channel
    }

    init?(updateURL url: URL) {
        let parts = url.pathComponents
        guard url.host == "aus5.mozilla.org", parts.count > 8, parts[1] == "update" else { return nil }
        self.init(product: parts[3], channel: parts[8])
    }
}

/// The active shutoffs, or nil if the list could not be read — which excuses
/// nothing.
func fetchBalrogShutoffs() async -> Set<BalrogTrack>? {
    // Past our own cache: a lifted shutoff still listed would excuse a real break.
    // (Mozilla sends `max-age=90`, so its CDN copy is at most that stale.)
    var request = URLRequest(url: URL(string: "https://aus-api.mozilla.org/api/v1/emergency_shutoff")!)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return parseBalrogShutoffs(data)
}

func parseBalrogShutoffs(_ data: Data) -> Set<BalrogTrack>? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rows = json["shutoffs"] as? [[String: Any]]
    else { return nil }
    return Set(rows.compactMap { row in
        guard let product = row["product"] as? String, let channel = row["channel"] as? String
        else { return nil }
        return BalrogTrack(product: product, channel: channel)
    })
}

/// One AUS update request, as Balrog's rules see it. Only `aus5.mozilla.org`.
/// Path shape: `/update/6/<product>/<version>/<buildID>/<buildTarget>/<locale>/
/// <channel>/<osVersion>/…`.
struct BalrogRequest: Equatable {
    let product: String
    let buildTarget: String
    let locale: String
    let channel: String
    let osVersion: String

    init?(updateURL url: URL) {
        let parts = url.pathComponents
        guard url.host == "aus5.mozilla.org", parts.count > 9, parts[1] == "update" else { return nil }
        product = parts[3]
        buildTarget = parts[6]
        locale = parts[7]
        channel = parts[8]
        osVersion = parts[9]
    }
}

/// Whether Balrog's rules hold back every update for `request`: of the rules
/// that can match it, the highest-priority ones all map to `No-Update` and
/// certainly match. nil if `data` is not a rules list, which excuses nothing.
///
/// Fields are matched the way Balrog does: a `*`-suffixed channel is a prefix,
/// `osVersion` matches when one of its comma-separated parts is contained in the
/// request's, and `locale` is a comma-separated list. A rule that sets any other
/// field (version, buildID, distribution, …) is not evaluated: it may match, so
/// it can block a pause below it but never counts as one. A pause with
/// `backgroundRate` under 100 serves its fallback to some requests, so it does
/// not count either.
func balrogPausesUpdates(for request: BalrogRequest, rules data: Data) -> Bool? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rows = json["rules"] as? [[String: Any]]
    else { return nil }
    func text(_ row: [String: Any], _ field: String) -> String? {
        (row[field] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    func list(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    func mayMatch(_ row: [String: Any]) -> Bool {
        guard text(row, "product") == request.product else { return false }
        if let channel = text(row, "channel") {
            let matches = channel.hasSuffix("*")
                ? request.channel.hasPrefix(String(channel.dropLast()))
                : request.channel == channel
            guard matches else { return false }
        }
        if let os = text(row, "osVersion"), !list(os).contains(where: { request.osVersion.contains($0) }) {
            return false
        }
        if let target = text(row, "buildTarget"), target != request.buildTarget { return false }
        if let locales = text(row, "locale"), !list(locales).contains(request.locale) { return false }
        return true
    }
    let unevaluated = ["version", "buildID", "distribution", "distVersion", "headerArchitecture",
                       "instructionSet", "jaws", "memory", "mig64"]
    func isPause(_ row: [String: Any]) -> Bool {
        text(row, "mapping") == "No-Update"
            && (row["backgroundRate"] as? Int) == 100
            && unevaluated.allSatisfy { row[$0] == nil || row[$0] is NSNull }
    }
    let candidates = rows.filter(mayMatch)
    guard let top = candidates.compactMap({ $0["priority"] as? Int }).max() else { return false }
    let first = candidates.filter { ($0["priority"] as? Int) == top }
    return first.allSatisfy(isPause)
}

/// Balrog's rules for one product, or nil if they could not be read — which
/// excuses nothing.
func fetchBalrogRules(product: String) async -> Data? {
    var components = URLComponents(string: "https://aus-api.mozilla.org/api/v1/rules")!
    components.queryItems = [URLQueryItem(name: "product", value: product)]
    var request = URLRequest(url: components.url!)
    // Past our own cache, as for the shutoffs: a lifted pause must not excuse a break.
    request.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return data
}

/// `lastGoodAt` per recipe ID from the committed `verify/baseline.json`.
private func committedLastGoodDates() -> [String: Date] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // DuoUpdaterCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // DuoUpdaterCore
        .deletingLastPathComponent()   // repo root
        .appendingPathComponent("verify/baseline.json")
    guard let data = try? Data(contentsOf: url),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let entries = json["entries"] as? [String: [String: Any]]
    else { return [:] }
    let iso = ISO8601DateFormatter()
    return entries.compactMapValues { ($0["lastGoodAt"] as? String).flatMap(iso.date(from:)) }
}

// #2632. Both architecture variants read this feed. Report the known
// failure only after the normal retry. The scheduled verifier is independent.
private func temporarilyKnownJanNightly403(
    _ outcome: ProbeOutcome, inActions: Bool, now: Date = Date()
) -> Bool {
    let start = Date(timeIntervalSince1970: 1_798_093_200) // 2026-12-24 06:20 UTC
    guard inActions, (0..<(7 * 86400.0)).contains(now.timeIntervalSince(start)),
          outcome.failure == .httpStatus(403),
          let recipe = jan_ai_app.set.probes.first(where: { $0.recipeID == outcome.recipeID })
    else { return false }
    return recipe.bundleID == "jan-nightly.ai.app" && recipe.channel == .nightly
        && recipe.url.absoluteString == "https://delta.jan.ai/nightly/latest.json"
}

@Test func janNightly403WindowIsLimitedToTheFeedAndSevenDays() throws {
    let start = try #require(ISO8601DateFormatter().date(from: "2026-12-24T06:20:00Z"))
    let end = try #require(ISO8601DateFormatter().date(from: "2026-12-31T06:20:00Z"))
    func matches(_ id: String, _ failure: ProbeFailure, at time: Date, ci: Bool = true) -> Bool {
        let outcome = ProbeOutcome(recipeID: id, bundleID: "jan-nightly.ai.app", channel: .nightly,
                                   remote: nil, failure: failure)
        return temporarilyKnownJanNightly403(outcome, inActions: ci, now: time)
    }
    for arch in ["arm64", "x86_64"] {
        let id = "vendor:jan-nightly.ai.app:nightly:\(arch)"
        #expect(!matches(id, .httpStatus(403), at: start.addingTimeInterval(-1)))
        #expect(matches(id, .httpStatus(403), at: start))
        #expect(matches(id, .httpStatus(403), at: end.addingTimeInterval(-1)))
        #expect(!matches(id, .httpStatus(403), at: end))
        #expect(!matches(id, .httpStatus(403), at: start, ci: false))
        #expect(!matches(id, .httpStatus(404), at: start))
        #expect(!matches(id, .versionPatternNoMatch(sampleBytes: 1), at: start))
    }
    #expect(!matches("vendor:jan.ai.app:stable", .httpStatus(403), at: start))
    #expect(!matches("vendor:other.app:nightly:arm64", .httpStatus(403), at: start))
}

@Test func trackedVendorReportMatchesOnlyTheUnchangedFailingVariant() throws {
    let recipe = jan_ai_app.set
    let id = try #require(recipe.probes.first { $0.variant == "arm64" }?.recipeID)
    let sibling = try #require(recipe.probes.first { $0.variant == "x86_64" }?.recipeID)
    let now = Date(timeIntervalSince1970: 1_000_000)
    let entry = #"{"issue":12,"status":403,"lastGood":1000000}"#
    let text = #"{"reports":{"\#(id)":\#(entry)},"changedFamilies":["other"]}"#
    let reports = try #require(TrackedVendorOutages.read(text))
    #expect(reports.issue(for: id, failure: .httpStatus(403), now: now) == 12)
    #expect(reports.issue(for: sibling, failure: .httpStatus(403), now: now) == nil)
    #expect(reports.issue(for: id, failure: .httpStatus(404), now: now) == nil)
    #expect(reports.issue(for: id, failure: nil, now: now) == nil)
    #expect(reports.issue(for: id, failure: .versionPatternNoMatch(sampleBytes: 1), now: now) == nil)
    #expect(reports.issue(for: id, failure: .httpStatus(403), now: now.addingTimeInterval(432000)) == nil)
    #expect(reports.issue(for: id, failure: .httpStatus(403), now: now.addingTimeInterval(-1)) == nil)
    let changed = TrackedVendorOutages(reports: reports.reports, changedFamilies: [recipe.family])
    #expect(changed.issue(for: id, failure: .httpStatus(403), now: now) == nil)
    #expect(TrackedVendorOutages.read("malformed") == nil)
}

@Test func vendorOutageIsExcusedOnlyForARecipeThatRecentlyWorked() {
    let now = Date()
    let fresh = now.addingTimeInterval(-3_600)
    let stale = now.addingTimeInterval(-6 * 24 * 60 * 60)
    #expect(excusesVendorOutage(.httpStatus(503), lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(excusesVendorOutage(.httpStatus(429), lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(!excusesVendorOutage(.httpStatus(503), lastGoodAt: nil, timedOutInSweep: 0, now: now),
            "a recipe the nightly never resolved has not shown it works")
    #expect(!excusesVendorOutage(.httpStatus(503), lastGoodAt: stale, timedOutInSweep: 0, now: now),
            "past the infra window the nightly calls it gone")
    #expect(!excusesVendorOutage(.httpStatus(404), lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(!excusesVendorOutage(.versionPatternNoMatch(sampleBytes: 10), lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(!excusesVendorOutage(.transport(urlErrorCode: -1003, "host not found"), lastGoodAt: fresh, timedOutInSweep: 0, now: now),
            "a typo'd host is not a timeout")
    // A timeout on a feed that recently worked is the vendor's route, not the recipe.
    let timeout = ProbeFailure.transport(urlErrorCode: -1001, "The request timed out.")
    #expect(excusesVendorOutage(timeout, lastGoodAt: fresh, timedOutInSweep: 2, now: now))
    #expect(!excusesVendorOutage(timeout, lastGoodAt: nil, timedOutInSweep: 1, now: now),
            "a recipe the nightly never resolved has not shown it works")
    #expect(!excusesVendorOutage(timeout, lastGoodAt: stale, timedOutInSweep: 1, now: now),
            "past the infra window the nightly calls it gone")
    #expect(!excusesVendorOutage(timeout, lastGoodAt: fresh, timedOutInSweep: maxExcusedTimeouts + 1, now: now),
            "the runner's network timing out everywhere must not pass the sweep")
    #expect(!excusesVendorOutage(.transport(urlErrorCode: -1009, "offline"), lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(!excusesVendorOutage(nil, lastGoodAt: fresh, timedOutInSweep: 0, now: now),
            "no failure means a detection-only fallback, which this does not cover")

    // A pattern miss is excused only under a Mozilla shutoff, and still needs the anchor.
    let miss = ProbeFailure.versionPatternNoMatch(sampleBytes: 42)
    #expect(excusesVendorOutage(miss, lastGoodAt: fresh, timedOutInSweep: 0, balrogShutoff: true, now: now))
    #expect(!excusesVendorOutage(miss, lastGoodAt: nil, timedOutInSweep: 0, balrogShutoff: true, now: now),
            "a recipe the nightly never resolved has not shown it works")
    #expect(!excusesVendorOutage(miss, lastGoodAt: stale, timedOutInSweep: 0, balrogShutoff: true, now: now))
    #expect(!excusesVendorOutage(.httpStatus(404), lastGoodAt: fresh, timedOutInSweep: 0, balrogShutoff: true, now: now),
            "a shutoff answers 200 with an empty body, not a 4xx")

    // A body the recipe declares as the vendor's own error envelope, with the anchor.
    let envelope = ProbeFailure.vendorErrorEnvelope(sampleBytes: 590)
    #expect(excusesVendorOutage(envelope, lastGoodAt: fresh, timedOutInSweep: 0, now: now))
    #expect(!excusesVendorOutage(envelope, lastGoodAt: nil, timedOutInSweep: 0, now: now),
            "a recipe the nightly never resolved has not shown it works")
    #expect(!excusesVendorOutage(envelope, lastGoodAt: stale, timedOutInSweep: 0, now: now))

    // The anchor has to be readable, or the excuse is dead code that fails closed.
    // Only `vendor:` keys: the sweep looks up `ProbeOutcome.recipeID`, and the
    // changelog/github/appstore rows (205 of 366 anchors on 2026-09-17) would keep
    // a whole-file count green with no vendor anchor left. 161 on that day.
    #expect(committedLastGoodDates().keys.filter { $0.hasPrefix("vendor:") }.count > 100)
}

/// `ChannelProofRegistry.proofs` must cover every non-stable install recipe, and
/// must not carry entries for recipes that no longer exist.
///
/// Offline and instant, unlike the live sweep above — this is the half that has to
/// fail in a PR, so someone adding a channel recipe is forced to say how they know
/// it isn't crossing trains rather than discovering it from a nightly warning.
@Test func channelProofsCoverEveryChannelRecipe() {
    let needed = Set(ChannelProofRegistry.channelRecipesWithInstall)
    let have = Set(ChannelProofRegistry.proofs.keys)
    let unproven = needed.subtracting(have).map(\.description).sorted()
    let orphaned = have.subtracting(needed).map(\.description).sorted()
    #expect(unproven.isEmpty, "channel recipes with an install spec but no ChannelProof: \(unproven)")
    #expect(orphaned.isEmpty, "ChannelProof entries for recipes that no longer carry a channel install spec: \(orphaned)")
    // A duplicate (bundleID, channel) used to mean an unreachable recipe, because
    // `latestVersion` took the FIRST match for the app's channel. It now probes
    // every match and answers with the highest (`VendorProbeSource.best`), so a
    // duplicate is legal — but only when it is deliberate. The `variant` is that
    // declaration: it also splits the two recipes' `recipeID`s, without which they
    // would share one verify baseline entry and one issue history.
    let grouped = Dictionary(grouping: VendorProbeRegistry.recipes) {
        ChannelProofKey($0.bundleID, $0.channel)
    }
    for (key, group) in grouped where group.count > 1 {
        #expect(
            group.allSatisfy { $0.variant != nil },
            "\(key.description) has \(group.count) recipes; each needs a `variant`, else it is an accidental duplicate that doubles the requests and shares a baseline key")
        #expect(
            Set(group.map(\.recipeID)).count == group.count,
            "\(key.description) has recipes with the same variant")
        // `best(of:)` ranks one string per outcome, and `versionIsBuild` decides
        // whether that string is a build or a marketing version. Mixing the two
        // within a channel would compare e.g. 26053122 against 16.109.3 — the
        // phantom-update bug `versionIsBuild` exists to prevent.
        #expect(
            Set(group.map(\.versionIsBuild)).count == 1,
            "\(key.description) mixes versionIsBuild across endpoints that get compared")
    }
}

// MARK: - the `.recipeAnchor` surface (issue #81)

/// Adding a field to `VendorProbeRecipe` must be a decision, not an omission.
///
/// `channelAnchorSurface` is derived by reflection, so a new field joins the
/// surface by construction — the opposite of the hand-written list it replaced,
/// which silently stopped covering `entryStartPattern` the day that field
/// landed. What reflection cannot decide is whether the new field belongs in
/// `nonAnchorFields` instead. This count is what forces that question: it fails
/// on the next field added, and the fix is one line either way — bump the number
/// (the field is part of what the recipe reads) or add the label to
/// `nonAnchorFields` (it only labels the recipe).
@Test func channelAnchorSurfaceCoversEveryRecipeField() {
    let recipe = VendorProbeRegistry.recipes[0]
    let labels = Mirror(reflecting: recipe).children.compactMap(\.label)
    // 28 since `headBuildPattern` (2026-09-25). IN: it is a pattern the recipe
    // reads out of the entry, and the id it captures (a commit) names no channel.
    //
    // 27 since `minimumSystemVersionPattern` / `maximumSystemVersionPattern`
    // (2026-09-15, #634). Both stay IN: each is a regex the recipe READS out of
    // the body, exactly like `displayVersionPattern`, and the text it holds
    // names an OS key, not a channel token. (Little Snitch's two carry the
    // lifecycle word — `final` / `nightly` — as an entry anchor, the same way
    // its `versionPattern` does; an anchor naming that is proving where the
    // recipe reads from, which is the point, not a tautology.)
    //
    // 25 since `buildLineage` (2026-09-11). It stays IN: it names a document and a
    // pattern the recipe READS, which is what this surface is, and neither carries
    // a channel token for an anchor to be tautological about.
    //
    // 24 since `trackClosedPattern` (2026-09-04). It stays IN, and unlike its
    // sibling `transientBodyPattern` it is not channel-neutral: only the beta
    // recipe carries one, and the string it holds names a beta-specific key
    // (`lastest_beta_number`). That makes it a field a proof could legitimately
    // name — it is part of what the recipe reads — without being tautological
    // the way `channel` is. Useful or not as an anchor, the rule for
    // `nonAnchorFields` is tautology, and this is not one.
    //
    // 23 since `transientBodyPattern` (2026-09-01), which stays IN for the same
    // reason `buildNamespace` did (22, 2026-08-30): `nonAnchorFields` is for
    // fields that would make a channel anchor tautological — a `.beta` recipe
    // carries the literal "beta" in `channel` — and neither `bundle`/`vendor` nor
    // the shape of a vendor's error envelope is a channel token. The envelope
    // pattern is channel-NEUTRAL (CapCut's two tracks share one string, as they
    // share one `url`), so anchoring a proof to it would prove nothing — but that
    // is a bad proof, not a tautological one, and a proof must name the fields it
    // relies on anyway (#110). Useless as an anchor, harmless in the surface,
    // same as every other Bool here.
    //
    // 29 since `selectsHighestPublishedBuild` (2026-11-03). It stays IN: a Bool
    // that names no channel token — same class as `selectHighest` beside it, and
    // useless-not-tautological as an anchor.
    #expect(labels.count == 29,
            "VendorProbeRecipe gained or lost a field (now \(labels.count): \(labels.sorted())) — decide whether it belongs in the .recipeAnchor surface or in nonAnchorFields, then update this count")
    // A renamed field would turn its exclusion into a silent no-op, quietly
    // widening the surface instead of narrowing it. Same class of bug, other
    // direction.
    for excluded in VendorProbeRecipe.nonAnchorFields {
        #expect(labels.contains(excluded),
                "nonAnchorFields names '\(excluded)', which is not a field of VendorProbeRecipe any more")
    }
}

/// The concrete gap #81 was filed for: an anchor living in `entryStartPattern`.
///
/// Still a live property after #110 made anchors name their fields, and this is
/// the test that says so: the fields a proof may name are DERIVED, so any field
/// the recipe reads can be named — including the one the old hand-written
/// surface never learned about. What changed is that naming it is now required
/// rather than implied, which is why the proof is built here instead of read out
/// of the registry (the registered WeChat RC proof names `versionPattern` and
/// `install`, and correctly refuses a recipe anchored only in a third field).
/// The negative case shows the guard has not simply gone quiet instead.
@Test func theAnchorSurfaceSeesEntryStartPattern() {
    func wechatRC(versionPattern: String, entryStartPattern: String?) -> VendorProbeRecipe {
        VendorProbeRecipe(
            bundleID: "com.tencent.wechatdevtools",
            url: URL(string: "https://devtools.wxqcloud.qq.com.cn/WechatWebDev/nightly/versions/config.json")!,
            mode: .responseBody,
            versionPattern: versionPattern,
            entryStartPattern: entryStartPattern,
            install: VendorInstallSpec(
                urlSource: .bodyPattern(#""url":\s*"(https://[^"]+_darwin_arm64\.pkg)""#),
                kind: .pkg),
            channel: .rc)
    }
    // No `RemoteVersion` here: the artifact proves nothing for this recipe — RC
    // and Stable are served from the same directory with the same filename
    // template, which is why this proof is an anchor and not an `.artifact` match
    // in the first place — so the anchor match IS the whole check.
    func anchorFailure(_ recipe: VendorProbeRecipe) -> String? {
        RecipeSanity.recipeAnchorFailure(
            pattern: #""id":.*"rc""#, fields: ["entryStartPattern"],
            channel: recipe.channel, subject: recipe)
    }

    // Anchored through `entryStartPattern`, and named there: the guard is satisfied.
    let anchoredInEntryPattern = wechatRC(
        versionPattern: #""version":\s*"([0-9]+(?:\.[0-9]+)+)""#,
        entryStartPattern: #"\{"id":\s*"rc""#)
    #expect(anchorFailure(anchoredInEntryPattern) == nil,
            "entryStartPattern must be nameable — a derived field list is the point of #81")

    // …and the guard still fires when the anchor is not in the field that named
    // it, so the line above is the field being reachable, not the guard going quiet.
    //
    // `entryStartPattern` is PRESENT here and merely lost its token, rather than
    // being nil. A nil field's surface is the literal string "nil", which fails to
    // match for a different reason than a real field that drifted — so testing
    // only the nil case would not distinguish "the field is checked" from "the
    // field does not exist", and would pass either way.
    let driftedInEntryPattern = wechatRC(
        versionPattern: #""version":\s*"([0-9]+(?:\.[0-9]+)+)""#,
        entryStartPattern: #"\{"date":""#)
    #expect(anchorFailure(driftedInEntryPattern) != nil,
            "a named field that still exists but lost its channel token must be complained about")

    let absentEntryPattern = wechatRC(
        versionPattern: #""version":\s*"([0-9]+(?:\.[0-9]+)+)""#, entryStartPattern: nil)
    #expect(anchorFailure(absentEntryPattern) != nil,
            "a recipe with its channel anchor removed must still be complained about")
}

/// A `.recipeAnchor` whose PATTERN matches anything is the third way to write a
/// proof that cannot fail, and the one neither `everyRegisteredAnchorNamesRealFields`
/// nor the field-scoping closes.
///
/// Probed against several unrelated strings rather than just `""`. The empty
/// string alone is NOT the total discriminator an earlier version of this claimed:
/// it catches `""`, `a?` and `.*`, but `.+` and `.` match every real surface while
/// failing on `""`, so they would have slipped through while asserting nothing
/// beyond "this field is non-empty". A pattern that matches all of these probes is
/// not distinguishing anything about a channel.
///
/// Covers all THREE registries — the GitHub side has anchors too (this comment
/// said otherwise long after it stopped being true). On the
/// binding side this is the half `everyBindingProofFailsOnItsOwnStableSibling`
/// cannot backstop: TablePlus's stable `feedHTTPHeaders` surface is `""`, so `.+`
/// would pass that test too.
@Test func noRegisteredAnchorMatchesEverything() {
    // Deliberately unlike any real feed URL, header or vendor marker.
    let arbitrary = ["x", "0", "   ", "zzz zzz"]
    func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    // Two ways to assert nothing, and they need different probes — which is the
    // bug an earlier version of this test had, checking only the first:
    //   * matching `""` means matching every surface there is (`.*`, `a?`, `^`);
    //   * matching every arbitrary NON-empty string means the anchor only asserts
    //     "this field is non-empty" (`.+`, `.`), which no channel proof should be.
    func vacuous(_ pattern: String) -> Bool {
        matches(pattern, "") || arbitrary.allSatisfy { matches(pattern, $0) }
    }
    func check(_ label: String, _ map: [ChannelProofKey: ChannelArtifactProof]) {
        for (key, proof) in map {
            guard case .recipeAnchor(let pattern, _) = proof else { continue }
            #expect(!vacuous(pattern),
                    "\(label) \(key): the anchor /\(pattern)/ matches arbitrary unrelated text, so it can never report drift")
        }
    }
    check("vendor", ChannelProofRegistry.proofs)
    check("github", ChannelProofRegistry.githubProofs)
    check("binding", ChannelProofRegistry.bindingProofs)
}

// MARK: - anchors are checked field by field (issue #110)

/// The failure #110 was filed for: one anchored field covering for another.
///
/// WeChat DevTools RC is the live case and the sharpest one — its RC artifact is
/// byte-for-byte shaped like Stable's (same host, same directory, same filename
/// template), so this anchor is the ONLY thing between an RC user and a Stable
/// build. `"id": "rc"` sits in both `versionPattern` and the install
/// `bodyPattern`; matched against the joined surface, either one alone kept the
/// proof green.
///
/// Driven through `crossChannelArtifact` on the REGISTERED proof, so it is the
/// shipping registry entry under test and not a hand-built stand-in. Each half is
/// knocked out in turn: under the old any-field surface both of these passed.
@Test func eachNamedAnchorFieldIsCheckedOnItsOwn() {
    func wechatRC(versionPattern: String, installPattern: String) -> VendorProbeRecipe {
        VendorProbeRecipe(
            bundleID: "com.tencent.wechatdevtools",
            url: URL(string: "https://devtools.wxqcloud.qq.com.cn/WechatWebDev/nightly/versions/config.json")!,
            mode: .responseBody,
            versionPattern: versionPattern,
            install: VendorInstallSpec(urlSource: .bodyPattern(installPattern), kind: .pkg),
            channel: .rc)
    }
    let anchoredVersion = #""id":\s*"rc"[\s\S]*?"version":\s*"([0-9]+(?:\.[0-9]+)+)""#
    let anchoredInstall = #""id":\s*"rc"[\s\S]*?"url":\s*"(https://[^"]+_darwin_arm64\.pkg)""#
    // The same patterns with the channel block dropped — what "someone rewrites
    // that regex" or "the vendor renames the block" actually looks like.
    let driftedVersion = #""version":\s*"([0-9]+(?:\.[0-9]+)+)""#
    let driftedInstall = #""url":\s*"(https://[^"]+_darwin_arm64\.pkg)""#

    let remote = RemoteVersion(
        shortVersion: "1.06.2508260", version: "1.06.2508260",
        downloadURL: URL(string: "https://dldir1.qq.com/WechatWebDev/release/abc123/wechat_devtools_1.06.2508260_darwin_arm64.pkg")!,
        sourceName: "Vendor", requiresManualInstaller: true, vendorInstallerKind: .pkg)

    #expect(
        RecipeSanity.crossChannelArtifact(
            recipe: wechatRC(versionPattern: anchoredVersion, installPattern: anchoredInstall),
            remote: remote) == nil,
        "the recipe as shipped, anchored in both named fields, must pass")

    let installDrifted = RecipeSanity.crossChannelArtifact(
        recipe: wechatRC(versionPattern: anchoredVersion, installPattern: driftedInstall),
        remote: remote)
    #expect(installDrifted != nil,
            "the install spec — the half that PICKS the artifact — lost its channel block, and the version pattern must not cover for it")
    #expect(installDrifted?.contains("install") == true,
            "the finding must name the field that drifted, not just the recipe: \(installDrifted ?? "nil")")

    let versionDrifted = RecipeSanity.crossChannelArtifact(
        recipe: wechatRC(versionPattern: driftedVersion, installPattern: anchoredInstall),
        remote: remote)
    #expect(versionDrifted != nil,
            "the version pattern lost its channel block, and the install spec must not cover for it")
    #expect(versionDrifted?.contains("versionPattern") == true,
            "the finding must name the field that drifted: \(versionDrifted ?? "nil")")
}

/// The two ways a field-scoped anchor could be written so that it can never fail
/// — the outcome worse than having no proof, because it reads as green forever.
///
/// Neither is reachable from the registry today (`everyRegisteredAnchorNamesRealFields`
/// is what holds that line in a PR); this pins the runtime half, for a proof
/// written after that test was read.
@Test func anAnchorThatCannotFailIsItselfAFinding() {
    let recipe = VendorProbeRegistry.recipes.first {
        $0.bundleID == "com.tencent.wechatdevtools" && $0.channel == .rc
    }
    let subject = try! #require(recipe)

    #expect(
        RecipeSanity.recipeAnchorFailure(
            pattern: #""id":.*"rc""#, fields: [],
            channel: .rc, subject: subject) != nil,
        "an anchor naming no field matches vacuously and must be reported")

    #expect(
        RecipeSanity.recipeAnchorFailure(
            pattern: #""id":.*"rc""#, fields: ["versionPatern"],
            channel: .rc, subject: subject) != nil,
        "a typo'd field name has nothing to match against and must be reported, not skipped")

    // A field that exists but only LABELS the recipe is refused for the same
    // reason `nonAnchorFields` exists: `channel` literally contains "rc".
    #expect(
        RecipeSanity.recipeAnchorFailure(
            pattern: #"rc"#, fields: ["channel"],
            channel: .rc, subject: subject) != nil,
        "naming a labelling field must be refused, not answered with a tautology")
}

/// Every registered anchor names at least one field, and every name is a real
/// anchorable field of the recipe or rule it is registered against.
///
/// This is what keeps the field names from being magic strings: a rename, a typo,
/// or an anchor pinned to a labelling field turns the proof into something that
/// cannot fail, and that is exactly the silent-no-op shape this file keeps being
/// bitten by. Covers BOTH registries, so the GitHub side cannot acquire the
/// weaker behaviour by being written later.
@Test func everyRegisteredAnchorNamesRealFields() {
    let recipesByKey = Dictionary(
        VendorProbeRegistry.recipes.map { (ChannelProofKey($0.bundleID, $0.channel), $0) },
        uniquingKeysWith: { a, _ in a })
    for (key, proof) in ChannelProofRegistry.proofs {
        guard case .recipeAnchor(let pattern, let fields) = proof else { continue }
        #expect(!fields.isEmpty, "\(key): the anchor /\(pattern)/ names no field, so it cannot fail")
        guard let recipe = recipesByKey[key] else { continue }
        for label in fields {
            #expect(recipe.channelAnchorSurface(ofField: label) != nil,
                    "\(key): the anchor names '\(label)', which is not an anchorable field of VendorProbeRecipe")
        }
    }

    let rulesByKey = Dictionary(
        GitHubReleaseRegistry.rules.map { (ChannelProofKey($0.bundleID, $0.channel), $0) },
        uniquingKeysWith: { a, _ in a })
    for (key, proof) in ChannelProofRegistry.githubProofs {
        guard case .recipeAnchor(let pattern, let fields) = proof else { continue }
        #expect(!fields.isEmpty, "\(key): the anchor /\(pattern)/ names no field, so it cannot fail")
        #expect(rulesByKey[key] != nil, "\(key) has a .recipeAnchor proof but no rule")
        guard let rule = rulesByKey[key] else { continue }
        for label in fields {
            #expect(rule.channelAnchorSurface(ofField: label) != nil,
                    "\(key): the anchor names '\(label)', which is not an anchorable field of GitHubReleaseRule")
        }
    }
}

/// An anchor that contains quotes must match wherever in the recipe it lives.
///
/// `String(describing:)` renders a string nested inside an optional, an array, an
/// enum payload or another struct through its DEBUG description, which escapes
/// quotes — so `"id":.*"rc"` would silently fail to match the very install spec
/// the old surface reached into with exactly that call. Three of the five
/// registered anchors carry quotes or angle brackets, so the surface has to yield
/// strings verbatim rather than described.
@Test func anchorsWithQuotesMatchNestedFieldsToo() {
    let recipe = VendorProbeRecipe(
        bundleID: "com.example.subject",
        url: URL(string: "https://example.invalid/config.json")!,
        mode: .responseBody,
        versionPattern: #""version":\s*"([0-9.]+)""#,
        install: VendorInstallSpec(
            urlSource: .bodyPattern(#""id":\s*"rc"[\s\S]*?"url":\s*"(https://[^"]+\.pkg)""#),
            kind: .pkg),
        channel: .rc)
    let surface = recipe.channelAnchorSurface
    #expect(surface.contains(#""id":\s*"rc""#),
            "a quoted marker inside the install spec must appear verbatim, not debug-escaped")
    #expect(!surface.contains(#"\""#),
            "no field may reach the surface through a debug description")
}

/// Broadening the surface must not make an anchor vacuously true.
///
/// Deriving is the fix for a guard that silently shrinks; the failure mode it
/// trades into is a guard that silently GROWS until the anchor matches something
/// that says nothing about which channel the recipe reads. `nonAnchorFields`
/// exists to hold that line — a `.beta` recipe literally carries the word "beta"
/// in `channel` — and this asserts the line is where it needs to be for every
/// anchor actually registered: none of them can be satisfied by the labelling
/// fields alone.
@Test func registeredAnchorsAreNotSatisfiedByLabellingFieldsAlone() {
    let byKey = Dictionary(
        VendorProbeRegistry.recipes.map { (ChannelProofKey($0.bundleID, $0.channel), $0) },
        uniquingKeysWith: { a, _ in a })
    for (key, proof) in ChannelProofRegistry.proofs {
        guard case .recipeAnchor(let pattern, _) = proof else { continue }
        guard let recipe = byKey[key] else { continue }
        let labellingOnly = Mirror(reflecting: recipe).children
            .filter { $0.label.map(VendorProbeRecipe.nonAnchorFields.contains) ?? false }
            .map { String(describing: $0.value) }
            .joined(separator: "\n")
        #expect(
            labellingOnly.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil,
            "\(key): the anchor /\(pattern)/ is satisfied by fields that only label the recipe, so it proves nothing about which channel it reads")
    }
}

/// Every registered `.recipeAnchor` still matches its own recipe — offline.
///
/// The live sweep above checks this too, but only where the network answers.
/// This is the half that fails in a PR: an anchor that stopped matching means
/// either the recipe drifted off its channel-dedicated endpoint or the marker
/// was retyped, and both should be caught before a nightly run notices.
@Test func registeredAnchorsMatchTheirRecipes() {
    let byKey = Dictionary(
        VendorProbeRegistry.recipes.map { (ChannelProofKey($0.bundleID, $0.channel), $0) },
        uniquingKeysWith: { a, _ in a })
    for (key, proof) in ChannelProofRegistry.proofs {
        guard case .recipeAnchor(let pattern, let fields) = proof else { continue }
        let recipe = byKey[key]
        #expect(recipe != nil, "\(key) has a .recipeAnchor proof but no recipe")
        guard let recipe else { continue }
        // Per named field, not against the join: a proof that names two fields is
        // asserting the token is in BOTH, and this is where that is checked
        // offline (issue #110).
        for label in fields.sorted() {
            #expect(
                recipe.channelAnchorSurface(ofField: label)?.range(
                    of: pattern, options: [.regularExpression, .caseInsensitive]) != nil,
                "\(key): the recipe's \(label) no longer matches its anchor /\(pattern)/")
        }
    }
}

/// The install half of a vendor probe must stay OFF for a Toolbox-managed copy.
///
/// Android Studio's Canary/Beta are the one case where a Toolbox-managed app is
/// still routed through its `VendorProbeRecipe` (Toolbox's local verdict is flaky
/// there — see `InstalledApp.prefersVendorProbeOverToolbox`). We borrow the probe
/// for the VERSION only: installing must still go through Toolbox, never an
/// in-place bundle swap that would desync Toolbox's state. Same recipe and channel
/// the sweep above resolves, so the only difference is the Toolbox flag — this
/// pins the gate, not the recipe.
///
/// It goes to the wire, so a vendor timeout gets the sweep's policy: one retry,
/// then `excusesVendorOutage`. `latestVersion` threw the -1001 straight out and
/// failed `test` (e.g. CI run 38904509855, 2026-10-16), while the sweep above
/// excused the same recipe's timeouts.
@Test func toolboxManagedCopiesResolveDetectionOnly() async {
    let source = VendorProbeSource()
    var outcomes: [(channel: ReleaseChannel, outcome: ProbeOutcome?)] = []
    for channel in [ReleaseChannel.canary, .beta] {
        let app = InstalledApp(
            name: "Android Studio", bundleID: "com.google.android.studio",
            shortVersion: "0.0.0", buildVersion: "AI-000.0.0",
            path: URL(fileURLWithPath: "/Applications/Android Studio Preview.app"),
            isMASApp: false, isToolboxManaged: true, sparkleFeedURL: nil,
            releaseChannel: channel)
        #expect(app.prefersVendorProbeOverToolbox)  // linchpin for the branch below
        var outcome = await source.probeDiagnostic(for: app)
        if outcome?.remote == nil { outcome = await source.probeDiagnostic(for: app) }
        outcomes.append((channel, outcome))
    }

    let lastGood = committedLastGoodDates()
    let timedOutInSweep = outcomes.filter { isTimeout($0.outcome?.failure) }.count
    for (channel, outcome) in outcomes {
        // Nothing resolved: one finding, and none of the gate checks below, which
        // would pass vacuously on a nil remote.
        guard let remote = outcome?.remote else {
            let why = outcome?.failure.map { "\($0.kind): \($0.detail)" } ?? "no recipe applied"
            let message = "Toolbox-managed \(channel.rawValue) lost its version — \(why)"
            if let lastGoodAt = outcome.flatMap({ lastGood[$0.recipeID] }),
               excusesVendorOutage(outcome?.failure, lastGoodAt: lastGoodAt,
                                   timedOutInSweep: timedOutInSweep) {
                withKnownIssue("vendor outage on a recipe the nightly sweep resolved on \(lastGoodAt) — see excusesVendorOutage") {
                    Issue.record(Comment(rawValue: message))
                }
            } else if !LiveProbe.recordTracked(outcome, message) {
                Issue.record(Comment(rawValue: message))
            }
            continue
        }
        #expect(remote.version != nil, "Toolbox-managed \(channel.rawValue) lost its version")
        #expect(remote.vendorInstallerKind == nil,
                "Toolbox-managed \(channel.rawValue) offered an in-place install")
        #expect(remote.requiresManualInstaller == true)
    }
}

/// A Mac App Store copy must never be answered by a vendor probe — for ANY recipe.
///
/// The store build and the vendor's own download are two different distributions
/// that share a bundle id, and the vendor's runs ahead: on 2026-08-23 the store
/// had WhatsApp 26.32.75 while `web.whatsapp.com` redirected to
/// `WhatsApp-2.26.33.19.dmg`. `MacAppStoreSource` sits first in `SourceStack`, but
/// `UpdateChecker` falls through to the next source on a thrown error as well as
/// on a miss — so a single flaky iTunes lookup (a proxy dropping, a storefront
/// that 404s) is enough to hand the app to this source. That is not hypothetical:
/// it is what pinned WhatsApp's row to 26.33.19, offering an Update button that
/// would have swapped the store copy — `_MASReceipt`, sandbox entitlements and all
/// — for a Developer ID build the store could never update again.
///
/// Derived from the registry rather than a hand-written list: the gate is
/// unconditional, so a new recipe must not be able to opt out of it by omission.
/// Instant and offline — the gate returns before any network work, which is also
/// what makes a regression loud (without it every recipe here goes to the wire).
@Test func appStoreCopiesAreNeverAnsweredByAVendorProbe() async throws {
    let source = VendorProbeSource()
    for recipe in VendorProbeRegistry.recipes {
        let app = InstalledApp(
            name: recipe.bundleID, bundleID: recipe.bundleID,
            shortVersion: "0.0.0", buildVersion: "0",
            path: URL(fileURLWithPath: "/Applications/\(recipe.bundleID).app"),
            isMASApp: true, sparkleFeedURL: nil,
            releaseChannel: recipe.channel)
        let remote = try await source.latestVersion(for: app)
        #expect(
            remote == nil,
            "\(recipe.bundleID) [\(recipe.channel.rawValue)]: vendor probe answered for an App Store copy with \(remote?.displayVersion ?? "?") — the store owns that app's updates")
    }
}

/// Serves one trimmed AweSun version response for the offline plan test below,
/// and fails every other request — so the test cannot reach the network even by
/// accident.
private final class AweSunFeedStub: URLProtocol, @unchecked Sendable {
    static let feed = URL(string: "https://client-webapi.oray.com/softwares/SUNLOGIN_X_MAC_ARM?versiontype=stable")!
    // Trimmed from the live response (2026-09-27). `downloadurl` is on
    // `d-cdn.oray.com` with escaped slashes, exactly as the vendor sends it.
    static let body = #"{"versionid":3359,"softwareid":187,"versionno":"16.6.0.32198","md5":"7EFA27277F4A4CC7A7584CBE000C0F07","downloadurl":"https:\/\/d-cdn.oray.com\/sl\/mac\/AweSun_16.6.0.32198_arm64.dmg","downloadurlmultiple":null,"versiontype":"stable"}"#

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AweSunFeedStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url == Self.feed else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// AweSun's download host (`dw.oray.com`) sits behind an Aliyun WAF that serves
/// the dmg only to requests carrying a `Referer` — otherwise an anti-bot JS
/// challenge page (text/html). The offline half of that proof: the REGISTERED
/// recipe, run through the real probe against a stubbed version response,
/// yields a pkg plan on `dw.oray.com` that carries the `Referer`. That the
/// header is load-bearing is a vendor-side fact only the live test below can
/// show.
@Test func aweSunPkgPlanCarriesWAFHeader() async throws {
    let recipe = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == "com.oray.sunlogin.macclient" && $0.channel == .stable
    })
    let outcome = await VendorProbeSource(recipes: [], session: AweSunFeedStub.session())
        .probeDiagnostic(recipe)
    #expect(outcome.failure == nil)
    let remote = try #require(outcome.remote)
    #expect(remote.shortVersion == "16.6.0.32198")
    #expect(remote.vendorInstallerKind == .pkg)
    #expect(remote.requiresManualInstaller == true)             // → system installer
    // Re-hosted on the WAF'd host, whatever host the feed's own field names.
    #expect(remote.downloadURL?.absoluteString
            == "https://dw.oray.com/sl/mac/AweSun_16.6.0.32198_arm64.dmg")
    #expect(remote.downloadHeaders["Referer"] != nil)           // WAF header present
}

/// The live half: the `Referer` is load-bearing — the SAME range request serves
/// `application/octet-stream` with it and `text/html` without it. Uses a 1-byte
/// range so it never pulls the ~99 MB dmg.
///
/// Don't spot-check this with plain curl: the WAF lets curl's default UA through
/// without a `Referer` (206 octet-stream), while `DuoUpdater/0.1` and this test's
/// CFNetwork UA get 302 → text/html without it (measured 2026-09-27).
///
/// A transport failure on the download host is reported as a known issue, not a
/// failure. This runs in `test`, the check every PR needs, and on 2026-09-26
/// (run 36248446607) the hosted runner could not resolve `dw.oray.com` at all
/// (-1003, "Resolved 0 endpoints in 5028ms") while the version endpoint on
/// `client-webapi.oray.com` answered. A typo'd host would also be -1003, which
/// is why the host is pinned offline in `aweSunPkgPlanCarriesWAFHeader` rather
/// than left to this test.
@Test func aweSunPkgPlanCarriesLoadBearingWAFHeader() async throws {
    let source = VendorProbeSource()
    let app = InstalledApp(
        name: "AweSun", bundleID: "com.oray.sunlogin.macclient",
        shortVersion: "0.0.0", buildVersion: "0",
        path: URL(fileURLWithPath: "/Applications/AweSun.app"),
        isMASApp: false, sparkleFeedURL: nil)

    guard let remote = await LiveProbe.remote(app, source: source, "AweSun") else { return }
    #expect(remote.vendorInstallerKind == .pkg)
    #expect(remote.requiresManualInstaller == true)             // → system installer
    #expect(remote.downloadURL?.pathExtension.lowercased() == "dmg")
    #expect(remote.downloadHeaders["Referer"] != nil)           // WAF header present
    guard let url = remote.downloadURL else { return }

    func contentType(withReferer: Bool) async throws -> String? {
        var req = URLRequest(url: url)
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        if withReferer, let ref = remote.downloadHeaders["Referer"] {
            req.setValue(ref, forHTTPHeaderField: "Referer")
        }
        let (_, resp) = try await URLSession.shared.data(for: req)
        return (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
    }

    let withHeader: String?
    let without: String?
    do {
        withHeader = try await contentType(withReferer: true)
        without = try await contentType(withReferer: false)
    } catch let error as URLError where [
        .cannotFindHost, .dnsLookupFailed, .timedOut, .cannotConnectToHost,
        .networkConnectionLost, .notConnectedToInternet,
    ].contains(error.code) {
        withKnownIssue("\(url.host ?? "download host") unreachable from this runner — not evidence about the recipe") {
            Issue.record(error)
        }
        return
    }
    #expect(withHeader?.contains("application/octet-stream") == true)  // real dmg
    #expect(without?.contains("text/html") == true)                    // WAF challenge
}

/// Outlook's Office AutoUpdate manifest publishes three `.pkg` URLs per entry and
/// only one of them is installable: `FullUpdaterLocation` (the 1.29GB standalone
/// package), never the `_Delta.pkg` / `_BinaryDelta.pkg` patches, whose
/// `InstallationCheck()` tests nothing but the min OS — run one against a
/// mismatched baseline and it lays down a partial Outlook without complaint.
///
/// The other half is the version-scheme trap: `Update Version` is the BUILD
/// (16.109.26053122; the pkg's own Distribution declares marketing 16.109.3), so
/// this pins the resolved pkg to the build the SAME probe reported. A live check,
/// because the failure it guards against is a vendor-side edit — Microsoft
/// dropping the `Update Version Location` key is what killed one-click in the
/// first place, and no fixture would have noticed.
@Test func microsoftOutlookInstallURLMatchesProbedBuild() async throws {
    let source = VendorProbeSource()
    let app = InstalledApp(
        name: "Microsoft Outlook", bundleID: "com.microsoft.Outlook",
        shortVersion: "0.0.0", buildVersion: "0",
        path: URL(fileURLWithPath: "/Applications/Microsoft Outlook.app"),
        isMASApp: false, sparkleFeedURL: nil)

    guard let remote = await LiveProbe.remote(app, source: source, "Outlook") else { return }
    #expect(remote.vendorInstallerKind == .pkg)
    #expect(remote.requiresManualInstaller == true)   // → system installer
    // versionIsBuild routes the build into `version` and leaves `shortVersion` nil.
    let build = try #require(remote.version)
    #expect(remote.shortVersion == nil)
    let url = try #require(remote.downloadURL?.absoluteString)
    #expect(url.hasSuffix("/Microsoft_Outlook_\(build)_Updater.pkg"))
    #expect(!url.contains("Delta"))
}

/// Postman ships a zip we swap in place, even though it self-updates via Squirrel:
/// the build comes from Postman's own CDN (`dl.pstmn.io`, no WAF) and the bundle
/// inside is signed by the SAME Team as the installed app, so the install can't
/// cross channels or downgrade. Confirms the resolved plan and that the CDN
/// actually serves ZIP bytes at the versioned URL, without pulling the archive.
@Test func postmanZipPlanResolvesOfficialBuild() async throws {
    let source = VendorProbeSource()
    let app = InstalledApp(
        name: "Postman", bundleID: "com.postmanlabs.mac",
        shortVersion: "0.0.0", buildVersion: "0",
        path: URL(fileURLWithPath: "/Applications/Postman.app"),
        isMASApp: false, sparkleFeedURL: nil)

    guard let remote = await LiveProbe.remote(app, source: source, "Postman") else { return }
    let url = try #require(remote.downloadURL)
    let version = try #require(remote.shortVersion)
    #expect(remote.vendorInstallerKind == .zip)
    #expect(remote.requiresManualInstaller == false)            // → in-place swap
    #expect(remote.downloadHeaders.isEmpty)                     // no WAF, no headers
    #expect(url.host == "dl.pstmn.io")
    #expect(url.absoluteString.contains(version))               // versioned URL
    #expect(url.absoluteString.hasSuffix("osx_arm64"))

    var req = URLRequest(url: url)
    req.setValue("bytes=0-3", forHTTPHeaderField: "Range")
    do {
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        defer { bytes.task.cancel() }
        let http = try #require(response as? HTTPURLResponse)
        try #require(http.statusCode == 200 || http.statusCode == 206)
        // The CDN can omit Content-Disposition and ignore Range. Check the
        // archive signature and cancel the transfer after reading four bytes.
        var prefix: [UInt8] = []
        for try await byte in bytes.prefix(4) {
            prefix.append(byte)
        }
        #expect(prefix == [0x50, 0x4B, 0x03, 0x04])
    } catch let error as URLError where error.code == .timedOut {
        withKnownIssue("Postman CDN timed out after the install plan was validated") {
            Issue.record(error)
        }
    }
}

/// The real proof: take whichever enabled app is actually installed (ChatWise
/// preferred — it ships a SHA-512), download the official build, verify checksum,
/// unpack, and run the SAME code-signature + Team ID gate the installer uses —
/// then stop. No swap, nothing replaced.
@Test func vendorDownloadPassesSignatureGate() async throws {
    // `@Sendable`, because the gate below runs inside a detached task so it can be
    // abandoned on timeout — see `firstToFinish`.
    @Sendable func log(_ s: String) {
        FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    }

    // Off unless asked for, because this is the only test in the suite that pulls
    // real vendor builds — 112 MB (ChatWise) + 48 MB (VLC) + 66 MB (Cua Driver)
    // on the author's Mac, measured 2026-09-16 from this test's own `· downloaded`
    // lines, every `make test`. That is metered bandwidth being spent to re-prove
    // something a hosted runner can prove for free, so the runner is where it
    // belongs; ci.yml sets the variable.
    //
    // An opt-out flag is normally the exact shape of thing this repository refuses
    // — a free pass that goes on being honoured after the reason for it is gone.
    // What makes this one answerable is that BOTH ways of losing the coverage are
    // loud: CI without the flag is an issue, and the flag with nothing to run is
    // an issue. There is no configuration in which this test quietly does nothing.
    // The intended end state — CI sets this and nobody runs it by hand — is where
    // this now is. It was not for a while: with the flag on, a hosted runner
    // printed `· resolving version` and then stopped emitting for 46 minutes,
    // which is #351. That is fixed (the gates hop off the cooperative pool) and
    // #351 is closed; ci.yml has set the variable since e51d3ece and the `test`
    // check is required on main, so every PR runs this over real bytes — the only
    // place a downloaded artifact meets sha512, extraction, the code signature
    // and the Team ID match.
    //
    // Running it BY HAND is still worth it for one reason: the runner has four
    // GUI apps, and the dmg row is the only one that names any of them (two —
    // Firefox and Chrome). The zip and tarGz rows are covered here or nowhere
    // — see the list below.
    guard ProcessInfo.processInfo.environment["DUO_DOWNLOAD_GATE"] == "1" else {
        log("""
            ⚠️ signature-gate download SKIPPED — it fetches real vendor builds (~226 MB
               on this machine: ChatWise, VLC and Cua Driver). CI runs it on every PR,
               but only reaches the dmg row; run it here with `DUO_DOWNLOAD_GATE=1 make
               test` to cover the zip and tarGz candidates a hosted runner does not have.
            """)
        return
    }

    let installed = AppScanner(testflight: TestFlightInventory(macRows: [])).scan()
    // One candidate per archive path, first installed one wins. The zip list
    // carries the checksum branch (only two recipes in the whole registry publish
    // a sha512, and the other is 237.8 MB); the dmg list exercises hdiutil mount,
    // http→https and ascending last-match. The big ones are deliberately absent —
    // OrbStack ~404 MB, Claude ~283 MB, same code paths.
    //
    // Firefox and Chrome are on the list because they are what a GitHub-hosted
    // runner actually has. Without them this test found nothing on CI and said so
    // in a `log` line nobody reads — the same silent-hole shape as #339, on the
    // gate that decides whether a downloaded bundle may replace an installed app.
    //
    // The `tarGz` row cannot be given that property, and the reason is worth
    // stating rather than leaving as a surprise: the runner image ships exactly
    // four GUI apps — Safari, Chrome, Edge and Firefox (release notes for
    // `xcode-27-arm64/20260907.0173`, the image ci.yml's `xcode-27` label resolves
    // to) — and not one of the four carries a `.tarGz` install spec in any
    // registry.
    // So on CI this row prints the same "not covered by this run" line the `zip`
    // row already prints there, and the coverage is real only on a machine that
    // has one of these installed. That is not the silent hole #339 was about: the
    // path IS exercised, on the author's Mac, every time the flag is set by hand.
    //
    // Cua Driver leads the row because it is the only candidate that reaches the
    // second half of the tar path. `ArchiveExtractor.firstApp` recurses exactly
    // one directory down, and Cua Driver's tarball is the only one that needs it:
    // `cua-driver-rs-<version>-darwin-universal/CuaDriver.app`. Measured
    // 2026-09-16 by listing all three tarballs — Cline (`Cline.app/`) and
    // Conductor (`Conductor.app/`) both put the bundle at the archive root, so
    // they exercise `fromTar` and stop at the top-level scan. They are fallbacks
    // for a machine without Cua Driver, not substitutes for it.
    let candidates: [(kind: String, ids: [String])] = [
        ("zip", ["app.chatwise"]),
        ("dmg", ["org.videolan.vlc", "org.mozilla.firefox", "com.google.Chrome"]),
        ("tarGz", ["com.trycua.driver", "bot.cline.app", "com.conductor.app"]),
    ]
    var apps: [InstalledApp] = []
    for (kind, ids) in candidates {
        guard let app = ids.lazy.compactMap({ id in
            installed.first { $0.bundleID == id }
        }).first else {
            log("· no \(kind) candidate installed here — that path is not covered by this run")
            continue
        }
        apps.append(app)
    }
    guard !apps.isEmpty else {
        Issue.record(Comment(rawValue: """
            DUO_DOWNLOAD_GATE=1 was set and not one candidate app is installed, so this \
            proved nothing. Looked for: \(candidates.flatMap(\.ids).joined(separator: ", ")).
            """))
        return
    }
    for app in apps {
        // Bounded, because this now sits behind a required status check. Measured
        // 2026-09-05 (run 33950064978): the Firefox gate on a hosted runner printed
        // its header and then went silent for 46 minutes, until the run was
        // cancelled — it never reached the `download:` line, so it wedged inside
        // version resolution, before any archive was fetched. The root cause is
        // still unknown, and it does not need to be known for this: a step that can
        // eat the job's whole 60-minute budget in silence is a defect on its own
        // terms. `firstToFinish` gives up WITHOUT waiting for the abandoned
        // operation, which is the only reason a timeout helps here at all — a task
        // group would await the wedged child and the timeout would be decorative.
        let finished = await AppRestarter.firstToFinish(
            timeout: gateBudget, fallback: false,
            onTimeout: { log("⏱ \(app.name): gate exceeded \(gateBudget) — abandoning") }
        ) {
            do {
                try await checkGate(app, log: log)
            } catch {
                Issue.record(Comment(rawValue: "\(app.name) gate threw: \(error)"))
            }
            return true
        }
        if !finished {
            Issue.record(Comment(rawValue: """
                \(app.name): the signature gate did not finish within \(gateBudget). \
                The phase lines above say how far it got.
                """))
        }
    }
}

/// How long one app's gate may take before it is abandoned and reported.
///
/// Five minutes is generous for a ~150 MB download plus a mount and a deep
/// signature verify, and small next to the 60-minute job budget it exists to
/// protect. It is a backstop, not a performance target: the runs that work finish
/// in seconds.
private let gateBudget: Duration = .seconds(300)

/// Resolve one candidate the way its own registry entry is written.
///
/// `LiveProbe.remote` only ever asks `VendorProbeSource`, so handing it a
/// GitHub-ruled app records "no vendor recipe applies to …" — a red test that
/// says nothing about the gate it is named after. Every candidate on the list
/// was a vendor probe until Cua Driver, which is a `GitHubReleaseRule` and is
/// also the only one whose tarball nests its `.app`, so the two halves of this
/// function are not a generality: they are the two sources the list now spans.
///
/// The token is resolved because `SourceStack` passes one in production and
/// this particular rule reads the list endpoint at `per_page=25` — by its own
/// audit the most expensive GitHub rule in the registry — which is not
/// something to spend an anonymous 60/hour budget on.
private func gateRemote(_ app: InstalledApp, log: @Sendable (String) -> Void) async -> RemoteVersion? {
    guard GitHubReleaseRegistry.rules.contains(where: { $0.bundleID == app.bundleID }) else {
        return await LiveProbe.remote(app, "\(app.name) gate")
    }
    let source = GitHubReleasesSource(token: await GitHubToken.resolve())
    do {
        guard let remote = try await source.latestVersion(for: app) else {
            Issue.record(Comment(rawValue: """
                \(app.name): a GitHub rule exists for \(app.bundleID ?? "?") but it \
                resolved no version — the rule's tag or channel gate stopped matching.
                """))
            return nil
        }
        return remote
    } catch where gateFailureIsInfra(error) {
        // GitHub having a bad day is not this repository's regression to go red
        // over — but it IS the one outcome that leaves this row proving nothing,
        // so it goes to `log`, the same stderr stream as the `· resolving version`
        // line above it. On stdout (where the first draft `print`ed it) the
        // transcript just stops after that line, which is what #351 looked like.
        log("   ~ \(app.name) gate: skipped, GitHub fetch failed — \(error)")
        return nil
    } catch {
        let status = (error as? GitHubReleasesSource.GitHubError).map { "\($0.statusCode)" } ?? "an error"
        Issue.record(Comment(rawValue: """
            \(app.name): GitHub answered \(status) for \(app.bundleID ?? "?") — not a \
            transient status, so the rule no longer points at something real: \(error).
            """))
        return nil
    }
}

/// Whether a throw out of `latestVersion` is GitHub's fault rather than the
/// rule's — the same split `ProbeFailure.classification` makes for the vendor
/// probes, which is what the other half of `gateRemote` runs on.
///
/// This exists because `latestVersion` throws rather than returning nil once a
/// rule matches, deliberately: its own comment says a thrown failure must stay
/// distinguishable from "no source for this app". Catching every throw alike
/// puts that nil straight back. A renamed `trycua/cua` 404s on the list
/// endpoint, and the first draft of this catch printed one line and left the run
/// GREEN with the only `.tarGz` coverage in the suite gone — the silent-hole
/// shape the candidate list's own comment cites #339 for.
private func gateFailureIsInfra(_ error: Error) -> Bool {
    // Transport: no response at all, so nothing is said about the rule.
    guard let gh = error as? GitHubReleasesSource.GitHubError else { return true }
    switch gh {
    // The budget-exhausted 403/429 subset. Not routed through
    // `isTransientStatus`: it carries 403 as well as 429, and a 403 that IS the
    // rate limit must not read as "the repo refused us".
    case .rateLimited: return true
    case .badStatus(let code): return VendorProbeSource.isTransientStatus(code)
    }
}

private func checkGate(_ app: InstalledApp, log: @Sendable (String) -> Void) async throws {
    log("\n=== signature-gate check: \(app.name) (\(app.bundleID ?? "?")) ===")

    // Phase lines exist so a timeout is diagnostic rather than just a timeout —
    // run 33950064978 hung between this one and the next, which is the only reason
    // the wedge could be located at all.
    log("· resolving version")
    guard let remote = await gateRemote(app, log: log) else { return }
    guard let url = remote.downloadURL, let kind = remote.vendorInstallerKind else {
        Issue.record(Comment(rawValue: "\(app.name): resolved a version but no install plan"))
        return
    }
    log("download: \(url.absoluteString)  [\(kind)]")

    let workDir = FileManager.default.temporaryDirectory
        // `scratchSlug`, not `app.id`: the id is the full bundle PATH, so the work
        // dir came out as `…/T/vendor-gate-test-/Applications/VLC.app` — a directory
        // whose last component ends in `.app`. Unpacking into it produced
        // `VLC.app/VLC.app` and made the extract/move fail intermittently.
        // `scratchSlug` is the filesystem-safe token the real installers use for
        // exactly this.
        //
        // The UUID is what keeps two test runs off each other. `scratchSlug` is a
        // digest of the INSTALLED app's path, so it is byte-identical in every
        // checkout and every process on this machine — and the temp dir is shared
        // across all of them. This repo routinely has several worktrees open at
        // once, so a second `swift test` overlapping the first would enter this
        // function with the same path, wipe the dir out from under the run already
        // in flight, and fail it in whichever way the timing chose: the finished
        // `.partial` no longer there to move (NSCocoaError 4), `ditto` writing into
        // a destination that just vanished, or a half-copied bundle failing the
        // codesign gate (-67023). Reproduced deterministically by running two test
        // bundles ~3s apart; green with the UUID. The real installers name their
        // scratch dir deterministically on purpose — they can, because every
        // install path holds `InstallLock`, a whole-machine mutex this test does
        // not take.
        .appendingPathComponent("vendor-gate-test-\(app.scratchSlug)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: workDir) }

    // Download.
    log("· downloading")
    let downloader = Downloader(destinationDir: workDir) { _ in }
    let file = try await downloader.download(url)
    let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? nil
    log("· downloaded \(bytes.map { "\($0 / 1_048_576) MB" } ?? "?")")

    // Normalize extension by kind (mirror VendorInstaller).
    let ext: String
    switch kind { case .zip: ext = "zip"; case .dmg: ext = "dmg"; case .tarGz: ext = "tar.gz"; case .pkg: ext = "pkg" }
    var archive = file
    if !file.lastPathComponent.lowercased().hasSuffix(ext) {
        archive = workDir.appendingPathComponent("download.\(ext)")
        try FileManager.default.moveItem(at: file, to: archive)
    }

    // Checksum, when published.
    if let expected = remote.expectedSHA512 {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let actual = Data(SHA512.hash(data: data)).base64EncodedString()
        log("sha512 expected: \(expected.prefix(16))…  actual: \(actual.prefix(16))…")
        #expect(actual == expected.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // Unpack + the mandatory gate.
    log("· extracting")
    // Exactly as the installers do it (#351): the extraction is awaited (its
    // tools go through `ChildProcess`, which parks no thread) and the
    // `SecStaticCode…` gates below hop off the cooperative pool. This test
    // reaches `ArchiveExtractor` and `SignatureVerifier` DIRECTLY rather than
    // through an installer, so the fix in `VendorInstaller` does not cover it —
    // and it was this test that wedged three CI runs. A gate test that blocks the
    // pool would still hang while the code it exists to check no longer does,
    // which reads as the fix having failed.
    let newApp = try await ArchiveExtractor.extractApp(from: archive, workDir: workDir)
    log("· verifying signature")
    let installedPath = app.path
    let (installedTeam, downloadedTeam) = try await offCooperativePool {
        try SignatureVerifier.verifyCodeSignature(appAt: newApp)
        return (try SignatureVerifier.teamIdentifier(at: installedPath),
                try SignatureVerifier.teamIdentifier(at: newApp))
    }
    log("Team ID  installed: \(installedTeam ?? "nil")  downloaded: \(downloadedTeam ?? "nil")")
    try await offCooperativePool {
        try SignatureVerifier.verifyTeamIdentifierMatch(
            installedApp: installedPath, downloadedApp: newApp)
    }
    log("✅ gate passed — would swap safely (no swap performed)")

    // Deliberately partial: stops after gate 3 (Team ID), before gate 4 (bundle
    // id) and gates 5/5b/6 (architecture, architecture-downgrade, OS floor) —
    // it calls `SignatureVerifier` directly rather than through
    // `verifyInstallArtifact` (issue #410) so it can log Team ID before/after
    // each step against a REAL, live vendor download, off the cooperative pool
    // exactly like the real installers (#351, noted above). A change to the
    // shared gate ordering downstream of gate 3 will not be caught here, but IS
    // caught by `ArchitectureDowngradeWiringTests` in `ArchitectureGateTests.swift`.
}

/// The shutoff has to be matched against the recipe's real URL, or the excuse
/// never fires: parse what the registry holds, not a hand-copied path.
@Test func balrogShutoffMatchesTheNightlyRecipe() throws {
    let nightly = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == "org.mozilla.nightly" && $0.channel == .nightly
    })
    #expect(BalrogTrack(updateURL: nightly.url) == BalrogTrack(product: "Firefox", channel: "nightly"))
    #expect(BalrogTrack(updateURL: URL(string: "https://example.com/update/6/Firefox/1/2/3/4/nightly/x")!) == nil)

    // The body Balrog served on 2026-09-24.
    let body = Data(#"{"count":1,"shutoffs":[{"channel":"nightly","comment":"Bug 2075059: crashes","data_version":1,"product":"Firefox"}]}"#.utf8)
    #expect(parseBalrogShutoffs(body) == [BalrogTrack(product: "Firefox", channel: "nightly")])
    #expect(parseBalrogShutoffs(Data(#"{"count":0,"shutoffs":[]}"#.utf8)) == [])
    #expect(parseBalrogShutoffs(Data("<html>".utf8)) == nil)
}

/// A pause written as a rule, not a shutoff: matched against the registry's
/// real URLs, so a recipe moved to another OS or channel stops matching.
@Test func balrogPauseRuleMatchesOnlyTheTrackItNames() throws {
    let nightly = try #require(VendorProbeRegistry.recipes.first {
        $0.bundleID == "org.mozilla.nightly" && $0.channel == .nightly
    })
    let request = try #require(BalrogRequest(updateURL: nightly.url))
    #expect(request.channel == "nightly" && request.osVersion.hasPrefix("Darwin"))
    #expect(BalrogRequest(updateURL: URL(string: "https://example.com/update/6/Firefox/1/2/3/4/nightly/x/y")!) == nil)

    func rules(_ extra: String = "") -> Data {
        // Rule 18119 as Balrog served it on 2026-11-10, the nightly release rule
        // under it, and two rules for other platforms.
        let served = [
            #"{"rule_id":18119,"product":"Firefox","channel":"nightly","osVersion":"Darwin","mapping":"No-Update","priority":1000,"backgroundRate":100,"buildID":null,"buildTarget":null,"locale":null,"version":null,"distribution":null,"comment":"Bug 2091237 - Pause Darwin Nightly updates: build 20261109214446 fails to launch"}"#,
            #"{"rule_id":3,"product":"Firefox","channel":"nightly","osVersion":null,"mapping":"Firefox-mozilla-central-nightly-latest","priority":90,"backgroundRate":100}"#,
            #"{"rule_id":17830,"product":"Firefox","channel":"nightly*","osVersion":"Windows_NT 6.1,Windows_NT 6.2","mapping":"Windows-7-8-81-Desupport","priority":175,"backgroundRate":100}"#,
            #"{"rule_id":17825,"product":"Firefox","channel":"nightly*","osVersion":"Darwin 16,Darwin 17,Darwin 18","mapping":"OSX-10.12-10.14-Desupport","priority":180,"backgroundRate":100}"#,
        ]
        return Data(#"{"count":0,"rules":["#.utf8 + Data((served + (extra.isEmpty ? [] : [extra])).joined(separator: ",").utf8) + Data("]}".utf8))
    }
    #expect(balrogPausesUpdates(for: request, rules: rules()) == true)

    // Not this request's track.
    let windows = try #require(BalrogRequest(updateURL: URL(string:
        "https://aus5.mozilla.org/update/6/Firefox/161.0a1/20261001000000/WINNT_x86_64-msvc-x64/en-US/nightly/Windows_NT%2010.0.0.0.22631/default/default/default/update.xml")!))
    #expect(balrogPausesUpdates(for: windows, rules: rules()) == false)
    // The beta and aurora recipes: same host and OS, another channel.
    let others = VendorProbeRegistry.recipes.compactMap { recipe in
        BalrogRequest(updateURL: recipe.url).flatMap { $0.channel == "nightly" ? nil : $0 }
    }
    #expect(others.count >= 2)
    for other in others {
        #expect(balrogPausesUpdates(for: other, rules: rules()) == false, "\(other.channel)")
    }

    // A higher rule that may serve a build wins over the pause.
    #expect(balrogPausesUpdates(for: request, rules: rules(
        #"{"product":"Firefox","channel":"nightly*","mapping":"Firefox-mozilla-central-nightly-latest","priority":1100,"backgroundRate":100,"buildID":"<20261109000000"}"#)) == false)
    // A higher pause scoped by a field not evaluated here is not certain.
    #expect(balrogPausesUpdates(for: request, rules: rules(
        #"{"product":"Firefox","channel":"nightly","mapping":"No-Update","priority":1100,"backgroundRate":100,"version":"<150.0"}"#)) == false)
    // A pause that serves its fallback to some requests is not certain.
    #expect(balrogPausesUpdates(for: request, rules: rules(
        #"{"product":"Firefox","channel":"nightly","mapping":"No-Update","priority":1100,"backgroundRate":50}"#)) == false)
    // A higher rule for another product or locale does not block the pause.
    #expect(balrogPausesUpdates(for: request, rules: rules(
        #"{"product":"Thunderbird","channel":"nightly","mapping":"x","priority":2000,"backgroundRate":100}"#)) == true)
    #expect(balrogPausesUpdates(for: request, rules: rules(
        #"{"product":"Firefox","channel":"nightly","locale":"de,fr","mapping":"x","priority":2000,"backgroundRate":100}"#)) == true)
    // No pause at all.
    let unpaused = Data(#"{"count":1,"rules":[{"product":"Firefox","channel":"nightly","mapping":"Firefox-mozilla-central-nightly-latest","priority":90,"backgroundRate":100}]}"#.utf8)
    #expect(balrogPausesUpdates(for: request, rules: unpaused) == false)
    #expect(balrogPausesUpdates(for: request, rules: Data("<html>".utf8)) == nil)
}
