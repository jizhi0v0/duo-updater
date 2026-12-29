import SwiftUI
import DuoUpdaterCore

/// Shared chrome for the Settings window: the page scaffold, the card, and the
/// row/control styling every pane is built from.
///
/// Cards sit on material rather than Liquid Glass — see `settingsCardBackground()`
/// for the opaque-window rendering bug that forces it — and buttons are the
/// standard bordered styles (`settingsGlassButton`). Every such decision lives in
/// this file, so the panes stay declarative — they say `SettingsCard { … }` and
/// never mention it.

// MARK: - Metrics

enum SettingsMetrics {
    /// Corner radius of a card. Matches the concentric radius macOS 26 uses for
    /// grouped content inside a rounded window.
    static let cardRadius: CGFloat = 14
    /// Gap between cards.
    static let cardSpacing: CGFloat = 18
    /// Readable measure for a settings page. Wider windows pad, they don't stretch.
    static let contentWidth: CGFloat = 620
}

/// A card or row a deep link can name. Nothing here is persisted — this is only
/// ever in-memory between the control that links and the page that lands — so
/// adding a case costs nothing beyond marking the card or row.
///
/// Every link that names a SETTING rather than a page belongs here. Landing on the
/// page is not landing on the control: General is four cards long and GitHub's
/// token sits under its CLI card, so a reader sent from a beta row or from the
/// rate-limit banner still has to go looking for the thing they were sent for.
///
/// The sidebar search (`SettingsSearch`) is the other caller: each setting it can
/// find, and each app listed on a page, is one of these.
enum SettingsAnchor: Hashable, Sendable {
    /// Linked from the mark on a beta row whose detection is off.
    case testFlightDetection
    /// Linked from the menu's rate-limit banner and from the welcome window's
    /// "Set Up…", both of which are about the token specifically.
    case githubToken
    /// Linked from the menu's rate-limit banner when the anonymous budget is the
    /// spent one: the card that shows it, and where a token would not help.
    case githubBudget
    /// Linked from the workbench's empty Rollback tab when backups are off.
    case backups

    // General
    case launchAtLogin, checkFrequency, animateMenuBarIcon, hideDockIcon, appFilters, appRuntimeTags, cliRuntimeTags, cliCatalog
    case automaticUpdates, autoRelaunch, concurrency, appStoreUpdates, selfUpdatingApps, setappBackgroundUpdates, brewFallback, digestOnlyInstalls
    // Notifications
    case notifyApps, notifyCLITools, notifyHomebrew
    // Backups
    case keepBackups, installProtection, pruneOrphanBackups, backupLocation
    // Storage
    case storageCaches, storageAppData, storageSystem
    // Folders
    case scanFolders, builtInFolders
    // Updates
    case selfUpdateCheck, releaseChannel, silentSelfUpdate, reportProblem
    // Accounts
    case githubCLI, alcoveLicense, appleDeveloperSignIn, renewAppleSession, downloadXcode
    // Library
    case ignoredApps, skippedVersions
    case appManagement, fullDiskAccess, appStoreHelper, lastChecked, recentFailures, recipes

    /// One app's row on a page, keyed the way that page keys it: an ignore or
    /// skip by its `Preferences.key(for:)`, a recipe by `RecipeHealth.Entry.key`.
    case ignoredApp(String)
    case skippedVersion(String)
    case recipe(String)

    /// Which page holds it. A page ignores a request for a card it does not have,
    /// so this is what keeps one request from making every page run a scroll —
    /// and it is the compiler's reminder to put a new card somewhere real.
    var section: SettingsSection {
        switch self {
        case .testFlightDetection, .launchAtLogin, .checkFrequency, .animateMenuBarIcon, .hideDockIcon,
             .appFilters, .appRuntimeTags, .cliRuntimeTags, .cliCatalog, .autoRelaunch, .concurrency,
             .appStoreUpdates, .selfUpdatingApps, .setappBackgroundUpdates, .brewFallback, .digestOnlyInstalls: .general
        case .automaticUpdates: .automaticUpdates
        case .notifyApps, .notifyCLITools, .notifyHomebrew: .notifications
        case .backups, .keepBackups, .installProtection, .pruneOrphanBackups, .backupLocation: .backups
        case .storageCaches, .storageAppData, .storageSystem: .storage
        case .scanFolders, .builtInFolders: .folders
        case .selfUpdateCheck, .releaseChannel, .silentSelfUpdate, .reportProblem: .updates
        case .githubToken, .githubBudget, .githubCLI: .github
        case .alcoveLicense: .alcove
        case .appleDeveloperSignIn, .renewAppleSession, .downloadXcode: .xcode
        case .ignoredApps, .skippedVersions, .ignoredApp, .skippedVersion: .ignored
        case .appManagement, .fullDiskAccess, .appStoreHelper, .lastChecked,
             .recentFailures, .recipes, .recipe: .diagnostics
        }
    }

