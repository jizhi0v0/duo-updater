import Testing
import Foundation
@testable import DuoUpdaterCore

private struct VersionBundle {
    let root: URL
    let bundle: URL

    init(_ name: String) throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("version-\(UUID().uuidString)")
        bundle = root.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        // Every bundle gets an executable and an Info.plist naming it, even the
        // ones whose rule never looks at either. The cache keys on that file, so a
        // fixture without one is a fixture with the cache silently switched off —
        // which is how seven of these tests came to assert their values against an
        // uncached reader without anything noticing.
        try executable(name, containing: "")
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// A framework with its own Info.plist, the way a real one is laid out.
    func framework(_ name: String, plist: [String: Any]) throws {
        let resources = bundle
            .appendingPathComponent("Contents/Frameworks/\(name)/Versions/A/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: resources.appendingPathComponent("Info.plist"))
    }

    func engine(_ stem: String, userAgent: String) throws {
        let image = MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib")])
        try DesktopFixture.write(image + Data(userAgent.utf8), in: bundle,
                                at: "Frameworks/\(stem).framework/\(stem)")
    }

    func resignedElectron() throws {
        try DesktopFixture.electron(in: bundle, executable: "Kiro")
        try DesktopFixture.plist(["CFBundleIdentifier": "dev.kiro.desktop.com.github.Electron.framework",
                                  "CFBundleVersion": "1.0.411"], in: bundle,
                                 at: "Frameworks/Electron Framework.framework/Resources/Info.plist")
        try engine("Electron Framework", userAgent: "ua Chrome/136.0.0.0 Electron/39.6.0 Safari/537.36")
    }

    func chromium() throws {
        try DesktopFixture.chromium(in: bundle, stem: "Acme Framework")
        try DesktopFixture.plist(["CFBundleExecutable": "Stub"], in: bundle)
        try engine("Acme Framework", userAgent: "filler Mozilla/5.0 (Macintosh) Chrome/152.0.7977.65 Safari/537.36")
    }

    func file(_ path: String, _ contents: String) throws {
        let url = bundle.appendingPathComponent("Contents/\(path)")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The same as below, for a payload measured in megabytes rather than
    /// characters.
    func executable(_ name: String, containingBytes bytes: Data) throws {
        try executable(name, containing: "")
        try bytes.write(to: bundle.appendingPathComponent("Contents/MacOS/\(name)"))
    }

    /// Writes the executable *and* the Info.plist that names it, the way a bundle
    /// the reader has to find its way around actually looks.
    ///
    /// - Parameters:
    ///   - stampedAt: a fixed modification date, for the one test that needs two
    ///     different payloads to look identical to the cache key.
    func executable(_ name: String, containing text: String, stampedAt stamp: Date? = nil) throws {
        let macos = bundle.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        let executable = macos.appendingPathComponent(name)
        try Data(text.utf8).write(to: executable)
        if let stamp {
            try FileManager.default.setAttributes([.modificationDate: stamp],
                                                  ofItemAtPath: executable.path)
        }
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleExecutable": name], format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
    }

    func version(_ runtime: AppRuntime, scanning: Bool = true) -> String? {
        // A fresh key per bundle — each test builds its own temp directory, so the
        // path already makes the cache entry unique.
        RuntimeVersion.read(runtime, bundleAt: bundle, scanningBinaries: scanning)
    }
}

@Test func electronIsFoundByBundleIdEvenWhenTheFrameworkIsRenamed() throws {
    // QQ's shape: the framework is called QQNT and still declares Electron's id.
    let b = try VersionBundle("QQ"); defer { b.cleanUp() }
    try DesktopFixture.electron(in: b.bundle, executable: "QQ", stem: "QQNT")
    try DesktopFixture.plist([
        "CFBundleIdentifier": "com.github.Electron.framework",
        "CFBundleVersion": "40.0.0",
    ], in: b.bundle, at: "Frameworks/QQNT.framework/Resources/Info.plist")
    #expect(b.version(.electron, scanning: false) == "40.0.0")
}

@Test func aResignedElectronFrameworkIsReadFromItsBinaryNotItsPlist() throws {
    // Kiro's shape: electron-builder re-signed the framework under the app's own
    // prefix, and rewrote the version to the app's while it was there. Trusting the
    // plist here reports 1.0.411 — Kiro's version — for an app running Electron 39.
    let b = try VersionBundle("Kiro"); defer { b.cleanUp() }
    try b.resignedElectron()
    #expect(b.version(.electron) == "39.6.0")
}

@Test func aResignedFrameworkIsNotScannedDuringALibraryWidePass() throws {
    // Its own bundle, because a remembered answer is deliberately handed back even
    // to a caller that forbade scanning — free is free, and that is what would let
    // a later scan pick up a version the detail view already paid for.
    let b = try VersionBundle("Kiro"); defer { b.cleanUp() }
    try b.resignedElectron()
    #expect(b.version(.electron, scanning: false) == nil)
}

@Test func aSiblingFrameworkCannotDonateItsVersionOrHideAnEngineReplacement() throws {
    let b = try VersionBundle("Kiro"); defer { b.cleanUp() }
    try b.resignedElectron()
    try b.framework("Decoy.framework", plist: [
        "CFBundleIdentifier": "com.github.Electron.framework", "CFBundleVersion": "55.1.0",
    ])
    #expect(b.version(.electron, scanning: false) == nil)
    #expect(b.version(.electron) == "39.6.0")
    #expect(b.version(.electron, scanning: false) == "39.6.0")
    let file = b.bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework/Electron Framework")
    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    let manager = FileManager.default
    let original = try Data(contentsOf: file)
    try manager.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
    #expect(b.version(.electron) == "39.6.0")
    var replacement = original
    let token = try #require(original.range(of: Data("39.6.0".utf8)))
    replacement.replaceSubrange(token, with: Data("40.5.2".utf8))
    #expect(original.count == replacement.count)
    try replacement.write(to: file, options: .atomic)
    try manager.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
    #expect(b.version(.electron, scanning: false) == nil)
    #expect(b.version(.electron) == "40.5.2")
    #expect(b.version(.chromium) == nil)
}

@Test func aFrameworkThatIsNotElectronIsNotMistakenForIt() throws {
    let b = try VersionBundle("Other"); defer { b.cleanUp() }
    try b.framework("Sparkle.framework", plist: [
        "CFBundleIdentifier": "org.sparkle-project.Sparkle",
        "CFBundleVersion": "2.6.4",
    ])
    #expect(b.version(.electron) == nil)
}

@Test func qtComesFromQtCoresMarketingVersion() throws {
    let b = try VersionBundle("Editor"); defer { b.cleanUp() }
    try b.framework("QtCore.framework", plist: [
        "CFBundleIdentifier": "org.qt-project.QtCore",
        "CFBundleShortVersionString": "6.2",
        "CFBundleVersion": "6.2.4",
    ])
    #expect(b.version(.qt) == "6.2")
}

@Test func javaComesFromTheBundledRuntimesReleaseFile() throws {
    let jetBrains = try VersionBundle("IDE"); defer { jetBrains.cleanUp() }
    try jetBrains.file("jbr/Contents/Home/release",
                       "JAVA_VERSION=\"21.0.8\"\nOS_ARCH=\"aarch64\"\n")
    #expect(jetBrains.version(.java) == "21.0.8")

    // `jpackage` puts the same file under `runtime` instead.
    let packaged = try VersionBundle("Packaged"); defer { packaged.cleanUp() }
    try packaged.file("runtime/Contents/Home/release", "JAVA_VERSION=\"17.0.11\"\n")
    #expect(packaged.version(.java) == "17.0.11")
}

@Test func tauriComesFromTheCratePathBakedIntoTheBinary() throws {
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing:
        "junk/Users/x/.cargo/registry/src/index/tauri-2.11.5/src/lib.rsmore junk")
    #expect(b.version(.tauri) == "2.11.5")
}

@Test func aWryOnlyAppIsNotGivenATauriVersion() throws {
    // Longbridge's shape: it matches the Tauri fingerprint but carries wry alone.
    // A nil here is the honest answer, and it is what keeps the detail from
    // asserting a version for an app that has no Tauri in it.
    let b = try VersionBundle("Trading"); defer { b.cleanUp() }
    try b.executable("Trading", containing:
        "registry/src/index/wry-0.53.3/src/lib.rs and tauri-runtime-wry-2.11.4/src/lib.rs")
    #expect(b.version(.tauri) == nil)
}

@Test func theTauriScanIsSkippedWhenScanningIsNotAllowed() throws {
    // Not a statement that a library-wide scan never walks a binary — since #206 it
    // does, for the handful of bundles `AppRuntimeDetector` has narrowed to. This
    // pins the flag itself: a caller that passes false gets no walk and, because
    // nothing was proved, nothing is remembered either.
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing: "tauri-2.11.5/src/lib.rs")
    #expect(b.version(.tauri, scanning: false) == nil)
}

