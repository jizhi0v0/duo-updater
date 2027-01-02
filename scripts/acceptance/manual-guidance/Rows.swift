import AppKit
import DuoUpdaterCore
import QuartzCore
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
            openSelfUpdater: {
                let row = samples[index].result
                if SogouNativeUpdate(row) != nil { model.openSelfUpdater(row) }
                else { record(Press(index: index, surface: surface, action: "native")) }
            })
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
    let container: AXUIElement
    let label: String
    let help: String
    let enabled: Bool

    @MainActor
    func press() throws {
        try require(enabled && AXUIElementPerformAction(element, kAXPressAction as CFString) == .success,
                    "Button did not accept a press: \(label)")
    }

    @MainActor
    static func current(includeCheckboxes: Bool = false, in host: NSWindow? = nil)
        -> (buttons: [ButtonInfo], labels: Set<String>, hints: Set<String>,
            pressableGroups: [AXUIElement], headings: Set<String>) {
        var hints: Set<String> = []
        var buttons: [ButtonInfo] = []
        var labels: Set<String> = []
        var headings: Set<String> = []
        var groups: [AXUIElement] = []
        func read(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
            return value
        }
        func collect(_ node: AXUIElement, in container: AXUIElement) {
            if let hint = read(node, kAXHelpAttribute) as? String { hints.insert(hint) }
            let role = read(node, kAXRoleAttribute) as? String
            if role == kAXHeadingRole, let title = read(node, kAXDescriptionAttribute) as? String {
                headings.insert(title)
            }
            if host != nil, role == kAXGroupRole {
                var actions: CFArray?
                if AXUIElementCopyActionNames(node, &actions) == .success,
                   (actions as? [String])?.contains(kAXPressAction) == true { groups.append(node) }
            }
            switch role {
            case kAXStaticTextRole:
                if let value = read(node, kAXValueAttribute) as? String { labels.insert(value) }
            case kAXCheckBoxRole where !includeCheckboxes: break
            case kAXButtonRole, kAXCheckBoxRole:
                let description = read(node, kAXDescriptionAttribute) as? String ?? ""
                let title = read(node, kAXTitleAttribute) as? String ?? ""
                buttons.append(ButtonInfo(element: node, container: container,
                                          label: description.isEmpty ? title : description,
                                          help: read(node, kAXHelpAttribute) as? String ?? "",
                                          enabled: read(node, kAXEnabledAttribute) as? Bool ?? false))
            case kAXApplicationRole, kAXMenuBarRole, kAXMenuRole, kAXPopUpButtonRole:
                // A picker's menus can point back to the application.
                return
            default:
                let scope = role == "AXPopover" ? node : container
                for child in read(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child, in: scope) }
            }
        }
        let own = AXUIElementCreateApplication(getpid())
        for window in read(own, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            if let host, read(window, kAXTitleAttribute) as? String != host.title { continue }
            collect(window, in: window)
        }
        return (buttons, labels, hints, groups, headings)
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
private func checkPerchMigration(_ model: AppListModel, language: Language) async throws {
    let path = DuoStateDirectory.base.appendingPathComponent("Perch.app")
    let offer = RemoteVersion(
        shortVersion: "0.5.6", version: "1123",
        downloadURL: URL(string: "https://github.com/asafofer/perch-releases/releases/download/v0.5.6/Perch-0.5.6.zip"),
        edSignature: "fixture", sourceName: "Sparkle")
    func row(_ version: String, build: String, hasTeamID: Bool) -> UpdateResult {
        let app = InstalledApp(
            name: "Perch", bundleID: "app.perch.mac", shortVersion: version, buildVersion: build,
            path: path, isMASApp: false,
            sparkleFeedURL: URL(string: "https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml"),
            sparkleEdPublicKey: "ye80gO0XS2JbmC75mZkMY9SD3XLmc1FFvyZH15In7zw=")
        var result = UpdateResult(app: app, remote: offer, status: UpdateChecker.evaluate(installed: app, remote: offer))
        result.installedLacksTeamIdentifier = !hasTeamID
        return result
    }
    let old = row("0.3.16", build: "557", hasTeamID: false)
    let signed = row("0.4.0", build: "618", hasTeamID: true)
    guard old.id == signed.id, old.hasUpdate, signed.hasUpdate,
          let raw = OneClickGateRegistry.versionWarning(for: old.app, offering: offer) else {
        throw Failure("Missing Perch signing transition")
    }
    model.supplyGuidanceNote(raw, for: old)
    defer { model.supplyGuidanceNote(nil, for: old) }
    for (copy, manual) in [(old, true), (signed, false), (old, true)] {
        model.supplyGuidanceResult(copy, digest: false)
        try require(model.canAutoInstall(copy) == !manual, "Wrong Perch action after refresh")
        if manual {
            let reason = model.manualAutomaticUpdateReason(copy)
            let terms = ["Perch", "0.4.0", "Developer ID", language == .en ? "manually" : "手动"]
            try require(terms.allSatisfy { reason.contains($0) }, "Missing localized Perch migration guidance")
            try require(model.installNote(for: copy) == reason, "Perch row and Settings disagree")
            try await checkLabel(reason, in: AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: copy))
        } else {
            try require(model.installNote(for: copy) == nil, "Stale migration note on signed Perch")
        }
    }
}

@MainActor
private func checkModel(_ model: AppListModel, language: Language) async throws {
    try await checkPerchMigration(model, language: language)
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
            for name in ["SogouInput.app", "Breeze.app", "One Switch.app", "Rambox.app", "Perch.app"] {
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
                await check("cli-window-burst") { try await checkWindowRefresh(aged: false) }
                await check("cli-window-refresh-policy") { try await checkWindowRefresh(aged: true) }
                await check("npm-window-scan") { try checkNpmWindowScan() }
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
                await check("uu-manual-app-cli") {
                    try await AppListModel(prefs: model.prefs).checkUUInstall()
                }
                await check("uu-deadline-and-ownership") { try await UUFixture.checkSelection() }
                await check("uu-diagnostic-drift") { try await UUFixture.checkDiagnostic() }
                await check("uu-pkg-handoff") { try await UUFixture.checkPackages() }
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
                await check("qianwen-build-and-signer") {
                    let refused = ["1.3.10.76", "1.3.10.100", "1.2.3", "1.2..4", "1.2.3.4a"].map { qianwen.offer(build: $0) }
                    try require(try InputMethodHandoff.checkQianwenBuild(
                        qianwen.offer(), sameVersion: qianwen.offer(build: "1.3.10.75"), refused: refused),
                        "Unexpected Qianwen signature, release or build")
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
                await check("sogou-native-handoff") {
                    try await checkNativeSogou(model, language: language)
                }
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
            await check("filter-setting-\(language.rawValue)") { try await checkFilterSetting(language) }
            await check("app-filters-\(language.rawValue)") { try await checkAppFilters(language) }
            await check("filter-layout-\(language.rawValue)") { try await checkFilterLayout() }
            await check("filter-viewport-\(language.rawValue)") { try await checkFilterViewport(language) }
            await check("filter-reuse-\(language.rawValue)") { try await checkFilterReuse(language) }
            await check("filter-source-\(language.rawValue)") { try await checkSourceFilterLayout() }
            await check("filter-failure-header-\(language.rawValue)") { try await checkPersistentFailure() }
            await check("filter-tags-\(language.rawValue)") { try await checkFilterTags() }
            await check("filter-scroll-\(language.rawValue)") { try await checkFilterScroll() }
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
    IgnoreActionProbe.showMenu = true
    defer { IgnoreActionProbe.showMenu = false }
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
private func failureTitle(_ model: AppListModel) -> String {
    String(localized: "\(model.failedCheckCount) apps could not be checked")
}

@MainActor
private func filterButton(_ title: String) async throws -> ButtonInfo {
    var match: ButtonInfo?
    try await waitFor("Missing filter action " + title) {
        match = ButtonInfo.current().buttons.first { $0.help == title || $0.label.hasPrefix(title) }
        return match != nil
    }
    guard let match else { throw Failure("Missing filter button") }
    return match
}

@MainActor
private func frame(_ element: AXUIElement) throws -> CGRect {
    var origin = CGPoint.zero, size = CGSize.zero
    func read(_ name: String) throws -> AXValue {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { throw Failure("Missing row geometry") }
        return value as! AXValue
    }
    try require(AXValueGetValue(try read(kAXPositionAttribute), .cgPoint, &origin) &&
                AXValueGetValue(try read(kAXSizeAttribute), .cgSize, &size), "Invalid row geometry")
    return CGRect(origin: origin, size: size)
}

@MainActor
private func position(_ button: ButtonInfo) throws -> CGPoint {
    try frame(button.element).origin
}

@MainActor
private func filterMenu(_ model: AppListModel) -> (NSWindow, NSView) {
    // Use a borderless window like the menu bar scene. Only the menu's
    // sizing view should fit the window to the actual content.
    let panel = NSHostingView(rootView: MenuContentView(model: model)
        .modifier(MenuBarWindowHeight()).fixedSize())
    panel.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 370, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = panel
    window.center()
    window.makeKeyAndOrderFront(nil)
    return (window, panel)
}

@MainActor
private func filterSidebar(_ model: AppListModel, menu: NSWindow) -> (NSWindow, NSView) {
    let bench = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 312, height: 370),
                         styleMask: [.titled], backing: .buffered, defer: false)
    bench.isReleasedWhenClosed = false
    bench.title = "Workbench"
    let sidebar = NSHostingView(rootView: WorkbenchWindowView(model: model))
    bench.contentView = sidebar
    bench.setFrameTopLeftPoint(NSPoint(x: menu.frame.minX - 325, y: menu.frame.maxY))
    bench.orderFront(nil)
    return (bench, sidebar)
}

@MainActor
private func filterBitmap(_ content: some View) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(content: content.environment(\.colorScheme, .light))
    renderer.scale = 2
    guard let image = renderer.cgImage else { throw Failure("No filter image") }
    return NSBitmapImageRep(cgImage: image)
}

@MainActor
private func checkMenuBackground(_ panel: some View, name: String) throws {
    // Sample the blank leading edge of the footer over a blue version link.
    func bleed(_ content: some View) throws -> CGFloat {
        func sample(_ background: Color) throws -> CGFloat {
            let image = try filterBitmap(content.background(background))
            guard let color = image.colorAt(x: 6, y: image.pixelsHigh - 24)?.usingColorSpace(.sRGB) else {
                throw Failure("Missing \(name) background")
            }
            return color.blueComponent
        }
        return try abs(sample(.blue) - sample(.black))
    }
    try require(try bleed(panel) < 0.4, "Underlying links visible through \(name)")
    try require(try bleed(panel.environment(\._accessibilityReduceTransparency, true)) < 0.01,
                "Reduced transparency left \(name) translucent")
    try require(try bleed(panel.environment(\._colorSchemeContrast, .increased)) < 0.01,
                "Increased contrast left \(name) translucent")
}

@MainActor
private func checkPickerBackground(_ prefs: Preferences, rows: [UpdateResult]) throws {
    // ImageRenderer runs onAppear without dismissing a real picker. Never
    // register those offscreen presentations on the interactive test model.
    let model = AppListModel(prefs: prefs)
    model.supplyFilterRows(rows, refreshing: false)
    let picker = AppFilterButton(model: model, candidates: model.results, presented: .constant(false))
    try checkMenuBackground(picker.optionsForTest, name: "filter picker")
}

@MainActor
private func checkFailureHeader(_ model: AppListModel, count: Int) throws {
    // Compare just the orange ink, independent of the title, dynamic time and other actions.
    func ink(_ image: NSBitmapImageRep, statusLine: Bool = false) throws -> [Set<Int>] {
        var columns = [Set<Int>]()
        // The title and window controls occupy the upper half of the header.
        let firstRow = statusLine ? image.pixelsHigh / 2 : 0
        for x in 0..<image.pixelsWide {
            var ys = Set<Int>()
            for y in firstRow..<image.pixelsHigh {
                if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   c.alphaComponent > 0.35, c.redComponent > 0.8, c.greenComponent > 0.3,
                   c.greenComponent < 0.8, c.blueComponent < 0.25 { ys.insert(y) }
            }
            columns.append(ys)
        }
        guard let start = columns.firstIndex(where: { !$0.isEmpty }),
              let end = columns.lastIndex(where: { !$0.isEmpty }),
              let top = columns.compactMap({ $0.min() }).min() else { throw Failure("Missing warning ink") }
        return columns[start...end].map { Set($0.map { $0 - top }) }
    }
    let header = try ink(filterBitmap(MenuContentView(model: model).headerForTest.frame(width: 370)), statusLine: true)
    let expected = try ink(filterBitmap(HStack(spacing: 3) {
        Image(systemName: "exclamationmark.triangle.fill")
        Text(count.formatted()).monospacedDigit()
    }.font(.system(size: 11.5)).foregroundStyle(.orange).padding(4)))
    try require(abs(header.count - expected.count) <= 2, "Wrong warning width")
    // Fractional glyph origins can shift the rasterized edge by a pixel.
    let missed = expected.enumerated().reduce(0) { total, column in
        total + column.element.filter { y in
            !(column.offset-1...column.offset+1).contains { x in
                header.indices.contains(x) && (y-1...y+1).contains { header[x].contains($0) }
            }
        }.count
    }
    try require(missed < 6, "Incorrect warning or count: \(missed) missing pixels")
}

