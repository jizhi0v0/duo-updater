import SwiftUI
import AppKit
import ServiceManagement
import DuoUpdaterCore

/// First-run Setup assistant. Runs a real local app scan, then walks through
/// App Management, the optional Privileged Helper, optional Full Disk Access,
/// and the Restore points / GitHub preferences inside one fixed-geometry window.
struct WelcomeView: View {
    static let windowID = "welcome"
    /// One permanent content size shared with the `Window` scene so no step,
    /// scan result, live grant, error message, or translation resizes the window.
    static let windowSize = CGSize(width: 720, height: 472)

    private static let headerHeight: CGFloat = 48
    private static let footerHeight: CGFloat = 58
    private static let stageHeight: CGFloat = windowSize.height - headerHeight - footerHeight - 1

    private enum Step: Int, CaseIterable, Identifiable {
        case scan
        case appManagement
        case privilegedHelper
        case fullDiskAccess
        case finish

        var id: Int { rawValue }

        var next: Step? { Step(rawValue: rawValue + 1) }
        var previous: Step? { Step(rawValue: rawValue - 1) }

        var accessibilityTitle: String {
            switch self {
            case .scan: String(localized: "Welcome to DuoUpdater")
            case .appManagement: String(localized: "App Management")
            case .privilegedHelper: String(localized: "Privileged Helper")
            case .fullDiskAccess: String(localized: "Full Disk Access")
            case .finish: String(localized: "Ready to Go")
            }
        }
    }

    private struct GitHubProbeKey: Equatable {
        let isActive: Bool
        let changes: Int
    }

    @Bindable var model: AppListModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    @State private var step: Step = .scan
    @State private var navigationDirection = 1
    @State private var scannedAppCount: Int?
    @State private var scanRunID = 0
    @State private var isRegisteringHelper = false

    /// Whether a GitHub token resolves right now (saved token, env var, or `gh`
    /// CLI sign-in). nil while the off-main-thread probe is in flight.
    @State private var githubConnected: Bool?

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                header
                    .frame(height: Self.headerHeight)

