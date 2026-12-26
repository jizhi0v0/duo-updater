
import SwiftUI
import Darwin

// Compiled beside AppListModel so only this probe can supply isolated path
// observations and raw errors. The presentation methods and views are unmodified.
private extension AppListModel {
    func observeFixtures(_ paths: [URL]) -> InstallEnvironment {
        pathFacts = .observing(paths)
        return policyEnvironment
    }

    func refreshDeskPortFixture(_ row: UpdateResult) {
        results = [row]
    }

    func supplyFailure(_ message: String, to row: UpdateResult, stage: InstallFailureEvent.Stage = .install) {
        installNotes[row.id] = nil
        installErrors[row.id] = message
        let failure = InstallFailureEvent(appID: row.id, appName: row.app.name, bundleID: row.app.bundleID,
                                          fromVersion: row.app.shortVersion, toVersion: row.remote?.displayVersion,
                                          sourceName: row.remote?.sourceName, stage: stage, message: message)
        recentFailures = [DuoEvent(client: .app, payload: .failure(failure))]
    }

    func supplyNote(_ message: String, to row: UpdateResult) {
        installErrors[row.id] = nil
        installNotes[row.id] = message
    }
}

private struct DeskPortFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func requireDeskPort(_ ok: Bool, _ description: String) throws {
    if !ok { throw DeskPortFailure(description) }
}

private func deskPortOutput(_ text: String, failure: Bool = false) {
    let file: FileHandle = failure ? .standardError : .standardOutput
    file.write(Data((text + "\n").utf8))
}

// A Foundation error can include the absolute path of the fixture.
private func deskPortDiagnostic(_ error: any Error) -> String {
    if let failure = error as? DeskPortFailure { return failure.description }
    return "System error \((error as NSError).code)"
}

@MainActor
private final class DeskPortRows {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 420),
                                  styleMask: [.titled], backing: .buffered, defer: false)
    private var host: NSHostingView<AnyView>?
    private var generation = 0
    private var marker: String { "Sample \(generation)" }

    init() {
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.title = "DuoUpdater • DeskPort guidance"
    }

    func close() {
        window.close()
        window.contentView = nil
        host = nil
    }

    // Read the text belonging to this process only. Ignore help text, model
    // values and buttons, which could mask an untranslated on-screen label.
    private func labels() -> (Set<String>, Set<String>) {
        var labels: Set<String> = []
        var roles: Set<String> = []
        let own = AXUIElementCreateApplication(getpid())
        var visited = [own]
        var bounds = window.frame
        bounds.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - bounds.maxY
        func read(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
            return value
        }
        func collect(_ node: AXUIElement) {
            guard !visited.contains(where: { CFEqual($0, node) }) else { return }
            visited.append(node)
            guard let role = read(node, kAXRoleAttribute) as? String else { return }
            roles.insert(role)
            switch role {
            case kAXStaticTextRole, kAXTextAreaRole:
                guard let point = read(node, kAXPositionAttribute), CFGetTypeID(point) == AXValueGetTypeID(),
                      let size = read(node, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return }
                var frame = CGRect.zero
                guard AXValueGetValue(point as! AXValue, .cgPoint, &frame.origin),
                      AXValueGetValue(size as! AXValue, .cgSize, &frame.size),
                      frame.intersects(bounds) else { return }
                let value = read(node, kAXValueAttribute)
                if let text = value as? String ?? (value as? NSAttributedString)?.string { labels.insert(text) }
            case kAXApplicationRole, kAXMenuBarRole, kAXMenuRole, kAXButtonRole, kAXPopUpButtonRole:
                // A picker's menus can point back to the application.
                break
            default:
                for child in read(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child) }
            }
        }
        for child in read(own, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child) }
        return (labels, roles)
    }

    func render(_ content: some View, expecting text: String, excluding stale: String? = nil) throws {
        generation += 1
        let body = AnyView(VStack {
            Text(verbatim: marker).font(.caption2)
            content.disabled(true)
        }.padding(16).frame(width: 840, height: 420))
        if let host {
            host.rootView = body
        } else {
            host = NSHostingView(rootView: body)
            window.contentView = host
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        try expect(text, excluding: stale)
    }

    // Read again after a model change without replacing the mounted view.
    func expect(_ text: String, excluding stale: String?) throws {
        let deadline = Date().addingTimeInterval(4)
        var previous: Set<String> = []
        var roles: Set<String> = []
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            window.displayIfNeeded()
            let (values, observed) = labels()
            if values == previous, values.contains(marker), values.contains(text),
               stale.map({ !values.contains($0) }) ?? true { return }
            previous = values
            roles = observed
        } while Date() < deadline
        throw DeskPortFailure("Expected text absent or stale after refresh (\(previous.count) labels, \(roles.sorted()))")
    }
}