@MainActor
private func checkFailureRetry(_ model: AppListModel, rows: [UpdateResult]) async throws {
    let failed = [UpdateResult(app: rows[2].app, remote: nil, status: .error("No connection")),
                  UpdateResult(app: rows[3].app, remote: nil, status: .error("Timeout"))]
    model.supplyFilterRows(Array(rows.prefix(2)) + failed, refreshing: false)
    model.appFilters = [.status(.managed)]
    try checkFailureHeader(model, count: 2)
    try await filterButton(failureTitle(model)).press()
    let retry = try await filterButton(String(localized: "Retry"))
    var details = [String]()
    var spinner: AXUIElement?
    func collect(_ node: AXUIElement) {
        func read(_ key: String) -> AnyObject? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success ? value : nil
        }
        let role = read(kAXRoleAttribute) as? String
        if role == kAXBusyIndicatorRole || role == kAXProgressIndicatorRole { spinner = node }
        if let text = read(kAXValueAttribute) as? String,
           ["Fixture2", "Fixture3", "No connection", "Timeout"].contains(text) { details.append(text) }
        for child in read(kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child) }
    }
    collect(retry.container)
    try require(details == ["Fixture2", "No connection", "Fixture3", "Timeout"],
                "Failure details lost the app/error pairing: \(details)")
    let panel = MenuContentView(model: model).failureDetailsForTest
    try checkMenuBackground(panel, name: "failure details")

    let reveal = String(localized: "Show these apps in the list")
    let original = try frame(retry.container)
    let buttonFrame = try frame(retry.element)
    let link = try position(await filterButton(reveal))
    FilterScrollProbe.retried = []
    FilterScrollProbe.holdRetry = true
    defer {
        FilterScrollProbe.holdRetry = false
        FilterScrollProbe.resumeRetry?.resume()
        FilterScrollProbe.resumeRetry = nil
        FilterScrollProbe.retried = nil
    }
    try retry.press()
    try await waitFor("Retry did not target just the two failures or remained actionable") {
        FilterScrollProbe.retried == failed.map(\.id) && FilterScrollProbe.resumeRetry != nil &&
            !ButtonInfo.current().buttons.contains { $0.label == retry.label }
    }
    let busy = try await filterButton(reveal)
    collect(busy.container)
    guard let spinner else { throw Failure("Retry did not show progress") }
    let center = try frame(spinner)
    try require(abs(center.midX - buttonFrame.midX) <= 1 && abs(center.midY - buttonFrame.midY) <= 1,
                "Progress moved away from the Retry button center")
    try require(try frame(busy.container) == original && position(busy) == link,
                "Failure panel or reveal link moved during retry")
    FilterScrollProbe.resumeRetry?.resume()
    FilterScrollProbe.resumeRetry = nil
    let restored = try await filterButton(retry.label)
    try require(try frame(restored.container) == original && frame(restored.element) == buttonFrame && restored.enabled,
                "Retry layout changed after completion")
    try await filterButton(reveal).press()
    try await waitFor("Failure details stayed open after retry") {
        model.appFilters == [.status(.failed)] &&
        !ButtonInfo.current().buttons.contains { $0.label == String(localized: "Show these apps in the list") }
    }
}

@MainActor
private func checkFilterLayout() async throws {
    let domain = "com.duoupdater.acceptance.filter-layout." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No layout defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    let rows = (0..<16).map { index in
        let name = "Fixture\(index)"
        let app = InstalledApp(name: name, bundleID: "example." + name, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: nil, status: index < 2 ? .appStoreManaged : .upToDate)
    }
    model.supplyFilterRows(rows, refreshing: true)
    let failure = UpdateResult(app: rows[0].app, remote: nil, status: .error("Offline"))
    for workbench in [false, true] {
        func height() -> CGFloat {
            NSHostingView(rootView: FilterControls(model: model, workbench: workbench)
                .frame(width: 320)).fittingSize.height
        }
        let idle = height()
        model.appFilters = [.status(.managed)]
        try require(height() == idle + 28, "Empty controls reserved a filter row")
        model.appFilters.removeAll()
        model.supplyFilterRows([failure], refreshing: true)
        try require(height() == idle, "Refreshing left a hidden failure shortcut")
        if workbench {
            model.supplyFilterRows([failure], refreshing: false)
            try require(height() == idle + 28, "Missing failure shortcut after refresh")
        }
        model.supplyFilterRows(rows, refreshing: true)
        try require(height() == idle, "Cleared filters left a gap")
    }

    let unfiltered = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    model.appFilters = [.status(.managed)]
    let (window, panel) = filterMenu(model)
    defer {
        FilterScrollProbe.reveal = nil
        window.close()
    }
    let short = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try await waitFor("Menu did not fit the first two rows") { window.frame.height == short }
    let top = window.frame.maxY
    func fits(_ height: CGFloat) -> Bool {
        window.frame.height == height && window.frame.maxY == top
    }
    model.appFilters.insert(.status(.current))
    // Compare a first, independent layout to the live window. The long
    // viewport is 380 pt, the two rows 44 pt each with one separator.
    let tall = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try require((290...292).contains(tall - short), "First layout used the wrong list height")
    try await waitFor("Long results stayed clipped") { fits(tall) }
    // Eight plain rows just fit. A bundle-only match adds another line
    // to each of the same rows and must scroll at the normal cap.
    model.supplyFilterRows(Array(rows.prefix(8)), refreshing: true)
    let eight = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try require((20...26).contains(tall - eight), "Eight plain rows used a fixed viewport")
    try await waitFor("Eight rows kept the long viewport") { fits(eight) }
    model.appSearchText = "example."
    try await waitFor("Multiline matches exceeded the scroll cap") { fits(tall) }
    model.appSearchText = ""
    try await waitFor("Clearing the query left the list too tall") { fits(eight) }
    for refreshing in [true, false] {
        model.supplyFilterRows(rows, refreshing: refreshing)
        model.appFilters.remove(.status(.current))
        try await waitFor("Two matches kept the old height") { fits(short) }
        model.appFilters.insert(.status(.current))
        try await waitFor("Expanded results stayed clipped") { fits(tall) }
    }

    // Keep a real AX target through the end of a refresh. A failure
    // banner above the button used to move the entire open picker.
    model.supplyFilterRows(rows, refreshing: true)
    try await filterButton(String(localized: "Filter apps")).press()
    _ = try await filterButton(String(localized: "Done"))
    let title = AppFacet.Status.current.title
    var target: ButtonInfo?
    try await waitFor("Missing current-app choice") {
        target = ButtonInfo.current().buttons.first { $0.help == title }
        return target != nil
    }
    guard let target else { throw Failure("Missing current-app choice") }
    try await Task.sleep(for: .milliseconds(250))
    let original = try position(target)
    // Do not yield to the next layout pass between these clicks. The window
    // must already fit each selection when the action returns.
    for height in [short, tall, short, tall] {
        try target.press()
        try require(fits(height), "Successive filter clicks shared a window resize")
    }
    try target.press()
    try await waitFor("Short selection left the menu tall") {
        model.appFilters == [.status(.managed)] && fits(short)
    }
    guard let managed = ButtonInfo.current().buttons.first(where: { $0.help == AppFacet.Status.managed.title })
    else { throw Failure("Missing managed-app choice") }
    try managed.press()
    try await waitFor("Last deselection kept the filter strip until dismissal") {
        model.appFilters.isEmpty && fits(unfiltered)
    }
    try managed.press()
    try await waitFor("First selection did not fit immediately") {
        model.appFilters == [.status(.managed)] && fits(short)
    }
    // Visit all four combinations. Two different results fill the same
    // viewport, then removing the last chip also reclaims the strip.
    try target.press()
    try require(fits(tall) && model.appFilters.count == 2, "Two choices did not expand the list")
    try managed.press()
    try require(fits(tall) && model.appFilters == [.status(.current)], "A full list lost its height")
    try target.press()
    try require(fits(unfiltered) && model.appFilters.isEmpty, "Clearing the choices left a gap")
    try managed.press()
    try require(fits(short) && model.appFilters == [.status(.managed)], "Returning to two rows kept stale height")
    try await filterButton(String(localized: "Reset")).press()
    try require(model.appFilters.isEmpty && fits(unfiltered), "Resetting the group left the old height")
    try managed.press()
    try require(fits(short), "Reapplying managed left the old height")
    // The strip and the picker both have a Clear button. Exercise the one
    // in the same window or popover as Done, then the strip after dismissal.
    let done = try await filterButton(String(localized: "Done"))
    let clears = ButtonInfo.current().buttons.filter { $0.label == String(localized: "Clear") }
    let pickerClears = clears.filter { CFEqual($0.container, done.container) }
    guard clears.count == 2, pickerClears.count == 1, let clear = pickerClears.first else {
        throw Failure("Could not distinguish the picker's Clear button from the strip")
    }
    try clear.press()
    try require(model.appFilters.isEmpty && fits(unfiltered), "Clearing in the picker left the old height")
    try managed.press()
    try require(fits(short), "Reapplying managed after Clear left the old height")
    var updated = rows
    updated[2] = UpdateResult(app: rows[2].app, remote: nil, status: .error("Offline"))
    model.supplyFilterRows(updated, refreshing: false)
    try await waitFor("Failure count did not update") {
        ButtonInfo.current().buttons.contains {
            $0.help == AppFacet.Status.failed.title && $0.label.contains("1")
        }
    }
    let withFailure = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try require(abs(withFailure - short) < 0.5, "The failure status moved the app list")
    func showsFailureStatus() -> Bool {
        ButtonInfo.current().buttons.contains {
            $0.label == failureTitle(model) && $0.help.contains(failureTitle(model)) && $0.help.contains("Fixture2")
        }
    }
    try await waitFor("Missing failure status during selection") { fits(withFailure) && showsFailureStatus() }
    try require(try position(target) == original, "The failure status moved the picker")
    let appNames = Set(rows.map(\.app.name))
    func appButtons() -> [String] {
        ButtonInfo.current().buttons.map(\.label).filter(appNames.contains)
    }
    try target.press()
    try await waitFor("Refresh left stale matches") {
        guard model.appFilters.contains(.status(.current)), fits(tall) else { return false }
        let names = appButtons()
        return names.contains("Fixture3") && !names.contains("Fixture2") &&
            names.count { $0 == "Fixture0" } == 1
    }
    try target.press()
    try await waitFor("Hidden apps still exposed actions") {
        model.appFilters == [.status(.managed)] && fits(withFailure) &&
            appButtons().sorted() == ["Fixture0", "Fixture1"]
    }
    let staleSummary = failureTitle(model)
    model.supplyFilterRows(updated, refreshing: true)
    try await waitFor("Starting a refresh reserved the previous failure status") {
        fits(short) && !ButtonInfo.current().buttons.contains { $0.label == staleSummary }
    }
    try require(try position(target) == original, "Restarting a refresh moved the picker")
    model.supplyFilterRows(updated, refreshing: false)
    try await waitFor("Missing failure status after recheck") { fits(withFailure) && showsFailureStatus() }
    try await filterButton(String(localized: "Done")).press()
    try await waitFor("Filter dismissal changed the menu height") { fits(withFailure) && showsFailureStatus() }
    try checkFailureHeader(model, count: 1)
    try await filterButton(failureTitle(model)).press()
    try await waitFor("Missing error details or retry action") {
        let screen = ButtonInfo.current()
        return screen.labels.contains("Offline") && screen.buttons.contains { $0.label == String(localized: "Retry") }
    }
    try require(model.appFilters == [.status(.managed)] && fits(withFailure), "Opening details changed the selection or menu height")
    try await filterButton(String(localized: "Show these apps in the list")).press()
    try await waitFor("Failure status did not reveal the refreshed row") {
        model.appFilters == [.status(.failed)] && appButtons() == ["Fixture2"]
    }
    try await waitFor("Failure details did not dismiss") {
        !ButtonInfo.current().buttons.contains { $0.label == String(localized: "Show these apps in the list") }
    }
    let oneFailure = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try await waitFor("Menu did not fit the failed row") { fits(oneFailure) }
    model.supplyFilterRows(rows, refreshing: true)
    model.appFilters = [.status(.managed), .status(.current)]
    try await waitFor("Restoring the full list left the wrong height") { fits(tall) }
    try await filterButton(AppFacet.Status.current.title).press()
    try require(fits(short) && model.appFilters == [.status(.managed)], "Removing a chip kept the tall list")
    try await filterButton(String(localized: "Clear")).press()
    try require(fits(unfiltered) && model.appFilters.isEmpty, "Clearing the strip kept its height")

    try await checkFilteredScroll(model, rows: rows, panel: panel)
    try await checkFilteredSidebar(model, rows: rows, menu: window)
    window.makeKeyAndOrderFront(nil)
    try await checkFailureRetry(model, rows: rows)
    try checkPickerBackground(model.prefs, rows: rows)

    // Keep the failed-check selection from Retry while the inventory changes.
    model.cliTools.supplyToolGroup()
    try await waitFor("Missing failed rows before opening tools") {
        appButtons().sorted() == ["Fixture2", "Fixture3"]
    }
    try await filterButton(String(localized: "Show groups")).press()
    try await waitFor("Tools did not replace the filtered apps") {
        appButtons().isEmpty && ButtonInfo.current().buttons.contains { $0.help == String(localized: "Hide groups") }
    }
    model.supplyFilterRows(updated, refreshing: true)
    try await filterButton(String(localized: "Hide groups")).press()
    model.supplyFilterRows(updated, refreshing: false)
    try await waitFor("Returning from tools lost the filter or showed stale rows") {
        model.appFilters == [.status(.failed)] && appButtons() == ["Fixture2"] &&
            ButtonInfo.current().buttons.contains { $0.help == String(localized: "Show groups") }
    }
}

