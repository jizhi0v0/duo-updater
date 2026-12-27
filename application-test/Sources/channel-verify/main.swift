import Foundation
import DuoUpdaterCore

// channel-verify — strict, on-machine verification that a real app bundle is
// classified onto the channel its VendorProbe recipe expects, and that the probe
// actually answers for that (bundleID, channel) pair.
//
// It runs the PRODUCTION code paths (`ReleaseChannel.detect`, `VendorProbeSource`,
// and the whole `UpdateChecker` source chain) against a real Info.plist, so a
// green run is evidence — not a claim — that a recipe will fire for that install.
// Accepts either an installed `.app` or a `.dmg` (mounted read-only, inspected,
// then detached — verify without installing).
//
// Usage:
//   swift run --package-path application-test channel-verify <path-to-.app-or-.dmg> [--expect <channel>]
//
// Exit codes: 0 = detection matched --expect (or none given); 1 = mismatch, a
// miss by a recipe that IS registered, or a chain that answered nothing at all;
// 2 = bad input. A bundle with no vendor recipe is not a miss — see below.

// MARK: - shell helper

@discardableResult
func sh(_ launchPath: String, _ args: [String]) -> (code: Int32, out: Data) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: launchPath)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, Data()) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}

func die(_ msg: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(code)
}

/// The channel `--expect` names, or nil when the flag was not given at all.
///
/// A `--expect` with no value after it is **bad input** (exit 2), not "no
/// expectation". Every failure path below is gated on the expectation being
/// present — the mismatch branches, the "a recipe IS keyed to this bundle but
/// answered nothing" arm, and the unknown-status arm — so a valueless flag made
/// the run assert nothing at all and exit 0. Measured on this checkout:
///
///     channel-verify /tmp/zz-fix/ZZNoUpdater.app --expect beta   → exit 1, MISMATCH
///     channel-verify /tmp/zz-fix/ZZNoUpdater.app --expect        → exit 0, no message
///
/// The second is what a caller reads as "verified". It is the ordinary result of
/// `--expect "$CHANNEL"` in a shell where `CHANNEL` is unset — the expansion
/// disappears and the flag becomes the last argument.
func expectedChannel(_ argv: [String]) -> String? {
    guard let i = argv.firstIndex(of: "--expect") else { return nil }
    guard i + 1 < argv.count else {
        die("--expect needs a channel (got none — an unset shell variable?)", code: 2)
    }
    return argv[i + 1].lowercased()
}

// MARK: - args

let argv = CommandLine.arguments
guard argv.count >= 2 else {
    die("usage: channel-verify <path-to-.app-or-.dmg> [--expect <channel>]\n"
        + "       channel-verify --scan <bundleID> [--expect <channel>]", code: 2)
}

// --scan mode: run the REAL production AppScanner.scan() over the default
// locations (/Applications, ~/Applications) and report what it tags an installed
// app — the full end-to-end path the menu-bar app uses, not just detect() on one
// bundle. Proves the install is classified correctly by the shipping code.
if argv[1] == "--scan" {
    guard argv.count >= 3 else { die("usage: channel-verify --scan <bundleID> [--expect <channel>]", code: 2) }
    let wantBundle = argv[2]
    let want = expectedChannel(argv)

    let installed = AppScanner().scan()
    guard let app = installed.first(where: { $0.bundleID == wantBundle }) else {
        die("AppScanner.scan() did not find an installed app with bundle id \(wantBundle)", code: 1)
    }
    print("""

  AppScanner.scan() — production path
    app             \(app.name)
    bundle id       \(app.bundleID ?? "<none>")
    short version   \(app.shortVersion ?? "<none>")
    ─────────────────────────────────────────────
    detected channel → \(app.releaseChannel.rawValue)
""")
    var code: Int32 = 0
    if let want, want != app.releaseChannel.rawValue {
        print("    ✗ MISMATCH: expected \(want)"); code = 1
    } else if want != nil {
        print("    ✓ matches --expect \(want!)")
    }
    let remote = try? await VendorProbeSource().latestVersion(for: app)
    if let remote {
        let latest = remote.displayVersion ?? "<nil>"
        // The production gate, for the reason path mode's comment spells out: a
        // re-implemented comparison disagrees with the engine for every
        // `versionIsBuild` recipe, because those carry both a build to compare and
        // a marketing string to display. This one picked whichever side the remote
        // happened to fill in, which is the marketing-first shape that answers
        // "1.0 is not newer than 1.0" for an app that freezes its marketing string
        // — the harness certifying exactly what it was built to catch.
        let verdict: String
        switch UpdateChecker.evaluate(installed: app, remote: remote) {
        case .updateAvailable(let to):
            let from = app.buildVersion(in: remote.buildNamespace) ?? app.shortVersion
            verdict = "UPDATE \(from ?? "?") → \(to)"
        case .upToDate:
            verdict = "up to date (not newer)"
        case let other:
            verdict = "\(other)"
        }
        print("    VendorProbe → \(latest) · \(verdict)")
    } else {
        print("    VendorProbe → no version (channel \(app.releaseChannel.rawValue) recipe miss)")
    }
    exit(code)
}

