import DuoUpdaterCore
import Foundation

// Same installed copy, version, source and release page. Only the package
// name changes. Ask the registry for the unlisted reason, never the catalog.
struct RamboxOffers {
    let unknown: UpdateResult
    let recognized: UpdateResult
    let reason: String

    init() throws {
        let app = InstalledApp(
            name: "Rambox", bundleID: "com.rambox", shortVersion: "2.7.1", buildVersion: nil,
            path: DuoStateDirectory.base.appendingPathComponent("Rambox.app"),
            isMASApp: false, sparkleFeedURL: nil)
        func offer(_ package: String) -> UpdateResult {
            let remote = RemoteVersion(
                shortVersion: "2.7.2", version: nil, marketingMatchesBundle: true,
                downloadURL: URL(string: "https://example.invalid/\(package)"),
                pageURL: URL(string: "https://example.invalid/releases/v2.7.2"),
                sourceName: "GitHub", vendorInstallerKind: .zip)
            return UpdateResult(app: app, remote: remote,
                                status: UpdateChecker.evaluate(installed: app, remote: remote))
        }
        unknown = offer("RamboxPro.zip")
        recognized = offer("Rambox-2.7.2-mac.zip")
        guard unknown.hasUpdate, recognized.hasUpdate, unknown.id == recognized.id,
              let gate = OneClickGateRegistry.withholding(app, offering: unknown.remote, fresh: true),
              case .installedVersion = gate.requirement,
              !OneClickGateRegistry.gates.contains(where: { $0.reason == gate.reason }),
              OneClickGateRegistry.versionWarning(for: app, offering: unknown.remote) == nil,
              OneClickGateRegistry.withholding(app, offering: recognized.remote, fresh: true) == nil else {
            throw Failure("Expected only the unnamed Rambox package to be withheld")
        }
        reason = gate.reason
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