@MainActor
private func scrolls(_ view: NSView) -> [NSScrollView] {
    if let scroll = view as? NSScrollView { return [scroll] }
    return view.subviews.flatMap { scrolls($0) }
}

@MainActor
private func postTagClick(at point: NSPoint, in window: NSWindow) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        else { throw Failure("Could not create tag click") }
        NSApp.postEvent(event, atStart: false)
    }
}

/// Drive the menu from the short pending list into a long filter and past
/// the first viewport. Check the live buttons rather than the scroll extent.
@MainActor
private func checkFilterViewport(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.filter-viewport." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No viewport defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    model.prefs.appGrouping = .source
    let rows = (0..<120).map { i in
        let name = "Viewport\(i)"
        let app = InstalledApp(name: name, bundleID: "example." + name, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil, runtime: .native)
        return UpdateResult(app: app, remote: nil, status: i == 0 ? .appStoreManaged : .upToDate)
    }
    model.supplyFilterRows(rows, refreshing: true, answered: true)
    let (menu, panel) = filterMenu(model)
    defer { menu.close() }
    let picker = try await filterButton(String(localized: "Filter apps"))
    let (bench, _) = filterSidebar(model, menu: menu)
    defer { bench.close() }
    menu.makeKeyAndOrderFront(nil)
    try picker.press()
    let done = try await filterButton(String(localized: "Done"))
    let current = try await filterButton(AppFacet.Status.current.title)
    func currentSelected() -> Bool {
        var selected: CFTypeRef?
        return AXUIElementCopyAttributeValue(current.element, kAXSelectedAttribute as CFString, &selected) == .success
            && selected as? Bool == true
    }
    func names() -> Set<String> {
        Set(ButtonInfo.current(in: menu).buttons.map(\.label).filter { $0.hasPrefix("Viewport") })
    }
    func longList() -> NSScrollView? {
        scrolls(panel).first { $0.frame.height > 300 && ($0.documentView?.frame.height ?? 0) > 4000 }
    }
    // AX may already reflect the click. Let AppKit finish this turn and
    // flush the layout driven by the shared selection before checking again.
    func settleMenu() async throws {
        let endOfTurn = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max
        ) { _, _ in }
        CFRunLoopAddObserver(CFRunLoopGetMain(), endOfTurn, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), endOfTurn, .commonModes) }
        try await waitFor("Menu did not complete its layout turn") { !CFRunLoopObserverIsValid(endOfTurn) }
        panel.layoutSubtreeIfNeeded()
        menu.displayIfNeeded()
        CATransaction.flush()
    }
    let footer = language == .en ? "119 of 120 apps" : "119 / 120 个 App"
    try await waitFor("Missing the unfiltered workbench or the initial picker") {
        ButtonInfo.current(in: bench).labels.contains("Viewport0") && !currentSelected()
            && !ButtonInfo.current().labels.contains(footer)
    }
    // An AX press holds the lock needed to read the tag inside its action.
    // Keep the popover window local to the click so it can close afterwards.
    func clickCurrent() throws {
        let target = try frame(current.element)
        guard let screen = NSScreen.screens.first else { throw Failure("Missing main screen") }
        let point = NSPoint(x: target.midX, y: screen.frame.maxY - target.midY)
        guard let popover = NSApp.windows.first(where: {
            $0.isVisible && $0 !== menu && $0 !== bench && $0.frame.contains(point)
        }) else { throw Failure("Missing picker window") }
        try postTagClick(at: popover.convertPoint(fromScreen: point), in: popover)
    }
    var click: (Set<String>, NSRect)?
    var earlyFeedback = false
    FilterScrollProbe.builtRows = []
    FilterScrollProbe.pickerDidFlush = {
        earlyFeedback = model.appFilters.isEmpty && FilterScrollProbe.builtRows?.isEmpty == true
            && currentSelected() && ButtonInfo.current().labels.contains(footer)
    }
    // Save the first pass inside the action, before any later layout turn.
    FilterScrollProbe.didSelect = {
        click = (FilterScrollProbe.builtRows ?? [], menu.frame)
    }
    defer {
        FilterScrollProbe.pickerDidFlush = nil
        FilterScrollProbe.didSelect = nil
        FilterScrollProbe.builtRows = nil
    }
    try clickCurrent()
    try await waitFor("Missing menu selection") { click != nil }
    guard let (firstPass, firstFrame) = click else { throw Failure("Missing menu click") }
    FilterScrollProbe.pickerDidFlush = nil
    FilterScrollProbe.didSelect = nil
    try require(earlyFeedback, "The selected tag and count did not precede list and sidebar work")
    try await settleMenu()
    try await waitFor("Missing first screen of matches") {
        let sidebar = ButtonInfo.current(in: bench).labels
        return sidebar.contains("Viewport1") && !sidebar.contains("Viewport0")
            && longList() != nil && names().isSuperset(of: (1...8).map { "Viewport\($0)" })
    }
    guard let list = longList(), let document = list.documentView else { throw Failure("Missing long list") }
    try require(menu.frame == firstFrame, "Selecting a long list resized the menu twice")
    // Check the snapshot from the click itself. Waiting for the AX buttons
    // alone would also pass if the first frame contained only the first row.
    let visibleCount = Int(ceil(list.contentView.bounds.height / AppRow.plainRowHeight))
    let matches = rows.dropFirst()
    try require(firstPass.isSuperset(of: matches.prefix(visibleCount).map(\.id)),
                "The click did not build the entire first screen")
    let allowed = Set(matches.prefix(visibleCount + 1).map(\.id))
    try require(firstPass.isSubset(of: allowed),
                "The click built rows outside the first screen (\(firstPass.count) for \(allowed.count))")
    try require(FilterScrollProbe.builtRows?.isSubset(of: allowed) == true,
                "The menu prefetched a second screen before scrolling")
    let y = document.frame.height - list.contentView.bounds.height
    list.contentView.scroll(to: NSPoint(x: 0, y: y))
    list.reflectScrolledClipView(list.contentView)
    try await waitFor("Scrolling left the last match outside the viewport") {
        guard let last = ButtonInfo.current(in: menu).buttons.first(where: { $0.label == "Viewport119" }),
              last.enabled, let target = try? frame(last.element), !target.isEmpty,
              let screen = NSScreen.screens.first, list.window === menu else { return false }
        let clip = list.contentView
        let visible = menu.convertToScreen(clip.convert(clip.visibleRect, to: nil))
        // AX uses a top-left screen origin. AppKit uses a bottom-left origin.
        return CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY,
                      width: visible.width, height: visible.height).contains(target)
    }
    model.supplyFilterRows([rows[0], rows[22], rows[43]], refreshing: false, answered: true)
    try await waitFor("Refresh left a stale row at the old offset") { names() == ["Viewport22", "Viewport43"] }
    try current.press()
    try await waitFor("Last deselection did not restore pending results") { names().isEmpty && model.appFilters.isEmpty }
    try current.press()
    try await waitFor("Reopening exposed the old matches") { names() == ["Viewport22", "Viewport43"] }
    try done.press()
    try await waitFor("Done left the menu picker open") { model.openAppFilterPickers.isEmpty }
    try await waitFor("Dismissal lost the refreshed rows") { names() == ["Viewport22", "Viewport43"] }
    guard let refreshed = ButtonInfo.current(in: menu).buttons.first(where: { $0.label == "Viewport22" })
    else { throw Failure("Missing refreshed menu action") }
    try refreshed.press()
    try require(model.requestedWorkbenchAppID == rows[22].id, "Refreshed name opened the wrong app")

    // When a refresh empties the list, the last tag alone keeps search
    // visible. Clearing it must fit both the strip and search in one click.
    func searchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for child in view.subviews {
            if let field = searchField(in: child) { return field }
        }
        return nil
    }
    model.supplyFilterRows([], refreshing: false, answered: true)
    try await waitFor("Expected an empty list with a live search field") {
        guard let field = searchField(in: panel) else { return false }
        return names().isEmpty && field.window === menu && !field.isHiddenOrHasHiddenAncestor
            && !field.visibleRect.isEmpty && field.placeholderString == String(localized: "Search apps")
    }
    guard let clear = ButtonInfo.current(in: menu).buttons.first(where: { $0.label == String(localized: "Clear") })
    else { throw Failure("Missing Clear in the empty menu") }
    let withSearch = menu.frame
    try clear.press()
    let fitted = menu.frame
    let emptyHeight = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try require(model.appFilters.isEmpty && fitted.maxY == withSearch.maxY && fitted.height == emptyHeight,
                "Clearing the last tag did not fit the empty menu in the click")
    try await settleMenu()
    try await waitFor("Clearing the last tag kept empty search controls") {
        searchField(in: panel) == nil && !ButtonInfo.current(in: menu).buttons.contains {
            $0.help == String(localized: "Filter apps") || $0.label == String(localized: "Filter apps")
        }
    }
    try require(menu.frame == fitted, "Clearing the last tag resized the empty menu twice")
}

/// Exercise the same eight selections first with zero-count choices and
/// then with distinct results. The menu and sidebar must keep their live
/// viewport during the sweep, and reveal the top match after a scrolled refresh.
@MainActor
private func checkFilterReuse(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.filter-reuse." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No filter defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    func row(_ index: Int, _ status: UpdateStatus = .upToDate, github: Bool = false, tauri: Bool = false) -> UpdateResult {
        let name = "Reuse\(index)"
        let app = InstalledApp(name: name, bundleID: "example." + name, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil, runtime: tauri ? .tauri : .electron)
        let remote = RemoteVersion(shortVersion: "1", version: nil, downloadURL: nil,
                                   sourceName: github ? "GitHub" : "Sparkle")
        return UpdateResult(app: app, remote: remote, status: status)
    }
    var rows = (0..<24).map { row($0) } + [row(24, .unknown, github: true, tauri: true)]
    model.supplyFilterRows(rows, refreshing: true, answered: true)
    var expected: Set<AppFacet> = [.status(.current), .source(.sparkle), .runtime(.electron)]
    model.appFilters = expected
    let (menu, panel) = filterMenu(model)
    defer { menu.close() }
    let picker = try await filterButton(String(localized: "Filter apps"))
    let (bench, sidebar) = filterSidebar(model, menu: menu)
    defer { bench.close() }
    menu.makeKeyAndOrderFront(nil)
    try picker.press()
    let done = try await filterButton(String(localized: "Done"))
    func results(_ root: NSView) -> [NSScrollView] {
        scrolls(root).filter { $0.frame.height > 100 && ($0.documentView?.frame.height ?? 0) > 500 }
    }
    func shows(_ first: String, count: Int, extras: Set<String>? = nil) -> Bool {
        let footer = language == .en ? "\(count) of 25 apps" : "\(count) / 25 个 App"
        let menuNames = Set(ButtonInfo.current(in: menu).buttons.map(\.label))
        let sidebarNames = ButtonInfo.current(in: bench).labels
        let variable = ["Reuse1", "Reuse2", "Reuse3"]
        if let extras, menuNames.intersection(variable) != extras || sidebarNames.intersection(variable) != extras {
            return false
        }
        return menuNames.contains(first) && sidebarNames.contains(first)
            && ButtonInfo.current().labels.contains(footer)
    }
    try await waitFor("Missing live results in both windows") {
        results(panel).count == 1 && results(sidebar).count == 1 && shows("Reuse0", count: 24)
    }
    var list = results(panel)[0], sidebarList = results(sidebar)[0]
    let original = menu.frame
    let buttons = ButtonInfo.current().buttons.filter { CFEqual($0.container, done.container) }
    let available = AppFacet.status(.available), github = AppFacet.source(.gitHub), tauri = AppFacet.runtime(.tauri)
    let choices = [available, github, available, tauri, available, github, available, tauri]
    func toggle(_ item: AppFacet, distinct: Bool, viewportReady: () -> Bool = { true }) async throws {
        guard let target = buttons.first(where: { $0.help == item.title }) else { throw Failure("Missing filter choice") }
        expected.formSymmetricDifference([item])
        let extras = Set([available, github, tauri].enumerated().compactMap { offset, choice in
            expected.contains(choice) ? "Reuse\(offset + 1)" : nil
        })
        try target.press()
        try require(model.appFilters == expected && menu.frame == original, "Missed selection or changed a full viewport")
        // The accessibility labels can update before AppKit attaches the
        // returning scroll view. Observe both for the same selection.
        try await waitFor("Missing the current filter results or their viewport") {
            shows("Reuse0", count: distinct ? 21 + extras.count : 24, extras: distinct ? extras : nil)
                && viewportReady()
        }
    }
    for item in choices {
        try await toggle(item, distinct: false)
        try require(results(panel) == [list] && results(sidebar) == [sidebarList],
                    "An unchanged result replaced or multiplied its scroll views")
    }

    // Each extra choice now contributes one different row. A rotating
    // cache of full pages would still replace the viewport on every click.
    rows[1] = row(1, .updateAvailable(latest: "2"))
    rows[2] = row(2, github: true)
    rows[3] = row(3, tauri: true)
    model.supplyFilterRows(rows, refreshing: true, answered: true)
    try await waitFor("Missing distinct filter choices") { shows("Reuse0", count: 21) }
    for item in choices {
        try await toggle(item, distinct: true)
    }
    try await waitFor("Old results remained mounted during a sweep") {
        results(panel).count == 1 && results(sidebar).count == 1
    }
    list = results(panel)[0]
    sidebarList = results(sidebar)[0]
    for item in choices {
        try await toggle(item, distinct: true)
        try require(results(panel) == [list] && results(sidebar) == [sidebarList],
                    "New combinations continually replaced a live viewport")
    }
    // Going back one choice, then forward, should leave both layouts
    // available. The next sweep should retire the saved one again.
    try await toggle(tauri, distinct: true) {
        results(panel).contains { $0 !== list } && results(sidebar).contains { $0 !== sidebarList }
    }
    guard let previous = results(panel).first(where: { $0 !== list }),
          let previousSidebar = results(sidebar).first(where: { $0 !== sidebarList }) else {
        throw Failure("Revisiting a recent combination did not keep a separate viewport")
    }
    for (menuList, benchList) in [(list, sidebarList), (previous, previousSidebar), (list, sidebarList)] {
        try await toggle(tauri, distinct: true) {
            results(panel).contains(menuList) && results(sidebar).contains(benchList)
        }
    }
    for item in choices {
        try await toggle(item, distinct: true)
    }
    try await waitFor("Repeated combinations kept an obsolete layout") {
        results(panel) == [list] && results(sidebar) == [sidebarList]
    }
    for view in [list, sidebarList] {
        view.contentView.scroll(to: NSPoint(x: 0, y: 260))
        view.reflectScrolledClipView(view.contentView)
    }
    try await waitFor("Filter results did not move") { [list, sidebarList].allSatisfy { $0.documentVisibleRect.minY > 150 } }
    rows[0] = UpdateResult(app: rows[0].app, remote: nil, status: .error("Offline"))
    model.supplyFilterRows(rows, refreshing: false, answered: true)
    try await waitFor("Scrolled lists did not reveal the first refreshed match") {
        shows("Reuse4", count: 20, extras: []) && [panel, sidebar].allSatisfy { root in
            results(root).count == 1 && results(root).first?.documentVisibleRect.minY == 0
        }
    }
    try done.press()
    try await waitFor("Dismissal changed the selection") { model.openAppFilterPickers.isEmpty && model.appFilters == expected }
}

