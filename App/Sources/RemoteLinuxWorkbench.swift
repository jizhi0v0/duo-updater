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

    struct Package: Identifiable {
        let device: Device
        let row: LinuxPackageRow
        let held: Bool

        var id: String {
            let key = row.id
            return "remote:apt:\(device.id):\(key.architecture.count):\(key.architecture)\(key.name)"
        }
    }

    struct DeviceState {
        var snapshots: [LinuxPackageOperation: LinuxPackageSnapshot] = [:]
        var errors: [LinuxPackageOperation: String] = [:]
        var sync: LinuxCLISyncRequest?
        var pending: Set<LinuxPackageOperation> = []
        var queryRounds: [LinuxPackageOperation: Int] = [:]

        var checkComplete: Bool {
            sync == nil && !pending.contains(.check) && errors[.check] == nil
                && snapshots[.check]?.summary?.complete == true
        }

        var needsAttention: Bool {
            sync != nil || !errors.isEmpty || snapshots[.check]?.summary?.complete == false
        }
    }

    private let defaults = UserDefaults.standard
    private let devicesKey = "remoteLinuxDevices"
    private(set) var devices: [Device] = []
    var hostFilter: UUID? {
        didSet { rebuildPackages() }
    }
    var searchText = "" {
        didSet { filterPackages() }
    }
    private(set) var results: [UUID: DeviceState] = [:]
    private var scopedPackages: [Package] = []
    private(set) var visiblePackages: [Package] = []
    private(set) var candidateCount = 0
    private struct Query {
        let id: Int
        let manual: Bool
        let task: Task<Void, Never>
    }

    private var tasks: [UUID: Query] = [:]
    private var queryRound = 0
    private let manifest: Result<LinuxCLIManifest, any Error>

    init() {
        if let data = defaults.data(forKey: devicesKey),
           let saved = try? JSONDecoder().decode([Device].self, from: data) {
            devices = saved
        }
        manifest = Result {
            guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json",
                                            subdirectory: "LinuxCLI") else {
                throw RemoteLinuxError.invalidManifest
            }
            return try LinuxCLIManifest(contentsOf: url)
        }
    }

    var scopedDevices: [Device] {
        guard let hostFilter else { return devices }
        return devices.filter { $0.id == hostFilter }
    }

    private func rebuildPackages() {
        let packages = scopedDevices.flatMap { device -> [Package] in
            let state = results[device.id]
            let snapshots = state?.snapshots
            let listRound = state?.queryRounds[.list] ?? 0
            let checkRound = state?.queryRounds[.check] ?? 0
            var packages: [LinuxPackageID: Package] = [:]
            for row in snapshots?[.list]?.packages ?? [] {
                packages[row.id] = Package(device: device, row: row, held: row.held)
            }
            for row in snapshots?[.check]?.packages ?? [] {
                // An older check can enrich current inventory but cannot restore
                // a package that a later list no longer contains.
                let installed = packages[row.id]
                if checkRound < listRound && installed == nil { continue }
                if checkRound <= listRound, let installed {
                    guard installed.row.installedVersion == row.installedVersion else { continue }
                    packages[row.id] = Package(device: device, row: row, held: installed.held)
                } else {
                    packages[row.id] = Package(device: device, row: row, held: row.held)
                }
            }
            return Array(packages.values)
        }.sorted {
            ($0.row.name, $0.device.host, $0.row.architecture, $0.device.id.uuidString)
                < ($1.row.name, $1.device.host, $1.row.architecture, $1.device.id.uuidString)
        }
        scopedPackages = CLIToolPresentation.outdatedFirst(packages) { $0.row.candidateVersion != nil }
        candidateCount = scopedPackages.prefix(while: { $0.row.candidateVersion != nil }).count
        filterPackages()
    }

    private func filterPackages() {
        let query = SearchMatch.trimmed(searchText)
        visiblePackages = query.isEmpty ? scopedPackages : scopedPackages.filter {
            SearchMatch.matches(query, in: [$0.row.name, $0.device.host, $0.row.architecture])
        }
    }

    func add(host: String, identityPath: String?) throws -> Device {
        let device = Device(host: host, identityPath: identityPath)
        _ = try device.destination()
        devices.append(device)
        save()
        return device
    }

    func remove(_ device: Device) {
        tasks.removeValue(forKey: device.id)?.task.cancel()
        devices.removeAll { $0.id == device.id }
        results.removeValue(forKey: device.id)
        if hostFilter == device.id {
            hostFilter = nil
        } else {
            rebuildPackages()
        }
        save()
    }

    func isRunning(_ device: Device) -> Bool { tasks[device.id] != nil }

    func isRefreshing(_ device: Device) -> Bool { tasks[device.id]?.manual == true }

    func cancel(_ device: Device) {
        guard let query = tasks[device.id], let pending = results[device.id]?.pending else { return }
        for operation in pending {
            results[device.id]?.errors[operation] = String(localized: "Query canceled.")
        }
        query.task.cancel()
    }

    func backgroundCheck() {
        for device in devices {
            refresh(device, operations: [.check], approval: nil, manual: false)
        }
    }

    func stopBackgroundChecks() {
        for query in tasks.values where !query.manual {
            query.task.cancel()
        }
    }

    func refresh(_ device: Device, approval: LinuxCLISyncRequest? = nil) {
        refresh(device, operations: [.list, .check], approval: approval, manual: true)
    }

    private func refresh(
        _ device: Device, operations: [LinuxPackageOperation], approval: LinuxCLISyncRequest?, manual: Bool
    ) {
        let previous = tasks[device.id]
        if let previous {
            guard manual && !previous.manual else { return }
            previous.task.cancel()
        }
        results[device.id, default: DeviceState()].pending = Set(operations)
        queryRound += 1
        let id = queryRound
        let task = Task {
            defer {
                if tasks[device.id]?.id == id {
                    results[device.id]?.pending.removeAll()
                    tasks.removeValue(forKey: device.id)
                }
            }
            // A manual refresh needs both reads even when a background check
            // is already running. Close its session before starting the pair.
            await previous?.task.value
            do {
                try Task.checkCancellation()
                let client = RemoteLinuxClient(destination: try device.destination())
                try await client.queryManaged(operations, manifest: manifest.get(), approval: approval) {
                    @MainActor operation, outcome in
                    guard !Task.isCancelled else { return }
                    var state = self.results[device.id] ?? DeviceState()
                    state.sync = nil
                    switch outcome {
                    case .success(let snapshot):
                        if let prior = state.snapshots.values.first, prior.peer != snapshot.peer {
                            state.snapshots.removeAll()
                            state.queryRounds.removeAll()
                            state.errors = state.errors.filter { operations.contains($0.key) }
                        }
                        state.snapshots[operation] = snapshot
                        state.queryRounds[operation] = id
                        state.errors[operation] = nil
                    case .failure(let error):
                        state.errors[operation] = Self.message(for: error)
                    }
                    state.pending.remove(operation)
                    self.results[device.id] = state
                    if case .success = outcome { self.rebuildPackages() }
                }
            } catch RemoteLinuxError.syncRequired(let approval) {
                guard !Task.isCancelled else { return }
                results[device.id, default: DeviceState()].sync = approval
                for operation in operations { results[device.id]?.errors[operation] = nil }
            } catch {
                guard !Task.isCancelled else { return }
                results[device.id]?.sync = nil
                for operation in operations {
                    results[device.id, default: DeviceState()].errors[operation] = Self.message(for: error)
                }
            }
        }
        tasks[device.id] = Query(id: id, manual: manual, task: task)
    }

    private static func message(for error: any Error) -> String {
        if let error = error as? RemoteLinuxError { return error.localizedDescription }
        return String(localized: "Could not run the remote Linux query.")
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: devicesKey)
        }
    }
}

