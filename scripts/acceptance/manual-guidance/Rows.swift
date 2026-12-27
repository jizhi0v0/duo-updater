import AppKit
import DuoUpdaterCore
import SwiftUI

enum Language: String, CaseIterable {
    case en, zh

    var identifier: String { self == .en ? "en" : "zh-Hans" }
    var open: String { self == .en ? "Open" : "打开" }
    var openPage: String { self == .en ? "Open page" : "打开页面" }
    var update: String { self == .en ? "Update" : "更新" }
    var downloadHelp: String {
        self == .en ? "Open the official download page" : "打开官方下载页面"
    }
}

private struct Sample {
    enum Expectation {
        case backup, sogou, download, migrate, running, install
    }

    let result: UpdateResult
    let digest: Bool
    let expectedRoute: UpdateRoute
    let expected: Expectation

    init(app: InstalledApp, offer: RemoteVersion, digest: Bool = false, expected: Expectation) throws {
        let result = UpdateResult(app: app, remote: offer,
                                  status: UpdateChecker.evaluate(installed: app, remote: offer))
        let context = "\(app.name) \(app.shortVersion ?? "?") → \(offer.shortVersion ?? "?")"
        let gate = OneClickGateRegistry.withholding(app, offering: offer, fresh: true)
        let warning = OneClickGateRegistry.versionWarning(for: app, offering: offer)
        let migration = result.nativeUpdaterRequirementReason
        let expectedRoute: UpdateRoute
        switch expected {
        case .backup, .sogou:
            try require(gate != nil && gate?.reason == warning && migration == nil,
                        "\(context) must retain its manual guidance")
            expectedRoute = .detectionOnly
        case .migrate:
            try require(gate != nil && gate?.reason == migration && warning == nil,
                        "\(context) must retain its native migration gate")
            expectedRoute = .selfUpdater
        case .download, .install, .running:
            try require(gate == nil && migration == nil && warning == nil,
                        "\(context) should have no migration warning")
            expectedRoute = expected == .running ? .selfUpdater : (expected == .install ? .autoInstall : .detectionOnly)
        }
        self.result = result
        self.digest = digest
        self.expected = expected
        self.expectedRoute = expectedRoute
    }

    @MainActor
    func select(in model: AppListModel) {
        model.supplyGuidanceResult(result, digest: digest, running: expected == .running)
    }

    @MainActor
    func checkPolicy(_ model: AppListModel) throws {
        let state = model.rowState(for: result)
        let install = expected == .install || expected == .running
        try require(model.results.count == 1 && model.results.first?.id == result.id
                    && model.results.first?.app.shortVersion == result.app.shortVersion
                    && model.results.first?.remote?.shortVersion == result.remote?.shortVersion
                    && model.prefs.allowsDigestOnlyInstalls == digest, "Wrong selected copy or offer")
        try require(model.canAutoInstall(result) == install && model.installsAutomatically(result) == install
                    && model.canConfigureAutomaticUpdates(result) == install
                    && model.isRunning(result) == (expected == .running)
                    && model.defersToSelfUpdater(result) == (expectedRoute == .selfUpdater)
                    && state == .updateAvailable(expectedRoute),
                    "\(result.app.name) expected \(expected) but got \(state)")
    }

    static func cachedSogou() throws -> Self {
        let app = InstalledApp(name: "SogouInput", bundleID: "com.sogou.inputmethod.sogou",
                               shortVersion: "6.25.4.12030", buildVersion: "12030",
                               path: DuoStateDirectory.base.appendingPathComponent("SogouInput.app"),
                               isMASApp: false, sparkleFeedURL: nil)
        let url = URL(string: "https://example.invalid/autosetup6.25.5.12049.zip")
        let archive = DuoStateDirectory.base.appendingPathComponent("autosetup6.25.5.12049.zip")
        let offer = RemoteVersion(shortVersion: "6.25.5.12049", version: nil, downloadURL: archive, pageURL: url,
                                  sourceName: "Vendor", requiresManualInstaller: false, vendorInstallerKind: .zip,
                                  contentsArchivePattern: #"^Contents[0-9.]+\.zip$"#)
        return try Self(app: app, offer: offer, expected: .sogou)
    }

    static func breeze(_ version: String, digest: Bool, _ expected: Expectation) throws -> Self {
        let app = InstalledApp(
            name: "Breeze", bundleID: "com.zephyr.breeze", shortVersion: version, buildVersion: "1",
            path: DuoStateDirectory.base.appendingPathComponent("Breeze.app"),
            isMASApp: false, sparkleFeedURL: nil)
        let offer = RemoteVersion(
            shortVersion: "3.1.3", version: nil, marketingMatchesBundle: true,
            downloadURL: URL(string: "https://example.invalid/Breeze-macOS-v3.1.3.dmg"),
            pageURL: URL(string: "https://example.invalid/releases/v3.1.3"),
            sourceName: "GitHub", vendorInstallerKind: .dmg, expectedSHA256: String(repeating: "a", count: 64),
            installTrust: .publishedDigestOnly)
        return try Self(app: app, offer: offer, digest: digest, expected: expected)
    }

    static func oneSwitch(_ version: String, offer: String, _ expected: Expectation, at path: URL? = nil) throws -> Self {
        let app = InstalledApp(
            name: "One Switch", bundleID: "studio.fireball.OneSwitch", shortVersion: version, buildVersion: "429",
            path: path ?? DuoStateDirectory.base.appendingPathComponent("One Switch.app"),
            isMASApp: false, sparkleFeedURL: URL(string: "https://example.invalid/appcast"),
            sparkleEdPublicKey: "fixture-key")
        let offer = RemoteVersion(
            shortVersion: offer, version: "462", marketingMatchesBundle: true,
            downloadURL: URL(string: "https://example.invalid/OneSwitch.zip"),
            edSignature: "fixture-signature", sourceName: "Sparkle")
        return try Self(app: app, offer: offer, expected: expected)
    }
}

// Reuse the same two controls while the installed copy or offer changes.
// Only the selector and action counters belong to the harness.
private struct Rows: View {
    let samples: [Sample]
    let model: AppListModel
    let record: (Press) -> Void
    @State private var index = 0

    // Capture the displayed target, including which surface was pressed.
    // Two adjacent offers can both say Update but must act on different builds.
    private func actions(_ index: Int, _ surface: String) -> RowActions {
        RowActions(
            install: { record(Press(index: index, surface: surface, action: "install")) },
            openSelfUpdater: { record(Press(index: index, surface: surface, action: "native")) })
    }

    var body: some View {
        let sample = samples[index]
        let state = model.rowState(for: sample.result)
        VStack(spacing: 16) {
            Button {
                let next = (index + 1) % samples.count
                samples[next].select(in: model)
                index = next
            } label: {
                Text(verbatim: "Sample \(index)")
            }
            PopoverRowAction(state: state, result: sample.result, actions: actions(index, "popover"))
            WorkbenchRowAction(state: state, result: sample.result, actions: actions(index, "workbench"))
        }
        .padding()
    }
}

private struct Press: Hashable {
    let index: Int
    let surface: String
    let action: String
}

struct ButtonInfo {
    let element: AXUIElement
    let label: String
    let help: String
    let enabled: Bool

    @MainActor
    func press() throws {
        try require(enabled && AXUIElementPerformAction(element, kAXPressAction as CFString) == .success,
                    "Button did not accept a press: \(label)")
    }

    @MainActor
    static func current(includeCheckboxes: Bool = false) -> (buttons: [ButtonInfo], labels: Set<String>, hints: Set<String>) {
        var hints: Set<String> = []
        var buttons: [ButtonInfo] = []
        var labels: Set<String> = []
        func read(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
            return value
        }
        func collect(_ node: AXUIElement) {
            if let hint = read(node, kAXHelpAttribute) as? String { hints.insert(hint) }
            switch read(node, kAXRoleAttribute) as? String {
            case kAXStaticTextRole:
                if let value = read(node, kAXValueAttribute) as? String { labels.insert(value) }
            case kAXCheckBoxRole where !includeCheckboxes: break
            case kAXButtonRole, kAXCheckBoxRole:
                let description = read(node, kAXDescriptionAttribute) as? String ?? ""
                let title = read(node, kAXTitleAttribute) as? String ?? ""
                buttons.append(ButtonInfo(element: node, label: description.isEmpty ? title : description,
                                          help: read(node, kAXHelpAttribute) as? String ?? "",
                                          enabled: read(node, kAXEnabledAttribute) as? Bool ?? false))
            case kAXApplicationRole, kAXMenuBarRole, kAXMenuRole, kAXPopUpButtonRole:
                // A picker's menus can point back to the application.
                return
            default:
                for child in read(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child) }
            }
        }
        let own = AXUIElementCreateApplication(getpid())
        for window in read(own, kAXWindowsAttribute) as? [AXUIElement] ?? [] { collect(window) }
        return (buttons, labels, hints)
    }
}

@MainActor
func waitFor(_ failure: String, until ready: () -> Bool) async throws {
    for _ in 0..<80 {
        if ready() { return }
        try await Task.sleep(for: .milliseconds(25))
    }
    throw Failure(failure)
}

// Drive the same menu-selection rollback used for older local backups.
// Neither the sidecar nor the empty target identifies this copy. The old
// generation itself must prevent the exchange, with a localized explanation.
@MainActor
private func checkSogouRestore(language: Language, model: AppListModel) async throws {
    let sample = try Sample.cachedSogou()
    let result = sample.result
    let app = result.app.path
    let key = BackupStore.key(bundleID: result.app.bundleID, path: app)
    let store = DuoStateDirectory.base.appendingPathComponent("SogouHistory")
    let generation = store.appendingPathComponent(key)
    let bundle = generation.appendingPathComponent(app.lastPathComponent)
    let plist = bundle.appendingPathComponent("Contents/Info.plist")
    let original = try PropertyListSerialization.data(fromPropertyList: [
        "CFBundleIdentifier": "com.sogou.inputmethod.sogou", "CFBundleShortVersionString": "6.24.1.11676"
    ], format: .xml, options: 0)
    try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
    try original.write(to: plist)
    try JSONSerialization.data(withJSONObject: [
        "originalPath": app.path, "bundleName": app.lastPathComponent, "version": "6.24.1.11676", "savedAt": 0
    ]).write(to: generation.appendingPathComponent("backup.json"))
    let row = AppListModel(prefs: model.prefs)
    sample.select(in: row)
    try await BackupStore.$rootOverride.withValue(store) {
        try await BackupStore.$destinationOverride.withValue(.local) {
            guard let backup = BackupStore.backup(forKey: key) else { throw Failure("Missing historical backup") }
            await row.rollback(result, matching: backup)
            let words = language == .en ? ["Sogou", "other apps", "kept"] : ["搜狗", "其他应用", "保留"]
            let message = row.installErrors[result.id] ?? ""
            try require(words.allSatisfy { message.contains($0) } && row.installing[result.id] == nil,
                        "Missing Sogou restore refusal")
            let files = try FileManager.default.contentsOfDirectory(atPath: app.path)
            try require(try Data(contentsOf: plist) == original && files.isEmpty, "Changed Sogou history or target")
        }
    }
}