@MainActor
private func checkFilteredScroll(_ model: AppListModel, rows: [UpdateResult], panel: NSView) async throws {
    let failures = rows.dropFirst(2).map { UpdateResult(app: $0.app, remote: nil, status: .error("Offline")) }
    model.supplyFilterRows(Array(rows.prefix(2)) + failures, refreshing: false)
    model.appFilters = [.status(.managed)]
    try await waitFor("Missing the initial managed page") {
        ButtonInfo.current().buttons.contains { $0.label == "Fixture0" }
    }
    try await filterButton(String(localized: "Filter apps")).press()
    try await waitFor("Picker did not open on the short list") { model.openAppFilterPickers.count == 1 }
    _ = try await filterButton(String(localized: "Done"))
    // Keep a second page mounted while the visible one scrolls away from
    // the first failed app. Only this page may consume the scroll request.
    model.appFilters = [.status(.failed)]
    func longList() -> NSScrollView? {
        scrolls(panel).first { $0.frame.height > 300 && ($0.documentView?.frame.height ?? 0) > 500 }
    }
    try await waitFor("Missing the long list of failed checks") { longList() != nil }
    let summary = failureTitle(model)
    let status = try await filterButton(summary)
    try require(status.label == summary && status.help.contains(summary), "Missing multiple-failure count or hint")
    guard let list = longList() else { throw Failure("Missing failed checks") }
    list.contentView.scroll(to: NSPoint(x: 0, y: 240))
    list.reflectScrolledClipView(list.contentView)
    try await waitFor("Failed checks did not scroll") { list.documentVisibleRect.minY > 160 }
    FilterScrollProbe.requests = []
    // The status popover and its button were exercised above. Invoke
    // the same action here without replacing the open filter popover:
    // dismissing that picker would unmount the page under test.
    guard let reveal = FilterScrollProbe.reveal else { throw Failure("Missing menu action") }
    reveal()
    try await waitFor("Details did not scroll back to the first failed app") {
        list.documentVisibleRect.minY < 0.5 && longList() === list &&
            ButtonInfo.current().buttons.contains { $0.label == "Fixture2" }
    }
    try require(model.openAppFilterPickers.count == 1 && FilterScrollProbe.requests == [rows[2].id],
                "A hidden results page consumed the scroll request")
    try await filterButton(String(localized: "Done")).press()
    try await waitFor("Picker stayed open after scrolling") { model.openAppFilterPickers.isEmpty }
}

@MainActor
private func checkFilteredActions(_ model: AppListModel, rows: [UpdateResult], picker: ButtonInfo,
                                  sidebar: NSWindow) async throws {
    // Replace the offer at the same path while its filter isn't visible.
    func offer(_ source: String) -> UpdateResult {
        let remote = RemoteVersion(shortVersion: "2", version: nil, downloadURL: nil, sourceName: source)
        return UpdateResult(app: rows[2].app, remote: remote, status: .updateAvailable(latest: "2"))
    }
    func buttons() -> Set<String> { Set(ButtonInfo.current().buttons.map(\.label)) }
    func sidebarShows(_ name: String) -> Bool {
        ButtonInfo.current(in: sidebar).labels.filter { $0.hasPrefix("Fixture") } == [name]
    }
    model.appFilters = [.status(.available)]
    model.supplyFilterRows([rows[0], offer("Toolbox")], refreshing: true)
    try await waitFor("Missing original update route") { buttons().contains("Toolbox") && sidebarShows("Fixture2") }
    try picker.press()
    _ = try await filterButton(String(localized: "Done"))
    model.appFilters = [.status(.managed)]
    try await waitFor("The previous offer stayed visible") {
        let shown = buttons()
        return shown.contains("Fixture0") && !shown.contains("Toolbox") && sidebarShows("Fixture0")
    }
    model.supplyFilterRows([rows[1], offer("TestFlight")], refreshing: false)
    try await waitFor("Refresh did not reach both lists") { buttons().contains("Fixture1") && sidebarShows("Fixture1") }
    model.appFilters = [.status(.available)]
    try await waitFor("The refreshed app retained its old update action") {
        let shown = buttons()
        return shown.contains("Fixture2") && shown.contains("TestFlight") && !shown.contains("Toolbox")
            && sidebarShows("Fixture2")
    }
    // The brief success state changes independently of the result. Check
    // both transitions without supplying the list a second time.
    let updated = String(localized: "Updated")
    model.supplyUpdatedMarks([rows[2].id])
    try await waitFor("Update confirmation left the previous action enabled") {
        ButtonInfo.current().labels.contains(updated) && !buttons().contains("TestFlight")
    }
    model.supplyUpdatedMarks([])
    try await waitFor("The latest action did not return after confirmation") {
        !ButtonInfo.current().labels.contains(updated) && buttons().contains("TestFlight")
    }
    try await filterButton(String(localized: "Done")).press()
    try await waitFor("Dismissed picker stayed registered") { model.openAppFilterPickers.isEmpty }
}

@MainActor
private func checkFilteredSidebar(_ model: AppListModel, rows: [UpdateResult], menu: NSWindow) async throws {
    model.supplyFilterRows(rows, refreshing: true)
    model.appFilters = [.status(.current)]
    let picker = try await filterButton(String(localized: "Filter apps"))
    let (bench, sidebar) = filterSidebar(model, menu: menu)
    defer { bench.close() }
    menu.makeKeyAndOrderFront(nil)
    try await checkFilteredActions(model, rows: rows, picker: picker, sidebar: bench)
    model.supplyFilterRows(rows, refreshing: true)
    model.appFilters = [.status(.current)]
    func lists() -> [NSScrollView] { scrolls(sidebar).filter { $0.frame.height > 100 } }
    func names() -> Set<String> { ButtonInfo.current(in: bench).labels.filter { $0.hasPrefix("Fixture") } }
    try await waitFor("Missing current apps in workbench") {
        names().contains("Fixture2") && lists().contains { ($0.documentView?.frame.height ?? 0) > 500 }
    }
    guard let scroll = lists().first else { throw Failure("Missing workbench list") }
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 320))
    scroll.reflectScrolledClipView(scroll.contentView)
    try await waitFor("Workbench list did not scroll") { scroll.documentVisibleRect.minY > 200 }
    menu.makeKeyAndOrderFront(nil)
    try picker.press()
    _ = try await filterButton(String(localized: "Done"))
    func choice(_ status: AppFacet.Status) throws -> ButtonInfo {
        guard let button = ButtonInfo.current().buttons.first(where: { $0.help == status.title })
        else { throw Failure("Missing status while both windows are open") }
        return button
    }
    let managed = try choice(.managed)
    let current = try choice(.current)
    try managed.press()
    try current.press()
    try await waitFor("Workbench exposed a hidden selection") {
        model.openAppFilterPickers.count == 1 && names() == ["Fixture0", "Fixture1"]
    }
    var changed = rows
    changed[0] = UpdateResult(app: rows[0].app, remote: nil, status: .upToDate)
    changed[2] = UpdateResult(app: rows[2].app, remote: nil, status: .appStoreManaged)
    model.supplyFilterRows(changed, refreshing: false)
    try await waitFor("Refresh left stale sidebar actions") { names() == ["Fixture1", "Fixture2"] }
    try managed.press()
    try current.press()
    try await waitFor("Revisited workbench list did not return to the first new match") {
        let shown = names()
        return shown.contains("Fixture0") && !shown.contains("Fixture2") &&
            lists().contains { $0.documentVisibleRect.minY == 0 && ($0.documentView?.frame.height ?? 0) > 500 }
    }
    try managed.press()
    try current.press()
    try await waitFor("Revisited short list still exposed hidden rows") { names() == ["Fixture1", "Fixture2"] }
    try await filterButton(String(localized: "Done")).press()
    try await waitFor("Workbench exposed hidden rows after dismissal") {
        model.openAppFilterPickers.isEmpty && names() == ["Fixture1", "Fixture2"]
    }
    // The first row's accessibility action selects the app at its new position.
    SidebarProbe.selection = nil
    bench.makeKeyAndOrderFront(nil)
    let actions = ButtonInfo.current(in: bench).pressableGroups
    guard actions.count == 2, AXUIElementPerformAction(actions[0], kAXPressAction as CFString) == .success
    else { throw Failure("Refreshed sidebar did not expose two selectable rows") }
    try await waitFor("Workbench selected the old first row") { SidebarProbe.selection == rows[1].id }
}

// Compare the actual row frames across a source heading -> chips -> heading
// round trip. The menu fits two rows and caps a scrolling list differently.
@MainActor
private func checkSourceFilterLayout() async throws {
    let domain = "com.duoupdater.acceptance.filter-source." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No source layout defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    model.prefs.appGrouping = .source
    let rows = (0..<13).map { index in
        let name = "Fixture\(index)"
        let app = InstalledApp(name: name, bundleID: "example." + name, shortVersion: "1", buildVersion: "1",
                               path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: "2", version: nil, downloadURL: nil, sourceName: "Sparkle")
        return UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "2"))
    }
    let failure = UpdateResult(app: rows[12].app, remote: nil, status: .error("Offline"))
    let short = Array(rows.prefix(2))
    model.supplyFilterRows(short, refreshing: true, answered: true)
    let (menu, _) = filterMenu(model)
    defer { menu.close() }
    let picker = try await filterButton(String(localized: "Filter apps"))
    let (bench, _) = filterSidebar(model, menu: menu)
    defer { bench.close() }
    menu.makeKeyAndOrderFront(nil)

    let hide = String(localized: "Hide apps")
    let clear = String(localized: "Clear")
    func frames(filtered: Bool) async throws -> [CGRect] {
        try await waitFor("Missing source header or filter chips in Workbench") {
            let sidebar = ButtonInfo.current(in: bench)
            return sidebar.labels.isSuperset(of: ["Fixture0", "Fixture1"]) &&
                sidebar.hints.contains(hide) != filtered &&
                sidebar.buttons.contains { $0.label == clear } == filtered
        }
        let buttons = ButtonInfo.current().buttons
        let menuRows = ["Fixture0", "Fixture1"].compactMap { name in buttons.first { $0.label == name }?.element }
        let sidebarRows = ButtonInfo.current(in: bench).pressableGroups.prefix(2)
        try require(menuRows.count == 2 && sidebarRows.count == 2, "Missing leading app rows")
        return try (menuRows + sidebarRows).map(frame)
    }

    @discardableResult
    func check(_ apps: [UpdateResult], refreshing: Bool = true, filteredHeight: CGFloat? = nil) async throws -> CGFloat {
        model.supplyFilterRows(apps, refreshing: refreshing, answered: true)
        let height = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
        if let filteredHeight { try require(height > filteredHeight, "The second source was missing") }
        try await waitFor("Grouped menu did not fit the new rows") { menu.frame.height == height }
        func toolsHeight() -> CGFloat {
            NSHostingView(rootView: VStack { MenuContentView(model: model).toolControls }).fittingSize.height
        }
        let unfilteredTools = toolsHeight()
        let before = try await frames(filtered: false)
        try picker.press()
        let done = try await filterButton(String(localized: "Done"))
        guard let choice = ButtonInfo.current().buttons.first(where: {
            $0.help == AppFacet.source(.sparkle).title && CFEqual($0.container, done.container)
        }) else { throw Failure("Missing Sparkle choice") }
        try require(try await frames(filtered: false) == before, "Opening the picker moved the first rows")
        for filtered in [true, false] {
            try choice.press()
            try require(model.appFilters == (filtered ? [.source(.sparkle)] : []), "Sparkle choice did not toggle")
            try require(toolsHeight() == unfilteredTools, "Tools retained the source filter header")
            let expected = filtered ? filteredHeight ?? height : height
            try require(menu.frame.height == expected, "Menu did not fit the selected sources immediately")
            let after = try await frames(filtered: filtered)
            try require(before == after, "First rows moved when swapping a source heading and tags: \(before) → \(after)")
        }
        try await filterButton(String(localized: "Done")).press()
        try await waitFor("Source picker stayed open") { model.openAppFilterPickers.isEmpty }
        try require(try await frames(filtered: false) == before, "Dismissing the picker moved the first rows")
        return height
    }

    let other = UpdateResult(app: rows[2].app, remote: RemoteVersion(
        shortVersion: "2", version: nil, downloadURL: nil, sourceName: "GitHub Releases"),
        status: .updateAvailable(latest: "2"))
    let shortHeight = try await check(short)
    try await check(Array(rows.prefix(12)))
    try await check(short + [other], filteredHeight: shortHeight)
    try await check(short + [failure], refreshing: false)
    let failed = String(localized: "Check failed")
    guard let shortcut = ButtonInfo.current(in: bench).buttons.first(where: {
        $0.label == failed && $0.help == failed
    }) else { throw Failure("Missing grouped failure shortcut or its help") }
    var count: CFTypeRef?
    try require(AXUIElementCopyAttributeValue(shortcut.element, kAXValueAttribute as CFString, &count) == .success &&
                count as? String == 1.formatted(), "Incorrect failed count in grouped search controls")
    try shortcut.press()
    try await waitFor("Grouped failure shortcut did not reveal the error") {
        model.appFilters == [.status(.failed)] &&
            ButtonInfo.current(in: bench).labels.filter { $0.hasPrefix("Fixture") } == ["Fixture12"]
    }
}