// --check mode: run the FULL production source chain (`SourceStack.make`, the
// list the menu-bar app and `duo check` both build, + ToolboxSource) via
// `UpdateChecker.check(app)` against an installed app found by the real
// `AppScanner.scan()`. Unlike `--scan` (which only consults VendorProbe), this
// reports which source actually WON in priority order — the authoritative
// answer for single-channel apps that resolve through MAS / Sparkle / Homebrew /
// GitHub / Toolbox, not just VendorProbe.
if argv[1] == "--check" {
    guard argv.count >= 3 else { die("usage: channel-verify --check <bundleID> [--expect <channel>]", code: 2) }
    let wantBundle = argv[2]
    let want = expectedChannel(argv)

    let scanner = AppScanner()
    let installed = scanner.scan()
    guard let app = installed.first(where: { $0.bundleID == wantBundle }) else {
        die("AppScanner.scan() did not find an installed app with bundle id \(wantBundle)", code: 1)
    }

    let checker = UpdateChecker(
        sources: SourceStack.make(githubToken: await GitHubToken.resolve()),
        toolbox: ToolboxSource())
    let result = await checker.check(app)

    let statusText: String
    switch result.status {
    case .upToDate: statusText = "up to date"
    case .updateAvailable(let v): statusText = "UPDATE → \(v)"
    case .unknown: statusText = "unknown (no source answered)"
    case .appStoreManaged: statusText = "App Store managed"
    case .toolboxManaged: statusText = "Toolbox managed"
    case .homebrewSuiteManaged(let cask): statusText = "homebrew-suite: \(cask)"
    case .testFlightManaged: statusText = "TestFlight managed"
    case .testFlightIncompatible: statusText = "TestFlight incompatible"
    case .outsideOSWindow(let refusal): statusText = "not for this macOS: \(refusal.logDescription)"
    case .error(let e): statusText = "error: \(e)"
    }
    print("""

  UpdateChecker.check() — full production source chain
    app             \(app.name)
    bundle id       \(app.bundleID ?? "<none>")
    short version   \(app.shortVersion ?? "<none>")
    build version   \(app.buildVersion ?? "<none>")
    ─────────────────────────────────────────────
    detected channel → \(app.releaseChannel.rawValue)
    winning source    → \(result.remote?.sourceName ?? "<none>")
    latest            → \(result.remote?.displayVersion ?? "<none>")
    status            → \(statusText)
""")
    var code: Int32 = 0
    if let want, want != app.releaseChannel.rawValue {
        print("    ✗ MISMATCH: expected channel \(want)"); code = 1
    } else if want != nil {
        print("    ✓ channel matches --expect \(want!)")
    }
    if case .unknown = result.status { code = 1 }
    if case .error = result.status { code = 1 }
    exit(code)
}

let inputPath = argv[1]
let expected = expectedChannel(argv)

// MARK: - resolve the .app (mounting a DMG read-only if needed)

