import AppKit
import DuoUpdaterCore
import SwiftUI

struct CLIHostSelection {
    let model: RemoteLinuxWorkbenchModel
    let device: RemoteLinuxWorkbenchModel.Device
}

struct CLIFileAssociationForm: View {
    let target: CLIHistoryTarget
    let title: String
    let security: RemoteLinuxClient.Security?
    let remote: CLIHostSelection?
    @Environment(\.dismiss) private var dismiss
    @State private var pick: CLIFileSelection?
    @State private var name = ""
    @State private var product: CLIProduct?
    @State private var issue: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Associate File", systemImage: "link").font(.title3.bold())
            Text(verbatim: title).lineLimit(1).foregroundStyle(.secondary)
            Group {
                if target == .local {
                    Text("Choose an executable directly inside a scan folder.")
                    HStack {
                        Button("Choose File…") { choose() }
                        if let pick { Text(verbatim: pick.name).lineLimit(1).truncationMode(.middle) }
                    }
                } else {
                    Text("Enter one file name in ~/.local/bin on this host. The name won’t be saved.")
                    TextField("File name", text: $name)
                        .autocorrectionDisabled()
                        .onChange(of: name) { issue = nil }
                }
                Picker("Product", selection: $product) {
                    Text("Choose a product").tag(nil as CLIProduct?)
                    ForEach(CLIProduct.allCases.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                        Text(verbatim: $0.name).tag(Optional($0))
                    }
                }
                .onChange(of: product) { issue = nil }
            }
            .disabled(saving)
            Text("Saved on this Mac for identification only. The version stays unknown. This won’t run or update the file.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue {
                Text(verbatim: issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Associate") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(product == nil || (target == .local ? pick == nil : name.isEmpty))
            }
            .disabled(saving)
        }
        .padding(20)
        .frame(width: 450)
        .interactiveDismissDisabled(saving)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pick = try? CLIFileSelection(url)
        issue = pick == nil ? Self.message(.unavailable) : nil
    }

    private func save() {
        guard !saving, let product else { return }
        saving = true
        issue = nil
        Task {
            defer { saving = false }
            do {
                switch target {
                case .local:
                    guard let pick else { throw CLIAssociationError.unavailable }
                    try await LocalIdentityStore.shared.associate(pick, with: product)
                case .remote:
                    guard let remote, remote.device.historyTarget == target, let security else { throw CLIAssociationError.changed }
                    try await remote.model.associate(name, product: product, on: remote.device, verified: security)
                }
                name = ""
                pick = nil
                dismiss()
            } catch {
                issue = Self.message(error as? CLIAssociationError ?? .unavailable)
            }
        }
    }

    private static func message(_ problem: CLIAssociationError) -> String {
        switch problem {
        case .invalidName: String(localized: "Enter a file name without a folder path.")
        case .unavailable: String(localized: "Couldn’t verify this executable in the scan folder.")
        case .alreadyIdentified: String(localized: "This file has its own product identity. Refresh to check it.")
        case .unsupported: String(localized: "This Linux CLI doesn’t support file associations.")
        case .changed: String(localized: "The file, folder or connection changed. Check it and try again.")
        }
    }
}