@Test func theRuntimesWithNoTrustworthyVersionReportNone() throws {
    let b = try VersionBundle("Any"); defer { b.cleanUp() }
    // Chromium, Flutter and the three Apple cases each have a number that could be
    // read and would mean something else. See `RuntimeVersion`.
    for runtime in [AppRuntime.chromium, .flutter, .native, .catalyst, .iOSApp, .reactNative] {
        #expect(b.version(runtime) == nil, "\(runtime.rawValue) should report no version")
    }
}

@Test func chromiumComesFromTheUserAgentInItsFramework() throws {
    // Chrome's framework reports the Chrome version, an embedded CEF reports CEF's,
    // and a fork reports its own app version — the user-agent is the one field that
    // means the same thing in all three.
    let b = try VersionBundle("Browser"); defer { b.cleanUp() }
    try b.chromium()
    #expect(b.version(.chromium) == "152.0.7977.65")
}

@Test func theChromiumScanIsSkippedWhenScanningIsNotAllowed() throws {
    let b = try VersionBundle("Browser"); defer { b.cleanUp() }
    try b.chromium()
    #expect(b.version(.chromium, scanning: false) == nil)
}

@Test(.enabled(if: geteuid() != 0, "chmod 000 does not stop root, and these turn on a read failing"))
func anAnswerIsRememberedAgainstTheBinaryItWasReadFrom() throws {
    // The expensive readers walk a whole binary; asking twice for a binary that has
    // not changed must not pay twice. Taking away read permission between the two
    // is how the test tells a remembered answer from a fresh one: `stat` still
    // succeeds so the key is unchanged, while a re-read would fail and return nil.
    // Deleting the file would not do — that changes the key rather than the answer.
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing: "registry/src/index/tauri-2.11.5/src/lib.rs")
    #expect(b.version(.tauri) == "2.11.5")

    let executable = b.bundle.appendingPathComponent("Contents/MacOS/Shell")
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: executable.path)
    #expect(b.version(.tauri) == "2.11.5", "same binary — the remembered answer stands")
}

