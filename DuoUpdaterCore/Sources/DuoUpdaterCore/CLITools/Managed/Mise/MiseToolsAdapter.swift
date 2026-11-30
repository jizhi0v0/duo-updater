import Foundation

/// The tools mise keeps (`mise use`, `[tools]` in its config) as managed rows:
/// one row per request in the config, moved by mise's own `mise upgrade`
/// (plans/cli-managers-redesign.md §4.1; closes #1605). mise the binary keeps
/// its own row (`MiseProvider`); this is what it installs.
///
/// What was measured, on mise 2026.10.7 in an isolated home (2026-10-23; the
/// fixtures under `Tests/…/Fixtures/managed/mise/` are its raw output):
/// - **Where it runs: cwd `/`.** mise reads the config of the directory it
///   runs in and every one above it. From `$HOME` it reads `~/mise.toml` too,
///   and an untrusted one (any with `[env]`, tasks or templates) fails every
///   command: "Config files in ~/mise.toml are not trusted", exit 1. Worse,
///   `mise upgrade -y` (and `install -y`) run from there *trusts it* — it
///   wrote `~/.local/state/mise/trusted-configs/<home>` — so a one-click would
///   decide that for the user. From `/` mise reads the global config alone
///   (`~/.config/mise/config.toml` and its `conf.d`; not `~/.tool-versions`),
///   which needs no trust, and `-y` trusted nothing. That is D3's fallback,
///   taken: a request in a project or in `~/mise.toml` is not a row.
/// - **The check is read-only commands** — `mise ls --json`, `mise outdated
///   --json`, `mise outdated --bump --json` (`MiseToolsLs`,
///   `MiseToolsOutdated`) — 15 ms, 520 ms cold / 15 ms warm, 194 ms / 17 ms;
///   then one `mise latest <tool>[@<request>]` for each row those two leave
///   out (14–400 ms), since an absence there is also what mise prints when it
///   could not read a tool at all (offline: `{}`, exit 0). mise asks
///   mise-versions.jdx.dev, and api.github.com only as a fallback with its own
///   token chain (MISE-28/29).
/// - **The update is `mise upgrade -y <tool>`**: the config byte-identical
///   (sha256 before and after), the old version kept 24 h in
///   `~/.local/state/mise/tool-purgatory.json` (≥2026.8.15, else removed at
///   once), every request of the tool moved. Never `@<version>` (it installs
///   what nothing requests) and never `--bump` (it rewrites the config):
///   that one is the pin's command to copy.
/// - **Interrupted** with SIGINT or SIGTERM during the download or the
///   extraction (four runs): exit 130 / signal 15, the old version still
///   runs, a half-written `installs/<tool>/<new>` and its download are left,
///   `mise ls` does not list the half-written one, and the next plain
///   `mise upgrade -y <tool>` completes it. Input for D15; until it is decided
///   the command runs to the end once started (§13.1).
/// - **PATH**: an npm backend found mise's own node with neither the shims
///   nor a node on `PATH`; the shims and `~/.local/bin` lead it anyway, as
///   §4.1 says, for the backends that do look (pipx → uv, MISE-76).
///
/// The binary is `MiseManagedBinary`'s — a runnable `MiseScanner` install
/// (`~/.local/bin/mise`, signed by Jeffrey Dickey's Team, not quarantined), else
/// Homebrew's keg by the keg rule — read here without running it: its
/// `--version` waits for the check (`resolve`). With no such binary the
/// installs are listed from disk and nothing is run.
public struct MiseToolsAdapter: ManagerAdapter {

    public static let id = ManagerID("mise")

    public static let descriptor = ManagerDescriptor(
        id: id, displayName: "mise tools", signer: "Jeffrey Dickey", logo: "cli-mise", tint: .label,
        // `mise self-update` replaces the binary these rows' commands run.
        lane: "mise", managerKind: .mise,
        // mise falls back to api.github.com with whatever token it finds, ours
        // only through the retry below (MISE-29b).
        updaterSpendsGitHubAPI: .ourTokenIfAny)

    public var descriptor: ManagerDescriptor { Self.descriptor }

