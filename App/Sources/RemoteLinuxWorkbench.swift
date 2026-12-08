import DuoUpdaterCore
import SwiftUI

@MainActor @Observable
final class RemoteLinuxWorkbenchModel {
    struct Device: Codable, Identifiable {
        var id = UUID()
        let host: String
        let identityPath: String?

        func destination() throws -> RemoteLinuxClient.Destination {
            try .init(host: host, identityFile: identityPath.map { URL(fileURLWithPath: $0) })
        }
    }

    struct SyncRequest {
        let approval: LinuxCLISyncRequest
        let operation: LinuxPackageOperation
        var build: LinuxCLIManifest.Build { approval.build }
    }

    struct DeviceState {
        var snapshots: [LinuxPackageOperation: LinuxPackageSnapshot] = [:]
        var errors: [LinuxPackageOperation: String] = [:]
        var sync: [LinuxPackageOperation: SyncRequest] = [:]
    }

    private let defaults = UserDefaults.standard
    private let devicesKey = "remoteLinuxDevices"
    private(set) var devices: [Device] = []
    var selection: UUID?
    var operation: LinuxPackageOperation = .check
    private(set) var results: [UUID: DeviceState] = [:]
    private struct QueryTask {
        let operation: LinuxPackageOperation
        let task: Task<Void, Never>
    }

    private var tasks: [UUID: QueryTask] = [:]
    private var pendingChecks: Set<UUID> = []
    private let manifest: Result<LinuxCLIManifest, any Error>

    init() {
        if let data = defaults.data(forKey: devicesKey),
           let saved = try? JSONDecoder().decode([Device].self, from: data) {
            devices = saved
            selection = saved.first?.id
        }
        manifest = Result {
            guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json",
                                            subdirectory: "LinuxCLI") else {
                throw RemoteLinuxError.invalidManifest
            }
            return try LinuxCLIManifest(contentsOf: url)
        }
    }

    var selectedDevice: Device? { devices.first { $0.id == selection } }

    func add(host: String, identityPath: String?) throws {
        let device = Device(host: host, identityPath: identityPath)
        _ = try device.destination()
        devices.append(device)
        selection = device.id
        save()
    }

    func remove(_ device: Device) {
        pendingChecks.remove(device.id)
        cancel(device)
        devices.removeAll { $0.id == device.id }
        results.removeValue(forKey: device.id)
        if selection == device.id { selection = devices.first?.id }
        save()
    }

    func isRunning(_ device: Device) -> Bool { tasks[device.id] != nil }

    func cancel(_ device: Device) { tasks[device.id]?.task.cancel() }

    func backgroundCheck() {
        for device in devices {
            if tasks[device.id]?.operation == .list {
                pendingChecks.insert(device.id)
            } else {
                refresh(device, operation: .check)
            }
        }
    }

    func stopBackgroundChecks() { pendingChecks.removeAll() }

    func refresh(_ device: Device, operation: LinuxPackageOperation, sync: SyncRequest? = nil) {
        guard tasks[device.id] == nil else { return }
        results[device.id, default: DeviceState()].errors[operation] = nil
        results[device.id, default: DeviceState()].sync[operation] = nil
        let task = Task {
            defer {
                tasks.removeValue(forKey: device.id)
                if pendingChecks.remove(device.id) != nil {
                    refresh(device, operation: .check)
                }
            }
            do {
                let client = RemoteLinuxClient(destination: try device.destination())
                let manifest = try manifest.get()
                let snapshot: LinuxPackageSnapshot
                if let sync {
                    snapshot = try await client.syncAndQuery(operation, manifest: manifest, approval: sync.approval)
                } else {
                    snapshot = try await client.query(operation, using: .managed(manifest))
                }
                try Task.checkCancellation()
                var state = results[device.id] ?? DeviceState()
                if let prior = state.snapshots.values.first, prior.peer != snapshot.peer {
                    state = DeviceState()
                }
                state.snapshots[operation] = snapshot
                results[device.id] = state
            } catch RemoteLinuxError.syncRequired(let approval) {
                guard !Task.isCancelled else { return }
                results[device.id, default: DeviceState()].sync[operation] = SyncRequest(approval: approval, operation: operation)
            } catch let error as RemoteLinuxError {
                guard !Task.isCancelled else { return }
                results[device.id, default: DeviceState()].errors[operation] = error.localizedDescription
            } catch {
                guard !Task.isCancelled else { return }
                results[device.id, default: DeviceState()].errors[operation] = String(localized: "Could not run the remote Linux query.")
            }
        }
        tasks[device.id] = QueryTask(operation: operation, task: task)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: devicesKey)
        }
    }
}