struct RemoteLinuxSidebar: View {
    @Bindable var model: RemoteLinuxWorkbenchModel
    let packages: [RemoteLinuxWorkbenchModel.Package]
    let searchText: String
    @Binding var expanded: Bool
    @Binding var selection: String?
    var focus: FocusState<WorkbenchWindowView.SidebarTab?>.Binding
    @State private var configuringHosts = false

    private let headerID = "remote:apt-header"

    var body: some View {
        let searching = !SearchMatch.trimmed(searchText).isEmpty
        let showsAPT = !packages.isEmpty || (!searching && model.scopedDevices.contains {
            model.results[$0.id]?.snapshots.isEmpty == false
        })
        let isExpanded = expanded || searching
        let order = isExpanded ? packages.map(\.id) : []
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Picker("Host", selection: $model.hostFilter) {
                    Text("All Hosts").tag(nil as UUID?)
                    ForEach(model.devices) { device in
                        Text(verbatim: device.host).tag(Optional(device.id))
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Host")
                Button("Configure Hosts…", systemImage: "gearshape") { configuringHosts = true }
                    .labelStyle(.iconOnly)
                    .help("Configure Hosts…")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            SidebarList(selection: $selection, order: order,
                        label: String(localized: "Remote Packages"), focus: focus, focusValue: .remote,
                        isSearching: searching,
                        fixedHeaders: fixedHeaders(order, showsAPT: showsAPT,
                                                   expanded: isExpanded, searching: searching)) {
                if showsAPT {
                    groupHeader(expanded: isExpanded, searching: searching, isFixed: false)
                        .id(headerID)
                    if isExpanded {
                        ForEach(packages) { package in
                            RemotePackageSidebarRow(package: package)
                                .sidebarRow(package.id, selection: $selection)
                        }
                    }
                }
            }
            .overlay {
                if searching && packages.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .onChange(of: order, initial: true) { _, ids in
            if selection.map(ids.contains) != true { selection = ids.first }
        }
        .sheet(isPresented: $configuringHosts) {
            RemoteHostConfiguration(model: model)
        }
    }

    private func fixedHeaders(
        _ order: [String], showsAPT: Bool, expanded: Bool, searching: Bool
    ) -> SidebarFixedGroupHeaders {
        guard showsAPT else { return .ungrouped }
        let targets = Dictionary(uniqueKeysWithValues: ([headerID] + order).enumerated().map {
            ($0.element, SidebarFixedGroupHeaders.Target(position: $0.offset, headerID: headerID))
        })
        return SidebarFixedGroupHeaders(targets: targets, initialHeaderID: headerID) { _ in
            AnyView(groupHeader(expanded: expanded, searching: searching, isFixed: true))
        }
    }

    private func groupHeader(expanded: Bool, searching: Bool, isFixed: Bool) -> some View {
        HomebrewGroupHeader(title: "APT", scrollID: headerID, isFixed: isFixed,
                            expanded: expanded, toggleDisabled: searching, toggle: {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            transaction.scrollContentOffsetAdjustmentBehavior = .disabled
            withTransaction(transaction) { self.expanded.toggle() }
        }) {
            Text(verbatim: "\(packages.count)")
                .font(.caption.monospacedDigit())
        }
        .padding(.trailing, 14)
        .sidebarFixedHeader(inlineID: isFixed ? nil : headerID)
    }
}

private struct RemotePackageSidebarRow: View {
    let package: RemoteLinuxWorkbenchModel.Package

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    name.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    host.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    host
                }
            }
            RemotePackageVersions(row: package.row, held: package.held)
                .font(.caption.monospacedDigit())
        }
        .lineLimit(1)
        .help("\(remoteText(package.row.name)) · \(remoteText(package.row.architecture)) · \(package.device.host)")
    }

    private var name: some View {
        Text(verbatim: remoteText(package.row.name))
            .font(.callout.weight(.medium))
            .truncationMode(.middle)
    }

    private var host: some View {
        Text(verbatim: package.device.host)
            .font(.caption)
            .foregroundStyle(.secondary)
            .truncationMode(.middle)
    }
}

