import Foundation

/// Aliyun CLI keeps the verified index receipt in the shared manifest,
/// and ships a second manifest beside each plugin executable.
public struct AliyunPluginAdapter: ManagerAdapter {
    public static let id = ManagerID("aliyun")
    public let descriptor = ManagerDescriptor(
        id: id, displayName: "Aliyun CLI Plugins", signer: nil, logo: nil, tint: .label, lane: "aliyun")
    public let requiresNewerReceipt = true

    let home: URL
    let prefixes: [String]
    let processes: @Sendable () -> [NpmActivity.Process]

    public init(
        home: URL, prefixes: [String] = ["/opt/homebrew", "/usr/local"],
        processes: @escaping @Sendable () -> [NpmActivity.Process] = { NpmActivity.runningProcesses() }
    ) {
        self.home = home
        self.prefixes = prefixes
        self.processes = processes
    }

    private static let environment = ["ALIBABA_CLOUD_CLI_TELEMETRY_DISABLE": "1"]

    private var directory: String { home.path + "/.aliyun/plugins" }

    private func binary() -> ManagedRoot.Binary? {
        for prefix in prefixes {
            let link = URL(fileURLWithPath: prefix + "/bin/aliyun")
            let target = link.resolvingSymlinksInPath()
            guard FileManager.default.isExecutableFile(atPath: target.path),
                  let keg = HomebrewKeg.installation(
                    of: target.path, prefix: prefix, formula: "aliyun-cli", paths: [["bin", "aliyun"]],
                    contents: { FileManager.default.contents(atPath: $0) }),
                  keg.formula.name == "aliyun-cli" else { continue }
            return .init(path: target.path, version: keg.version,
                         trust: CLIToolTrust.hasQuarantine(target) ? .quarantined : .homebrewKeg,
                         homebrewFormula: keg.formula)
        }
        return nil
    }

    static func valid(_ name: String) -> Bool {
        name.wholeMatch(of: /aliyun-cli-[a-z0-9]+(?:-[a-z0-9]+)*/) != nil
    }

    private static func stable(_ version: String) -> Bool {
        version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil
    }

    private static func manifest(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path + "/manifest.json") else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func installed(_ key: String, record: Any) -> ManagedItem? {
        let path = directory + "/" + key
        let executable = path + "/" + key
        guard Self.valid(key), let plugin = record as? [String: Any],
              plugin["name"] as? String == key, plugin["command"] as? String == key,
              plugin["path"] as? String == path,
              let version = plugin["version"] as? String, Self.stable(version),
              let trust = plugin["trustVerification"] as? [String: Any],
              let keys = trust["key_ids"] as? [String], keys.contains(where: { !$0.isEmpty }),
              let index = trust["index_version"] as? Int64, index > 0,
              let checksum = trust["checksum"] as? String, checksum.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              let local = Self.manifest(path), local["name"] as? String == key,
              local["version"] as? String == version,
              (local["bin"] as? [String: String])?["path"] == key,
              let attributes = try? FileManager.default.attributesOfItem(atPath: executable),
              attributes[.type] as? FileAttributeType == .typeRegular,
              FileManager.default.isExecutableFile(atPath: executable),
              URL(fileURLWithPath: executable).resolvingSymlinksInPath().path == executable else { return nil }
        return ManagedItem(descriptor: descriptor, root: directory, key: key, name: key,
                           installPath: executable, shape: .package, installed: version,
                           effects: [.cannotBeCancelledOnceStarted])
    }

    public func scan() async -> ManagedScan {
        await offCooperativePool {
            guard let plugins = Self.manifest(directory)?["plugins"] as? [String: Any] else { return .empty }
            let items = plugins.keys.sorted().compactMap { key in plugins[key].flatMap { installed(key, record: $0) } }
            guard !items.isEmpty else { return .empty }
            return ManagedScan(roots: [.init(manager: Self.id, path: directory, binary: binary())], items: items)
        }
    }

    /// list-remote reports "Installed" even when the local version is older.
    /// Only compare the exact installed row, with its local column still matching.
    static func latest(_ table: String, key: String, installed: String) -> String? {
        let rows = table.split(whereSeparator: \.isNewline).map {
            $0.split(maxSplits: 5, whereSeparator: \.isWhitespace)
        }.filter { $0.first == key[...] }
        guard rows.count == 1, let row = rows.first, row.count >= 5,
              row[2] == "No", row[3] == "Installed", row[4] == installed,
              stable(String(row[1])) else { return nil }
        return String(row[1])
    }

    private func remote(_ binary: ManagedRoot.Binary) async -> String? {
        var environment = SystemProxyEnvironment.applied(to: Self.environment)
        environment["HOME"] = home.path
        environment["PATH"] = CLIToolCommandRunner.path(prefix: nil)
        environment["NO_COLOR"] = "1"
        guard let result = try? await ChildProcess.run(
            binary.path, ["plugin", "list-remote"], environment: environment,
            workingDirectory: workingDirectory(home: home), standardInput: Data(),
            standardOutput: .capture, standardError: .discard,
            deadline: .init(terminateAfter: .seconds(15), killAfter: .seconds(16)),
            onCancel: .terminateChild), result.succeeded else { return nil }
        return String(data: result.standardOutput, encoding: .utf8)
    }

    public func check(_ scan: ManagedScan) async -> [ManagedVerdict] {
        guard let binary = scan.roots.first?.binary, binary.trust.runnable,
              let table = await remote(binary) else {
            return scan.items.map { .init(item: $0, vendorWouldUpgrade: nil) }
        }
        let running = await offCooperativePool { processes() }
        return scan.items.map { item in
            guard let installed = item.installed, let root = scan.root(of: item),
                  let latest = Self.latest(table, key: item.key, installed: installed) else {
                return .init(item: item, vendorWouldUpgrade: nil)
            }
            return .init(item: item.with(latestOverall: latest),
                         vendorWouldUpgrade: descriptor.versionOrder.isNewer(latest, than: installed),
                         busy: busy(item, root: root, processes: running))
        }
    }

    public func busy(_ item: ManagedItem, root: ManagedRoot, processes: [NpmActivity.Process]) -> String? {
        guard let binary = root.binary else { return nil }
        return ManagedActivity.running(
            binary: binary.path, subcommands: ["install", "install-all", "install-custom", "update", "uninstall"],
            processes: processes.filter { $0.arguments.contains("plugin") })
    }

    public func upgrade(_ item: ManagedItem, root: ManagedRoot) -> (command: CLIToolCommand, environment: [String: String])? {
        guard Self.valid(item.key), let binary = root.binary, root.runnable else { return nil }
        return (.init(executable: binary.path, arguments: ["plugin", "update", "--name", item.key], pathPrefix: nil), Self.environment)
    }

    public func reread(_ item: ManagedItem) async -> String? {
        await scan().items.first { $0.identity == item.identity }?.installed
    }
}
