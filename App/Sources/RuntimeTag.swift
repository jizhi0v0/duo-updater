import SwiftUI
import AppKit
import DuoUpdaterCore

/// A small coloured mark beside an app's name saying what it is built with —
/// Electron, Tauri, Qt, native, …
///
/// **Where a runtime has a mark of its own, this draws that mark**, not an
/// imitation of it: Electron, Tauri, Flutter, Qt and React Native are Simple
/// Icons artwork (`RuntimeArtwork`, which says why hand-drawn near-misses were replaced), a
/// single path in a 24-unit box filled with the runtime's hue. Chromium's disc,
/// MyGo's ring-in-a-square and NSH's arch-over-a-dot are drawn from geometry
/// here from their published geometry. The rest take SF
/// Symbols, including lettered squares for egui, Wails, NSGo, Fyne and Gio,
/// a bolt for GPUI, a drop for Blood, a steaming cup for Java and for the three
/// Apple-platform cases a device silhouette — a tablet and phone for Catalyst, a
/// phone for an iOS app, the Apple logo for native.
struct RuntimeTag: View {
    let runtime: AppRuntime
    /// The bundle the mark belongs to, read only when its detail is opened — the
    /// runtime's own version lives inside it. Nil where there is no real app behind
    /// the mark.
    var bundle: URL?
    /// Apple UI frameworks linked by the executable, shown for every runtime
    /// when the scan found evidence of linkage.
    var frameworks: LinkedFrameworks = []
    /// The SDK the same binary was linked against. Nil shows nothing.
    var buildSDK: BuildSDK?
    /// Edge of the square the mark is drawn in. The default suits a list row; the
    /// workbench's detail header sets it larger to sit beside a `.title2` name.
    var size: CGFloat = 12
    /// Whether clicking the mark opens the explanation.
    ///
    /// On everywhere it can be, and off in the workbench's sidebar list: a button
    /// inside a `List` row eats the click that would otherwise select the row, so
    /// an interactive mark there would make a 12pt patch of every row refuse to
    /// select the app it belongs to.
    var interactive: Bool = true

    private struct Target: Equatable {
        let runtime: AppRuntime
        let bundle: URL?
        let frameworks: LinkedFrameworks
        let buildSDK: BuildSDK?
    }

    private var target: Target {
        Target(runtime: runtime, bundle: bundle, frameworks: frameworks, buildSDK: buildSDK)
    }

    @State private var presentation: Presentation?

    private struct Presentation: Identifiable {
        let id = UUID()
        let target: Target
    }