private struct RemotePackageVersions: View {
    let row: LinuxPackageRow
    let held: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: remoteText(row.installedVersion))
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
            if let candidate = row.candidateVersion {
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(verbatim: remoteText(candidate))
                    .foregroundStyle(.tint)
                    .truncationMode(.middle)
            }
            if held {
                Label("Held", systemImage: "lock").labelStyle(.iconOnly).help("Held")
            }
        }
    }
}

struct RemoteLinuxDetail: View {
    let model: RemoteLinuxWorkbenchModel
    let package: RemoteLinuxWorkbenchModel.Package?
    @State private var showsHostStatus = false

    var body: some View {
        let devices = model.scopedDevices
        if devices.isEmpty {
            ContentUnavailableView("Linux Devices", systemImage: "server.rack",
                                   description: Text("Open Configure Hosts to add a Linux device."))
        } else {
            let refreshing = devices.filter(model.isRefreshing)
            let checking = devices.contains { model.results[$0.id]?.pending.contains(.check) == true }
            let candidates = model.candidateCount
            let noUpdates = devices.allSatisfy {
                let state = model.results[$0.id]
                return state?.checkComplete == true && state?.snapshots[.check]?.packages.isEmpty == true
            }
            let needsAttention = devices.filter { model.results[$0.id]?.needsAttention == true }.count
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Remote Packages").font(.title2.weight(.semibold))
                    Spacer()
                    if !refreshing.isEmpty {
                        ProgressView().controlSize(.small).accessibilityLabel("Refreshing remote packages")
                        Button("Cancel") { refreshing.forEach(model.cancel) }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        devices.forEach { model.refresh($0) }
                    }
                    .disabled(refreshing.count == devices.count)
                }
                .padding(.bottom, 12)

                HStack(spacing: 8) {
                    if candidates > 0 {
                        Text("\(candidates) update candidates")
                    } else if noUpdates {
                        Text("No updates found")
                    } else if checking {
                        Text("Checking for updates…")
                    } else {
                        Text("Update results unavailable")
                    }
                    if needsAttention > 0 {
                        Label("\(needsAttention) hosts need attention", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let package {
                            packageDetail(package)
                            Divider()
                        }
                        DisclosureGroup("Host Status", isExpanded: $showsHostStatus) {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(devices) { device in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: device.host).font(.headline)
                                        RemoteHostStatus(state: model.results[device.id])
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.top, 8)
                        }
                        .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 16)
                }
            }
            .padding(18)
        }
    }

    private func packageDetail(_ package: RemoteLinuxWorkbenchModel.Package) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: remoteText(package.row.name)).font(.title2.weight(.semibold))
            Text(verbatim: "APT · \(package.device.host) · \(remoteText(package.row.architecture))")
                .foregroundStyle(.secondary)
            RemotePackageVersions(row: package.row, held: package.held).font(.body.monospacedDigit())
        }
        .textSelection(.enabled)
        .id(package.id)
    }
}