let input = URL(fileURLWithPath: inputPath)
var mountPoint: String? = nil
/// Scratch dir holding an expanded pkg payload, removed on the way out.
var tempDir: URL? = nil
let appPath: URL

if input.pathExtension.lowercased() == "dmg" {
    let (code, out) = sh("/usr/bin/hdiutil",
        ["attach", "-nobrowse", "-readonly", "-plist", input.path])
    guard code == 0,
          let plist = try? PropertyListSerialization.propertyList(
            from: out, options: [], format: nil) as? [String: Any],
          let entities = plist["system-entities"] as? [[String: Any]],
          let mp = entities.compactMap({ $0["mount-point"] as? String }).first
    else { die("failed to mount DMG: \(input.path)", code: 2) }
    mountPoint = mp
    let entries = (try? FileManager.default.contentsOfDirectory(atPath: mp)) ?? []
    guard let appName = entries.first(where: { $0.hasSuffix(".app") }) else {
        sh("/usr/bin/hdiutil", ["detach", mp, "-quiet"])
        die("no .app found inside DMG at \(mp)", code: 2)
    }
    appPath = URL(fileURLWithPath: mp).appendingPathComponent(appName)
    print("mounted DMG read-only → \(appPath.path)")
} else if input.pathExtension.lowercased() == "pkg" {
    // A flat installer pkg: xar out the Payload, then unpack that cpio archive.
    // Some vendors ship macOS ONLY as a pkg (WeChat DevTools), so without this the
    // hard "verify against a real bundle of that channel" gate had no way to run
    // short of installing the thing.
    let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("channel-verify-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    tempDir = temp
    let (xarCode, _) = sh("/usr/bin/xar", ["-xf", input.path, "Payload", "-C", temp.path])
    let payload = temp.appendingPathComponent("Payload")
    guard xarCode == 0, FileManager.default.fileExists(atPath: payload.path) else {
        cleanup()
        die("failed to extract Payload from \(input.path)", code: 2)
    }
    let (tarCode, _) = sh("/usr/bin/tar", ["-xf", payload.path, "-C", temp.path])
    guard tarCode == 0 else { cleanup(); die("failed to unpack pkg Payload", code: 2) }
    // The payload is rooted at the install location ("./Applications/Foo.app").
    let found = FileManager.default.enumerator(atPath: temp.path)?
        .compactMap { $0 as? String }
        .first { $0.hasSuffix(".app") && !$0.dropLast(4).contains(".app/") }
    guard let found else { cleanup(); die("no .app inside the pkg payload", code: 2) }
    appPath = temp.appendingPathComponent(found)
    print("expanded pkg → \(appPath.path)")
} else {
    appPath = input
}

@MainActor func cleanup() {
    if let mp = mountPoint { sh("/usr/bin/hdiutil", ["detach", mp, "-quiet"]) }
    if let dir = tempDir { try? FileManager.default.removeItem(at: dir) }
}

// MARK: - read identity straight from Info.plist (no launch, no codesign)

let infoURL = appPath.appendingPathComponent("Contents/Info.plist")
guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any] else {
    cleanup()
    die("cannot read \(infoURL.path)", code: 2)
}
var bundleID = info["CFBundleIdentifier"] as? String
var shortVersion = info["CFBundleShortVersionString"] as? String
// NOT always `CFBundleVersion`. `AppScanner` substitutes a different key for the
// apps whose `CFBundleVersion` is not the number their vendor versions by — Xcode's
// `version.plist` build, 豆包输入法's `Wave Build Version Number` (its
// `CFBundleVersion` is a flat "1"). Reading the raw key here made this harness print
// `build version 1` for an app production compares as `90602`, i.e. it reported a
// blind spot the shipping chain does not have. Mirror the production override.
let buildVersion: String? = {
    let raw = info["CFBundleVersion"] as? String
    guard AppScanner.buildVersionIsOverridden(bundleID: info["CFBundleIdentifier"] as? String)
    else { return raw }
    if (info["CFBundleIdentifier"] as? String) == AppScanner.doubaoImeBundleID {
        return AppScanner.waveBuildVersionNumber(info)
    }
    return AppScanner.productBuildVersion(in: appPath) ?? raw
}()
let ksChannel = info["KSChannelID"] as? String
// The display name AppScanner sees is the bundle's on-disk file name.
let displayName = appPath.deletingPathExtension().lastPathComponent
// Mozilla's authoritative per-channel marker AND its `BuildID`, read the same way
// AppScanner does — one file, both fields. `BuildID` is what the pre-release
// recipes compare against (`InstalledApp.vendorBuildVersion`); omitting it here
// would make this harness report "up to date" for every beta and nightly, which is
// the exact blind spot it exists to expose.
let mozillaINI: (remotingName: String?, buildID: String?) =
    (bundleID?.hasPrefix("org.mozilla") == true)
    ? AppScanner.mozillaApplicationINI(in: appPath) : (nil, nil)
