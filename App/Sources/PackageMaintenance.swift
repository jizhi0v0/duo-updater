import CryptoKit
import DuoUpdaterCore
import SwiftUI

@MainActor @Observable
final class PackageMaintenance: Identifiable {
    let id = UUID()
    let device: RemoteLinuxWorkbenchModel.Device
    let source: String
    let security: RemoteLinuxClient.Security
    var scope: LinuxMaintenanceScope { didSet { back() } }
    var selection = Set<LinuxPackageChange>()
    var plan: LinuxMaintenancePlan?
    var history: [LinuxMaintenanceRecord]?
    var result: LinuxMaintenanceRecord?
    var error: String?
    var busy = false
    var rechecking = false
    var recheck: String?
    private(set) var pending: String?

    // Only the opaque request ID is needed on this Mac. The plan and
    // execution record stay with the administrator on the selected host.
    private var key: String {
        let peer = SHA256.hash(data: Data((security.fingerprint + "\0" + security.account).utf8))
        return "packageRequest.\(device.id).\(Data(peer).base64EncodedString()).\(source).\(scope.rawValue)"
    }

    static func removeTracking(for id: UUID) {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("packageRequest.\(id).") {
            defaults.removeObject(forKey: key)
        }
    }

    init(device: RemoteLinuxWorkbenchModel.Device, source: String, security: RemoteLinuxClient.Security,
         package: RemoteLinuxWorkbenchModel.Package?) {
        self.device = device
        self.source = source
        self.security = security
        if let package, package.device == device, package.source.id == source, !package.held,
           let change = LinuxPackageChange(package.row) {
            scope = .upgrade
            selection.insert(change)
        } else {
            scope = .refresh
        }
        pending = UserDefaults.standard.string(forKey: key)
    }

    func candidates(_ model: RemoteLinuxWorkbenchModel) -> [LinuxPackageChange] {
        guard let state = model.results[device.id]?.sources[source], state.errors.isEmpty,
              let snapshot = state.snapshots[.check], security.matches(snapshot.peer) else { return [] }
        return model.scopedPackages.compactMap { package in
            guard package.device == device, package.source.id == source, !package.held else { return nil }
            return LinuxPackageChange(package.row)
        }
    }

    func back() {
        plan = nil
        history = nil
        result = nil
        error = nil
        recheck = nil
        pending = UserDefaults.standard.string(forKey: key)
    }

    func targets(_ model: RemoteLinuxWorkbenchModel) -> [LinuxPackageChange]? {
        if scope == .refresh { return [] }
        let current = candidates(model).filter(selection.contains)
        return current.count == selection.count && (1...128).contains(current.count) ? current : nil
    }

    enum Step { case preview, confirm, history, older, verify }

    func run(_ step: Step, model: RemoteLinuxWorkbenchModel) async {
        guard model.maintenance === self, !busy, model.accepts(self) else { return }
        busy = true
        defer {
            if step == .confirm { plan = nil }
            busy = false
        }
        error = nil
        recheck = nil
        let request: LinuxMaintenanceRequest
        switch step {
        case .preview:
            guard pending == nil, let targets = targets(model) else { return }
            request = .preview(source, scope: scope, targets: targets)
        case .confirm:
            guard pending == nil, let plan, plan.scope == scope, plan.source == source,
                  plan.targets == targets(model) else {
                error = Self.describe(.changed)
                return
            }
            request = .execute(plan)
        case .history, .older:
            request = .history(source, scope: scope, before: step == .older ? history?.last?.sequence : nil)
        case .verify:
            guard let pending else { return }
            request = .status(source, scope: scope, id: pending)
        }
        do {
            let reply = try await model.perform(request, for: self, recheck: step == .confirm || step == .verify)
            switch step {
            case .preview: plan = reply.plan
            case .history, .older: history = reply.records
            case .confirm, .verify:
                result = reply.records?.first
                if let result, result.result != .pending {
                    forgetPending()
                    selection.removeAll()
                } else if result == nil {
                    error = String(localized: "No receipt yet. Check the host before starting a new request.")
                }
            }
        } catch let failure as LinuxMaintenanceError {
            if step == .confirm && failure != .failed && failure != .partial { forgetPending() }
            error = Self.describe(failure)
        } catch {
            self.error = String(localized: "Could not verify the remote response.")
        }
    }