private struct RemoteHostConfiguration: View {
    @Environment(\.dismiss) private var dismiss
    let model: RemoteLinuxWorkbenchModel
    @State private var selection: UUID?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Configure Hosts").font(.headline)
            HStack(spacing: 12) {
                List(model.devices, selection: $selection) { device in
                    Label(device.host, systemImage: "server.rack")
                        .tag(device.id)
                        .contextMenu {
                            Button("Remove Device", role: .destructive) {
                                model.remove(device)
                                if selection == device.id { selection = model.devices.first?.id }
                            }
                        }
                }
                .frame(width: 170)

                if let device = model.devices.first(where: { $0.id == selection }) {
                    RemoteHostConnection(model: model, device: device)
                        .id(device.id)
                } else {
                    ContentUnavailableView("Linux Devices", systemImage: "server.rack",
                                           description: Text("Select or add a Linux device."))
                }
            }
            HStack {
                Button("Add Device", systemImage: "plus") { adding = true }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 590, height: 370)
        .onAppear { selection = model.hostFilter ?? model.devices.first?.id }
        .sheet(isPresented: $adding) {
            RemoteHostForm { host, identity in
                let device = try model.add(host: host, identityPath: identity)
                selection = device.id
                model.refresh(device)
            }
        }
    }
}

private struct RemoteHostForm: View {
    @Environment(\.dismiss) private var dismiss
    let add: (String, String?) throws -> Void
    @State private var host = ""
    @State private var identityPath = ""
    @State private var issue: String?

