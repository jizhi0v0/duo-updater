import DuoUpdaterCore
import SwiftUI

protocol RemotePackageQuerying: Sendable {
    func queryManaged(
        _ operations: [LinuxPackageOperation], manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest?,
        manualOnly: Bool,
        verified: @escaping @Sendable (LinuxCLIManifest.Build, RemoteLinuxClient.Security, [LinuxPackageSource]) async -> Void,
        missingInventory: @escaping @Sendable () async -> Set<String>,
        receive: @escaping @Sendable (String, LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws
}

extension RemoteLinuxClient: RemotePackageQuerying {}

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
        var inventoryAttemptKey: String { "remoteInventoryAttempt." + id.uuidString }
        var inventoryDateKey: String { "remoteInventoryDate." + id.uuidString }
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

        mutating func receive(_ operation: LinuxPackageOperation, round: Int,
                              outcome: Result<LinuxPackageSnapshot, any Error>) {
            switch outcome {
            case .success(let snapshot):
                snapshots[operation] = snapshot
                queryRounds[operation] = round
                queryErrors[operation] = nil
            case .failure(let error):
                queryErrors[operation] = RemoteLinuxWorkbenchModel.message(for: error)
            }
            pending.remove(operation)
        }
    }

    struct DeviceState {
        var sources = ["apt": SourceState(source: .legacy)]
        var snapshots: [LinuxPackageSnapshot] { sources.values.flatMap { $0.snapshots.values } }
        var failed: Bool { sources.values.contains { !$0.errors.isEmpty } }
        var pending: Bool { sources.values.contains { !$0.pending.isEmpty } }

        mutating func prepare(_ directory: [LinuxPackageSource], operations: [LinuxPackageOperation]) {
            var next = Dictionary(uniqueKeysWithValues: directory.map { source in
                var state = sources[source.id] ?? SourceState(source: source)
                state.source = source
                state.unavailable = false
                state.pending = Set(operations.filter(source.supports))
                return (source.id, state)
            })
            // record(_:for:) discards snapshots if the SSH peer changed.
            for (id, var state) in sources where next[id] == nil && !state.snapshots.isEmpty {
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
                    for op in sources[id]!.pending { sources[id]?.queryErrors[op] = error }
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

    private let defaults: UserDefaults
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
        let listOnly: Bool
        var checkDue = false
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
                return .skip(because: "the visible Remote sidebar handles inventory separately")
            }
        },
        work: { [weak self] in await self?.refreshAll() })

    private func refreshAll() async {
        // A filter only changes presentation. Start all reads before awaiting any host.
        for device in devices { refresh(device) }
        let reads = tasks.values.map(\.task)
        for read in reads { await read.value }
    }

    func beginInspection(_ device: Device) -> Bool {
        guard !isRunning(device) else { return false }
        return inspecting.insert(device.id).inserted
    }

    func endInspection(_ device: Device) {
        inspecting.remove(device.id)
        for waiter in inspectionWaiters.removeValue(forKey: device.id) ?? [] { waiter.resume() }
    }

    private let makeClient: (RemoteLinuxClient.Destination) -> any RemotePackageQuerying
    private let now: () -> Date
    private let frequency: @MainActor () -> Preferences.CheckFrequency
    private let networkPath: @MainActor () -> NetworkPathState