// Even after repeated failures the same update must stay at the same
// screen position when its source heading and the selected tag swap.
@MainActor
private func checkPersistentFailure() async throws {
    let domain = "com.duoupdater.acceptance.filter-failure." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No failure defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    model.prefs.appGrouping = .source
    func app(_ name: String) -> InstalledApp {
        InstalledApp(name: name, bundleID: "example." + name, shortVersion: "1", buildVersion: "1",
                     path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                     isMASApp: false, sparkleFeedURL: nil)
    }
    let offer = UpdateResult(app: app("Leading"), remote: RemoteVersion(
        shortVersion: "2", version: nil, downloadURL: nil, sourceName: "Sparkle"),
        status: .updateAvailable(latest: "2"))
    var failure = UpdateResult(app: app("Unanswered"), remote: nil, status: .error("Offline"))
    failure.failureIsTransient = true
    let rows = [offer, failure]
    model.supplyFilterRows([offer], refreshing: false, answered: true)
    let (menu, _) = filterMenu(model)
    defer { menu.close() }
    let height = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try await waitFor("Initial menu did not fit") { menu.frame.height == height }
    let leading = try await filterButton("Leading")
    let original = try frame(leading.element)
    let expected = String(localized: "\(1) apps could not be checked")
    func checkPosition() throws {
        guard let row = ButtonInfo.current().buttons.first(where: { $0.label == "Leading" }) else {
            throw Failure("The pending update disappeared")
        }
        let current = try frame(row.element)
        try require(current == original, "Failure moved the first update: \(original) → \(current)")
    }
    for _ in 0..<CheckFailureRules.chronicThreshold {
        model.supplyFilterRows(rows, refreshing: true, answered: true)
        try await waitFor("Previous warning survived refresh") {
            !ButtonInfo.current().buttons.contains { $0.label == expected }
        }
        try checkPosition()
        model.finishFilterRound(rows)
        try await waitFor("Missing persistent failure in the menu header") {
            ButtonInfo.current().buttons.contains { $0.label == expected && $0.help.contains("Unanswered") }
        }
        try checkPosition()
    }
    try checkFailureHeader(model, count: 1)
    let failed = AppFacet.Status.failed.title
    try require(!ButtonInfo.current().buttons.contains { $0.help == failed },
                "A second failure shortcut appeared below search")
    let available = AppFacet.Status.available.title
    let source = AppFacet.source(.sparkle).title
    func checkGrouping(filtered: Bool) async throws {
        try await waitFor("Expected the menu to show only the " + (filtered ? "update tag" : "source heading")) {
            let snapshot = ButtonInfo.current(in: menu)
            let heading = snapshot.headings.contains { $0.hasPrefix(source) }
            let tag = snapshot.buttons.contains { $0.label == available }
            return heading != filtered && tag == filtered
        }
        try checkPosition()
    }
    try await checkGrouping(filtered: false)
    try await filterButton(String(localized: "Filter apps")).press()
    let done = try await filterButton(String(localized: "Done"))
    guard let choice = ButtonInfo.current().buttons.first(where: {
        $0.help == available && CFEqual($0.container, done.container)
    }) else { throw Failure("Missing update choice") }
    try choice.press()
    try await waitFor("Update filter was not applied") { model.appFilters == [.status(.available)] }
    try checkPosition()
    try done.press()
    try await waitFor("Picker stayed open") { model.openAppFilterPickers.isEmpty }
    try await checkGrouping(filtered: true)
    try await filterButton(available).press()
    try await waitFor("Removing the last tag left a filter") { model.appFilters.isEmpty }
    try await checkGrouping(filtered: false)
    try await filterButton(expected).press()
    try await waitFor("Missing persistent failure details") { ButtonInfo.current().labels.contains("Offline") }
    FilterScrollProbe.retried = []
    defer { FilterScrollProbe.retried = nil }
    try await filterButton(String(localized: "Retry")).press()
    try await waitFor("Retry skipped the persistent failure") { FilterScrollProbe.retried == [failure.id] }
    try await filterButton(String(localized: "Show these apps in the list")).press()
    try await waitFor("Header did not reveal just the failed app") {
        let buttons = ButtonInfo.current().buttons
        return model.appFilters == [.status(.failed)] && buttons.contains { $0.label == "Unanswered" }
            && !buttons.contains { $0.label == "Leading" }
    }
    try await filterButton(String(localized: "Clear")).press()
    try await waitFor("Failure filter did not clear") { model.appFilters.isEmpty }
    try checkPosition()
    model.finishFilterRound([offer, UpdateResult(app: failure.app, remote: nil, status: .upToDate)])
    try await waitFor("Recovered failure stayed in the header") {
        !ButtonInfo.current().buttons.contains { $0.label == expected }
    }
    try checkPosition()

    var fresh = UpdateResult(app: app("New"), remote: nil, status: .error("Timeout"))
    fresh.failureIsTransient = true
    let ignored = UpdateResult(app: app("Ignored"), remote: nil, status: .error("Ignored failure"))
    let limited = UpdateResult(app: app("Paused"), remote: nil, status: .error("API rate limit"))
    model.prefs.setIgnored(true, ignored.app)
    model.pauseFilterGitHubRequests()
    model.finishFilterRound([offer, limited, ignored])
    let limitTitle = String(localized: "Hitting GitHub’s rate limit")
    try await waitFor("Missing GitHub limit notice or redundant Retry for a paused request") {
        let buttons = ButtonInfo.current(in: menu).buttons
        return buttons.contains { $0.label.contains(limitTitle) } && !buttons.contains { $0.label == expected }
    }

    // Take the scheduled IDs just before the old failure reaches the
    // threshold. The final check must reject it even with those earlier IDs.
    for _ in 1..<CheckFailureRules.chronicThreshold {
        model.finishFilterRound([offer, failure, limited, ignored])
    }
    let pending = model.scheduledFilterRetryTargets()
    try require(pending == [failure.id], "A transient failure was not scheduled")
    model.finishFilterRound([offer, failure, fresh, limited, ignored])
    FilterScrollProbe.retried = []
    await model.runScheduledFilterRetry(pending)
    try require(FilterScrollProbe.retried == [], "A stale retry reached a persistent or newly failed app")
    let scheduled = model.scheduledFilterRetryTargets()
    try require(scheduled == [fresh.id], "The scheduled retry should only include the new timeout")
    await model.runScheduledFilterRetry(scheduled)
    try require(FilterScrollProbe.retried == [fresh.id], "Wrong automatic retry targets")

    let mixed = String(localized: "\(3) apps could not be checked")
    try await filterButton(mixed).press()
    try await waitFor("Incorrect mixed failure details") {
        let labels = ButtonInfo.current().labels
        return labels.isSuperset(of: ["Offline", "Timeout", "API rate limit"]) && !labels.contains("Ignored failure")
    }
    FilterScrollProbe.retried = []
    try await filterButton(String(localized: "Retry")).press()
    try await waitFor("Manual Retry missed a failure or included a protected row") {
        FilterScrollProbe.retried == [failure.id, fresh.id]
    }
}

// Repeated draws of the App Store HDR icon can differ by one 8-bit RGB step.
// Compare the same pixel positions and require exact alpha in the RGBA buffer.
private func sourceIconMatches(_ source: UpdateSourceGroup, actual: Data, expected: Data) -> Bool {
    guard source == .appStore else { return actual == expected }
    guard actual.count == expected.count else { return false }
    for (offset, pair) in zip(actual, expected).enumerated() {
        let tolerance = offset % 4 == 3 ? 0 : 1
        if abs(Int(pair.0) - Int(pair.1)) > tolerance { return false }
    }
    return true
}

@MainActor
private func checkSourceIcons() throws {
    func pixels(_ view: some View, scheme: ColorScheme = .light) throws -> Data {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = 2
        // Compare rendered RGBA values, independent of PNG encoder metadata.
        guard let image = renderer.cgImage, image.width == 28,
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { throw Failure("Missing or incorrectly sized filter icon") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: bytes, count: context.bytesPerRow * image.height)
    }

    let marks: [(UpdateSourceGroup, String, Color)] = [
        (.sparkle, "source-sparkle", .primary), (.gitHub, "brew-github", .primary),
        (.homebrew, "brew-homebrew", FormulaLogo.homebrew.tint),
        (.setapp, "source-setapp", .primary), (.xcodeReleases, "source-xcodereleases", .primary)
    ]
    for (source, name, tint) in marks {
        try require(NSImage(named: name) != nil, "Missing filter asset \(name)")
        let reference = Image(name).resizable().scaledToFit().frame(width: 14, height: 14)
            .foregroundStyle(tint)
        for scheme in [ColorScheme.light, .dark] {
            let expected = try pixels(reference, scheme: scheme)
            // Independent palette samples of the official artwork composited over white.
            let palette: [Int]?
            switch source {
            case .setapp: palette = [251, 219, 244]
            case .sparkle: palette = [218, 229, 242]
            case .xcodeReleases: palette = scheme == .dark ? [81, 85, 90] : [75, 157, 233]
            default: palette = nil
            }
            if let palette {
                for channel in 0..<3 {
                    var sum = 0
                    for i in stride(from: 0, to: expected.count, by: 4) {
                        sum += Int(expected[i + channel]) + 255 - Int(expected[i + 3])
                    }
                    try require(abs(sum / (expected.count / 4) - palette[channel]) < 15,
                                "Unexpected artwork for \(name), \(scheme): \(channel) = \(sum / (expected.count / 4))")
                }
            }
            for selected in [false, true] {
                let actual = try pixels(AppFilterIcon(item: .source(source), selected: selected), scheme: scheme)
                try require(actual == expected, "Wrong source mark for \(name), \(scheme), selected: \(selected)")
            }
        }
    }

    // The named reference also follows the catalog, so check the actual variants independently.
    let xcode = AppFilterIcon(item: .source(.xcodeReleases), selected: false)
    let setapp = AppFilterIcon(item: .source(.setapp), selected: false)
    try require(try pixels(xcode, scheme: .light) != pixels(xcode, scheme: .dark),
                "Xcode must switch artwork with appearance")
    try require(try pixels(setapp, scheme: .light) == pixels(setapp, scheme: .dark),
                "Setapp must keep the same brand mark in both appearances")

    let apps: [(UpdateSourceGroup, String, String)] = [
        (.appStore, "com.apple.AppStore", "app.badge"),
        (.testFlight, "com.apple.TestFlight", "paperplane"),
        (.toolbox, "com.jetbrains.toolbox", "shippingbox")
    ]
    for (source, id, fallback) in apps {
        let url = source == .appStore ? URL(fileURLWithPath: "/System/Applications/App Store.app")
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        for selected in [false, true] {
            let expected: Data
            if let url {
                let icon = AppIconCache.icon(for: url.path)
                expected = try pixels(Image(nsImage: icon).renderingMode(.original).resizable()
                    .scaledToFit().frame(width: 14, height: 14))
            } else {
                let tint: Color = selected ? .accentColor : .secondary
                expected = try pixels(Image(systemName: fallback).foregroundStyle(tint).frame(width: 14))
            }
            let actual = try pixels(AppFilterIcon(item: .source(source), selected: selected))
            try require(sourceIconMatches(source, actual: actual, expected: expected),
                        "Wrong filter icon or fallback for \(id)")
        }
    }
}