    var body: some View {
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
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Add Device") {
                    do {
                        try add(host.trimmingCharacters(in: .whitespacesAndNewlines),
                                identityPath.isEmpty ? nil : (identityPath as NSString).expandingTildeInPath)
                        dismiss()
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

private struct RemoteHostConnection: View {
    let model: RemoteLinuxWorkbenchModel
    let device: RemoteLinuxWorkbenchModel.Device
    @State private var confirmingSync = false
    @State private var syncApproval: LinuxCLISyncRequest?

    var body: some View {
        let state = model.results[device.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: device.host).font(.headline)
                if let path = device.identityPath {
                    Text(verbatim: path).foregroundStyle(.secondary).textSelection(.enabled)
                }
                RemoteHostStatus(state: state)
                if model.isRunning(device) {
                    Button("Cancel") { model.cancel(device) }
                } else {
                    Button("Connect") { model.refresh(device) }
                    if let approval = state?.sync { syncNotice(approval) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Sync Remote CLI?", isPresented: $confirmingSync,
                            titleVisibility: .visible, presenting: syncApproval) { approval in
            Button("Sync Remote CLI") { model.refresh(device, approval: approval) }
        } message: { approval in
            Text("Copy Linux CLI \(approval.build.version) (\(approval.build.build)) to the SSH account on \(device.host).")
        }
    }

    private func syncNotice(_ approval: LinuxCLISyncRequest) -> some View {
        let build = approval.build
        return VStack(alignment: .leading, spacing: 6) {
            Text("Bundled CLI \(build.version) · \(build.channel) · \(build.build) · \(build.abi)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button("Sync Remote CLI…") {
                syncApproval = approval
                confirmingSync = true
            }
        }
    }
}

private struct RemoteHostStatus: View {
    let state: RemoteLinuxWorkbenchModel.DeviceState?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let sync = state?.sync {
                warning(sync.damaged ? String(localized: "Remote Linux CLI failed verification")
                                     : String(localized: "Linux CLI is missing"))
            }
            let listError = state?.errors[.list]
            let checkError = state?.errors[.check]
            if let listError, listError == checkError {
                warning(listError)
            } else {
                if let listError { warning(String(localized: "Installed · \(listError)")) }
                if let checkError { warning(String(localized: "Updates · \(checkError)")) }
            }
            if let list = state?.snapshots[.list] {
                Text("\(list.packages.count) installed packages · \(list.receivedAt.formatted())")
            }
            if let check = state?.snapshots[.check], let summary = check.summary {
                Text("Last update result \(check.receivedAt.formatted())")
                Text("\(check.packages.count) known update candidates")
                if !summary.complete { warning(String(localized: "Check Incomplete")) }
                checkEvidence(summary)
            }
            if let snapshot = state?.snapshots.values.max(by: { $0.receivedAt < $1.receivedAt }) {
                let info = Bundle.main.infoDictionary ?? [:]
                let version = info["CFBundleShortVersionString"] as? String ?? ""
                let build = info["CFBundleVersion"] as? String ?? ""
                let channel = info["DuoReleaseChannel"] as? String ?? "stable"
                Text("App \(version) (\(build)) · \(channel)")
                Text("Verified remote CLI \(remoteText(snapshot.cli.version)) · schema \(snapshot.schema)")
                if let build = snapshot.cli.build, let channel = snapshot.cli.channel {
                    Text("Bundled and verified on device · \(remoteText(channel)) · \(remoteText(build))")
                        .textSelection(.enabled)
                }
            }
            if state?.pending.isEmpty == false {
                Label("Connecting or querying device", systemImage: "arrow.clockwise")
            } else if state == nil {
                Text("No Package Results")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
    }

    private func checkEvidence(_ summary: LinuxCheckSummary) -> some View {
        DisclosureGroup("APT Indexes") {
            Text("Checked \(remoteText(summary.checkedAt))")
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
                if let date = repository.date { Text("Published \(remoteText(date))") }
                if let until = repository.validUntil { Text("Valid until \(remoteText(until))") }
                if repository.expired { Text("Expired").foregroundStyle(.orange) }
            }
        }
    }

    private func repositoryLabel(_ source: String) -> String {
        // Sources can contain userinfo, tokens and private paths.
        if let host = URLComponents(string: source)?.host, !host.isEmpty {
            return remoteText(host)
        }
        return String(localized: "APT repository")
    }
}

private func remoteText(_ text: String) -> String {
    String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
}