@main
private struct DeskPortAcceptance {
    static let manual = "This DeskPort update needs administrator authorization. Quit DeskPort and install the new version from its release page."
    static let quit = "Quit DeskPort, then update again."

    static func offer(_ path: URL, _ version: String = "0.4.2", to target: String = "0.4.5",
                      source: String = "GitHub", name: String = "DeskPort",
                      bundleID: String = "io.github.keithxc.DeskPort") -> UpdateResult {
        let app = InstalledApp(name: name, bundleID: bundleID,
                               shortVersion: version, buildVersion: version, path: path,
                               isMASApp: false, sparkleFeedURL: nil)
        let remote = RemoteVersion(shortVersion: target, version: nil,
                                   downloadURL: URL(string: "https://example.invalid/DeskPort.zip"),
                                   sourceName: source, vendorInstallerKind: .zip)
        return UpdateResult(app: app, remote: remote, status: UpdateChecker.evaluate(installed: app, remote: remote))
    }

    static func refusal(_ result: UpdateResult, running: URL?) -> (any LocalizedError)? {
        let route = InstallCoordinator.route(for: result, requiresInstaller: false)
        return InstallCoordinator.processRefusal(for: result, route: route) {
            guard let path = running?.resolvingSymlinksInPath() else { return [] }
            return [.init(pid: 42, parentPID: 1,
                          executablePath: path.appendingPathComponent("Contents/MacOS/DeskPort").path,
                          isRegularApp: false)]
        }
    }

    // Check the instruction and target independently of the formatter. A
    // compiled translation must also be the text the production control shows.
    typealias Terms = (quit: String, retry: String, administrator: String, install: String, release: String)
    static let translations: [String: Terms] = [
        "de": ("Beende", "erneut", "Administrator", "installiere", "Release-Seite"),
        "es": ("Cierra", "vuelve", "administrador", "instala", "página de versiones"),
        "fr": ("Quittez", "relancez", "administrateur", "installez", "page des versions"),
        "it": ("Chiudi", "riprova", "amministratore", "installa", "pagina dei rilasci"),
        "ja": ("終了", "もう一度", "管理者", "インストール", "リリースページ"),
        "pt-BR": ("Encerre", "novamente", "administrador", "instale", "página de lançamentos"),
        "ru": ("Закройте", "повторите", "администратора", "установите", "страницы релизов"),
        "tr": ("çıkın", "yeniden", "yönetici", "yükleyin", "sürümler sayfasından"),
        "zh-Hans": ("退出", "重新", "管理员", "安装", "发布"),
        "zh-Hant": ("結束", "再試", "管理者", "安裝", "發布"),
    ]

    static func translation(_ shown: String, original: String, name: String, language: String) throws {
        if language == "en" {
            try requireDeskPort(shown == original, "English guidance changed")
            return
        }
        guard let words = translations[language] else { throw DeskPortFailure("Unknown language") }
        let terms = original == manual
            ? ["DeskPort", words.administrator, words.quit, words.install, words.release]
            : [name, words.quit, words.retry]
        try requireDeskPort(!shown.contains(original), "Rendered English fallback: \(original)")
        let key = original == manual ? manual : "Quit %@, then update again."
        let compiled = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        try requireDeskPort(shown == compiled.replacingOccurrences(of: "%@", with: name),
                            "Rendered guidance differs from the compiled translation")
        try requireDeskPort(terms.allSatisfy { shown.contains($0) } && !shown.contains("%@"),
                            "Wrong language, action or target")
    }

