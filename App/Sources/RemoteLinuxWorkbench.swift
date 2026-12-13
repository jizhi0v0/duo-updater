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
        let row: LinuxPackageRow
        let held: Bool

        var id: String {
            let key = row.id
            return "remote:apt:\(device.id):\(key.architecture):\(key.name)"
        }
    }

    struct DeviceState {
        var snapshots: [LinuxPackageOperation: LinuxPackageSnapshot] = [:]
        var errors: [LinuxPackageOperation: String] = [:]
        var cli: RemoteCLIRecord?
        var sync: LinuxCLISyncRequest? {
            if case .required(let request) = cli?.status { return request }
            return nil
        }
        var pending: Set<LinuxPackageOperation> = []
        var queryRounds: [LinuxPackageOperation: Int] = [:]

        var checkComplete: Bool {
            guard case .verified = cli?.status else { return false }
            return !pending.contains(.check) && errors[.check] == nil
                && snapshots[.check]?.summary?.complete == true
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
    private(set) var candidateCount = 0
    enum Phase { case verifying, installing, packages }

    private struct Query {
        var phase: Phase
        let id: Int
        let manual: Bool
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
            SearchMatch.matches(query, in: [$0.row.name, $0.device.host, $0.device.title, $0.row.architecture])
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
           state.snapshots.values.contains(where: { !security.matches($0.peer) }) {
            results[device.id] = DeviceState(pending: state.pending)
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

    func refresh(_ device: Device, approval: LinuxCLISyncRequest? = nil) {
        refresh(device, operations: [.list, .check], manual: true, approval: approval)
    }

    private func refresh(
        _ device: Device, operations: [LinuxPackageOperation], manual: Bool, approval: LinuxCLISyncRequest? = nil
    ) {
        guard !uninstalling.contains(device.id), manual || !inspecting.contains(device.id) else { return }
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
            // The manual pass owns this read even when a connection test must finish first.
            if inspecting.contains(device.id), !Task.isCancelled {
                await withCheckedContinuation { continuation in
                    inspectionWaiters[device.id, default: []].append(continuation)
                }
            }
            do {
                try Task.checkCancellation()
                let client = RemoteLinuxClient(destination: try device.destination())
                try await client.queryManaged(operations, manifest: manifest.get(), approval: approval, manualOnly: true,
                                              verified: { @MainActor build, security in
                    guard !Task.isCancelled else { return }
                    self.tasks[device.id]?.phase = .packages
                    self.record(.init(status: .verified(build), security: security), for: device)
                }) {
                    @MainActor operation, outcome in
                    guard !Task.isCancelled else { return }
                    var state = self.results[device.id] ?? DeviceState()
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
                record(.init(status: .required(approval), security: approval.security), for: device)
                for operation in operations { results[device.id]?.errors[operation] = String(localized: "Check Incomplete") }
            } catch {
                guard !Task.isCancelled else { return }
                record(.init(status: .unavailable(Self.message(for: error))), for: device)
                for operation in operations {
                    results[device.id, default: DeviceState()].errors[operation] = Self.message(for: error)
                }
            }
        }
        tasks[device.id] = Query(phase: approval == nil ? .verifying : .installing, id: id, manual: manual, task: task)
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
    @Binding var expanded: Bool
    @Binding var selection: String?
    var focus: FocusState<WorkbenchWindowView.SidebarTab?>.Binding
    @Binding var addingHost: Bool

    private let headerID = "remote:apt-header"

    var body: some View {
        let searching = !SearchMatch.trimmed(searchText).isEmpty
        let devices = model.scopedDevices
        let showsAPT = !devices.isEmpty
        let isExpanded = expanded || searching
        let order = isExpanded ? packages.map(\.id) : []
        SidebarList(selection: $selection, order: order,
                    label: String(localized: "Remote Packages"), focus: focus, focusValue: .remote,
                    isSearching: searching,
                    fixedHeaders: fixedHeaders(order, showsAPT: showsAPT,
                                               expanded: isExpanded, searching: searching)) {
            if showsAPT {
                groupHeader(expanded: isExpanded, searching: searching, isFixed: false)
                    .id(headerID)
                RemoteAPTSummary(model: model)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                if isExpanded {
                    ForEach(packages) { package in
                        RemotePackageSidebarRow(package: package, showsHost: model.scopedDevices.count > 1)
                            .sidebarRow(package.id, selection: $selection)
                    }
                }
            }
        }
        .onChange(of: order, initial: true) { _, ids in
            if selection.map(ids.contains) != true { selection = ids.first }
        }
        .sheet(isPresented: $addingHost) {
            RemoteHostForm(model: model) { _ in
                model.searchText = ""
                expanded = true
                model.hostFilter = nil
            }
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
            RemoteAPTWarnings(model: model)
            RemoteAPTInfoButton(model: model)
        }
        .padding(.trailing, 14)
        .sidebarFixedHeader(inlineID: isFixed ? nil : headerID)
    }
}

private struct RemoteAPTSummary: View {
    let model: RemoteLinuxWorkbenchModel

    var body: some View {
        let devices = model.scopedDevices
        let hasList = devices.allSatisfy { model.results[$0.id]?.snapshots[.list] != nil }
        let complete = devices.allSatisfy {
            let state = model.results[$0.id]
            return state?.checkComplete == true && state?.snapshots[.check]?.packages.isEmpty == true
        }
        HStack(spacing: 6) {
            if hasList {
                Text("\(model.scopedPackages.count) packages")
            }
            if model.candidateCount > 0 {
                if hasList { Text(verbatim: "·") }
                Text("\(model.candidateCount) update candidates").foregroundStyle(.tint)
            } else if complete {
                Text("No updates found")
            } else if devices.contains(where: { model.results[$0.id]?.pending.contains(.check) == true }) {
                Text("Checking for updates…")
            } else {
                Text("Update results unavailable")
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct RemoteAPTWarnings: View {
    let model: RemoteLinuxWorkbenchModel

    var body: some View {
        let devices = model.scopedDevices
        let failures = devices.compactMap { device -> SummaryDetail? in
            guard let state = model.results[device.id] else { return nil }
            if let sync = state.sync {
                return SummaryDetail(title: device.title, message: sync.statusText)
            }
            guard !state.errors.isEmpty else { return nil }
            let messages = [state.errors[.list].map { String(localized: "Installed · \($0)") },
                            state.errors[.check].map { String(localized: "Updates · \($0)") }]
            return SummaryDetail(title: device.title, message: messages.compactMap { $0 }.joined(separator: "\n"))
        }
        let incomplete = devices.compactMap { device -> SummaryDetail? in
            guard let state = model.results[device.id], state.sync == nil, state.errors[.check] == nil,
                  let summary = state.snapshots[.check]?.summary, !summary.complete else { return nil }
            var reasons = [String(localized: "Check Incomplete")]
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
            return SummaryDetail(title: device.title, message: reasons.joined(separator: "\n"))
        }
        HStack(spacing: 6) {
            mark(incomplete, symbol: "questionmark.circle")
            mark(failures, symbol: "exclamationmark.triangle")
        }
        .font(.caption)
    }

    @ViewBuilder
    private func mark(_ details: [SummaryDetail], symbol: String) -> some View {
        if !details.isEmpty {
            HStack(spacing: 4) {
                SummaryDetailButton(content: .tools(details), symbol: symbol,
                                    accessibilityTitle: String(localized: "\(details.count) hosts need attention"))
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
        let devices = model.scopedDevices
        let entries = devices.compactMap { device -> Entry? in
            guard let state = model.results[device.id], state.sync == nil, state.errors[.list] == nil,
                  let paths = state.snapshots[.list]?.aptPaths else { return nil }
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
                            if devices.count > 1 {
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
        } else if devices.contains(where: { model.results[$0.id]?.sync != nil || model.results[$0.id]?.errors.isEmpty == false }) {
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
            GridRow {
                Text("Architecture").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                Text(verbatim: remoteText(row.architecture))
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
                if let snapshot = state?.snapshots.values.max(by: { $0.receivedAt < $1.receivedAt }) {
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
                if let summary = state?.snapshots[.check]?.summary { checkEvidence(summary) }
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
            let listError = state?.sync == nil ? state?.errors[.list] : nil
            let checkError = state?.sync == nil ? state?.errors[.check] : nil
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
