"""Disable app services in the exported copy, keeping model decisions and row bodies intact."""

from pathlib import Path
import sys

source = Path(sys.argv[1])


def replace(path, old, new):
    target = source / path
    text = target.read_text()
    if text.count(old) != 1:
        raise ValueError("Expected one isolation point in " + path)
    target.write_text(text.replace(old, new))


replace("DuoUpdaterApp.swift", "@main\n", "")
replace("WorkbenchWindowView.swift", "private struct BrewUpgradeAllButton:", "struct BrewUpgradeAllButton:")

# A fresh defaults domain alone would still read Keychain and start services.
for entry in ("githubToken = Self.loadGitHubToken(defaults: defaults)",
              'alcoveLicenseKey = Keychain.string(account: Self.alcoveLicenseKeyKeychainAccount) ?? ""',
              'alcoveInstanceID = Keychain.string(account: Self.alcoveInstanceIDKeychainAccount) ?? ""'):
    replace("Preferences.swift", "self." + entry, "self." + entry.split(" = ")[0] + ' = ""')
prefs = (source / "Preferences.swift").read_text()
start = prefs.index("        observeExternalWrites()", prefs.index("    init(defaults: UserDefaults"))
replace("Preferences.swift", prefs[start:prefs.index("\n    }", start)], "")

model = "AppListModel.swift"
text = (source / model).read_text()
start = text.index("    init(prefs: Preferences = .shared) {")
replace(model, text[start:text.index("\n    }", start)], "    init(prefs: Preferences = .shared) {\n        self.prefs = prefs")
replace(model, "private(set) var accessibilityTrusted = AppStoreAXInstaller.isTrusted",
        "private(set) var accessibilityTrusted = false")
replace(model, "let brewInstalled = BrewFormulaService.isAvailable", "let brewInstalled = true")
replace(model, "let cliTools = CLIToolsModel()", "let cliTools = CLIToolsModel(providers: [])")
for permission in ("appManagementStatus", "fullDiskAccessStatus"):
    replace(model, f"private(set) var {permission} = TCCPreflight.{permission}()",
            f"private(set) var {permission} = TCCAuthStatus.unknown")
replace(model, "let helperClient = PrivilegedHelperClient()",
        "let helperClient = PrivilegedHelperClient(readStatus: { .notRegistered }, probe: { _ in false })")

# Observe the production lazy stack in the exported copy, without starting a scan.
workbench = "WorkbenchWindowView.swift"
replace(workbench, "model.windowAppeared()", "")
replace(workbench, "await model.refreshes.handle(.workbenchOpen, waitingFor: model.appsLane)", "")
replace(workbench, "Task { await model.refreshes.handle(.workbenchFocus) }", "")
replace(workbench, "sidebar(lists, remotePackages: remotePackages)",
        "sidebar(lists, remotePackages: remotePackages).task { await exerciseTabs() }")
replace(workbench, "cliEntryView(entry, lists: lists)",
        """cliEntryView(entry, lists: lists)
                            .overlay {
                                if isShown {
                                    Color.clear.allowsHitTesting(false)
                                        .onGeometryChange(for: TabRowFrame.self) { proxy in
                                            TabRowFrame(row: proxy.frame(in: .scrollView),
                                                        height: proxy.bounds(of: .scrollView)?.height ?? 0)
                                        } action: { frame in
                                            TabSample.shared.observe(entry.id, first: entries.first?.id, frame: frame)
                                        }
                                        .onDisappear { TabSample.shared.positions[entry.id] = nil }
                                }
                            }""")
replace("CLIToolsModel.swift", "private(set) var statuses: [CLIToolStatus] = []",
        "var statuses: [CLIToolStatus] = []")

# Measure the rendered changelog row in its scroll viewport. Include the
# version and tint in the observation even when a reused row has not moved.
replace(workbench, "spacing: Self.rowSpacing(of: entry, itemStyle: itemStyle))",
        """spacing: Self.rowSpacing(of: entry, itemStyle: itemStyle))
                .overlayPreferenceValue(JumpBackground.self) { painted in
                    Color.clear.allowsHitTesting(false)
                        .onGeometryChange(for: JumpRow.self) { geometry in
                            JumpRow(version: entry.version, index: index, tinted: painted,
                                    frame: geometry.frame(in: .scrollView),
                                    viewportHeight: geometry.bounds(of: .scrollView)?.height ?? 0)
                        } action: { JumpSample.shared.observe($0) }
                }
                .onDisappear { JumpSample.shared.remove(entry.version, index) }""")
replace(workbench, ".fill(Color.orange.opacity(0.16))",
        """.fill(Color.orange.opacity(0.16))
                        .preference(key: JumpBackground.self, value: true)""")
replace(workbench, "modifier(BreakingTint(isOn: isOn, spacing: spacing))",
        """modifier(BreakingTint(isOn: isOn, spacing: spacing))
            .transaction { transaction in
                if isOn && transaction.animation != nil { fatalError("Delayed breaking tint") }
            }""")