    func trackSubmission(_ id: String) {
        pending = id
        UserDefaults.standard.set(id, forKey: key)
    }

    func forgetPending() {
        UserDefaults.standard.removeObject(forKey: key)
        pending = nil
    }

    static func describe(_ failure: LinuxMaintenanceError) -> String {
        switch failure {
        case .denied, .unsupported:
            String(localized: "Ask the host administrator to install the package helper and grant this operation.")
        case .busy: String(localized: "The package manager is busy. Try again later.")
        case .conflict: String(localized: "The selection has conflicts or held packages. Check for updates again.")
        case .changed: String(localized: "The host or plan changed. Check for updates and preview again.")
        case .unavailable: String(localized: "Repository unavailable")
        case .partial, .failed: String(localized: "Could not verify the remote response.")
        }
    }
}

struct PackageMaintenanceSheet: View {
    let model: RemoteLinuxWorkbenchModel
    @Bindable var operation: PackageMaintenance
    @Environment(\.dismiss) private var dismiss
    @State private var clearing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Package maintenance").font(.title2.bold())
            let host = operation.device
            Text(verbatim: [host.name, host.endpoint, operation.security.account, operation.source.uppercased()]
                .compactMap { $0 }.joined(separator: " · "))
                .textSelection(.enabled)
            Text(verbatim: operation.security.fingerprint).font(.caption.monospaced())
            Picker("Operation", selection: $operation.scope) {
                Text("Refresh repositories").tag(LinuxMaintenanceScope.refresh)
                Text("Upgrade packages").tag(LinuxMaintenanceScope.upgrade)
            }
            .pickerStyle(.segmented)
            .disabled(operation.busy || operation.plan != nil)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let records = operation.history {
                        if records.isEmpty { Text("No records") }
                        ForEach(records) { record in
                            DisclosureGroup {
                                receipt(record)
                            } label: {
                                Text(Date(timeIntervalSince1970: Double(record.started)), format: .dateTime)
                                Spacer()
                                outcome(record)
                            }
                        }
                        if records.count == 10 { action("Older records", .older) }
                    } else if let plan = operation.plan {
                        details(plan)
                    } else if let record = operation.result {
                        receipt(record)
                        if let recheck = operation.recheck {
                            Text("Package check").bold()
                            if recheck.isEmpty { Text("Check complete") }
                            else { Text(verbatim: recheck).foregroundStyle(.orange) }
                        }
                    } else if operation.pending == nil {
                        if operation.scope == .upgrade { choices }
                        else { refreshNotice }
                    }
                    if let pending = operation.pending, operation.history == nil {
                        if operation.result == nil {
                            Text("Pending verification").bold()
                            Text(verbatim: pending).textSelection(.enabled)
                            recovery
                        }
                        if !operation.busy {
                            Button("Stop tracking…") { clearing = true }
                                .confirmationDialog("Stop tracking this request on this Mac?", isPresented: $clearing) {
                                    Button("Stop tracking", role: .destructive) { operation.forgetPending(); operation.back() }
                                } message: {
                                    Text("The operation may still be running. This does not cancel it or erase the host’s record.")
                                }
                        }
                    }
                    if let error = operation.error { Text(verbatim: error).foregroundStyle(.orange) }
                    if !operation.busy && !model.accepts(operation) {
                        Text("Wait for the host check or reopen this window.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if operation.busy {
                    ProgressView().controlSize(.small)
                    if operation.rechecking { Text("Package check") }
                }
                Spacer()
                if operation.history != nil || operation.plan != nil || operation.result != nil {
                    Button("Back") { operation.back() }
                } else {
                    action("Operation history", .history)
                }
                if operation.history == nil {
                    if operation.pending != nil { action("Verify result", .verify) }
                    else if let plan = operation.plan {
                        action("Confirm and run", .confirm)
                            .buttonStyle(.borderedProminent)
                            .disabled(plan.targets != operation.targets(model))
                    } else if operation.result == nil {
                        action("Preview", .preview).disabled(operation.targets(model) == nil)
                    }
                }
            }
            .disabled(operation.busy)
        }
        .padding(20)
        .frame(width: 600, height: 540)
        .interactiveDismissDisabled(operation.busy)
    }

    private func action(_ label: LocalizedStringKey, _ step: PackageMaintenance.Step) -> some View {
        Button(label) { Task { await operation.run(step, model: model) } }
            .disabled(operation.busy || !model.accepts(operation))
    }

    private var choices: some View {
        let candidates = operation.candidates(model)
        return VStack(alignment: .leading) {
            Text("Select up to 128 updates. Held packages are excluded.")
            if candidates.isEmpty {
                if let state = model.results[operation.device.id]?.sources[operation.source],
                   state.errors.isEmpty, let snapshot = state.snapshots[.check],
                   operation.security.matches(snapshot.peer), snapshot.summary?.complete == true {
                    if snapshot.packages.isEmpty { Text("No updates found") }
                    else { Text("No eligible updates") }
                } else { Text("Update results unavailable") }
            }
            ForEach(candidates, id: \.self) { change in
                Toggle(isOn: Binding(get: { operation.selection.contains(change) }, set: { selected in
                    if selected { operation.selection.insert(change) } else { operation.selection.remove(change) }
                })) { row(change) }
            }
            if !operation.selection.isSubset(of: Set(candidates)) {
                Button("Clear selection") { operation.selection.removeAll() }
            }
        }
    }

    private var refreshNotice: some View {
        Text("Fetch metadata for all enabled repositories of this source over the network. No system packages will be installed, upgraded or removed.")
    }

    @ViewBuilder private func details(_ plan: LinuxMaintenancePlan) -> some View {
        if plan.scope == .refresh { refreshNotice }
        else {
            Text("Review all changes, including dependencies. Services may restart.").bold()
            ForEach(plan.changes, id: \.self) { change in row(change) }
        }
        Text("Enabled repositories").bold()
        ForEach(Array(plan.repositories.enumerated()), id: \.offset) { _, repo in Text(verbatim: repo) }
    }

    private func row(_ change: LinuxPackageChange) -> some View {
        HStack {
            Text(verbatim: "\(change.name):\(change.arch)")
            Spacer()
            if change.current.isEmpty { Text("Install") }
            if change.target.isEmpty { Text("Remove").foregroundStyle(.red) }
            Text(verbatim: [change.current, change.target].filter { !$0.isEmpty }.joined(separator: " → "))
        }
    }

    @ViewBuilder private func outcome(_ record: LinuxMaintenanceRecord) -> some View {
        switch record.result {
        case .success: Text("Operation completed")
        case .pending: Text("Pending verification")
        case .partial: Text("Operation failed or partially completed").foregroundStyle(.orange)
        }
    }

    @ViewBuilder private func receipt(_ record: LinuxMaintenanceRecord) -> some View {
        outcome(record).bold()
        Text(verbatim: record.id).textSelection(.enabled)
        Text(Date(timeIntervalSince1970: Double(record.started)), format: .dateTime)
        if let finished = record.finished { Text(Date(timeIntervalSince1970: Double(finished)), format: .dateTime) }
        if record.result != .success { recovery }
        Text("Confirmed plan").bold()
        details(record.plan)
    }

    @ViewBuilder private var recovery: some View {
        if operation.source == "apt" {
            Text("Check APT history and dpkg status with the administrator before retrying.")
        } else {
            Text("Check DNF5 transaction history and installed RPM versions with the administrator before retrying.")
        }
    }
}