@Test func aRewrittenBinaryIsANewQuestionEvenUnderTheSameAppVersion() throws {
    // What the old version-string key could not see. An app that ships a new build
    // under an unchanged marketing version is ordinary — Amp shipped ten in a day,
    // all called 1.0 — and so is a bundle rewritten under a running scan by an
    // install. Either one has to invalidate the answer, and only the bytes can say.
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing: "registry/src/index/tauri-2.11.5/src/lib.rs")
    #expect(b.version(.tauri) == "2.11.5")

    try b.executable("Shell", containing: "registry/src/index/tauri-2.12.0/src/lib.rs and padding")
    #expect(b.version(.tauri) == "2.12.0", "different bytes — read again, do not remember 2.11.5")
}

/// Both tests below place their payload against a chunk boundary, which is the only
/// place the two window-edge rules can be observed at all — so both numbers that
/// decide where that boundary falls are read from the reader itself. Written as
/// literals, the payload drifts off the seam the moment either is tuned, and the
/// tests keep passing while testing nothing.
private let chunkSize = RuntimeVersion.scanChunkSize

/// A bundle whose executable is larger than one chunk, with `payload` written at
/// `offset` so it straddles — or sits just before — the first boundary.
private func bundleWithPayload(
    _ name: String, _ payload: String, at offset: Int
) throws -> VersionBundle {
    let b = try VersionBundle(name)
    var bytes = [UInt8](repeating: UInt8(ascii: "."), count: chunkSize + 4096)
    bytes.replaceSubrange(offset..<(offset + payload.utf8.count), with: Array(payload.utf8))
    try b.executable(name, containingBytes: Data(bytes))
    return b
}

