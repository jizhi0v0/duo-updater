import SwiftUI
import AppKit
import DuoUpdaterCore

struct RemoteCLIRecord {
    let status: RemoteLinuxClient.CLIStatus
    var security: RemoteLinuxClient.Security? = nil
    let date = Date()

    var verifiedBuild: LinuxCLIManifest.Build? {
        if case .verified(let build) = status { return build }
        return nil
    }
}

extension LinuxCLISyncRequest {
    var statusText: String {
        if damaged { return String(localized: "Remote Linux CLI failed verification") }
        if otherBuildPresent { return String(localized: "Different CLI build installed") }
        return String(localized: "Linux CLI is missing")
    }

    var actionTitle: String {
        if damaged { return String(localized: "Repair Remote CLI") }
        if otherBuildPresent { return String(localized: "Update Remote CLI") }
        return String(localized: "Install Remote CLI")
    }
}

private struct RemoteCLIStatusLine: View {
    let record: RemoteCLIRecord?

    var body: some View {
        switch record?.status {
        case .verified(let build):
            Label("CLI \(build.version) · Verified", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.secondary, .green)
        case .required(let request):
            Label(request.statusText, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.primary, .orange)
        case .unavailable:
            Label("CLI status unavailable", systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary, .orange)
        case nil:
            Label("CLI not checked", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }
}

struct RemoteHostsSettingsPage: View {
    let model: RemoteLinuxWorkbenchModel
    @State private var adding = false
    @State private var editing: RemoteLinuxWorkbenchModel.Device?

    var body: some View {
        SettingsPage(section: .remoteHosts) {
            SettingsCard {
                ForEach(model.devices) { device in
                    Button { editing = device } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack").font(.title2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: device.title).fontWeight(.medium)
                                if device.name != nil { Text(verbatim: device.endpoint).foregroundStyle(.secondary) }
                                if let system = device.system { Text(verbatim: system).foregroundStyle(.secondary) }
                                RemoteCLIStatusLine(record: model.results[device.id]?.cli).font(.callout)
                                if !device.checksInBackground { Text("Manual checks only").foregroundStyle(.secondary) }
                            }
                            .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            status(device)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .settingsRow()
                    SettingsDivider()
                }
                Button("Add Host…", systemImage: "plus") { adding = true }
                    .settingsGlassButton()
                    .settingsRow()
            }
        }
        .sheet(isPresented: $adding) { RemoteHostForm(model: model) }
        .sheet(item: $editing) { device in RemoteHostForm(model: model, device: device) }
    }

    @ViewBuilder
    private func status(_ device: RemoteLinuxWorkbenchModel.Device) -> some View {
        let state = model.results[device.id]
        if model.isRunning(device) || model.inspecting.contains(device.id) {
            SettingsStatusBadge(state: .loading)
        } else if state?.sync != nil {
            Text("Setup required").foregroundStyle(.secondary)
        } else if state?.failed == true || state?.snapshots.contains(where: {
            $0.summary?.complete == false || $0.observationCoverage?.state == .partial
        }) == true {
            SettingsStatusBadge(state: .warning).accessibilityLabel("Check Incomplete")
        } else if let date = state?.snapshots.filter({ $0.operation == .check }).map(\.receivedAt).max() {
            Text("Packages · \(date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
                .help("Last update result \(date.formatted())")
        }
    }
}

struct RemoteHostForm: View {
    typealias Device = RemoteLinuxWorkbenchModel.Device
    @Environment(\.dismiss) private var dismiss
    let model: RemoteLinuxWorkbenchModel
    let original: Device?
    let added: (Device) -> Void
    @State private var name: String
    @State private var host: String
    @State private var user: String
    @State private var port: String
    @State private var identity: String
    @State private var background: Bool
    @State private var aliases: [String] = []
    @State private var testing: Task<Void, Never>?
    @State private var verified: String?
    @State private var issue: String?
    private struct Removal: Identifiable {
        let id = UUID()
        let record: RemoteCLIRecord?
    }
    @State private var removal: Removal?
    @State private var deleteCLI = false
    @State private var deleting = false
    @State private var removalError: String?
    @State private var retainedHistory: RemoteLinuxWorkbenchModel.HistoryRetained?
    @State private var diagnostics = false
    @State private var showingSecurity = false
    @State private var draftCLI: RemoteCLIRecord?
    @State private var installingDraft = false
    @State private var confirmation: LinuxCLISyncRequest?
    @State private var showingConfirmation = false

    private var savedRoute: Device? {
        guard let original, let draft = try? device(), original.sameConnection(as: draft) else { return nil }
        return original
    }

    private var record: RemoteCLIRecord? {
        if let savedRoute { return model.results[savedRoute.id]?.cli }
        return draftCLI
    }

    private var phase: RemoteLinuxWorkbenchModel.Phase? { savedRoute.flatMap(model.phase) }
    private var refreshing: Bool { phase != nil }
    private var installing: Bool { installingDraft || phase == .installing }
    private var checkingCLI: Bool { testing != nil || installing || phase == .verifying }

    init(model: RemoteLinuxWorkbenchModel, device: Device? = nil, added: @escaping (Device) -> Void = { _ in }) {
        self.model = model
        original = device
        self.added = added
        let address = device?.host ?? ""
        let separator = address.hasPrefix("ssh://") ? nil : address.lastIndex(of: "@")
        _name = State(initialValue: device?.name ?? "")
        _user = State(initialValue: separator.map { String(address[..<$0]) } ?? "")
        _host = State(initialValue: separator.map { String(address[address.index(after: $0)...]) } ?? address)
        _port = State(initialValue: device?.port.map(String.init) ?? "")
        _identity = State(initialValue: device?.identityPath ?? "")
        _background = State(initialValue: device?.checksInBackground ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(original == nil ? String(localized: "Add Host") : String(localized: "Edit Host"), systemImage: "server.rack")
                .font(.title3.weight(.semibold))
            fields.disabled(testing != nil || installing)
            if original == nil {
                Text("For a new device, first connect in Terminal using the same SSH destination and verify its host key fingerprint.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Test Connection") { run() }.disabled(testing != nil || refreshing || host.isEmpty)
                if record?.security != nil {
                    Button("SSH Security") { showingSecurity = true }
                        .popover(isPresented: $showingSecurity) { securityDetails }
                }
                if let verified {
                    SettingsStatusBadge(state: .ok)
                    Text(verbatim: verified).lineLimit(1).font(.callout).help(Text(verbatim: verified))
                }
            }
            cliPanel
            if let original = savedRoute {
                Divider()
                CLIHistoryButton(target: original.historyTarget, title: original.title, security: record?.security,
                                 remote: record?.verifiedBuild == nil ? nil : .init(model: model, device: original))
                DisclosureGroup("Diagnostics", isExpanded: $diagnostics) {
                    RemoteHostConnection(model: model, device: original)
                        .frame(height: 202).padding(.top, 8)
                }
            }
            Divider()
            actions.disabled(installing)
        }
        .padding(20)
        .frame(width: 510)
        .onAppear {
            aliases = Self.configAliases()
        }
        .onChange(of: [host, user, port, identity]) { verified = nil; issue = nil; draftCLI = nil; confirmation = nil }
        .onChange(of: name) { issue = nil }
        .onDisappear { testing?.cancel() }
        .interactiveDismissDisabled(installing || deleting)
        .confirmationDialog("Sync Remote CLI?", isPresented: $showingConfirmation,
                            titleVisibility: .visible, presenting: confirmation) { request in
            Button(request.actionTitle) { run(approval: request) }
        } message: { request in
            if let draft = try? device() {
                let summary = String(localized: "Copy Linux CLI \(request.build.version) (\(request.build.build)) to the SSH account on \(draft.endpoint).")
                let notice = String(localized: "This writes to the user’s home directory. System packages are unchanged.")
                Text(verbatim: [summary, Self.path(request.build) + " · " + Self.size(request.build), notice].joined(separator: "\n\n"))
            }
        }
    }

    private var fields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Text("Name").gridColumnAlignment(.trailing)
                TextField("Display name (optional)", text: $name)
            }
            GridRow {
                Text("Host")
                HStack {
                    TextField("SSH alias or user@host", text: $host)
                    if !aliases.isEmpty {
                        Menu("SSH Config") {
                            ForEach(aliases, id: \.self) { alias in
                                Button {
                                    host = alias
                                    user = ""
                                    port = ""
                                    identity = ""
                                } label: { Text(verbatim: alias) }
                            }
                        }.fixedSize()
                    }
                }
            }
            GridRow {
                Text("User")
                HStack {
                    TextField("SSH default", text: $user)
                    Text("Port")
                    TextField("SSH default", text: $port).frame(width: 105)
                }
            }
            GridRow {
                Text("Identity file")
                HStack {
                    TextField("SSH identity file (optional)", text: $identity)
                    Button("Choose…") { chooseIdentity() }
                }
            }
            GridRow {
                Color.clear.frame(width: 0, height: 0)
                Toggle("Include in background checks", isOn: $background)
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var actions: some View {
        HStack {
            if let original {
                Button("Remove Host…", role: .destructive) {
                    deleteCLI = false
                    removalError = nil
                    retainedHistory = nil
                    removal = Removal(record: savedRoute == nil ? nil : record)
                }
                .disabled(testing != nil || model.phase(original) == .installing)
                .sheet(item: $removal) { removalSheet(original, removalRecord: $0.record) }
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(original == nil ? String(localized: "Add Host") : String(localized: "Save")) { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(host.isEmpty || testing != nil)
        }
    }

    private static func path(_ build: LinuxCLIManifest.Build) -> String {
        "~/.local/share/duo/builds/\(build.sha256)/duo"
    }

    private static func size(_ build: LinuxCLIManifest.Build) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(build.size), countStyle: .file)
    }

    private func installPath(_ build: LinuxCLIManifest.Build) -> some View {
        let path = Self.path(build)
        return HStack {
            Text(verbatim: path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy path")
            .accessibilityLabel("Copy path")
        }
    }

    private func removalSheet(_ device: Device, removalRecord: RemoteCLIRecord?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Remove Host?").font(.headline)
            Text(verbatim: device.endpoint).textSelection(.enabled)
            if let retainedHistory {
                if retainedHistory.cliRemoved {
                    Text("The verified Duo CLI was removed from this host.")
                }
                Text("CLI history couldn’t be cleared. You can remove just the saved connection and keep the history on this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The saved connection and its CLI history will be removed from this Mac.")
                if let build = removalRecord?.verifiedBuild, removalRecord?.security != nil {
                    Toggle("Also remove the verified Duo CLI from this host", isOn: $deleteCLI)
                    installPath(build)
                    Text("Other versions stay on the host. Other clients using this file may need to reinstall it.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("To uninstall Duo CLI, test the saved connection and verify the CLI first.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let removalError { Text(verbatim: removalError).foregroundStyle(.red) }
            HStack {
                if deleting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { removal = nil }.keyboardShortcut(.cancelAction)
                Button(retainedHistory == nil ? String(localized: "Remove Host") : String(localized: "Remove Connection Only"),
                       role: .destructive) {
                    deleting = true
                    removalError = nil
                    Task {
                        defer { deleting = false }
                        do {
                            if retainedHistory != nil {
                                try await model.remove(device, keepingHistory: true)
                            } else if deleteCLI {
                                guard let build = removalRecord?.verifiedBuild, let security = removalRecord?.security else { return }
                                try await model.uninstallAndRemove(device, build: build, security: security)
                            } else {
                                try await model.remove(device)
                            }
                            removal = nil
                            dismiss()
                        } catch let retained as RemoteLinuxWorkbenchModel.HistoryRetained {
                            deleteCLI = false
                            retainedHistory = retained
                        } catch { removalError = error.localizedDescription }
                    }
                }
                .disabled(deleteCLI && (model.isRunning(device) || model.inspecting.contains(device.id)))
            }
        }
        .padding(20).frame(width: 420)
        .disabled(deleting).interactiveDismissDisabled(deleting)
    }

    @ViewBuilder private var securityDetails: some View {
        if let security = record?.security {
            VStack(alignment: .leading, spacing: 8) {
                Text("SSH Security").font(.headline)
                if let auth = security.authentication { LabeledContent("Authentication", value: auth) }
                if let key = security.hostKeyType { LabeledContent("Host Key", value: key) }
                Text(verbatim: security.fingerprint).font(.caption.monospaced())
                if let kex = security.keyExchange {
                    LabeledContent("Key Exchange", value: kex)
                    if security.hybrid { Text("Post-quantum hybrid key exchange").foregroundStyle(.secondary) }
                }
                Text("SSH agent forwarding is disabled.")
                if let build = record?.verifiedBuild {
                    Divider()
                    Text(verbatim: "Duo CLI " + build.version + " · " + Self.size(build))
                    installPath(build)
                }
            }
            .textSelection(.enabled).frame(width: 390, alignment: .leading).padding()
        }
    }

    private func device() throws -> Device {
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let login = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let file = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty,
              login.isEmpty || (!address.contains("@") && !address.hasPrefix("ssh://")),
              number.isEmpty || (UInt16(number) != nil && !address.hasPrefix("ssh://")) else {
            throw RemoteLinuxError.invalidDestination
        }
        var result = Device(id: original?.id ?? UUID(), host: login.isEmpty ? address : login + "@" + address,
                            identityPath: file.isEmpty ? nil : (file as NSString).expandingTildeInPath,
                            name: label.isEmpty ? nil : label, port: UInt16(number), backgroundEnabled: background)
        result.system = verified
        if let original, original.sameConnection(as: result), verified == nil { result.system = original.system }
        return result
    }

    private var cliPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Remote CLI").fontWeight(.medium)
                Spacer()
                if !checkingCLI, let record {
                    Text(record.date.formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let issue {
                panelMessage(issue, color: .red)
            } else if checkingCLI {
                HStack {
                    ProgressView().controlSize(.small)
                    if installing { Text("Installing and verifying…") } else { Text("Checking…") }
                }
            } else {
                RemoteCLIStatusLine(record: record)
                switch record?.status {
                case .required(let request):
                    HStack {
                        Text("Bundled CLI \(request.build.version) · \(request.build.abi)").foregroundStyle(.secondary)
                        Spacer()
                        Button(request.actionTitle) {
                            confirmation = request
                            showingConfirmation = true
                        }
                    }
                case .unavailable(let message):
                    panelMessage(message, color: .secondary)
                case nil:
                    Text("Test the connection to check the bundled CLI on this host.")
                        .foregroundStyle(.secondary)
                case .verified:
                    if phase == .packages {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Refreshing remote packages").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .font(.callout)
        // Reserve the full status and install-button rows during the SSH probe.
        .frame(height: 72, alignment: .topLeading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func panelMessage(_ message: String, color: Color) -> some View {
        ScrollView {
            Text(verbatim: message)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(onAppear: true)
    }

    private func run(approval: LinuxCLISyncRequest? = nil) {
        guard testing == nil, !refreshing else { return }
        let target = savedRoute
        if let target, let approval {
            // Keep the authenticated session alive through both package reads.
            model.refresh(target, approval: approval)
            return
        }
        if let target, !model.beginInspection(target) { return }
        if approval == nil { verified = nil }
        issue = nil
        installingDraft = approval != nil
        testing = Task {
            defer {
                testing = nil
                installingDraft = false
                if let target {
                    model.endInspection(target)
                }
            }
            do {
                let draft = try device()
                let client = RemoteLinuxClient(destination: try draft.destination())
                var check: LocalIdentityStore.Verification?
                if let target {
                    check = await LocalIdentityStore.shared.beginVerification(device: target.id, route: target.historyRoute)
                    try Task.checkCancellation()
                }
                let status: RemoteLinuxClient.CLIStatus
                var security: RemoteLinuxClient.Security?
                do {
                    let manifest = try model.manifest.get()
                    if let approval {
                        let synced = try await client.sync(manifest, approval: approval)
                        status = .verified(synced.0)
                        security = synced.1
                    } else {
                        let result = try await client.testConnection(manifest: manifest)
                        try Task.checkCancellation()
                        security = result.security
                        verified = result.system
                        status = result.status
                    }
                } catch RemoteLinuxError.syncRequired(let updated) {
                    security = updated.security
                    status = .required(updated)
                } catch {
                    status = .unavailable(error.localizedDescription)
                }
                guard !Task.isCancelled else { return }
                let result = RemoteCLIRecord(status: status, security: security)
                if let target {
                    if let security, let check, model.devices.contains(target) {
                        try await LocalIdentityStore.shared.verified(security, check: check)
                    }
                    guard !Task.isCancelled else { return }
                    model.record(result, for: target)
                } else {
                    draftCLI = result
                }
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    private func save() {
        do {
            let draft = try device()
            try model.store(draft)
            if original == nil { added(draft) }
            dismiss()
        } catch { issue = error.localizedDescription }
    }

    private func chooseIdentity() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url { identity = url.path }
    }

    // Only suggest literal aliases. OpenSSH resolves Match and Include at connection time.
    private static func configAliases() -> [String] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var names = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }
            guard fields.first?.lowercased() == "host" else { continue }
            for field in fields.dropFirst() {
                let alias = String(field).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if (try? RemoteLinuxClient.Destination(host: alias)) != nil { names.insert(alias) }
            }
        }
        return names.sorted()
    }
}