                ScrollView(.vertical) {
                    ZStack {
                        stepContent
                            .id(step)
                            .transition(stepTransition)
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 40)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: Self.stageHeight, alignment: .center)
                }
                .frame(width: Self.windowSize.width, height: Self.stageHeight)
                .clipped()
                .scrollIndicators(.automatic)
                .softScrollEdges()

                hairline

                footer
                    .frame(height: Self.footerHeight)
            }
        }
        .frame(
            minWidth: Self.windowSize.width,
            idealWidth: Self.windowSize.width,
            maxWidth: Self.windowSize.width,
            minHeight: Self.windowSize.height,
            idealHeight: Self.windowSize.height,
            maxHeight: Self.windowSize.height
        )
        .onAppear {
            step = .scan
            navigationDirection = 1
            scannedAppCount = nil
            scanRunID &+= 1
            model.windowAppeared()
            model.beginTrustPolling()
        }
        .onDisappear {
            model.endTrustPolling()
            model.windowDisappeared()
        }
        .task(id: scanRunID) {
            let extraLocations = model.prefs.customScanLocations
            let count = await AppScanner.onboardingAppCountOffPool(extraLocations: extraLocations)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                scannedAppCount = count
            }
        }
        .task(id: GitHubProbeKey(isActive: controlActiveState != .inactive, changes: model.gitHubCredentialChanges)) {
            guard controlActiveState != .inactive else { return }
            let explicit = model.prefs.githubToken.isEmpty ? nil : model.prefs.githubToken
            githubConnected = await Task.detached(priority: .utility) {
                await GitHubToken.resolve(explicit: explicit) != nil
            }.value
        }
    }

    // MARK: - Chrome

    /// Native adaptive backdrop that stays legible and crisp in both Light and
    /// Dark appearances on macOS 15+.
    private var backdrop: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            RadialGradient(
                colors: [
                    Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.08),
                    .clear,
                ],
                center: UnitPoint(x: 0.5, y: 0.06),
                startRadius: 10,
                endRadius: 360
            )

            RadialGradient(
                colors: [
                    Color.teal.opacity(colorScheme == .dark ? 0.14 : 0.05),
                    .clear,
                ],
                center: UnitPoint(x: 0.92, y: 0.92),
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
            .frame(height: 1)
    }

    private var header: some View {
        ZStack {
            stepIndicator

            HStack {
                Spacer()
                Button("Skip Setup") { completeOnboarding() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .opacity(step == .finish ? 0 : 1)
                    .disabled(step == .finish)
                    .accessibilityHidden(step == .finish)
            }
            .padding(.horizontal, 20)
        }
    }

    /// Fixed-width progress strip (always 1 active pill + 4 compact pills) so
    /// switching steps never changes header geometry.
    private var stepIndicator: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases) { candidate in
                let isCurrent = candidate == step
                let isCompleted = candidate.rawValue < step.rawValue
                Button {
                    go(to: candidate)
                } label: {
                    Capsule()
                        .fill(
                            isCurrent
                                ? Color.accentColor
                                : (isCompleted
                                    ? Color.accentColor.opacity(0.45)
                                    : Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16))
                        )
                        .frame(width: isCurrent ? 28 : 14, height: 6)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.accessibilityTitle)
                .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0), value: step)
    }

    private var footer: some View {
        ZStack {
            footerPrimaryControl

            HStack {
                Button("Back") {
                    if let previous = step.previous { go(to: previous) }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .keyboardShortcut("[", modifiers: .command)
                .opacity(step == .scan ? 0 : 1)
                .disabled(step == .scan)
                .accessibilityHidden(step == .scan)

                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: footerStateSignature)
    }

    private var footerStateSignature: String {
        "\(step.rawValue)-\(model.appManagementStatus)-\(model.helperClient.isEnabled)-\(model.fullDiskAccessStatus)"
    }

    @ViewBuilder
    private var footerPrimaryControl: some View {
        switch step {
        case .scan:
            Button("Continue") { advance() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

        case .appManagement:
            if model.appManagementStatus == .granted || model.appManagementStatus == .unknown {
                Button("Continue") { advance() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Skip for Now") { advance() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }

        case .privilegedHelper:
            if model.helperClient.isEnabled {
                Button("Continue") { advance() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Skip for Now") { advance() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }

        case .fullDiskAccess:
            if model.fullDiskAccessStatus == .granted || model.fullDiskAccessStatus == .unknown {
                Button("Continue") { advance() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Skip for Now") { advance() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }

        case .finish:
            Button("Get Started") { completeOnboarding() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Step content

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .scan:
            scanStep
        case .appManagement:
            appManagementStep
        case .privilegedHelper:
            privilegedHelperStep
        case .fullDiskAccess:
            fullDiskAccessStep
        case .finish:
            finishStep
        }
    }

    private var scanStep: some View {
        VStack(spacing: 16) {
            ScanIconHero(isScanning: scannedAppCount == nil, reduceMotion: reduceMotion)

            VStack(spacing: 8) {
                Text("Welcome to DuoUpdater")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)

                Text("A few quick steps let DuoUpdater keep your apps updated without interrupting you. You set these once — they persist across launches.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }

            scanStatusPill
                .padding(.top, 2)
        }
    }

    private var scanStatusPill: some View {
        HStack(spacing: 8) {
            if let count = scannedAppCount {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
                Text("Found \(count) installed apps on this Mac")
                    .font(.callout.weight(.medium))
            } else {
                ProgressView()
                    .controlSize(.small)
                Text("Scanning…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 34)
        .background(.thinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(.separator.opacity(0.45), lineWidth: 0.5)
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: scannedAppCount)
    }

    private var appManagementStep: some View {
        VStack(spacing: 16) {
            StepHeroBadge(
                systemImage: "shippingbox.fill",
                tint: .blue,
                title: String(localized: "App Management"),
                tag: String(localized: "Recommended"),
                emphasizedTag: true
            )

            Text(appManagementDetail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 470)
                .fixedSize(horizontal: false, vertical: true)

            actionSlot {
                switch model.appManagementStatus {
                case .granted:
                    StatusPill(title: String(localized: "Granted"))
                case .denied, .notDetermined:
                    Button("Grant…") { model.presentAppManagementPermissionFlow() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                case .unknown:
                    Button("Grant…") { model.presentAppManagementPermissionFlow() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.appManagementStatus)
        }
    }

    private var privilegedHelperStep: some View {
        VStack(spacing: 14) {
            StepHeroBadge(
                systemImage: "lock.shield.fill",
                tint: .indigo,
                title: String(localized: "Privileged Helper"),
                tag: String(localized: "Optional"),
                emphasizedTag: false
            )

            Text("Optional background helper that runs as root after you approve it in System Settings → Login Items & Extensions.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 490)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                HelperCapabilityRow(
                    systemImage: "bag",
                    text: String(localized: "Update Mac App Store apps without an administrator prompt each time")
                )
                HelperCapabilityRow(
                    systemImage: "shippingbox",
                    text: String(localized: "Install supported verified installer packages (.pkg)")
                )
                HelperCapabilityRow(
                    systemImage: "doc.text.magnifyingglass",
                    text: String(localized: "Read staged update versions and running process identities that require root access")
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: 490, alignment: .leading)
            .setupSurface()

            VStack(spacing: 8) {
                actionSlot {
                    if model.helperClient.isEnabled {
                        StatusPill(title: String(localized: "Enabled"))
                    } else if model.helperClient.isConfirmingApproval || isRegisteringHelper {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Confirming helper approval…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(.thinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.separator.opacity(0.45), lineWidth: 0.5))
                    } else {
                        Button("Enable…") {
                            guard !isRegisteringHelper else { return }
                            isRegisteringHelper = true
                            Task {
                                await model.helperClient.register()
                                isRegisteringHelper = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                }
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 0.22),
                    value: "\(model.helperClient.isEnabled)-\(model.helperClient.isConfirmingApproval)-\(isRegisteringHelper)"
                )

                if !model.helperClient.isEnabled,
                   model.helperClient.status == .requiresApproval,
                   model.helperClient.lastRegisterError == nil {
                    Text("Switch DuoUpdater on under “Allow in the Background” in Login Items & Extensions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let error = model.helperClient.lastRegisterError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                        .frame(maxWidth: 490, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var fullDiskAccessStep: some View {
        VStack(spacing: 16) {
            StepHeroBadge(
                systemImage: "internaldrive.fill",
                tint: .teal,
                title: String(localized: "Full Disk Access"),
                tag: String(localized: "Optional"),
                emphasizedTag: false
            )

            Text("Lets DuoUpdater read TestFlight’s list of builds and the update channels of CotEditor and Open Screen Sharing, so those apps can be checked properly. Optional — and TestFlight checking has a switch of its own in Settings → General, which needs this permission to read anything.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 490)
                .fixedSize(horizontal: false, vertical: true)

            actionSlot {
                switch model.fullDiskAccessStatus {
                case .granted:
                    StatusPill(title: String(localized: "Granted"))
                case .denied, .notDetermined, .unknown:
                    Button("Grant…") { model.presentFullDiskAccessPermissionFlow() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.fullDiskAccessStatus)
        }
    }

    private var finishStep: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 44)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.14), radius: 6, y: 2)

                Text("Ready to Go")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text("Review these optional preferences — you can change them anytime in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                FinishPreferenceRow(
                    systemImage: "clock.arrow.circlepath",
                    title: String(localized: "Restore points"),
                    detail: String(localized: "Keeps a copy of each app’s current version before updating it, so an update can be undone. Each copy takes as much disk space as the app; backups are skipped when this Mac is low on space. You can change this in Settings → Backups.")
                ) {
                    Toggle("Restore points", isOn: Binding(
                        get: { model.prefs.keepBackups },
                        set: { model.prefs.keepBackups = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                    .frame(height: 1)
                    .padding(.leading, 14)

                FinishPreferenceRow(
                    systemImage: "key",
                    title: String(localized: "GitHub access"),
                    detail: githubDetail
                ) {
                    if githubConnected == true {
                        Label("Connected", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .labelStyle(.titleAndIcon)
                            .font(.callout.weight(.medium))
                    } else {
                        Button("Set Up…") { openGitHubSetup() }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: 520)
            .setupSurface()
        }
    }

    // MARK: - Helpers

    /// Fixed-height container for a step's main action or granted badge so live
    /// state transitions never shift surrounding copy vertically.
    private func actionSlot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack { content() }
            .frame(minHeight: 38)
            .padding(.top, 2)
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let offset: CGFloat = navigationDirection >= 0 ? 20 : -20
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: offset)),
            removal: .opacity.combined(with: .offset(x: -offset))
        )
    }

    private func advance() {
        if let next = step.next { go(to: next) }
    }

    private func go(to target: Step) {
        guard target != step else { return }
        navigationDirection = target.rawValue >= step.rawValue ? 1 : -1
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0)) {
            step = target
        }
    }

    private func completeOnboarding() {
        hasCompletedOnboarding = true
        AppUpdater.shared.start()
        dismiss()
    }

    private var appManagementDetail: String {
        if model.appManagementStatus == .unknown {
            return String(localized: "Lets DuoUpdater replace apps updated outside the App Store (Sparkle, Homebrew, direct downloads). macOS isn’t reporting its status on this system — grant it to be safe.")
        }
        return String(localized: "Lets DuoUpdater replace apps updated outside the App Store (Sparkle, Homebrew, direct downloads).")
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

// MARK: - Subviews

/// App icon hero with a purposeful, bounded sweep ring while the local scan is
/// running. Occupies a constant 104×104 box so finishing the scan never shifts
/// layout, and stays static when Reduce Motion is enabled.
private struct ScanIconHero: View {
    let isScanning: Bool
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var sweepAngle: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    Color.accentColor.opacity(isScanning ? 0.18 : 0.28),
                    lineWidth: 1.5
                )
                .frame(width: 96, height: 96)

            if isScanning && !reduceMotion {
                Circle()
                    .trim(from: 0, to: 0.30)
                    .stroke(
                        AngularGradient(
                            colors: [.clear, Color.accentColor.opacity(0.85)],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(108)
                        ),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .frame(width: 96, height: 96)
                    .rotationEffect(.degrees(sweepAngle))
                    .onAppear {
                        sweepAngle = 0
                        withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                            sweepAngle = 360
                        }
                    }
            }

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 74, height: 74)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.16), radius: 10, y: 4)
        }
        .frame(width: 104, height: 104)
    }
}

private struct StepHeroBadge: View {
    let systemImage: String
    let tint: Color
    let title: String
    let tag: String
    let emphasizedTag: Bool

    var body: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(tint.gradient)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .shadow(color: tint.opacity(0.28), radius: 8, y: 3)

            HStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.bold))
                Text(tag)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(emphasizedTag ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        (emphasizedTag ? Color.accentColor : Color.primary)
                            .opacity(emphasizedTag ? 0.14 : 0.08),
                        in: Capsule()
                    )
            }
        }
    }
}

private struct HelperCapabilityRow: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .font(.callout)
                .foregroundStyle(.tint)
                .frame(width: 18, alignment: .center)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StatusPill: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.semibold))
            .foregroundStyle(.green)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 16)
            .frame(minHeight: 34)
            .background(Color.green.opacity(0.13), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.green.opacity(0.30), lineWidth: 0.5)
            )
            .transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

private struct FinishPreferenceRow<Trailing: View>: View {
    let systemImage: String
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            trailing
                .frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private extension View {
    func setupSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return self
            .background(.thinMaterial, in: shape)
            .overlay { shape.strokeBorder(.separator.opacity(0.45), lineWidth: 0.5) }
    }
}