let remotingName = mozillaINI.remotingName
// HyperFrames' build label (`HFBuildLabel`, `b271` → `271`): its recipes compare
// in the vendor namespace, and every build says `0.1.0` in both version keys.
// Same production helper and bundle ids as `AppScanner`.
let hyperFramesBuild = bundleID.map(AppScanner.hyperFramesBundleIDs.contains) == true
    ? AppScanner.hyperFramesBuildNumber(info) : nil
let dbxBuild = DBXBuild.version(in: appPath, bundleID: bundleID, plistVersion: shortVersion)
let xmindBuild = AppScanner.xmindArchiveBuild(bundleID: bundleID, bundleBuild: buildVersion)

// WeChat DevTools keeps its real version and channel in its own `package.json`;
// since 2.02 the Info.plist read above is Electron's stock one (`com.github.Electron`
// / `36.6.0`) for all three channels. Production re-files the app under the
// canonical id — mirror that here, or this harness would "verify" an identity no
// install ever has. Same production helper, same override order as `AppScanner`.
let weChatDevTools = AppScanner.weChatDevToolsIdentity(in: appPath)
if let weChatDevTools {
    bundleID = AppScanner.weChatDevToolsBundleID
    shortVersion = weChatDevTools.version
}
let feishuVersion = FeishuBuild.version(in: appPath, bundleID: bundleID)
if let feishuVersion { shortVersion = feishuVersion }
if let release = AppScanner.clashMiReleaseVersion(in: appPath, info: info) {
    shortVersion = release
}

// MARK: - run the PRODUCTION channel detector

let inferred = ReleaseChannel.detect(
    name: displayName,
    bundleID: bundleID,
    keystoneChannel: ksChannel,
    version: shortVersion,
    mozillaRemotingName: remotingName,
    // Android Studio's per-channel signal (Stable/Canary/Beta share id + name +
    // version) — the bundle filename. Same value AppScanner feeds production.
    bundleFileName: displayName,
    // Arc's and Dia's release-candidate builds name their train here, as
    // AppScanner reads it. See `ReleaseChannel.detect` step 0.95.
    browserCompanyReleaseType: info["BCNYReleaseType"] as? String,
    // JetBrains Air's nightly names its train in its own SUFeedURL, as
    // AppScanner reads it. See `ReleaseChannel.detect` step 0.97.
    sparkleFeedURL: info["SUFeedURL"] as? String,
    bundleBuildVersion: buildVersion
)