    enum Entry: String, CaseIterable {
        case administrator, explanation, quit, lateAdministrator = "late-administrator", rollback
        case rollbackAdministrator = "rollback-administrator", deferredNote = "deferred-note"
        case detail, detailAdministrator = "detail-administrator", detailNote = "detail-note"
        case diagnostics, diagnosticsAdministrator = "diagnostics-administrator"
        case renamedDiagnostics = "renamed-diagnostics"
        case activity, lateActivity = "late-activity", renamed, renamedRollback = "renamed-rollback"
        case renamedNote = "renamed-note", renamedActivity = "renamed-activity"
        case renamedDetail = "renamed-detail", renamedDetailNote = "renamed-detail-note"
        case replacement, unchanged
    }

    enum Surface { case menu, detail, rollback }

    @MainActor
    static func test(language: String, root: URL) throws -> Bool {
        let manager = FileManager.default
        let elevated = root.appendingPathComponent("Protected/DeskPort.app")
        let writable = root.appendingPathComponent("DeskPort.app")
        let renamed = root.appendingPathComponent("DeskPort Lab.app")
        let paths = [elevated, writable, renamed]
        for path in paths {
            try manager.createDirectory(at: path, withIntermediateDirectories: true)
        }
        // Make just the empty leaf read-only so even a supervisor timeout
        // leaves a tree that can be removed without elevated privileges.
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: elevated.path)
        let domain = "com.duoupdater.acceptance.deskport-guidance." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else { throw DeskPortFailure("No private suite") }
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        let environment = model.observeFixtures(paths)
        let protectedOld = offer(elevated)
        let modern = offer(elevated, "0.4.5", to: "2.9.4")
        let legacy = offer(writable)
        let alias = offer(renamed, name: "DeskPort Lab")
        let reason = UpdatePolicy.manualDeskPortUpdateReason(protectedOld, environment: environment)
        let blocked = refusal(legacy, running: writable)
        let aliasBlocked = refusal(alias, running: renamed)
        guard let admin = reason, admin == manual,
              let late = VendorInstaller.InstallError.deskPortNeedsManualUpdate.errorDescription, late == admin,
              blocked is AppMustQuitBeforeUpdate, let prompt = blocked?.errorDescription, prompt == quit,
              blocked?.localizedDescription == prompt,
              aliasBlocked is AppMustQuitBeforeUpdate, let named = aliasBlocked?.errorDescription,
              named == "Quit DeskPort Lab, then update again.", aliasBlocked?.localizedDescription == named
        else { throw DeskPortFailure("Missing Core refusal") }
        try requireDeskPort([admin, prompt, named].allSatisfy(InstallFailureReport.isUserFixable),
                            "Core report suppression changed")
        try requireDeskPort(!model.canAutoInstall(protectedOld) && !model.canConfigureAutomaticUpdates(protectedOld)
            && model.canAutoInstall(modern) && model.installsAutomatically(legacy) == true,
            "Unexpected eligibility")
        for other in [legacy, modern, alias, offer(elevated, "0.4.0", to: "0.4.2"),
                      offer(elevated, source: "Homebrew"), offer(elevated, bundleID: "invalid.other")] {
            try requireDeskPort(UpdatePolicy.manualDeskPortUpdateReason(other, environment: environment) == nil,
                                "Manual warning applied to another route or protocol")
        }
        try requireDeskPort(refusal(legacy, running: nil) == nil && refusal(legacy, running: renamed) == nil
            && refusal(modern, running: elevated) == nil
            && refusal(offer(writable, "0.4.0", to: "0.4.2"), running: writable) == nil
            && refusal(offer(writable, source: "Homebrew"), running: writable) == nil
            && refusal(offer(writable, bundleID: "invalid.other"), running: writable) == nil,
            "Unrelated running copy or update refused")
        let rows = DeskPortRows()
        defer { rows.close() }
        let control = "Unrelated installer diagnostic"
        let generic = String(localized: "Automatic update needs administrator authorization.")