struct RemoteLinuxSidebar: View {
    @Bindable var model: RemoteLinuxWorkbenchModel
    @State private var adding = false
    @State private var host = ""
    @State private var identityPath = ""
    @State private var issue: String?

    var body: some View {
        VStack(spacing: 0) {
            List(model.devices, selection: $model.selection) { device in
                Label(device.host, systemImage: "server.rack")
                    .tag(device.id)
                    .contextMenu {
                        Button("Remove Device", role: .destructive) { model.remove(device) }
                    }
            }
            HStack {
                Button {
                    host = ""
                    identityPath = ""
                    issue = nil
                    adding = true
                } label: {
                    Label("Add Device", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(12)
        }
        .sheet(isPresented: $adding) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Add Linux Device").font(.headline)
                TextField("SSH alias or user@host", text: $host)
                    .textFieldStyle(.roundedBorder)
                TextField("SSH identity file (optional)", text: $identityPath)
                    .textFieldStyle(.roundedBorder)
                Text("For a new device, first connect in Terminal using the same SSH destination and verify its host key fingerprint.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let issue { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { adding = false }
                    Button("Add Device") {
                        do {
                            try model.add(host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                                          identityPath: identityPath.isEmpty ? nil : (identityPath as NSString).expandingTildeInPath)
                            adding = false
                        } catch {
                            issue = error.localizedDescription
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(host.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 410)
        }
    }
}

struct RemoteLinuxDetail: View {
    @Bindable var model: RemoteLinuxWorkbenchModel
    @State private var confirmingSync = false

    var body: some View {
        if let device = model.selectedDevice {
            deviceDetail(device)
        } else {
            ContentUnavailableView("Linux Devices", systemImage: "server.rack",
                                   description: Text("Add a Linux device to read its installed packages and APT updates."))
        }
    }

    private func deviceDetail(_ device: RemoteLinuxWorkbenchModel.Device) -> some View {
        let result = model.results[device.id]
        let snapshot = result?.snapshots[model.operation]
        let busy = model.isRunning(device)
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: device.host).font(.title2.weight(.semibold))
            HStack {
                Picker("Packages", selection: $model.operation) {
                    Text("Updates").tag(LinuxPackageOperation.check)
                    Text("Installed").tag(LinuxPackageOperation.list)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Packages")
                .frame(maxWidth: 245)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small).accessibilityLabel("Connecting or querying device")
                    Button("Cancel") { model.cancel(device) }
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        model.refresh(device, operation: model.operation)
                    }
                }
            }
            if let error = result?.errors[model.operation] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let sync = result?.sync[model.operation] {
                syncNotice(device, sync)
            }
            if let snapshot { snapshotDetail(snapshot) }
            else if !busy {
                ContentUnavailableView("No Package Results", systemImage: "shippingbox",
                                       description: Text("Refresh to read packages from this device."))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
    }

    private func syncNotice(_ device: RemoteLinuxWorkbenchModel.Device,
                            _ request: RemoteLinuxWorkbenchModel.SyncRequest) -> some View {
        let build = request.build
        return VStack(alignment: .leading, spacing: 6) {
            Text(request.approval.damaged ? "Remote Linux CLI failed verification" : "Linux CLI is missing")
                .font(.headline)
            Text("Bundled CLI \(build.version) · \(build.channel) · \(build.build) · \(build.abi)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button("Sync Remote CLI…") {
                confirmingSync = true
            }
        }
        .confirmationDialog("Sync Remote CLI?", isPresented: $confirmingSync, titleVisibility: .visible) {
            Button("Sync Remote CLI") { model.refresh(device, operation: request.operation, sync: request) }
        } message: {
            Text("Copy Linux CLI \(build.version) (\(build.build)) to the SSH account on \(device.host).")
        }
    }

    private func snapshotDetail(_ snapshot: LinuxPackageSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let info = Bundle.main.infoDictionary ?? [:]
                let version = info["CFBundleShortVersionString"] as? String ?? ""
                let appBuild = info["CFBundleVersion"] as? String ?? ""
                let channel = info["DuoReleaseChannel"] as? String ?? "stable"
                Text("App \(version) (\(appBuild)) · \(channel)")
                Text("Verified remote CLI \(safeText(snapshot.cli.version)) · schema \(snapshot.schema)")
                if let build = snapshot.cli.build, let channel = snapshot.cli.channel {
                    Text("Bundled and verified on device · \(safeText(channel)) · \(safeText(build))")
                        .textSelection(.enabled)
                }
                Text("Last result \(snapshot.receivedAt.formatted())")
                if let summary = snapshot.summary {
                    checkEvidence(snapshot, summary)
                } else {
                    Text("\(snapshot.packages.count) installed packages").font(.headline)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(snapshot.packages) { package in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: safeText(package.name)).fontWeight(.medium)
                                Text(verbatim: safeText(package.architecture)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(verbatim: safeText(package.installedVersion)).monospacedDigit()
                            if let candidate = package.candidateVersion {
                                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                Text(verbatim: safeText(candidate)).monospacedDigit()
                            }
                            if package.held { Label("Held", systemImage: "lock").labelStyle(.iconOnly).help("Held") }
                        }
                        .padding(.vertical, 6)
                        Divider()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.callout)
        }
        .defaultScrollAnchor(.top)
    }

    private func checkEvidence(_ snapshot: LinuxPackageSnapshot, _ summary: LinuxCheckSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !summary.complete {
                Label("Check Incomplete", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("\(snapshot.packages.count) known update candidates")
            } else if snapshot.packages.isEmpty {
                Text("No updates found").font(.headline)
            } else {
                Text("\(snapshot.packages.count) update candidates").font(.headline)
            }
            DisclosureGroup("APT Indexes") {
                Text("Checked \(safeText(summary.checkedAt))")
                switch summary.indexCoverage {
                case .none: Text("No package indexes available")
                case .partial: Text("Some package indexes are missing")
                case .complete: Text("All expected package indexes are available")
                }
                if !summary.unresolvedPackages.isEmpty {
                    Text("\(summary.unresolvedPackages.count) unresolved packages")
                }
                ForEach(Array(summary.repositories.enumerated()), id: \.offset) { _, repository in
                    let present = repository.indexes.filter { $0.file != nil }.count
                    Text("\(repositoryLabel(repository.source)) · \(present)/\(repository.indexes.count) indexes")
                    if let date = repository.date { Text("Published \(safeText(date))") }
                    if let until = repository.validUntil { Text("Valid until \(safeText(until))") }
                    if repository.expired { Text("Expired").foregroundStyle(.orange) }
                }
            }
        }
    }

    private func repositoryLabel(_ source: String) -> String {
        // Display the origin host only. Sources can contain userinfo, tokens
        // and private paths, including paths for local file repositories.
        if let host = URLComponents(string: source)?.host, !host.isEmpty {
            return safeText(host)
        }
        return String(localized: "APT repository")
    }

    private func safeText(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
    }
}