@MainActor
private func exercise(_ samples: [Sample], language: Language, model: AppListModel) async throws {
    samples[0].select(in: model)
    var presses: [Press] = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 190),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    window.title = "DuoUpdater • Manual guidance"
    window.contentView = NSHostingView(rootView: Rows(samples: samples, model: model, record: { presses.append($0) }))
    window.center()
    window.orderFrontRegardless()
    defer { window.close() }

    for (index, sample) in samples.enumerated() {
        let selector = "Sample \(index)"
        let context = "\(sample.result.app.name) \(sample.result.app.shortVersion ?? "?") \(sample.expected)"
        var buttons: [ButtonInfo] = []
        try await waitFor("\(context) did not render") {
            buttons = ButtonInfo.current().buttons
            return buttons.count == 3 && buttons.contains { $0.label == selector }
        }
        try sample.checkPolicy(model)
        let rows = buttons.filter { $0.label != selector }
        let titles = rows.map(\.label).sorted()
        let helps = rows.map(\.help)
        diagnostic("\(language.identifier) \(context) \(titles) \(helps)")
        try require(rows.count == 2 && rows.allSatisfy(\.enabled), "\(context) missing enabled actions")

        try require(presses.isEmpty, "\(context) unexpected action during refresh")
        switch sample.expected {
        case .backup, .sogou, .download:
            try require(titles == [language.open, language.openPage].sorted(), "\(context) page actions")
            if sample.expected == .sogou {
                let words = language == .en ? ["Sogou", "installer", "background service"] : ["搜狗", "安装器", "后台服务"]
                try require(helps.allSatisfy { help in words.allSatisfy { help.contains($0) } }
                            && model.manualAutomaticUpdateReason(sample.result) == helps.first,
                            "\(context) missing Sogou installer instructions")
                let facts = RowActionControls.Facts(result: sample.result, installCancel: nil, retryPausedUntil: nil,
                                                   helperEnabled: false)
                for surface in RowActionControls.Surface.allCases {
                    let controls = RowActionControls.resolve(model.rowState(for: sample.result), facts: facts, surface: surface)
                    try require(controls.detectionOnly == .openPage(URL(string: "https://shurufa.sogou.com/mac")!),
                                "\(context) offered a raw archive")
                }
            } else if sample.expected == .backup {
                let words = language == .en ? ["Breeze", "back up", "version 2", "3", "release page"]
                                             : ["Breeze", "备份", "2", "3", "发布"]
                try require(helps.allSatisfy { help in words.allSatisfy { help.contains($0) } },
                            "\(context) missing localized backup instructions")
            } else {
                try require(helps == [language.downloadHelp, language.downloadHelp],
                            "\(context) stale backup warning")
            }
            // These buttons open an external page. Never press them.
        case .migrate:
            let words = language == .en ? ["One Switch", "Check for Updates", "Keep Awake", "migrate"]
                                         : ["One Switch", "检查更新", "Keep Awake", "迁移"]
            try require(titles == [language.open, language.open]
                        && helps.allSatisfy { help in words.allSatisfy { help.contains($0) } },
                        "\(context) missing localized native updater instructions")
        case .running:
            let words = language == .en ? ["One Switch", "is running", "Always replace"]
                                         : ["One Switch", "正在运行", "始终替换"]
            try require(titles == [language.open, language.open]
                        && helps.allSatisfy { help in !help.contains("Keep Awake")
                            && words.allSatisfy { help.contains($0) } }, "\(context) stale migration help")
        case .install:
            let version = sample.result.remote?.shortVersion ?? ""
            let prefix = language == .en ? "Download and install" : "下载并安装"
            let help = "\(prefix) \(sample.result.app.name) \(version)"
            try require(rows.contains { $0.label == language.update && $0.help.isEmpty }
                        && rows.contains { $0.label == "\(language.update) \(version)" && $0.help == help },
                        "\(context) expected update actions and current help")
        }

        if sample.expected == .install || sample.expectedRoute == .selfUpdater {
            let expectedPress = sample.expected == .install ? "install" : "native"
            for (position, button) in rows.enumerated() {
                try button.press()
                try await waitFor("\(context) callback missing") { presses.count > position }
                try require(presses.count == position + 1, "\(context) duplicate action")
            }
            let targets = Set(["popover", "workbench"].map {
                Press(index: index, surface: $0, action: expectedPress)
            })
            try require(Set(presses) == targets, "\(context) stale target or wrong action \(presses)")
            presses.removeAll()
        }
        if index + 1 < samples.count {
            guard let change = buttons.first(where: { $0.label == selector }) else {
                throw Failure("\(context) selector missing")
            }
            try change.press()
        }
    }
    try require(presses.isEmpty, "Unexpected action after final refresh")
}

// Only read the labels of these two complete production rows. Their live
// actions are disabled. All button presses use the counters in Rows above.
@MainActor
func checkLabel(_ text: String, in row: some View) async throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 180),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    window.contentView = NSHostingView(rootView: row.disabled(true).padding(16))
    window.center()
    window.orderFrontRegardless()
    defer { window.close() }
    try await waitFor("Expected a visible production row label: \(text)") {
        ButtonInfo.current().labels.contains(text)
    }
}

// Exercise the same writer as both Open buttons. Never enter a URL branch.
// The exported target records the bundle path instead of launching it.
@MainActor
private func handOff(_ result: UpdateResult, in model: AppListModel) throws {
    let page = result.remote?.pageURL
    try require((page == nil || page?.scheme == "https") && UpdatePolicy.releasePageForDeferral(result) == nil
                && model.defersToSelfUpdater(result), "Unexpected handoff target")
    GuidanceLaunchLog.paths.removeAll()
    model.openSelfUpdater(result)
    try require(GuidanceLaunchLog.paths == [result.app.path], "Wrong handoff count or copy")
}

private func completedOffer(_ result: UpdateResult) throws -> UpdateResult {
    guard let offer = result.remote else { throw Failure("Missing update offer") }
    let current = InstalledApp(name: result.app.name, bundleID: result.app.bundleID,
                               shortVersion: offer.shortVersion, buildVersion: offer.version,
                               path: result.app.path, isMASApp: false, sparkleFeedURL: result.app.sparkleFeedURL,
                               sparkleEdPublicKey: result.app.sparkleEdPublicKey)
    let settled = UpdateResult(app: current, remote: offer,
                               status: UpdateChecker.evaluate(installed: current, remote: offer))
    guard case .upToDate = settled.status, settled.id == result.id else {
        throw Failure("Expected the same path to settle")
    }
    return settled
}

enum NoteAction { case open, majorUpgrade, update, inactive }
typealias InspectNote = @MainActor (UpdateResult, String?, NoteAction) async throws -> Void

private enum NoteScenario: String, CaseIterable {
    case newOwner = "handoff-owner-refresh"
    case crossing = "rambox-account-migration"
    case ordinary = "one-switch-running-note"
    case runningMigration = "one-switch-running-migration"
    case newOffer = "one-switch-note-refresh"
    case otherStates = "one-switch-note-validity"
    case installedVersion = "breeze-note-refresh"
    case unnamedOffer = "rambox-edition-note"

    @MainActor
    func exercise(_ model: AppListModel, language: Language, inspect: InspectNote) async throws {
        switch self {
        case .newOwner:
            let replacement = try Sample.breeze("3.1.2", digest: false, .download)
            let original = try Sample.oneSwitch("2.0", offer: "2.1", .running, at: replacement.result.app.path)
            let first = original.result
            defer { model.supplyGuidanceNote(nil, for: first) }
            original.select(in: model)
            try original.checkPolicy(model)
            try handOff(first, in: model)
            guard let advice = model.installNote(for: first), advice.contains("One Switch") else {
                throw Failure("Missing original handoff")
            }
            try await inspect(first, advice, .open)
            replacement.select(in: model)
            try replacement.checkPolicy(model)
            try require(first.id == replacement.result.id && model.installNotes[first.id] == nil
                        && model.installNote(for: replacement.result) == nil,
                        "Breeze inherited One Switch's direct-install advice")
            try await inspect(replacement.result, nil, .open)
            original.select(in: model)
            try await inspect(first, nil, .open)
        case .crossing:
            try await RamboxOffers().checkMigration(model, language: language, inspect: inspect)
        case .ordinary:
            let running = try Sample.oneSwitch("2.0", offer: "2.1", .running)
            let result = running.result
            running.select(in: model)
            try running.checkPolicy(model)
            try handOff(result, in: model)
            let phrase = language == .en ? "brought it to the front" : "已把它切到前台"
            guard let note = model.installNotes[result.id], note.contains("One Switch"),
                  note.contains(phrase), !note.contains("Keep Awake") else {
                throw Failure("Missing ordinary self-updater handoff")
            }
            try await inspect(result, note, .open)
            running.select(in: model)
            try running.checkPolicy(model)
            try require(model.installNotes[result.id] == note && model.installNote(for: result) == note,
                        "Refreshing a pending offer lost the ordinary handoff")
            try await inspect(result, note, .open)
            let settled = try completedOffer(result)
            model.supplyGuidanceResult(settled, digest: false)
            try require(model.installNotes[result.id] == nil && model.installNote(for: settled) == nil,
                        "The ordinary handoff was not registered for retraction")
            try await inspect(settled, nil, .inactive)
            diagnostic("One Switch 2.0 → 2.1 ordinary handoff survived refresh and cleared on completion")
        case .runningMigration:
            try await checkRunningMigration(model, language: language, inspect: inspect)
        case .newOffer:
            try await exerciseNoteRefresh(model, inspect: inspect)
        case .otherStates:
            try await checkInactiveNotes(model, inspect: inspect)
        case .installedVersion:
            try await checkInstalledNotes(model, language: language, inspect: inspect)
        case .unnamedOffer:
            let offers = try RamboxOffers()
            try await offers.checkNotes(model, inspect: inspect)
            // A running copy can lose its direct-install route without a
            // version change when the replacement package is unrecognized.
            let patch = offers.recognized
            model.supplyGuidanceResult(patch, digest: false, running: true)
            try handOff(patch, in: model)
            try require(model.installNote(for: patch) != nil, "Missing Rambox handoff")
            model.supplyGuidanceResult(offers.unknown, digest: false, running: true)
            try require(model.installNotes[patch.id] == nil && model.installNote(for: offers.unknown) == nil,
                        "An unrecognized package retained direct-install advice")
            try await inspect(offers.unknown, nil, .open)
        }
    }
}

// Keep One Switch running throughout. A supported patch can turn into a
// mandatory migration while both rows still have an Open action.
@MainActor
private func checkRunningMigration(_ model: AppListModel, language: Language, inspect: InspectNote) async throws {
    let patch = try Sample.oneSwitch("1.35.2", offer: "1.35.3", .running)
    let migration = try Sample.oneSwitch("1.35.2", offer: "2.0", .migrate).result
    let first = patch.result
    guard first.app == migration.app, first.hasUpdate, migration.hasUpdate,
          let raw = migration.nativeUpdaterRequirementReason else { throw Failure("Invalid running migration offers") }
    let warning = AutomaticUpdateReasonText.display(raw)
    let advice = language == .en ? "Always replace" : "始终替换"
    let current = try Sample.oneSwitch("2.0", offer: "2.1", .running)
    let restored = try Sample.oneSwitch("1.35.2", offer: "2.1", .migrate).result
    current.select(in: model)
    try handOff(current.result, in: model)
    try require(model.installNotes[current.result.id]?.contains(advice) == true, "Missing pre-rollback handoff")
    model.supplyRestoredRow(restored)
    try require(model.installNotes[restored.id] == nil && restored.nativeUpdaterRequirementReason == raw,
                "Restored version retained direct-install advice")
    try await inspect(restored, nil, .open)
    let replacement = "Another action's note for One Switch"
    defer { model.supplyGuidanceNote(nil, for: first) }
    for otherWriter in [false, true] {
        patch.select(in: model)
        try patch.checkPolicy(model)
        try handOff(first, in: model)
        guard let ordinary = model.installNotes[first.id], ordinary.contains(advice) else {
            throw Failure("Missing the ordinary direct-install advice")
        }
        try await inspect(first, ordinary, .open)
        let expected = otherWriter ? replacement : nil
        if otherWriter { model.supplyGuidanceNote(replacement, for: first) }
        model.supplyGuidanceResult(migration, digest: false, running: true)
        try require(model.isRunning(migration) && model.defersToSelfUpdater(migration)
                    && !model.canAutoInstall(migration) && model.manualAutomaticUpdateReason(migration) == warning
                    && warning.contains("Keep Awake") && !warning.contains(advice),
                    "A running migration must require Keep Awake without direct installation")
        try require(model.installNotes[first.id] == expected && model.installNote(for: migration) == expected,
                    "Changing to a migration kept the ordinary handoff or erased another writer's note")
        try await inspect(migration, expected, .open)
        patch.select(in: model)
        try patch.checkPolicy(model)
        try require(model.installNotes[first.id] == expected && model.installNote(for: first) == expected,
                    "Changing back to a patch revived stale advice or erased another writer's note")
        try await inspect(first, expected, .open)
        try handOff(first, in: model)
        try require(model.installNotes[first.id] == ordinary, "A new ordinary handoff did not refresh its note")
        try await inspect(first, ordinary, .open)
        model.supplyGuidanceResult(try completedOffer(first), digest: false)
        try require(model.installNotes[first.id] == nil, "A new handoff did not settle")
        diagnostic("\(language.identifier) One Switch running 1.35.2 → 1.35.3 → 2.0 → 1.35.3, other writer \(otherWriter)")
    }
}

