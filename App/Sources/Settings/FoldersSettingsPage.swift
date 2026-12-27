import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DuoUpdaterCore

/// Extra folders to scan beyond the built-in roots, so apps installed outside
/// `/Applications` (a developer build folder, a third-party tool dir) get
/// version-checked too. The built-in roots are shown read-only for context —
/// that's why an app already in `/Applications` needs nothing added here.
struct FoldersSettingsPage: View {
    @Bindable var prefs: Preferences
    let model: AppListModel

    /// Set when the picked folder was a no-op (already covered by a built-in root
    /// or already in the list), so we can tell the user nothing changed.
    @State private var lastAddWasDuplicate = false

    private var builtInLocations: [URL] { AppScanner.defaultLocations }

    var body: some View {
        SettingsPage(section: .folders) {
            customCard.settingsAnchor(.scanFolders)
            builtInCard.settingsAnchor(.builtInFolders)
            SettingsCard {
                CLIHistoryButton(target: .local, title: String(localized: "This Mac"))
                    .settingsGlassButton()
                    .settingsRow()
            }
        }
    }

    private var customCard: some View {
        SettingsCard(header: "Folders to scan") {
            if prefs.customScanPaths.isEmpty {
                Text("No extra folders yet.")
                    .foregroundStyle(.secondary)
                    .settingsRow()
            } else {
                ForEach(prefs.customScanPaths, id: \.self) { path in
                    folderRow(path)
                    SettingsDivider()
                }
            }
            Button { addFolder() } label: {
                Label("Add Folder…", systemImage: "plus")
            }
            .settingsGlassButton()
            .settingsRow()
        } footer: {
            if lastAddWasDuplicate {
                Label("That folder is already covered.", systemImage: "info.circle")
            } else {
                Text(CLIToolWording.scanFolderHelp)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var builtInCard: some View {
        SettingsCard(
            header: "Always scanned",
            footer: "Built-in locations — these are always included and can’t be removed."
        ) {
            ForEach(Array(builtInLocations.enumerated()), id: \.element) { index, url in
                if index > 0 { SettingsDivider() }
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    // Finder's name, localized ("Programme", "アプリケーション"), not the on-disk one.
                    Text(FileManager.default.displayName(atPath: url.path))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(url.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .settingsRow()
            }
        }
    }

    @ViewBuilder
    private func folderRow(_ path: String) -> some View {
        let exists = FileManager.default.fileExists(atPath: path)
        HStack(spacing: 10) {
            Image(systemName: exists ? "folder.fill" : "folder.badge.questionmark")
                .foregroundStyle(exists ? Color.accentColor : .orange)
            VStack(alignment: .leading, spacing: 1) {
                // displayName is documented to return the whole path when nothing is there.
                Text(exists ? FileManager.default.displayName(atPath: path)
                            : (path as NSString).lastPathComponent)
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                if !exists {
                    Text("Folder not found — it may have moved or been deleted.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 12)
            Button("Remove") {
                prefs.removeScanPath(path)
                lastAddWasDuplicate = false
                refreshFolders()
            }
            .controlSize(.small)
        }
        .settingsRow()
    }

    private func refreshFolders() {
        Task { await model.appsLane.handle(.afterAction("scan folders changed")) }
        Task {
            if model.cliTools.checked {
                await model.cliTools.lane.handle(.afterAction("scan folders changed"))
            } else {
                await model.cliTools.scanInstalls()
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder, .application]
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose a folder containing apps or command-line tools.")

        guard panel.runModal() == .OK else { return }
        var added = false
        for url in panel.urls where prefs.addScanPath(url) { added = true }
        lastAddWasDuplicate = !added
        if added { refreshFolders() }
    }
}
