import Foundation
import DuoUpdaterCore

public enum FormulaProbe {
    struct Failure: Error { let message: String }

    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message: message) }
    }

    // Capture the real command's stdout, including the schema and exit status.
    static func command(_ expected: Int32, _ run: () async -> Int32) async throws -> [[String: Any]] {
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        guard saved >= 0, let file = tmpfile() else { throw Failure(message: "capture") }
        defer { fclose(file); close(saved) }
        try require(dup2(fileno(file), STDOUT_FILENO) >= 0, "redirect")
        let code = await run()
        fflush(stdout)
        try require(dup2(saved, STDOUT_FILENO) >= 0, "restore")
        try require(code == expected, "unexpected exit \(code) expected \(expected)")
        rewind(file)
        let bytes = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false).readDataToEndOfFile()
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
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")/.." || exit 9
        echo "$*" >> calls
        v=$(cat version)
        case "$*" in
          leaves) printf 'aliyun-cli\npinned\nremoved\n' ;;
          'list --formula --versions') printf 'aliyun-cli %s\npinned 1\nremoved 1\ndep 1\n' "$v" ;;
          'list --formula --full-name') printf 'aliyun-cli\npinned\nremoved\ndep\n' ;;
          'info --json=v2 --installed') echo '{"formulae":[{"name":"aliyun-cli"},{"name":"pinned"},{"name":"dep"}],"casks":[]}' ;;
          formulae) printf 'aliyun-cli\npinned\ndep\n' ;;
          casks) echo removed ;;
          'outdated --formula --json=v2')
            [ ! -f stale ] || { echo '{"formulae":[]}'; exit 0; }
            echo '{"formulae":[{"name":"aliyun-cli","installed_versions":["1"],"current_version":"2"},{"name":"pinned","installed_versions":["1"],"current_version":"2","pinned":true},{"name":"dep","installed_versions":["1"],"current_version":"2"},{"name":"removed","installed_versions":["1"],"current_version":"2"}],"casks":[{"token":"gui"}]}' ;;
          'upgrade --formula --dry-run -- aliyun-cli') exit 0 ;;
          'upgrade --formula -- aliyun-cli') [ -f stuck ] || echo 2 > version ;;
          *) echo bad >> unexpected; exit 9 ;;
        esac
        """#
        try script.write(toFile: "bin/brew", atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: "bin/brew")
        try "1".write(toFile: "version", atomically: true, encoding: .utf8)
        func calls() throws -> [String] {
            try String(contentsOfFile: "calls", encoding: .utf8).components(separatedBy: .newlines).filter { !$0.isEmpty }
        }
        var check = Check.Options()
        check.json = true
        check.checkForUpdates = false
        let listed = try await command(0) { await Check.run(check) }
        try require(listed.compactMap { $0["item"] as? String }.sorted() == ["aliyun-cli", "pinned", "removed"]
            && listed.first?["installedVersion"] as? String == "1"
            && listed.allSatisfy { $0["tool"] as? String == "formula" && $0["latestVersion"] == nil }
            && (try calls()).sorted() == ["leaves", "list --formula --versions"], "local inventory")
        print("CASE local-leaves")
        check.checkForUpdates = true
        check.queries = ["brew/aliyun-cli", "pinned", "removed"]
        let checked = try await command(1) { await Check.run(check) }
        try require(checked.count == 2 && checked.first?["name"] as? String == "aliyun-cli"
            && checked.first?["latestVersion"] as? String == "2" && checked.first?["hasUpdate"] as? Bool == true
            && checked.last?["state"] as? String == "unknown", "eligible formula")
        print("CASE checked-offers")
        let tools = await FormulaRows.rows(checked: true)
        let same = CLIToolRows.Row(CLIToolSighting(kind: .npm, path: "/fixture/npm", version: "1", name: "aliyun-cli"))
        let selected = try Inventory.select([], tools: tools, matching: ["aliyun-cli", "brew/aliyun-cli"]).get()
        try require(selected.tools.map(\.tool) == ["formula"]
            && (try? Inventory.select([], tools: tools, matching: ["aliyun"]).get()) == nil
            && (try? Inventory.select([], tools: tools + [same], matching: ["aliyun-cli"]).get()) == nil, "exact target")
        print("CASE exact-and-ambiguous")
        var install = Install.Options()
        install.json = true
        install.assumeYes = true
        install.all = true
        install.dryRun = true
        let preview = try await command(1) { await Install.run(install) }
        try require(preview.count == 1 && preview.first?["outcome"] as? String == "planned"
            && preview.first?["item"] as? String == "aliyun-cli"
            && !(try calls()).contains { $0.hasPrefix("upgrade") }, "read-only preview")
        print("CASE preview-all")
        install.dryRun = false
        install.all = false
        install.queries = ["brew/aliyun-cli"]
        let installed = try await command(0) { await Install.run(install) }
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
        try "".write(toFile: "stuck", atomically: true, encoding: .utf8)
        install.all = true
        install.queries = []
        let failed = try await command(1) { await Install.run(install) }
        try require(failed.count == 1 && failed.first?["outcome"] as? String == "failed"
            && failed.first?["applied"] as? Bool == false && !fm.fileExists(atPath: "unexpected"), "unverified write")
        print("CASE stale-and-unchanged")
    }
}