// Opening Breeze's download page does not register a handoff. Supply
// an unregistered note directly, and distinguish the complete gate reason
// from a different writer's message that happens to quote it.
@MainActor
private func checkInstalledNotes(_ model: AppListModel, language: Language, inspect: InspectNote) async throws {
    let old = try Sample.breeze("2.12.7", digest: true, .backup)
    let current = try Sample.breeze("3.1.2", digest: true, .install)
    let manual = try Sample.breeze("3.1.2", digest: false, .download)
    let first = old.result
    guard first.id == current.result.id, first.remote == current.result.remote,
          first.hasUpdate, current.result.hasUpdate,
          let raw = OneClickGateRegistry.versionWarning(for: first.app, offering: first.remote) else {
        throw Failure("Expected the same Breeze path and pending 3.1.3 offer")
    }
    let warning = AutomaticUpdateReasonText.display(raw)
    try require(warning.contains(language == .en ? "back up" : "备份"), "Missing localized Breeze warning")
    let replacement = try Sample.oneSwitch("1.35.2", offer: "1.35.3", .install, at: first.app.path)
    let unidentified = InstalledApp(name: "Unidentified", bundleID: nil, shortVersion: "1", buildVersion: nil,
                                    path: first.app.path, isMASApp: false, sparkleFeedURL: nil)
    let missingID = UpdateResult(app: unidentified, remote: nil, status: .unknown)
    try require(replacement.result.id == first.id && missingID.id == first.id
                && replacement.result.app.recipeBundleID != first.app.recipeBundleID
                && missingID.app.recipeBundleID == nil, "Expected different owners at the same path")
    let other = "Earlier Breeze update attempt: \(raw). Nothing was changed."
    for record in [other, raw] {
        old.select(in: model)
        model.supplyGuidanceNote(record, for: first)
        for sample in [old, current, manual, old] {
            sample.select(in: model)
            try sample.checkPolicy(model)
            let result = sample.result
            let expected = record == other ? other : (sample.expected == .backup ? warning : nil)
            let visible = model.installNote(for: result)
            diagnostic("Breeze \(result.app.shortVersion ?? "?") → 3.1.3, digest: \(sample.digest), stored: \(model.installNotes[result.id] ?? "<none>"), visible: \(visible ?? "<none>")")
            try require(model.installNotes[result.id] == record && visible == expected,
                        "Wrong Breeze note after installed-version refresh")
            try await inspect(result, expected, sample.expected == .install ? .update : .open)
        }
        // A replacement copy must not inherit Breeze's guidance, whether
        // identified or not. A different writer's original text survives.
        let retained = record == other ? record : nil
        replacement.select(in: model)
        try replacement.checkPolicy(model)
        try await inspect(replacement.result, retained, .update)
        model.supplyGuidanceResult(missingID, digest: false)
        try await inspect(missingID, retained, .inactive)
        old.select(in: model)
        try require(model.installNotes[first.id] == record, "Changing owners erased the stored record")
        try await inspect(first, record == other ? other : warning, .open)
    }
    for status in [UpdateStatus.unknown, .error("Isolated failed check")] {
        let inactive = UpdateResult(app: first.app, remote: nil, status: status)
        model.supplyGuidanceResult(inactive, digest: true)
        try require(model.installNotes[first.id] == raw && model.installNote(for: inactive) == nil,
                    "An inconclusive check must not present a Breeze warning")
        try await inspect(inactive, nil, .inactive)
        old.select(in: model)
        try require(model.installNote(for: first) == warning, "A matching copy did not restore the backup note")
        try await inspect(first, warning, .open)
    }
    let settled = try completedOffer(current.result)
    model.supplyGuidanceResult(settled, digest: true)
    try require(model.installNotes[first.id] == raw && model.installNote(for: settled) == nil,
                "A completed update left a stale backup note or erased an unregistered record")
    try await inspect(settled, nil, .inactive)
    model.supplyGuidanceNote(nil, for: first)
}

// Keep the installed copy and its path fixed. Both offers still have an
// update, so a test that settles the row would miss this transition.
@MainActor
private func exerciseNoteRefresh(_ model: AppListModel, inspect: InspectNote) async throws {
    let migration = try Sample.oneSwitch("1.35.2", offer: "2.0", .migrate)
    let supported = try Sample.oneSwitch("1.35.2", offer: "1.35.3", .install)
    let first = migration.result
    let next = supported.result
    guard first.app == next.app, first.hasUpdate, next.hasUpdate,
          let raw = first.nativeUpdaterRequirementReason else { throw Failure("Invalid refresh offers") }
    let warning = AutomaticUpdateReasonText.display(raw)
    enum Source { case unregistered, replaced, handoff }
    for source in [Source.replaced, .handoff, .unregistered] {
        migration.select(in: model)
        try migration.checkPolicy(model)
        // An automatic deferral can share the text without registering a
        // handoff. Preserve its record independently of the current caption.
        if source == .unregistered {
            model.supplyGuidanceNote(raw, for: first)
        } else {
            try handOff(first, in: model)
        }
        migration.select(in: model)
        try require(model.installNote(for: first) == warning && model.installNotes[first.id] == raw,
                    "Handoff note disappeared while the migration still applied")
        try await inspect(first, warning, .open)
        let replacement = "Another action's note for Keep Awake"
        if source == .replaced { model.supplyGuidanceNote(replacement, for: first) }
        supported.select(in: model)
        try supported.checkPolicy(model)
        let visible = source == .replaced ? replacement : nil
        let stored = source == .unregistered ? raw : visible
        diagnostic("One Switch 1.35.2 → 1.35.3, \(source), stored: \(model.installNotes[next.id] ?? "<none>"), visible: \(model.installNote(for: next) ?? "<none>")")
        try require(model.installNote(for: next) == visible && model.installNotes[next.id] == stored,
                    "Wrong migration note after changing offer: \(source)")
        try await inspect(next, visible, .update)
        migration.select(in: model)
        try migration.checkPolicy(model)
        let restored = source == .unregistered ? warning : visible
        try require(model.installNote(for: first) == restored && model.installNotes[first.id] == stored,
                    "Returning to 2.0 used the wrong handoff")
        try await inspect(first, restored, .open)
        model.supplyGuidanceNote(nil, for: first)
    }
}

@MainActor
private func checkInactiveNotes(_ model: AppListModel, inspect: InspectNote) async throws {
    let migration = try Sample.oneSwitch("1.35.2", offer: "2.0", .migrate)
    let result = migration.result
    guard let raw = result.nativeUpdaterRequirementReason else { throw Failure("Missing migration") }
    let warning = AutomaticUpdateReasonText.display(raw)
    let settled = try completedOffer(result)
    for registered in [true, false] {
        migration.select(in: model)
        if registered { try handOff(result, in: model) }
        else { model.supplyGuidanceNote(raw, for: result) }
        try await inspect(result, warning, .open)
        for status in [UpdateStatus.unknown, .error("Isolated failed check")] {
            let inactive = UpdateResult(app: result.app, remote: nil, status: status)
            model.supplyGuidanceResult(inactive, digest: false)
            diagnostic("One Switch \(status), registered: \(registered), visible: \(model.installNote(for: inactive) ?? "<none>")")
            try require(model.installNotes[result.id] == raw && model.installNote(for: inactive) == nil,
                        "An inconclusive check must keep the record without advertising a migration")
            try await inspect(inactive, nil, .inactive)
            migration.select(in: model)
            try require(model.installNote(for: result) == warning, "A matching migration did not restore the guidance")
            try await inspect(result, warning, .open)
        }
        model.supplyGuidanceResult(settled, digest: false)
        try require(model.installNotes[result.id] == (registered ? nil : raw) && model.installNote(for: settled) == nil,
                    "A completed migration left stale guidance or erased an unrelated record")
        try await inspect(settled, nil, .inactive)
        model.supplyGuidanceNote(nil, for: result)
    }
}

@MainActor
private func checkNoteRows(_ model: AppListModel, language: Language, scenario: NoteScenario) async throws {
    var window: NSWindow?
    var host: NSHostingView<AnyView>?
    var knownNotes = Set<String>()
    var frame = 0
    defer { window?.close() }
    try await scenario.exercise(model, language: language) { result, note, action in
        let row = AppRow(result: result, model: model, matchedBundleID: nil, onMenuTrackingChange: { _ in })
        if let note { knownNotes.insert(note) }
        if let stored = model.installNotes[result.id] { knownNotes.insert(stored) }
        let expected = Set([note].compactMap { $0 })
        // Refresh the same view, then close it and construct a new one.
        for reopen in [false, true] {
            // Consecutive results can have identical text and actions.
            // Wait for this update to reach AX even when no label changed.
            frame += 1
            let marker = "\(scenario.rawValue) frame \(frame)"
            let content = AnyView(VStack {
                Text(verbatim: marker)
                row.disabled(true)
            }.padding(16))
            if reopen || host == nil {
                window?.close()
                let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 180),
                                     styleMask: [.titled], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.ignoresMouseEvents = true
                host = NSHostingView(rootView: content)
                panel.contentView = host
                panel.center()
                panel.orderFrontRegardless()
                window = panel
            } else {
                host?.rootView = content
            }
            try await waitFor("Incorrect \(result.app.name) label after refresh or reopening: \(action)") {
                let snapshot = ButtonInfo.current()
                let actions = Set(snapshot.buttons.map(\.label))
                let appropriate: Bool = switch action {
                case .majorUpgrade:
                    snapshot.buttons.contains { $0.help == (language == .en
                        ? "Major version upgrade — click before updating" : "重大版本升级 — 更新前请点击查看") }
                    && !actions.contains(language.update) && !actions.contains(language.open)
                case .open: actions.contains(language.open)
                case .update: actions.contains(language.update)
                case .inactive: !actions.contains(language.update) && !actions.contains(language.open)
                }
                return snapshot.labels.contains(marker) && appropriate && actions.contains(result.app.name)
                    && knownNotes.intersection(snapshot.labels) == expected
                    && snapshot.labels.filter { $0.contains("Keep Awake") }.isSubset(of: expected)
            }
            try require(model.installNote(for: result) == note, "Reopening changed the installation note")
        }
    }
}