        // Both early and late refusals populate the same raw error store.
        // Keep each view mounted while replacing the error and restoring it.
        func exercise(_ row: UpdateResult, _ raw: String, surface: Surface = .menu, note: Bool = false) throws {
            var previous: String?
            for message in [raw, control, raw] {
                model.refreshDeskPortFixture(row)
                let shown: String
                if note {
                    model.supplyNote(message, to: row)
                    guard let text = model.installNote(for: row), model.installNotes[row.id] == message,
                          model.installNote(for: protectedOld) == nil, model.installErrorText(for: row) == nil else {
                        throw DeskPortFailure("Wrong raw note or copy")
                    }
                    shown = text
                } else {
                    model.supplyFailure(message, to: row)
                    guard let text = model.installErrorText(for: row), model.installErrors[row.id] == message,
                          model.installErrorText(for: protectedOld) == nil else {
                        throw DeskPortFailure("Wrong raw error or copy")
                    }
                    let report = model.reportableFailure(for: row)?.failure?.message
                    try requireDeskPort(report == (message == control ? control : nil),
                                        "Incorrect failure report eligibility")
                    shown = text
                }
                if message == control { try requireDeskPort(shown == control, "Unrelated diagnostic changed") }
                if let stale = previous {
                    try rows.expect(shown, excluding: stale)
                } else if surface == .rollback {
                    try rows.render(WorkbenchRollbackRow(result: row, model: model, matchedBundleID: nil),
                                    expecting: shown, excluding: control)
                } else if surface == .detail {
                    try rows.render(DetailHeader(result: row, model: model), expecting: shown, excluding: control)
                } else {
                    try rows.render(AppRow(result: row, model: model, matchedBundleID: nil,
                                           onMenuTrackingChange: { _ in }), expecting: shown, excluding: control)
                }
                previous = shown
            }
            try translation(previous ?? "", original: raw, name: row.app.name, language: language)
        }

        // The Settings card is localized, but both report actions must still
        // start with the original failure payload. Never touch the pasteboard.
        func diagnostic(_ row: UpdateResult, _ message: String, stage: InstallFailureEvent.Stage = .install,
                        replacing stale: String? = nil) throws -> String {
            model.supplyFailure(message, to: row, stage: stage)
            guard let event = model.recentFailures.first, let failure = event.failure,
                  failure.message == message, failure.stage == stage,
                  FailureReportView.reportText(for: failure, at: event.date).hasSuffix("\n" + message),
                  let displayed = model.installErrorText(for: row) else {
                throw DeskPortFailure("Raw failure or report changed")
            }
            let expected = stage == .install ? displayed : message
            try rows.render(FailureRow(failure: failure, date: event.date, iconPath: nil, report: {}),
                            expecting: expected, excluding: stale)
            return expected
        }

        // Replay retained English event payloads, including records without an
        // app name. The production reader must leave the underlying fields intact.
        func activity(_ row: UpdateResult, _ message: String, expected: String,
                      replacing stale: String? = nil, omitName: Bool = false) throws {
            var fields = ["appID": row.id, "fromVersion": "0.4.2", "toVersion": "0.4.5",
                          "trigger": "automatic", "status": message == late ? "notInstalled" : "deferred",
                          "reason": message]
            if !omitName { fields["appName"] = row.app.name }
            let json = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
            let event = DuoEvent(client: .app, payload: .unknown(kind: "automaticUpdate", json: json))
            let records = AutomaticUpdateActivity.rows(from: [event])
            guard records.count == 1, let item = records.first, item.fields == fields else {
                throw DeskPortFailure("Activity payload changed")
            }
            try rows.render(ActivityRow(row: item, expanded: .constant(false)), expecting: expected,
                            excluding: message == expected ? stale : message)
            if let stale, message != expected { try rows.expect(expected, excluding: stale) }
        }