@Test func aCandidateAtAChunkBoundaryIsStillHeldToTheIdentifierRule() throws {
    // `xtauri-2.11.5` is not a Tauri crate path anywhere — the character before the
    // needle makes it part of a longer identifier. It was accepted at exactly one
    // offset per chunk: the first byte of a continuation window, whose real
    // predecessor lives in the previous chunk and so could not be checked.
    //
    // For a displayed version that was cosmetic. For a verdict it is the false
    // positive this whole change exists to prevent, so it is pinned here.
    //
    // The offset is taken from `RuntimeVersion.scanOverlap` rather than written as
    // a number, and that is the point of the test rather than a detail of it: with
    // 128 hardcoded, this passed against the unfixed reader — whose overlap was 64,
    // which put the payload in the middle of a window where the guard works fine.
    // Any future change to the overlap has to keep dragging the payload onto the
    // seam, or the test quietly stops testing anything.
    let b = try bundleWithPayload(
        "Shell", "xtauri-2.11.5 ", at: chunkSize - RuntimeVersion.scanOverlap - 1)
    defer { b.cleanUp() }
    #expect(b.version(.tauri) == nil)
}

@Test func aVersionCutByAChunkBoundaryIsReadWhole() throws {
    // `tauri-2.11.50` positioned so the boundary falls between the `5` and the `0`.
    // Three components with a digit last looks like a finished version, so the
    // truncated `2.11.5` was returned — a real version, for a real app, off by a
    // factor of ten.
    let b = try bundleWithPayload("Shell", " tauri-2.11.50 ", at: chunkSize - " tauri-2.11.5".utf8.count)
    defer { b.cleanUp() }
    #expect(b.version(.tauri) == "2.11.50")
}

// MARK: - The walk, driven through its own seam
//
// Everything below drives `probe` with a scripted chunk source instead of a file,
// which is the only way to say "this read was short" or "this read threw". Each of
// these pins a fix that three rounds of review made and that the suite could not
// see: putting the pre-fix body back left every other test green.

/// A chunk source that hands back the pieces it was given, and throws when it
/// reaches a scripted failure.
private struct ScriptedReads {
    enum Step { case chunk(String); case fail }
    private var steps: [Step]
    private var index = 0

    init(_ steps: [Step]) { self.steps = steps }

    struct Failure: Error {}

    mutating func next() throws -> Data? {
        guard index < steps.count else { return nil }
        defer { index += 1 }
        switch steps[index] {
        case .chunk(let text): return Data(text.utf8)
        case .fail: throw Failure()
        }
    }
}

private func probe(_ steps: [ScriptedReads.Step],
                   for prefix: String = "tauri-",
                   components: Int = 3) -> RuntimeVersion.Probe {
    var reads = ScriptedReads(steps)
    return RuntimeVersion.probe(reading: { try reads.next() },
                                for: prefix, components: components)
}

@Test func aMatchSurvivesAReadThatFailsAfterIt() throws {
    // The lookahead is read before the current window is scanned, so the order of
    // those two steps decides what happens when chunk N holds the crate path and
    // read N+1 throws. Checking `failed` first threw the proof away and reported a
    // proven Tauri app as native. A match is complete in itself; bytes after it
    // failing to read say nothing about it.
    #expect(probe([.chunk("registry/tauri-2.11.5/src"), .fail]) == .found("2.11.5"))
}

@Test func aReadThatFailsBeforeAnyMatchIsNotProofOfAbsence() throws {
    // The other half, and the one that must not become `.absent`: absence is a
    // claim about the whole file, so it may only be made after reading all of it.
    #expect(probe([.chunk("nothing to see here"), .fail]) == .unreadable)
}

@Test func aShortReadInTheMiddleIsNotTheEndOfTheFile() throws {
    // `read(upToCount:)` may legally return fewer bytes than asked for. Ending the
    // walk there would report a truncated read as proof of absence — and would miss
    // everything after it.
    #expect(probe([.chunk("no crate here"), .chunk("x"), .chunk("registry/tauri-2.9.9/src")])
            == .found("2.9.9"))
}

@Test func aWindowNoLongerThanTheCarryDoesNotBlindTheStartOfTheFile() throws {
    // Continuation windows skip index 0, because its real predecessor is in the
    // previous chunk. But if a window is no longer than the carry, the carry IS the
    // whole window — so the next window still begins at file offset 0, and so does
    // every window after it, and a match at the start of the file is never examined
    // again. Asking `carry.isEmpty` cannot see that; asking for the window's file
    // offset can.
    //
    // Reproduced at 18 bytes with a short first read, which is why it needs the
    // scripted source: a normal file read will rarely split the marker this way.
    #expect(probe([.chunk("tauri-9.16.2"), .chunk("a9  ")]) == .found("9.16.2"))
}