@MainActor
private func checkModel(_ model: AppListModel, language: Language) async throws {
    let backup = try Sample.breeze("2.12.7", digest: true, .backup)
    let migration = try Sample.oneSwitch("1.35.2", offer: "2.0", .migrate)
    let adjacent = try Sample.breeze("3.1.2", digest: false, .download)
    for sample in [backup, migration, adjacent, backup] {
        sample.select(in: model)
        try sample.checkPolicy(model)
        let result = sample.result
        let caption = model.manualAutomaticUpdateReason(result)
        if sample.expected == .download {
            try require(caption == model.digestOnlyNote(for: result), "Stale backup warning in settings")
        } else {
            guard let gate = OneClickGateRegistry.withholding(result.app, offering: result.remote) else {
                throw Failure("Expected a gate in settings")
            }
            try require(caption == AutomaticUpdateReasonText.display(gate.reason)
                        && (language == .en) == (caption == gate.reason), "Incorrect manual settings reason")
        }
        try await checkLabel(caption, in: AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: result))
        diagnostic("\(language.identifier) \(result.app.name) settings \(caption)")
    }

    migration.select(in: model)
    let result = migration.result
    guard let migrationNote = result.nativeUpdaterRequirementReason else {
        throw Failure("Missing stored migration note")
    }
    for raw in try warnings().sorted() {
        model.supplyGuidanceNote(raw, for: result)
        let expected = raw == migrationNote ? AutomaticUpdateReasonText.display(raw) : nil
        try require(model.installNote(for: result) == expected
                    && model.installNotes[result.id] == raw && model.installNote(for: backup.result) == nil,
                    "Install note changed storage or followed the wrong app: \(raw)")
    }
    for note in [migrationNote, "Unknown guidance for Keep Awake", migrationNote] {
        model.supplyGuidanceNote(note, for: result)
        let text = note == migrationNote ? AutomaticUpdateReasonText.display(note) : note
        try require(model.installNote(for: result) == text && model.installNotes[result.id] == note,
                    "Install note changed or was not displayed")
        try await checkLabel(text, in: AppRow(result: result, model: model, matchedBundleID: nil,
                                              onMenuTrackingChange: { _ in }))
        diagnostic("\(language.identifier) \(result.app.name) note \(text)")
    }
    // The note is retracted by comparing the original, unlocalized text to
    // the in-flight registration. A new writer's note must survive settling.
    let settled = try completedOffer(result)
    for replacement in [nil, "New note from another action"] as [String?] {
        migration.select(in: model)
        try handOff(result, in: model)
        migration.select(in: model)
        try require(model.installNote(for: result) == AutomaticUpdateReasonText.display(migrationNote)
                    && model.installNotes[result.id] == migrationNote, "Note vanished before settling")
        if let replacement { model.supplyGuidanceNote(replacement, for: result) }
        model.supplyGuidanceResult(settled, digest: false)
        try require(model.installNote(for: settled) == replacement && model.installNotes[result.id] == replacement,
                    "Settling removed the wrong note")
    }
    model.supplyGuidanceNote(nil, for: result)
    migration.select(in: model)
    try require(model.installNote(for: result) == nil, "Cleared note still visible")
    try migration.checkPolicy(model)
}

