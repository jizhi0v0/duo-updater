import Combine
import DuoUpdaterCore
import SwiftUI

@MainActor @Observable
final class RemoteLinuxWorkbenchModel {
    struct Device: Codable, Identifiable, Equatable {
        var id = UUID()
        let host: String
        let identityPath: String?
        var name: String?
        var port: UInt16?
        var backgroundEnabled: Bool?
        var system: String?
        var historyRoute: UUID?

        var historyTarget: CLIHistoryTarget { .remote(id, route: historyRoute) }

        var endpoint: String {
            guard let port else { return host }
            let start = host.lastIndex(of: "@").map { host.index(after: $0) } ?? host.startIndex
            let address = host[start...]
            if address.contains(":"), !address.hasPrefix("[") {
                return "\(host[..<start])[\(address)]:\(port)"
            }
            return "\(host):\(port)"
        }
        var title: String { name ?? endpoint }
        var checksInBackground: Bool { backgroundEnabled ?? true }

        func sameConnection(as other: Device) -> Bool {
            host == other.host && port == other.port && identityPath == other.identityPath
        }

        func destination() throws -> RemoteLinuxClient.Destination {
            try .init(host: host, identityFile: identityPath.map { URL(fileURLWithPath: $0) }, port: port)
        }
    }

    struct Package: Identifiable {
        let device: Device
        let source: LinuxPackageSource
        let row: LinuxPackageRow
        let held: Bool

        var id: String {
            "remote:\(source.id):\(device.id):\(row.itemKey)"
        }
    }

    struct SourceState {
        var source: LinuxPackageSource
        var snapshots: [LinuxPackageOperation: LinuxPackageSnapshot] = [:]
        var queryErrors: [LinuxPackageOperation: String] = [:]
        var unavailable = false

        // Directory availability is transient. A check-only pass can restore
        // a source without retrying (or clearing a real error from) its list.
        var errors: [LinuxPackageOperation: String] {
            var messages = queryErrors
            for operation in snapshots.keys {
                if unavailable {
                    messages[operation] = String(localized: "The remote package source is unavailable.")
                } else if !source.supports(operation) {
                    messages[operation] = String(localized: "Check Incomplete")
                }
            }
            return messages
        }

        var pending: Set<LinuxPackageOperation> = []
        var queryRounds: [LinuxPackageOperation: Int] = [:]

        mutating func fail(_ operation: LinuxPackageOperation, message: String) {
            queryErrors[operation] = message
            // Keep the selection during a refresh, but never present a failed file
            // inventory as evidence that an earlier match is still on disk.
            if source.isFingerprintSource {
                snapshots[operation] = nil
                queryRounds[operation] = nil
            }
        }

        mutating func receive(_ operation: LinuxPackageOperation, round: Int,
                              outcome: Result<LinuxPackageSnapshot, any Error>) {
            switch outcome {
            case .success(let snapshot):
                snapshots[operation] = snapshot
                queryRounds[operation] = round
                queryErrors[operation] = nil
            case .failure(let error):
                fail(operation, message: RemoteLinuxWorkbenchModel.message(for: error))
            }
            pending.remove(operation)
        }
    }

    struct DeviceState {
        var sources = ["apt": SourceState(source: .legacy)]
        var snapshots: [LinuxPackageSnapshot] { sources.values.flatMap { $0.snapshots.values } }
        var failed: Bool { sources.values.contains { !$0.errors.isEmpty } }
        var pending: Bool { sources.values.contains { !$0.pending.isEmpty } }

        mutating func prepare(_ directory: [LinuxPackageSource], operations: [LinuxPackageOperation], includeFingerprints: Bool) {
            let visible = directory.filter { !$0.isFingerprintSource || includeFingerprints || sources[$0.id] != nil }
            var next = Dictionary(uniqueKeysWithValues: visible.map { source in
                var state = sources[source.id] ?? SourceState(source: source)
                state.source = source
                state.unavailable = false
                state.pending = source.isFingerprintSource && !includeFingerprints ? [] : Set(operations.filter(source.supports))
                return (source.id, state)
            })
            // record(_:for:) discards snapshots if the SSH peer changed.
            for (id, var state) in sources where next[id] == nil && !state.snapshots.isEmpty && !state.source.isFingerprintSource {
                state.pending.removeAll()
                state.unavailable = true
                next[id] = state
            }
            if next.isEmpty {
                let source = LinuxPackageSource.unavailable
                var state = SourceState(source: source)
                state.queryErrors[.list] = String(localized: "No supported package source was detected on this host.")
                next[source.id] = state
            }
            sources = next
        }

        mutating func finish(error: String? = nil) {
            for id in sources.keys {
                if let error {
                    for op in sources[id]!.pending { sources[id]?.fail(op, message: error) }
                }
                sources[id]?.pending.removeAll()
            }
        }