// `detect()` alone is NOT what production concludes. `AppScanner` then consults
// `ChannelBinding`, which for a handful of apps reads the user's own channel
// preference and OVERRIDES the inference — Alfred's "Pre-releases" toggle, Fork's,
// TablePlus's. Skipping that step made this harness report Alfred as stable while
// the app had it on beta, so a verification run exercised a recipe the user's
// machine would never reach, and the actually-broken channel looked fine.
let bound = bundleID.flatMap {
    ChannelBinding.resolve(
        bundleID: $0, bundleFeeds: ChannelBinding.bundleFeeds(fromInfoPlist: info),
        bundleStrings: ChannelBinding.bundleStrings(fromInfoPlist: info), bundleURL: appPath)
}
// Where the binding's answer came from. `boundBundleIDs` is the list of bindings
// with a user preference behind them (iTerm2's included, though the feed it picks
// is the bundle's own). Of the rest, one that answers nil without the bundle read
// it off this Info.plist (AdGuard's `AGChannel`, SwiftVM's `SUFeedURL`), and one
// that still answers is a constant (Ghostty, CodeEdit, Osaurus).
let boundSource = bundleID.map { id -> String in
    if ChannelBinding.boundBundleIDs.contains(id.lowercased()) {
        return "read from this app's own preference"
    }
    return ChannelBinding.resolve(bundleID: id) == nil
        ? "read from this bundle's Info.plist" : "fixed for this app"
}
// Blender's cycle and commit exist only in its executable — the same read
// AppScanner makes. See `BlenderBuildInfo`.
let blender = bundleID == BlenderBuildInfo.bundleID ? BlenderBuildInfo.read(bundleAt: appPath) : nil
// Lapce's nightly is named only in its executable — the same read AppScanner
// makes. See `LapceBuild`. AppScanner applies a ChannelBinding after it, so a
// binding wins here too.
let lapce = bundleID == LapceBuild.bundleID ? LapceBuild.channel(bundleAt: appPath) : nil
let mixxx = bundleID == MixxxBuild.bundleID
    ? MixxxBuild.channel(bundleAt: appPath, version: shortVersion) : nil
let detected = weChatDevTools?.channel ?? blender?.channel ?? bound?.channel ?? lapce ?? mixxx ?? inferred

print("""

  app             \(displayName)
  bundle id       \(bundleID ?? "<none>")
  short version   \(shortVersion ?? "<none>")
  build version   \(buildVersion ?? "<none>")
  KSChannelID     \(ksChannel ?? "<none>")
  RemotingName    \(remotingName ?? "<none>")
  BuildID         \(mozillaINI.buildID ?? "<none>")
  package.json    \(weChatDevTools.map { "\($0.version) · versionType → \($0.channel.rawValue)" } ?? "<none>")
  HFBuildLabel    \(hyperFramesBuild.map { "b\($0)" } ?? "<none>")
  Blender build   \(blender.map { "cycle \($0.cycle?.rawValue ?? "?") · \($0.branch ?? "?") · \($0.commit ?? "?") · built \($0.builtAt.map { "\($0)" } ?? "?") · track commit \($0.trackCommit ?? "<none>")" } ?? "<none>")
  Lapce build     \(bundleID == LapceBuild.bundleID ? (lapce?.rawValue ?? "no nightly marker") : "<none>")
  inferred        \(inferred.rawValue)\(bound == nil ? "" : "  (overridden below)")
  ChannelBinding  \(bound.map { "\($0.channel.rawValue) — \(boundSource ?? "")" } ?? "<none for this app>")
  ─────────────────────────────────────────────
  detected channel  → \(detected.rawValue)
""")

var exitCode: Int32 = 0
if let expected, expected != detected.rawValue {
    print("  ✗ MISMATCH: expected channel '\(expected)'")
    exitCode = 1
} else if expected != nil {
    print("  ✓ detection matches --expect \(expected!)")
}

// MARK: - run the PRODUCTION VendorProbe for this (bundleID, channel)

let app = InstalledApp(
    name: displayName,
    bundleID: bundleID,
    shortVersion: shortVersion,
    buildVersion: buildVersion,
    vendorBuildVersion: feishuVersion ?? mozillaINI.buildID ?? blender?.trackCommit ?? hyperFramesBuild ?? xmindBuild ?? dbxBuild,
    vendorBuildDate: blender?.builtAt,
    path: appPath,
    isMASApp: false,
    sparkleFeedURL: nil,
    releaseChannel: detected,
    channelIsAuthoritative: mixxx != nil
)

let probe = VendorProbeSource()
let remote = try? await probe.latestVersion(for: app)