@MainActor
func checkRows(_ language: Language, store: Bool) {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    Task { @MainActor in
        var failed = false
        func check(_ name: String, _ body: @MainActor () async throws -> Void) async {
            do {
                try await body()
                observe(name)
            } catch {
                diagnostic("FAIL \(name) \(error)")
                failed = true
            }
        }
        let domain = "com.duoupdater.acceptance.manual-guidance." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else {
            diagnostic("FAIL no private defaults")
            exit(1)
        }
        do {
            for name in ["SogouInput.app", "Breeze.app", "One Switch.app", "Rambox.app"] {
                try FileManager.default.createDirectory(at: DuoStateDirectory.base.appendingPathComponent(name),
                                                        withIntermediateDirectories: false)
            }
        } catch {
            diagnostic("FAIL creating isolated applications")
            exit(1)
        }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        if store {
            await check("store-handoff-\(language.rawValue)") {
                try await checkStore(model, language: language)
            }
        } else {
            if language == .en {
                await check("dbx-rollback-protection") {
                    try require(try await BackupStore.checkDBXRollback(), "DBX rollback protection")
                }
                await check("dbx-same-plist-relaunch") {
                    try AppListModel(prefs: Preferences(defaults: defaults)).checkDBXRestart()
                }
                await check("changelog-queued-cancellation") { try await model.checkChangelogCancellation() }
                await check("changelog-started-load") { try await model.checkStartedChangelog() }
                await check("changelog-cli-deadline") {
                    try require(await ChangelogService.checkDeadline(), "Changelog deadline or retry failed")
                }
                await check("source-section-refresh") { try await model.checkSourceSections() }
                @MainActor func restore(_ scenario: InputMethodHandoff.RestoreCase) async throws {
                    let previous = model.prefs.autoRestartAfterUpdate
                    defer { model.prefs.autoRestartAfterUpdate = previous }
                    model.prefs.autoRestartAfterUpdate = scenario != .permission
                    let passed = try await InputMethodHandoff.Request.checkRestore(scenario, prepare: model.restoreHandoff) {
                        result, backup in
                        let row = AppListModel(prefs: model.prefs)
                        row.supplyGuidanceResult(result, digest: false, running: true)
                        RestoreNotifications.messages = []
                        await row.rollback(result, matching: backup)
                        if scenario == .damagedAfterQuit {
                            row.supplyGuidanceResult(result, digest: false)
                            row.refreshRestoreErrors()
                        }
                        let id = result.id
                        let message = String(localized: "The input method could not be restored. Check it in Keyboard settings.")
                        let notifications = RestoreNotifications.messages
                        let notified = notifications.count == 1 && notifications.first?.id == id
                            && notifications.first?.body == message
                        let error = row.installErrors[id]
                        let note = row.installNotes[id]
                        guard let updated = row.results.first(where: { $0.id == id }),
                              row.installing[id] == nil, row.canRollback(id) else { return false }
                        let build = updated.app.buildVersion
                        switch scenario {
                        case .running:
                            let warning = String(localized: "Restored. To keep this version, turn off automatic updates in \(updated.app.name) under Update and Feedback.")
                            guard build == "1000207", error == nil, notifications.isEmpty,
                                  row.installNote(for: updated) == warning else { return false }
                            row.supplyGuidanceResult(updated, digest: false)
                            guard row.installNote(for: updated) == warning else { return false }
                            // The vendor upgraded the same path again. A later
                            // scan of the old build must not revive this note.
                            row.supplyGuidanceResult(result, digest: false)
                            guard row.installNote(for: result) == nil else { return false }
                            row.supplyGuidanceResult(updated, digest: false)
                            return row.installNote(for: updated) == nil
                        case .updatedBeforeRescan:
                            return build == "1020102" && error == nil && row.installNote(for: updated) == nil && notifications.isEmpty
                        case .weType:
                            return build == "657" && error == nil && row.installNote(for: updated) == nil && notifications.isEmpty
                        case .ambiguous:
                            return build == "1020102" && error?.contains("input source") == true && notifications.isEmpty
                        case .damagedAfterQuit:
                            return build == "1020102" && error?.hasSuffix("\n" + message) == true && notified
                        case .damagedAfterSwap:
                            guard build == "1000207", error == nil, note == message, notified else { return false }
                            row.supplyGuidanceResult(result, digest: false)
                            return row.installNote(for: result) == message
                        default: return false
                        }
                    }
                    try require(passed, "Unexpected restore result for \(scenario)")
                }
                await check("ime-restore-running") {
                    try await restore(.running)
                    try await restore(.updatedBeforeRescan)
                }
                await check("ime-restore-interrupted") {
                    try await restore(.unreadable)
                    try await restore(.absent)
                    try await restore(.beforeRotation)
                    try await restore(.duringRotation)
                    try await restore(.afterRotation)
                }
                await check("ime-restore-stopped") {
                    try await restore(.stopped)
                }
                await check("ime-restore-refused") {
                    try await restore(.cli)
                    try await restore(.permission)
                    try await restore(.ambiguous)
                    try await restore(.settings)
                    try await restore(.updater)
                    try await restore(.relaunched)
                }
                await check("ime-restore-recovery") {
                    try await restore(.cancellation)
                    try await restore(.missing)
                    try await restore(.redirected)
                    try await restore(.redirectedBeforeQuit)
                    try await restore(.latePreference)
                    try await restore(.lateWriter)
                    try await restore(.damagedAfterQuit)
                    try await restore(.damagedAfterSwap)
                }
                await check("wetype-restore-on-demand") {
                    try await restore(.weType)
                }
                let ime = InputMethodProbe()
                await check("doubao-install-location") {
                    try ime.checkRows(AppListModel(prefs: Preferences(defaults: defaults)))
                }
                await check("doubao-quit-authority") {
                    try ime.checkAuthority(AppListModel(prefs: Preferences(defaults: defaults)))
                }
                await check("doubao-exchange-processes") { try ime.checkExchange() }
                await check("doubao-wave-and-signer") {
                    try require(try await InputMethodHandoff.checkVendorFixture(ime.offer()), "Wave or signer gate")
                }
                await check("doubao-backup-refusal") {
                    try await ime.checkBackup(Preferences(defaults: defaults), offer: ime.offer(),
                                              interruptedCanProceed: true)
                }
                func route(_ scenario: InputMethodHandoff.ProbeCase) async throws {
                    try require(try await InputMethodHandoff.Request.checkRouteFixture(ime.offer(), scenario),
                                "Unexpected signed exchange or process events for \(scenario)")
                }
                await check("doubao-quit-and-reopen") {
                    try await route(.running)
                    try await route(.cancellation)
                }
                await check("doubao-signature-and-process-races") {
                    try await route(.damagedBeforeQuit)
                    try await route(.changedBeforeQuit)
                    try await route(.damagedAfterQuit)
                }
                await check("doubao-final-exchange-guard") {
                    try await route(.relaunched)
                    try await route(.settings)
                    try await route(.writer)
                }
                await check("doubao-stopped-update") {
                    try await route(.stopped)
                    try await route(.startedWhileStaged)
                }
                await check("doubao-cli-without-request") { try await route(.cli) }
                await check("doubao-cancelled-recovery") {
                    try require(try await InputMethodHandoff.Request.checkRecoveryFixture(ime.offer()),
                                "Cancelled recovery lost its signature check or selected the wrong build")
                }

                let qianwen = QianwenProbe()
                await check("qianwen-install-location") {
                    try qianwen.checkRows(AppListModel(prefs: Preferences(defaults: defaults)))
                }
                await check("qianwen-stopped-only") {
                    try qianwen.checkProcesses(AppListModel(prefs: Preferences(defaults: defaults)))
                    try await ime.checkBackup(Preferences(defaults: defaults), offer: qianwen.offer(),
                                              interruptedCanProceed: false)
                }
                await check("qianwen-complete-backup") {
                    try require(try await InputMethodHandoff.checkQianwenBackup(),
                                "Incomplete Qianwen discovery, copy, pending publication or empty-profile check")
                }
                await check("qianwen-cli-backup") {
                    try await qianwen.checkCLI(Preferences(defaults: defaults), domain: domain)
                }
                await check("qianwen-planned-quit") {
                    // The next attempt creates the same exclusive root. A
                    // failed assertion must release it before control returns.
                    struct Interrupted: Error {}
                    do {
                        _ = try await InputMethodHandoff.Request.checkRouteFixture(qianwen.offer(), .plannedQuit) { _ in
                            throw Interrupted()
                        }
                        throw Failure("Expected an interrupted fixture")
                    } catch is Interrupted {}
                    let passed = try await InputMethodHandoff.Request.checkRouteFixture(qianwen.offer(), .plannedQuit) { fixture in
                        try await qianwen.checkPlannedQuit(Preferences(defaults: defaults), fixture: fixture)
                    }
                    try require(passed, "Coordinator consumed the planned quit or started a download")
                }
                await check("qianwen-cli-rejections") {
                    for scenario in [InputMethodHandoff.ProbeCase.cliLateService, .cliVendorStage, .secondCopy, .unlinkedCopy] {
                        try require(try await InputMethodHandoff.Request.checkRouteFixture(qianwen.offer(), scenario),
                                    "CLI missed a writer or vendor stage")
                    }
                    try require(try await InputMethodHandoff.Request.checkRouteFixture(
                        qianwen.offer(offered: "1.3.10.77"), .cliWrongBuild), "CLI accepted a different signed build")
                }
                await check("qianwen-cli-pin") {
                    try require(try await InputMethodHandoff.Request.checkRouteFixture(qianwen.offer(), .cliPin),
                                "Missing or wrong CLI signature pin reached replacement")
                }
                await check("qianwen-build-and-signer") {
                    let refused = ["1.3.10.76", "1.3.10.100", "1.2.3", "1.2..4", "1.2.3.4a"].map { qianwen.offer(build: $0) }
                    try require(try InputMethodHandoff.checkQianwenBuild(
                        qianwen.offer(), sameVersion: qianwen.offer(build: "1.3.10.75"), refused: refused),
                        "Unexpected Qianwen signature, release or build")
                }
                await check("qianwen-nested-dmg") {
                    for scenario in [InputMethodHandoff.ProbeCase.stopped, .cli, .startedWhileStaged, .settings, .writer] {
                        try require(try await InputMethodHandoff.Request.checkRouteFixture(qianwen.offer(), scenario),
                                    "Unexpected Qianwen exchange for \(scenario)")
                    }
                }
                await check("qianwen-cli-repair") {
                    try await restore(.qianwenSigner)
                    try await restore(.qianwenRepair)
                    try await restore(.qianwenAbsent)
                }
                await check("qianwen-restore") {
                    try await restore(.qianwen)
                    try await restore(.qianwenWriter)
                    try await restore(.qianwenSecondCopy)
                    try await restore(.qianwenUnlinkedCopy)
                    try await restore(.qianwenVendorStage)
                    try await restore(.qianwenUserTarget)
                    try await restore(.qianwenOutside)
                }
                let weType = WeTypeProbe()
                await check("wetype-install-location") {
                    try weType.checkRows(AppListModel(prefs: Preferences(defaults: defaults)))
                }
                await check("wetype-quit-authority") {
                    try weType.checkAuthority(AppListModel(prefs: Preferences(defaults: defaults)))
                }
                await check("wetype-backup-refusal") {
                    try await ime.checkBackup(Preferences(defaults: defaults), offer: weType.offer(),
                                              interruptedCanProceed: true)
                }
                await check("wetype-exchange-processes") { try weType.checkExchange() }
                await check("wetype-build-and-signer") {
                    try require(try InputMethodHandoff.checkWeTypeBuild(weType.offer()), "WeType payload or signer gate")
                }
                func weTypeRoute(_ scenario: InputMethodHandoff.ProbeCase) async throws {
                    try require(try await InputMethodHandoff.Request.checkRouteFixture(weType.offer(), scenario),
                                "Unexpected WeType exchange or process events for \(scenario)")
                }
                await check("wetype-on-demand") {
                    try await weTypeRoute(.running)
                    try await weTypeRoute(.stopped)
                    try await weTypeRoute(.startedWhileStaged)
                }
                await check("wetype-failed-recovery") {
                    try await weTypeRoute(.cancellation)
                    try await weTypeRoute(.damagedAfterQuit)
                    try await weTypeRoute(.damagedAfterSwap)
                }
                await check("wetype-verification-races") {
                    try await weTypeRoute(.damagedBeforeQuit)
                    try await weTypeRoute(.changedBeforeQuit)
                    try await weTypeRoute(.relaunched)
                    try await weTypeRoute(.settings)
                    try await weTypeRoute(.writer)
                }
                await check("wetype-cli-without-request") { try await weTypeRoute(.cli) }
            } else if language == .zh {
                await check("doubao-guidance-zh") {
                    let ime = InputMethodProbe()
                    let result = ime.offer()
                    try await ime.checkBackup(Preferences(defaults: defaults), offer: result, interruptedCanProceed: true,
                                              expected: "无法完整备份输入法，更新已停止。")
                    for applied in [false, true] {
                        let model = AppListModel(prefs: Preferences(defaults: defaults))
                        guard let (request, outcome) = await InputMethodHandoff.Request.failedRecovery(result, applied: applied)
                        else { throw Failure("Missing recovery failure") }
                        var notices: [String] = []
                        model.publishRecoveryFixture(result, request: request, outcome: outcome) { notices.append($0) }
                        let expected = "无法恢复输入法。请在“键盘”设置中检查该输入法。"
                        try require(model.installNotes[result.id] == expected && notices == [expected],
                                    "Missing Chinese input method recovery guidance")
                    }
                }
            }
            model.prefs.vendorInstallPolicy = .deferWhenRunning
            await check("manual-guidance-model-\(language.rawValue)") {
                try await checkModel(model, language: language)
            }
            await check("rambox-edition-settings-\(language.rawValue)") {
                try await RamboxOffers().checkSettings(model, language: language)
            }
            for scenario in NoteScenario.allCases {
                await check("\(scenario.rawValue)-\(language.rawValue)") {
                    try await checkNoteRows(model, language: language, scenario: scenario)
                }
            }
            if language == .en {
                await check("sogou-cached-offer") {
                    let cached = try Sample.cachedSogou().result
                    let other = try Sample.breeze("3.1.2", digest: true, .install).result
                    // Both Update All and the automatic pass use installAllTargets.
                    try require(model.mixedTargets(cached, other) == [other.id]
                                && model.installsAutomatically(cached) == false, "Sogou joined unattended updates")
                    try await ProtectionCLI.checkSogou(cached, domain: domain)
                    try require(try await SogouProbe.check(.retained(cached)), "Accepted a retained download")
                }
                await check("sogou-shared-data") {
                    try require(try await SogouProbe.check(.sharedData),
                                "Shared Sogou data was captured or restored")
                }
                await check("sogou-backup-history") {
                    try require(try await SogouProbe.check(.history(ProtectionCLI.checkHistory)),
                                "A historical Sogou generation was published, consumed or restored")
                }
            }
            await check("sogou-manual-\(language.rawValue)") {
                guard let (app, remote) = await SogouProbe.discovered() else {
                    throw Failure("Sogou probe, fourth-component comparison or GBK changelog failed")
                }
                let fresh = try Sample(app: app, offer: remote, expected: .sogou)
                try await exercise([.cachedSogou(), fresh], language: language, model: model)
                try await checkSogouRestore(language: language, model: model)
            }
            await check("breeze-backup-\(language.rawValue)") {
                try await exercise([
                    .breeze("2.12.7", digest: false, .backup),
                    .breeze("3.1.2", digest: false, .download),
                    .breeze("3.1.2", digest: true, .install),
                    .breeze("2.12.7", digest: true, .backup),
                    .breeze("2.12.7", digest: false, .backup),
                ], language: language, model: model)
            }
            await check("one-switch-migration-\(language.rawValue)") {
                try await exercise([
                    .oneSwitch("1.35.2", offer: "2.0", .migrate),
                    .oneSwitch("2.0", offer: "2.1", .running),
                    .oneSwitch("2.0", offer: "2.1", .install),
                    .oneSwitch("1.35.2", offer: "1.35.3", .install),
                    .oneSwitch("1.35.2", offer: "2.0", .migrate),
                ], language: language, model: model)
            }
            await check("app-filters-\(language.rawValue)") { try await checkAppFilters(language) }
            await check("native-row-menu-\(language.rawValue)") { try await checkNativeRowMenu(language) }
            await check("ignore-and-hide-\(language.rawValue)") { try await checkIgnoreAndHide(language) }
            for surface in NestedSurface.allCases {
                await check("nested-retry-\(surface.rawValue)-\(language.rawValue)") {
                    do {
                        try await surface.exercise(AppListModel(prefs: model.prefs), language: language)
                        if language == .en {
                            try await surface.exercise(AppListModel(prefs: model.prefs), language: language, changeOffer: true)
                        }
                    } catch let error as Failure {
                        throw error
                    } catch {
                        throw Failure("Nested fixture I/O error (code \((error as NSError).code))")
                    }
                }
            }
            await check("install-protection-\(language.rawValue)") {
                try await protection(model, defaults: defaults, domain: domain, language: language)
            }
        }
        await AppIconCache.revalidationSettled()
        defaults.removePersistentDomain(forName: domain)
        if defaults.persistentDomain(forName: domain)?.isEmpty == false {
            diagnostic("FAIL private defaults cleanup")
            failed = true
        }
        exit(failed ? 1 : 0)
    }
    application.run()
}

