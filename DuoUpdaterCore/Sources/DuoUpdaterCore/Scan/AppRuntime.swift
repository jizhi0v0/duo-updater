import Foundation

/// What the installed application is built with. Individual windows can mix UI technologies.
///
/// This is a *different axis* from how an app updates itself. A Sparkle app can be
/// AppKit or Electron; an App Store app can be Catalyst or SwiftUI. `InstalledApp`
/// already carries the update axis (`hasSparkleUpdater`, `isMASApp`,
/// `electronUpdate`), and mixing the two into one label would answer neither
/// question reliably — so this enum names only the runtime and stays silent when
/// the bundle does not say.
///
/// Every case is decided from something the packager *wrote*: a framework it had
/// to bundle, a directory its launcher needs, the dylibs its executable links, or
/// a Cargo path baked into it. Nothing here guesses from an app's name or vendor,
/// and nothing is inferred from the absence of a marker. See `AppRuntimeDetector`
/// for the evidence behind each case.
public enum AppRuntime: String, Sendable, Hashable, CaseIterable, Codable {
    /// A wrapped iPhone/iPad app running on Apple Silicon.
    case iOSApp = "ios"
    /// A wrapped iPhone/iPad app whose interface is React Native: it ships the
    /// engine (React or Hermes) and the app's own JavaScript at its root.
    case reactNative
    /// A UIKit app built for the Mac with Mac Catalyst.
    case catalyst
    /// Chromium + Node, bundled by Electron.
    case electron
    /// A Rust app built on the Tauri framework, drawing into the system WebView.
    /// Requires the `tauri` crate itself: wry — the WebView layer Tauri sits on —
    /// is embedded by apps that are not Tauri at all.
    case tauri
    /// A Go app built with MyGo (github.com/egoist/mygo), showing a page in the
    /// system WebView or an interface MyGo draws itself on the GPU — one binary,
    /// either way. Decided by the module list the Go toolchain records in it.
    case mygo
    /// A Go app built with Wails (wails.io), showing its interface in the system
    /// WebView. Decided, like MyGo, by the module list Go records in the binary.
    case wails
    /// Go desktop frameworks identified by their module and linked UI entry point.
    case nsgo
    case fyne
    case gio
    /// A Rust app drawing its interface with GPUI, the GPU-accelerated UI framework
    /// Zed is built on — Zed itself, and the apps built on GPUI's crates.
    case gpui
    /// A Rust app drawing its interface with egui, the immediate-mode UI library.
    case egui
    /// An NSH (Native Shell, nsh.dev) app: a Rust root or TSX modules,
    /// drawn as AppKit views or with GPUI.
    case nsh
    /// Blood’s native desktop UI library.
    case blood
    /// Flutter's macOS embedder.
    case flutter
    /// Qt (5 or 6), deployed with its frameworks inside the bundle.
    case qt
    /// A JVM app shipping its own runtime — JetBrains IDEs, `jpackage` output.
    case java
    /// A Chromium shell that is not Electron: Chrome and its forks, or an app
    /// embedding CEF.
    case chromium
    /// A native Mac app — AppKit and/or SwiftUI, whatever language it is written in.
    case native

}

/// Which of Apple's UI frameworks a bundle's executable actually links.
///
/// A **set**, not a label, and that is the whole point. It is tempting to reduce
/// this to "a SwiftUI app" or "an AppKit app" and the evidence does not support
/// it: of the 77 native apps installed on the machine this was written on, 47%
/// link AppKit alone, 53% link AppKit *and* SwiftUI, and none link SwiftUI alone.
/// A one-word answer would be a guess dressed as a fact for half of them.
///
/// (A SwiftUI-only binary is perfectly possible — a demo app built for exactly
/// this question links SwiftUI and no AppKit at all. It just isn't what shipping
/// apps look like, because a real one reaches for `NSApplication`,
/// `NSWorkspace` or an `@NSApplicationDelegateAdaptor` sooner or later.)
///
/// Frameworks only, deliberately, and the Swift runtime is the one that keeps
/// asking to be let in. It carries no information where it matters: of 143
/// readable binaries on the development machine, 44 link SwiftUI and **every one
/// of them** links `libswiftCore` too — SwiftUI is a Swift-only framework, so it
/// cannot be otherwise. Where SwiftUI is absent it says only that some Swift is
/// present, which an Objective-C app with a single Swift file also manages. Beside
/// AppKit and SwiftUI it would read as a third framework, and as a claim about
/// what the app is written in that this cannot make.
public struct LinkedFrameworks: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let appKit = LinkedFrameworks(rawValue: 1 << 0)
    public static let swiftUI = LinkedFrameworks(rawValue: 1 << 1)
    /// UIKit, whether through Catalyst's `/System/iOSSupport` or an iOS binary.
    public static let uiKit = LinkedFrameworks(rawValue: 1 << 2)

    /// In a fixed order, so a row does not reshuffle its own description between
    /// launches the way an unordered set would.
    public var names: [String] {
        var names: [String] = []
        if contains(.appKit) { names.append("AppKit") }
        if contains(.swiftUI) { names.append("SwiftUI") }
        if contains(.uiKit) { names.append("UIKit") }
        return names
    }
}

