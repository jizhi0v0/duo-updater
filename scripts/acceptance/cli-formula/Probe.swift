import Foundation
import DuoUpdaterCore

struct FixtureProvider: CLIToolProvider {
    let kind = CLIToolKind.fx
    let path = "/fixture/bin/fx"
    func scan() async -> [CLIToolSighting] { [.init(kind: kind, path: path, version: "1")] }
    func check() async -> CLIToolReport {
        let status = CLIToolStatus(
            kind: kind, path: path, installedVersion: "1", latestVersion: "2", channel: nil,
            state: .updateAvailable, oneClick: .init(executable: path, arguments: ["update"], pathPrefix: nil),
            withheld: nil, note: nil, detail: .fx(FxInstall(path: path, version: "1")))
        return CLIToolReport(kind: kind, statuses: [status], context: .fx(FxSettings()))
    }
    func update(_ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void) async -> CLIToolUpdateOutcome {
        // Every CLI command runs in a new process. Persist the actual target
        // before reporting success so even an update followed by refusal is visible.
        do {
            let log = try FileHandle(forWritingTo: URL(fileURLWithPath: "provider-updates"))
            try log.seekToEnd()
            try log.write(contentsOf: Data((status.path + "\n").utf8))
            try log.close()
        } catch {
            fatalError("could not record fixture provider update")
        }
        precondition(status.path == path)
        return .updated(version: "2")
    }
    func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog { Changelog(entries: []) }
}

