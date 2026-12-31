import AppKit
import DuoKit
import DuoUpdaterCore

@main @MainActor
enum AliyunAcceptance {
    static func main() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            try await exercise(root.resolvingSymlinksInPath())
        } catch {
            try fm.removeItem(at: root)
            throw error
        }
        try fm.removeItem(at: root)
    }

    static func exercise(_ home: URL) async throws {
        let fm = FileManager.default
        let plugins = home.appendingPathComponent(".aliyun/plugins")
        let keg = home.appendingPathComponent("Cellar/aliyun-cli/3.7.7")
        let program = keg.appendingPathComponent("bin/aliyun")
        let receipt = keg.appendingPathComponent("INSTALL_RECEIPT.json")
        let history = home.appendingPathComponent("updates")
        let table = home.appendingPathComponent("remote")
        let name = "aliyun-cli-example"
        let sibling = "aliyun-cli-other"
        let unverified = "aliyun-cli-local"
        func write(_ text: String, _ file: URL, executable: Bool = false) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
        }
        try write("""
            #!/bin/sh
            set -eu
            [ "$ALIBABA_CLOUD_CLI_TELEMETRY_DISABLE" = 1 ] || exit 2
            cd "$HOME"
            case "$*" in
              "plugin list-remote") /bin/cat remote ;;
              *)
                echo "$*" >>updates
                [ "$#" = 4 ] && [ "$1" = plugin ] && [ "$2" = update ] && [ "$3" = --name ] && [ "$4" = aliyun-cli-example ] || exit 1
                case "$(/bin/cat mode)" in
                  missing) /bin/rm .aliyun/plugins/aliyun-cli-example/manifest.json ;;
                  unchanged) ;;
                  *)
                    /bin/cp next-index .aliyun/plugins/manifest.json
                    /bin/cp next-manifest .aliyun/plugins/aliyun-cli-example/manifest.json ;;
                esac ;;
            esac
            """, program, executable: true)
        try fm.createDirectory(at: home.appendingPathComponent("bin"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: home.appendingPathComponent("bin/aliyun"), withDestinationURL: program)
        func install(trusted: Bool, target: String = "1.0.0", staged: Bool = false) throws {
            var records: [String: Any] = [:]
            for key in [name, sibling, unverified] {
                let path = plugins.appendingPathComponent(key)
                let version = key == name ? target : "2.0.0"
                var record: [String: Any] = ["name": key, "command": key, "version": version, "path": path.path]
                if key == sibling || key == name && trusted {
                    record["trustVerification"] = ["key_ids": ["fixture"], "index_version": 42,
                                                     "checksum": String(repeating: "a", count: 64)] as [String: Any]
                }
                records[key] = record
                if staged && key != name { continue }
                try write(#"{"name":"\#(key)","version":"\#(version)","bin":{"path":"\#(key)"}}"#,
                          staged ? home.appendingPathComponent("next-manifest") : path.appendingPathComponent("manifest.json"))
                if staged { continue }
                try write("#!/bin/sh\nexit 1", path.appendingPathComponent(key), executable: true)
            }
            let destination = staged ? home.appendingPathComponent("next-index") : plugins.appendingPathComponent("manifest.json")
            try JSONSerialization.data(withJSONObject: ["plugins": records]).write(to: destination)
        }
        try install(trusted: true)
        precondition(CLITools.providers().filter { $0.id == "managed:aliyun" }.count == 1)
        let provider = ManagedProvider(AliyunPluginAdapter(home: home, prefixes: [home.path]), home: home)
        let inventory = await provider.scan()
        precondition(inventory.compactMap(\.name) == [name, sibling])
        try fm.removeItem(at: plugins.appendingPathComponent(name).appendingPathComponent(name))
        let missing = await provider.scan()
        precondition(missing.compactMap(\.name) == [sibling])
        let executable = plugins.appendingPathComponent(name).appendingPathComponent(name)
        try fm.createDirectory(at: executable, withIntermediateDirectories: false)
        let directory = await provider.scan()
        precondition(directory.compactMap(\.name) == [sibling])
        try fm.removeItem(at: executable)
        try install(trusted: true, target: "1.1.0-rc1")
        let prerelease = await provider.scan()
        precondition(prerelease.compactMap(\.name) == [sibling])
        try install(trusted: true)
        let stable = "\(name) 1.1.0 No Installed 1.0.0 Example\n\(sibling) 2.0.0 No Installed 2.0.0 Other\naliyun-cli-absent 3.0.0 No Not installed -"
        try write(stable, table)
        let unavailable = await provider.check()
        precondition(unavailable.statuses.count == 2 && unavailable.statuses.allSatisfy { $0.state == .unknown && !$0.canUpdate })
        try write(#"{"source":{"tap":"homebrew/core"}}"#, receipt)
        print("CASE verified-inventory")

        try await AliyunCLIProbe.check(provider)
        let report = await provider.check()
        guard case .managed(let context) = report.context, let offer = report.statuses.first else { fatalError() }
        let levels = CLIToolPresentation.organization(report.statuses, contexts: [context.descriptor.id: context])
        precondition(levels.managers.count == 1 && levels.managers[0].title == "Aliyun CLI Plugins")
        precondition(levels.managers[0].statuses.compactMap(\.name) == [name, sibling])
        precondition(offer.canUpdate && offer.oneClick?.arguments == ["plugin", "update", "--name", name])
        precondition(report.statuses.last?.state == .upToDate && report.statuses.last?.oneClick == nil)
        for action in ["install", "install-custom", "install-all", "update", "uninstall"] {
            let processes: @Sendable () -> [NpmActivity.Process] = {
                [.init(pid: 42, arguments: ["aliyun", "plugin", action], executable: program.path)]
            }
            let adapter = AliyunPluginAdapter(home: home, prefixes: [home.path], processes: processes)
            let busy = ManagedProvider(
                adapter, home: home, proxyEnvironment: { [:] }, processes: processes,
                token: { fatalError() }, runner: { _, _, _, _, _ in fatalError() })
            let held = await busy.check()
            precondition(held.statuses.first?.withheld == .busy && held.statuses.first?.oneClick == nil)
            guard case .busy = await busy.update(offer, progress: { _ in }) else { fatalError() }
        }
        print("CASE stable-plugin-offer")

        try write("\(name) 2.0.0 Yes Installed 1.0.0 Preview", table)
        let preview = await provider.check()
        precondition(preview.statuses.first?.state == .unknown && preview.statuses.first?.oneClick == nil)
        try fm.removeItem(at: table)
        let offline = await provider.check()
        precondition(offline.statuses.first?.state == .unknown && offline.statuses.first?.oneClick == nil)
        try write(stable, table)
        try install(trusted: false)
        let refreshed = await provider.check()
        precondition(CLIToolPresentation.organization(refreshed.statuses, contexts: [context.descriptor.id: context])
            .managers.first?.statuses.compactMap(\.name) == [sibling])
        guard case .failed = await provider.update(offer, progress: { _ in }) else { fatalError() }
        precondition(!fm.fileExists(atPath: history.path))
        for (mode, version) in [("unchanged", "1.0.0"), ("missing", "1.0.0"), ("downgrade", "0.9.0"),
                                ("unverified", "1.1.0"), ("preview", "1.1.0-rc1")] {
            try install(trusted: mode != "unverified", target: version, staged: true)
            try install(trusted: true)
            try write(mode, home.appendingPathComponent("mode"))
            guard case .failed = await provider.update(offer, progress: { _ in }) else { fatalError() }
        }
        print("CASE refuse-unsafe-updates")

        try install(trusted: true)
        try install(trusted: true, target: "1.1.0", staged: true)
        try write("advance", home.appendingPathComponent("mode"))
        guard case .updated(version: "1.1.0") = await provider.update(offer, progress: { _ in }) else { fatalError() }
        let calls = try String(contentsOf: history, encoding: .utf8)
        precondition(calls == String(repeating: "plugin update --name \(name)\n", count: 6))
        let restarted = await ManagedProvider(AliyunPluginAdapter(home: home, prefixes: [home.path]), home: home).scan()
        precondition(restarted.compactMap(\.name) == [name, sibling] && restarted.compactMap(\.version) == ["1.1.0", "2.0.0"])
        print("CASE verify-single-update")
    }
}