    private var allowsAutomaticReads: Bool {
        frequency().interval != nil && networkPath().allowsDiscretionaryTraffic
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
         frequency: @escaping @MainActor () -> Preferences.CheckFrequency = { Preferences.shared.checkFrequency },
         networkPath: @escaping @MainActor () -> NetworkPathState = { NetworkMonitor.shared.path },
         makeClient: @escaping (RemoteLinuxClient.Destination) -> any RemotePackageQuerying = {
             RemoteLinuxClient(destination: $0)
         }) {
        self.defaults = defaults
        self.now = now
        self.frequency = frequency
        self.networkPath = networkPath
        self.makeClient = makeClient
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
            SearchMatch.matches(query, in: [$0.source.group, $0.source.id, $0.row.name, $0.device.host, $0.device.title, $0.row.architecture])
        }
    }

    func store(_ device: Device) throws {
        _ = try device.destination()
        let index = devices.firstIndex { $0.id == device.id }
        let reconnect = index.map { !devices[$0].sameConnection(as: device) } ?? true
        if reconnect, devices.contains(where: { $0.id != device.id && $0.sameConnection(as: device) }) {
            throw HostError.duplicate
        }
        if reconnect {
            tasks.removeValue(forKey: device.id)?.task.cancel()
            results.removeValue(forKey: device.id)
            defaults.removeObject(forKey: device.inventoryAttemptKey)
            defaults.removeObject(forKey: device.inventoryDateKey)
            LinuxInventoryCache(deviceID: device.id).remove()
        } else if !device.checksInBackground, let task = tasks[device.id], !task.manual {
            task.task.cancel()
        }
        if let index { devices[index] = device } else { devices.append(device) }
        save()
        rebuildPackages()
        if reconnect { refresh(device) }
    }

    enum HostError: LocalizedError {
        case duplicate
        var errorDescription: String? { String(localized: "This SSH connection is already configured.") }
    }

    private var uninstalling: Set<UUID> = []

    func uninstallAndRemove(_ device: Device, build: LinuxCLIManifest.Build,
                            security: RemoteLinuxClient.Security) async throws {
        guard devices.contains(device), beginInspection(device) else { throw RemoteLinuxError.removalTargetChanged }
        uninstalling.insert(device.id)
        defer {
            uninstalling.remove(device.id)
            endInspection(device)
        }
        let client = RemoteLinuxClient(destination: try device.destination())
        try await client.uninstall(manifest.get(), build: build, security: security)
        if devices.contains(device) { remove(device) }
    }

    func remove(_ device: Device) {
        tasks.removeValue(forKey: device.id)?.task.cancel()
        LinuxInventoryCache(deviceID: device.id).remove()
        defaults.removeObject(forKey: device.inventoryAttemptKey)
        defaults.removeObject(forKey: device.inventoryDateKey)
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
            LinuxInventoryCache(deviceID: device.id).remove()
            results[device.id] = DeviceState()
            rebuildPackages()
        }
        results[device.id, default: DeviceState()].cli = record
    }

    private func prepareVerified(_ device: Device, build: LinuxCLIManifest.Build,
                                 security: RemoteLinuxClient.Security, sources: [LinuxPackageSource],
                                 operations: [LinuxPackageOperation]) {
        record(.init(status: .verified(build), security: security), for: device)
        guard var state = results[device.id], let destination = try? device.destination() else { return }
        state.prepare(sources, operations: operations)
        let missing = sources.filter { $0.supports(.list) && state.sources[$0.id]?.snapshots[.list] == nil }
        if !missing.isEmpty {
            let cache = LinuxInventoryCache(deviceID: device.id)
            for snapshot in cache.load(for: destination, security: security, sources: missing) {
                // Keep pending operations and errors. Round zero predates every live query.
                state.sources[snapshot.sourceID]?.snapshots[.list] = snapshot
                state.sources[snapshot.sourceID]?.queryRounds[.list] = 0
            }
        }
        results[device.id] = state
        rebuildPackages()
    }

    private func mayReadInventory(_ device: Device) -> Bool {
        guard !defaults.bool(forKey: device.inventoryAttemptKey) else { return false }
        guard let date = defaults.object(forKey: device.inventoryDateKey) as? Date else { return true }
        return now().timeIntervalSince(date) >= 60
    }

    private func reserveInventory(_ device: Device) {
        defaults.set(true, forKey: device.inventoryAttemptKey)
        defaults.set(now(), forKey: device.inventoryDateKey)
    }

    func refreshVisibleInventory() {
        guard allowsAutomaticReads else { return }
        for device in scopedDevices where device.checksInBackground && mayReadInventory(device) {
            refresh(device, operations: [.list], manual: false)
        }
    }

    private func claimMissingInventory(_ device: Device) -> Set<String> {
        guard !Task.isCancelled, mayReadInventory(device),
              devices.contains(where: { $0.id == device.id && $0.sameConnection(as: device) && $0.checksInBackground }),
              let state = results[device.id] else { return [] }
        let missing = Set(state.sources.values.filter {
            !$0.unavailable && $0.source.supports(.list) && $0.snapshots[.list] == nil
        }.map(\.source.id))
        guard !missing.isEmpty else { return [] }
        // Reserve before issuing any command. Cancellation and partial failures
        // must not turn the next scheduled check into an automatic retry.
        reserveInventory(device)
        for id in missing { results[device.id]?.sources[id]?.pending.insert(.list) }
        return missing
    }

    private func saveInventory(_ device: Device, round: Int) {
        guard let state = results[device.id], let security = state.cli?.security,
              state.sources.values.contains(where: { $0.queryRounds[.list] == round }),
              let destination = try? device.destination() else { return }
        let cache = LinuxInventoryCache(deviceID: device.id)
        do {
            try cache.save(state.snapshots, for: destination, security: security)
            if state.sources.values.allSatisfy({
                $0.unavailable || !$0.source.supports(.list) || ($0.snapshots[.list] != nil && $0.errors[.list] == nil)
            }) {
                defaults.removeObject(forKey: device.inventoryAttemptKey)
            }
        } catch {
            // A failed atomic replacement leaves the previous verified list usable.
            return
        }
    }

    func phase(_ device: Device) -> Phase? { tasks[device.id]?.phase }

    func isRunning(_ device: Device) -> Bool { tasks[device.id] != nil }

    func backgroundCheck() {
        for device in devices where device.checksInBackground {
            if let query = tasks[device.id], query.listOnly, !query.task.isCancelled {
                tasks[device.id]?.checkDue = true
            } else {
                refresh(device, operations: [.check], manual: false)
            }
        }
    }

    func stopBackgroundChecks() {
        for query in tasks.values where !query.manual {
            query.task.cancel()
        }
    }

    func refresh(_ device: Device, approval: LinuxCLISyncRequest? = nil) {
        refresh(device, operations: [.list, .check], manual: true, approval: approval)
    }

    private func refresh(
        _ device: Device, operations: [LinuxPackageOperation], manual: Bool, approval: LinuxCLISyncRequest? = nil
    ) {
        guard !uninstalling.contains(device.id), manual || !inspecting.contains(device.id) else { return }
        let previous = tasks[device.id]
        if let previous {
            // A tick after re-enabling checks belongs to the new schedule.
            // The cancelled task must discard any tick it held before cancellation.
            let replacingCancelledCheck = operations == [.check] && previous.task.isCancelled
            guard !previous.manual && (manual || replacingCancelledCheck) else { return }
            previous.task.cancel()
        }
        if operations.contains(.list) { reserveInventory(device) }
        var initial = results[device.id] ?? DeviceState()
        for (id, state) in initial.sources {
            initial.sources[id]?.pending = Set(operations.filter(state.source.supports))
        }
        results[device.id] = initial
        queryRound += 1
        let id = queryRound
        let task = Task {
            defer {
                if tasks[device.id]?.id == id {
                    if !Task.isCancelled { saveInventory(device, round: id) }
                    results[device.id]?.finish()
                    let finished = tasks.removeValue(forKey: device.id)
                    // A foreground list never satisfies a scheduled check. Keep
                    // at most one due tick, even if multiple ticks overlapped.
                    if finished?.checkDue == true, !Task.isCancelled, allowsAutomaticReads,
                       let current = devices.first(where: { $0.id == device.id && $0.checksInBackground }) {
                        refresh(current, operations: [.check], manual: false)
                    }
                }
            }
            // A replacement always waits for the old SSH session to close.
            await previous?.task.value
            // The manual pass owns this read even when a connection test must finish first.
            if inspecting.contains(device.id), !Task.isCancelled {
                await withCheckedContinuation { continuation in
                    inspectionWaiters[device.id, default: []].append(continuation)
                }
            }
            do {
                try Task.checkCancellation()
                let client = makeClient(try device.destination())
                try await client.queryManaged(operations, manifest: manifest.get(), approval: approval, manualOnly: true,
                                              verified: { @MainActor build, security, sources in
                    guard !Task.isCancelled else { return }
                    self.tasks[device.id]?.phase = .packages
                    self.prepareVerified(device, build: build, security: security, sources: sources,
                                         operations: operations)
                }, missingInventory: { @MainActor in
                    self.claimMissingInventory(device)
                }) {
                    @MainActor sourceID, operation, outcome in
                    guard !Task.isCancelled else { return }
                    self.results[device.id]?.sources[sourceID]?.receive(operation, round: id, outcome: outcome)
                    if case .success = outcome { self.rebuildPackages() }
                }
            } catch RemoteLinuxError.syncRequired(let approval) {
                guard !Task.isCancelled else { return }
                record(.init(status: .required(approval), security: approval.security), for: device)
                results[device.id]?.finish(error: String(localized: "Check Incomplete"))
            } catch {
                guard !Task.isCancelled else { return }
                record(.init(status: .unavailable(Self.message(for: error))), for: device)
                results[device.id]?.finish(error: Self.message(for: error))
            }
        }
        tasks[device.id] = Query(phase: approval == nil ? .verifying : .installing, id: id, manual: manual, listOnly: operations == [.list], task: task)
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
        .onAppear { model.refreshVisibleInventory() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow,
                  window.identifier?.rawValue.contains(WorkbenchWindowView.windowID) == true else { return }
            model.refreshVisibleInventory()
        }
        .onChange(of: order, initial: true) { _, ids in
            if selection.map(ids.contains) != true { selection = ids.first }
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
            if model.states(in: group).contains(where: { $0.1.source.id == "apt" }) { RemoteAPTInfoButton(model: model) }
        }
        .padding(.trailing, 14)
        .sidebarFixedHeader(inlineID: isFixed ? nil : headerID(group))
    }
}