    /// Everything the adapter reads from the Mac, injected so tests never touch
    /// the host (`MiseToolsAdapterTests`).
    public struct Host: Sendable {
        /// `MiseScanner`'s install, read from disk only: no `--version`.
        public var binary: @Sendable () async -> MiseInstall?
        /// The mise a Homebrew keg provides, when there is one (`MiseManagedBinary`).
        /// Read from disk only: no `--version`.
        public var homebrewBinary: @Sendable () async -> ManagedRoot.Binary?
        /// `mise --version` of the binary at this path.
        public var version: @Sendable (String) async -> String?
        /// A file's bytes, nil when there is none. Blocking.
        public var contents: @Sendable (String) -> Data?
        /// The names of a directory's real subdirectories — symlinks left out —
        /// nil when it cannot be listed. Blocking.
        public var directories: @Sendable (String) -> [String]?
        /// A file's modification date. Blocking.
        public var modified: @Sendable (String) -> Date?
        /// One read-only mise command's output; nil when it could not run, was
        /// stopped by its deadline or a signal.
        public var run: @Sendable (_ executable: String, _ arguments: [String], _ environment: [String: String]) async -> Output?
        /// The proxy variables a GUI app lacks (`SystemProxyEnvironment`).
        public var proxyEnvironment: @Sendable () -> [String: String]
        public var processes: @Sendable () -> [NpmActivity.Process]

        public init(
            binary: @escaping @Sendable () async -> MiseInstall?,
            homebrewBinary: @escaping @Sendable () async -> ManagedRoot.Binary? = { nil },
            version: @escaping @Sendable (String) async -> String?,
            contents: @escaping @Sendable (String) -> Data?,
            directories: @escaping @Sendable (String) -> [String]?,
            modified: @escaping @Sendable (String) -> Date?,
            run: @escaping @Sendable (String, [String], [String: String]) async -> Output?,
            proxyEnvironment: @escaping @Sendable () -> [String: String],
            processes: @escaping @Sendable () -> [NpmActivity.Process]
        ) {
            self.binary = binary
            self.homebrewBinary = homebrewBinary
            self.version = version
            self.contents = contents
            self.directories = directories
            self.modified = modified
            self.run = run
            self.proxyEnvironment = proxyEnvironment
            self.processes = processes
        }

        public static func live(
            home: URL, homebrewRoots: [String] = ["/opt/homebrew", "/usr/local"]
        ) -> Host {
            Host(
                binary: { await MiseScanner(home: home, readVersion: { _ in nil }).scan() },
                homebrewBinary: {
                    await offCooperativePool { MiseManagedBinary.homebrew(roots: homebrewRoots) }
                },
                version: { path in
                    let binary = await offCooperativePool { URL(fileURLWithPath: path).resolvingSymlinksInPath() }
                    return await MiseScanner.runVersion(binary)
                },
                contents: { FileManager.default.contents(atPath: $0) },
                directories: { path in
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
                    // `attributesOfItem` does not follow a symlink: mise's
                    // alias links (`20 -> ./20.20.2`, `latest`) are left out.
                    return names.filter {
                        (try? FileManager.default.attributesOfItem(atPath: path + "/" + $0))?[.type] as? FileAttributeType
                            == .typeDirectory
                    }
                },
                modified: { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date },
                run: { executable, arguments, environment in
                    // Empty stdin: a prompt, should one come, gets end of file
                    // instead of a `duo` user's terminal.
                    guard let outcome = try? await ChildProcess.run(
                        executable, arguments, environment: environment,
                        workingDirectory: URL(fileURLWithPath: "/"), standardInput: Data(),
                        standardOutput: .capture, standardError: .discard,
                        deadline: MiseToolsAdapter.checkDeadline, onCancel: .terminateChild),
                          !outcome.timedOut, !outcome.uncaughtSignal
                    else { return nil }
                    return Output(stdout: outcome.standardOutput, exitStatus: outcome.terminationStatus)
                },
                proxyEnvironment: { SystemProxyEnvironment.applied(to: [:]) },
                processes: { NpmActivity.runningProcesses() })
        }
    }

    /// A read's standard output and exit status. `mise latest` is read for
    /// what it printed whatever its exit (offline, aqua's printed nothing with
    /// exit 0); every other read counts only with exit 0 (`succeeded`).
    public struct Output: Sendable {
        public var stdout: Data
        public var exitStatus: Int32

        public init(stdout: Data, exitStatus: Int32 = 0) {
            self.stdout = stdout
            self.exitStatus = exitStatus
        }

        var succeeded: Bool { exitStatus == 0 }
    }

