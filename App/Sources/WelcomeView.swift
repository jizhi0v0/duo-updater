import SwiftUI
import AppKit
import DuoUpdaterCore

/// First-run onboarding. Surfaces the macOS permission DuoUpdater needs *before*
/// it blocks an update mid-flight, so the user grants it deliberately instead of
/// being interrupted by a system prompt the first time they hit Update.
///
/// Styled like the macOS setup assistant: a chromeless, translucent (frosted-glass)
/// window with a hero header and floating glass permission cards. On macOS 26 the cards
/// and primary button use real **Liquid Glass** (`.glassEffect` / `.glassProminent`);
/// earlier systems fall back to `ultraThinMaterial`, so it degrades cleanly.
///
/// The permissions are asymmetric and the UI reflects that honestly:
///   • **App Management** has no *public* status API; we read it via the private
///     `TCCAccessPreflight` SPI (`appManagementStatus`). When that SPI is unavailable we
///     fall back to an honest "can't verify — grant to be safe" presentation.
struct WelcomeView: View {
    static let windowID = "welcome"

    @Bindable var model: AppListModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var controlActiveState
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    /// Whether a GitHub token resolves right now (saved token, env var, or `gh`
    /// CLI sign-in). nil while the off-main-thread probe is in flight. Drives the
    /// GitHub card between "Connected" and the optional "Set Up…" affordance.
    @State private var githubConnected: Bool?