        func check(_ entry: Entry) throws {
            switch entry {
            case .administrator, .explanation:
                model.refreshDeskPortFixture(protectedOld)
                let caption = model.manualAutomaticUpdateReason(protectedOld)
                try requireDeskPort(model.manualAutomaticUpdateReason(modern) == generic && generic != caption,
                                    "Incorrect modern administrator guidance")
                for (sample, expected, stale) in [(protectedOld, caption, generic), (modern, generic, caption),
                                                 (protectedOld, caption, generic)] {
                    model.refreshDeskPortFixture(sample)
                    guard let selected = model.results.first, selected == sample else {
                        throw DeskPortFailure("Wrong offer after refresh")
                    }
                    if entry == .explanation {
                        let explanation = ManualAutomaticUpdateExplanationButton(
                            result: selected, reason: model.manualAutomaticUpdateReason(selected))
                        try rows.render(explanation.acceptanceContent.frame(width: 340).font(.system(size: 13)),
                                        expecting: expected, excluding: stale)
                    } else {
                        try rows.render(AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: selected),
                                        expecting: expected, excluding: stale)
                    }
                }
                rows.close()
                try rows.render(AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: protectedOld),
                                expecting: caption, excluding: generic)
                try translation(caption, original: admin, name: protectedOld.app.name, language: language)
            case .quit:
                try exercise(legacy, prompt)
            case .lateAdministrator:
                try exercise(legacy, late)
            case .rollback:
                try exercise(legacy, prompt, surface: .rollback)
            case .rollbackAdministrator:
                try exercise(legacy, late, surface: .rollback)
            case .deferredNote:
                try exercise(legacy, prompt, note: true)
            case .detail:
                try exercise(legacy, prompt, surface: .detail)
            case .detailAdministrator:
                try exercise(legacy, late, surface: .detail)
            case .detailNote:
                try exercise(legacy, prompt, surface: .detail, note: true)
            case .diagnostics, .diagnosticsAdministrator, .renamedDiagnostics:
                let row = entry == .renamedDiagnostics ? alias : legacy
                let raw = entry == .diagnosticsAdministrator ? late : (entry == .renamedDiagnostics ? named : prompt)
                let first = try diagnostic(row, raw)
                let unrelated = try diagnostic(row, control, replacing: first)
                try requireDeskPort(unrelated == control, "Changed unrelated diagnostic")
                let restored = try diagnostic(row, raw, replacing: unrelated)
                _ = try diagnostic(row, raw, stage: .relaunch, replacing: restored == raw ? nil : restored)
                try translation(restored, original: raw, name: row.app.name, language: language)
            case .activity, .lateActivity, .renamedActivity:
                let row = entry == .renamedActivity ? alias : legacy
                let raw = entry == .lateActivity ? late : (entry == .renamedActivity ? named : prompt)
                model.supplyFailure(raw, to: row)
                let shown = model.installErrorText(for: row) ?? ""
                try activity(row, raw, expected: shown)
                try activity(row, control, expected: control, replacing: shown)
                try activity(row, raw, expected: shown, replacing: control)
                try translation(shown, original: raw, name: row.app.name, language: language)
            case .renamed:
                try exercise(alias, named)
            case .renamedRollback:
                try exercise(alias, named, surface: .rollback)
            case .renamedNote:
                try exercise(alias, named, note: true)
            case .renamedDetail:
                try exercise(alias, named, surface: .detail)
            case .renamedDetailNote:
                try exercise(alias, named, surface: .detail, note: true)
            case .replacement:
                // A rescan can find a different app under the same display
                // name and path. An old error must not identify the new copy.
                let replacement = offer(writable, bundleID: "invalid.other")
                for raw in [prompt, late] {
                    model.refreshDeskPortFixture(legacy)
                    model.supplyFailure(raw, to: legacy)
                    guard let localized = model.installErrorText(for: legacy) else {
                        throw DeskPortFailure("Missing original error")
                    }
                    try rows.render(DetailHeader(result: legacy, model: model), expecting: localized)
                    model.refreshDeskPortFixture(replacement)
                    try requireDeskPort(model.installErrorText(for: replacement) == raw,
                                        "Localized a different app's error")
                    try rows.render(DetailHeader(result: replacement, model: model), expecting: raw,
                                    excluding: localized == raw ? nil : localized)
                    _ = try diagnostic(replacement, raw, replacing: localized == raw ? nil : localized)
                    model.supplyNote(raw, to: replacement)
                    try requireDeskPort(model.installNote(for: replacement) == raw,
                                        "Localized a different app's note")
                    model.refreshDeskPortFixture(legacy)
                    try requireDeskPort(model.installNote(for: legacy) == localized,
                                        "Did not restore the original guidance")
                }
            case .unchanged:
                let genericRaw = "Automatic update needs administrator authorization."
                for (row, message) in [(legacy, "Quit Another App, then update again."), (alias, prompt),
                                       (legacy, named), (legacy, prompt + " More details."),
                                       (legacy, late + " More details."), (legacy, genericRaw)] {
                    model.supplyFailure(message, to: row)
                    try requireDeskPort(model.installErrorText(for: row) == message, "Changed unrelated error")
                    model.supplyNote(message, to: row)
                    try requireDeskPort(model.installNote(for: row) == message, "Changed unrelated note")
                    // Only the event viewer already translated the generic authorization reason.
                    try activity(row, message, expected: message == genericRaw ? generic : message)
                }
                try activity(legacy, prompt, expected: prompt, omitName: true)
            }
        }

        let label = language == "zh-Hans" ? "zh" : language.lowercased()
        let separate = ["en", "zh"].contains(label)
        var passed = true
        for entry in Entry.allCases {
            do {
                try check(entry)
                if separate { deskPortOutput("CASE \(entry.rawValue)-\(label)") }
            } catch {
                deskPortOutput("FAIL \(entry.rawValue) \(language) \(deskPortDiagnostic(error))", failure: true)
                passed = false
            }
        }
        if passed && label == "en" { deskPortOutput("CASE routing-and-reporting") }
        if passed && !separate { deskPortOutput("CASE guidance-\(label)") }
        return passed
    }

    // Both lanes unpack in their own scratch directory. The supervisor can
    // reclaim our entire fixture tree if the probe is interrupted.
    static func home(_ language: String) -> String {
        FileManager.default.currentDirectoryPath + "/DeskPort-" + language
    }

    static func launch(_ language: String) throws -> Bool {
        guard let binary = Bundle.main.executableURL?.path else { throw DeskPortFailure("No executable") }
        let base = home(language)
        let files = FileManager.default
        guard mkdir(base, 0o700) == 0 else { throw DeskPortFailure("Could not create a private fixture directory") }
        let result = Result { () throws -> Bool in
            try files.createDirectory(atPath: base + "/State", withIntermediateDirectories: false)
            let arguments = [binary, language, "-AppleLanguages", "(\"\(language)\")",
                             "-AppleLocale", language, "-ApplePersistenceIgnoreState", "YES"]
            let environment = ["HOME=" + base, "CFFIXED_USER_HOME=" + base, "TMPDIR=" + base,
                               "DUO_STATE_DIR=" + base + "/State", "DESKPORT_GROUP=\(getpgrp())"]
            var argv = arguments.map { strdup($0) } + [nil]
            var envp = environment.map { strdup($0) } + [nil]
            defer { (argv + envp).forEach { free($0) } }
            guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else {
                throw DeskPortFailure("Could not prepare language probe")
            }
            // Preserve the parent process group so a timeout stops the active child too.
            var pid: pid_t = 0
            guard posix_spawn(&pid, binary, nil, nil, &argv, &envp) == 0 else {
                throw DeskPortFailure("Could not launch language probe")
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 {
                if errno != EINTR { throw DeskPortFailure("Could not wait for language probe") }
            }
            try requireDeskPort(status & 0x7f == 0, "Abnormal exit in \(language)")
            return status == 0
        }
        try files.removeItem(atPath: base)
        try requireDeskPort(!files.fileExists(atPath: base), "Fixture cleanup failed")
        return try result.get()
    }

    @MainActor
    static func main() {
        var phase = "supervisor"
        do {
            let languages = Set(translations.keys).union(["en"])
            try requireDeskPort(Bundle.main.bundleIdentifier == "com.duoupdater.acceptance.deskport-guidance"
                && Set(Bundle.main.localizations).subtracting(["Base"]) == languages,
                "Wrong probe bundle or language set")
            if CommandLine.arguments.count == 1 {
                var passed = true
                for language in ["en", "zh-Hans"] + languages.subtracting(["en", "zh-Hans"]).sorted() {
                    phase = "supervisor \(language)"
                    if try !launch(language) { passed = false }
                }
                guard passed else { exit(1) }
                deskPortOutput("CASE all-bundle-languages")
                return
            }
            let language = CommandLine.arguments[1]
            try requireDeskPort(languages.contains(language), "Unexpected language")
            phase = "setup \(language)"
            let env = ProcessInfo.processInfo.environment
            let base = home(language)
            try requireDeskPort(Bundle.main.preferredLocalizations.first == language
                && env["HOME"] == base && env["CFFIXED_USER_HOME"] == base && env["TMPDIR"] == base
                && env["DUO_STATE_DIR"] == base + "/State" && DuoStateDirectory.base.path == base + "/State"
                && env["DESKPORT_GROUP"] == String(getpgrp()),
                "Expected an isolated \(language) process")
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            application.finishLaunching()
            phase = "routing-and-reporting \(language)"
            if try !test(language: language, root: DuoStateDirectory.base) { exit(1) }
        } catch {
            deskPortOutput("FAIL \(phase) \(deskPortDiagnostic(error))", failure: true)
            exit(1)
        }
    }
}