    let home: URL
    let host: Host

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        homebrewRoots: [String] = ["/opt/homebrew", "/usr/local"]
    ) {
        self.init(home: home, host: .live(home: home, homebrewRoots: homebrewRoots))
    }

    public init(home: URL, host: Host) {
        self.home = home
        self.host = host
    }

    /// `CLIToolsModel.check`'s rule: a check's request answers within 15 s.
    static let checkDeadline = ChildProcess.Deadline(terminateAfter: .seconds(15), killAfter: .seconds(16))

    /// What mise's own install or upgrade runs as: a row is busy while one does.
    static let busySubcommands: Set<String> = ["install", "upgrade", "use"]

    /// The first mise that keeps tools in purgatory instead of removing the old
    /// version at once (MISE-32/33).
    static let purgatorySince = "2026.8.15"

    // MARK: - Where

    var dataDirectory: String { home.path + "/.local/share/mise" }
    var installs: String { dataDirectory + "/installs" }
    var userBin: String { home.path + "/.local/bin" }
    /// The shims and the installer's bin lead the child's `PATH`, for a backend
    /// that looks for its runtime there (MISE-76).
    var pathPrefix: String { pathPrefix(binary: binaryPath) }
    /// The same, with the running mise's own directory after the user's bin: a
    /// Homebrew keg's backends (uv, node, pipx) live in `/opt/homebrew/bin`,
    /// which a GUI process does not inherit. A standalone mise adds nothing.
    func pathPrefix(binary: String) -> String {
        let directory = (binary as NSString).deletingLastPathComponent
        return ([dataDirectory + "/shims", userBin] + (directory == userBin ? [] : [directory]))
            .joined(separator: ":")
    }
    /// `MiseScanner.location`: the one binary these commands are run with.
    var binaryPath: String { userBin + "/mise" }

    /// The global config, the only one read from `/` (see the type's doc).
    var configFiles: [String] {
        let config = home.path + "/.config/mise"
        return [config + "/config.toml", config + "/config.local.toml", config + "/conf.d", home.path + "/.config/mise.toml"]
    }

    // MARK: - ManagerAdapter

    /// Disk only: one item per tool directory under `installs/`, named by its
    /// `.mise.backend.toml` (`short`, `full`), at its newest real version
    /// directory. These name what is there, not the rows: a row is a request,
    /// and only mise reads its config (`check`). The state carries the backend,
    /// the version set and the global config's dates, so a `mise use` or an
    /// install in a terminal makes the next open re-check.
    public func scan() async -> ManagedScan {
        let host = self.host
        let installs = self.installs
        let root = dataDirectory
        let configFiles = self.configFiles
        let descriptor = self.descriptor
        let found: (items: [ManagedItem], states: [String: String])? = await offCooperativePool {
            guard let slugs = host.directories(installs) else { return nil }
            let stamp = configFiles.map { host.modified($0).map { String(Int($0.timeIntervalSince1970)) } ?? "-" }
                .joined(separator: ",")
            var items: [ManagedItem] = []
            var states: [String: String] = [:]
            for slug in slugs.sorted() where !slug.hasPrefix(".") {
                let directory = installs + "/" + slug
                let backend = Self.backend(host.contents(directory + "/.mise.backend.toml"))
                let name = backend?.short ?? slug
                guard !name.contains(ManagerID.identitySeparator) else { continue }
                let versions = (host.directories(directory) ?? []).filter { !$0.hasPrefix(".") }
                    .sorted { VersionComparator.compare($0, $1) == .orderedAscending }
                let item = ManagedItem(
                    descriptor: descriptor, root: root, key: name, name: name, installPath: directory,
                    shape: .request, installed: versions.last, backend: backend?.full,
                    notes: backend?.full == "core:node" ? Self.nodeNotes(versions.last) : nil)
                items.append(item)
                states[item.identity] = [backend?.full ?? "-", versions.joined(separator: ","), stamp].joined(separator: "|")
            }
            return (items, states)
        }
        guard let found else { return .empty }
        let binary = MiseManagedBinary.resolve(
            standalone: await host.binary(), homebrew: await host.homebrewBinary())
        let rootFound = ManagedRoot(manager: Self.id, path: root, binary: binary)
        return ManagedScan(roots: [rootFound], items: found.items, states: found.states)
    }

    /// The binary's version, read by running it once — what `scan` may not do.
    public func resolve(_ scan: ManagedScan) async -> ManagedScan {
        guard let root = scan.roots.first, let binary = root.binary, root.runnable, binary.version == nil else {
            return scan
        }
        let version = await host.version(binary.path)
        let resolved = ManagedRoot(
            manager: root.manager, path: root.path,
            binary: ManagedRoot.Binary(path: binary.path, version: version, trust: binary.trust,
                                       homebrewFormula: binary.homebrewFormula))
        return ManagedScan(roots: [resolved] + scan.roots.dropFirst(), items: scan.items, states: scan.states)
    }

    public func check(_ scan: ManagedScan) async -> [ManagedVerdict] {
        guard let root = scan.roots.first else { return [] }
        guard let binary = root.binary, root.runnable else {
            // Listed from disk; the root's trust says why nothing was asked
            // (`ManagedCheck`, a check that needs the binary).
            return scan.items.map { ManagedVerdict(item: $0, vendorWouldUpgrade: nil) }
        }
        let environment = commandEnvironment(binary: binary.path)
        guard let lsOutput = await host.run(binary.path, ["ls", "--json"], environment), lsOutput.succeeded,
              let ls = MiseToolsLs.parse(lsOutput.stdout)
        else {
            return scan.items.map {
                ManagedVerdict(item: $0, vendorWouldUpgrade: nil, blocker: .channelUnreadable("mise ls --json did not answer"))
            }
        }
        let outdated = await host.run(binary.path, ["outdated", "--json"], environment)
            .flatMap { $0.succeeded ? MiseToolsOutdated.parse($0.stdout) : nil }
        let bump = await host.run(binary.path, ["outdated", "--bump", "--json"], environment)
            .flatMap { $0.succeeded ? MiseToolsOutdated.parse($0.stdout) : nil }
        var latest: [String: String] = [:]
        for argument in MiseToolsOutdated.confirmations(ls: ls, outdated: outdated, bump: bump) {
            // One that ran into the deadline (offline, npm's lookup waited
            // 20 s) stops the rest: each would wait as long, and the rows
            // they were for read as unknown anyway.
            guard let output = await host.run(binary.path, ["latest", argument], environment) else { break }
            if let version = Self.version(output.stdout) { latest[argument] = version }
        }
        let reading = MiseToolsOutdated.Reading(ls: ls, outdated: outdated, bump: bump, latest: latest)

        let reader = self.host
        let descriptor = self.descriptor
        let effects = Self.effects(binaryVersion: binary.version)
        let path = binary.path
        return await offCooperativePool {
            let busy = ManagedActivity.running(binary: path, subcommands: Self.busySubcommands, processes: reader.processes())
            return MiseToolsOutdated.verdicts(reading) { tool, entry, decided in
                Self.item(
                    tool: tool, entry: entry, decided: decided, root: root.path, descriptor: descriptor,
                    effects: effects, contents: reader.contents)
            }.map { ManagedVerdict(item: $0.item, vendorWouldUpgrade: $0.vendorWouldUpgrade, blocker: $0.blocker, busy: busy) }
        }
    }

    /// `~/.local/bin/mise upgrade -y <tool>`. `-y` because nothing answers its
    /// prompts; run from `/`, where it trusts nothing (see the type's doc).
    public func upgrade(_ item: ManagedItem, root: ManagedRoot) -> (command: CLIToolCommand, environment: [String: String])? {
        guard let binary = root.binary else { return nil }
        return (CLIToolCommand(
            executable: binary.path, arguments: ["upgrade", "-y", item.name],
            pathPrefix: pathPrefix(binary: binary.path)), [:])
    }

    /// `mise upgrade --bump <tool>`: rewrites the request in the config to
    /// follow the newest (MISE-34). Copied, never run.
    public func unpin(_ item: ManagedItem, root: ManagedRoot) -> CLIToolCommand? {
        guard let binary = root.binary else { return nil }
        return CLIToolCommand(executable: binary.path, arguments: ["upgrade", "--bump", item.name], pathPrefix: nil)
    }

    /// The tool's installs (versions and their links), its downloads, the
    /// installs index, the shims, and the state mise keeps across tools: the
    /// purgatory (§13.4: a stop after the links' move left the old version
    /// due for removal in 24 h) and the incomplete-install marks. Those are
    /// shared by every mise tool, so another mise run while this one is
    /// stopped would be undone with it. Cloning the node installs took
    /// ~1 s.
    ///
    /// The tool's directory is the one under `installs`: the scan's item
    /// names it, the click's (`current`, from `mise ls`) names the version
    /// inside it — snapshotting that missed the new version beside it
    /// (2026-10-27, on the Mac).
    ///
    /// Not stoppable where mise writes outside these by the user's settings
    /// (local adversarial review 3): the identity layout
    /// (`install_layout = "identity"`: hashed install directories, the
    /// catalog in `installs/.mise`), a `shims_dir` of its own,
    /// `shared_install_dirs`, or a global lockfile that is a link — mise
    /// rewrites its target (`lockfile.rs`), wherever that is. Nor rust and
    /// dotnet, which install into the shared rustup/cargo homes and
    /// `DOTNET_ROOT` by default (`install_layout/resolver.rs`; review 4). The
    /// update then runs to completion, as before D15.
    public func interruption(_ item: ManagedItem, root: ManagedRoot) -> ManagedInterruption? {
        guard item.installPath.hasPrefix(installs + "/"),
              let slug = item.installPath.dropFirst(installs.count + 1).split(separator: "/").first.map(String.init)
        else { return nil }
        guard slug != "rust", slug != "dotnet" else { return nil }
        let config = home.path + "/.config/mise"
        guard !Self.settingsMoveWrites(in: [config, "/etc/mise"]) else { return nil }
        let state = home.path + "/.local/state/mise"
        // A python upgrade then reinstalls every tool whose backend is pipx
        // against the new Python (`PIPXBackend::reinstall_all`, mise
        // `src/cli/upgrade.rs` at v2026.10.19, found in review), into its own
        // installs. mise picks them by resolved backend, not by name:
        // `pipx:x`, `pypi:x` (`backend_type.rs`), and a registry shorthand
        // whose backend is pipx, `yamllint` in `installs/yamllint` (review
        // rounds 6–7). The installs index records each directory's resolved
        // backend (`full`); a directory it does not account for is taken too,
        // and so is one whose backend mise resolves again at the upgrade
        // (`explicit_backend = false`: the registry's current one first,
        // `backend_arg.rs`; review 3).
        let pipxTools = slug == "python" ? Self.pipxInstalls(in: installs).filter { $0 != slug }.map { installs + "/" + $0 } : []
        // And rewrites the global lockfile when lockfiles are on ("Also
        // updates mise.lock", `mise upgrade --help`): `mise.lock` beside the
        // global config, `mise.<env>.lock` under `MISE_ENV`
        // (`lockfile_path_for_config`, mise `src/lockfile.rs` at v2026.10.19);
        // an absent one costs nothing. It writes `.mise.lock.<random>` in the
        // same directory and renames it over (review round 5), and keeps a
        // lockfile's dependency graphs in `locks/` beside it, pruning the old
        // version's once the new lockfile is saved (`graph.rs`
        // `sidecar_root`, `lockfile.rs` `publish`; review 3).
        let locks = Set(((try? FileManager.default.contentsOfDirectory(atPath: config)) ?? [])
            .filter { $0.hasPrefix("mise") && $0.hasSuffix(".lock") }.map { config + "/" + $0 } + [config + "/mise.lock"])
        guard !locks.contains(where: { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) != nil }) else { return nil }
        // The command wrappers mise syncs with the shims (`shims.rs`).
        return ManagedInterruption(paths: pipxTools + locks.sorted() + [
            config + "/locks", installs + "/" + slug, installs + "/.mise-installs.toml", dataDirectory + "/downloads/" + slug,
            dataDirectory + "/shims", dataDirectory + "/command-wrappers", state + "/tool-purgatory.json",
            state + "/incomplete-installs",
        ], created: [ManagedSnapshot.NewEntries(directory: config, namePrefix: ".mise.lock.")])
    }

    /// A setting that moves mise's writes out of what `interruption` takes:
    /// `install_layout = "identity"`, `shims_dir`, `shared_install_dirs`, in
    /// any TOML under the global and system config directories (a key under
    /// `[settings]` or dotted). Read loosely: a match that is not a setting
    /// only costs the stop.
    static func settingsMoveWrites(in directories: [String]) -> Bool {
        let pattern = try! NSRegularExpression(
            pattern: #"(^|[\s.])(install_layout\s*=\s*["']identity|shims_dir\s*=|shared_install_dirs\s*=)"#,
            options: [.anchorsMatchLines])
        for directory in directories {
            let enumerator = FileManager.default.enumerator(atPath: directory)
            while let relative = enumerator?.nextObject() as? String {
                guard relative.hasSuffix(".toml"),
                      let text = try? String(contentsOfFile: directory + "/" + relative, encoding: .utf8)
                else { continue }
                if pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
            }
        }
        return false
    }

    /// The directories of `installs` a python upgrade may reinstall: those
    /// `.mise-installs.toml` records with a `pipx:` or `pypi:` backend, those
    /// whose backend mise resolves again (not `explicit_backend = true`), and
    /// those it records no backend for (or all, when it cannot be read): one
    /// taken needlessly costs a clone, one missed is left half done. A
    /// `pipx-`/`pypi-` directory needs no rule of its own: mise names it from
    /// that backend, so the index records it so or not at all.
    static func pipxInstalls(in installs: String) -> [String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: installs)) ?? []).filter { !$0.hasPrefix(".") }
        let index = (try? String(contentsOfFile: installs + "/.mise-installs.toml", encoding: .utf8)) ?? ""
        var backends: [String: String] = [:]
        var explicit: Set<String> = []
        var section: String?
        for line in index.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            } else if let section, line.hasPrefix("full"), let equals = line.firstIndex(of: "=") {
                backends[section] = line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            } else if let section, line.hasPrefix("explicit_backend"), line.hasSuffix("true") {
                explicit.insert(section)
            }
        }
        return names.filter { name in
            guard let full = backends[name], explicit.contains(name) else { return true }
            return full.hasPrefix("pipx:") || full.hasPrefix("pypi:")
        }.sorted()
    }

    public func busy(_ item: ManagedItem, root: ManagedRoot, processes: [NpmActivity.Process]) -> String? {
        guard let binary = root.binary else { return nil }
        return ManagedActivity.running(binary: binary.path, subcommands: Self.busySubcommands, processes: processes)
    }

    /// The row as `mise ls` has it now: its request still in the config, at the
    /// version that was checked or another. Nil when the request is gone, or
    /// mise did not answer — a Cancel during it among them (`.terminateChild`:
    /// nothing has been committed yet).
    public func current(_ checked: ManagedItem, in scan: ManagedScan) async -> ManagedItem? {
        guard let root = scan.root(of: checked), root.runnable, let binary = root.binary,
              let entry = await row(of: checked, binary: binary.path)
        else { return nil }
        return ManagedItem(
            descriptor: checked.descriptor, root: checked.root, key: checked.key, name: checked.name,
            installPath: entry.installPath, shape: checked.shape, request: checked.request, installed: entry.version,
            latestWithinRequest: checked.latestWithinRequest, latestOverall: checked.latestOverall,
            alsoInstalled: checked.alsoInstalled, backend: checked.backend, notes: checked.notes,
            effects: checked.effects, facts: checked.facts)
    }

    /// The version `mise ls` lists for the row's request after the upgrade.
    public func reread(_ item: ManagedItem) async -> String? {
        guard let binary = await scan().roots.first?.binary?.path else { return nil }
        return await row(of: item, binary: binary)?.version
    }

    public func releaseNotes(for item: ManagedItem, force: Bool) async throws -> Changelog {
        let notes = try await ManagedNotes.fetch(item.notes, force: force)
        // The shared list no longer reaches older Prettier lines pinned in mise.
        guard item.backend == "npm:prettier",
              case .gitHubReleases(owner: "prettier", repo: "prettier", tagPrefix: "") = item.notes,
              let version = item.latestWithinRequest ?? item.installed
        else { return notes }
        // An exact pin can already show the newer releases offered by a manual
        // move. Only fetch the archived tag when the pane has no entries to show.
        let ceiling = item.request?.kind == .exact ? item.latestOverall ?? version : version
        guard CLIToolChangelog.relevant(notes, installed: item.installed, latest: ceiling) == nil else { return notes }
        let source = ManagedItem.NotesSource.gitHubRelease(
            owner: "prettier", repo: "prettier", tag: version, version: version)
        do {
            let exact = try await ManagedNotes.fetch(source, force: force)
            return Changelog(entries: exact.entries + notes.entries, itemSyntax: notes.itemSyntax)
        } catch CLIToolReleaseNotesError.http(404) {
            return notes
        }
    }

    /// `MiseUpdater`'s handoff (2026.10.5's words when mise found no token of
    /// its own and GitHub answered 403). Seen on a backend install too: a
    /// `github:` install, 2026.10.15, with the versions host off (§12 item 2).
    /// The second run happens only after mise printed it.
    public var tokenRetry: ManagedTokenRetry? {
        ManagedTokenRetry(variable: "MISE_GITHUB_TOKEN", marker: "No GitHub token was found")
    }

    // MARK: - The parts

    /// Built from scratch, never inherited: mise reads `MISE_*` from its
    /// environment, and a terminal-run `duo` would hand the user's shell's on.
    func commandEnvironment(binary: String) -> [String: String] {
        var environment = host.proxyEnvironment()
        environment["HOME"] = home.path
        environment["PATH"] = CLIToolCommandRunner.path(prefix: pathPrefix(binary: binary))
        environment["NO_COLOR"] = "1"
        return environment
    }

    /// `checked`'s request as `mise ls` lists it now.
    func row(of checked: ManagedItem, binary: String) async -> MiseToolsLs.Entry? {
        guard let output = await host.run(binary, ["ls", "--json"], commandEnvironment(binary: binary)), output.succeeded,
              let ls = MiseToolsLs.parse(output.stdout),
              let tool = ls.tools.first(where: { $0.name == checked.name })
        else { return nil }
        return tool.entries.first { entry in
            entry.isRow && entry.requestedVersion.map { Self.key(tool: tool.name, requested: $0) } == checked.key
        }
    }

    /// What `mise latest` printed: one line, a version; nil for nothing.
    static func version(_ stdout: Data) -> String? {
        let text = String(decoding: stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        return text
    }

    /// "node@20", "npm:prettier@2.0.0": one per request, holding no `|`.
    static func key(tool: String, requested: String) -> String {
        "\(tool)@\(requested)".replacingOccurrences(of: String(ManagerID.identitySeparator), with: "/")
    }

    static func item(
        tool: String, entry: MiseToolsLs.Entry, decided: MiseToolsOutdated.Decided, root: String,
        descriptor: ManagerDescriptor, effects: [ManagedItem.Effect], contents: (String) -> Data?
    ) -> ManagedItem {
        let toolDirectory = (entry.installPath as NSString).deletingLastPathComponent
        let backend = Self.backend(contents(toolDirectory + "/.mise.backend.toml"))?.full
        let newest = decided.latestOverall ?? decided.latestWithinRequest
        let source: ManagedItem.NotesSource?
        if backend == "core:node" {
            // Match the version the pane shows: stay within the request unless
            // the row offers a manual move off an exact pin.
            let target = decided.request?.kind == .exact && decided.vendorWouldUpgrade != true
                ? decided.latestOverall : decided.latestWithinRequest ?? decided.latestOverall
            if decided.blocker == nil, let target, VersionComparator.isNewer(target, than: entry.version) {
                source = nodeNotes(target) ?? nodeNotes(entry.version)
            } else {
                source = nodeNotes(entry.version)
            }
        } else {
            source = notes(releaseURL: decided.releaseURL, newest: newest, backend: backend, tool: tool,
                           installPath: entry.installPath, contents: contents)
        }
        return ManagedItem(
            descriptor: descriptor, root: root, key: key(tool: tool, requested: entry.requestedVersion ?? ""),
            name: tool, installPath: entry.installPath, shape: .request, request: decided.request,
            installed: entry.version, latestWithinRequest: decided.latestWithinRequest,
            latestOverall: decided.latestOverall, alsoInstalled: decided.alsoInstalled, backend: backend,
            notes: source,
            effects: effects,
            facts: (entry.source.map { [ManagedItem.Fact.source($0)] } ?? []) + decided.notes.map(ManagedItem.Fact.note))
    }

    /// What `mise upgrade` does besides moving the version: keeps the old one
    /// 24 h from 2026.8.15, removes it at once before. Nothing said when the
    /// version could not be read.
    static func effects(binaryVersion: String?) -> [ManagedItem.Effect] {
        guard let version = binaryVersion else { return [] }
        return VersionComparator.compare(version, purgatorySince) == .orderedAscending ? [.oldRemoved] : [.oldKept(for: "24h")]
    }

    static func binary(_ install: MiseInstall?) -> ManagedRoot.Binary? {
        guard let install, install.problem == nil else { return nil }
        let trust: ManagedRoot.Trust
        if install.quarantined {
            trust = .quarantined
        } else if install.signature == .vendor {
            trust = .vendorSigned(team: MiseScanner.teamIdentifier)
        } else {
            trust = .untrusted(install.signature)
        }
        return ManagedRoot.Binary(path: install.path, version: install.version, trust: trust)
    }

    /// `short = "jq"`, `full = "aqua:jqlang/jq"` from a tool's
    /// `.mise.backend.toml` (three `key = "value"` lines, MISE-05).
    static func backend(_ data: Data?) -> (short: String, full: String?)? {
        guard let data else { return nil }
        var values: [String: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { continue }
            values[parts[0].trimmingCharacters(in: .whitespaces)] = String(value.dropFirst().dropLast())
        }
        guard let short = values["short"], !short.isEmpty else { return nil }
        return (short, values["full"])
    }

    /// Reuse Node's versioned Markdown documents, as nvm and fnm do.
    private static func nodeNotes(_ version: String?) -> ManagedItem.NotesSource? {
        guard let version = version.flatMap(NodePrefixes.versionName),
              let major = VersionComparator.majorComponent(version), major > 0 else { return nil }
        return .rawMarkdown(NodeChangelog.source(major: major))
    }

    /// Where other rows' notes are (MISE-46 corrected, MISE-49): the GitHub release
    /// mise names, else a `github:`/`aqua:`/`ubi:` backend's repository, else an
    /// `npm:` package's own `repository`, else a `pipx:` package's PyPI project
    /// URLs (`ProjectURLRepo`, read when the notes are). Nothing for
    /// `cargo:`, `go:` or `asdf:` — an asdf id names the plugin's
    /// repository, not the tool's.
    static func notes(
        releaseURL: String?, newest: String?, backend: String?, tool: String, installPath: String,
        contents: (String) -> Data?
    ) -> ManagedItem.NotesSource? {
        if let releaseURL, let source = gitHubRelease(releaseURL, version: newest) { return source }
        guard let backend else { return nil }
        for prefix in ["github:", "aqua:", "ubi:"] where backend.hasPrefix(prefix) {
            // `github:o/r[exe=x]`, `ubi:o/r@1.2`: the options are not the repository.
            let id = backend.dropFirst(prefix.count).prefix { $0 != "[" && $0 != "@" }
            guard let repository = NpmChangelog.gitHubRepository(String(id)) else { return nil }
            return .gitHubReleases(owner: repository.owner, repo: repository.name, tagPrefix: "")
        }
        if backend.hasPrefix("npm:") {
            let package = String(backend.dropFirst("npm:".count))
            // `node_modules/` (the layout of 2026.10.7) or `lib/node_modules/` (npm's own).
            var manifest: Data?
            for layout in ["/node_modules/", "/lib/node_modules/"] where manifest == nil {
                manifest = contents(installPath + layout + package + "/package.json")
            }
            guard let manifest, let json = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any] else { return nil }
            let raw = json["repository"] as? String ?? (json["repository"] as? [String: Any])?["url"] as? String
            guard let repository = NpmChangelog.gitHubRepository(raw) else { return nil }
            return .gitHubReleases(owner: repository.owner, repo: repository.name, tagPrefix: "")
        }
        if backend.hasPrefix("pipx:") {
            // `pipx:black`, `pipx:psf/black` (a GitHub shorthand), `pipx:black[extras=d]`.
            let id = String(backend.dropFirst("pipx:".count).prefix { $0 != "[" && $0 != "@" })
            if id.contains("/"), let repository = NpmChangelog.gitHubRepository(id) {
                return .gitHubReleases(owner: repository.owner, repo: repository.name, tagPrefix: "")
            }
            guard !id.isEmpty, PipxMetadata.isIndexRequirement(id) else { return nil }
            return .pypiProject(id)
        }
        return nil
    }

    /// `https://github.com/jqlang/jq/releases/tag/jq-1.8.2` for 1.8.2 →
    /// jqlang/jq, tags prefixed "jq-". A tag that is the version, with or
    /// without a `v`, has no prefix.
    static func gitHubRelease(_ url: String, version: String?) -> ManagedItem.NotesSource? {
        guard let components = URLComponents(string: url), components.host == "github.com" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 5, parts[2] == "releases", parts[3] == "tag",
              let repository = NpmChangelog.gitHubRepository(parts[0] + "/" + parts[1])
        else { return nil }
        let tag = parts[4...].joined(separator: "/")
        var prefix = ""
        if let version, tag.hasSuffix(version), tag != version, tag != "v" + version {
            prefix = String(tag.dropLast(version.count))
            if prefix.hasSuffix("v") { prefix.removeLast() }
        }
        return .gitHubReleases(owner: repository.owner, repo: repository.name, tagPrefix: prefix)
    }
}