@MainActor
private func checkFilterTags() async throws {
    try checkSourceIcons()
    let domain = "com.duoupdater.acceptance.filter-tags." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No tag defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    model.prefs.appGrouping = .source
    let app = InstalledApp(name: "Fixture", bundleID: "example.fixture", shortVersion: "1", buildVersion: "1",
                           path: DuoStateDirectory.base.appendingPathComponent("Fixture.app"),
                           isMASApp: false, sparkleFeedURL: nil, runtime: .electron)
    let remote = RemoteVersion(shortVersion: "2", version: nil, downloadURL: nil, sourceName: "Sparkle")
    let rows = [UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "2"))]
    model.supplyFilterRows(rows, refreshing: true, answered: true)
    let pair: [AppFacet] = [.runtime(.electron), .runtime(.chromium)]
    model.appFilters = Set(pair)
    let (menu, _) = filterMenu(model)
    defer { menu.close() }
    let (bench, _) = filterSidebar(model, menu: menu)
    defer { bench.close() }
    menu.makeKeyAndOrderFront(nil)

    func tag(_ item: AppFacet, in window: NSWindow) -> ButtonInfo? {
        ButtonInfo.current(in: window).buttons.first { $0.label == item.title }
    }
    func check(_ items: [AppFacet], in window: NSWindow, full: Bool? = nil) async throws {
        try await waitFor("Incorrect tag names, widths or label order in \(window.title)") {
            let buttons = ButtonInfo.current(in: window).buttons
            guard let clear = buttons.first(where: { $0.label == String(localized: "Clear") }),
                  let edge = try? frame(clear.element).minX, let row = FilterTagProbe.row(in: window),
                  let screen = NSScreen.screens.first else { return false }
            let mounted = row.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
            let ordered = AppFacet.groups.joined().filter(items.contains)
            guard mounted.map(\.title) == ordered.map(\.title) else { return false }
            var room = row.bounds.width - CGFloat(items.count * 30 - 4)
            var x: CGFloat = 0
            var names = 0
            for control in mounted {
                // AX includes the native button's focus margin. Check the
                // actual drawing bounds and its exposed target independently.
                guard let chip = buttons.first(where: { $0.label == control.title }), chip.enabled,
                      let target = try? frame(chip.element), target.maxX < edge else { return false }
                let rect = control.frame
                let painted = window.convertToScreen(row.convert(rect, to: nil))
                guard target.contains(CGRect(x: painted.minX, y: screen.frame.maxY - painted.maxY,
                                             width: painted.width, height: painted.height)) else { return false }
                let text = (control.title as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .caption1)])
                let extra = ceil(text.width) + 17
                room -= extra
                if room >= 0 { names += 1 }
                if rect.width != (room >= 0 ? 26 + extra : 26) || rect.height != 22 || rect.minX != x { return false }
                x = rect.maxX + 4
            }
            if let full { return full ? names == items.count : names == 0 }
            return names > 0 && names < items.count
        }
    }

    // Use the previously visible icon's actual center. Crossing from a long
    // label to a short one must leave that point on the entered button.
    func hover(_ item: AppFacet, in window: NSWindow) async throws -> (box: CGRect, point: CGPoint) {
        guard let chip = tag(item, in: window), let screen = NSScreen.screens.first else {
            throw Failure("Missing tag " + item.title)
        }
        let before = try frame(chip.element)
        let center = CGPoint(x: before.midX, y: before.midY)
        let local = window.convertPoint(fromScreen: CGPoint(x: center.x, y: screen.frame.maxY - center.y))
        // The accessibility tree can update before the corresponding
        // tracking rectangles have been attached to the window.
        try await waitFor("Missing mounted tag at pointer") { FilterTagProbe.move(in: window, to: local) }
        var expanded = CGRect.zero
        try await waitFor("Expanded tag moved out from under pointer: " + item.title) {
            guard let button = tag(item, in: window), let box = try? frame(button.element) else { return false }
            expanded = box
            let name = (item.title as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .caption1)])
            let control = FilterTagProbe.row(in: window)?.subviews.compactMap { $0 as? NSButton }
                .first { $0.title == item.title }
            return (control?.frame.width ?? 0) >= 43 + ceil(name.width) && box.contains(center)
        }
        return (expanded, local)
    }

    // Accessibility can expose the tags before the menu has fitted its initial window.
    let height = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try await waitFor("Menu did not fit the original tags") { menu.frame.height == height }
    for window in [menu, bench] {
        try await check(pair, in: window, full: true)
        guard let row = FilterTagProbe.row(in: window),
              let button = row.subviews.compactMap({ $0 as? NSButton }).first,
              let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds) else {
            throw Failure("Missing full tag")
        }
        button.cacheDisplay(in: button.bounds, to: bitmap)
        // Look only between the icon and the close button, away from the stroke.
        let scale = CGFloat(bitmap.pixelsWide) / button.bounds.width
        // Label ink increases opacity over the translucent chip in either appearance.
        var samples = [CGFloat]()
        for x in Int(27 * scale)..<Int((button.bounds.width - 17) * scale) {
            for y in bitmap.pixelsHigh / 4 ..< 3 * bitmap.pixelsHigh / 4 {
                if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    samples.append(c.alphaComponent)
                }
            }
        }
        try require((samples.max() ?? 0) - (samples.min() ?? 0) > 0.3, "Tag title was not painted")
    }
    let many = pair + [.runtime(.native), .status(.available), .source(.sparkle)]
    guard let picker = ButtonInfo.current(in: menu).buttons.first(where: { $0.label == String(localized: "Filter apps") })
    else { throw Failure("Missing menu picker") }
    try picker.press()
    let done = try await filterButton(String(localized: "Done"))
    try await check(pair, in: menu)
    try await check(pair, in: bench, full: true)
    try require(menu.frame.height == height, "Opening the tag picker resized the menu")
    model.appFilters = Set(many)
    try await check(many, in: menu, full: false)
    let electron = try await hover(.runtime(.electron), in: menu)
    try require(menu.frame.height == height, "Expanding a tag resized the menu")
    var close: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(getpid()), Float(electron.box.maxX - 10),
                                          Float(electron.box.midY), &close) == .success,
          let close, let expanded = tag(.runtime(.electron), in: menu), CFEqual(close, expanded.element)
    else { throw Failure("Picker covered the expanded close icon") }
    FilterTagProbe.move(in: menu, to: nil)
    model.appFilters = Set(pair)
    model.supplyFilterRows(rows, refreshing: false, answered: true)
    try done.press()
    try await waitFor("Tag picker stayed open") { model.openAppFilterPickers.isEmpty }
    try await check(pair, in: menu, full: true)
    try require(menu.frame.height == height, "Dismissing the tag picker resized the menu")
    model.appFilters = Set(many)
    for window in [menu, bench] { try await check(many, in: window) }
    try require(menu.frame.height == height, "Tag compression resized the menu")

    bench.makeKeyAndOrderFront(nil)
    _ = try await hover(.status(.available), in: bench)
    _ = try await hover(.source(.sparkle), in: bench)
    try await check(many, in: menu)
    FilterTagProbe.move(in: bench, to: nil)
    try await check(many, in: bench)
    let crowded = many + [.status(.failed), .status(.current), .source(.other)]
    model.appFilters = Set(crowded)
    try await check(crowded, in: bench, full: false)
    let clear = String(localized: "Clear")
    guard let button = ButtonInfo.current(in: bench).buttons.first(where: { $0.label == clear }) else {
        throw Failure("Missing clear button")
    }
    let boundary = try frame(button.element)
    let native = try await hover(.runtime(.native), in: bench)
    try require(try native.box.maxX < boundary.minX && frame(button.element) == boundary,
                "Trailing label clipped or displaced Clear")
    let chromium = try await hover(.runtime(.chromium), in: bench)
    model.supplyFilterRows(rows, refreshing: true, answered: true)
    // Click the same point during refresh, without locating a replacement
    // button by title or moving the physical mouse.
    try postTagClick(at: chromium.point, in: bench)
    try await waitFor("Pressing an icon removed the wrong tag") {
        model.appFilters == Set(crowded).subtracting([.runtime(.chromium)])
    }

    let brewFilters: [AppFacet] = [.status(.available), .status(.current), .status(.skipped),
                                   .source(.homebrew), .source(.testFlight)]
    model.appFilters = Set(brewFilters)
    for window in [menu, bench] {
        window.makeKeyAndOrderFront(nil)
        try await waitFor("Missing Homebrew filters") {
            FilterTagProbe.row(in: window)?.subviews.compactMap { ($0 as? NSButton)?.title } == brewFilters.map(\.title)
        }
        let brew = try await hover(.source(.homebrew), in: window)
        model.supplyFilterRows(rows, refreshing: false, answered: true)
        guard let row = FilterTagProbe.row(in: window), let parent = row.superview else { throw Failure("Lost the filter row after refresh") }
        let frames = row.subviews.map(\.frame).sorted { $0.minX < $1.minX }
        let point = parent.convert(brew.point, from: nil)
        try require(frames.first?.minX == 0 && zip(frames, frames.dropFirst()).allSatisfy { $1.minX - $0.maxX == 4 }
                    && (row.hitTest(point) as? NSButton)?.title == AppFacet.source(.homebrew).title,
                    "Homebrew shifted the first tag or lost the pointer after refresh")
        FilterTagProbe.move(in: window, to: nil)
    }
}