    var body: some View {
        if interactive {
            Button { presentation = Presentation(target: target) } label: { mark }
                .buttonStyle(.borderless)
                .help(Self.clickHelp(runtime))
                .accessibilityLabel(Self.help(runtime))
                .popover(item: $presentation, arrowEdge: .bottom) { item in
                    Detail(target: item.target).id(item.id)
                }
                .onChange(of: target) { presentation = nil }
                // A popover anchors to a point in the window, not to the row that
                // opened it — so once the list scrolls, it hangs over whatever has
                // slid into that spot, which here is the sticky search field. AppKit
                // closes a transient popover on an outside *click*, and a scroll is
                // not one.
                //
                // Watched from the mark's own frame rather than from the list's
                // scroll offset: the offset has to cross two view boundaries by
                // preference and environment to get here, and it did not survive the
                // trip. Its own geometry is a fact this view can see for itself, and
                // it works in any container — the workbench sidebar included.
                .background(
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.frame(in: .global).minY) {
                            presentation = nil
                        }
                    }
                )
        } else {
            mark
                .help(Self.help(runtime))
                .accessibilityLabel(Self.help(runtime))
        }
    }

    private var mark: some View {
        RuntimeMark(runtime: runtime, size: size)
            .foregroundStyle(Self.tint(runtime).opacity(Self.intensity))
            // A 12pt glyph is a 12pt hit target. Padding the tappable area without
            // padding the drawing keeps the row's spacing while making the thing
            // clickable on the first try.
            .padding(3)
            .contentShape(Rectangle())
            .padding(-3)
    }

    // Keep asynchronous results inside a single presentation. A reused workbench
    // header can change bundles without moving, and a reopened bundle may have
    // been updated in place since the last click.
    private struct Detail: View {
        let target: Target
        @State private var version: String?
        @State private var components: [RuntimeComponent] = []

        var body: some View {
            RuntimeTag(runtime: target.runtime, bundle: target.bundle,
                       frameworks: target.frameworks, buildSDK: target.buildSDK)
                .detailContent(components: components, version: version)
                .task {
                    guard let bundle = target.bundle else { return }
                    let runtime = target.runtime
                    let result = await Task.detached(priority: .utility) {
                        (RuntimeVersion.read(runtime, bundleAt: bundle, scanningBinaries: true),
                         RuntimeComposition.read(runtime, bundleAt: bundle))
                    }.value
                    guard !Task.isCancelled else { return }
                    (version, components) = result
                }
        }
    }

    struct DetailRow {
        enum Kind {
            case interface, linked, bundled, sdk
        }
        let kind: Kind
        let value: String

        var title: String {
            switch kind {
            case .interface: String(localized: "Typical interface", table: "RuntimeDetails")
            case .linked: String(localized: "Linked Apple frameworks", table: "RuntimeDetails")
            case .bundled: String(localized: "Bundled components", table: "RuntimeDetails")
            case .sdk: String(localized: "Build SDK", table: "RuntimeDetails")
            }
        }
    }

    func detailRows(components: [RuntimeComponent]) -> [DetailRow] {
        var rows: [DetailRow] = []
        if let description = Self.typicalInterface(runtime) {
            rows.append(DetailRow(kind: .interface, value: description))
        }
        let names = frameworks.names
        if !names.isEmpty {
            rows.append(DetailRow(kind: .linked, value: ListFormatter.localizedString(byJoining: names)))
        }
        if !components.isEmpty {
            rows.append(DetailRow(kind: .bundled, value: ListFormatter.localizedString(byJoining: components.map(\.name))))
        }
        if let buildSDK {
            rows.append(DetailRow(kind: .sdk, value: "\(buildSDK.platform.displayName) \(buildSDK.version)"))
        }
        return rows
    }

    func detailContent(components: [RuntimeComponent], version: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                RuntimeMark(runtime: runtime, size: 28)
                    .foregroundStyle(Self.tint(runtime).opacity(Self.intensity))
                    .accessibilityHidden(true)
                Text(Self.displayName(runtime))
                    .font(.headline)
                    .fixedSize()
                if let version, !version.isEmpty {
                    Text(verbatim: version)
                        .font(.subheadline).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(version)
                }
            }
            .accessibilityElement(children: .combine)
            let rows = detailRows(components: components)
            if !rows.isEmpty { Divider() }
            ForEach(rows, id: \.kind) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(row.value)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .lineLimit(nil)
        .padding(14)
        .frame(width: 340, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The width the mark claims, for a caller budgeting row space before layout.
    static func width(at size: CGFloat = 12) -> CGFloat { size }

    /// How much of the hue to actually paint.
    ///
    /// At full strength the marks won the row: a saturated blue laptop next to
    /// "Xcode" pulled the eye before the name did, which inverts what the row is
    /// for. Held against the row's own background at 12pt, 0.68 is where they stop
    /// competing with the name and still read as their colour — the value is a
    /// floor as much as a ceiling, since below about 0.55 the cyan and the green
    /// wash out on a light background, where opacity blends toward white rather
    /// than toward black.
    private static let intensity: Double = 0.68

    /// One hue per runtime, so a glance down the list separates them before any
    /// shape is read. The first cut was all-gray and the complaint was immediate:
    /// visible, but not noticeable.
    ///
    /// System colors rather than brand hex, because these have to survive both
    /// appearances — rendered on a 0.13 grey and on a 0.97 grey, hand-picked brand
    /// values either glare or wash out, while the system set is defined for both.
    /// Brand fidelity is followed where it survives that (Electron's teal, Qt's
    /// green, Flutter's light blue, Java's coffee) and dropped where it does not:
    /// Tauri's yellow is illegible on white, so it takes the orange next to it.
    /// MyGo's is Go's cyan, which Flutter and Electron already hold between them,
    /// so it takes pink — the hue no other runtime is near. React's cyan is taken
    /// the same way, so React Native takes the mint beside it. Wails keeps its own
    /// red. That leaves no system hue unused that survives both appearances —
    /// yellow is out for Tauri's reason — so GPUI shares Chromium's blue (Zed's
    /// own colour) and egui shares Tauri's orange (Rust's), told apart by shape.
    /// NSH's own mark is lime green, so it shares Qt's green the same way.
    ///
    /// Native is the one neutral, and it can afford to be: its mark is a solid
    /// Apple glyph, which carries at grey where a thin outline did not. That
    /// leaves blue where it belongs, on Chromium's own disc.
    static func tint(_ runtime: AppRuntime) -> Color {
        switch runtime {
        case .electron:  return .teal
        case .tauri:     return .orange
        case .mygo:      return .pink
        case .wails:     return .red
        case .nsgo:      return .indigo
        case .fyne:      return .purple
        case .gio:       return .teal
        case .gpui:      return .blue
        case .egui:      return .orange
        case .blood:     return .red
        case .nsh:       return .green
        case .flutter:   return .cyan
        case .qt:        return .green
        case .java:      return .brown
        case .chromium:  return .blue
        case .catalyst:  return .purple
        case .iOSApp:    return .indigo
        case .reactNative: return .mint
        case .native:    return .gray
        }
    }

    /// What the runtime is called. Product names stay in Latin script in every
    /// language — they are what the vendor calls the thing, and a translated
    /// "Electron" would be a different word from the one in every document about
    /// it. Only the two that are descriptions rather than names get localized.
    static func displayName(_ runtime: AppRuntime) -> String {
        switch runtime {
        case .electron:  return "Electron"
        case .tauri:     return "Tauri"
        case .mygo:      return "MyGo"
        case .wails:     return "Wails"
        case .nsgo:      return "NSGo"
        case .fyne:      return "Fyne"
        case .gio:       return "Gio"
        case .gpui:      return "GPUI"
        case .egui:      return "egui"
        case .blood:     return "Blood"
        case .nsh:       return "NSH"
        case .flutter:   return "Flutter"
        case .qt:        return "Qt"
        case .java:      return "Java"
        case .chromium:  return "Chromium"
        case .catalyst:  return "Mac Catalyst"
        case .iOSApp:    return String(localized: "iOS App", comment: "Runtime mark: an iPhone/iPad app running on Apple silicon")
        case .reactNative: return "React Native"
        case .native:    return String(localized: "Native", comment: "Runtime mark: a native Mac app built with AppKit or SwiftUI")
        }
    }

    /// The hover text where the mark is clickable, following the pattern the other
    /// click-for-detail badges in the row use.
    static func clickHelp(_ runtime: AppRuntime) -> String {
        String(localized: "\(displayName(runtime)) — click for details")
    }

    /// The stand-in for runtimes without a vendor mark here. Nil for the
    /// rest, which draw their own artwork.
    static func symbol(_ runtime: AppRuntime) -> String? {
        switch runtime {
        case .java:      return "cup.and.saucer.fill"   // see RuntimeArtwork: no usable Java mark
        case .catalyst:  return "ipad.and.iphone"
        case .iOSApp:    return "iphone"
        case .native:    return "applelogo"  // Apple's own frameworks, Apple's own glyph
        case .gpui:      return "bolt.fill"       // see RuntimeArtwork: no mark of its own
        case .egui:      return "e.square.fill"
        case .blood:     return "drop.fill"
        case .wails:     return "w.square.fill"   // its logo is illegible at 12pt; see RuntimeArtwork
        case .nsgo:      return "n.square.fill"
        case .fyne:      return "f.square.fill"
        case .gio:       return "g.square.fill"
        case .electron, .tauri, .mygo, .nsh, .flutter, .qt, .chromium, .reactNative: return nil
        }
    }

    /// Typical capabilities only. Neither linkage nor bundled components tell
    /// us how a particular window is drawn.
    private static func typicalInterface(_ runtime: AppRuntime) -> String? {
        switch runtime {
        case .electron: String(localized: "Web content rendered by the bundled Chromium engine.", table: "RuntimeDetails")
        case .tauri, .wails: String(localized: "Web content shown in the system WebView.", table: "RuntimeDetails")
        case .mygo: String(localized: "Web content in the system WebView or a custom-drawn interface.", table: "RuntimeDetails")
        case .fyne, .gio, .gpui, .egui, .flutter: String(localized: "Controls drawn by the framework itself.", table: "RuntimeDetails")
        case .blood, .nsgo: String(localized: "Native desktop interface.", table: "RuntimeDetails")
        case .nsh: String(localized: "Native AppKit controls or a custom interface drawn by GPUI.", table: "RuntimeDetails")
        case .qt: String(localized: "Qt can draw controls with Qt Widgets or Qt Quick.", table: "RuntimeDetails")
        case .chromium: String(localized: "Web content rendered by Chromium.", table: "RuntimeDetails")
        case .catalyst: String(localized: "Native iOS controls adapted for the Mac with Mac Catalyst.", table: "RuntimeDetails")
        case .iOSApp: String(localized: "An iPhone or iPad interface running on Apple silicon.", table: "RuntimeDetails")
        case .reactNative: String(localized: "React Native maps interface elements to native iOS controls on Apple silicon.", table: "RuntimeDetails")
        case .native: String(localized: "Native Mac controls with AppKit or SwiftUI.", table: "RuntimeDetails")
        case .java: nil
        }
    }

    /// The tooltip — and, since the mark has no text, the only place the name of
    /// the runtime appears when it is not clicked. Every sentence therefore has to
    /// say it.
    static func help(_ runtime: AppRuntime) -> String {
        switch runtime {
        case .tauri, .mygo, .wails, .egui, .nsh: return displayName(runtime)
        case .electron:  return String(localized: "Built with Electron — it bundles its own copy of Chromium.")
        case .nsgo:      return String(localized: "Built with NSGo.")
        case .fyne:      return String(localized: "Built with Fyne.")
        case .gio:       return String(localized: "Built with Gio.")
        case .gpui:      return String(localized: "Built with GPUI — the Rust UI framework used by Zed.")
        case .blood:     return String(localized: "Built with Blood’s native UI library.")
        case .flutter:   return String(localized: "Built with Flutter.")
        case .qt:        return String(localized: "Built with Qt.")
        case .java:      return String(localized: "A Java app, shipping the runtime it needs.")
        case .chromium:  return String(localized: "Built on Chromium.")
        case .catalyst:  return String(localized: "An iPad app brought to the Mac with Mac Catalyst.")
        case .iOSApp:    return String(localized: "An iPhone or iPad app running on Apple silicon.")
        case .reactNative: return String(localized: "An iPhone or iPad app built with React Native, running on Apple silicon.")
        case .native:    return String(localized: "Links AppKit or SwiftUI. No more specific UI framework was identified.")
        }
    }
}