private struct RemoteGroupSummary: View {
    let model: RemoteLinuxWorkbenchModel
    let group: String

    var body: some View {
        let states = model.states(in: group)
        let packages = model.scopedPackages.filter { $0.source.group == group }
        let candidates = packages.filter { $0.row.candidateVersion != nil }.count
        let hasList = states.allSatisfy { $0.1.snapshots[.list] != nil }
        let complete = states.allSatisfy { device, state in
            guard case .verified = model.results[device.id]?.cli?.status else { return false }
            return !state.pending.contains(.check) && state.errors[.check] == nil
                && state.snapshots[.check]?.summary?.complete == true && state.snapshots[.check]?.packages.isEmpty == true
        }
        let cached = states.compactMap { _, state in
            state.queryRounds[.list] == 0 ? state.snapshots[.list]?.receivedAt : nil
        }
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if hasList {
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
            if let oldest = cached.min() {
                Text("Cached inventory · \(oldest.formatted())", tableName: "RemoteInventory")
            }
            if states.contains(where: { _, state in
                state.source.supports(.list) && state.snapshots[.list] == nil && !state.pending.contains(.list)
            }) {
                Text("Refresh to load installed packages", tableName: "RemoteInventory")
            }
        }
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

    private func incompleteMessage(_ state: RemoteLinuxWorkbenchModel.SourceState) -> String? {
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
                    if package.source.id != "apt" {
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
            if package.source.id != "apt" {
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
                Text(verbatim: source.source.group + " · " + source.source.id).bold()
                let listError = state?.sync == nil ? source.errors[.list] : nil
                let checkError = state?.sync == nil ? source.errors[.check] : nil
                if let listError, listError == checkError {
                    warning(listError)
                } else {
                    if let listError { warning(String(localized: "Installed · \(listError)")) }
                    if let checkError { warning(String(localized: "Updates · \(checkError)")) }
                }
                if let list = source.snapshots[.list] {
                    Text("\(list.packages.count) installed packages · \(list.receivedAt.formatted())")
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
