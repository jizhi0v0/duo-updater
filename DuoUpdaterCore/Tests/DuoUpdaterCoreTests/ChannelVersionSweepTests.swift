import Testing
import Foundation
@testable import DuoUpdaterCore

/// A new rule in `ReleaseChannel.detect()` step 4 is cheap to write and expensive
/// to get wrong: it reads a string every covered app carries, so a rule that is a
/// little too loose reclassifies apps that were being updated fine, and they go
/// quiet rather than fail loudly.
///
/// Hand-written "must stay stable" lists (there is one next door in
/// `ChannelGuardTests`) only cover the shapes somebody thought of. This replays
/// the rule over the versions our recipes ACTUALLY resolved — `verify/baseline.json`,
/// which the nightly `duo verify` sweep rewrites — so the guarded population grows
/// on its own as coverage does.
///
/// If this fails after a sweep updated the baseline, that is the alarm working: a
/// covered app has started shipping a version that classifies differently than its
/// recipe declares. Read the diff before touching this test.
@Test func noCoveredRecipeVersionContradictsItsDeclaredChannel() throws {
    let baseline = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // DuoUpdaterCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // DuoUpdaterCore
        .deletingLastPathComponent()   // repo root
        .appendingPathComponent("verify/baseline.json")

    let data = try Data(contentsOf: baseline)
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let entries = try #require(json?["entries"] as? [String: [String: Any]])
    #expect(entries.count > 200, "baseline shrank unexpectedly — is it still the sweep's output?")

    // Firefox Developer Edition reports `155.0b5`, which step 4's Mozilla
    // `<maj>.<min>b<N>` rule reads as `.beta`. That is not a live defect and not
    // this rule's doing: step 0 resolves Firefox from `application.ini`'s
    // `RemotingName` (`firefox-dev`) and returns before step 4 is reached — see
    // `ReleaseChannel.detect`'s header. Matched against the key's SUBJECT field,
    // not the version, so a version bump doesn't silently re-arm it. Vendor and
    // changelog rows put a bundle id there; GitHub rows put `owner/repo` — an
    // entry here has to be spelled the way its own row spells it.
    //
    // Mullvad Browser Alpha (a Tor Project build) tags its alphas `<maj>.<min>a<N>`
    // — `16.0a13`, and the first alpha of every line is `a1` (13.0a1 … 16.0a1 in
    // mullvad/mullvad-browser's releases) — the same shape as Firefox Nightly's
    // `160.0a1` (product-details.mozilla.org), so no version-only rule can tell
    // them apart and step 4 reads `.nightly`. Not a live defect: the "Alpha" in
    // "Mullvad Browser Alpha.app" decides `.alpha` before step 4 (`detect(name:
    // "Mullvad Browser Alpha", bundleID: "net.mullvad.mullvadbrowseralpha",
    // version: "16.0a13")` == `.alpha`). Its rows are GitHub rows, so the subject
    // is `owner/repo`; that also skips the stable row, whose bare versions never
    // match step 4 anyway.
    let decidedBeforeStep4: Set<String> = [
        "org.mozilla.firefoxdeveloperedition",
        "mullvad/mullvad-browser",
    ]
    // The exemption holds only while the name still decides it; fail here, not
    // silently, if that ever stops being true.
    #expect(ReleaseChannel.detect(
        name: "Mullvad Browser Alpha", bundleID: "net.mullvad.mullvadbrowseralpha",
        keystoneChannel: nil, version: "16.0a13") == .alpha)

    var contradictions: [String] = []
    var checked = 0

    for (key, entry) in entries {
        guard let version = entry["lastGoodVersion"] as? String, !version.isEmpty else { continue }
        // Keys are "<source>:<subject>:<channel>[:<variant>]". Three shapes live
        // in this file and they do NOT agree on what the middle field is:
        //   vendor:com.termius-beta.mac:beta            subject = bundle id
        //   changelog:ai.elementlabs.lmstudio:-         subject = bundle id, no channel
        //   github:VSCodium/vscodium-insiders:preview   subject = OWNER/REPO
        // and 9 rows carry a fourth, variant component:
        //   vendor:com.anthropic.claudefordesktop:stable:rollout
        //   vendor:com.tencent.workbuddy.mac:stable:arm64
        // so the channel is `parts[2]`, NOT the last component — reading the last
        // one turns `…:beta:arm64` into channel "arm64", which coerces to
        // `.stable` and would report a legitimate `1.2.3-beta1` as a contradiction.
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { continue }
        let subject = String(parts[1])
        let declaredRaw = String(parts[2])
        let declared: ReleaseChannel
        if key == "changelog:anomaly.opencode-rune:-" {
            // The common changelog matches only Rune's public dev tags. Its
            // nil recipe channel is encoded as "-", which normally means stable.
            declared = try #require(anomaly_opencode_rune.set.probes.first?.channel)
        } else {
            declared = ReleaseChannel(rawValue: declaredRaw) ?? .stable
        }
        if decidedBeforeStep4.contains(subject) { continue }
        checked += 1

        // Neutral name and no bundle id, so ONLY the version string can speak —
        // this isolates step 4 from the signals that would normally outrank it.
        let fromVersion = ReleaseChannel.detect(
            name: "App", bundleID: nil, keystoneChannel: nil, version: version)

        // Reading as `.stable` is always allowed: the recipe's own channel comes
        // from elsewhere (bundle id, display name, an app preference). What must
        // never happen is the version asserting a DIFFERENT non-stable channel.
        if fromVersion != .stable && fromVersion != declared {
            contradictions.append("\(key) version \(version) → \(fromVersion), declared \(declared)")
        }
    }

    #expect(checked > 200, "swept too few entries — did the key format change?")
    #expect(contradictions.isEmpty,
            Comment(rawValue: "version strings contradict their recipe's channel:\n"
                              + contradictions.sorted().joined(separator: "\n")))
}