@Test func absenceIsOnlyClaimedAfterReadingToTheEnd() throws {
    #expect(probe([.chunk("registry/wry-0.53.3/src"), .chunk(" and nothing else")]) == .absent)
    #expect(probe([]) == .absent, "a zero-byte binary contains no crate path")
}

/// The one test in this file whose input is the size of a real executable, and the
/// only kind that can see the defect it exists for.
///
/// Every other fixture here is a few hundred bytes, where an implementation 200×
/// slower than it needs to be is invisible. #206 put this walk on the library scan
/// while the search was a hand-rolled byte loop — which `-Onone` does not optimise
/// at all — so a debug build paid what a release build did not: `scanFindsRealApps`
/// went from 0.24 s to 107 s and the whole suite from seconds to minutes (#214).
/// The suite stayed green throughout.
///
/// 60 MiB is enough to separate the two by far more than machine noise, and the
/// four numbers that matter were all measured on this input rather than reasoned
/// about. **Alone: 0.011 s fixed, 16.7 s with the byte loop put back.** But this
/// test does not run alone — inside the full suite, with the network tests and the
/// three real-`/Applications` scans running beside it, the fixed version takes
/// **0.536 s**, fifty times its solo number, purely from CPU contention.
///
/// That inflation is the reason the threshold is where it is. Ten seconds leaves
/// roughly 18× over the contended green number — enough for a busier or smaller
/// machine than this one — while still sitting well under a regression, which is
/// 16.7 s *at its fastest* and would be minutes under the same contention (#214's
/// scan tests went from 107 s alone to 410 s in the suite). It is not a stopwatch
/// on the machine; it answers one question, which is whether the search has gone
/// back into unoptimised Swift. Tighten it toward the green number and this becomes
/// a test that fails on a loaded laptop, which is a test that gets deleted.
///
/// The crate path is in the **last** chunk and the version is asserted, which is
/// the point rather than a detail: a version that came back from the final chunk is
/// proof all 60 MiB were walked. Move the payload earlier — or let it stop matching
/// — and the test becomes fast, green, and empty.
@Test func theSearchDoesNotDegradeIntoAByteLoop() {
    let filler = Data(repeating: UInt8(ascii: "."), count: RuntimeVersion.scanChunkSize)
    let tail = Data("registry/src/index/tauri-2.11.5/src/lib.rs".utf8)
    var remaining = 16
    let started = Date()
    let outcome = RuntimeVersion.probe(
        reading: {
            guard remaining > 0 else { return nil }
            remaining -= 1
            return remaining == 0 ? tail : filler
        },
        for: "tauri-", components: 3)
    let elapsed = -started.timeIntervalSinceNow

    #expect(outcome == .found("2.11.5"), "the payload is in the last chunk — this is what says it was reached")
    #expect(elapsed < 10, "60 MiB took \(String(format: "%.2f", elapsed))s; the search is walking bytes in Swift again")
}

private let stamp = Date(timeIntervalSince1970: 1_700_000_000)

@Test func aProvenAbsenceIsRememberedToo() throws {
    // The expensive answer, and the one a scan pays for on every cargo-bundled
    // WebView app that turns out not to be Tauri: proving the crate is absent means
    // reading the binary end to end. Longbridge's is 262 MB.
    //
    // Nil is indistinguishable from a failed read at the call site, so this cannot
    // be tested by breaking the file — it swaps the contents for a version that
    // *would* match while restoring the size and modification date, so the key is
    // unchanged. A second reader that answers 2.9.9 did not use the cache. (This
    // caught a real bug: `read(upToCount:)` returns nil at EOF, so an earlier draft
    // reported every completed walk as unreadable and cached nothing at all.)
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing: "registry/src/index/wry-0.53.3/src/lib.rs", stampedAt: stamp)
    #expect(b.version(.tauri) == nil)

    let executable = b.bundle.appendingPathComponent("Contents/MacOS/Shell")
    let before = try FileManager.default.attributesOfItem(atPath: executable.path)
    try b.executable("Shell", containing: "registry/src/index/tauri-2.9.9/src/lib.r", stampedAt: stamp)
    let after = try FileManager.default.attributesOfItem(atPath: executable.path)
    try #require(after[.size] as? NSNumber == before[.size] as? NSNumber,
                 "the two payloads must be the same length or the key changes for the wrong reason")
    try #require(after[.modificationDate] as? Date == stamp,
                 "and the same modification date — restoring one is lossy, so both are stamped")

    #expect(b.version(.tauri) == nil, "the proven absence is remembered, not walked again")
}