/// Whether the vendor registry has any recipe keyed to this bundle at all.
/// Without this, "no version" reads the same for a recipe that broke and for an
/// app that was never meant to have one — and the second is the common case now
/// that path mode runs the whole chain (most apps resolve through Sparkle,
/// GitHub or the App Store and have no vendor recipe by design).
let hasVendorRecipe = VendorProbeRegistry.recipes.contains {
    $0.bundleID.caseInsensitiveCompare(bundleID ?? "") == .orderedSame
}

print("  ─────────────────────────────────────────────")
if let remote {
    let latest = remote.displayVersion ?? "<nil>"
    print("""
  VendorProbe       ✓ recipe answered for channel '\(detected.rawValue)'
    latest          \(latest)
    shortVersion    \(remote.shortVersion ?? "<nil>")
    version(build)  \(remote.version ?? "<nil>")
    download        \(remote.downloadURL?.absoluteString ?? "<nil>")
    changelog       \(remote.changelogURL?.absoluteString ?? "<nil>")
""")
    // Verdict from the PRODUCTION gate itself. This used to re-implement the
    // comparison as "`isNewer(shortVersion)`, or the build if there is no short
    // version" — which silently disagreed with the engine for every
    // `versionIsBuild` recipe, because those carry BOTH (the build to compare and a
    // marketing string to display), and `evaluate()` prefers the build while the
    // re-implementation preferred the marketing string. A 豆包输入法 bundle stamped
    // back to build 90601 read as "up to date" here while the shipping chain
    // correctly offered 90602. Re-implementing the gate is how a harness certifies
    // the thing it was built to catch; call the gate.
    switch UpdateChecker.evaluate(installed: app, remote: remote) {
    case .updateAvailable(let latest):
        // Name the build the engine actually compared. A `.vendor`-namespace
        // remote is measured against `application.ini`'s `BuildID`, so printing
        // `CFBundleVersion` beside it would show two unrelated numbers and read
        // like a bug in the comparison.
        let installedBuild = app.buildVersion(in: remote.buildNamespace)
        let from = remote.version != nil && installedBuild != nil
            ? "\(shortVersion ?? "?") (\(installedBuild!))" : (shortVersion ?? "?")
        let to = remote.version != nil && installedBuild != nil
            ? "\(latest) (\(remote.version!))" : latest
        print("    verdict       UPDATE \(from) → \(to)")
    case .upToDate:
        print("    verdict       up to date")
    case let other:
        print("    verdict       \(other)")
    }
} else if hasVendorRecipe {
    print("""
  VendorProbe       ✗ no version
    → a recipe IS keyed to bundle '\(bundleID ?? "?")', but not for channel
      '\(detected.rawValue)', or the probe missed (network / pattern). This is the
      failure the channel gate produces when a recipe's bundleID/channel is wrong.
""")
    if expected != nil { exitCode = 1 }
} else {
    print("""
  VendorProbe       — no recipe registered for '\(bundleID ?? "?")'
    → expected for an app covered by Sparkle / GitHub / the App Store. The full
      chain below is the one that answers for those.
""")
}

// MARK: - run the FULL PRODUCTION source chain

// The same source list `--check` wires, so a downloaded bundle can be verified
// without installing it. Path mode used to stop at VendorProbe, which meant it
// could not answer for the apps that resolve through any OTHER source: it built
// its `InstalledApp` with `sparkleFeedURL: nil` and asked only the vendor
// registry, so a Sparkle-covered app printed "VendorProbe ✗ no version" — which
// reads as a broken recipe and is really the wrong question. `--check` did run
// the whole chain, but starts from `AppScanner.scan()` and so requires the app
// to be INSTALLED. The pair left one combination unreachable — "not installed,
// covered by Sparkle" — which is the exact shape of every Sparkle-only audit;
// re-verifying the 2026-08-31 batch of 13 hit it on all 13.
//
// The feed URL is read from the bundle's own `SUFeedURL`, the single key
// `AppScanner` reads for it, with `ChannelBinding`'s override applied on top the
// same way production does.
//
// Still NOT identical to `--check`: `AppScanner` also decides MAS-vs-not from the
// receipt, Toolbox management, and the build-key overrides. An app whose answer
// comes from the App Store or Toolbox still has to be installed and checked with
// `--check`.
// Mirror `AppScanner`'s feed resolution EXACTLY, in its order: the bundle's own
// `SUFeedURL`, else `SparkleFeedCatalog` for an app that keeps the address in
// code, then `SparkleFeedCatalog`'s superseding table for a bundle that names a
// feed its vendor abandoned, and a `ChannelBinding.feedOverride` on top of any of
// them. Reading only the Info.plist key made this harness answer "GitHub" for an
// installed Helium while
// `--check` — the same machine, the same production chain — answered "Sparkle".
// A harness that disagrees with production about which source wins is worse than
// no harness.
var chainFeedURL = (info["SUFeedURL"] as? String)
    .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