/// Reads an installed bundle and says which runtime it was built with.
///
/// Bundle layout narrows the candidates. Inspect the entry's load commands
/// and, where necessary, its imports or bounded binary sections. An Electron
/// payload or Chromium resource on its own cannot identify the entry point.
/// Docker's known desktop delegate and a launcher stub's verified sibling
/// executable are the two cases where a different binary can own the badge.
/// The installed bundle continues to own its update configuration.
///
/// Returns nil when none of them recognizes anything, which is the honest answer
/// for a launcher shell script, a Python app, or a C++ app that links neither
/// AppKit nor a bundled toolkit — the UI shows no badge rather than a wrong one.
/// A launcher whose payload is a dylib rather than a binary beside it, LibreOffice
/// among them, still lands here.
public enum AppRuntimeDetector {

    /// Injected so the rules can be tested without a real Mach-O binary on disk.
    /// Production always passes `MachOImports.linkedLibraries(at:)`.
    public typealias LibraryReader = (URL) -> Set<String>?

    /// Additional version evidence for a cargo-bundle Tauri executable
    /// with confirmed core locations but no window-runtime candidate.
    public typealias TauriProof = (URL) -> Bool

    /// The Go module list of an executable, nil for one Go did not link. Injected
    /// like the other two; production passes `GoBuildInfo.read(at:)`, or the
    /// scan's memo of the load commands it has already parsed.
    public typealias GoBuildInfoReader = (URL) -> GoBuildInfo?

    /// MyGo's module path — what a MyGo app's module list names it by.
    public static let myGoModule = "github.com/egoist/mygo"

    /// Wails's module paths: v1 had no major-version suffix, v2 and v3 do.
    public static let wailsModules = [
        "github.com/wailsapp/wails", "github.com/wailsapp/wails/v2", "github.com/wailsapp/wails/v3",
    ]

    /// The C-string table (`__TEXT,__cstring`) of an executable, nil where it has
    /// none or it could not be read. Callers needing the full table use
    /// `cstrings(at:)`. The inventory scan reads just the crate evidence in chunks.
    public typealias CStringReader = (URL) -> Data?

    /// Only these strings are needed to classify the runtime. A crate
    /// marker, including its suffix, can straddle two reads.
    enum BinaryMarker: String, CaseIterable {
        case gpui, egui, tauri
        case tauriWry = "tauri-runtime-wry"
        case nshCore = "nsh-core"
        case nshPlatform = "nsh-platform-macos"

        case bloodWindow = "BloodUiWindowDidFailToEnterFullScreenNotification"
        case bloodRuntime = "BLOOD_BACKTRACE"

        // Keep a whole macOS path plus its NUL delimiter across chunk boundaries.
        static let overlap = Int(PATH_MAX) + 1

        static func found(in bytes: UnsafeRawBufferPointer) -> Set<BinaryMarker> {
            found(in: bytes, carried: 0)
        }

        private static func found(in bytes: UnsafeRawBufferPointer, carried: Int) -> Set<BinaryMarker> {
            guard let base = bytes.baseAddress else { return [] }
            // Every accepted crate path ends here. Reject a non-Rust window
            // once instead of searching it separately for every crate name.
            let suffix = Array(".rs\0".utf8)
            let hasSource = memmem(base, bytes.count, suffix, suffix.count) != nil
            return Set(allCases.filter { marker in
                switch marker {
                case .bloodWindow, .bloodRuntime:
                    let needle = Array((marker.rawValue + "\0").utf8)
                    return memmem(base, bytes.count, needle, needle.count) != nil
                default: return hasSource && containsCratePath(bytes, marker.rawValue, carried: carried)
                }
            })
        }

        static func read(at url: URL, section: MachOImports.FileRange) -> Set<BinaryMarker>? {
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            return read(from: file, section: section)
        }

        static func read(from file: FileHandle, section: MachOImports.FileRange) -> Set<BinaryMarker>? {
            guard section.offset > 0, section.size <= cstringLimit else { return nil }
            var matches: Set<BinaryMarker> = []
            let complete = ExecutableBytes.readSection(section, from: file, overlap: overlap) { bytes, carried in
                matches.formUnion(found(in: bytes, carried: carried))
            }
            return complete ? matches : nil
        }
    }

    /// The most of `__cstring` that is read: the same cap `CLIRuntimeDetector`
    /// reads that section under. A larger section is refused, not truncated.
    static let cstringLimit: UInt64 = 32 << 20

    /// `__TEXT,__cstring` of the image at `url`, read from the slice the load
    /// commands were parsed from.
    public static func cstrings(at url: URL) -> Data? {
        MachOImports.loadCommands(at: url).flatMap { cstrings(at: url, commands: $0) }
    }

    /// The same, for a caller that already has the load commands.
    public static func cstrings(at url: URL, commands: MachOImports.LoadCommands) -> Data? {
        guard let section = commands.section("__TEXT", "__cstring"),
              section.range.offset > 0, section.range.size <= cstringLimit
        else { return nil }
        return CLIRuntimeDetector.readBytes(url, section.range.offset, Int(section.range.size))
    }

    /// Rust string literals, including the standalone NSH entry assertion,
    /// live in __TEXT,__const rather than the C-string table. Tests may supply
    /// an additional filter. Production always checks the actual image.
    public typealias ConstantReader = (URL) -> Data?

    public static func constants(at url: URL) -> Data? {
        guard let commands = MachOImports.loadCommands(at: url),
              let section = commands.section("__TEXT", "__const"),
              section.range.offset > 0, section.range.size <= cstringLimit else { return nil }
        return CLIRuntimeDetector.readBytes(url, section.range.offset, Int(section.range.size))
    }