// MARK: - Disk persistence for `.tauri` (`TauriProofStore`)
//
// These exercise `RuntimeVersion.read` end to end, through the production
// `TauriProofStore.shared` it actually calls — not a store instance built for
// the test, which is what `TauriProofStoreTests` covers instead. Each test
// below uses a never-before-seen `VersionBundle`, so `RuntimeVersion.cache`
// (the in-memory dictionary shared by every test in this process) cannot be
// the thing answering; only the disk store or a fresh walk can be.

@Test func aTauriAnswerComesFromDiskInsteadOfAFreshWalk() throws {
    let b = try VersionBundle("DiskCached"); defer { b.cleanUp() }
    try b.executable("DiskCached", containing: "registry/src/index/tauri-2.11.5/src/lib.rs")
    let executable = b.bundle.appendingPathComponent("Contents/MacOS/DiskCached")
    let identity = try #require(RuntimeVersion.executableIdentity(of: executable))

    // Plant a disk answer that disagrees with what the binary actually
    // contains. Returning it — rather than the real 2.11.5 — is the only way
    // to tell "the disk store decided this" apart from "a fresh walk did",
    // since a fresh walk would report the real version regardless.
    TauriProofStore.shared.record("9.9.9", forBundleAt: b.bundle.path, identity: identity)
    #expect(b.version(.tauri) == "9.9.9",
            "a matching disk record must win over a fresh walk of the real binary")

    // Change the executable's modification date: the identity the disk
    // record was keyed on no longer matches, so the stale entry must not be
    // read back, and the real, freshly-walked answer must win instead.
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1_700_000_555)],
        ofItemAtPath: executable.path)
    #expect(b.version(.tauri) == "2.11.5",
            "a changed identity must not be answered from the now-stale disk record")
}

@Test(.enabled(if: geteuid() != 0, "chmod 000 does not stop root, and this turns on a read failing"))
func anUnreadableBinaryLeavesNoDiskRecordBehind() throws {
    let b = try VersionBundle("Locked"); defer { b.cleanUp() }
    try b.executable("Locked", containing: "registry/src/index/tauri-2.11.5/src/lib.rs")
    let executable = b.bundle.appendingPathComponent("Contents/MacOS/Locked")
    let identity = try #require(RuntimeVersion.executableIdentity(of: executable),
                                 "identity comes from stat, which chmod 000 does not block")

    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: executable.path)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: executable.path)
    }

    #expect(b.version(.tauri) == nil)
    #expect(TauriProofStore.shared.lookup(forBundleAt: b.bundle.path, identity: identity) == nil,
            "an unreadable binary proved nothing and must leave no disk record at all")
}

@Test func aNonTauriRuntimeIsNotPersistedToDisk() throws {
    // Electron's re-signed shape is the closest thing to Tauri's cost here —
    // it also walks a whole binary — and the one most likely to end up on
    // disk by mistake if the `runtime == .tauri` guard were ever loosened.
    let b = try VersionBundle("Kiro"); defer { b.cleanUp() }
    try b.resignedElectron()
    #expect(b.version(.electron) == "39.6.0")

    let executable = b.bundle.appendingPathComponent("Contents/MacOS/Kiro")
    let identity = try #require(RuntimeVersion.executableIdentity(of: executable))
    #expect(TauriProofStore.shared.lookup(forBundleAt: b.bundle.path, identity: identity) == nil,
            "only .tauri is written to disk — Electron's nil is not a verdict, see RuntimeVersion.cache")
}

@Test(.enabled(if: geteuid() != 0, "chmod 000 does not stop root, and these turn on a read failing"))
func aBinaryThatCannotBeReadThroughIsNotRememberedAsProofOfAbsence() throws {
    // The distinction `Probe` exists for. A nil from the Tauri reader is a verdict —
    // `carriesTauriCrate` turns it into "not Tauri" — so a read that never reached
    // the end must leave nothing behind, or one unlucky moment during an install
    // would mislabel the app for the life of the process.
    let b = try VersionBundle("Shell"); defer { b.cleanUp() }
    try b.executable("Shell", containing: "registry/src/index/tauri-2.11.5/src/lib.rs")
    let executable = b.bundle.appendingPathComponent("Contents/MacOS/Shell")

    // Unreadable at the moment of asking: no answer, and nothing cached.
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: executable.path)
    #expect(b.version(.tauri) == nil)

    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: executable.path)
    #expect(b.version(.tauri) == "2.11.5", "the earlier failure was not remembered as an answer")
}