// Exercise the mounted AppKit controls without moving the user's mouse.
// Locate the strip by its window, then direct events by coordinates alone.
@MainActor
private enum FilterTagProbe {
    static func row(in window: NSWindow) -> AppFilterTagRow? {
        func find(_ view: NSView) -> AppFilterTagRow? {
            if let row = view as? AppFilterTagRow, !row.visibleRect.isEmpty { return row }
            for child in view.subviews {
                if let row = find(child) { return row }
            }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    @discardableResult
    static func move(in window: NSWindow, to point: CGPoint?) -> Bool {
        guard let row = row(in: window) else { return false }
        let location = point ?? row.convert(CGPoint(x: -20, y: -20), to: nil)
        if row.bounds.contains(row.convert(location, from: nil)) {
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return false }
            row.mouseMoved(with: event)
        } else {
            guard let event = NSEvent.enterExitEvent(with: .mouseExited, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) else { return false }
            row.mouseExited(with: event)
        }
        return true
    }
}

@MainActor
private func checkFilterScroll() async throws {
    func wheel(_ amount: Int32, on target: NSButton, horizontal: Bool = false) throws {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                               wheel1: horizontal ? 0 : amount, wheel2: horizontal ? amount : 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { throw Failure("Could not make scroll event") }
        target.scrollWheel(with: event)
    }

    let domain = "com.duoupdater.acceptance.filter-scroll." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No scroll defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = AppListModel(prefs: Preferences(defaults: defaults))
    model.prefs.appGrouping = .source
    let selected: Set<AppFacet> = [.status(.available), .status(.current), .status(.managed),
        .source(.sparkle), .source(.vendor), .source(.homebrew), .source(.appStore),
        .source(.testFlight), .source(.other), .runtime(.iOSApp), .runtime(.chromium)]
    model.appFilters = selected
    let (menu, _) = filterMenu(model)
    defer { menu.close() }
    let (bench, _) = filterSidebar(model, menu: menu)
    defer { bench.close() }

    let fitted = NSHostingView(rootView: MenuContentView(model: model)).fittingSize.height
    try await waitFor("Scrollable menu did not fit the initial selection") { menu.frame.height == fitted }
    for window in [menu, bench] {
        window.makeKeyAndOrderFront(nil)
        try await waitFor("Missing scrollable tag strip") {
            FilterTagProbe.row(in: window)?.subviews.count == selected.count
        }
        guard let row = FilterTagProbe.row(in: window) else { throw Failure("Missing strip") }
        let buttons = row.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
        guard let first = buttons.first, let last = buttons.last, last.title == AppFacet.runtime(.chromium).title,
              let mark = last.subviews.first(where: { $0.frame.width == 14 }) else { throw Failure("Missing Chromium icon") }
        let previous = buttons[buttons.count - 2]
        let height = window.frame.height
        let width = row.bounds.width
        try require(first.frame.minX == 0 && last.frame.maxX > width && buttons.allSatisfy { $0.frame.width == 26 },
                    "Expected icon overflow")
        func move(_ x: CGFloat, _ y: CGFloat = 11) throws {
            let point = row.convert(CGPoint(x: x, y: y), to: nil)
            try require(FilterTagProbe.move(in: window, to: point), "Could not move over tag strip")
        }
        guard let passing = buttons.last(where: { $0.frame.midX < width - 45 }) else {
            throw Failure("Missing a tag to scroll past the pointer")
        }
        let destination = passing.frame.midX
        try wheel(-1000, on: last, horizontal: true)
        try require(abs(last.frame.maxX - width) < 1, "Last tag did not scroll into view")
        try await Task.sleep(for: .milliseconds(180))
        let anchor = mark.convert(mark.bounds, to: row).midX
        try move(anchor)
        try wheel(-1000, on: last)
        var priorWidth = last.frame.width
        for _ in 0..<32 {
            try await Task.sleep(for: .milliseconds(10))
            let center = mark.convert(mark.bounds, to: row).midX
            try require(center == anchor && abs(last.frame.maxX - width) < 1, "Last icon moved as it opened")
            try require(last.frame.width >= priorWidth, "Opening the last tag reversed direction")
            priorWidth = last.frame.width
        }
        let title = (last.title as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .caption1)])
        try require(last.frame.width >= 43 + ceil(title.width) && previous.frame.width == 26,
                    "Trailing name did not open to the left")
        let expanded = last.frame
        let stationary = width - 38
        try move(stationary)
        try move(stationary, 24)
        try await Task.sleep(for: .milliseconds(55))
        try move(stationary)
        try await Task.sleep(for: .milliseconds(180))
        try require(last.frame == expanded, "Near-edge movement collapsed the active tag")
        // Move the mouse while the last tag is still under it. Let
        // subsequent inertial events carry another label through the point.
        let before = first.frame.minX
        try wheel(6, on: last)
        try move(destination)
        let during = first.frame.minX
        try require(last.frame.contains(CGPoint(x: destination, y: 11)), "Pointer missed the moving last tag")
        try wheel(11, on: last)
        try require(before < during && during < first.frame.minX && first.frame.minX < 0, "Missing wheel travel")
        try wheel(1000, on: last)
        try require(first.frame.minX == 0 && passing.frame.midX == destination && last.frame.maxX > width,
                    "Vertical wheel did not travel to start")
        try move(destination + 1)
        try await Task.sleep(for: .milliseconds(230))
        try require(first.frame.minX == 0 && last.frame.width == expanded.width && passing.frame.width == 26,
                    "Stationary pointer retargeted passing labels")
        try wheel(-1000, on: last)
        try require(last.frame == expanded, "Scrolling back changed the hovered tag")
        // Deliberately move while wheel events are still settling. No
        // second movement should be necessary once the scroll has stopped.
        let next = previous.frame.midX
        try move(next)
        try require(last.frame == expanded, "Retargeted during scrolling")
        try await waitFor("Could not deliberately enter the previous tag") {
            previous.frame.width > 48 && last.frame.width == 26 &&
                previous.frame.contains(CGPoint(x: next, y: 11))
        }
        if !row.reduceMotion {
            // Move back into the preceding compact tag as it returns home.
            // A delayed hit on its old index would leave the pointer behind.
            try move(last.frame.midX)
            try await waitFor("Last tag did not reopen") { previous.frame.width == 26 && last.frame.width > 60 }
            let start = previous.frame.midX
            FilterTagProbe.move(in: window, to: nil)
            try await waitFor("Tags did not start returning") { previous.frame.midX != start }
            let center = previous.frame.midX
            let point = CGPoint(x: center - 10, y: 11)
            try move(point.x)
            try await waitFor("Re-entered tag moved past the pointer") {
                previous.frame.width > 48 && last.frame.width == 26 &&
                    previous.frame.contains(point) && last.frame.minX - previous.frame.maxX == 4
            }
        }
        FilterTagProbe.move(in: window, to: nil)
        try await waitFor("Leaving the strip did not restore the compact row") {
            buttons.allSatisfy { $0.frame.width == 26 } && abs(last.frame.maxX - width) < 1
        }
        try require(window.frame.height == height && model.appFilters == selected, "Scrolling resized or changed filters")
        // Native keyboard navigation must still reveal a clipped button
        // even though pointer motion never scrolls a new target into place.
        if window === bench {
            try require(window.makeFirstResponder(first) && row.bounds.contains(first.frame),
                        "Keyboard focus did not reveal the first tag")
        }
    }

    // Derive the exact cutoffs from an unconstrained rendering. Sweep in
    // both directions without asking the layout code for its breakpoints.
    let trio: [AppFacet] = [.runtime(.electron), .runtime(.chromium), .runtime(.native)]
    let strip = AppFilterTagRow(frame: CGRect(x: 0, y: 0, width: 360, height: 22))
    strip.reduceMotion = true
    var removed: AppFacet?
    strip.remove = { removed = $0 }
    strip.setItems(trio)
    let preview = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 22),
                           styleMask: [.borderless], backing: .buffered, defer: false)
    preview.isReleasedWhenClosed = false
    preview.contentView = strip
    preview.center()
    preview.orderFront(nil)
    defer { preview.close() }
    try await waitFor("Missing full tag preview") {
        FilterTagProbe.row(in: preview)?.subviews.count == trio.count
    }
    let controls = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    let full = controls.map(\.frame.width)
    try require(controls.map(\.title) == trio.map(\.title) && full.allSatisfy { $0 > 48 }, "Missing full runtime titles")
    for count in [2, 1, 0, 1, 2, 3] {
        let expected = full.enumerated().map { $0.offset < count ? $0.element : 26 }
        let width = expected.reduce(8, +)
        preview.setContentSize(CGSize(width: width, height: 22))
        try await waitFor("Incomplete titles at the \(count)-name cutoff") {
            strip.bounds.width == width && controls.map(\.frame.width) == expected
        }
        if count == 0 {
            let middle = controls[1]
            let compact = controls.map(\.frame)
            let narrow = strip.convert(CGPoint(x: middle.frame.maxX - 3, y: 11), to: nil)
            try require(FilterTagProbe.move(in: preview, to: narrow) && middle.frame.width == 26 &&
                        middle.toolTip == trio[1].title && controls.map(\.frame) == compact,
                        "Narrow middle tag moved the row or lost its full tooltip")
            middle.performClick(nil)
            try require(removed == trio[1], "Narrow icon removed the wrong filter")
            let point = strip.convert(CGPoint(x: 13, y: 11), to: nil)
            try require(FilterTagProbe.move(in: preview, to: point) && controls[0].frame.width == full[0],
                        "Reduce Motion did not reveal the complete first tag immediately")
        }
    }
    // Crossing from a short, right-opening tag to a longer one must
    // keep the entered point clickable without lifting the row off its left edge.
    let ordered = AppFacet.groups.joined().filter(selected.contains)
    preview.setContentSize(CGSize(width: 315, height: 22))
    strip.setItems(ordered)
    try await waitFor("Missing the overflowing preview") { strip.bounds.width == 315 }
    let overflow = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(overflow.map(\.title) == ordered.map(\.title), "Missing preview buttons")
    func enter(_ button: NSButton) throws {
        let point = strip.convert(CGPoint(x: button.frame.midX, y: 11), to: nil)
        try require(FilterTagProbe.move(in: preview, to: point), "Pointer missed the preview")
    }
    try enter(overflow[1])
    try require(overflow[1].frame.width > 48 && overflow[2].frame.width == 26, "No short title to cross")
    let entered = overflow[2].frame.midX
    try enter(overflow[2])
    let enteredPoint = CGPoint(x: entered, y: 11)
    try require(overflow[0].frame.minX <= 0 && overflow[0].frame.width == 26 && overflow[1].frame.width == 26 &&
                overflow[2].frame.width > 48 && overflow[2].frame.contains(enteredPoint),
                "Changing names lost the pointer or left a gap before the first tag")

    guard let tail = overflow.last else { throw Failure("Missing the final preview tag") }
    let open = overflow[2].frame
    try wheel(-1000, on: overflow[2])
    try require(strip.bounds.contains(tail.frame) && tail.frame.maxX == 315 && overflow[2].frame.width == open.width,
                "Cannot reach the last icon after crossing from a short name to a long name")
    try wheel(1000, on: tail)
    try require(overflow[0].frame.minX == 0 && overflow[2].frame == open &&
                overflow[2].frame.contains(enteredPoint), "Cannot scroll back to the entered point")

    // A fresh selection has no pointer sample. Wheel input can still
    // arrive first, including with Reduce Motion enabled.
    strip.setItems(ordered + [.runtime(.native)])
    strip.setItems(ordered)
    try wheel(-1000, on: tail)
    try require(tail.frame.maxX == 315, "Expected a scroll after changing filters")
    try enter(tail)
    try require(tail.frame.width == 26, "Entry during an ongoing scroll expanded a passing tag")

    // Compare with the same fully visible label, before and after
    // preceding labels make room on hover.
    let statuses: [AppFacet] = [.status(.failed), .status(.current), .status(.managed)]
    preview.setContentSize(CGSize(width: 480, height: 22))
    strip.setItems(statuses)
    strip.layoutSubtreeIfNeeded()
    let tags = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(tags.map(\.title) == statuses.map(\.title), "Missing status tag preview")
    let natural = tags[2].frame.width
    try require(natural > 48, "Expected the full managed title")
    preview.setContentSize(CGSize(width: tags[1].frame.maxX + 30, height: 22))
    strip.layoutSubtreeIfNeeded()
    try require(tags[2].frame.width == 26, "Expected a folded managed tag")
    let anchor = tags[2].frame.midX
    try enter(tags[2])
    strip.setItems(statuses)
    try require(tags[2].frame.width == natural && tags[2].frame.contains(CGPoint(x: anchor, y: 11)) &&
                tags[2].frame.minX - tags[1].frame.maxX == 4,
                "Managed tag absorbed a folded neighbor or lost the pointer")
    removed = nil
    let click = strip.convert(CGPoint(x: anchor, y: 11), to: strip.superview)
    (strip.hitTest(click) as? NSButton)?.performClick(nil)
    try require(removed == statuses[2], "The anchored icon removed another filter")

    // A short label following a long one used to absorb the released
    // width, then leave a hole between buttons when it opened to the left.
    let four: [AppFacet] = [.status(.failed), .status(.available), .status(.skipped), .source(.homebrew)]
    preview.setContentSize(CGSize(width: 520, height: 22))
    strip.setItems(four)
    strip.layoutSubtreeIfNeeded()
    let chips = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(chips.map(\.title) == four.map(\.title), "Missing four-filter preview")
    let skipped = chips[2]
    let fullWidth = skipped.frame.width
    preview.setContentSize(CGSize(width: chips[1].frame.maxX + 60, height: 22))
    strip.layoutSubtreeIfNeeded()
    try require(skipped.frame.width == 26 && fullWidth > 48, "Skipped did not fold")
    let target = strip.convert(CGPoint(x: skipped.frame.midX, y: 11), to: strip.superview)
    strip.reduceMotion = false
    try enter(skipped)
    for _ in 0..<32 {
        try await Task.sleep(for: .milliseconds(10))
        strip.setItems(four)
        try require(chips[0].frame.minX == 0 && zip(chips, chips.dropFirst()).allSatisfy { $1.frame.minX - $0.frame.maxX == 4 },
                    "Filter spacing changed during expansion")
        try require(strip.hitTest(target) === skipped, "Expansion moved Skipped past the pointer")
    }
    try require(skipped.frame.width == fullWidth, "Skipped did not return to its natural width")
    removed = nil
    (strip.hitTest(target) as? NSButton)?.performClick(nil)
    try require(removed == four[2], "Click removed the wrong filter after expansion")
    strip.reduceMotion = true

    // With a long leading status, Homebrew must not push the entire
    // five-tag strip to the right when the preceding name folds.
    let five: [AppFacet] = [.status(.available), .status(.current), .status(.skipped),
                            .source(.homebrew), .source(.testFlight)]
    preview.setContentSize(CGSize(width: 272, height: 22))
    strip.setItems(five)
    strip.layoutSubtreeIfNeeded()
    let bar = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(bar.map(\.title) == five.map(\.title) && bar[3].frame.width == 26, "Missing compact Homebrew")
    let brewPoint = strip.convert(CGPoint(x: bar[3].frame.midX, y: 11), to: strip.superview)
    try enter(bar[3])
    try require(bar[0].frame.minX == 0 && strip.hitTest(brewPoint) === bar[3] && bar[3].frame.width > 48 &&
                zip(bar, bar.dropFirst()).allSatisfy { $1.frame.minX - $0.frame.maxX == 4 },
                "Homebrew hover displaced the strip or lost its hit target")

    // A tooltip-only neighbor needs no extra room. Leave the complete
    // preceding title visible even when entry is near the edge.
    let two: [AppFacet] = [.source(.sparkle), .source(.gitHub)]
    preview.setContentSize(CGSize(width: 110, height: 22))
    strip.setItems(two)
    strip.layoutSubtreeIfNeeded()
    let duo = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(duo.map(\.title) == two.map(\.title) && duo[0].frame.width > 48 && duo[1].frame.width == 26,
                "Missing the full Sparkle and compact GitHub pair")
    let frames = duo.map(\.frame)
    let edge = strip.convert(CGPoint(x: duo[1].frame.minX + 3, y: 11), to: nil)
    try require(FilterTagProbe.move(in: preview, to: edge) && duo.map(\.frame) == frames &&
                duo[1].toolTip == two[1].title, "Tooltip-only entry displaced a visible name")

    // At this width Sparkle can open, but the following GitHub Releases
    // title cannot fit on either side of its moving icon. Re-enter that
    // icon while Sparkle folds and click the original point after it settles.
    let narrow: [AppFacet] = [.source(.sparkle), .source(.gitHub), .runtime(.native)]
    preview.setContentSize(CGSize(width: 110, height: 22))
    strip.setItems(narrow)
    strip.layoutSubtreeIfNeeded()
    try await waitFor("Missing narrow preview") {
        strip.bounds.width == 110 && strip.subviews.allSatisfy { $0.frame.width == 26 }
    }
    let pair = strip.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
    try require(pair.map(\.title) == narrow.map(\.title), "Missing narrow preview tags")
    try enter(pair[0])
    let end = pair[1].frame.midX
    try require(pair[0].frame.width > 48 && strip.bounds.contains(pair[1].frame), "Missing displaced compact icon")
    strip.reduceMotion = false
    // A slow display can skip the entire re-entry interval between samples.
    // Hold only the return clock. The real display link must still move the
    // button and the subsequent fold must finish on its own clock.
    strip.probeElapsedLimit = 0.045
    try require(FilterTagProbe.move(in: preview, to: nil), "Could not leave the preview")
    try await waitFor("Missed the returning GitHub icon") { pair[1].frame.midX < end && pair[1].frame.midX > 56 }
    strip.probeElapsedLimit = nil
    let reentry = CGPoint(x: pair[1].frame.midX, y: 11)
    try enter(pair[1])
    try await Task.sleep(for: .milliseconds(250))
    try await waitFor("The previous label did not make room at the leading edge") {
        pair[0].frame.minX == 0 && pair[0].frame.maxX + 4 == pair[1].frame.minX &&
            pair[0].frame.width < end - 17
    }
    let hit = strip.hitTest(strip.convert(reentry, to: strip.superview)) as? NSButton
    try require(hit === pair[1] && pair[1].frame.midX == reentry.x && pair[1].frame.width == 26 &&
                pair[1].toolTip == narrow[1].title, "Returning compact tag lost its anchor or tooltip")
    removed = nil
    hit?.performClick(nil)
    try require(removed == narrow[1], "Re-entry click removed another filter")
}