    /// Whether this names a whole card (outlined around it) or one row inside a
    /// card (washed behind it). A ring around one row would cross the card's own
    /// border; a wash behind a whole card would read as the card changing colour.
    var isCard: Bool {
        switch self {
        case .testFlightDetection, .githubToken, .githubBudget, .backups, .backupLocation,
             .storageCaches, .storageAppData, .storageSystem,
             .scanFolders, .builtInFolders, .alcoveLicense, .appleDeveloperSignIn,
             .downloadXcode, .ignoredApps, .skippedVersions, .recentFailures, .recipes:
            true
        default:
            false
        }
    }

    /// For the log line: the case, never an app's key (an install path).
    var logName: String {
        switch self {
        case .ignoredApp: "ignoredApp"
        case .skippedVersion: "skippedVersion"
        case .recipe: "recipe"
        default: "\(self)"
        }
    }
}

/// One request to reveal a card, carried to whichever page owns it.
///
/// The token is not decoration: two clicks on the same link must both land, and an
/// anchor alone would compare equal the second time and never re-fire.
struct SettingsReveal: Equatable {
    let anchor: SettingsAnchor
    let token: Int
}

private struct SettingsRevealKey: EnvironmentKey {
    static let defaultValue: SettingsReveal? = nil
}

private struct RevealedSettingsAnchorKey: EnvironmentKey {
    static let defaultValue: SettingsAnchor? = nil
}

extension EnvironmentValues {
    /// The card a deep link asked for, put here by `SettingsView` — which consumes
    /// the model's request at once, so no page has to clear anything and no page
    /// needs the model to take part.
    var settingsReveal: SettingsReveal? {
        get { self[SettingsRevealKey.self] }
        set { self[SettingsRevealKey.self] = newValue }
    }

    /// The card being pointed at right now, read by `settingsAnchor(_:)`. An
    /// environment value rather than a parameter threaded down: a card is written
    /// several `@ViewBuilder`s below the page, and every one of them would have to
    /// carry it.
    var revealedSettingsAnchor: SettingsAnchor? {
        get { self[RevealedSettingsAnchorKey.self] }
        set { self[RevealedSettingsAnchorKey.self] = newValue }
    }
}

extension View {
    /// Name this card so a deep link can scroll to it, and outline it while it is
    /// the one being pointed at.
    func settingsAnchor(_ anchor: SettingsAnchor) -> some View {
        modifier(SettingsAnchorHighlight(anchor: anchor))
    }
}

/// The outline itself: the card's own shape in the accent colour, standing off
/// from the card's edge rather than sitting on it — flush against the border it
/// read as a second border on the card instead of a ring around it.
///
/// Still an overlay, drawn OUTSIDE the card's bounds by a negative inset rather
/// than by padding the card: nothing may reflow when it appears and disappears,
/// and the cards below must not shift down for two seconds. The radius grows with
/// the gap so the ring stays concentric with the corner it traces.
private struct SettingsAnchorHighlight: ViewModifier {
    /// A third of `SettingsMetrics.cardSpacing`, not half of it. Half is the hard
    /// ceiling — at 9pt on an 18pt gutter two rings would meet — so it is the one
    /// value to leave room under, not the one to use: 6pt keeps 6pt of clear gutter
    /// between the rings of two adjacent cards.
    private static let gap: CGFloat = SettingsMetrics.cardSpacing / 3

    let anchor: SettingsAnchor
    @Environment(\.revealedSettingsAnchor) private var revealed

    /// How far a row's wash stands in from the row's edges. The outer rows of a
    /// card meet its rounded corners, so the wash's radius shrinks by the same
    /// amount to stay concentric with them.
    private static let rowInset: CGFloat = 4