@MainActor
private func protection(_ model: AppListModel, defaults: UserDefaults, domain: String, language: Language) async throws {
    let prefs = model.prefs
    let title = language == .en ? "Install protection" : "安装保护"
    let hits = SettingsSearch.settings(matching: title, prefs: prefs)
    try require(hits.contains { $0.anchor == .installProtection && $0.anchor.section == .backups },
                "Missing localized Backups search result")
    try require(prefs.installProtection, "New profile has no protection")
    prefs.keepBackups = false
    let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
                            styleMask: [.titled], backing: .buffered, defer: false)
    settings.isReleasedWhenClosed = false
    settings.ignoresMouseEvents = true
    settings.contentView = NSHostingView(rootView: BackupsSettingsPage(prefs: prefs, model: model))
    settings.orderFrontRegardless()
    defer { settings.close() }
    func toggle(to value: Bool) async throws {
        var control: ButtonInfo?
        try await waitFor("No protection toggle") {
            let ui = ButtonInfo.current(includeCheckboxes: true)
            control = ui.buttons.first { $0.label == title }
            return control != nil && ui.labels.contains { $0.contains("Homebrew") && $0.contains("App Store")
                && $0.contains(language == .en ? "try to create" : "尝试创建") }
        }
        try control?.press()
        try await waitFor("Wrong protection preference after press") {
            prefs.installProtection == value && !prefs.keepBackups
        }
    }
    try await toggle(to: false)
    let reopened = Preferences(defaults: defaults)
    try require(!reopened.installProtection && !UpdateSettings.installProtection(in: defaults),
                "Protection opt-out did not persist")
    let root = DuoStateDirectory.base
    try require(BackupStore.rollbackPointsRoot.path.hasPrefix(root.path + "/")
                && BackupStore.pendingBackupsRoot.path.hasPrefix(root.path + "/"), "Unisolated backup storage")

    func attempt(_ source: String, _ expected: InstallStage, once: Bool = false,
                 track: Bool = true, cli: Bool = false) async throws {
        let id = "org.example.protection." + UUID().uuidString
        let path = root.appendingPathComponent(id + ".app")
        let contents = path.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Sample",
                    "CFBundleName": "Sample", "CFBundleShortVersionString": "1", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let store = source == "App Store"
        let app = InstalledApp(name: "Sample", bundleID: id, shortVersion: "1", buildVersion: "1",
                               path: path, isMASApp: store, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "2", version: "2", downloadURL: nil, sourceName: source,
                                   appStore: store && track ? AppStoreAvailability(
                                    trackID: 1, availableRegion: "us", homeRegion: "us", storeName: nil) : nil)
        let result = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "2"))
        let key = BackupStore.key(bundleID: id, path: path)
        let pending = BackupStore.pendingListing().count
        var inspected = false
        func inspectAndReplace(_ stage: InstallStage?) throws {
            inspected = true
            // CLI logs both copy types as backingUp. The disk checks distinguish them.
            let progress: InstallStage = cli && expected == .temporaryBackup ? .backingUp : expected
            try require(stage == progress, "Wrong progress for \(source), expected \(progress), saw \(String(describing: stage))")
            try require((BackupStore.rollbackPoint(forKey: key) != nil) == (expected == .temporaryBackup),
                        "Wrong temporary copy for \(source)")
            try require(BackupStore.pendingListing().count == pending + (expected == .backingUp ? 1 : 0),
                        "Wrong regular copy for \(source)")
            // Simulate the external installer. Replace the fixture
            // with a new bundle so settlement observes a different installation.
            let replacement = root.appendingPathComponent(id + "-new.app")
            try FileManager.default.copyItem(at: path, to: replacement)
            var updated = info
            updated["CFBundleShortVersionString"] = "2"
            updated["CFBundleVersion"] = "2"
            try PropertyListSerialization.data(fromPropertyList: updated, format: .xml, options: 0)
                .write(to: replacement.appendingPathComponent("Contents/Info.plist"))
            try FileManager.default.moveItem(at: path, to: root.appendingPathComponent(id + "-original"))
            try FileManager.default.moveItem(at: replacement, to: path)
        }
        let outcome: InstallAttemptOutcome
        if cli {
            outcome = try await ProtectionCLI.prepare(result, domain: domain, inspect: inspectAndReplace)
        } else {
            outcome = try await model.prepareProtectionFixture(result, once: once, inspect: inspectAndReplace)
        }
        let installed = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: contents.appendingPathComponent("Info.plist")), format: nil) as? [String: String]
        try require(inspected && outcome == .installed && installed?["CFBundleVersion"] == "2",
                    "Fixture did not reach its new version")
        try require(BackupStore.rollbackPoint(forKey: key) == nil && BackupStore.pendingListing().count == pending,
                    "Did not settle readable app")
        let retained = BackupStore.backup(forKey: key)
        try require(expected == .backingUp ? retained?.version == "1" : retained == nil, "Wrong rollback version")
    }
    // Every call starts with a distinct version-1 bundle. The CLI and the
    // GUI each settle their own replacement before the next case starts.
    for enabled in [false, true] {
        if enabled { try await toggle(to: true) }
        try require(Preferences(defaults: defaults).installProtection == enabled
                    && UpdateSettings.installProtection(in: defaults) == enabled, "Wrong reloaded protection")
        for keep in [false, true] {
            prefs.keepBackups = keep
            let expected: InstallStage = keep ? .backingUp : (enabled ? .temporaryBackup : .checking)
            try await attempt("App Store", expected)
            try await attempt("Homebrew", expected)
            try await attempt("Homebrew", expected, cli: true)
        }
        prefs.keepBackups = false
        try await attempt("App Store", .backingUp, once: true)
        try await attempt("Homebrew", .backingUp, once: true)
    }
    try await attempt("App Store", .checking, track: false)
    try await attempt("Vendor", .checking)
    try await checkProtectionHints(language)
}

@MainActor
private func checkProtectionHints(_ language: Language) async throws {
    let sample = try Sample.breeze("3.1.2", digest: true, .install).result
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }
    let short = language == .en ? "Backing Up" : "正在备份"
    for surface in ["menu", "compact", "workbench"] {
        for stage in [InstallStage.temporaryBackup, .backingUp] {
            let state = RowActionState.installing(stage)
            let marker = "\(surface) \(stage)"
            host.rootView = AnyView(VStack {
                Text(verbatim: marker)
                if surface == "workbench" {
                    WorkbenchRowAction(state: state, result: sample)
                } else {
                    PopoverRowAction(state: state, result: sample, showsStageLabel: { _ in surface == "menu" })
                }
            })
            let words = stage == .temporaryBackup
                ? (language == .en ? ["temporary copy", "Settings → Backups"] : ["临时副本", "设置 → 备份"])
                : (language == .en ? ["previous version", "roll back"] : ["旧版本", "回退"])
            try await waitFor("Missing \(marker) help") {
                let ui = ButtonInfo.current()
                return ui.labels.contains(marker) && (surface == "compact" || ui.labels.contains(short))
                    && ui.hints.contains { hint in
                        hint.contains(sample.app.name) && hint.contains(short) && words.allSatisfy { hint.contains($0) }
                    }
            }
        }
    }
}

@MainActor
private func checkStore(_ model: AppListModel, language: Language) async throws {
    let app = InstalledApp(name: "Store fixture", bundleID: "example.store", shortVersion: "1.0",
                           buildVersion: "1", path: DuoStateDirectory.base.appendingPathComponent("Store.app"),
                           isMASApp: true, sparkleFeedURL: nil)
    let contents = app.path.appendingPathComponent("Contents")
    let binaries = contents.appendingPathComponent("MacOS")
    try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                     to: binaries.appendingPathComponent("Store"))
    let metadata = ["CFBundleIdentifier": "example.store", "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "Store", "CFBundleName": "Store",
                    "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]
    let plist = contents.appendingPathComponent("Info.plist")
    let original = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
    try original.write(to: plist)
    try require(Bundle(url: app.path)?.executableURL != nil, "Invalid store fixture")
    let key = BackupStore.key(bundleID: "example.store", path: app.path)
    let pending = BackupStore.pendingListing().count
    model.prefs.installProtection = true
    let other = try Sample.breeze("3.1.2", digest: true, .install).result
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 740),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }
    let env = InstallEnvironment(isHelperEnabled: true, runningAppPaths: [], stagedSelfUpdates: [:],
                                 elevationRequiredPaths: [], runningBundleIDs: [])
    var installs = 0
    let actions = RowActions(install: { installs += 1 })
    for (index, region) in ["us", "cn", "us"].enumerated() {
        let info = AppStoreAvailability(trackID: 123 + index, availableRegion: region, homeRegion: "us", storeName: nil)
        let offer = RemoteVersion(shortVersion: "2.0", version: nil, downloadURL: nil,
                                  sourceName: "App Store", appStore: info)
        let result = UpdateResult(app: app, remote: offer, status: UpdateChecker.evaluate(installed: app, remote: offer))
        for strategy in [AppStoreUpdateStrategy.full, .incremental] {
            model.prefs.appStoreUpdateStrategy = strategy
            let settings = UpdateSettings(appStoreUpdateStrategy: strategy, vendorInstallPolicy: .deferWhenRunning,
                                          declinedElevationKeys: [])
            for version in ["27.3.0", "27.4", "27.4.1", "27.5.0", "27.40.0"] {
                let ordinary = region == "us" && !["27.4", "27.4.1"].contains(version)
                try require(UpdatePolicy.canAutoInstall(result, settings: settings, environment: env,
                                                        osVersion: version) == ordinary, "Wrong store policy at \(version)")
            }
            try require(model.mixedTargets(result, other) == [other.id] && !model.needsAccessibilitySetup
                        && model.installsAutomatically(result) != true, "Store update in batch, automation or AX setup")
            for keep in [false, true] {
                model.prefs.keepBackups = keep
                let outcome = try await model.prepareProtectionFixture(result, once: false, beforeBackup: {
                    throw Failure("Store install entered backup preparation")
                }) { _ in
                    throw Failure("Store install reached the installer")
                }
                let retained = try Data(contentsOf: plist)
                try require(outcome == .notInstalled && retained == original
                            && BackupStore.pendingListing().count == pending
                            && BackupStore.backup(forKey: key) == nil && BackupStore.rollbackPoint(forKey: key) == nil,
                            "Direct store install was not refused cleanly")
            }
        }
        func pressBoth(_ result: UpdateResult, pending: Bool) async throws {
            let state = model.rowState(for: result)
            guard case .updateAvailable(.appStore(_, .storeOnly)) = state else { throw Failure("Unexpected store row \(state)") }
            let marker = "Offer \(index) pending \(pending)"
            host.rootView = AnyView(VStack {
                Text(verbatim: marker)
                PopoverRowAction(state: state, result: result, actions: actions)
                WorkbenchRowAction(state: state, result: result, actions: actions)
            })
            let expected = region == "us" ? "macappstore://apps.apple.com/app/id\(123 + index)" : "macappstore://showUpdatesPage"
            let hint = language == .en
                ? (region == "us" ? "Update manually" : "Updates tab")
                : (region == "us" ? "手动更新" : "“更新”页")
            try await waitFor("Missing refreshed store buttons") {
                let ui = ButtonInfo.current()
                return ui.labels.contains(marker) && ui.buttons.filter { $0.label == "App Store" }.count == 2
            }
            for button in ButtonInfo.current().buttons.filter({ $0.label == "App Store" }) {
                try require(["mas", "27.4", hint].allSatisfy { button.help.contains($0) }, "Wrong store help: \(button.help)")
                StoreLaunchLog.urls = []
                try require(model.isRefreshing == pending && model.isChecking == pending, "Wrong refresh phase")
                try button.press()
                try await waitFor("No store URL") { !StoreLaunchLog.urls.isEmpty }
                try require(StoreLaunchLog.urls.map(\.absoluteString) == [expected] && installs == 0, "Wrong store target")
            }
        }
        try await pressBoth(result, pending: false)
        try await model.duringGuidanceRefresh(app) { carried in
            try await pressBoth(carried, pending: true)
        }
    }
    host.rootView = AnyView(GeneralSettingsPage(prefs: model.prefs, model: model).routingCard)
    let status = language == .en ? "Manual update required" : "需手动更新"
    let detail = language == .en ? "DuoUpdater still checks" : "DuoUpdater 仍会检查"
    try await waitFor("Missing store status, guidance or help") {
        let ui = ButtonInfo.current()
        return ui.labels.contains(status) && ui.labels.contains { $0.contains(detail) }
            && ui.hints.contains { $0.contains("mas") && $0.contains("27.4") }
    }
    guard let info = ButtonInfo.current().buttons.first(where: { $0.help.contains("27.4") }) else {
        throw Failure("Missing store information button")
    }
    try info.press()
    try await waitFor("Missing store details after pressing info") {
        ButtonInfo.current().labels.contains { text in
            text.contains("27.4") && text.contains("mas") && text.contains("App Store")
                && text.contains(language == .en ? "manually" : "手动更新")
        }
    }
}

// Inspect the AppKit menu itself. Hosting rowMenu in a window supplies a
// different environment and can mask untranslated native menu items.
@MainActor
private func checkNativeRowMenu(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.menu." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No menu defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let prefs = Preferences(defaults: defaults)
    let model = AppListModel(prefs: prefs)
    func row(_ name: String, _ bundle: String) -> UpdateResult {
        let app = InstalledApp(name: name, bundleID: bundle, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: nil, status: .upToDate)
    }
    let target = row("Fixture", "example.target"), other = row("Other", "example.other")
    model.supplyIgnoreRows([target, other])
    let view = AppRow(result: target, model: model, matchedBundleID: nil, onMenuTrackingChange: { _ in })
    let menu = view.makeRowMenu()
    menu.update()
    let english = language == .en
    let hide = english ? "Ignore and Hide Fixture" : "忽略并隐藏 Fixture"
    let automatic = english ? "Automatic Updates" : "自动更新"
    let titles = english
        ? ["Open", "Changelog", "Check Again", "Ignore Fixture", "Restore 0.9"]
        : ["打开", "更新日志", "重新检查", "忽略 Fixture", "恢复到 0.9"]
    for title in titles + [hide, automatic] {
        try require(menu.item(withTitle: title) != nil, "Missing native item " + title)
    }
    guard let submenu = menu.item(withTitle: automatic)?.submenu else { throw Failure("Missing automatic menu") }
    submenu.update()
    let choices = english ? ["Only When Not Running", "Keep Up to Date", "Never"] : ["仅在未运行时", "保持最新", "从不"]
    for title in choices {
        try require(submenu.item(withTitle: title) != nil, "Missing native choice " + title)
    }

    model.supplyIgnoreRows([other, target])
    menu.performActionForItem(at: menu.indexOfItem(withTitle: hide))
    try await waitFor("Native action missed the original copy") { prefs.isHidden(target.app) }
    try require(prefs.ignoredKeys == [target.id], "Native action ignored the wrong copy")
    prefs.removeIgnored(key: target.id)
    let reopened = view.makeRowMenu()
    reopened.update()
    guard let item = reopened.item(withTitle: hide) else { throw Failure("Reopened menu lost its title") }
    model.supplyIgnoreRows([row("Fixture", "example.replacement"), other])
    IgnoreActionProbe.targets = []
    reopened.performActionForItem(at: reopened.index(of: item))
    try await waitFor("Native action was not delivered") { IgnoreActionProbe.targets == [target.id] }
    try require(prefs.ignoredKeys.isEmpty, "Native action hid a replacement")
}