    enum RustConstant: String {
        case gpui = "gpui::app::"
        case egui = "egui::context"
        case nsh = "run_app must be called on the main thread"
    }

    /// Rust binaries may embed tens of MiB of assets in this section. Search
    /// only the bounded prefix, without mapping the file or allocating a copy
    /// of the entire section. A missing match never proves framework identity.
    static func containsConstant(at url: URL, section: MachOImports.FileRange, value: RustConstant) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return containsConstant(in: file, section: section, value: value)
    }

    static func containsConstant(in file: FileHandle, section: MachOImports.FileRange, value: RustConstant) -> Bool {
        // NSH's standalone entry also controls update discovery. Keep its
        // existing refusal of oversized sections.
        guard value != .nsh || section.size <= cstringLimit else { return false }
        let needle = Array(value.rawValue.utf8)
        guard section.offset > 0, section.size >= needle.count else { return false }
        guard let end = try? file.seekToEnd(), section.offset <= end, section.size <= end - section.offset,
              (try? file.seek(toOffset: section.offset)) != nil else { return false }
        var found = false
        let size = Int(min(section.size, cstringLimit))
        let ok = ExecutableBytes.forEachChunk(
            ofDescriptor: file.fileDescriptor, overlap: needle.count - 1,
            chunkSize: min(size, ExecutableBytes.sectionChunkSize), length: size
        ) { bytes, _, _ in
            found = memmem(bytes.baseAddress!, bytes.count, needle, needle.count) != nil
            return !found
        }
        return ok && found
    }

    /// Everything one read of a bundle can say about how it was built.
    public struct Reading: Sendable, Equatable {
        public let runtime: AppRuntime?
        public let frameworks: LinkedFrameworks
        /// The executable the reading describes: the file whose load commands
        /// `frameworks` came from (or were asked of — it may not have parsed), or
        /// for a wrapped iOS app the one inside the wrapper. Nil when there is no
        /// executable to name.
        ///
        /// Carried so anything else read off "the app's binary" — its SDK — is read
        /// off the same one, without a second copy of which-binary-is-the-app.
        /// Docker's launcher and its interface are two binaries, Audacity's stub
        /// and its payload are two more; `read` has already chosen.
        public let binary: URL?

        init(runtime: AppRuntime?, frameworks: LinkedFrameworks, binary: URL?) {
            self.runtime = runtime
            self.frameworks = frameworks
            self.binary = binary
        }
    }

    /// The runtime alone, for callers that do not need the framework set.
    public static func detect(
        bundleAt bundleURL: URL,
        isiOSAppOnMac: Bool,
        infoPlist: [String: Any],
        linkedLibraries: LibraryReader? = nil,
        carriesTauriCrate: TauriProof? = nil,
        goBuildInfo: GoBuildInfoReader? = nil,
        cstrings: CStringReader? = nil,
        constants: ConstantReader? = nil
    ) -> AppRuntime? {
        read(bundleAt: bundleURL, isiOSAppOnMac: isiOSAppOnMac,
             infoPlist: infoPlist, linkedLibraries: linkedLibraries,
             carriesTauriCrate: carriesTauriCrate, goBuildInfo: goBuildInfo,
             cstrings: cstrings, constants: constants).runtime
    }

    /// Share the scan's load commands for the badge and framework set.
    /// Rust candidates revalidate their evidence on one open image.
    ///
    /// - Parameter followingNestedBundle: whether a verified desktop
    ///   launcher may use its explicitly paired interface. Never recursive.
    public static func read(
        bundleAt bundleURL: URL,
        isiOSAppOnMac: Bool,
        infoPlist: [String: Any],
        linkedLibraries: LibraryReader? = nil,
        carriesTauriCrate: TauriProof? = nil,
        goBuildInfo: GoBuildInfoReader? = nil,
        cstrings: CStringReader? = nil,
        constants: ConstantReader? = nil,
        followingNestedBundle: Bool = true
    ) -> Reading {
        let images = Images()
        let result = read(bundleAt: bundleURL, isiOSAppOnMac: isiOSAppOnMac, infoPlist: infoPlist,
                          images: images, linkedLibraries: linkedLibraries ?? images.linkedLibraries,
                          carriesTauriCrate: carriesTauriCrate, goBuildInfo: goBuildInfo ?? images.goBuildInfo,
                          markers: { url in
                              if let cstrings { return cstrings(url)?.withUnsafeBytes(BinaryMarker.found) }
                              return images.markers(at: url)
                          }, constants: constants, followingNestedBundle: followingNestedBundle)
        return images.validated(result)
    }

    static func read(
        bundleAt bundleURL: URL,
        isiOSAppOnMac: Bool,
        infoPlist: [String: Any],
        images: Images,
        linkedLibraries: LibraryReader,
        carriesTauriCrate: TauriProof? = nil,
        goBuildInfo: GoBuildInfoReader,
        markers: (URL) -> Set<BinaryMarker>?,
        constants: ConstantReader? = nil,
        followingNestedBundle: Bool = true
    ) -> Reading {
        // A wrapped iOS app has no `Contents/` at all, so every rule below would
        // look in the wrong place, and its own executable sits inside the wrapper
        // rather than where the others keep theirs. Its wrapper is the evidence,
        // and React Native is the one runtime told apart inside it, from files
        // rather than load commands — see `isReactNative`.
        //
        // The executable is still named — not read: nothing here decides on its
        // load commands — so its SDK can be. The inner bundle is a flat iOS layout,
        // binary at its root, and `infoPlist` is that inner bundle's.
        let fm = FileManager.default
        if isiOSAppOnMac {
            var binary: URL?
            if let name = infoPlist["CFBundleExecutable"] as? String, !name.isEmpty {
                let url = bundleURL.appendingPathComponent("WrappedBundle").appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { binary = url }
            }
            return Reading(
                runtime: Self.isReactNative(wrappedBundle: bundleURL.appendingPathComponent("WrappedBundle"))
                    ? .reactNative : .iOSApp,
                frameworks: [], binary: binary)
        }

        let contents = bundleURL.appendingPathComponent("Contents")
        let frameworksDirectory = contents.appendingPathComponent("Frameworks")
        let frameworkNames = (try? fm.contentsOfDirectory(atPath: frameworksDirectory.path)) ?? []

        // The executable is read once, here, and both answers come out of that one
        // list. It is read even for the bundles the layout rules settle on their
        // own — an Electron app's shell links AppKit like any other — because the
        // read costs about 0.2ms and asking twice would cost more.
        let executable = executableURL(bundleAt: bundleURL, infoPlist: infoPlist, fm: fm)
        let image = executable.flatMap(images.image)
        let libraries = executable.flatMap(linkedLibraries)
        let frameworks = libraries.map(Self.frameworks(in:)) ?? []
        func reading(_ runtime: AppRuntime?) -> Reading {
            Reading(runtime: runtime, frameworks: frameworks, binary: executable)
        }

        if followingNestedBundle,
           let interface = DesktopBundle.delegatedInterface(
            in: contents, info: infoPlist, linkedLibraries: linkedLibraries, images: images) {
            return Reading(runtime: .electron, frameworks: Self.frameworks(in: interface.libraries),
                           binary: interface.executable)
        }

        // Keep Chromium as a component when the entry belongs to a Qt app.
        let engine = DesktopBundle(contents: contents, info: infoPlist, frameworks: frameworkNames,
                                   executable: executable, libraries: libraries)?.engine(images: images)?.runtime
        if engine == .electron { return reading(.electron) }

        if frameworkNames.contains("FlutterMacOS.framework") { return reading(.flutter) }

        // Qt before the Chromium rule below, deliberately: CapCut ships BOTH the Qt
        // frameworks and `Chromium Embedded Framework.framework`, and Qt is the one
        // drawing its windows — CEF is embedded inside it.
        if frameworkNames.contains(where: isQtComponent) { return reading(.qt) }

        // A Python app drawing with Qt through PyQt. Its Qt is inside the binding's
        // own directory, not where the rule above looks: PyInstaller (Picard,
        // Electrum) puts `PyQt6/` beside `Python.framework` in Frameworks, and
        // Briefcase (Anki) puts it among the app's packages in Resources. Gated on
        // `Python.framework`, which all three ship and which is a name already in
        // the listing, so a bundle without Python pays nothing; one with it pays
        // at most four `stat`s.
        if frameworkNames.contains("Python.framework"), shipsPyQt(contents: contents, frameworkNames: frameworkNames, fm: fm) {
            return reading(.qt)
        }

        if isJavaBundle(contents: contents, infoPlist: infoPlist, fm: fm) { return reading(.java) }

        if engine == .chromium { return reading(.chromium) }

        // Everything left is decided by what the binary links, so an unreadable one
        // ends the enquiry — including for the launcher-stub retry below, which is
        // deliberately reachable only from a *successful* read that proved nothing.
        // A declared executable that is missing or cannot be read is the case this
        // file has always failed closed on, and reading a different file instead
        // would be the guess it refuses to make.
        guard let libraries else { return reading(nil) }

        // MyGo. Nothing above can see it and nothing below would name it: the
        // bundle holds one Go binary, an icon and a plist, and the binary links
        // libSystem, libresolv, CoreFoundation and Security — AppKit and WebKit are opened
        // with `dlopen` at run time, which is how MyGo builds without cgo. So the
        // link rules below leave it unlabelled, which is where it sat before this
        // rule existed.
        //
        // The evidence is the module list Go records in every binary it links,
        // `dep github.com/egoist/mygo v0.2.14`: the toolchain's statement of what
        // went into the build, in a section `MachOImports` locates while parsing
        // the load commands. A binary Go did not link has no such section, so for
        // every other app the scan pays a `nil` check on a parse already made
        // (it passes its memo of the load commands as the reader).
        //
        // Placed above the link rules rather than among the unlabelled leftovers
        // so it does not depend on MyGo's no-cgo build staying true of every app:
        // `mygo build` forces `CGO_ENABLED=0`, but an app built with a plain
        // `go build` and cgo on may pull in a dependency that links AppKit,
        // without being any less MyGo — and the native rule would claim it first.
        if let executable, let modules = goBuildInfo(executable),
           let runtime = goRuntime(modules, image: image) {
            return reading(runtime)
        }

        // A C string selects a candidate, never a Rust framework. Source
        // browsers can carry paths, crate versions and even example type names.
        if let executable, let matches = markers(executable) {
            let crates = RustSourceLocations.confirmed(in: image, candidates: matches, constants: constants) { image in
                // Older cargo-bundle packages can lack window-runtime paths.
                // The current image must already have versioned core locations.
                // A separate version lookup can only veto that proof.
                infoPlist["LSRequiresCarbon"] as? Bool == true
                    && infoPlist["CSResourcesFileMapped"] as? Bool == true
                    && MachOImports.links(libraries, framework: "WebKit")
                    && (carriesTauriCrate?(bundleURL) ?? (RuntimeVersion.read(
                        .tauri, bundleAt: bundleURL, scanningBinaries: true, pinned: image) != nil))
            }
            // The packaged runner has an app.json, even for a Rust app
            // without compiled TSX. The standalone runner also needs the
            // macOS backend and its specific run_app assertion.
            if crates.contains(.nshCore),
               crates.contains(.nshPlatform)
                || fm.fileExists(atPath: contents.appendingPathComponent("Resources/nsh/app.json").path) {
                return reading(.nsh)
            }
            if crates.contains(.tauri), MachOImports.links(libraries, framework: "WebKit") {
                return reading(.tauri)
            }
            if crates.isSuperset(of: [.gpui, .egui]) { return reading(nil) }
            if crates.contains(.gpui) { return reading(.gpui) }
            if crates.contains(.egui) { return reading(.egui) }
            // Blood 0.0.25 pkg/ui/mac/shell_mac.m and the compiler runtime.
            // A Blood library alone says nothing about the windowing stack.
            if frameworks.contains(.appKit), matches.isSuperset(of: [.bloodWindow, .bloodRuntime]) {
                return reading(.blood)
            }
        }

        // Mac Catalyst and native, both read off the load commands in hand.
        //
        // The framework set is handed in rather than recomputed inside, and the
        // reason is measured rather than assumed: this line is where every app the
        // layout rules did not settle arrives, which is most of a library — 91 of
        // the 161 bundles on the machine this was written on (86 native, 1
        // catalyst, 4 unlabelled). The version that recomputed it here cost +15ms
        // on that sweep and +6ms on a 60-app one, against +0.4ms for the retry
        // below. `frameworks(in:)` is three substring scans over a load-command
        // list that runs to hundreds of entries, which is cheap once per bundle and
        // is not free twice.
        if let verdict = linkVerdict(libraries, frameworks: frameworks, binary: executable) { return verdict }

        // The declared executable answered nothing — and for one shape that is
        // because it is not the app. Audacity's `CFBundleExecutable` is `Wrapper`,
        // a 70 KB launcher that links libSystem and nothing else; it sets the dylib
        // search path and executes `Contents/MacOS/Audacity`, which is where the
        // AppKit link is. Every rule above was correct about the file it was
        // pointed at, and none of them was looking at the app.
        //
        // The retry reads the binary *named after the bundle*, which is positive
        // evidence rather than a search: `Contents/MacOS` is otherwise full of
        // helpers and command-line tools — LibreOffice keeps ten beside `soffice`
        // — and adopting any of their load commands would attribute a subprocess's
        // runtime to its host. Nested apps have the same ownership boundary.
        //
        // Which also fixes the shape and not the class, so: LibreOffice itself is
        // still unlabelled after this. Its launcher is the same 53 KB shape as
        // Audacity's, but its payload is `Contents/Frameworks/libmergedlo.dylib`,
        // not a binary beside the stub, and no rule here reads a dylib. Xcode's
        // debug-dylib builds (`<Name>.debug.dylib` beside a `<Name>` stub) miss for
        // the same reason and then miss again, since there the declared executable
        // *is* the one named after the bundle.
        //
        // It cannot recurse. The sibling is a file, not a bundle, so nothing
        // re-enters `read`; the guard against the declared executable's own path
        // means no binary is read twice; and only the link-based rules are retried,
        // never the Rust records. A launcher’s sibling need not be responsible
        // for the UI. Keep that fallback limited to its system links.
        //
        // Cost is a `stat` for the bundles that would otherwise have gone
        // unlabelled — 4 of 161 on one machine here, 3 of 60 on another — and one
        // more `linkedLibraries` call for the few that have the file. Nothing at
        // all for the rest: a bundle that reached a verdict returned above. The
        // read is bounded by the load-command region rather than by file size, so
        // Audacity's 21 MB payload measured 0.12ms, and the whole-library sweep is
        // indistinguishable from the sweep before this existed.
        //
        // claim-lint:allow-machine-state — those two ratios ARE the measurement
        // being reported (how many bundles pay for the extra read), not evidence
        // for a claim about any app, so there is nothing here for a reader to
        // re-derive independently. Sampled on two machines for exactly that
        // reason: one number would have read as a property of the world.
        if let payload = payloadNamedAfterTheBundle(
            bundleAt: bundleURL, declaredExecutable: executable, fm: fm),
           let payloadLibraries = linkedLibraries(payload),
           let verdict = linkVerdict(payloadLibraries, frameworks: Self.frameworks(in: payloadLibraries),
                                     binary: payload) {
            return verdict
        }

        return reading(nil)
    }

    /// The verdict a load-command list settles on its own, or nil where it settles
    /// nothing. Split out so the launcher-stub retry reaches the same two rules the
    /// declared executable does, from one copy.
    private static func linkVerdict(
        _ libraries: Set<String>, frameworks: LinkedFrameworks, binary: URL?
    ) -> Reading? {
        // Mac Catalyst apps link the iOS frameworks shipped under /System/iOSSupport.
        if libraries.contains(where: { $0.contains("/System/iOSSupport/") }) {
            return Reading(runtime: .catalyst, frameworks: frameworks, binary: binary)
        }
        // Native covers anything drawing through Apple's own frameworks, including
        // an app that renders its whole interface itself on top of them. GPUI and
        // egui used to land here for that reason; they are named above now, from
        // their crate paths, and `frameworks` still carries the link detail for
        // any custom renderer no rule names.
        if frameworks.contains(.appKit) || frameworks.contains(.swiftUI) {
            return Reading(runtime: .native, frameworks: frameworks, binary: binary)
        }
        return nil
    }

    /// `Contents/MacOS/<bundle name>`, when that is a real file and not the
    /// executable the plist already named.
    ///
    /// The name comes from the bundle on disk rather than from `CFBundleName`,
    /// which is a display string a vendor may localize or leave off entirely; the
    /// payload beside a launcher is named after the bundle the packager built. The
    /// cost of that choice, stated because it is invisible: a bundle the user
    /// renamed in Finder loses the retry and goes back to unlabelled.
    ///
    /// A directory is refused. `Contents/MacOS/<name>.app` — the nested-bundle
    /// location — normally cannot collide here because the extension makes the
    /// names differ, but `Foo.app.app` is enough to defeat that reasoning
    /// (`deletingPathExtension` yields `Foo.app`), so the guard is load-bearing
    /// rather than defensive. It follows symlinks, which is why a link to a
    /// directory is refused too.
    private static func payloadNamedAfterTheBundle(
        bundleAt bundleURL: URL, declaredExecutable: URL?, fm: FileManager
    ) -> URL? {
        let name = bundleURL.deletingPathExtension().lastPathComponent
        guard !name.isEmpty else { return nil }
        let url = bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        // Asked last, of a file that exists: identity costs two more trips to the
        // filesystem, and there is nothing to compare until there is a candidate.
        guard !isTheSameFile(url, declaredExecutable) else { return nil }
        return url
    }

    /// Whether two paths name one file — asked so the retry never re-reads the
    /// binary the plist already named.
    ///
    /// Comparing the two paths as strings is not enough, and neither near-miss is
    /// exotic. `/Applications` and `/tmp` are both case-*insensitive* by default, so
    /// a bundle named `Ghostty.app` declaring `ghostty` has one binary and two
    /// spellings of it — and that spelling is the house style of cargo-bundled
    /// apps, five of which are installed on the machine this was written on. A
    /// symlink does the same thing with two genuinely different names; LibreOffice
    /// ships three in `Contents/MacOS`. Both defeat a `==` and neither defeats
    /// `fileExists`, so the retry would open and parse the same Mach-O twice — for
    /// the whole population of apps this cannot help, since those are exactly the
    /// ones that reach it.
    ///
    /// Each is asked of the path a symlink resolves to, and then of the file
    /// itself: `fileResourceIdentifier` is read for the link rather than through it
    /// — a symlink and its target come back as two different files — so resolving
    /// first is what makes the second name compare equal. The identifier then
    /// settles the case-only pairs, and settles them per volume: on a
    /// case-*sensitive* one, where `foo` and `Foo` really are two files, the retry
    /// still happens and is still right. An unreadable identifier falls back to
    /// allowing the retry — one wasted read is the harmless direction.
    private static func isTheSameFile(_ lhs: URL, _ rhs: URL?) -> Bool {
        guard let rhs else { return false }
        let left = lhs.resolvingSymlinksInPath()
        let right = rhs.resolvingSymlinksInPath()
        if left.path == right.path { return true }
        guard let leftID = (try? left.resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier,
              let rightID = (try? right.resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier
        else { return false }
        return leftID.isEqual(rightID)
    }

    /// Only a proven delegate owns the interface version. The enclosing
    /// bundle retains all update metadata.
    public static func interfaceBundle(at bundleURL: URL) -> URL {
        let images = Images()
        let contents = bundleURL.appendingPathComponent("Contents")
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any],
              let delegate = DesktopBundle.delegatedInterface(
                in: contents, info: info, linkedLibraries: images.linkedLibraries, images: images)
        else { return bundleURL }
        return delegate.contents.deletingLastPathComponent()
    }

    /// These layouts previously excluded the built-in MyGo and NSH feeds.
    /// Tightening the display rules must never turn a badge correction into
    /// permission to contact a new feed. Keep the exclusions at the protocol
    /// boundary, separate from the evidence needed to display a badge.
    static func permitsBundledFeed(at bundle: URL) -> Bool {
        let fm = FileManager.default
        let contents = bundle.appendingPathComponent("Contents")
        func competingPackage(_ root: URL, _ names: [String]) -> Bool {
            if names.contains(where: { $0.hasSuffix(" Framework.framework") ||
                $0 == "FlutterMacOS.framework" || isQtComponent($0) }) { return true }
            if ["Resources/app.asar", "Resources/app-update.yml", "Resources/app/package.json"]
                .contains(where: { fm.fileExists(atPath: root.appendingPathComponent($0).path) }) { return true }
            if names.contains("Python.framework"), shipsPyQt(contents: root, frameworkNames: names, fm: fm) {
                return true
            }
            let info = NSDictionary(contentsOf: root.appendingPathComponent("Info.plist")) as? [String: Any]
            return isJavaBundle(contents: root, infoPlist: info ?? [:], fm: fm)
        }
        let frameworks = contents.appendingPathComponent("Frameworks")
        let names = try? fm.contentsOfDirectory(atPath: frameworks.path)
        guard !competingPackage(contents, names ?? []) else { return false }
        // The previous wrapper rule only applied with no outer frameworks
        // and one app directory in MacOS. Do not expand this exclusion.
        guard names?.isEmpty ?? !fm.fileExists(atPath: frameworks.path) else { return true }
        let macOS = contents.appendingPathComponent("MacOS")
        let children = ((try? fm.contentsOfDirectory(atPath: macOS.path)) ?? []).filter { name in
            var directory: ObjCBool = false
            return name.hasSuffix(".app")
                && fm.fileExists(atPath: macOS.appendingPathComponent(name).path, isDirectory: &directory)
                && directory.boolValue
        }
        guard children.count == 1, let name = children.first else { return true }
        let child = macOS.appendingPathComponent(name).appendingPathComponent("Contents")
        // The old wrapper check followed links for this veto. A linked
        // native app is harmless, while a linked Electron package still
        // excludes the feed. Neither child supplies the host's identity.
        let inner = try? fm.contentsOfDirectory(atPath: child.appendingPathComponent("Frameworks").path)
        return !competingPackage(child, inner ?? [])
    }

    /// The engine frameworks a React Native iOS app can ship: React itself, as
    /// `React.framework`, when the app is built on React Native's precompiled core
    /// (opt-in from 0.81; Hy Translate, an Expo build, ships it); and Hermes under both the name
    /// it had through RN 0.81 and the one 0.82 gave it (`hermes-engine.podspec`).
    static let reactNativeEngines = ["React.framework", "hermes.framework", "hermesvm.framework"]

    /// The names the app's own entry bundle has at the bundle root:
    /// `main.jsbundle` from React Native's build script (`BUNDLE_NAME="main"` in
    /// `react-native-xcode.sh`), which current `expo-updates` embeds too
    /// (`EmbeddedUpdate.swift`); and `app.bundle`, which older managed Expo apps
    /// built the classic way embed (`EXUpdatesLegacyUpdate.m` at `sdk-46`).
    static let reactNativeEntryBundles = ["main.jsbundle", "app.bundle"]

    /// Whether a wrapped iOS app's interface is React Native: an engine framework
    /// *and* the app's own entry bundle at the bundle root.
    ///
    /// The engine alone is not enough. Aqara Home ships `hermes.framework` for the
    /// device plugins it loads from its own `RN/ios_base/base.bundle`, while the app
    /// around them is native and has no entry bundle at its root — the same
    /// "something is bundled, but it is not what draws the app" trap Docker was for
    /// Electron (#208).
    ///
    /// The entry bundle has to be a file: a JavaScript bundle is one, while a
    /// resource bundle a native app happens to call `app.bundle` is a directory.
    ///
    /// The entry bundle is checked first because it is the one a non-RN app lacks:
    /// those apps stop after one `stat` per name.
    static func isReactNative(wrappedBundle: URL) -> Bool {
        let fm = FileManager.default
        guard reactNativeEntryBundles.contains(where: {
            var isDirectory: ObjCBool = false
            return fm.fileExists(atPath: wrappedBundle.appendingPathComponent($0).path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }) else { return false }
        let frameworks = wrappedBundle.appendingPathComponent("Frameworks")
        return reactNativeEngines.contains {
            fm.fileExists(atPath: frameworks.appendingPathComponent($0).path)
        }
    }

    /// Which of Apple's UI frameworks appear in a load-command list.
    static func frameworks(in libraries: Set<String>) -> LinkedFrameworks {
        var found: LinkedFrameworks = []
        if MachOImports.links(libraries, framework: "AppKit") { found.insert(.appKit) }
        if MachOImports.links(libraries, framework: "SwiftUI") { found.insert(.swiftUI) }
        if MachOImports.links(libraries, framework: "UIKit") { found.insert(.uiKit) }
        return found
    }

    /// `QtCore.framework`, `QtWidgets.framework`, `libQt6Core.dylib` — Qt is
    /// deployed either as frameworks or as dylibs depending on how `macdeployqt`
    /// was run, and both spellings live in `Contents/Frameworks`.
    /// The Python bindings for Qt this recognises, by the directory they install.
    static let pyQtPackages = ["PyQt6", "PyQt5"]

    /// Whether a Python app ships PyQt: in `Contents/Frameworks` (already listed),
    /// or in `Contents/Resources` or its `app_packages`. A directory, since that is
    /// what a Python package is.
    private static func shipsPyQt(contents: URL, frameworkNames: [String], fm: FileManager) -> Bool {
        if pyQtPackages.contains(where: frameworkNames.contains) { return true }
        for parent in ["Resources", "Resources/app_packages"] {
            for package in pyQtPackages {
                var isDirectory: ObjCBool = false
                let path = contents.appendingPathComponent("\(parent)/\(package)").path
                if fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue { return true }
            }
        }
        return false
    }

    /// Rust panic locations identify a workspace crate or its versioned Cargo
    /// directory immediately above src/. A name prefix alone also matches assets,
    /// checkout directories and unrelated crates such as gpui-demo.
    static func containsCratePath(_ strings: Data, _ name: String, source: String = "") -> Bool {
        strings.withUnsafeBytes { containsCratePath($0, name, source: source) }
    }

    static func containsCratePath(
        _ raw: UnsafeRawBufferPointer, _ name: String, source: String = "", carried: Int = 0
    ) -> Bool {
        crateSource(raw, name, source: source, carried: carried) != nil
    }

    struct CrateSource {
        let file: String
        let version: String?
    }

    static func crateSource(
        _ raw: UnsafeRawBufferPointer, _ name: String, source: String = "", carried: Int = 0
    ) -> CrateSource? {
        let needle = Array(name.utf8)
        guard let base = raw.baseAddress else { return nil }
        var offset = 0
        while offset < raw.count,
              let hit = memmem(base + offset, raw.count - offset, needle, needle.count) {
            let start = base.distance(to: UnsafeRawPointer(hit))
            offset = start + needle.count
            // Cargo also emits workspace-relative paths at the start of a C string.
            guard start == 0 || raw[start - 1] == 0 || raw[start - 1] == UInt8(ascii: "/") else { continue }
            let limit = Int(PATH_MAX)
            let lower = max(0, start - limit)
            let upper = min(raw.count, start + limit)
            guard let end = raw[offset..<upper].firstIndex(of: 0),
                  let slash = raw[offset..<end].firstIndex(of: UInt8(ascii: "/")) else { continue }
            let begin = raw[lower..<start].lastIndex(of: 0).map { $0 + 1 } ?? lower
            // The beginning of a carried window may still be part of a URL.
            guard (begin > 0 || carried == 0), end - begin < limit else { continue }
            let prefix = String(decoding: raw[begin..<start], as: UTF8.self)
            guard !prefix.hasPrefix("//"), !prefix.contains(":"),
                  !prefix.contains(/[\s="'(<\[\x60]\/\//) else { continue }
            let suffix = String(decoding: raw[offset..<slash], as: UTF8.self)
            var version = suffix[...]
            if name == "gpui" {
                for fork in ["-pre", "-fast"] where suffix == fork || suffix.hasPrefix(fork + "-") {
                    version = suffix.dropFirst(fork.count)
                }
            }
            // Repeated separators inside a local path, including just before
            // src, are preserved in rustc panic locations.
            var file = String(decoding: raw[slash..<end], as: UTF8.self)
                .replacing(/\/{2,}/, with: "/")[...]
            var registryVersion: String?
            if version.wholeMatch(of: /-[0-9a-f]{16}/) != nil {
                // Cargo git dependencies can be workspace roots themselves.
                // Require the checkout directory and revision, not just a hex suffix.
                guard prefix.replacing(/\/{2,}/, with: "/").hasSuffix("/git/checkouts/"),
                      let revision = file.prefixMatch(of: /\/[0-9a-f]{7,40}\//) else { continue }
                file = file.dropFirst(revision.0.count - 1)
            } else if !version.isEmpty {
                guard version.wholeMatch(of: /-[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.+-]+)?/) != nil else { continue }
                registryVersion = String(version.dropFirst())
            }
            let expected = "/src/" + source
            // Only the nearest src/ can own this file. For example, a
            // vendored tauri-runtime-wry below tauri/src/ is not Tauri core.
            // Count aliases of the same source as one file.
            guard file.hasPrefix("/src/"), file.hasSuffix(".rs"),
                  !file.dropFirst(4).contains("/src/"), !file.contains("/../") else { continue }
            let normalized = "/" + file.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
            guard expected.hasSuffix("/") ? normalized.hasPrefix(expected) : normalized == expected else { continue }
            return CrateSource(file: normalized, version: registryVersion)
        }
        return nil
    }

    private static func isQtComponent(_ name: String) -> Bool {
        (name.hasPrefix("Qt") && name.hasSuffix(".framework"))
            || (name.hasPrefix("libQt") && name.hasSuffix(".dylib"))
    }

    /// A JVM app ships the runtime it needs. `Java`/`runtime` are the `jpackage`
    /// and legacy `JavaAppLauncher` layouts; `jbr` is JetBrains' bundled runtime.
    private static func isJavaBundle(contents: URL, infoPlist: [String: Any], fm: FileManager) -> Bool {
        for directory in ["Java", "runtime", "jbr"] {
            var isDirectory: ObjCBool = false
            let path = contents.appendingPathComponent(directory).path
            if fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue { return true }
        }
        let executable = infoPlist["CFBundleExecutable"] as? String
        return executable == "JavaAppLauncher" || executable == "JavaApplicationStub"
    }

    /// The bundle's main executable: `CFBundleExecutable` where the packager wrote
    /// one, and the bundle's own base name where it did not.
    ///
    /// The key is documented as required and is normally there — Xcode writes it.
    /// The fallback exists because shipping apps get away without it: Meta's
    /// `Muse.app` (`com.meta.endo`, 2026-09-18) has no `CFBundleExecutable` at all,
    /// launches fine, and `codesign -dv` names `Contents/MacOS/Muse`. Requiring the
    /// key there cost the whole reading — no binary means no load commands, so the
    /// runtime, the linked frameworks and the SDK all came back empty.
    ///
    /// The fallback is the *directory's* base name, not `CFBundleName`, which is
    /// what CFBundle itself was measured doing: given `Dir.app` whose plist says
    /// `CFBundleName = Named` and whose `MacOS` holds both files,
    /// `Bundle.executableURL` answers `Dir`; delete `Dir` and leave `Named` and it
    /// answers nil rather than switching. Apple documents the key as required and
    /// documents no fallback, so that rule is an observation of this machine's
    /// CFBundle, not a promise — which is why `fileExists` still has the last word
    /// on both paths.
    static func executableURL(bundleAt bundleURL: URL, infoPlist: [String: Any], fm: FileManager) -> URL? {
        let macOS = bundleURL.appendingPathComponent("Contents/MacOS")
        let declared = (infoPlist["CFBundleExecutable"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = declared ?? bundleURL.deletingPathExtension().lastPathComponent
        guard !name.isEmpty else { return nil }
        let url = macOS.appendingPathComponent(name)
        return fm.fileExists(atPath: url.path) ? url : nil
    }
}
