import Foundation

extension RuntimeComposition {

    /// A Chromium shell: nothing to report.
    ///
    /// What this runtime is made of is what the badge says. Google Chrome,
    /// Helium and Vivaldi each ship one `<product> Framework.framework` and draw
    /// their window chrome with Chromium's own toolkit, which leaves no second
    /// technology in the bundle. A CEF app's framework is the same engine as the
    /// badge's, so naming it (`Chromium Embedded Framework.framework` in
    /// Spotify) would repeat the badge in another spelling. CEF is only worth a
    /// line when something else draws the windows, and `qt(_:)` reports it there.
    ///
    /// What a CEF shell's own windows are is not in the bundle. Spotify's main
    /// binary links AppKit and ships CEF without linking it (CEF is loaded at
    /// run time), and its helpers (`Spotify Helper (Renderer).app` and the like)
    /// are the layout every CEF app has. An AppKit link says the shell can open
    /// a native window, not that it opens one, and every shell links AppKit.
    static func chromium(_ context: Context) -> [RuntimeComponent] {
        []
    }

    /// Electron: nothing to report.
    ///
    /// Whether a window is a `BrowserWindow` or a `WebContentsView` is decided
    /// by the app's JavaScript at run time, and neither is a bundle-level
    /// signal: both live in the one `Electron Framework.framework` every
    /// Electron app ships. Beside it VS Code, Claude and Notion carry only
    /// helper apps and the updater's `Squirrel`, `Mantle` and `ReactiveObjC`, and the JavaScript is a
    /// packed `app.asar` that is not searched here: a string found in it would
    /// be a guess at a call, not evidence of a window. Native add-ons (`.node`
    /// files) are not a UI technology either.
    static func electron(_ context: Context) -> [RuntimeComponent] {
        []
    }

    /// Facts about a separately packaged application. Nothing here enters the
    /// parent's badge, version, SDK, update eligibility or runtime filter.
    public enum EmbeddedApp: Hashable, Sendable {
        case electron
        case links(LinkedFrameworks)
    }

    /// Inspect direct children only when the detail is open. Framework helpers
    /// (including Chromium's renderers) are part of the parent's own engine.
    public static func embeddedApps(_ runtime: AppRuntime, bundleAt bundle: URL) -> [EmbeddedApp] {
        let owner = runtime == .electron ? AppRuntimeDetector.interfaceBundle(at: bundle) : bundle
        let contents = owner.appendingPathComponent("Contents")
        var found: [EmbeddedApp] = []
        var budget = 16
        for location in ["MacOS", "Helpers", "Resources"] {
            let directory = contents.appendingPathComponent(location)
            guard AppRuntimeDetector.DesktopBundle.contains(directory, in: contents),
                  let entries = FileManager.default.enumerator(
                    at: directory, includingPropertiesForKeys: [],
                    options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles])
            else { continue }
            for case let url as URL in entries.prefix(512) where url.pathExtension.lowercased() == "app" {
                guard budget > 0 else { return found }
                budget -= 1
                guard let child = AppRuntimeDetector.DesktopBundle.child(
                    at: url, in: contents, linkedLibraries: { MachOImports.linkedLibraries(at: $0) })
                else { continue }
                let evidence: EmbeddedApp
                if child.engine()?.runtime == .electron {
                    evidence = .electron
                } else {
                    guard runtime == .electron else { continue }
                    let frameworks = AppRuntimeDetector.frameworks(in: child.libraries)
                    guard !frameworks.isEmpty else { continue }
                    evidence = .links(frameworks)
                }
                if !found.contains(evidence) { found.append(evidence) }
            }
        }
        return found
    }
}