@MainActor
private func checkIgnoreAndHide(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.ignore." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No ignore defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let prefs = Preferences(defaults: defaults)
    let model = AppListModel(prefs: prefs)
    func row(_ folder: String, _ bundle: String = "example.fixture") -> UpdateResult {
        let app = InstalledApp(name: "Fixture", bundleID: bundle, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(folder + "/Fixture.app"),
                               isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: nil, status: .upToDate)
    }
    let target = row("One"), other = row("Two")
    let key = target.id
    model.supplyIgnoreRows([target, other])
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    defer { window.close() }
    let popoverRow = AppRow(result: target, model: model, matchedBundleID: nil, onMenuTrackingChange: { _ in })
    window.contentView = NSHostingView(rootView: VStack { popoverRow.rowMenu })
    window.orderFrontRegardless()
    func button(_ label: String) async throws -> ButtonInfo {
        var hit: ButtonInfo?
        try await waitFor("Missing action " + label) {
            hit = ButtonInfo.current().buttons.first { $0.label == label }
            return hit != nil
        }
        guard let hit else { throw Failure("No action") }
        return hit
    }
    func pressHide(_ control: ButtonInfo) async throws {
        IgnoreActionProbe.targets = []
        try control.press()
        try await waitFor("Hide was not delivered for the selected copy") {
            IgnoreActionProbe.targets == [target.id]
        }
    }
    let hideTitle = language == .en ? "Ignore and Hide Fixture" : "忽略并隐藏 Fixture"
    let ignoreTitle = language == .en ? "Ignore Fixture" : "忽略 Fixture"
    let popoverIgnore = try await button(ignoreTitle)
    try popoverIgnore.press()
    try await waitFor("Popover lost ordinary ignore") { prefs.isIgnored(target.app) && !prefs.isHidden(target.app) }
    prefs.removeIgnored(key: target.id)
    let hide = try await button(hideTitle)
    model.supplyIgnoreRows([row("One", "example.replacement"), other])
    try await pressHide(hide)
    try require(prefs.ignoredKeys.isEmpty, "A replacement inherited the action")
    model.supplyIgnoreRows([other, target])
    try await pressHide(hide)
    try await waitFor("Hide missed the original copy") { prefs.ignoredKeys == [key] }
    let menu = MenuContentView(model: model)
    let workbench = WorkbenchWindowView(model: model)
    let reopened = Preferences(defaults: defaults)
    try require(!reopened.deservesCheck(target.app) && reopened.isHidden(target.app)
                && reopened.deservesCheck(other.app) && menu.observedApps(all: true) == [other.id]
                && menu.observedApps(all: false) == [other.id]
                && workbench.observedDetail(target.id) == nil && workbench.observedDetail(other.id) == other.id
                && menu.observedApps(all: false, query: "Fixture") == [other.id]
                && workbench.observedRollbacks == [other.id]
                && workbench.observedApps() == [other.id]
                && workbench.observedApps(query: "Fixture") == [other.id], "Wrong hidden copy after refresh")
    window.contentView = NSHostingView(rootView: IgnoredSettingsPage(prefs: prefs, model: model))
    let restore = try await button(language == .en ? "Unignore" : "取消忽略")
    let hits = SettingsSearch.apps(matching: "Fixture", prefs: prefs, results: model.results, recipes: [])
    try require(ButtonInfo.current().labels.contains("Fixture") && hits.contains {
        $0.anchor == .ignoredApp(key) && $0.icon == .app(target.id)
    }, "Settings lost the hidden app name or path")
    try restore.press()
    try await waitFor("Settings did not restore tracking") {
        prefs.deservesCheck(target.app) && !prefs.isHidden(target.app)
            && menu.observedApps(all: true).contains(target.id) && workbench.observedApps().contains(target.id)
            && workbench.observedRollbacks == [other.id, target.id]
    }
    let restored = Preferences(defaults: defaults)
    try require(restored.deservesCheck(target.app) && !restored.isHidden(target.app)
                && restored.deservesCheck(other.app) && !restored.isHidden(other.app),
                "Settings did not persist the restore")
    window.contentView = NSHostingView(rootView: WorkbenchAppRow(result: target, model: model, matchedBundleID: nil))
    let ordinary = try await button(ignoreTitle)
    try ordinary.press()
    try await waitFor("Ordinary ignore did not apply") { prefs.isIgnored(target.app) }
    try require(!prefs.deservesCheck(target.app) && menu.observedApps(all: true).contains(target.id)
                && menu.observedApps(all: false, query: "Fixture").contains(target.id)
                && !workbench.observedApps().contains(target.id)
                && workbench.observedApps(query: "Fixture").contains(target.id), "Ordinary ignore changed")
    _ = try await button(language == .en ? "Stop ignoring Fixture" : "停止忽略 Fixture")
    let convert = try await button(hideTitle)
    model.supplyIgnoreRows([other, row("One", "example.replacement")])
    try await pressHide(convert)
    try require(!prefs.isHidden(target.app) && !prefs.isHidden(other.app), "Workbench hid a replacement")
    model.supplyIgnoreRows([target, other])
    try await pressHide(convert)
    try await waitFor("Could not hide an ordinary ignore") {
        menu.observedApps(all: true) == [other.id]
    }
    let moved = row("Renamed")
    prefs.migrateInstallPreferences(fromPath: target.id, toPath: moved.id,
                                    bundleID: "example.fixture", among: model.results)
    try require(!prefs.isHidden(target.app) && prefs.isHidden(moved.app), "Hidden key did not migrate")
    guard case .success = Visibility.apply(.unignore, to: moved, in: defaults),
          case .success = Visibility.apply(.ignore, to: moved, in: defaults) else {
        throw Failure("CLI could not change ignore mode")
    }
    prefs.reloadVisibilityLists()
    try require(!prefs.isHidden(moved.app) && prefs.isIgnored(moved.app), "Running app kept CLI hide")
    let final = Preferences(defaults: defaults)
    try require(final.isIgnored(moved.app) && !final.isHidden(moved.app), "CLI restored a stale hide")

    let sibling = row("Two Beta"), unrelated = row("Two_Beta", "example.unrelated")
    try require(prefs.key(for: sibling.app) == prefs.key(for: unrelated.app), "Missing key collision")
    model.supplyIgnoreRows([target, sibling, unrelated])
    defaults.set([prefs.legacyKey(for: target.app)], forKey: UpdateSettings.ignoredKeysKey)
    prefs.reloadVisibilityLists()
    model.ignoreAndHide(target)
    try require(prefs.ignoredKeys == [key, sibling.id] && prefs.isHidden(target.app)
                && !prefs.isHidden(sibling.app) && prefs.deservesCheck(unrelated.app), "Legacy ignore did not split per copy")
    prefs.removeIgnored(key: key)
    try require(prefs.deservesCheck(target.app) && !prefs.deservesCheck(sibling.app)
                && prefs.deservesCheck(unrelated.app), "Shared ignore leaked")
    model.ignoreAndHide(sibling)
    try require(prefs.isHidden(sibling.app) && !prefs.isHidden(unrelated.app)
                && prefs.deservesCheck(unrelated.app), "Normalized names hid the wrong copy")
    model.toggleIgnore(unrelated)
    prefs.removeIgnored(key: sibling.id)
    try require(prefs.deservesCheck(sibling.app) && !prefs.deservesCheck(unrelated.app)
                && !prefs.isHidden(unrelated.app), "Ordinary ignore prevented independent Settings restore")
    prefs.removeIgnored(key: unrelated.id)
    model.ignoreAndHide(sibling)
    guard case .success = Visibility.apply(.ignore, to: unrelated, in: defaults),
          case .success = Visibility.apply(.unignore, to: sibling, in: defaults) else {
        throw Failure("CLI could not separate colliding paths")
    }
    prefs.reloadVisibilityLists()
    try require(prefs.deservesCheck(sibling.app) && !prefs.deservesCheck(unrelated.app)
                && !prefs.isHidden(sibling.app), "CLI restored both installs")
    try require(prefs.ignore(path: sibling.app.path) && !prefs.ignore(path: unrelated.app.path),
                "Side-by-side install claimed an existing ignore")
    XcodeDownloadCenter.undoAddedIgnore(sibling.app.path, prefs: prefs)
    try require(prefs.deservesCheck(sibling.app) && !prefs.deservesCheck(unrelated.app),
                "Failed move removed another install's ignore")

    prefs.removeIgnored(key: unrelated.id)
    try require(prefs.ignoredKeys.isEmpty && prefs.deservesCheck(sibling.app)
                && prefs.deservesCheck(unrelated.app), "Reservation needs two tracked copies")
    try require(prefs.ignore(path: sibling.app.path) && prefs.ignoredKeys == [sibling.id]
                && !prefs.deservesCheck(sibling.app) && prefs.deservesCheck(unrelated.app),
                "Side-by-side reservation ignored a colliding path")
    try FileManager.default.createDirectory(at: sibling.app.path, withIntermediateDirectories: true)
    XcodeDownloadCenter.undoAddedIgnore(sibling.app.path, prefs: prefs)
    let installed = Preferences(defaults: defaults)
    try require(installed.ignoredKeys == [sibling.id] && !installed.deservesCheck(sibling.app)
                && !installed.isHidden(sibling.app) && installed.deservesCheck(unrelated.app),
                "Installed copy did not retain its independent ordinary ignore")

    func seedIgnores(_ keys: [String]) {
        defaults.set(keys, forKey: UpdateSettings.ignoredKeysKey)
        defaults.set([String](), forKey: UpdateSettings.hiddenIgnoredKeysKey)
        prefs.reloadVisibilityLists()
    }
    let normalized = prefs.key(for: sibling.app)
    seedIgnores([normalized])
    try require(prefs.isIgnored(sibling.app) && prefs.isIgnored(unrelated.app)
                && !prefs.isIgnored(target.app), "Legacy normalized ignore lost")
    model.ignoreAndHide(sibling)
    try require(prefs.isHidden(sibling.app) && !prefs.isHidden(unrelated.app)
                && prefs.ignoredKeys == [sibling.id, unrelated.id], "Normalized ignore did not split")
    prefs.removeIgnored(key: sibling.id)
    try require(prefs.deservesCheck(sibling.app) && !prefs.deservesCheck(unrelated.app)
                && !prefs.isHidden(unrelated.app), "Normalized sibling lost its ordinary ignore")

    seedIgnores([prefs.legacyKey(for: target.app), normalized, "unmatched"])
    model.ignoreAndHide(target)
    try require(prefs.ignoredKeys == [target.id, sibling.id, unrelated.id, "unmatched"]
                && prefs.isHidden(target.app) && !prefs.isHidden(sibling.app) && !prefs.isHidden(unrelated.app),
                "Overlapping ignores must yield one Settings entry per copy")
    guard case .success = Visibility.apply(.unignore, to: unrelated, in: defaults) else {
        throw Failure("CLI could not remove the overlapping ignore")
    }
    prefs.reloadVisibilityLists()
    try require(prefs.deservesCheck(unrelated.app) && !prefs.deservesCheck(sibling.app)
                && prefs.isHidden(target.app) && prefs.ignoredKeys.contains("unmatched"),
                "CLI removed a sibling's last ignore")

    // A previous install at the rename destination left a normalized ignore.
    defaults.set([target.id, normalized], forKey: UpdateSettings.ignoredKeysKey)
    prefs.reloadVisibilityLists()
    prefs.migrateInstallPreferences(fromPath: target.id, toPath: sibling.id,
                                    bundleID: "example.fixture", among: [target, unrelated])
    try require(prefs.ignoredKeys == [sibling.id, unrelated.id] && prefs.isHidden(sibling.app)
                && !prefs.isHidden(target.app), "Rename left overlapping destination keys")
    prefs.removeIgnored(key: sibling.id)
    let afterRename = Preferences(defaults: defaults)
    try require(afterRename.deservesCheck(sibling.app) && afterRename.deservesCheck(target.app)
                && !afterRename.deservesCheck(unrelated.app), "Rename prevented independent restoration")

    // Both moves in one repair pass use the original scan. The first copy
    // only has a bundle ignore, the second also has an old path entry.
    let xcode = AppScanner.xcodeBundleID
    let a = row("A", xcode), b = row("B", xcode)
    let newA = row("Release A", xcode), newB = row("Release B", xcode)
    for moves in [[(a, newA), (b, newB)], [(b, newB), (a, newA)]] {
        seedIgnores([prefs.legacyKey(for: a.app), prefs.key(for: b.app), "unmatched"])
        for (source, destination) in moves {
            prefs.migrateInstallPreferences(fromPath: source.id, toPath: destination.id,
                                            bundleID: xcode, among: [a, b, unrelated])
        }
        let reloaded = Preferences(defaults: defaults)
        try require(!reloaded.deservesCheck(newA.app) && !reloaded.deservesCheck(newB.app)
                    && !reloaded.isHidden(newA.app) && !reloaded.isHidden(newB.app)
                    && reloaded.deservesCheck(unrelated.app)
                    && reloaded.ignoredKeys == [prefs.legacyKey(for: a.app), "unmatched"],
                    "Consecutive renames lost a bundle ignore or left stale path entries")
    }
}