@Test func electronUsesTheFirstResolvedImportAndItsVersionDirectory() throws {
    let b = try VersionBundle("Stub"); defer { b.cleanUp() }
    try DesktopFixture.electron(in: b.bundle)
    let name = "Electron Framework.framework"
    let path = "\(name)/Versions/A/Electron Framework"
    let privateRoot = "@loader_path/../PrivateFrameworks"
    let standardRoot = "@executable_path/../Frameworks"
    let binary = MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib")], exporting: ["_ElectronMain"])
    for (root, version) in [("Frameworks", "41.4.1"), ("PrivateFrameworks", "42.1.2")] {
        try DesktopFixture.write(binary, in: b.bundle, at: "\(root)/\(path)")
        try DesktopFixture.plist(["CFBundleIdentifier": "com.github.Electron.framework", "CFBundleVersion": version],
                                 in: b.bundle, at: "\(root)/\(name)/Versions/A/Resources/Info.plist")
    }
    func read(_ link: String, _ roots: [String] = []) throws -> String? {
        let commands = roots.map(MachO.Command.rpath) + [.loadDylib(link)]
        try b.executable("Stub", containingBytes: MachO.image(commands, importing: "_ElectronMain"))
        return b.version(.electron, scanning: false)
    }
    for prefix in ["Contents/PrivateFrameworks/", "../PrivateFrameworks/", "@loader_path/../PrivateFrameworks/"] {
        let loader = MachO.loader(strings: ["ElectronMain", prefix + path])
        try b.executable("Stub", containingBytes: loader)
        #expect(b.version(.electron, scanning: false) == "42.1.2")
    }
    #expect(try read("@rpath/\(name)/Electron Framework") == nil)
    #expect(try read("@rpath/" + path, [privateRoot, standardRoot]) == "42.1.2")
    #expect(try read("@rpath/" + path, [standardRoot, privateRoot]) == "41.4.1")
    try FileManager.default.removeItem(at: b.bundle.appendingPathComponent("Contents/Frameworks"))
    #expect(try read("@rpath/" + path, [standardRoot, privateRoot]) == "42.1.2")
    #expect(try read(privateRoot + "/" + path) == "42.1.2")
    #expect(try read("@executable_path/../PrivateFrameworks/" + path) == "42.1.2")
}

@Test func chromiumLoadsVersionedImagesWithoutTopLevelAliases() throws {
    let b = try VersionBundle("Stub"); defer { b.cleanUp() }
    let framework = "Frameworks/Acme Framework.framework"
    let version = "152.0.7977.65"
    let root = "\(framework)/Versions/\(version)"
    let binary = MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib")], exporting: ["_ChromeMain"])
    try DesktopFixture.write(binary + Data("ua Chrome/152.0.7977.65 Safari/537.36".utf8),
                             in: b.bundle, at: root + "/Acme Framework")
    for file in ["icudtl.dat", "resources.pak"] {
        try DesktopFixture.write(Data([1]), in: b.bundle, at: root + "/Resources/" + file)
    }
    let versions = b.bundle.appendingPathComponent("Contents/\(framework)/Versions")
    try FileManager.default.createSymbolicLink(atPath: versions.appendingPathComponent("Current").path,
                                              withDestinationPath: version)
    let link = "@rpath/Acme Framework.framework/Versions/Current/Acme Framework"
    let direct = MachO.image([.rpath("@executable_path/../Frameworks"), .loadDylib(link)], importing: "_ChromeMain")
    try b.executable("Stub", containingBytes: direct)
    #expect(b.version(.chromium) == version)
    for selected in [version, "Current"] {
        let path = "../\(framework)/Versions/\(selected)/Acme Framework"
        let bytes = Data([0xfe, 0xff]) + Data(path.utf8)
        try b.executable("Stub", containingBytes: MachO.loader(strings: ["ChromeMain"], constants: bytes))
        #expect(b.version(.chromium) == nil)
        try b.executable("Stub", containingBytes: MachO.loader(strings: ["ChromeMain"], constants: bytes + Data([0])))
        #expect(b.version(.chromium) == version)
    }
}