/// Draws one runtime's mark: its own artwork where there is any, an SF Symbol
/// where there is not.
///
/// The vendor paths are parsed once and cached. Parsing is cheap, but this view
/// appears on every row of a list that rebuilds on every scan, and re-parsing a
/// 2.4KB path to draw a 12pt glyph a hundred times over is the kind of waste that
/// never announces itself.
private struct RuntimeMark: View {
    let runtime: AppRuntime
    let size: CGFloat

    private static let cache: [AppRuntime: Path] = {
        var paths: [AppRuntime: Path] = [:]
        for runtime in AppRuntime.allCases {
            guard let data = RuntimeArtwork.pathData(for: runtime),
                  let segments = SVGPath.parse(data) else { continue }
            var path = Path()
            for segment in segments {
                switch segment {
                case .move(let point):        path.move(to: point)
                case .line(let point):        path.addLine(to: point)
                case .curve(let to, let c1, let c2): path.addCurve(to: to, control1: c1, control2: c2)
                case .close:                  path.closeSubpath()
                }
            }
            paths[runtime] = path
        }
        return paths
    }()

    var body: some View {
        if runtime == .chromium {
            ChromiumDisc(size: size)
        } else if runtime == .mygo {
            MyGoMark(size: size)
        } else if runtime == .nsh {
            NSHMark(size: size)
        } else if let path = Self.cache[runtime] {
            // Authored in a 24-unit box, and SVG's y-axis points down exactly as
            // SwiftUI's does, so this is a scale and nothing more. Filled with the
            // nonzero rule, which is what SVG defaults to and what the counters in
            // marks like Qt's rely on.
            path.applying(CGAffineTransform(scaleX: size / RuntimeArtwork.viewBox,
                                            y: size / RuntimeArtwork.viewBox))
                .fill(style: FillStyle(eoFill: false))
                .frame(width: size, height: size)
        } else if let symbol = RuntimeTag.symbol(runtime) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.95))
                .frame(width: size, height: size)
        }
    }
}