    var body: some View {
        ZStack {
            auroraBackground

            VStack(spacing: 0) {
                // A plain ScrollView here costs nothing when content fits (which is
                // the common case, English included) — it just top-aligns like a
                // VStack would. It's the safety net for languages whose permission-
                // card text runs longer than English: this window is fixed-size and
                // non-resizable, so without it, overflow would silently clip instead
                // of scrolling.
                ScrollView {
                    hero
                        .padding(.top, 46)
                        .padding(.horizontal, 36)

                    cards
                        .padding(.top, 30)
                        .padding(.horizontal, 30)
                }

                footer
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 26)
            }
        }
        .frame(width: 560, height: 790)
        .onAppear {
            model.windowAppeared()
            model.beginTrustPolling()
        }
        .onDisappear {
            model.endTrustPolling()
            model.windowDisappeared()
        }
        // Re-probe the token whenever the window (re)gains focus — so the GitHub
        // card flips to "Connected" the moment the user finishes setup in Settings
        // and returns here. `.inactive` means the whole app lost focus: skip then.
        .task(id: controlActiveState) {
            guard controlActiveState != .inactive else { return }
            let explicit = model.prefs.githubToken.isEmpty ? nil : model.prefs.githubToken
            githubConnected = await Task.detached(priority: .utility) {
                await GitHubToken.resolve(explicit: explicit) != nil
            }.value
        }
    }

    /// Keep the backdrop in the same appearance as the system text and glass.
    private var auroraBackground: some View {
        let dark = colorScheme == .dark
        return ZStack {
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.16, green: 0.17, blue: 0.26),
                       Color(red: 0.08, green: 0.09, blue: 0.14)]
                    : [Color(red: 0.94, green: 0.95, blue: 1.00),
                       Color(red: 0.97, green: 0.97, blue: 1.00)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            // Top-left indigo + right teal blooms — the colour the glass refracts.
            RadialGradient(
                colors: [Color(red: 0.38, green: 0.36, blue: 0.92).opacity(dark ? 0.55 : 0.18), .clear],
                center: UnitPoint(x: 0.12, y: -0.05), startRadius: 0, endRadius: 480
            )
            RadialGradient(
                colors: [Color(red: 0.20, green: 0.58, blue: 0.66).opacity(dark ? 0.50 : 0.13), .clear],
                center: UnitPoint(x: 1.02, y: 0.88), startRadius: 0, endRadius: 500
            )
            // A glow directly behind the button so its glass has real brightness to
            // refract — that's what reads as "translucent" rather than a dark pill.
            RadialGradient(
                colors: [Color(red: 0.52, green: 0.32, blue: 0.74).opacity(dark ? 0.46 : 0.14), .clear],
                center: UnitPoint(x: 0.5, y: 1.10), startRadius: 0, endRadius: 380
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)

            VStack(spacing: 8) {
                Text("Welcome to DuoUpdater")
                    .font(.largeTitle.weight(.bold))
                    .multilineTextAlignment(.center)
                Text("A few quick steps let DuoUpdater keep your apps updated without interrupting you. You set these once — they persist across launches.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 430)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Cards

    @ViewBuilder
    private var cards: some View {
        let stack = VStack(spacing: 14) {
            PermissionCard(
                systemImage: "shippingbox",
                title: String(localized: "App Management"),
                detail: appManagementDetail,
                status: appManagementCardStatus,
                action: { model.presentAppManagementPermissionFlow() }
            )
            PermissionCard(
                systemImage: "internaldrive",
                title: String(localized: "Full Disk Access"),
                detail: String(localized: "Lets DuoUpdater read TestFlight’s list of builds and the update channels of Clash Mi, CotEditor and Open Screen Sharing, so those apps can be checked properly. Optional — and TestFlight checking has a switch of its own in Settings → General, which needs this permission to read anything."),
                status: fullDiskAccessCardStatus,
                action: { model.presentFullDiskAccessPermissionFlow() }
            )
            PermissionCard(
                systemImage: "key",
                title: String(localized: "GitHub access"),
                detail: githubDetail,
                status: githubCardStatus,
                actionLabel: String(localized: "Set Up…"),
                grantedLabel: String(localized: "Connected"),
                action: { openGitHubSetup() }
            )
            BackupChoiceCard(isOn: Binding(
                get: { model.prefs.keepBackups },
                set: { model.prefs.keepBackups = $0 }))
        }
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 14) { stack }
        } else {
            stack
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Spacer()
            getStartedButton
            Spacer()
        }
    }

    @ViewBuilder
    private var getStartedButton: some View {
        if #available(macOS 26.0, *) {
            // Explicit *interactive* Liquid Glass on the label (not the subtle `.glass`
            // button style, which all but vanishes over a flat backdrop): a defined glass
            // capsule that brightens/refracts on hover and press.
            Button {
                hasCompletedOnboarding = true
                AppUpdater.shared.start()
                dismiss()
            } label: {
                Text("Get Started")
                    .font(.headline)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 13)
                    .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        } else {
            Button {
                hasCompletedOnboarding = true
                AppUpdater.shared.start()
                dismiss()
            } label: {
                Text("Get Started")
                    .font(.headline)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - App Management status mapping

    /// Map the App Management TCC status onto the card's three visual states. We can
    /// now read it via `TCCAccessPreflight` — so `granted` shows a real check — and
    /// only fall back to the honest "can't verify" presentation when the SPI is absent.
    private var appManagementCardStatus: PermissionCard.Status {
        switch model.appManagementStatus {
        case .granted: return .granted
        case .denied, .notDetermined: return .needed
        case .unknown: return .unverifiable
        }
    }

    private var appManagementDetail: String {
        if model.appManagementStatus == .unknown {
            return String(localized: "Lets DuoUpdater replace apps updated outside the App Store (Sparkle, Homebrew, direct downloads). macOS isn’t reporting its status on this system — grant it to be safe.")
        }
        return String(localized: "Lets DuoUpdater replace apps updated outside the App Store (Sparkle, Homebrew, direct downloads).")
    }

    // MARK: - Full Disk Access (optional)

    /// Optional, like GitHub: without it nothing reads TestFlight's store or
    /// the channels Clash Mi, CotEditor and Open Screen Sharing keep in their containers, so the missing state is the subdued button, never the
    /// prominent one.
    ///
    /// The card names TestFlight's own switch because this permission is necessary
    /// for it and not sufficient: a Mac reaching this window has no Full Disk
    /// Access, so `TestFlightDetection.firstRunDefault` has already put detection at
    /// `.off`, and a grant made here alone changes nothing for a beta row. Saying
    /// only "TestFlight betas show a question mark", as this card used to, would
    /// promise a result the grant cannot deliver on its own (#547).
    private var fullDiskAccessCardStatus: PermissionCard.Status {
        switch model.fullDiskAccessStatus {
        case .granted: return .granted
        case .denied, .notDetermined: return .optional
        case .unknown: return .unverifiable
        }
    }

    // MARK: - GitHub access (optional)

    /// Unlike the two permissions, a GitHub token is optional — so the card never
    /// shows a prominent (required) action. It's "Connected ✓" when a token
    /// resolves, otherwise a subdued "Set Up…" button. While probing (nil) we keep
    /// the subdued affordance rather than flashing a spinner.
    private var githubCardStatus: PermissionCard.Status {
        githubConnected == true ? .granted : .optional
    }

    private var githubDetail: String {
        if githubConnected == true {
            return String(localized: "Lifts GitHub’s anonymous 60-requests/hour limit to 5000/hour, so frequent checks of GitHub-hosted apps (RustDesk, Zed, Stats…) don’t hit rate-limit errors. A token is already active — you’re all set.")
        }
        return String(localized: "Lifts GitHub’s anonymous 60-requests/hour limit to 5000/hour, so frequent checks of GitHub-hosted apps (RustDesk, Zed, Stats…) don’t hit rate-limit errors. Optional: sign in with the gh CLI, or paste a token.")
    }

    /// Deep-link straight to Settings → GitHub so the user lands on the token UI
    /// instead of hunting for the tab.
    private func openGitHubSetup() {
        model.requestedSettingsSection = .github
        model.requestedSettingsAnchor = .githubToken
        openWindow(id: SettingsView.windowID)
        model.surfaceWindow(sceneID: SettingsView.windowID)
    }
}

// MARK: - Permission card

/// One permission row: icon + explanation on the left, a live status / grant action on
/// the right, on a floating glass tile.
private struct PermissionCard: View {
    enum Status {
        case granted        // satisfied (permission on, or GitHub connected)
        case needed         // required & missing — prominent action
        case optional       // nice-to-have & missing — subdued action
        case unverifiable   // App Management when the status SPI is unavailable
    }

    let systemImage: String
    let title: String
    let detail: String
    let status: Status
    /// Label for the action button. Defaults to the permission wording; the
    /// optional GitHub card overrides it ("Set Up…").
    var actionLabel: String = String(localized: "Grant…")
    /// Label for the satisfied state. Defaults to "Granted"; GitHub uses "Connected".
    var grantedLabel: String = String(localized: "Granted")
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            trailing
                .frame(minWidth: 92, alignment: .trailing)
        }
        .padding(16)
        .modifier(GlassTile())
    }

    @ViewBuilder
    private var trailing: some View {
        switch status {
        case .granted:
            Label(grantedLabel, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(.medium))
        case .needed:
            grantButton(prominent: true)
        case .optional, .unverifiable:
            grantButton(prominent: false)
        }
    }

    @ViewBuilder
    private func grantButton(prominent: Bool) -> some View {
        let button = Button(actionLabel, action: action)
        if #available(macOS 26.0, *) {
            if prominent { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass) }
        } else {
            if prominent { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
        }
    }
}

// MARK: - Backup choice

/// Rollback backups, as a choice rather than a permission: off until ticked,
/// because each one is a full copy of the app on this Mac's disk. Not a
/// `PermissionCard` — there is nothing to grant, only a box to tick.
private struct BackupChoiceCard: View {
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text("Restore points").font(.headline)
                Text("Keeps a copy of each app’s current version before updating it, so an update can be undone. Each copy takes as much disk space as the app; backups are skipped when this Mac is low on space. You can change this in Settings → Backups.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Toggle("Restore points", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .frame(minWidth: 92, alignment: .trailing)
        }
        .padding(16)
        .modifier(GlassTile())
    }
}

/// A floating glass tile: real Liquid Glass on macOS 26, `ultraThinMaterial` before that.
private struct GlassTile: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.10))
                )
        }
    }
}
