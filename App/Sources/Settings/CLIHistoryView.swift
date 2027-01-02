import DuoUpdaterCore
import SwiftUI

struct CLIHistoryButton: View {
    let target: CLIHistoryTarget
    let title: String
    var security: RemoteLinuxClient.Security?
    var remote: CLIHostSelection?
    @State private var showing = false

    var body: some View {
        Button("CLI History…", systemImage: "clock.arrow.circlepath") { showing = true }
            .sheet(isPresented: $showing) {
                CLIHistoryView(target: target, title: title, security: security, remote: remote)
                    .id(target)
            }
    }
}

/// History never supplies a Workbench row. In particular an old successful
/// observation stays available after the current list was cleared on failure.
struct CLIHistoryView: View {
    let target: CLIHistoryTarget
    let title: String
    let security: RemoteLinuxClient.Security?
    var remote: CLIHostSelection?
    @Environment(\.dismiss) private var dismiss
    @State private var history: CLIHistory?
    @State private var pendingRead: Task<Void, Never>?
    @State private var reset = false
    @State private var rotation: UUID?
    @State private var saving = false
    @State private var failed = false
    @State private var associating = false
    @State private var removingAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("CLI History", systemImage: "clock.arrow.circlepath").font(.title3.bold())
                Spacer()
                Text(verbatim: title).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Text("These observations are saved on this Mac. They don’t confirm what’s installed now.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let history {
                status(history)
                HStack {
                    Button("Associate File…", systemImage: "link.badge.plus") { associating = true }
                        .disabled(target != .local && (remote == nil || security == nil))
                    if target != .local && (remote == nil || security == nil) {
                        Text("Test the connection to verify the Linux CLI first.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if history.associationCount > 0 {
                        Button("Remove All Associations…", role: .destructive) { removingAll = true }
                    }
                }
                .disabled(history.readOnly || saving)
                if history.items.isEmpty {
                    ContentUnavailableView("No observations yet", systemImage: "clock")
                } else {
                    List(history.items) { item in
                        HStack {
                            CLIHistoryRow(item: item)
                            if let binding = item.associationID {
                                Button("Remove Association") {
                                    save { try await LocalIdentityStore.shared.removeAssociation(target, id: binding) }
                                }
                                .disabled(history.readOnly || saving)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.inset)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if failed { Text("Couldn’t save the history change. Refresh and try again.").foregroundStyle(.red) }
            HStack {
                Button("Reset History…", role: .destructive) { reset = true }
                    .disabled(history?.readOnly != false)
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .disabled(saving)
        }
        .padding(20)
        .frame(width: 570, height: 490)
        .interactiveDismissDisabled(saving)
        .sheet(isPresented: $associating, onDismiss: refresh) {
            CLIFileAssociationForm(target: target, title: title, security: security, remote: remote)
        }
        .alert("Remove all associations?", isPresented: $removingAll) {
            Button("Cancel", role: .cancel) {}
            Button("Remove All Associations", role: .destructive) {
                save { try await LocalIdentityStore.shared.removeAllAssociations(target) }
            }
        } message: {
            Text("This also removes paused associations for this device. Your files stay in place.")
        }
        .onAppear(perform: refresh)
        .onDisappear { pendingRead?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: LocalIdentityStore.didChange).receive(on: RunLoop.main)) { _ in
            refresh()
        }
        .alert("Reset CLI history?", isPresented: $reset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset History", role: .destructive) { save { try await LocalIdentityStore.shared.reset(target) } }
        } message: {
            Text("All saved observations for this device will be cleared, including paused history. Your files stay in place.")
        }
        .alert("Move history to this host key?", isPresented: Binding(
            get: { rotation != nil }, set: { if !$0 { rotation = nil } }
        ), presenting: rotation) { generation in
            Button("Cancel", role: .cancel) {}
            Button("Move History") {
                guard case .remote(let device, let route) = target, let security else { return }
                save {
                    try await LocalIdentityStore.shared.migrate(device: device, route: route, generation: generation,
                                                                verified: security)
                }
            }
        } message: { _ in
            let warning = String(localized: "Continue only if you verified a key rotation for the same host and account. Recent observations will be paused.")
            Text(verbatim: [warning, security?.fingerprint].compactMap { $0 }.joined(separator: "\n\n"))
        }
    }

    @ViewBuilder
    private func status(_ history: CLIHistory) -> some View {
        if let last = history.lastSuccess {
            LabeledContent("Last successful observation") {
                Text(last.formatted(date: .abbreviated, time: .standard))
            }
        }
        if history.readOnly {
            Label("History is read-only.", systemImage: "lock").foregroundStyle(.orange)
        } else if history.lastScan == .failed || history.lastScan == .partial {
            Label("Check Incomplete", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else if history.lastScan == .legacy {
            Text("This Linux CLI can’t confirm missing copies.").foregroundStyle(.secondary)
        }
        if history.pausedCount > 0 {
            HStack {
                Label("Paused after an identity or scan folder change", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
                Spacer()
                if let generation = history.migration, security != nil, !history.readOnly {
                    Button("Move History…") { rotation = generation }.disabled(saving)
                }
            }
        }
    }

    // A single scan can commit several changes before SwiftUI schedules a
    // view task. Start the final read even when the preceding one just ended.
    private func refresh() {
        pendingRead?.cancel()
        pendingRead = Task {
            let latest = await LocalIdentityStore.shared.history(for: target)
            if !Task.isCancelled { history = latest }
        }
    }

    private func save(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        failed = false
        Task {
            do { try await operation() } catch { failed = true }
            saving = false
            refresh()
        }
    }
}

private struct CLIHistoryRow: View {
    let item: CLIHistory.Item

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.confirmed ? "checkmark.circle" : "clock")
                .foregroundStyle(item.confirmed ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    if let product = item.product { Text(verbatim: product.name).fontWeight(.medium) }
                    if let version = item.version { Text(verbatim: version).foregroundStyle(.secondary) }
                    Spacer()
                    Text(verbatim: String(item.id.uuidString.prefix(8))).font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
                Text(description).font(.callout)
                if let issue = item.issue {
                    switch issue {
                    case .conflict: Text("Product identities disagree.").font(.caption).foregroundStyle(.orange)
                    case .untrusted: Text("The earlier fingerprint can’t be verified.").font(.caption).foregroundStyle(.orange)
                    }
                }
                if item.association != nil {
                    if item.associationPaused {
                        Text("Association paused. Select the file again to confirm.").font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("User association · Version unknown").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text(item.lastSeen.formatted(date: .abbreviated, time: .standard))
                    Spacer()
                    if item.hardLinks > 0 { LabeledContent("Additional hard links", value: String(item.hardLinks)).fixedSize() }
                    if item.launchers > 0 { LabeledContent("Symbolic links", value: String(item.launchers)).fixedSize() }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var description: String {
        switch item.life {
        case .archived: return String(localized: "Archived after repeated checks")
        case .ended: return String(localized: "Earlier copy")
        case .missing:
            return String(localized: "Not seen since \((item.missingSince ?? item.lastSeen).formatted(date: .abbreviated, time: .shortened))")
        case .observed: break
        }
        switch item.change {
        case .content: return String(localized: "Contents or signature changed")
        case .unavailable: return String(localized: "Couldn’t verify this copy")
        case .renamed: return String(localized: "Renamed or moved")
        case .links: return String(localized: "Links changed")
        case .replaced: return String(localized: "Replaced at the same location")
        case .otherProduct: return String(localized: "Different product at this location")
        case .rediscovered: return String(localized: "Found again as a new copy")
        case nil: return String(localized: "Last seen")
        }
    }
}