        var cli: RemoteCLIRecord?
        var sync: LinuxCLISyncRequest? {
            if case .required(let request) = cli?.status { return request }
            return nil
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
    private(set) var scopedPackages: [Package] = []
    private(set) var visiblePackages: [Package] = []
    private(set) var multiHostGroups: Set<String> = []
    var groups: [String] {
        Set(scopedDevices.flatMap { (results[$0.id] ?? DeviceState()).sources.values.map(\.source.group) }).sorted()
    }

    func states(in group: String) -> [(Device, SourceState)] {
        scopedDevices.flatMap { device in
            (results[device.id] ?? DeviceState()).sources.values
                .filter { $0.source.group == group }.sorted { $0.source.id < $1.source.id }.map { (device, $0) }
        }
    }
    enum Phase { case verifying, installing, packages }

    private struct Query {
        var phase: Phase
        let id: Int
        let manual: Bool
        let includesInventory: Bool
        let task: Task<Void, Never>
    }

    private var tasks: [UUID: Query] = [:]
    let manifest: Result<LinuxCLIManifest, any Error>
    private var queryRound = 0
    private(set) var inspecting: Set<UUID> = []
    @ObservationIgnored private var inspectionWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    @ObservationIgnored private(set) lazy var lane = RefreshLane<Void>(
        "remote",
        decide: { trigger in
            switch trigger {
            case .manual:
                return .run((), because: "check all configured hosts")
            case .popoverOpen, .workbenchOpen, .workbenchFocus, .backgroundTick, .afterAction, .diskChanged, .backstopTick:
                return .skip(because: "automatic SSH checks follow the per-host schedule")
            }
        },
        work: { [weak self] in await self?.refreshAll() })

    private func refreshAll() async {
        // The filter only changes presentation. A busy host must not delay other hosts.
        await withTaskGroup(of: Void.self) { group in
            for device in devices {
                group.addTask { await self.refreshInventory(device) }
            }
        }
    }

    private func refreshInventory(_ device: Device) async {
        // A save or an approved install reads only package managers. Let it finish
        // before the explicit inventory, and never redirect that intent to an edited host.
        while !Task.isCancelled {
            if let current = tasks[device.id], current.manual {
                await current.task.value
                if current.includesInventory { return }
            } else if maintaining.contains(device.id) {
                // Maintenance can recheck one package source. An explicit refresh
                // still owes the user the other sources and the CLI inventory.
                await waitForInspection(device)
            } else {
                break
            }
        }
        guard !Task.isCancelled,
              devices.contains(where: { $0.id == device.id && $0.sameConnection(as: device) }) else { return }
        refresh(device, operations: [.list, .check], manual: true, includeFingerprints: true)
        await tasks[device.id]?.task.value
    }

    func beginInspection(_ device: Device) -> Bool {
        guard !isRunning(device) else { return false }
        return inspecting.insert(device.id).inserted
    }

    private func waitForInspection(_ device: Device) async {
        await withCheckedContinuation { continuation in
            inspectionWaiters[device.id, default: []].append(continuation)
        }
    }

    func endInspection(_ device: Device) {
        inspecting.remove(device.id)
        for waiter in inspectionWaiters.removeValue(forKey: device.id) ?? [] { waiter.resume() }
    }

    private let catalogUpdates: CLICatalogUpdates
    @ObservationIgnored private var catalogChanges: AnyCancellable?

    init(catalogUpdates: CLICatalogUpdates = .shared) {
        self.catalogUpdates = catalogUpdates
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
        catalogChanges = NotificationCenter.default.publisher(for: LocalIdentityStore.didChange, object: catalogUpdates)
            .sink { [weak self] _ in self?.rebuildPackages() }
    }

    var scopedDevices: [Device] {
        guard let hostFilter else { return devices }
        return devices.filter { $0.id == hostFilter }
    }

    private func rebuildPackages() {
        // A signed withdrawal can arrive after a query's final verification.
        // Also discard results for hosts hidden by the current filter. Counts
        // belong to the complete snapshot, so let the next manual check replace it.
        let revoked = catalogUpdates.revokedFingerprints
        if !revoked.isEmpty {
            for id in results.keys {
                guard let snapshot = results[id]?.sources["fingerprints"]?.snapshots[.list],
                      snapshot.packages.contains(where: { row in
                          row.fingerprint.map { revoked.contains($0.sha256) } == true
                      }) else { continue }
                let message = String(localized: "A release fingerprint was withdrawn. Refresh to check again.")
                results[id]?.sources["fingerprints"]?.fail(.list, message: message)
            }
        }
        let packages = scopedDevices.flatMap { device -> [Package] in
            guard let sources = results[device.id]?.sources else { return [] }
            return sources.values.flatMap { state -> [Package] in
                let snapshots = state.snapshots
                let listRound = state.queryRounds[.list] ?? 0
                let checkRound = state.queryRounds[.check] ?? 0
                var packages: [String: Package] = [:]
                for row in snapshots[.list]?.packages ?? [] {
                    packages[row.itemKey] = Package(device: device, source: state.source, row: row, held: row.held)
                }
                for row in snapshots[.check]?.packages ?? [] {
                    // An older check can enrich current inventory but cannot restore
                    // a package that a later list no longer contains.
                    let installed = packages[row.itemKey]
                    if checkRound < listRound && installed == nil { continue }
                    if checkRound <= listRound, let installed {
                        guard installed.row.installedVersion == row.installedVersion else { continue }
                        packages[row.itemKey] = Package(device: device, source: state.source, row: row, held: installed.held)
                    } else {
                        packages[row.itemKey] = Package(device: device, source: state.source, row: row, held: row.held)
                    }
                }
                return Array(packages.values)
            }
        }.sorted {
            ($0.source.group, $0.row.name, $0.device.host, $0.id)
                < ($1.source.group, $1.row.name, $1.device.host, $1.id)
        }
        let grouped = Dictionary(grouping: packages, by: { $0.source.group })
        // Search should not make host labels jump as individual rows disappear.
        multiHostGroups = Set(grouped.compactMap { group, rows in
            guard let first = rows.first else { return nil }
            return rows.contains { $0.device.id != first.device.id } ? group : nil
        })
        scopedPackages = grouped.keys.sorted().flatMap { group in
            CLIToolPresentation.outdatedFirst(grouped[group] ?? []) { $0.row.candidateVersion != nil }
        }
        filterPackages()
    }

    private func filterPackages() {
        let query = SearchMatch.trimmed(searchText)
        visiblePackages = query.isEmpty ? scopedPackages : scopedPackages.filter {
            SearchMatch.matches(query, in: [$0.source.group, $0.source.id, $0.row.name, $0.device.host,
                                            $0.device.title, $0.row.architecture, $0.row.fingerprint?.publisher,
                                            $0.row.fingerprintCopyLabel])
        }
    }

    func store(_ draft: Device) throws {
        var device = draft
        guard !maintaining.contains(device.id), !uninstalling.contains(device.id), !associating.contains(device.id)
        else { throw RemoteLinuxError.removalTargetChanged }
        _ = try device.destination()
        let index = devices.firstIndex { $0.id == device.id }
        let reconnect = index.map { !devices[$0].sameConnection(as: device) } ?? true
        if let index {
            // A new route has no authenticated history yet, even on the next
            // launch. Editing only the label or schedule keeps the old route.
            device.historyRoute = reconnect ? UUID() : devices[index].historyRoute
        }
        if reconnect, devices.contains(where: { $0.id != device.id && $0.sameConnection(as: device) }) {
            throw HostError.duplicate
        }
        if reconnect {
            // A rotated SSH key may reconnect to the same account. Outstanding
            // IDs remain scoped to the authenticated peer and account.
            tasks.removeValue(forKey: device.id)?.task.cancel()
            results.removeValue(forKey: device.id)
        } else if !device.checksInBackground, let task = tasks[device.id], !task.manual {
            task.task.cancel()
        }
        if let index { devices[index] = device } else { devices.append(device) }
        save()
        rebuildPackages()
        // Saving a host checks the package managers. Only an explicit inventory refresh reads CLI files.
        if reconnect { refresh(device, operations: [.list, .check], manual: true) }
    }

    enum HostError: LocalizedError {
        case duplicate
        var errorDescription: String? { String(localized: "This SSH connection is already configured.") }
    }

    var maintenance: PackageMaintenance?
    private var maintaining: Set<UUID> = []

    func openMaintenance(_ device: Device, source: String, package: Package? = nil) {
        guard maintenance == nil, devices.contains(device),
              let security = results[device.id]?.cli?.security,
              let state = results[device.id]?.sources[source], !state.unavailable,
              ["apt", "dnf5"].contains(source), state.source.supports(.check) else { return }
        maintenance = PackageMaintenance(device: device, source: source, security: security, package: package)
    }

    func accepts(_ operation: PackageMaintenance) -> Bool {
        let device = operation.device
        guard devices.contains(device), !isRunning(device), !inspecting.contains(device.id),
              !uninstalling.contains(device.id),
              let cli = results[device.id]?.cli, cli.verifiedBuild != nil, let peer = cli.security,
              operation.security.fingerprint == peer.fingerprint, operation.security.account == peer.account,
              let state = results[device.id]?.sources[operation.source],
              !state.unavailable, state.source.supports(.check) else { return false }
        return true
    }

    func perform(_ request: LinuxMaintenanceRequest, for operation: PackageMaintenance,
                 recheck: Bool) async throws -> LinuxMaintenanceResponse {
        let device = operation.device
        guard accepts(operation), request.source == operation.source, beginInspection(device)
        else { throw LinuxMaintenanceError.changed }
        maintaining.insert(device.id)
        defer {
            maintaining.remove(device.id)
            endInspection(device)
        }
        let client = RemoteLinuxClient(destination: try device.destination())
        let manifest = try manifest.get()
        let reply = try await client.maintain(request, verified: operation.security, manifest: manifest) { id in
            await operation.trackSubmission(id)
        }
        if recheck, let record = reply.records?.first, record.result != .pending {
            operation.rechecking = true
            defer { operation.rechecking = false }
            let source = operation.source
            queryRound += 1
            let round = queryRound
            results[device.id]?.sources[source]?.pending = [.list, .check]
            do {
                try await client.recheckPackages(source, verified: operation.security, manifest: manifest) {
                    @MainActor op, outcome in
                    self.results[device.id]?.sources[source]?.receive(op, round: round, outcome: outcome)
                    self.rebuildPackages()
                }
            } catch {
                for op in LinuxPackageOperation.allCases {
                    results[device.id]?.sources[source]?.receive(op, round: round, outcome: .failure(error))
                }
            }
            if let state = results[device.id]?.sources[source] {
                let warning = RemoteGroupWarnings(model: self, group: state.source.group).incompleteMessage(state)
                operation.recheck = ([state.errors[.list], state.errors[.check], warning].compactMap { $0 }).joined(separator: "\n")
            }
        }
        return reply
    }

    private var uninstalling: Set<UUID> = []
    private var associating: Set<UUID> = []

    func associate(_ name: String, product: CLIProduct, on device: Device, verified: RemoteLinuxClient.Security) async throws {
        guard devices.contains(device), !uninstalling.contains(device.id), beginInspection(device)
        else { throw CLIAssociationError.changed }
        associating.insert(device.id)
        defer {
            associating.remove(device.id)
            endInspection(device)
        }
        let client = RemoteLinuxClient(destination: try device.destination())
        try await client.associate(name, with: product, device: device.id, route: device.historyRoute,
                                   manifest: manifest.get(), verified: verified)
    }

    struct HistoryRetained: Error {
        let cliRemoved: Bool
    }

    func uninstallAndRemove(_ device: Device, build: LinuxCLIManifest.Build,
                            security: RemoteLinuxClient.Security) async throws {
        guard devices.contains(device), !uninstalling.contains(device.id), beginInspection(device) else {
            throw RemoteLinuxError.removalTargetChanged
        }
        uninstalling.insert(device.id)
        defer {
            uninstalling.remove(device.id)
            endInspection(device)
        }
        let client = RemoteLinuxClient(destination: try device.destination())
        try await client.uninstall(manifest.get(), build: build, security: security)
        if devices.contains(device) {
            // The verified CLI is already gone even if local cleanup fails.
            results.removeValue(forKey: device.id)
            rebuildPackages()
            try await forget(device, cliRemoved: true)
        }
    }

    func remove(_ device: Device, keepingHistory: Bool = false) async throws {
        guard devices.contains(device), !maintaining.contains(device.id), !associating.contains(device.id), uninstalling.insert(device.id).inserted else {
            throw RemoteLinuxError.removalTargetChanged
        }
        defer { uninstalling.remove(device.id) }
        if keepingHistory {
            // A separate confirmation after a failed reset. Never repeat a remote operation.
            tasks.removeValue(forKey: device.id)?.task.cancel()
            disconnect(device)
        } else {
            try await forget(device, cliRemoved: false)
        }
    }

    private func forget(_ device: Device, cliRemoved: Bool) async throws {
        tasks.removeValue(forKey: device.id)?.task.cancel()
        do {
            try await LocalIdentityStore.shared.reset(.remote(device.id))
        } catch {
            results[device.id]?.finish()
            throw HistoryRetained(cliRemoved: cliRemoved)
        }
        guard devices.contains(device) else { throw RemoteLinuxError.removalTargetChanged }
        disconnect(device)
    }

    private func disconnect(_ device: Device) {
        PackageMaintenance.removeTracking(for: device.id)
        devices.removeAll { $0.id == device.id }
        results.removeValue(forKey: device.id)
        if devices.count < 2 || hostFilter == device.id {
            hostFilter = nil
        } else {
            rebuildPackages()
        }
        save()
    }

    func record(_ record: RemoteCLIRecord, for device: Device) {
        guard devices.contains(where: { $0.id == device.id && $0.sameConnection(as: device) }) else { return }
        if let security = record.security, let state = results[device.id],
           state.snapshots.contains(where: { !security.matches($0.peer) }) {
            results[device.id] = DeviceState()
            rebuildPackages()
        }
        results[device.id, default: DeviceState()].cli = record
    }

    func phase(_ device: Device) -> Phase? { tasks[device.id]?.phase }

    func isRunning(_ device: Device) -> Bool { tasks[device.id] != nil }

    func backgroundCheck() {
        for device in devices where device.checksInBackground {
            refresh(device, operations: [.check], manual: false)
        }
    }

    func stopBackgroundChecks() {
        for query in tasks.values where !query.manual {
            query.task.cancel()
        }
    }

    func refresh(_ device: Device, approval: LinuxCLISyncRequest) {
        refresh(device, operations: [.list, .check], manual: true, approval: approval)
    }

    private func refresh(
        _ device: Device, operations: [LinuxPackageOperation], manual: Bool,
        includeFingerprints: Bool = false, approval: LinuxCLISyncRequest? = nil
    ) {
        guard !maintaining.contains(device.id), !uninstalling.contains(device.id), manual || !inspecting.contains(device.id) else { return }
        let previous = tasks[device.id]
        if let previous {
            guard manual && !previous.manual else { return }
            previous.task.cancel()
        }
        var initial = results[device.id] ?? DeviceState()
        for (id, state) in initial.sources {
            if state.source.isFingerprintSource && !includeFingerprints { continue }
            initial.sources[id]?.pending = Set(operations.filter(state.source.supports))
        }
        results[device.id] = initial
        queryRound += 1
        let id = queryRound
        let task = Task {
            defer {
                if tasks[device.id]?.id == id {
                    results[device.id]?.finish()
                    tasks.removeValue(forKey: device.id)
                }
            }
            // A manual refresh needs both reads even when a background check
            // is already running. Close its session before starting the pair.
            await previous?.task.value
            // The manual pass owns this read even when a connection test must finish first.
            if inspecting.contains(device.id), !Task.isCancelled {
                await waitForInspection(device)
            }
            do {
                try Task.checkCancellation()
                let client = RemoteLinuxClient(destination: try device.destination())
                try await client.queryManaged(operations, manifest: manifest.get(), approval: approval, manualOnly: true,
                                              includeFingerprints: includeFingerprints, identityDeviceID: device.id,
                                              identityRoute: device.historyRoute,
                                              verified: { @MainActor build, security, sources in
                    guard !Task.isCancelled else { return }
                    self.tasks[device.id]?.phase = .packages
                    self.record(.init(status: .verified(build), security: security), for: device)
                    self.results[device.id]?.prepare(sources, operations: operations, includeFingerprints: includeFingerprints)
                    self.rebuildPackages()
                }) {
                    @MainActor sourceID, operation, outcome in
                    guard !Task.isCancelled else { return }
                    self.results[device.id]?.sources[sourceID]?.receive(operation, round: id, outcome: outcome)
                    self.rebuildPackages()
                }
            } catch RemoteLinuxError.syncRequired(let approval) {
                guard !Task.isCancelled else { return }
                record(.init(status: .required(approval), security: approval.security), for: device)
                // Sync approval is package-only. Do not carry its temporary
                // preflight error into the next verified inventory.
                if includeFingerprints { results[device.id]?.sources.removeValue(forKey: "fingerprints") }
                results[device.id]?.finish(error: String(localized: "Check Incomplete"))
                if includeFingerprints { rebuildPackages() }
            } catch {
                guard !Task.isCancelled else { return }
                record(.init(status: .unavailable(Self.message(for: error))), for: device)
                results[device.id]?.finish(error: Self.message(for: error))
                if includeFingerprints { rebuildPackages() }
            }
        }
        tasks[device.id] = Query(phase: approval == nil ? .verifying : .installing, id: id, manual: manual,
                                 includesInventory: includeFingerprints, task: task)
    }

    nonisolated private static func message(for error: any Error) -> String {
        if let error = error as? RemoteLinuxError { return error.localizedDescription }
        return String(localized: "Could not run the remote Linux query.")
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: devicesKey)
        }
    }
}