    func body(content: Content) -> some View {
        let lit = revealed == anchor
        return content
            .id(anchor)
            .background {
                if !anchor.isCard {
                    RoundedRectangle(
                        cornerRadius: SettingsMetrics.cardRadius - Self.rowInset, style: .continuous)
                        .fill(Color.accentColor.opacity(0.18))
                        .padding(Self.rowInset)
                        .opacity(lit ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if anchor.isCard {
                    RoundedRectangle(
                        cornerRadius: SettingsMetrics.cardRadius + Self.gap, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .padding(-Self.gap)
                        .opacity(lit ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: lit)
    }
}

// MARK: - Page scaffold

/// One settings pane: a large title, a subtitle, then a stack of cards in a
/// scroll view. Panes provide only the cards.
struct SettingsPage<Content: View>: View {
    let section: SettingsSection
    @ViewBuilder var content: Content

    /// The pending deep link, read from the environment so EVERY page gets this
    /// without opting in — a page only has to mark its card with
    /// `settingsAnchor(_:)`.
    ///
    /// ⚠️ **Whoever owns the request must not clear it while this task keys on it.**
    /// The first version took the request as a parameter and cleared it at the top
    /// of the task: clearing changed `.task(id:)`'s id, SwiftUI cancels on an id
    /// change, and the task killed itself before its first `await` returned — the
    /// scroll and the outline never ran once, on any path. `SettingsView` consumes
    /// the model's request BEFORE publishing it here, so what this reads is stable.
    @Environment(\.settingsReveal) private var request
    /// What is outlined right now. Separate from the request: the request stands,
    /// the outline is meant to fade.
    @State private var revealed: SettingsAnchor?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                cards
                    .frame(maxWidth: SettingsMetrics.contentWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 28)
            }
            .scrollContentBackground(.hidden)
            .softScrollEdges()
            .environment(\.revealedSettingsAnchor, revealed)
            // `.task(id:)` and not `.onChange`: the usual case is a link that OPENS
            // this window, so the page is built with the request already in hand and
            // there is no change to observe.
            .task(id: request) { await take(proxy) }
        }
        .navigationTitle(section.label)
    }

    /// Scroll to the requested card and outline it, then let the outline go.
    ///
    /// The hop before scrolling is load-bearing: `.task` runs after this body is
    /// evaluated, but the page arrives during `SettingsView`'s 0.28s cross-fade, and
    /// scrolling to a target the outgoing page still overlaps lands short.
    private func take(_ proxy: ScrollViewProxy) async {
        guard let target = request?.anchor, target.section == section else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        Log.app.debug("settings: revealing \(target.logName, privacy: .public) on \(self.section.rawValue, privacy: .public)")
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
        revealed = target
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.7)) { revealed = nil }
    }

    private var cards: some View {
        // No GlassEffectContainer: with cards on material there are no glassEffect
        // children left to merge, so it would be pure decoration. See
        // `settingsCardBackground()` for why glass is off here.
        VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
            header
            content
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(section.label)
                    .font(.system(.title2, weight: .semibold))
                if section == .remoteHosts {
                    ChannelTag.remoteBeta
                    SettingsInfoButton("Remote Linux is in beta. It lists manually installed APT and DNF5 packages and checks for updates over SSH. Refreshing repositories and upgrading packages require a separate administrator grant and confirmation of the plan.\n\nOn supported hosts, a manual refresh also matches files in ~/.local/bin against the release catalog included with Duo Updater. Filenames and unmatched hashes stay on the host.\n\nAfter confirmation, Duo CLI is copied to the SSH account at ~/.local/share/duo/builds/<SHA-256>/duo. To uninstall, choose Remove Host and select the verified CLI, or delete only the corresponding duo file on the host. Use a non-root account when possible.")
                }
            }
            Text(section.subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 2)
    }

}

// MARK: - Card

/// A titled group of rows on a slab — the unit a settings pane is built from.
/// `header` sits above the slab, `footer` below it, both outside it so long
/// explanatory text reads as text.
///
/// A footer explains the card as a whole. Text about ONE row belongs on that row
/// (`SettingsField`'s `detail`, `SettingsToggle`) — under a four-row card, a footer
/// about the second row reads as being about the last one.
struct SettingsCard<Content: View>: View {
    var header: LocalizedStringKey?
    var footer: LocalizedStringKey?
    /// Background behind the header's ⓘ. See `SettingsInfoButton` for what belongs
    /// there and what does not.
    var headerInfo: LocalizedStringKey?
    @ViewBuilder var content: Content

    /// Footer as a view, for the rare case that needs a `Label` or a live warning
    /// rather than a static string.
    private var footerView: AnyView?

    init(header: LocalizedStringKey? = nil, headerInfo: LocalizedStringKey? = nil, footer: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.header = header
        self.headerInfo = headerInfo
        self.footer = footer
        self.footerView = nil
        self.content = content()
    }