/// MyGo's mark: a ring knocked out of a rounded square, as the favicon of
/// mygo.egoist.dev draws it in a 32-unit box — the square inset by 1 with corners
/// of 7.5, the ring of radius 8.2 stroked at 3.6. Proportional, like the disc
/// below, and drawn rather than imported for the same reason.
private struct MyGoMark: View {
    let size: CGFloat

    var body: some View {
        let unit = size / 32
        RoundedRectangle(cornerRadius: 7.5 * unit, style: .continuous)
            .fill(.foreground)
            .frame(width: 30 * unit, height: 30 * unit)
            .overlay(
                // An opaque eraser of its own: stroked in the inherited style, the
                // ring would erase only as much as the caller's opacity — 68% in a
                // row — and show as a faint ring instead of a hole.
                Circle()
                    .stroke(Color.black, lineWidth: 3.6 * unit)
                    .frame(width: 16.4 * unit, height: 16.4 * unit)
                    .blendMode(.destinationOut)
            )
            .compositingGroup()
            .frame(width: size, height: size)
    }
}

/// Official solid NSH logo: https://nsh.dev/brand/nsh-logo-solid-black.svg.
/// Geometry and 64-unit viewBox preserved; the runtime tint replaces the ink.
/// Jason Lee permitted logo use by email on 2026-11-05; see docs/nsh-logo.md.
private struct NSHMark: View {
    let size: CGFloat

