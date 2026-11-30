import SwiftUI
import Observation
import DuoUpdaterCore

/// What each CLI tool is built with, read off the main thread and kept for the
/// session — the CLI tab's counterpart of `InstalledApp.runtime`.
///
/// Its own store rather than more of `CLIToolsModel`: the verdict is a fact
/// about the file at a path, not about the tool's update check, and nothing
/// routes on it. `CLIRuntimeDetector` keeps each binary's verdict keyed by its
/// identity, so asking again after an update re-reads only what changed.
@MainActor
@Observable
final class CLIRuntimeStore {
    static let shared = CLIRuntimeStore()

    /// Path → reading, nil where the file proved nothing. A path is absent
    /// until its first read lands.
    private(set) var readings: [String: CLIRuntimeReading?] = [:]

    func reading(_ path: String) -> CLIRuntimeReading? { readings[path] ?? nil }

    /// Reads `path` again — a no-op read for an unchanged file, thanks to the
    /// detector's cache — and publishes the answer only when it changed.
    func load(_ path: String) async {
        let found = await offCooperativePool(qos: .utility) { CLIRuntimeDetector.read(path: path) }
        if readings[path] != .some(found) { readings[path] = found }
    }
}

/// A secondary label beside a CLI tool's name saying what it is built
/// with — Go, Rust, Swift, Bun, … — behaving like `RuntimeTag` does for an app:
/// a tooltip in the sidebar and a clickable explanation in the detail header.
///
/// Text rather than a mark. Each language's own Simple Icons mark was tried in
/// its place, drawn as `RuntimeTag` draws its marks, and looked at in the CLI tab
/// (2026-10-10): the words were kept. Go's mark is a wordmark, a "GO" about a
/// third as tall as it is wide, which at 12pt read as a small "∞".
struct CLIRuntimeTag: View {
    let reading: CLIRuntimeReading
    /// Whether clicking opens the explanation. Off in the sidebar, where a
    /// button inside a `List` row eats the click that selects the row.
    var interactive: Bool = true

    @State private var showingDetail = false

    var body: some View {
        if interactive {
            Button { showingDetail = true } label: { label }
                .buttonStyle(.borderless)
                .help(String(localized: "\(reading.runtime.displayName) — click for details"))
                .accessibilityLabel(Self.help(reading))
                .popover(isPresented: $showingDetail, arrowEdge: .bottom) { detail }
        } else {
            label
                .help(Self.help(reading))
                .accessibilityLabel(Self.help(reading))
        }
    }

    private var label: some View {
        Text(verbatim: reading.runtime.displayName)
            .font(.system(size: 9, weight: .semibold))
            .tracking(0.3)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.gray.opacity(0.16)))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: reading.runtime.displayName).font(.headline)
            Text(Self.help(reading))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Evidence: \(reading.evidence.summary)",
                 comment: "Detail line: the Mach-O section, string or #! line a CLI tool's runtime was read from")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            Text(verbatim: ClaudeCodePresentation.abbreviate(
                reading.binary, home: FileManager.default.homeDirectoryForCurrentUser.path))
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(2).truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }

    /// The tooltip and the detail's description.
    static func help(_ reading: CLIRuntimeReading) -> String { sentence(reading.runtime) }

    static func sentence(_ runtime: CLIRuntime) -> String {
        switch runtime {
        case .bun:     String(localized: "Built on Bun — the Bun JavaScript runtime, or a program compiled into one executable with it.")
        case .deno:    String(localized: "Built with Deno — a program compiled into one executable with deno compile.")
        case .node:    String(localized: "Runs on Node.js.")
        case .go:      String(localized: "Written in Go.")
        case .swift:   String(localized: "Written in Swift.")
        case .haskell: String(localized: "Written in Haskell and compiled with GHC.")
        case .rust:    String(localized: "Written in Rust.")
        case .python:  String(localized: "Runs on Python.")
        case .shell:   String(localized: "A shell script.")
        case .ruby:    String(localized: "Runs on Ruby.")
        case .perl:    String(localized: "Runs on Perl.")
        }
    }
}

/// The tag for the install at `path`, once its reading has landed and only when
/// it says something; reads it whenever the path appears.
struct CLIRuntimeTagSlot: View {
    let path: String
    var interactive: Bool = true
    private var store: CLIRuntimeStore { .shared }

    var body: some View {
        // A ZStack with a zero-size placeholder rather than a bare `if`: a view
        // that resolves to nothing never appears, so its `.task` would never run
        // and the first reading would never be asked for.
        ZStack {
            if let reading = store.reading(path) {
                CLIRuntimeTag(reading: reading, interactive: interactive)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task(id: path) { await store.load(path) }
    }
}