if chainFeedURL == nil {
    chainFeedURL = SparkleFeedCatalog.feed(forBundleID: bundleID, installedVersion: shortVersion)
}
let supersededFeed = chainFeedURL
if let live = SparkleFeedCatalog.replacement(
    forBundleID: bundleID, declaredFeed: chainFeedURL, installedVersion: shortVersion) {
    chainFeedURL = live
}
if let override = bound?.feedOverride { chainFeedURL = override }

let chainApp = InstalledApp(
    name: displayName,
    bundleID: bundleID,
    shortVersion: shortVersion,
    buildVersion: buildVersion,
    vendorBuildVersion: feishuVersion ?? mozillaINI.buildID ?? blender?.trackCommit ?? hyperFramesBuild ?? xmindBuild ?? dbxBuild,
    vendorBuildDate: blender?.builtAt,
    path: appPath,
    isMASApp: false,
    sparkleFeedURL: chainFeedURL,
    // Read the way `AppScanner` reads it. Without it `ElectronManifestSource` —
    // the last source in the stack — has no manifest to fetch, and an app it
    // alone covers (Ducoro) printed "no source answered".
    electronUpdate: ElectronUpdateConfig.read(fromBundleAt: appPath),
    // The MyGo feed and key, read out of the binary as `AppScanner` reads them;
    // without it `MyGoUpdateSource` has nothing to fetch.
    myGoUpdate: MyGoUpdateConfig.read(bundleAt: appPath),
    sparkleFeedHeaders: bound?.feedHTTPHeaders ?? [:],
    sparkleChannelNames: bound?.sparkleChannelNames ?? [],
    sparkleEdPublicKey: (info["SUPublicEDKey"] as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
    hasSparkleUpdater: FileManager.default.fileExists(
        atPath: appPath.appendingPathComponent("Contents/Frameworks/Sparkle.framework").path),
    releaseChannel: detected,
    channelIsAuthoritative: bound != nil || weChatDevTools != nil || lapce != nil || mixxx != nil)

// `SourceStack.make`, not a hand-copied list: a copy here once dropped
// `ElectronManifestSource` and ran Homebrew/Sparkle in the wrong order, so an
// Electron-only app (Ducoro) printed "no source answered" while production
// resolved it. No Alcove licence and no `ResolvedChannelStore`, i.e. a user
// without either.
let checker = UpdateChecker(
    sources: SourceStack.make(githubToken: await GitHubToken.resolve()),
    toolbox: ToolboxSource())
let chained = await checker.check(chainApp)

let chainStatus: String
switch chained.status {
case .upToDate: chainStatus = "up to date"
case .updateAvailable(let v): chainStatus = "UPDATE → \(v)"
case .unknown: chainStatus = "unknown (no source answered)"
case .appStoreManaged: chainStatus = "App Store managed"
case .toolboxManaged: chainStatus = "Toolbox managed"
case .homebrewSuiteManaged(let cask): chainStatus = "homebrew-suite: \(cask)"
case .testFlightManaged: chainStatus = "TestFlight managed"
case .testFlightIncompatible: chainStatus = "TestFlight incompatible"
case .outsideOSWindow(let refusal): chainStatus = "not for this macOS: \(refusal.logDescription)"
case .error(let e): chainStatus = "error: \(e)"
}

// Which changelog the workbench pane shows for this result, in the pane's own
// order (`ReleaseNotesPane.body` in App/Sources/WorkbenchWindowView.swift): a
// changelog recipe, then the source's structured log, then raw inline notes,
// then the vendor page in a web view. A recipe is fetched here the way the app
// fetches it (`ChangelogService`, uncached), so its structure is reported too.
// Headings are read from what the pane draws. An entry that carries `markdown`
// (the Sparkle markdown path) is drawn from it block by block, so its headings
// are that Markdown's (`ChangelogMarkdown.blocks`) and the line says `markdown`;
// its `items` are only the flat fallback and keep headings as lines. Any other
// entry's headings are its `content` blocks.
func describe(_ log: Changelog) -> String {
    guard let newest = log.entries.first else { return "0 entries" }
    let headings: [String]
    if let markdown = newest.markdown {
        headings = ChangelogMarkdown.blocks(from: markdown).compactMap { block in
            if case .heading = block.kind { return String(block.text.characters) }
            return nil
        }
    } else {
        headings = newest.content.compactMap { block -> String? in
            if case .heading(let h) = block { return h }
            return nil
        }
    }
    let rendered = newest.markdown == nil ? "" : " (rendered as markdown)"
    let first = newest.items.prefix(3).map { "\"\($0.prefix(40))\"" }.joined(separator: ", ")
    return "\(log.entries.count) entries; newest \(newest.version): \(newest.items.count) items, headings \(headings)\(rendered); first items [\(first)]"
}
let changelogPane: String = await {
    if let recipe = ChangelogRecipeSelection.recipe(for: chained) {
        let log = await ChangelogService.loadUncached(
            recipe, version: ChangelogRecipeSelection.targetVersion(for: chained),
            feedPage: ChangelogRecipeSelection.feedPage(for: chained, recipe: recipe))
        // A failed recipe load falls back to the vendor page, as the pane does.
        let fallback = ChangelogURLPolicy.displayable(ChangelogRecipeSelection.fallbackPage(for: chained).url)
        return "recipe \(recipe.recipeID): " + (log.map(describe)
            ?? "FAILED to load → pane shows \(fallback.map { "web page \($0.absoluteString)" } ?? "raw notes or nothing")")
    }
    if let log = chained.remote?.structuredChangelog { return "source structured: " + describe(log) }
    if let html = chained.remote?.releaseNotesHTML { return "raw inline notes, \(html.count) chars, no structure" }
    if let url = ChangelogURLPolicy.displayable(ChangelogRecipeSelection.fallbackPage(for: chained).url) {
        return "web page \(url.absoluteString), no structure"
    }
    return "none — the pane says there are no release notes"
}()

print("""
  ─────────────────────────────────────────────
  UpdateChecker.check() — full production source chain
    SUFeedURL       \(chainApp.sparkleFeedURL?.absoluteString ?? "<none>")\(info["SUFeedURL"] == nil && chainApp.sparkleFeedURL != nil ? "  (SparkleFeedCatalog — not in Info.plist)" : "")\(supersededFeed.map { $0 != chainApp.sparkleFeedURL && bound?.feedOverride == nil ? "\n    superseded    \($0.absoluteString)  (the address the bundle states; SparkleFeedCatalog replaced it)" : "" } ?? "")
    winning source  \(chained.remote?.sourceName ?? "<none>")
    latest          \(chained.remote?.displayVersion ?? "<none>")
    download        \(chained.remote?.downloadURL?.absoluteString ?? "<nil>")
    release notes   \(chained.remote?.releaseNotesHTML?.count ?? 0) chars inline, changelogURL \(chained.remote?.changelogURL?.absoluteString ?? "<nil>")
    changelog pane  \(changelogPane)
    release history \(chained.remote?.releaseHistory.count ?? 0) entries
    deltas          \(chained.remote?.deltas.count ?? 0)
    status          \(chainStatus)
""")

// A chain that cannot answer at all is a failure worth an exit code, the same
// way `--check` treats it — but only when the caller asked for an assertion.
if expected != nil, case .unknown = chained.status { exitCode = 1 }

cleanup()
exit(exitCode)