// Evaluate the controls inside body so changes to the shared preference
// invalidate the failure details as they do in the menu popover.
private struct FilterSettingFixture: View {
    let model: AppListModel
    let workbench: Bool

    var body: some View {
        VStack {
            GeneralSettingsPage(prefs: model.prefs, model: model).scheduleCard
            FilterControls(model: model, workbench: workbench)
            MenuContentView(model: model).failureDetailsForTest
        }
    }
}

@MainActor
private func checkFilterSetting(_ language: Language) async throws {
    let domain = "com.duoupdater.acceptance.filter-setting." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { throw Failure("No filter defaults") }
    defer { defaults.removePersistentDomain(forName: domain) }
    let prefs = Preferences(defaults: defaults)
    let model = AppListModel(prefs: prefs)
    let menu = MenuContentView(model: model)
    let bench = WorkbenchWindowView(model: model)
    let title = language == .en ? "Show app filters" : "显示应用筛选器"
    try require(prefs.showAppFilters && SettingsSearch.settings(matching: title, prefs: prefs).contains {
        $0.anchor == .appFilters && $0.anchor.section == .general
    }, "Filters must start enabled and searchable in General")
    func row(_ name: String, _ status: UpdateStatus) -> UpdateResult {
        let app = InstalledApp(name: name, bundleID: "example." + name.lowercased(), shortVersion: "1",
                               buildVersion: "1", path: DuoStateDirectory.base.appendingPathComponent(name + ".app"),
                               isMASApp: false, sparkleFeedURL: nil)
        return UpdateResult(app: app, remote: nil, status: status)
    }
    let alpha = row("Alpha", .error("Offline"))
    let beta = row("Beta", .upToDate)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 640),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.center()
    defer { window.close() }
    let filter = String(localized: "Filter apps")
    let failed = String(localized: "Check failed")
    let reveal = String(localized: "Show these apps in the list")
    let retry = String(localized: "Retry")
    func toggle(_ enabled: Bool) async throws {
        var control: ButtonInfo?
        try await waitFor("Missing filter setting") {
            control = ButtonInfo.current(includeCheckboxes: true).buttons.first { $0.label == title }
            return control != nil
        }
        try control?.press()
        try await waitFor("Filter setting did not change") { prefs.showAppFilters == enabled }
        try require(Preferences(defaults: defaults).showAppFilters == enabled, "Filter setting did not persist")
    }
    for workbench in [false, true] {
        model.supplyFilterRows([alpha, beta], refreshing: false, answered: true)
        model.appSearchText = "Beta"
        model.appFilters = [.status(.failed)]
        window.contentView = NSHostingView(rootView: FilterSettingFixture(model: model, workbench: workbench))
        window.makeKeyAndOrderFront(nil)
        _ = try await filterButton(reveal)
        try await filterButton(filter).press()
        _ = try await filterButton(String(localized: "Done"))
        try require(menu.filterIDs.isEmpty && bench.filterIDs.isEmpty, "Selected status did not narrow search")
        model.supplyFilterRows([beta, alpha], refreshing: true, answered: true)
        try await toggle(false)
        try await waitFor("Disabled picker or active filters survived") {
            model.openAppFilterPickers.isEmpty && model.appFilters.isEmpty &&
                FilterTagProbe.row(in: window) == nil
        }
        try require(model.appSearchText == "Beta" && menu.filterIDs == [beta.id] && bench.filterIDs == [beta.id],
                    "Disabling filters during refresh did not preserve Beta-only results")
        model.supplyFilterRows([alpha, beta], refreshing: false, answered: true)
        try require(model.appSearchText == "Beta" && menu.filterIDs == [beta.id] && bench.filterIDs == [beta.id],
                    "Disabling filters lost search or left a hidden restriction")
        model.appSearchText = ""
        try await waitFor("Disabled filter entry remained or Retry disappeared") {
            let buttons = ButtonInfo.current().buttons
            return buttons.contains { $0.label == retry && $0.enabled } &&
                !buttons.contains { $0.label == filter || $0.label == reveal || $0.help == failed }
        }
        try await toggle(true)
        try await filterButton(filter).press()
        _ = try await filterButton(String(localized: "Done"))
        try require(model.appFilters.isEmpty, "Enabling filters restored an old selection")
        try await filterButton(AppFacet.Status.current.title).press()
        try await waitFor("Reopened picker selected the wrong rows") {
            menu.filterIDs == [beta.id] && bench.filterIDs == [beta.id]
        }
        try await filterButton(String(localized: "Done")).press()
        try await waitFor("Reopened picker did not dismiss") { model.openAppFilterPickers.isEmpty }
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
    let button = filterButton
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
    func toolsHeight() -> CGFloat {
        NSHostingView(rootView: VStack { menu.toolControls }).fittingSize.height
    }
    try require(appsHeight == toolsHeight() && appsHeight > 28, "Tools moved the search controls")

    host(FilterControls(model: model, workbench: true))
    try await button(error).press()
    try await waitFor("Shortcut did not select errors") { model.appFilters == [.status(.failed)] }
    try expect([failed], "Unknown app leaked into failed checks")
    try await button(clear).press()
    try await waitFor("Failed chip did not clear") { model.appFilters.isEmpty }

    model.appSearchText = "Beta"
    model.appFilters = [.runtime(.qt)]
    try expect([], "Search did not intersect type")
    host(menu.failureDetailsForTest)
    try await button(String(localized: "Show these apps in the list")).press()
    try await waitFor("Failure status retained stale criteria") {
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
    try require(toolsHeight() == appsHeight, "Tools reserved space for the selected app filter")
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

@MainActor
private func checkNativeSogou(_ model: AppListModel, language: Language) async throws {
    guard let (_, remote) = await SogouProbe.discovered() else { throw Failure("Sogou feed") }
    let root = "/Library/Input Methods/SogouInput.app"
    func copy(_ version: String, at path: String? = nil) -> InstalledApp {
        InstalledApp(name: "SogouInput", bundleID: "com.sogou.inputmethod.sogou",
                     shortVersion: version, buildVersion: version.split(separator: ".").last.map(String.init),
                     path: URL(fileURLWithPath: path ?? root), isMASApp: false, sparkleFeedURL: nil)
    }
    func native(_ app: InstalledApp, _ release: RemoteVersion) -> SogouNativeUpdate? {
        SogouNativeUpdate(UpdateResult(app: app, remote: release,
                                      status: UpdateChecker.evaluate(installed: app, remote: release)))
    }
    let old = copy("6.24.1.11676")
    let new = copy("6.25.5.12049")
    let sample = try Sample(app: old, offer: remote, expected: .sogou)
    guard let offer = native(old, remote), let cached = try Sample.cachedSogou().result.remote else {
        throw Failure("Missing Sogou offer")
    }
    for version in ["6.22.0.10618", "6.23.0.10639", "6.24.0.11604", "6.25.4.12030"] {
        try require(native(copy(version), remote) != nil, "Supported Sogou source refused")
    }
    let major = RemoteVersion(shortVersion: "7.0.0.1", version: nil, downloadURL: remote.downloadURL,
                              pageURL: remote.pageURL, sourceName: "Vendor", requiresManualInstaller: true)
    try require(native(copy("6.21.0.10000"), remote) == nil && native(copy("6.24.1"), remote) == nil
                && native(old, major) == nil && native(old, cached) == nil
                && native(copy("6.24.1.11676", at: "/Applications/SogouInput.app"), remote) == nil,
                "Unsafe native source or offer")
    let folder = SogouLab.folder
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    try await SogouLab.prepare()
    try require(SogouLab.detectsQuit(), "Quit monitor missed SIGTERM")
    for phase in [SogouLab.Phase.duplicate, .stale, .moved, .badSigner, .badApp, .badManager, .badBuild] {
        SogouLab.set(phase, reset: true)
        try require(!(await offer.available()), "Unsafe Sogou copy enabled")
        try require(try await !offer.perform { _ in }, "Unsafe Sogou click")
        let state = SogouLab.state
        try require(state.notices == 0 && state.launches == 0 && state.signals == 0 && !state.invalid,
                    "Unexpected Sogou process action on refusal: \(phase)")
    }
    let tmp = folder.appendingPathComponent("autosetup6.25.5.12049_V10003_20261225_142904.zip.tmp")
    let other = folder.appendingPathComponent("autosetup6.25.5.12048_V10003_20261225_142904.zip.tmp")
    try Data(repeating: 1, count: 60).write(to: other)
    try Data(repeating: 1, count: 55).write(to: tmp)
    try require(try SogouLab.rejectsEarlierWrite(tmp), "Accepted pre-notification bytes in the same second")

    for index in 0...1 {
        SogouLab.set(index == 0 ? .noInput : .ready, reset: true)
        sample.select(in: model)
        var unexpected: [Press] = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 190),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.title = "Native update"
        window.contentView = NSHostingView(rootView: Rows(samples: [sample, sample], model: model,
                                                         record: { unexpected.append($0) }))
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }
        func updates() -> [ButtonInfo] { ButtonInfo.current().buttons.filter { $0.label == language.update } }
        try await waitFor("Expected two native buttons") { updates().count == 2 }
        try sample.checkPolicy(model)
        try updates()[index].press()
        try await waitFor("Handoff did not start") { model.installing[old.id] != nil }
        if index == 0 {
            try await waitFor("Missing background launch") { SogouLab.state.launches == 1 }
            try await Task.sleep(for: .milliseconds(100))
            try require(SogouLab.state.notices == 0, "Posted without input")
            SogouLab.set(.noService)
            try await Task.sleep(for: .milliseconds(100))
            try require(SogouLab.state.notices == 0, "Posted without service")
            SogouLab.set(.ready)
        }
        try await waitFor("Missing native update notification") { SogouLab.state.notices == 1 }
        model.openSelfUpdater(sample.result)
        if index == 0 {
            try await Task.sleep(for: .milliseconds(180))
            try require(SogouLab.state.heads == 0, "Stale or unrelated file produced a download")
            SogouLab.set(.unknownLength)
            try Data(repeating: 1, count: 12).write(to: tmp)
            try await waitFor("No HEAD") { SogouLab.state.heads == 1 }
            try require(model.installing[old.id] == .checking, "Invented a percentage")
            try fm.removeItem(at: tmp)
            // Reusing the path before the observer sees its removal keeps
            // the first transfer's unknown length, even after the file grows.
            try await waitFor("Did not resume searching after removal") { SogouLab.state.resumedSearch }
            SogouLab.set(.ready)
            try Data(repeating: 1, count: 42).write(to: tmp)
            try await waitFor("Missing 42% download") {
                ButtonInfo.current().labels.contains("42%") && ButtonInfo.current().buttons.count == 1
            }
            try require(SogouLab.state.heads == 2, "Missing length check for the new transfer")
            try ButtonInfo.current().buttons[0].press()
            try await waitFor("Progress lost after refresh") {
                let ui = ButtonInfo.current()
                return ui.buttons.count == 1 && ui.buttons.first?.label == "Sample 1" && ui.labels.contains("42%")
            }
            try fm.removeItem(at: tmp)
            try await waitFor("Interrupted transfer reported installation") { model.installing[old.id] == .checking }
            try Data(repeating: 1, count: 80).write(to: tmp)
            try await waitFor("Missing retry") { model.installing[old.id] == .downloading(fraction: 0.8) }
            try Data(repeating: 1, count: 100).write(to: tmp)
            try await waitFor("Partial percentage frozen") { model.installing[old.id] == .checking }
            try fm.removeItem(at: tmp)
        }
        SogouLab.set(.staging)
        try await waitFor("Missing non-cancellable installation") {
            let ui = ButtonInfo.current()
            return ui.labels.contains("Installing") && ui.buttons.count == 1 && model.installCancels[old.id] == nil
        }
        for phase in [SogouLab.Phase.wrongBuild, .badTarget, .missingReplacement, .oldService, .stillAlive] {
            SogouLab.set(phase)
            await model.scanSogouDuringHandoff(new)
            try await Task.sleep(for: .milliseconds(160))
            try require(model.results.first == sample.result && model.installing[old.id] == .installing
                        && SogouLab.state.checks == 0 && ButtonInfo.current().labels.contains("Installing"),
                        "Disk refresh settled Sogou before turnover")
        }
        SogouLab.set(index == 0 ? .complete : .expired)
        try await waitFor("Handoff did not settle") { model.installing[old.id] == nil }
        let state = SogouLab.state
        try require(state.notices == 1 && state.launches == 1 - index && state.checks == 1 - index
                    && state.signals == 0 && !state.invalid && unexpected.isEmpty, "Unexpected native action in round \(index): \(state), extra presses \(unexpected.count)")
        if index == 0 {
            try require(model.results.first?.status == .upToDate && model.results.first?.app.shortVersion == new.shortVersion,
                        "Missing verified readback")
        } else {
            try await waitFor("Timeout should restore manual page actions") {
                ButtonInfo.current().buttons.map(\.label).sorted() == [language.open, language.openPage, "Sample 0"].sorted()
            }
        }
    }
}