    init(header: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> some View) {
        self.header = header
        self.headerInfo = nil
        self.footer = nil
        self.footerView = AnyView(footer())
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let header {
                HStack(spacing: 4) {
                    Text(header)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let headerInfo { SettingsInfoButton(headerInfo) }
                }
                .padding(.leading, 4)
            }

            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsCardBackground()

            if let footer {
                SettingsFootnote(footer)
            } else if let footerView {
                footerView
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// Explanatory text under a card. Panes use this directly when a footnote needs
/// to sit outside any card.
struct SettingsFootnote: View {
    private let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

// MARK: - Divider

/// The separator between two rows inside a `SettingsCard`.
///
/// Not a bare `Divider()`: on a material card it's faint to the point of invisible,
/// and it bleeds to both card edges. A native grouped separator starts at the
/// label's leading edge (hence the inset matching `settingsRow()`'s horizontal
/// padding), runs to the trailing edge, and is a touch firmer than `Divider()`.
struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(height: 1)
            .padding(.leading, 14)
    }
}

// MARK: - Rows

extension View {
    /// Standard inset for one row inside a `SettingsCard`. Rows are separated by an
    /// explicit `SettingsDivider()` at the call site.
    func settingsRow() -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The slab behind a card. **Deliberately material, not `glassEffect`.**
    ///
    /// Liquid Glass renders wrong inside an *opaque* window, verified on macOS 27.0
    /// beta (26A5378n): `content.glassEffect(…)` turns the content itself into glass
    /// and the card comes out an empty grey slab; `.background(Color.clear.glassEffect(…))`
    /// brings the content back but smears the whole card under the glass layer. Glass
    /// has nothing to sample behind an opaque window. (A transparent panel —
    /// `isOpaque = false`, clear background — is the case where it does work.)
    ///
    /// ⚠️ **Not reproduced on the 27.0 RC (26A428), 2026-09-13** — in a standalone
    /// probe, not in this window: an opaque titled `NSWindow` hosting SwiftUI drew
    /// both glass forms above with their content intact in exactly these runs:
    /// 27.0 SDK dark not-key, dark key, light not-key, light key; 26.5 SDK dark
    /// not-key. The beta result is kept as the reason this was written; it is no
    /// longer a description of the RC. A
    /// revert still has to be judged on screenshots of the real Settings window.
    ///
    /// It's also the right call independently: Apple reserves Liquid Glass for
    /// floating/navigation layers, and System Settings uses material for grouped
    /// content.
    ///
    /// If Apple fixes opaque-window compositing, come back via
    /// `Color.clear.glassEffect(.regular, in: shape)` — never `self.glassEffect(…)`.
    func settingsCardBackground() -> some View {
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
        return self
            .background(.thinMaterial, in: shape)
            .overlay { shape.strokeBorder(.separator.opacity(0.45), lineWidth: 0.5) }
    }

    /// macOS 26 fades scrolled content into the window edge instead of clipping it
    /// against the toolbar.
    @ViewBuilder
    func softScrollEdges() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}

// MARK: - Buttons

extension View {
    /// A card's action button: `.borderedProminent` or `.bordered`, on every
    /// macOS.
    ///
    /// Not Liquid Glass, in either form. `.glass`: on macOS 27.0 beta (26A5378n)
    /// it swallowed the label and left an empty grey capsule in this opaque
    /// window — the bug `settingsCardBackground()` describes. `.glassProminent`:
    /// on macOS 26 (a mini on 26.7, reported 2026-10-11) "Check for Updates…" and
    /// Xcode's "Sign In…" animated while every other control sat still; a frame of
    /// it shows the solid fill gone to a pale outline with cyan text. (On 27 here
    /// the same button held still over 12 frames, window in the background.)
    /// Coming back to glass has to be judged on the real Settings window, on 26
    /// and 27.
    @ViewBuilder
    func settingsGlassButton(prominent: Bool = false) -> some View {
        if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
    }
}

// MARK: - Sidebar icon tile

/// The rounded tinted square behind a sidebar symbol, as in System Settings.
struct SettingsIconTile: View {
    let section: SettingsSection
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(section.tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: section.icon)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

// MARK: - Small shared pieces

/// A label/value row: title on the left, arbitrary trailing content on the right.
/// `LabeledContent` in a non-`Form` context loses its alignment, so panes use this.
struct SettingsField<Trailing: View>: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .settingsRow()
    }
}

/// A checkbox with a line under its label saying what it does to you — the side
/// effect or cost that the label alone does not reveal.
///
/// `info` adds an ⓘ after the title for background; see `SettingsInfoButton`.
/// `channel` adds the same chip an app row uses for a non-stable channel, for a
/// setting that exists only in a Beta build — so the reader can tell the feature
/// is still being tested without a sentence in the detail saying so.
struct SettingsToggle: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var info: LocalizedStringKey?
    var channel: ReleaseChannel?
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, info: LocalizedStringKey? = nil, channel: ReleaseChannel? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.info = info
        self.channel = channel
        self._isOn = isOn
    }

    var body: some View {
        // The checkbox is drawn without its label, and the label rebuilt beside it,
        // so the ⓘ can sit right after the title. Inside the Toggle's own label it
        // would be part of the control — a click there is the checkbox's to take —
        // and outside it the ⓘ could only go after the whole label, at the far end
        // of the row from the words it explains.
        // 5, not a round number: measured against the native checkbox-and-label rows
        // in the same card, 6 set these titles 1pt to the right of theirs.
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    // Tapping the words still flips the box, as a native label does.
                    // On the texts, not on this HStack: the ⓘ must not.
                    Text(title)
                        .onTapGesture { isOn.toggle() }
                    if let channel { ChannelTag(channel: channel) }
                    if let info { SettingsInfoButton(info) }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { isOn.toggle() }
            }
        }
        .settingsRow()
    }
}