struct RemoteHostFilter: View {
    @Bindable var model: RemoteLinuxWorkbenchModel
    let manageHosts: () -> Void

    var body: some View {
        let selected = model.devices.first { $0.id == model.hostFilter }
        let title = selected?.title ?? String(localized: "All Hosts")
        Menu {
            Picker("Host", selection: $model.hostFilter) {
                Text("All Hosts").tag(nil as UUID?)
                ForEach(model.devices) { device in
                    Text(verbatim: device.title).tag(Optional(device.id))
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Manage Hosts…", systemImage: "gearshape", action: manageHosts)
        } label: {
            Image(systemName: "server.rack")
                .foregroundStyle(selected == nil ? Color.secondary : Color.accentColor)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .tint(selected == nil ? Color.secondary : Color.accentColor)
        .padding(.horizontal, 4)
        .frame(height: 22)
        .background(selected == nil ? Color.clear : Color.accentColor.opacity(0.22),
                    in: RoundedRectangle(cornerRadius: 6))
        .help(Text(verbatim: title))
        .accessibilityLabel("Host")
        .accessibilityValue(Text(verbatim: title))
    }
}

struct RemoteLinuxSidebar: View {
    @Bindable var model: RemoteLinuxWorkbenchModel
    let packages: [RemoteLinuxWorkbenchModel.Package]
    let searchText: String
    @Binding var collapsed: Set<String>
    @Binding var selection: String?
    var focus: FocusState<WorkbenchWindowView.SidebarTab?>.Binding
    @Binding var addingHost: Bool

    private func headerID(_ group: String) -> String { "remote:header:" + group }

    var body: some View {
        let searching = !SearchMatch.trimmed(searchText).isEmpty
        let groups = model.groups
        let rows = Dictionary(grouping: packages.filter { searching || !collapsed.contains($0.source.group) },
                              by: { $0.source.group })
        let order = groups.flatMap { rows[$0]?.map(\.id) ?? [] }
        SidebarList(selection: $selection, order: order,
                    label: String(localized: "Remote Packages"), focus: focus, focusValue: .remote,
                    isSearching: searching,
                    fixedHeaders: fixedHeaders(groups, rows: rows, searching: searching)) {
            ForEach(groups, id: \.self) { group in
                groupHeader(group, searching: searching, isFixed: false).id(headerID(group))
                RemoteGroupSummary(model: model, group: group)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                ForEach(rows[group] ?? []) { package in
                    RemotePackageSidebarRow(package: package, showsHost: model.multiHostGroups.contains(group))
                        .sidebarRow(package.id, selection: $selection)
                }
            }
        }
        .onChange(of: order, initial: true) { _, ids in
            if selection.map(ids.contains) != true { selection = ids.first }
        }
        .sheet(item: $model.maintenance) { operation in
            PackageMaintenanceSheet(model: model, operation: operation)
        }
        .sheet(isPresented: $addingHost) {
            RemoteHostForm(model: model) { _ in
                model.searchText = ""
                collapsed.removeAll()
                model.hostFilter = nil
            }
        }
    }

    private func fixedHeaders(
        _ groups: [String], rows: [String: [RemoteLinuxWorkbenchModel.Package]], searching: Bool
    ) -> SidebarFixedGroupHeaders {
        var targets: [String: SidebarFixedGroupHeaders.Target] = [:]
        for group in groups {
            let header = headerID(group)
            for id in [header] + (rows[group]?.map(\.id) ?? []) {
                targets[id] = .init(position: targets.count, headerID: header)
            }
        }
        return SidebarFixedGroupHeaders(targets: targets, initialHeaderID: groups.first.map(headerID)) { id in
            guard let group = groups.first(where: { headerID($0) == id }) else { return nil }
            return AnyView(groupHeader(group, searching: searching, isFixed: true))
        }
    }

    private func groupHeader(_ group: String, searching: Bool, isFixed: Bool) -> some View {
        HomebrewGroupHeader(title: group, scrollID: headerID(group), isFixed: isFixed,
                            expanded: searching || !collapsed.contains(group), toggleDisabled: searching, toggle: {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            transaction.scrollContentOffsetAdjustmentBehavior = .disabled
            withTransaction(transaction) { collapsed.formSymmetricDifference([group]) }
        }) {
            RemoteGroupWarnings(model: model, group: group)
            let sources = model.states(in: group).filter { ["apt", "dnf5"].contains($0.1.source.id) && $0.1.source.supports(.check) }
            if !sources.isEmpty {
                Menu {
                    ForEach(sources, id: \.0.id) { device, state in
                        Button(device.title + " · " + state.source.id.uppercased()) {
                            model.openMaintenance(device, source: state.source.id)
                        }
                        .disabled(model.results[device.id]?.cli?.verifiedBuild == nil || state.unavailable)
                    }
                } label: {
                    Label("Package maintenance", systemImage: "wrench.and.screwdriver")
                }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                .help("Refresh repositories, upgrade packages or check history")
            }
            if model.states(in: group).contains(where: { $0.1.source.id == "apt" }) { RemoteAPTInfoButton(model: model) }
        }
        .padding(.trailing, 14)
        .sidebarFixedHeader(inlineID: isFixed ? nil : headerID(group))
    }
}

private func fingerprintCounts(matched: Int, unmatched: Int) -> String {
    String(localized: "\(matched) matched · \(unmatched) unmatched")
}

private struct RemoteGroupSummary: View {
    let model: RemoteLinuxWorkbenchModel
    let group: String

    var body: some View {
        let states = model.states(in: group)
        let packages = model.scopedPackages.filter { $0.source.group == group }
        let candidates = packages.filter { $0.row.candidateVersion != nil }.count
        let hasList = states.allSatisfy { $0.1.snapshots[.list] != nil }
        let inventories = states.compactMap { $0.1.snapshots[.list]?.fingerprints }
        let complete = states.allSatisfy { device, state in
            guard case .verified = model.results[device.id]?.cli?.status else { return false }
            return !state.pending.contains(.check) && state.errors[.check] == nil
                && state.snapshots[.check]?.summary?.complete == true && state.snapshots[.check]?.packages.isEmpty == true
        }
        HStack(spacing: 6) {
            if !inventories.isEmpty && inventories.count == states.count {
                Text(verbatim: fingerprintCounts(matched: packages.count, unmatched: inventories.reduce(0) { $0 + $1.unmatched }))
            } else if hasList {
                Text("\(packages.count) packages")
            }
            if candidates > 0 {
                if hasList { Text(verbatim: "·") }
                Text("\(candidates) update candidates").foregroundStyle(.tint)
            } else if complete {
                Text("No updates found")
            } else if states.contains(where: { $0.1.pending.contains(.check) }) {
                Text("Checking for updates…")
            } else if states.contains(where: { $0.1.source.supports(.check) }) {
                Text("Update results unavailable")
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct RemoteGroupWarnings: View {
    let model: RemoteLinuxWorkbenchModel
    let group: String

    var body: some View {
        let hosts = Dictionary(grouping: model.states(in: group), by: { $0.0.id })
        let failures = model.scopedDevices.compactMap { device -> SummaryDetail? in
            guard let entries = hosts[device.id] else { return nil }
            if let sync = model.results[device.id]?.sync {
                return SummaryDetail(title: device.title, message: sync.statusText)
            }
            let messages = entries.compactMap { _, state -> String? in
                guard !state.errors.isEmpty else { return nil }
                if state.source.isFingerprintSource { return state.errors[.list] }
                let list = state.errors[.list].map { String(localized: "Installed · \($0)") }
                let check = state.errors[.check].map { String(localized: "Updates · \($0)") }
                return state.source.id + " · " + [list, check].compactMap { $0 }.joined(separator: "\n")
            }
            guard !messages.isEmpty else { return nil }
            return SummaryDetail(title: device.title, message: messages.joined(separator: "\n"))
        }
        let incomplete = model.scopedDevices.compactMap { device -> SummaryDetail? in
            guard model.results[device.id]?.sync == nil, let entries = hosts[device.id] else { return nil }
            let messages = entries.compactMap { _, state in incompleteMessage(state) }
            guard !messages.isEmpty else { return nil }
            return SummaryDetail(title: device.title, message: messages.joined(separator: "\n"))
        }
        HStack(spacing: 6) {
            mark(incomplete, symbol: "questionmark.circle")
            mark(failures, symbol: "exclamationmark.triangle")
        }
        .font(.caption)
    }

    func incompleteMessage(_ state: RemoteLinuxWorkbenchModel.SourceState) -> String? {
        if state.source.isFingerprintSource {
            return state.snapshots[.list]?.observationCoverage?.explanation
        }
        guard state.errors[.check] == nil, let summary = state.snapshots[.check]?.summary,
              !summary.complete else { return nil }
        let message = String(localized: "Check Incomplete")
        if let issues = summary.dnf5 { return dnf5Warning(issues) }
        guard state.source.id == "apt" else { return state.source.id + " · " + message }
        var reasons = [message]
        switch summary.indexCoverage {
        case .none: reasons.append(String(localized: "No package indexes available"))
        case .partial: reasons.append(String(localized: "Some package indexes are missing"))
        case .complete: break
        }
        if !summary.unresolvedPackages.isEmpty {
            reasons.append(String(localized: "\(summary.unresolvedPackages.count) unresolved packages"))
        }
        for repo in summary.repositories where repo.expired {
            reasons.append(repositoryLabel(repo.source) + " · " + String(localized: "Expired"))
        }
        return reasons.joined(separator: "\n")
    }

    @ViewBuilder
    private func mark(_ details: [SummaryDetail], symbol: String) -> some View {
        if !details.isEmpty {
            HStack(spacing: 4) {
                SummaryDetailButton(content: .tools(details), symbol: symbol,
                                    accessibilityTitle: String(localized: "Hosts needing attention: \(details.count)"))
                Text(verbatim: "\(details.count)")
            }
            .fixedSize()
            .foregroundStyle(.orange)
        }
    }
}

private struct RemoteAPTInfoButton: View {
    let model: RemoteLinuxWorkbenchModel
    @State private var showing = false

    private struct Entry: Identifiable {
        let id: UUID
        let host: String?
        let paths: LinuxAPTPaths

        var tooltip: String {
            [host, paths.binary, paths.status, paths.lists].compactMap { $0 }.joined(separator: "\n")
        }
    }

    var body: some View {
        let devices = model.scopedDevices.filter { model.results[$0.id]?.sources["apt"] != nil }
        let entries = devices.compactMap { device -> Entry? in
            guard let state = model.results[device.id], state.sync == nil, state.sources["apt"]?.errors[.list] == nil,
                  let paths = state.sources["apt"]?.snapshots[.list]?.aptPaths else { return nil }
            return Entry(id: device.id, host: devices.count > 1 ? device.title : nil, paths: paths)
        }
        if !entries.isEmpty {
            Button { showing.toggle() } label: {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .accessibilityLabel(Text(verbatim: "Manager paths"))
            .help(Text(verbatim: entries.map(\.tooltip).joined(separator: "\n\n")))
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                Group {
                    if entries.count > 2 {
                        ScrollView { pathRows(entries) }.frame(height: 350)
                    } else {
                        pathRows(entries)
                    }
                }
                .frame(width: 380, alignment: .leading)
                .padding(12)
            }
        }
    }

    private func pathRows(_ entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(entries) { entry in
                if let host = entry.host { Text(verbatim: host).font(.headline) }
                WorkbenchWindowView.ManagedPathRow(label: "Binary", path: entry.paths.binary)
                WorkbenchWindowView.ManagedPathRow(label: "Data", path: entry.paths.status)
                WorkbenchWindowView.ManagedPathRow(label: "APT Indexes (global default)", path: entry.paths.lists)
                if entry.id != entries.last?.id { Divider() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RemotePackageIcon: View {
    let size: CGFloat

    var body: some View {
        LogoTile(tint: .orange, size: size) {
            Image(systemName: "shippingbox")
                .font(.system(size: size * 0.60))
                .foregroundStyle(.orange)
        }
    }
}

private struct RemotePackageSidebarRow: View {
    let package: RemoteLinuxWorkbenchModel.Package
    let showsHost: Bool

    var body: some View {
        let row = package.row
        let installed = remoteText(row.installedVersion)
        let versions = row.candidateVersion.map { installed + " → " + remoteText($0) } ?? installed
        HStack(spacing: 8) {
            RemotePackageIcon(size: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: remoteText(row.name)).font(.body)
                    if package.held {
                        Label("Held", systemImage: "lock").labelStyle(.iconOnly).help("Held")
                    }
                    if row.fingerprint != nil {
                        let label = row.architecture + (row.fingerprintCopyLabel.map { " " + $0 } ?? "")
                        Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
                    } else if package.source.id != "apt" {
                        Text(verbatim: package.source.id).font(.caption).foregroundStyle(.secondary)
                    }
                    if showsHost {
                        Text(verbatim: package.device.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    if let candidate = row.candidateVersion {
                        Text(verbatim: installed)
                        Image(systemName: "arrow.right")
                        WorkbenchVersions.target(remoteText(candidate))
                    } else {
                        Text(verbatim: installed).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .help("\(remoteText(row.name)) · \(remoteText(row.architecture)) · \(package.device.host)\n\(versions)")
    }
}

struct RemoteLinuxDetail: View {
    let model: RemoteLinuxWorkbenchModel
    let package: RemoteLinuxWorkbenchModel.Package?
    let addHost: () -> Void
    let manageHosts: () -> Void

    var body: some View {
        let devices = model.scopedDevices
        if devices.isEmpty {
            ContentUnavailableView {
                Label("Remote Hosts", systemImage: "server.rack")
            } description: {
                Text("Check Linux hosts for package updates over SSH.")
            } actions: {
                Button("Add Host…", action: addHost).buttonStyle(.borderedProminent)
            }
        } else if let package {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    RemotePackageIcon(size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: remoteText(package.row.name))
                            .font(.title2.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            let installed = remoteText(package.row.installedVersion)
                            if let candidate = package.row.candidateVersion {
                                WorkbenchVersions.line(installed, remoteText(candidate))
                            } else {
                                Text(verbatim: installed)
                            }
                            if model.multiHostGroups.contains(package.source.group) {
                                Text(verbatim: "·")
                                Text("via \(package.device.title)")
                                    .truncationMode(.middle)
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    Spacer()
                    if ["apt", "dnf5"].contains(package.source.id) {
                        Button("Package maintenance") {
                            model.openMaintenance(package.device, source: package.source.id, package: package)
                        }
                        .disabled(model.results[package.device.id]?.cli?.verifiedBuild == nil)
                    }
                }
                .padding(16)
                Divider()
                ScrollView {
                    packageDetail(package)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                }
            }
        } else if devices.contains(where: { model.results[$0.id]?.sync != nil || model.results[$0.id]?.failed == true }) {
            ContentUnavailableView {
                Label("Remote Hosts", systemImage: "exclamationmark.triangle")
            } description: {
                if devices.count == 1, let device = devices.first, let request = model.results[device.id]?.sync {
                    Text(verbatim: request.statusText)
                }
            } actions: {
                Button("Manage Hosts…", action: manageHosts)
            }
        } else if !SearchMatch.trimmed(model.searchText).isEmpty && model.visiblePackages.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else {
            ContentUnavailableView("Remote Packages", systemImage: "shippingbox")
        }
    }

    private func packageDetail(_ package: RemoteLinuxWorkbenchModel.Package) -> some View {
        let row = package.row
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
            if let fingerprint = row.fingerprint {
                GridRow {
                    Text("Release source").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(verbatim: fingerprint.publisher)
                }
                GridRow {
                    Text("Installed by").foregroundStyle(.secondary)
                    Text("Unknown")
                }
                if let list = model.results[package.device.id]?.sources[package.source.id]?.snapshots[.list],
                   let links = list.linkCounts(for: row) {
                    if links.hardLinks > 0 {
                        GridRow {
                            Text("Additional hard links").foregroundStyle(.secondary)
                            Text(verbatim: links.hardLinks.formatted())
                        }
                    }
                    if links.symlinks > 0 {
                        GridRow {
                            Text("Symbolic links").foregroundStyle(.secondary)
                            Text(verbatim: links.symlinks.formatted())
                        }
                    }
                }
                GridRow {
                    Text(verbatim: "SHA-256").foregroundStyle(.secondary)
                    // Avoid automatic hyphens in the digest at narrow detail widths.
                    HStack(alignment: .firstTextBaseline) {
                        let digest = fingerprint.sha256
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: digest).fixedSize()
                            Text(verbatim: "\(digest.prefix(32))\n\(digest.suffix(32))")
                                .lineLimit(2).minimumScaleFactor(0.7)
                        }
                        .font(.callout.monospaced())
                        .accessibilityLabel(Text(verbatim: digest))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(digest, forType: .string)
                        } label: {
                            Label("Copy “\(digest)”", systemImage: "doc.on.doc")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help(String(localized: "Copy “\(digest)”"))
                    }
                }
            } else if package.source.id != "apt" {
                GridRow {
                    Text("Source").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(verbatim: package.source.group + " · " + package.source.id)
                }
            }
            if !row.architecture.isEmpty {
                GridRow {
                    Text("Architecture").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(verbatim: remoteText(row.architecture))
                }
            }
            if package.held {
                GridRow {
                    Text("Held").foregroundStyle(.secondary)
                    Image(systemName: "lock")
                }
            }
            if let sources = row.candidateSources, !sources.isEmpty {
                GridRow {
                    Text("Source").foregroundStyle(.secondary)
                    Text(verbatim: sources.map { source in
                        repositoryLabel(String(source.prefix { !$0.isWhitespace }))
                    }.joined(separator: "\n"))
                }
            }
        }
        .frame(maxWidth: 640, alignment: .topLeading)
        .textSelection(.enabled)
        .id(package.id)
    }
}

struct RemoteHostConnection: View {
    let model: RemoteLinuxWorkbenchModel
    let device: RemoteLinuxWorkbenchModel.Device
    var body: some View {
        let state = model.results[device.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let snapshot = state?.snapshots.max(by: { $0.receivedAt < $1.receivedAt }) {
                    let info = Bundle.main.infoDictionary ?? [:]
                    let version = info["CFBundleShortVersionString"] as? String ?? ""
                    let build = info["CFBundleVersion"] as? String ?? ""
                    let channel = info["DuoReleaseChannel"] as? String ?? "stable"
                    Text("App \(version) (\(build)) · \(channel)")
                    Text("Last package query · CLI \(remoteText(snapshot.cli.version)) · schema \(snapshot.schema)")
                    if let build = snapshot.cli.build, let channel = snapshot.cli.channel {
                        Text("Bundled and verified on device · \(remoteText(channel)) · \(remoteText(build))")
                            .textSelection(.enabled)
                    }
                }
                RemoteQueryStatus(state: state)
                if let summary = state?.sources["apt"]?.snapshots[.check]?.summary { checkEvidence(summary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.visible)
        .scrollIndicatorsFlash(onAppear: true)
    }

    private func checkEvidence(_ summary: LinuxCheckSummary) -> some View {
        DisclosureGroup("APT Indexes") {
            VStack(alignment: .leading, spacing: 5) {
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct RemoteQueryStatus: View {
    let state: RemoteLinuxWorkbenchModel.DeviceState?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let sync = state?.sync {
                warning(sync.statusText)
            }
            ForEach((state?.sources.values.map { $0 } ?? []).sorted { $0.source.id < $1.source.id }, id: \.source.id) { source in
                if source.source.isFingerprintSource {
                    Text("Release fingerprints").bold()
                } else {
                    Text(verbatim: source.source.group + " · " + source.source.id).bold()
                }
                let listError = state?.sync == nil ? source.errors[.list] : nil
                let checkError = state?.sync == nil ? source.errors[.check] : nil
                if let listError, listError == checkError {
                    warning(listError)
                } else {
                    if let listError {
                        warning(source.source.isFingerprintSource ? listError : String(localized: "Installed · \(listError)"))
                    }
                    if let checkError { warning(String(localized: "Updates · \(checkError)")) }
                }
                if let list = source.snapshots[.list] {
                    if let inventory = list.fingerprints {
                        let counts = fingerprintCounts(matched: list.packages.count, unmatched: inventory.unmatched)
                        Text(verbatim: counts + " · " + list.receivedAt.formatted())
                        if let message = list.observationCoverage?.explanation { warning(message) }
                    } else {
                        Text("\(list.packages.count) installed packages · \(list.receivedAt.formatted())")
                    }
                }
                if let check = source.snapshots[.check], let summary = check.summary {
                    Text("Last update result \(check.receivedAt.formatted())")
                    Text("\(check.packages.count) known update candidates")
                    if !summary.complete {
                        warning(summary.dnf5.map(dnf5Warning) ?? String(localized: "Check Incomplete"))
                    }
                }
            }
            if state?.pending == true {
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
}

private func dnf5Warning(_ issues: LinuxCheckSummary.DNF5Issues) -> String {
    var reasons = [String(localized: "Check Incomplete")]
    if !issues.staleRepositories.isEmpty {
        let repos = issues.staleRepositories.map(remoteText).joined(separator: ", ")
        reasons.append(String(localized: "Outdated repository metadata: \(repos)"))
        reasons.append(String(localized: "Refresh DNF metadata on the host, then check again."))
    }
    if !issues.unmatchedPackages.isEmpty {
        let packages = issues.unmatchedPackages.map(remoteText).joined(separator: ", ")
        reasons.append(String(localized: "No matching installed architecture: \(packages)"))
    }
    return reasons.joined(separator: "\n")
}

private func repositoryLabel(_ source: String) -> String {
    // Sources can contain userinfo, tokens and private paths.
    if let host = URLComponents(string: source)?.host, !host.isEmpty {
        return remoteText(host)
    }
    return String(localized: "APT repository")
}

private func remoteText(_ text: String) -> String {
    String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
}