    private static let shape: Path = {
        var arch = Path()
        arch.move(to: CGPoint(x: 10.6, y: 55.7))
        arch.addLine(to: CGPoint(x: 10.6, y: 29.2))
        arch.addRelativeArc(center: CGPoint(x: 32, y: 29.2), radius: 21.4,
                            startAngle: .degrees(180), delta: .degrees(180))
        arch.addLine(to: CGPoint(x: 53.4, y: 55.7))
        var mark = arch.strokedPath(StrokeStyle(lineWidth: 12.6, lineCap: .round))
        mark.addEllipse(in: CGRect(x: 25, y: 33.6, width: 14, height: 14))
        return mark
    }()

    var body: some View {
        Self.shape
            .applying(CGAffineTransform(scaleX: size / 64, y: size / 64))
            .fill(.foreground)
            .frame(width: size, height: size)
    }
}

/// Chromium's disc: three segments around a hub, separated from it by a ring of
/// nothing.
///
/// Drawn rather than imported because there is no monochrome Chromium mark to
/// import — and nothing to get wrong by drawing it, since the logo *is* three arcs
/// and a circle. The three segments are one hue at three strengths: flattened to a
/// single tone the disc loses the thing that makes it recognizable, and painted in
/// Chrome's actual red/yellow/green it would claim to be Chrome, which most of
/// this bucket (Spotify, CapCut, anything embedding CEF) is not.
private struct ChromiumDisc: View {
    let size: CGFloat

    /// Degrees of blank between segments, the radius the segments stop at, the hub,
    /// and the three strengths — proportional so the mark holds together at 12pt
    /// and at 40.
    private static let gap: CGFloat = 7
    private static let innerRatio: CGFloat = 0.5
    private static let hubRatio: CGFloat = 0.42
    private static let tones: [Double] = [1.0, 0.72, 0.48]

    var body: some View {
        ZStack {
            ForEach(Array([90.0, 210.0, 330.0].enumerated()), id: \.offset) { index, start in
                sector(from: start + Self.gap, to: start + 120 - Self.gap)
                    .fill(.foreground.opacity(Self.tones[index]))
            }
            Circle()
                .fill(.foreground)
                .frame(width: size * Self.hubRatio, height: size * Self.hubRatio)
        }
        .frame(width: size, height: size)
    }

    private func sector(from: CGFloat, to: CGFloat) -> Path {
        var path = Path()
        let centre = CGPoint(x: size / 2, y: size / 2)
        path.addArc(center: centre, radius: size / 2,
                    startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        path.addArc(center: centre, radius: size / 2 * Self.innerRatio,
                    startAngle: .degrees(to), endAngle: .degrees(from), clockwise: true)
        path.closeSubpath()
        return path
    }
}
