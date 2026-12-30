
import SwiftUI
import Darwin

private extension AppListModel {
    func supplyBatch(_ targets: [BrewOutdatedFormula]) {
        brewChecked = true
        brewOutdatedFormulae = targets
    }
}

private struct BatchFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

@main @MainActor
private struct BatchProbe {
    static let expected = [
        "en": "Upgrades outdated formulae and eligible casks. Some casks may require an administrator password.",
        "de": "Aktualisiert veraltete Formeln und dafür infrage kommende Casks. Für einige Casks ist möglicherweise ein Administratorpasswort erforderlich.",
        "es": "Actualiza las fórmulas obsoletas y los casks aptos para la actualización. Algunos casks pueden requerir una contraseña de administrador.",
        "fr": "Met à jour les formules obsolètes et les casks éligibles. Certains casks peuvent nécessiter un mot de passe administrateur.",
        "it": "Aggiorna le formule obsolete e i cask idonei. Alcuni cask potrebbero richiedere una password di amministratore.",
        "ja": "古いフォーミュラと更新対象の Cask をアップグレードします。一部の Cask では管理者パスワードが必要になる場合があります。",
        "pt-BR": "Atualiza as fórmulas desatualizadas e os casks elegíveis. Alguns casks podem exigir uma senha de administrador.",
        "ru": "Обновляет устаревшие формулы и подходящие пакеты Cask. Для некоторых пакетов Cask может потребоваться пароль администратора.",
        "tr": "Güncel olmayan formülleri ve uygun Cask paketlerini yükseltir. Bazı Cask paketleri için yönetici parolası gerekebilir.",
        "zh-Hans": "升级过期的 formula 和符合条件的 Cask。部分 Cask 可能需要输入管理员密码。",
        "zh-Hant": "升級過期的 formula 和符合條件的 Cask。部分 Cask 可能需要輸入管理員密碼。",
    ]

    // Only inspect the probe window. A persistent label distinguishes a hidden
    // button from an unavailable accessibility tree during refresh.
    static func matches(_ help: String?) -> Bool {
        func read(_ node: AXUIElement, _ name: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
            return value
        }
        var seen: [AXUIElement] = []
        var complete = true
        var marker = false
        var buttons: [String] = []
        func visit(_ node: AXUIElement) {
            guard !seen.contains(where: { CFEqual($0, node) }) else { return }
            seen.append(node)
            guard let role = read(node, kAXRoleAttribute) as? String else {
                complete = false
                return
            }
            switch role {
            case kAXStaticTextRole:
                if read(node, kAXValueAttribute) as? String == "Batch fixture" { marker = true }
            case kAXButtonRole:
                buttons.append(read(node, kAXHelpAttribute) as? String ?? "")
            default:
                guard let children = read(node, kAXChildrenAttribute) as? [AXUIElement] else {
                    complete = false
                    return
                }
                for child in children { visit(child) }
            }
        }
        let app = AXUIElementCreateApplication(getpid())
        guard let windows = read(app, kAXWindowsAttribute) as? [AXUIElement], windows.count == 1 else { return false }
        visit(windows[0])
        return complete && marker && buttons == (help.map { [$0] } ?? [])
    }