public enum FormulaProbe {
    struct Failure: Error { let message: String }

    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message: message) }
    }

    static func command(_ expected: Int32, _ arguments: [String]) async throws -> [[String: Any]] {
        let result = try await ChildProcess.run(
            Bundle.main.executableURL!.path, arguments + ["--json"], onCancel: .runToCompletion)
        try require(result.terminationStatus == expected, "exit \(result.terminationStatus) expected \(expected)")
        let bytes = result.standardOutput
        if expected == 2 {
            try require(bytes.isEmpty, "unexpected output for failed selection")
            return []
        }
        let rows = try bytes.split(separator: 10).map { try JSONSerialization.jsonObject(with: Data($0)) as! [String: Any] }
        try require(rows.first?["schemaVersion"] as? Int == 2, "schema")
        return Array(rows.dropFirst())
    }

    public static func run() async throws {
        let fm = FileManager.default
        let old = fm.currentDirectoryPath
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        defer {
            precondition(fm.changeCurrentDirectoryPath(old))
            do { try fm.removeItem(at: root) } catch { fatalError("fixture cleanup failed") }
        }
        try require(fm.changeCurrentDirectoryPath(root.path), "fixture directory")
        try Data().write(to: root.appendingPathComponent("provider-updates"))
        func providerUpdates() throws -> [String] {
            try String(contentsOf: root.appendingPathComponent("provider-updates"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")/.." || exit 9
        echo "$*" >> calls
        if [ -f offline ]; then
          [ "$HOMEBREW_NO_AUTO_UPDATE:$HOMEBREW_NO_INSTALL_FROM_API:$HOMEBREW_NO_ANALYTICS" = 1:1:1 ] || exit 8
        fi
        [ ! -f broken ] || exit 7
        [ "$HOMEBREW_NO_AUTO_UPDATE" = 1 ] || touch unexpected
        v=$(cat version)
        case "$*" in
          leaves) printf 'zulu\naliyun-cli\npinned\nremoved\n' ;;
          'list --formula --versions') printf 'zulu 1.5\naliyun-cli %s\npinned 3\nremoved 4\ndep 1\n' "$v" ;;
          'list --formula --full-name') printf 'zulu\naliyun-cli\npinned\nremoved\ndep\n' ;;
          'info --json=v2 --installed') echo '{"formulae":[{"name":"zulu"},{"name":"aliyun-cli"},{"name":"pinned"},{"name":"dep"}],"casks":[]}' ;;
          formulae) printf 'zulu\naliyun-cli\npinned\ndep\n' ;;
          casks) echo removed ;;
          'outdated --formula --json=v2')
            [ ! -f noverdict ] || exit 7
            [ ! -f head ] || { echo '{"formulae":[{"name":"aliyun-cli","installed_versions":["HEAD-old"],"current_version":"HEAD"}]}'; exit 0; }
            [ ! -f stale ] || { echo '{"formulae":[]}'; exit 0; }
            extra=''
            if [ ! -f withdrawn ]; then extra='{"name":"zulu","installed_versions":["1.5"],"current_version":"2"},'; fi
            echo '{"formulae":['"$extra"'{"name":"aliyun-cli","installed_versions":["1"],"current_version":"2"},{"name":"pinned","installed_versions":["3"],"current_version":"4","pinned":true},{"name":"dep","installed_versions":["1"],"current_version":"2"},{"name":"removed","installed_versions":["4"],"current_version":"5"}],"casks":[{"token":"gui"}]}' ;;
          'upgrade --formula --dry-run -- aliyun-cli') exit 0 ;;
          'upgrade --formula -- aliyun-cli') touch withdrawn; [ -f stuck ] || echo 2 > version ;;
          *) echo bad >> unexpected; exit 9 ;;
        esac
        """#
        try script.write(toFile: "bin/brew", atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: "bin/brew")
        try "1".write(toFile: "version", atomically: true, encoding: .utf8)
        func calls() throws -> [String] {
            try String(contentsOfFile: "calls", encoding: .utf8).components(separatedBy: .newlines).filter { !$0.isEmpty }
        }
        try "".write(toFile: "offline", atomically: true, encoding: .utf8)
        let listed = try await command(0, ["list"])
        let versions = ["aliyun-cli": "1", "pinned": "3", "removed": "4", "zulu": "1.5"]
        try require(listed.count == versions.count + 1
            && listed.compactMap { $0["item"] as? String }.sorted() == versions.keys.sorted()
            && listed.first?["installedVersion"] as? String == "1"
            && listed.first?["tool"] as? String == "fx"
            && listed.dropFirst().allSatisfy { row in
                guard let key = row["item"] as? String, let version = versions[key] else { return false }
                return row["tool"] as? String == "formula" && row["latestVersion"] == nil
                    && row["installedVersion"] as? String == version
            }
            && (try calls()).sorted() == ["leaves", "list --formula --versions"], "local inventory")
        try fm.removeItem(atPath: "offline")
        print("CASE local-leaves")
        let checked = try await command(1, ["check", "brew/aliyun-cli", "pinned", "fx", "removed"])
        try require(checked.count == 3 && checked[1]["tool"] as? String == "fx" && checked[1]["hasUpdate"] as? Bool == true && checked.first?["name"] as? String == "aliyun-cli"
            && checked.first?["latestVersion"] as? String == "2" && checked.first?["hasUpdate"] as? Bool == true
            && checked.last?["state"] as? String == "unknown", "eligible formula")
        print("CASE checked-offers")
        let tools = try await FormulaRows.inventory(checked: true)
        let same = CLIToolRows.Row(CLIToolSighting(kind: .npm, path: "/fixture/npm", version: "1", name: "aliyun-cli"))
        let selected = try Inventory.select([], tools: tools, matching: ["aliyun-cli", "brew/aliyun-cli"]).get()
        try require(selected.tools.map(\.tool) == ["formula"]
            && (try? Inventory.select([], tools: tools, matching: ["aliyun"]).get()) == nil
            && (try? Inventory.select([], tools: tools + [same], matching: ["aliyun-cli"]).get()) == nil, "exact target")
        print("CASE exact-and-ambiguous")
        try "".write(toFile: "broken", atomically: true, encoding: .utf8)
        _ = try await command(2, ["list", "fx"])
        _ = try await command(2, ["check", "fx"])
        _ = try await command(2, ["install", "fx", "--yes"])
        let path = FixtureProvider().path
        _ = try await command(2, ["install", "--all", "--yes"])
        _ = try await command(2, ["install", path, "fx", "--yes"])
        let exactList = try await command(0, ["list", path])
        let exactCheck = try await command(1, ["check", path])
        try require(try providerUpdates().isEmpty, "a rejected or read-only request updated a tool")
        let exactInstall = try await command(0, ["install", path, "--yes"])
        try require(try providerUpdates() == [path], "expected exactly one authorized tool update")
        try require([exactList, exactCheck, exactInstall].allSatisfy {
            $0.count == 1 && $0[0]["tool"] as? String == "fx" && $0[0]["path"] as? String == path
        } && exactList[0]["installedVersion"] as? String == "1"
            && exactCheck[0]["latestVersion"] as? String == "2"
            && exactInstall[0]["outcome"] as? String == "installed"
            && exactInstall[0]["version"] as? String == "2"
            && !(try calls()).contains { $0.hasPrefix("upgrade") }, "existing exact path")
        print("CASE exact-tool-without-formula-inventory")
        try fm.removeItem(atPath: "broken")
        print("CASE incomplete-inventory")
        for flag in ["noverdict", "head"] {
            try "".write(toFile: flag, atomically: true, encoding: .utf8)
            let refused = try await command(1, ["install", "brew/aliyun-cli", "--yes"])
            try require(refused.count == 1 && refused.first?["outcome"] as? String == "skipped"
                && refused.first?["applied"] as? Bool == false && refused.first?["reason"] != nil
                && !(try calls()).contains { $0.hasPrefix("upgrade") }, "unconfirmed eligibility")
            try fm.removeItem(atPath: flag)
        }
        try "".write(toFile: "noverdict", atomically: true, encoding: .utf8)
        let lost = await FormulaRows.upgrade(selected.tools[0])
        try require(lost.outcome == .failed && !(try calls()).contains { $0.hasPrefix("upgrade") }, "failed recheck")
        try fm.removeItem(atPath: "noverdict")
        print("CASE unknown-offer")
        print("CASE head-withheld")
        let preview = try await command(1, ["install", "--all", "--dry-run", "--yes"])
        try require(preview.compactMap { $0["item"] as? String } == ["aliyun-cli", "zulu"]
            && preview.allSatisfy { $0["outcome"] as? String == "planned" && $0["applied"] as? Bool == false }
            && !(try calls()).contains { $0.hasPrefix("upgrade") }, "read-only preview")
        print("CASE preview-all")
        let named = try await command(1, ["install", "brew/aliyun-cli", "--dry-run", "--yes"])
        try require(named.count == 1 && named.first?["item"] as? String == "aliyun-cli"
            && named.first?["outcome"] as? String == "planned" && named.first?["applied"] as? Bool == false
            && !(try calls()).contains { $0.hasPrefix("upgrade") }, "named preview")
        print("CASE preview-named")
        let other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.copyItem(at: root.appendingPathComponent("bin/brew"), to: other.appendingPathComponent("bin/brew"))
        try fm.copyItem(at: root.appendingPathComponent("version"), to: other.appendingPathComponent("version"))
        try require(fm.changeCurrentDirectoryPath(other.path), "switch prefix")
        let otherRows = try await FormulaRows.inventory(checked: true)
        let moved = await FormulaRows.upgrade(selected.tools[0])
        try require(otherRows.first?.latestVersion == "2" && otherRows.first?.root != selected.tools[0].root
            && moved.outcome == .skipped && !(try calls()).contains { $0.hasPrefix("upgrade") }, "changed prefix")
        try require(fm.changeCurrentDirectoryPath(root.path), "restore prefix")
        try require(!(try calls()).contains { $0.hasPrefix("upgrade") }, "no original write")
        print("CASE changed-prefix")
        let installed = try await command(0, ["install", "brew/aliyun-cli", "--yes"])
        try require(installed.count == 1 && installed.first?["outcome"] as? String == "installed"
            && installed.first?["version"] as? String == "2"
            && (try calls()).filter { $0.hasPrefix("upgrade") } == [
                "upgrade --formula --dry-run -- aliyun-cli", "upgrade --formula -- aliyun-cli"], "verified write")
        print("CASE named-upgrade")
        try "1".write(toFile: "version", atomically: true, encoding: .utf8)
        try "".write(toFile: "stale", atomically: true, encoding: .utf8)
        let changed = await FormulaRows.upgrade(selected.tools[0])
        try require(changed.outcome == .skipped && (try calls()).filter { $0.hasPrefix("upgrade") }.count == 2, "stale")
        try fm.removeItem(atPath: "stale")
        try fm.removeItem(atPath: "withdrawn")
        try require(try providerUpdates() == [path], "formula or preview updated an unrelated tool")
        let batch = try await command(0, ["install", "--all", "--yes"])
        try require(try providerUpdates() == [path, path], "expected one additional batch tool update")
        try require(batch.count == 3 && batch[0]["tool"] as? String == "fx"
            && batch[0]["outcome"] as? String == "installed" && batch[0]["version"] as? String == "2"
            && batch[1]["item"] as? String == "aliyun-cli" && batch[1]["outcome"] as? String == "installed"
            && batch[2]["item"] as? String == "zulu" && batch[2]["outcome"] as? String == "skipped"
            && (try calls()).filter { $0.hasPrefix("upgrade --formula -- ") } == Array(repeating: "upgrade --formula -- aliyun-cli", count: 2)
            && !fm.fileExists(atPath: "unexpected"), "per-target recheck and provider preservation")
        print("CASE mixed-batch")
        try "1".write(toFile: "version", atomically: true, encoding: .utf8)
        try "".write(toFile: "stuck", atomically: true, encoding: .utf8)
        let failed = try await command(1, ["install", "brew/aliyun-cli", "--yes"])
        try require(failed.count == 1 && failed.first?["outcome"] as? String == "failed"
            && failed.first?["applied"] as? Bool == false && !fm.fileExists(atPath: "unexpected"), "unverified write")
        print("CASE stale-and-unchanged")
    }
}