// Evaluate the same controls again when the observable inventory changes.
private struct FilterControls: View {
    let model: AppListModel
    let workbench: Bool

    var body: some View {
        VStack(spacing: 0) {
            if workbench { WorkbenchWindowView(model: model).filterControls }
            else { MenuContentView(model: model).filterControls }
        }
    }
}

@MainActor
private func checkAppFilters(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.filters." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No filter defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let prefs = Preferences(defaults: defaults)
    let model = AppListModel(prefs: prefs)
    let menu = MenuContentView(model: model)
    let bench = WorkbenchWindowView(model: model)
    func row(_ name: String, _ status: UpdateStatus, _ runtime: AppRuntime?, _ source: String? = nil) -> UpdateResult {
        let app = InstalledApp(name: name, bundleID: "example." + name.lowercased(), shortVersion: "1",
                               buildVersion: "1", path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil, runtime: runtime)
        let remote = source.map { RemoteVersion(shortVersion: "2", version: nil, downloadURL: nil, sourceName: $0) }
        return UpdateResult(app: app, remote: remote, status: status)
    }
    let failed = row("Alpha", .error("Offline"), .electron)
    let current = row("Beta", .upToDate, .electron, "Sparkle")
    let offer = row("Gamma", .updateAvailable(latest: "2"), .qt, "Sparkle")
    let unknown = row("Delta", .unknown, nil)
    let managed = row("Epsilon", .appStoreManaged, .qt)
    let rows = [failed, current, offer, unknown, managed]
    model.supplyIgnoreRows(rows)
    func expect(_ matches: [UpdateResult], _ reason: String) throws {
        let ids = Set(matches.map(\.id))
        try require(Set(menu.filterIDs) == ids && Set(bench.filterIDs) == ids, reason)
    }

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.center()
    defer { window.close() }
    func host(_ view: some View) {
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
    }
    func button(_ title: String) async throws -> ButtonInfo {
        var match: ButtonInfo?
        try await waitFor("Missing filter action " + title) {
            match = ButtonInfo.current().buttons.first { $0.help == title || $0.label.hasPrefix(title) }
            return match != nil
        }
        guard let match else { throw Failure("Missing filter button") }
        return match
    }
    let filter = language == .en ? "Filter apps" : "筛选应用"
    let error = language == .en ? "Check failed" : "检查失败"
    let clear = language == .en ? "Clear" : "清除"
    let done = language == .en ? "Done" : "完成"
    func openPanel() async throws {
        try await button(filter).press()
        _ = try await button(done)
        try await Task.sleep(for: .milliseconds(250))
    }
    func closePanel() async throws {
        try await button(done).press()
        try await waitFor("Done left the panel open") {
            !ButtonInfo.current().buttons.contains { $0.label == done }
        }
        try await Task.sleep(for: .milliseconds(200))
    }
    func checkCounts(_ expected: Int) async throws {
        let footer = language == .en ? "\(expected) of \(expected) apps" : "\(expected) / \(expected) 个 App"
        try await waitFor("Wrong displayed count: " + footer) {
            let screen = ButtonInfo.current()
            return screen.labels.contains(footer) && screen.buttons.contains {
                $0.help == error && $0.label.contains(String(expected))
            }
        }
    }
    let appsHeight = NSHostingView(rootView: VStack { menu.filterControls }).fittingSize.height
    let toolsHeight = NSHostingView(rootView: VStack { menu.toolControls }).fittingSize.height
    try require(appsHeight == toolsHeight && appsHeight > 28, "Tools moved the search controls")

    host(FilterControls(model: model, workbench: true))
    try await button(error).press()
    try await waitFor("Shortcut did not select errors") { model.appFilters == [.status(.failed)] }
    try expect([failed], "Unknown app leaked into failed checks")
    try await button(clear).press()
    try await waitFor("Failed chip did not clear") { model.appFilters.isEmpty }

    model.appSearchText = "Beta"
    model.appFilters = [.runtime(.qt)]
    try expect([], "Search did not intersect type")
    host(menu.failureBanner)
    try await button(String(localized: "Show these apps in the list")).press()
    try await waitFor("Failure banner retained stale criteria") {
        model.appSearchText.isEmpty && model.appFilters == [.status(.failed)]
    }
    try expect([failed], "Banner opened the wrong rows")
    // With no Electron yet, Qt occupies the first app-type slot. Keep
    // that exact target through a refresh that both inserts and removes.
    model.appFilters = []
    model.supplyIgnoreRows([offer, unknown, managed])
    host(FilterControls(model: model, workbench: false))
    try await openPanel()
    let qt = try await button("Qt")
    func position(_ button: ButtonInfo) throws -> CGPoint {
        var value: CFTypeRef?
        var point = CGPoint.zero
        guard AXUIElementCopyAttributeValue(button.element, kAXPositionAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgPoint, &point) else { throw Failure("Missing filter position") }
        return point
    }
    let original = try position(qt)
    model.supplyIgnoreRows([managed, current, failed, offer])
    try await waitFor("Panel kept stale counts") {
        ButtonInfo.current().buttons.contains { $0.help == error && $0.label.contains("1") }
    }
    try require(try position(qt) == original && !ButtonInfo.current().buttons.contains { $0.help == "Electron" },
                "Refresh moved the original choice")
    try qt.press()
    try await waitFor("Lost original Qt target") { model.appFilters == [.runtime(.qt)] }
    try expect([managed, offer], "Qt selected the wrong rows")
    try await closePanel()
    try await openPanel()
    _ = try await button("Electron")
    try await button("Qt").press()
    try await waitFor("Reopened panel missed first click") { model.appFilters.isEmpty }
    try await closePanel()
    model.supplyIgnoreRows(rows)
    model.appFilters = [.status(.failed)]
    host(FilterControls(model: model, workbench: true))
    try await openPanel()
    try await button(language == .en ? "Update available" : "可更新").press()
    try await waitFor("Lost status choice") { model.appFilters.contains(.status(.available)) }
    try expect([failed, offer], "Same-group union failed")
    try await button("Sparkle").press()
    try await waitFor("Source did not apply") { model.appFilters.contains(.source(.sparkle)) }
    try expect([offer], "Source did not narrow both lists")
    try await button("Electron").press()
    try await waitFor("Runtime did not apply") { model.appFilters.contains(.runtime(.electron)) }
    try expect([], "Zero-match combination retained rows")
    try await button(language == .en ? "Reset" : "重置").press()
    try await waitFor("Group reset changed other filters") {
        model.appFilters == [.source(.sparkle), .runtime(.electron)]
    }
    try expect([current], "Reset did not restore current row")
    try await button(clear).press()
    try await waitFor("Panel clear left filters") { model.appFilters.isEmpty }
    try await closePanel()
    let strip = NSHostingView(rootView: AppFilterStrip(model: model, candidates: rows, offerShortcut: false).frame(width: 280))
    window.contentView = strip
    let height = strip.fittingSize.height
    model.appFilters = [.runtime(.electron)]
    try await button("Electron").press()
    try await waitFor("Chip did not remove its filter") { model.appFilters.isEmpty }
    model.appFilters = Set(AppFacet.groups.flatMap { $0 })
    _ = try await button(clear)
    try require(height == 28 && strip.fittingSize.height == height, "Filter strip moved the list")
    try await button(clear).press()
    try await waitFor("Overflow clear left filters") { model.appFilters.isEmpty }

    model.appFilters = [.status(.managed)]
    try expect([managed], "Managed status")
    model.appFilters = [.runtime(nil)]
    try expect([unknown], "Unknown runtime")
    guard let version = offer.remote?.versionSide else { throw Failure("Missing version") }
    prefs.skipVersion(version, offer.app)
    model.appFilters = [.status(.skipped)]
    try expect([offer], "Skipped version")
    model.appFilters = [.status(.available)]
    try expect([], "Skipped offer counted as available")
    model.appSearchText = "example.beta"
    model.requestedWorkbenchAppID = failed.id
    bench.openRequestedApp()
    try require(model.appFilters.isEmpty && model.appSearchText.isEmpty && bench.filterIDs.contains(failed.id),
                "App request remained filtered out")
    prefs.setIgnored(true, failed.app)
    model.appFilters = [.status(.failed)]
    try expect([], "Ordinary ignore leaked into filter-only results")
    try require(model.failedCheckResults.isEmpty, "Ignored failure remained a retry target")
    model.appSearchText = "example.alpha"
    try expect([failed], "Ordinary ignore lost bundle search")
    let other = row("Alpine", .error("Offline"), .qt)
    model.appSearchText = "example.al"
    model.supplyIgnoreRows(rows + [other])
    for workbench in [false, true] {
        prefs.setIgnored(false, failed.app)
        prefs.setIgnored(true, failed.app)
        host(FilterControls(model: model, workbench: workbench))
        try await openPanel()
        try await checkCounts(2)
        prefs.ignoreAndHide(failed.app, among: rows + [other])
        try await checkCounts(1)
        try expect([other], "Hidden app appeared in search")
        try require(menu.candidateIDs == [other.id] && bench.candidateIDs == [other.id], "Hidden app inflated counts")
        try await closePanel()
    }
}
