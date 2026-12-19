import DuoUpdaterCore
import Foundation

// Keep the installed copy fixed while switching the offered package.
struct RamboxOffers {
    let unknown: UpdateResult
    let recognized: UpdateResult
    let crossing: UpdateResult
    let reason: String

    init() throws {
        let app = InstalledApp(
            name: "Rambox", bundleID: "com.rambox", shortVersion: "2.7.1", buildVersion: nil,
            path: DuoStateDirectory.base.appendingPathComponent("Rambox.app"),
            isMASApp: false, sparkleFeedURL: nil)
        func offer(_ package: String, version: String = "2.7.2", kind: VendorInstallerKind = .zip) -> UpdateResult {
            let remote = RemoteVersion(
                shortVersion: version, version: nil, marketingMatchesBundle: true,
                downloadURL: URL(string: "https://example.invalid/\(package)"),
                pageURL: URL(string: "https://example.invalid/releases/v\(version)"),
                sourceName: "GitHub", vendorInstallerKind: kind)
            return UpdateResult(app: app, remote: remote,
                                status: UpdateChecker.evaluate(installed: app, remote: remote))
        }
        unknown = offer("RamboxPro.zip")
        recognized = offer("Rambox-2.7.2-mac.zip")
        crossing = offer("Rambox-3.1.2-mac.dmg", version: "3.1.2", kind: .dmg)
        guard unknown.hasUpdate, recognized.hasUpdate, unknown.id == recognized.id,
              let gate = OneClickGateRegistry.withholding(app, offering: unknown.remote, fresh: true),
              case .installedVersion = gate.requirement,
              !OneClickGateRegistry.gates.contains(where: { $0.reason == gate.reason }),
              OneClickGateRegistry.versionWarning(for: app, offering: unknown.remote) == nil,
              OneClickGateRegistry.withholding(app, offering: recognized.remote, fresh: true) == nil else {
            throw Failure("Expected the unnamed Rambox package to be withheld and the 2.x package to be eligible")
        }
        reason = gate.reason
    }

    @MainActor
    func checkMigration(_ model: AppListModel, language: Language, inspect: InspectNote) async throws {
        guard crossing.hasUpdate, crossing.id == unknown.id,
              let migration = OneClickGateRegistry.versionWarning(for: crossing.app, offering: crossing.remote),
              migration != reason else { throw Failure("Expected the Rambox 2 to 3 migration gate") }
        let warning = AutomaticUpdateReasonText.display(migration)
        let words = language == .en ? ["Rambox 3", "account one way", "install Rambox 3 yourself"]
                                    : ["Rambox 3", "账户迁移无法撤销", "手动安装"]
        try require(words.allSatisfy { warning.contains($0) }, "Missing irreversible migration instructions")
        defer { model.supplyGuidanceNote(nil, for: crossing) }
        // Check settings before mounting the menu row so its note cannot
        // satisfy the accessibility assertion for the settings caption.
        let sequence = [crossing, unknown, crossing]
        for row in sequence {
            model.supplyGuidanceResult(row, digest: false)
            let caption = row.remote == crossing.remote ? warning : AutomaticUpdateReasonText.display(reason)
            try require(!model.canAutoInstall(row) && model.rowState(for: row) == .updateAvailable(.detectionOnly)
                        && model.manualAutomaticUpdateReason(row) == caption,
                        "Wrong Rambox migration instructions in settings")
            try await checkLabel(caption, in: AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: row))
        }
        for stored in [migration, reason] {
            model.supplyGuidanceNote(stored, for: crossing)
            for row in sequence {
                model.supplyGuidanceResult(row, digest: false)
                let raw = row.remote == crossing.remote ? migration : reason
                let note = stored == raw ? AutomaticUpdateReasonText.display(raw) : nil
                try require(model.installNotes[row.id] == stored && model.installNote(for: row) == note,
                            "Wrong Rambox note after switching manual packages")
                try await inspect(row, note, row.remote == crossing.remote ? .majorUpgrade : .open)
            }
        }
    }

    @MainActor
    func checkSettings(_ model: AppListModel, language: Language) async throws {
        let warning = AutomaticUpdateReasonText.display(reason)
        let words = language == .en ? ["edition", "own updater"] : ["发行版", "内置的更新功能"]
        try require((language == .en) == (warning == reason) && words.allSatisfy { warning.contains($0) },
                    "Missing localized edition or own-updater instruction")
        for result in [unknown, recognized, unknown] {
            model.supplyGuidanceResult(result, digest: false)
            let supported = result.remote == recognized.remote
            let route: UpdateRoute = supported ? .autoInstall : .detectionOnly
            try require(model.results.first?.remote == result.remote
                        && model.canAutoInstall(result) == supported
                        && model.installsAutomatically(result) == supported
                        && model.canConfigureAutomaticUpdates(result) == supported
                        && model.rowState(for: result) == .updateAvailable(route),
                        "Wrong Rambox route for recognized=\(supported)")
            let caption = supported ? IgnoredSettingsPage.displayPath(result.app.path.path)
                                    : model.manualAutomaticUpdateReason(result)
            if !supported {
                try require(caption == warning, "The manual settings reason ignored the edition gate")
                diagnostic("\(language.identifier) Rambox settings \(caption)")
            }
            try await checkLabel(caption, in: AutomaticUpdateAppRow(prefs: model.prefs, model: model, result: result))
        }
    }

    @MainActor
    func checkNotes(_ model: AppListModel, inspect: InspectNote) async throws {
        let warning = AutomaticUpdateReasonText.display(reason)
        let other = "Installer reported: \(reason)."
        defer { model.supplyGuidanceNote(nil, for: unknown) }
        for record in [reason, other] {
            model.supplyGuidanceNote(record, for: unknown)
            for result in [unknown, recognized, unknown] {
                model.supplyGuidanceResult(result, digest: false)
                let supported = result.remote == recognized.remote
                let expected = record == other ? other : (supported ? nil : warning)
                try require(model.installNotes[result.id] == record && model.installNote(for: result) == expected,
                            "Rambox note lost its owner, original text or package")
                try await inspect(result, expected, supported ? .update : .open)
            }
        }
    }
}
