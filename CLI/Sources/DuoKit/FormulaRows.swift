import Foundation
import DuoUpdaterCore

/// Homebrew owns the rack, even when a leaf has no executable by that name.
enum FormulaRows {
    typealias Row = CLIToolRows.Row
    typealias Installation = (prefix: String, service: BrewFormulaService)

    static func rows(checked: Bool) async -> [Row] {
        do {
            return try await inventory(checked: checked)
        } catch {
            FileHandle.standardError.write(Data("duo: could not read Homebrew formulae\n".utf8))
            return []
        }
    }

    static func inventory(checked: Bool) async throws -> [Row] {
        guard let installation = BrewFormulaService.selectedInstallation(offline: !checked) else { return [] }
        return try await read(installation, checked: checked)
    }

    static func read(_ installation: Installation, checked: Bool) async throws -> [Row] {
        let (prefix, service) = installation
        let leaves = try await service.installedLeaves()
        guard !leaves.isEmpty else { return [] }
        guard checked else {
            return leaves.map { Row(formula: $0, prefix: prefix, checked: false) }
        }
        async let updates = try? service.outdated()
        let report = await service.installedReport()
        let offers = await updates
        let unchecked = Set(report.unchecked.filter { $0.kind == .formula }.flatMap {
            [$0.fullName, $0.leafName].compactMap { $0 }
        })
        return BrewFormulaService.merge(leaves, outdated: offers ?? []).map { leaf in
            let uncertain = offers == nil || !report.uncheckedFormulaeRead || unchecked.contains(leaf.name)
                || report.lifecycles[leaf.name]?.stage == .disabled || leaf.installedVersion == "—"
                || report.headInstalls[leaf.name] != nil || leaf.availableVersion == "HEAD"
            return Row(formula: leaf, prefix: prefix, checked: true, uncertain: uncertain)
        }
    }

    static func plan(_ rows: [Row]) -> [Row] {
        rows.filter { $0.tool == "formula" && $0.canUpdate == true }
    }

    static func preview(_ rows: [Row], json: Bool, dryRun: Bool) {
        for row in rows {
            if json {
                if dryRun { NDJSON.emit(payload(row, outcome: "planned")) }
            } else {
                print(TerminalText.printable("Will upgrade brew/\(row.name)  \(row.installedVersion ?? "?") → \(row.latestVersion ?? "?")"))
            }
        }
    }

    static func payload(_ row: Row, outcome: String) -> [String: Any] {
        ["tool": row.tool, "manager": "brew", "item": row.name, "name": row.name, "path": row.path,
         "root": row.root ?? "", "installedVersion": row.installedVersion ?? "?",
         "latestVersion": row.latestVersion ?? "?", "applied": outcome == "installed", "outcome": outcome]
    }

    static func upgrade(_ row: Row) async -> CLIToolRows.Result {
        do {
            guard let installation = BrewFormulaService.selectedInstallation(), installation.prefix == row.root else {
                return .init(outcome: .skipped, reason: "Homebrew installation changed since the check")
            }
            let current = try await read(installation, checked: true).first { $0.name == row.name }
            if current?.unchecked == true {
                return .init(outcome: .failed, reason: "could not recheck the Homebrew formula")
            }
            guard current == row, BrewFormulaService.selectedPrefix == row.root else {
                return .init(outcome: .skipped, reason: "Homebrew installation or update changed since the check")
            }
            try Task.checkCancellation()
            try await installation.service.upgrade(formula: row.name, refreshBeforeUpgrade: false) { line in
                FileHandle.standardError.write(Data((TerminalText.printable(line) + "\n").utf8))
            }
            let after = try await installation.service.installedLeaves().first { $0.name == row.name }
            guard let version = after?.installedVersion, version != row.installedVersion,
                  version != "—", version == row.latestVersion else {
                return .init(outcome: .failed, reason: "could not confirm the offered version after brew upgrade")
            }
            return .init(outcome: .installed, version: version)
        } catch is CancellationError {
            return .init(outcome: .cancelled)
        } catch {
            return .init(outcome: .failed, reason: "Homebrew could not verify or upgrade the formula")
        }
    }

    static func apply(_ rows: [Row], json: Bool, tally: inout Install.Tally) async {
        for row in rows {
            let result = Task.isCancelled ? CLIToolRows.Result(outcome: .cancelled)
                : await InstallJobs.run("brew-formula:" + row.path, cancelStands: true) { await upgrade(row) }
            tally.record(result.outcome)
            if json {
                var item = payload(row, outcome: result.outcome.rawValue)
                item["version"] = result.version
                item["reason"] = result.reason
                NDJSON.emit(item)
            } else {
                print(TerminalText.printable("brew/\(row.name)  \(result.outcome.rawValue) \(result.version ?? result.reason ?? "")"))
            }
        }
    }
}