/// One caption line under a picker row: what the current choice means.
struct PickerOptionDetail: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Adaptive picker row

/// A settings picker that follows the standard macOS label-left/control-right
/// row whenever the label and the popup both fit at their natural widths, and
/// stacks the label above the popup when they do not.
///
/// Both halves of the one-line candidate are `fixedSize`, so `ViewThatFits`
/// only chooses it when the row can show the whole label AND the whole selected
/// option. That distinction is the point: these options are sentences ("Always
/// download & replace, then restart"), and a popup handed a squeezed slot does
/// not stack or shrink — it truncates the current selection. At the 660pt window
/// minimum that happened in every language we ship, English included
/// ("Full download (no extra permissi…"), which left the reader unable to see
/// which route was active without opening the menu.
///
/// Ideal widths, so no measurement pass: `Spacer(minLength: 0)` contributes 0 to
/// the candidate's ideal size, leaving it as label + 12 + popup.
struct AdaptivePickerRow<Title: View, Content: View>: View {
    let title: Title
    @ViewBuilder var picker: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title
                    .font(.callout)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                picker.fixedSize()
            }

            VStack(alignment: .leading, spacing: 4) {
                title.font(.callout)
                picker
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// ⓘ that opens a popover of background text.
///
/// **Only for "how it works", never for "what it costs".** Anything that would change
/// whether someone turns a setting on — a permission it needs, an app it starts, a
/// quit it causes — stays visible on the row: nobody opens a popover to find out
/// about a cost they do not yet know exists. Keep these rare, too; an ⓘ on every
/// row is noise, not help.
///
/// Not the system help button (the circled question mark). HIG allows one of those
/// per window, and it opens help documentation, which DuoUpdater does not ship.
struct SettingsInfoButton: View {
    private let text: LocalizedStringKey
    @State private var shown = false

    private let hint: LocalizedStringKey

    init(_ text: LocalizedStringKey, hint: LocalizedStringKey = "More information") {
        self.text = text
        self.hint = hint
    }

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(hint)
        .accessibilityLabel("More information")
        // Above, not below: what the ⓘ explains is the control underneath it, and a
        // popover opening downwards covers exactly that (Alcove's key row) or runs
        // off the bottom of the window (TestFlight, the last card on its page).
        .popover(isPresented: $shown, arrowEdge: .top) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 320, alignment: .leading)
                .padding(14)
        }
    }
}

/// Green check / orange warning / spinner — the status glyph shared by the
/// GitHub, Alcove, and Diagnostics panes.
struct SettingsStatusBadge: View {
    enum State { case loading, ok, warning, error }
    let state: State

    var body: some View {
        switch state {
        case .loading:
            ProgressView().controlSize(.small)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .error:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

/// Mask a secret for display: first 4 + dots + last 4. Short strings collapse to
/// a fixed dot run so length doesn't leak. Shared by the GitHub and Alcove panes.
func maskSecret(_ secret: String) -> String {
    guard secret.count > 12 else { return String(repeating: "•", count: 12) }
    return "\(secret.prefix(4))\(String(repeating: "•", count: 16))\(secret.suffix(4))"
}