    // Hold the real single-section list open across a deferred response.
    static func checkNotes() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 190),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        let source = Changelog.Entry(version: "1.0.3", date: "2026-12-29", items: [])
        let loaded = Changelog.Entry(version: source.version, date: source.date, items: ["Ready for testing"])
        var resume: CheckedContinuation<ChangelogEntriesView.LoadedEntry, Never>?
        let host = NSHostingView(rootView: ChangelogEntriesView(changelog: Changelog(entries: [source])) { _ in
            await withCheckedContinuation { resume = $0 }
        })
        window.contentView = host
        window.orderFrontRegardless()
        func table(_ view: NSView) -> NSTableView? {
            if let list = view as? NSTableView { return list }
            return view.subviews.lazy.compactMap { table($0) }.first
        }
        func sample(_ pending: Bool) throws -> (CGFloat, [Int]) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.65))
            guard let list = table(host), list.numberOfRows >= 2,
                  let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw BatchFailure("Missing changelog list")
            }
            let edge = list.rect(ofRow: 1).minY
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = CGFloat(image.pixelsHigh) / host.bounds.height
            let y = Int(edge * scale)
            guard y > 5, 2 * y < image.pixelsHigh else { throw BatchFailure("Missing header") }
            func red(_ x: Int, _ y: Int) throws -> Int {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    throw BatchFailure("Missing changelog pixels")
                }
                return Int(color.redComponent * color.alphaComponent * 255)
            }
            // The short fixture leaves the trailing header empty except for Copy.
            // The notes extend past the spinner. Require both regions to change.
            func hasInk(_ xs: Range<Int>, _ ys: Range<Int>) throws -> Bool {
                for x in xs {
                    for row in ys where try red(x, row) > 90 { return true }
                }
                return false
            }
            let width = image.pixelsWide
            guard try hasInk((width * 9 / 10)..<width, (y / 4)..<(y * 3 / 4)) == !pending,
                  try hasInk((width / 8)..<(width / 4), (y + 6)..<(2 * y)) == !pending else {
                throw BatchFailure("Unexpected copy glyph or notes during deferred load")
            }
            // Compare the center of the rule, clear of the text, icon and spinner.
            let strip = try ((y-5)...(y+5)).map { try red(width / 2, $0) }
            return (edge, strip)
        }
        let before = try sample(true)
        guard let finish = resume else { throw BatchFailure("No deferred notes") }
        finish.resume(returning: .init(entry: loaded))
        let after = try sample(false)
        guard before.0 == after.0 else { throw BatchFailure("Changelog header moved") }
        guard before.1 == after.1 else { throw BatchFailure("Changelog separator changed") }
    }

    static func checkSearchPrompts() throws {
        typealias Tab = WorkbenchWindowView.SidebarTab
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 48),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        @MainActor final class Query {
            var text = ""
            var binding: Binding<String> {
                Binding(get: { self.text }, set: { self.text = $0 })
            }
        }
        let initial = Query()
        let host = NSHostingView(rootView: Tab.apps.searchField(text: initial.binding))
        window.contentView = host
        window.orderFrontRegardless()
        func searchField(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }
        func expect(_ tab: Tab, _ prompt: String) throws {
            // A fresh binding exposes a coordinator still editing the previous tab.
            let query = Query()
            query.text = "loaded-\(tab)"
            host.rootView = tab.searchField(text: query.binding)
            let deadline = Date().addingTimeInterval(3)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                window.displayIfNeeded()
                if let field = searchField(in: host), field.placeholderString == prompt,
                   field.stringValue == "loaded-\(tab)" {
                    field.stringValue = "edited-\(tab)"
                    field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification,
                                                                     object: field))
                    guard query.text == "edited-\(tab)" else {
                        throw BatchFailure("Disconnected Workbench search binding for \(tab)")
                    }
                    return
                }
            } while Date() < deadline
            throw BatchFailure("Wrong Workbench search text or prompt for \(tab)")
        }
        try expect(.apps, "Search apps")
        try expect(.cli, "Search tools")
        try expect(.remote, "Search remote packages")
        try expect(.cli, "Search tools")
        try expect(.rollback, "Search apps")
        try expect(.apps, "Search apps")
    }

    static func test(_ help: String) throws {
        let domain = "com.duoupdater.acceptance.brew-guidance." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else { throw BatchFailure("No private suite") }
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.register(defaults: [UpdateSettings.testFlightDetectionKey: "off"])
        let model = AppListModel(prefs: Preferences(defaults: defaults))
        let cask = BrewOutdatedFormula(name: "sample", installedVersion: "1", currentVersion: "2", kind: .cask)
        let formula = BrewOutdatedFormula(name: "tool", installedVersion: "1", currentVersion: "2")
        model.supplyBatch([cask])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 160),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: VStack {
            Text(verbatim: "Batch fixture")
            BrewUpgradeAllButton(model: model).disabled(true)
        })
        window.center()
        window.orderFrontRegardless()
        func expect(_ value: String?, _ phase: String) throws {
            let deadline = Date().addingTimeInterval(4)
            var consecutive = 0
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                window.displayIfNeeded()
                consecutive = matches(value) ? consecutive + 1 : 0
                if consecutive == 2 { return }
            } while Date() < deadline
            throw BatchFailure("Wrong button or help during " + phase)
        }
        try expect(help, "cask only")
        model.supplyBatch([])
        try expect(nil, "empty refresh")
        model.supplyBatch([formula])
        try expect(help, "formula only")
        model.supplyBatch([])
        try expect(nil, "clear before mixed refresh")
        model.supplyBatch([formula, cask])
        try expect(help, "mixed refresh")
    }

    static func home(_ language: String) -> String {
        FileManager.default.currentDirectoryPath + "/Batch-" + language
    }

    static func launch(_ language: String) throws -> Bool {
        guard let binary = Bundle.main.executableURL?.path else { throw BatchFailure("No executable") }
        let base = home(language)
        let files = FileManager.default
        guard mkdir(base, 0o700) == 0 else { throw BatchFailure("Could not create a private fixture directory") }
        let result = Result { () throws -> Bool in
            try files.createDirectory(atPath: base + "/State", withIntermediateDirectories: false)
            let arguments = [binary, language, "-AppleLanguages", "(\"\(language)\")",
                             "-AppleLocale", language, "-ApplePersistenceIgnoreState", "YES"]
            let environment = ["HOME=" + base, "CFFIXED_USER_HOME=" + base, "TMPDIR=" + base,
                               "DUO_STATE_DIR=" + base + "/State", "BATCH_GROUP=\(getpgrp())"]
            var argv = arguments.map { strdup($0) } + [nil]
            var envp = environment.map { strdup($0) } + [nil]
            defer { (argv + envp).forEach { free($0) } }
            guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else {
                throw BatchFailure("Could not prepare language probe")
            }
            // Preserve the parent process group so a timeout stops the active child too.
            var pid: pid_t = 0
            guard posix_spawn(&pid, binary, nil, nil, &argv, &envp) == 0 else {
                throw BatchFailure("Could not launch language probe")
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 {
                if errno != EINTR { throw BatchFailure("Could not wait for language probe") }
            }
            guard status & 0x7f == 0 else { throw BatchFailure("Abnormal exit") }
            return status == 0
        }
        try files.removeItem(atPath: base)
        guard !files.fileExists(atPath: base) else { throw BatchFailure("Cleanup failed") }
        return try result.get()
    }

    static func main() {
        do {
            guard Bundle.main.bundleIdentifier == "com.duoupdater.acceptance.brew-guidance",
                  Set(Bundle.main.localizations).subtracting(["Base"]) == Set(expected.keys)
            else { throw BatchFailure("Wrong bundle or languages") }
            if CommandLine.arguments.count == 1 {
                for language in expected.keys.sorted() {
                    guard try launch(language) else { exit(1) }
                    if language == "en" { print("CASE workbench-search-prompts") }
                    print("CASE batch-help-" + language.lowercased())
                }
                return
            }
            let language = CommandLine.arguments[1]
            let env = ProcessInfo.processInfo.environment
            guard let help = expected[language], Bundle.main.preferredLocalizations.first == language,
                  env["BATCH_GROUP"] == String(getpgrp()), env["HOME"] == home(language),
                  env["CFFIXED_USER_HOME"] == home(language), env["TMPDIR"] == home(language),
                  DuoStateDirectory.base.path == home(language) + "/State"
            else { throw BatchFailure("Wrong language or fixture environment") }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            try test(help)
            if language == "en" {
                try checkNotes()
                try checkNotes()
                print("CASE changelog-deferred-header")
                try checkSearchPrompts()
                try testTabs()
                testBreakingJumps()
            }
        } catch {
            let message = (error as? BatchFailure)?.message ?? "Fixture I/O failed"
            FileHandle.standardError.write(Data(("FAIL " + message + "\n").utf8))
            exit(1)
        }
    }
}
