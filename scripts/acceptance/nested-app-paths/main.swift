import AppKit
import Darwin
import DuoUpdaterCore

typealias Guard = NestedAppGuard
typealias Sample = Guard.RunningProcess

struct Failure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

func require(_ ok: Bool, _ reason: String) throws {
    guard ok else { throw Failure(reason) }
}

// Each copy reads only itself. No system-wide process enumeration, other
// applications' arguments, process termination or installed software.
struct Observation: Codable {
    let pid: pid_t
    let parent: pid_t
    let path: String
    let regular: Bool
    let arguments: [String]?

    init() throws {
        pid = getpid()
        parent = getppid()
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        try require(n > 0, "kernel executable path unavailable")
        path = String(decoding: buffer.prefix(n).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let nested = path.components(separatedBy: ".app/").count > 2
        regular = nested && NSRunningApplication(processIdentifier: getpid())?.activationPolicy == .regular
        arguments = nested ? CommandLine.arguments : nil
    }

    var process: Sample {
        Sample(pid: pid, parentPID: parent, executablePath: path, isRegularApp: regular, arguments: arguments)
    }
}

struct Fixture {
    let root: URL
    var host: URL { root.appendingPathComponent("Fixture.app") }
    var linked: URL { root.appendingPathComponent("Alias.app") }
    var sibling: URL { root.appendingPathComponent("Fixture.app.old.app") }
    let helper = "Contents/Helpers/Worker.app/Contents/MacOS/Worker"
    var worker: URL { host.appendingPathComponent(helper) }
    var main: URL { host.appendingPathComponent("Contents/MacOS/Fixture") }

    func prepare() throws {
        let fm = FileManager.default
        let image = try URL(fileURLWithPath: Observation().path)
        func propertyList(_ values: [String: Any], at file: URL) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
                .write(to: file, options: .withoutOverwriting)
        }
        for target in [main, worker, sibling.appendingPathComponent(helper)] {
            let name = target.lastPathComponent
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: image, to: target)
            try propertyList(["CFBundleExecutable": name, "CFBundlePackageType": "APPL",
                              "CFBundleIdentifier": "invalid.duo.acceptance." + name, "LSUIElement": true],
                             at: target.deletingLastPathComponent().deletingLastPathComponent()
                                .appendingPathComponent("Info.plist"))
        }
        try fm.createSymbolicLink(at: linked, withDestinationURL: host)
        try fm.createSymbolicLink(at: host.appendingPathComponent("Contents/Helpers/Service"),
                                  withDestinationURL: worker)
        try propertyList(["BundleProgram": "Contents/Helpers/Service",
                          "ProgramArguments": ["Worker", "--service"]],
                         at: host.appendingPathComponent("Contents/Library/LaunchAgents/fixture.plist"))
    }

    // Inherit the supervisor's process group. The sample reports its own
    // snapshot and then waits for EOF. Closing the pipe and reaping on both
    // paths also handles an assertion failure in the parent.
    func launch(_ executable: URL, argument: String, mode: String,
                inspect: (pid_t, Data) throws -> Void) throws {
        let own = try Observation()
        try require(FileManager.default.contentsEqual(atPath: own.path, andPath: executable.path),
                    "fixture is not a copy of the acceptance executable")
        let input = Pipe(), output = Pipe()
        var actions: posix_spawn_file_actions_t?
        try require(posix_spawn_file_actions_init(&actions) == 0, "spawn actions unavailable")
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attrs: posix_spawnattr_t?
        try require(posix_spawnattr_init(&attrs) == 0, "spawn attributes unavailable")
        defer { posix_spawnattr_destroy(&attrs) }
        try require(posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0
            && posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, STDIN_FILENO) == 0
            && posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO) == 0
            && posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO) == 0
            && posix_spawn_file_actions_addchdir_np(&actions, root.path) == 0, "cannot isolate sample")
        var argv = [strdup(executable.path), strdup(argument), nil]
        var env = [strdup("HOME=" + root.path), strdup("TMPDIR=" + root.path), strdup("DUO_NESTED_ROLE=" + mode), nil]
        defer { for value in argv + env { free(value) } }
        try require(!argv.dropLast().contains(nil) && !env.dropLast().contains(nil), "missing spawn arguments")
        var pid: pid_t = 0
        try require(posix_spawn(&pid, executable.path, &actions, &attrs, &argv, &env) == 0, "sample launch failed")
        input.fileHandleForReading.closeFile()
        output.fileHandleForWriting.closeFile()
        let inspection = Result {
            try require(getpgid(pid) == getpgrp(), "sample left supervised process group")
            try inspect(pid, output.fileHandleForReading.readDataToEndOfFile())
        }
        input.fileHandleForWriting.closeFile()
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            if errno != EINTR { throw Failure("sample wait failed") }
        }
        try inspection.get()
        try require(status == 0, "sample did not exit cleanly")
    }

    func observe(_ executable: URL, argument: String, _ inspect: (Sample) throws -> Void) throws {
        try launch(executable, argument: argument, mode: "observe") { pid, data in
            let sample = try JSONDecoder().decode(Observation.self, from: data)
            try require(sample.pid == pid && sample.parent == getpid(),
                        "child identity changed")
            let nested = executable.path.components(separatedBy: ".app/").count > 2
            let correctArguments = nested ? sample.arguments?.dropFirst().elementsEqual([argument]) == true
                : sample.arguments == nil
            try require(sample.path == executable.path && !sample.regular && correctArguments,
                        "unexpected kernel path, activation policy or invocation")
            var status: Int32 = 0
            try require(waitpid(pid, &status, WNOHANG) == 0, "fixture exited before the decision")
            try inspect(sample.process)
            try require(waitpid(pid, &status, WNOHANG) == 0, "fixture exited during the decision")
        }
    }

    func checkParent(_ executable: URL, argument: String) throws {
        try launch(executable, argument: argument, mode: "parent") { _, data in
            try require(data == Data("observed child\n".utf8), "parent comparison failed")
        }
    }

    func inspectChild() throws {
        let owner = try Observation()
        let isHost = owner.path == main.path
        try require(isHost ? owner.arguments == nil : owner.path == worker.path
                    && owner.arguments?.dropFirst().elementsEqual(["--service"]) == true,
                    "wrong parent role")
        try observe(worker, argument: "--worker") { child in
            for bundle in [host, linked] {
                let refusal = Guard.refusal(bundle, appName: "Fixture") { [owner.process, child] }
                try require((refusal?.blockers.map(\.pid) ?? []) == (isHost ? [] : [child.pid]),
                            isHost ? "ordinary host child refused" : "service hid its independent child")
            }
        }
    }

    func run() throws {
        try prepare()
        let logical = URL(fileURLWithPath: String(host.path.dropFirst("/private".count)))
        try require(logical.path.hasPrefix("/tmp/") && logical.resolvingSymlinksInPath().path == linked.resolvingSymlinksInPath().path,
                    "fixture alias is not the same bundle")
        let bundles = [host, logical, linked]
        try observe(worker, argument: "--independent") { child in
            for bundle in bundles {
                guard let refusal = Guard.refusal(bundle, appName: "Fixture", processes: { [child] }) else {
                    throw Failure("independent nested app was allowed through a path alias")
                }
                try require(refusal.blockers.map(\.pid) == [child.pid]
                            && refusal.blockers.map(\.name) == ["Worker"], "wrong refusal target")
                let message = refusal.errorDescription(nextStep: .relaunch)
                try require(message.contains("Worker is running from inside Fixture")
                            && message.hasSuffix("Quit it, then relaunch again. Fixture was not updated."),
                            "wrong relaunch advice")
                do {
                    try Guard.check(bundle, appName: "Fixture", processes: { [child] })
                    throw Failure("throwing guard allowed replacement")
                } catch let error as NestedAppRunningError {
                    try require(error == refusal, "throwing and reporting guards disagree")
                }
            }
            print("CASE independent-relaunch")
            let app = InstalledApp(name: "Fixture", bundleID: "invalid.duo.acceptance.Fixture",
                                   shortVersion: "1.0", buildVersion: nil, path: linked,
                                   isMASApp: false, sparkleFeedURL: nil)
            let row = UpdateResult(app: app, remote: nil, status: .unknown)
            for route in InstallCoordinator.Route.allCases {
                var reads = 0
                let result = InstallCoordinator.processRefusal(for: row, route: route) {
                    reads += 1
                    return [child]
                }
                switch route {
                case .homebrew, .vendor, .sparkle:
                    let error = result as? NestedAppRunningError
                    try require(reads == 1 && error?.blockers.map(\.pid) == [child.pid]
                                && error?.errorDescription?.contains("then update again.") == true,
                                "install preflight skipped the nested app")
                case .appStore, .installer, .xcode:
                    try require(reads == 0 && result == nil, "unrelated route acquired a refusal")
                }
            }
            print("CASE install-preflight")
        }
        try observe(worker, argument: "--service") { service in
            for bundle in bundles {
                let declarations = Guard.launchAgents(inBundle: bundle.path)
                try require(Array(declarations) == [.init(program: worker.resolvingSymlinksInPath().path,
                                                    arguments: ["Worker", "--service"])],
                            "linked service declaration was lost")
                try require(Guard.refusal(bundle, appName: "Fixture") { [service] } == nil,
                            "declared service was refused")
            }
        }
        print("CASE declared-service")
        print("CASE linked-bundle-agents")
        try checkDeskPort()
        print("CASE deskport-copy")
        try checkParent(worker, argument: "--service")
        print("CASE service-child")
        try checkParent(main, argument: "--host")
        print("CASE host-child")
        try observe(sibling.appendingPathComponent(helper), argument: "--independent") { other in
            let own = Guard.refusal(sibling, appName: "Sibling") { [other] }
            try require(own?.blockers.map(\.pid) == [other.pid], "sibling positive control did not block")
            try require(Guard.refusal(host, appName: "Fixture") { [other] } == nil, "sibling prefix collision")
        }
        print("CASE sibling-boundary")
        try checkDeclarations()
        try checkAliases()
        print("CASE alias-comparisons")
        try checkPathSeparators()
        print("CASE unicode-path-boundaries")
        for folder in ["Applications", "various", "tmp2", "etcetera"] {
            let plain = "/\(folder)/Example.app"
            let prefixed = "/private" + plain
            for (own, other) in [(plain, prefixed), (prefixed, plain)] {
                let sample = Sample(pid: 503, parentPID: 1, executablePath: own + "/" + helper, isRegularApp: false)
                try require(Guard.blockers(bundlePath: own, processes: [sample]).map(\.pid) == [503]
                    && Guard.blockers(bundlePath: other, processes: [sample]).isEmpty,
                    "unrelated private directory was treated as a system alias")
            }
        }
        print("CASE private-path-boundaries")
        try checkRelaunchRoles()
        print("CASE relaunch-roles")
    }

    // Synthetic argument vectors exercise VMPal-specific policy without
    // starting, inspecting or interacting with a VM or its host.
    func checkRelaunchRoles() throws {
        let path = "/tmp/Example.app"
        func process(_ pid: pid_t, _ relative: String, _ arguments: [String] = [], regular: Bool = false) -> Sample {
            Sample(pid: pid, parentPID: 1, executablePath: "/private" + path + "/Contents/" + relative,
                   isRegularApp: regular, arguments: arguments)
        }
        let machine = "Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine"
        let vm = process(601, machine, ["vm", "--machine", "/tmp/Example.vmpal"])
        let relay = process(602, machine, ["vm", "--mcp-library"])
        let service = process(603, machine, ["vm", "--containers", "--service"])
        let ordinary = process(604, "Helpers/Worker.app/Contents/MacOS/Worker", regular: true)
        let login = process(605, "Library/LoginItems/Entry.app/Contents/MacOS/Entry")
        let framework = process(606, "Frameworks/Engine.app/Contents/MacOS/Engine")
        let declaration = Guard.LaunchAgent(program: path + "/Contents/" + machine,
                                            arguments: ["vm", "--containers", "--service"])
        let blocked = Guard.blockers(bundlePath: path, processes: [relay, service, ordinary, login, framework, vm],
                                     launchAgents: [declaration])
        try require(blocked.map(\.pid) == [601] && blocked.first?.vmName == "Example",
                    "machine, relay, service or regular-app policy changed")
        let launcher = process(607, "Helpers/GeminiAppLauncher.app/Contents/MacOS/Launcher")
        let main = process(608, "MacOS/Example")
        let alone = Guard.blockers(bundlePath: path, processes: [launcher])
        try require(alone.map(\.pid) == [607] && alone.first?.needsHostRunning == true,
                    "orphaned launcher should require its host")
        try require(Guard.blockers(bundlePath: path, processes: [launcher, main]).isEmpty,
                    "running host failed to clear its rebuilt launcher")
    }

    // The protocol change also consumes RunningProcess.path. The sample is
    // our own signed executable, never an installed copy of DeskPort.
    func checkDeskPort() throws {
        let fm = FileManager.default
        let target = root.appendingPathComponent("DeskPort.app")
        let other = root.appendingPathComponent("DeskPort.app.old.app")
        let alias = root.appendingPathComponent("LinkedDeskPort.app")
        let executable = "Contents/MacOS/DeskPort"
        for bundle in [target, other] {
            let file = bundle.appendingPathComponent(executable)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: worker, to: file)
        }
        try fm.createSymbolicLink(at: alias, withDestinationURL: target)
        func refusal(_ bundle: URL, _ process: Sample, from: String = "0.4.4", to: String = "0.4.5",
                     source: String = "GitHub") -> (any LocalizedError)? {
            let app = InstalledApp(name: "DeskPort", bundleID: "io.github.keithxc.DeskPort",
                                   shortVersion: from, buildVersion: nil, path: bundle,
                                   isMASApp: false, sparkleFeedURL: nil)
            let release = RemoteVersion(shortVersion: to, version: nil, downloadURL: nil, sourceName: source)
            let row = UpdateResult(app: app, remote: release, status: .updateAvailable(latest: to))
            return InstallCoordinator.processRefusal(for: row, route: .vendor) { [process] }
        }
        let logical = URL(fileURLWithPath: String(target.path.dropFirst("/private".count)))
        for copy in [other, target] {
            let file = copy.appendingPathComponent(executable)
            try observe(file, argument: "--desk") { running in
                let saved = Sample(pid: running.pid, parentPID: running.parentPID, executablePath: nil,
                                   launchedPath: running.executablePath, isRegularApp: false)
                let short = Sample(pid: running.pid, parentPID: running.parentPID, executablePath: nil,
                                   launchedPath: String(file.path.dropFirst("/private".count)), isRegularApp: false)
                for bundle in [target, logical, alias, other] {
                    for process in [running, saved, short] {
                        let error = refusal(bundle, process)
                        if (copy == other) != (bundle == other) {
                            try require(error == nil, "DeskPort sibling blocked")
                        } else {
                            try require((error as? AppMustQuitBeforeUpdate)?.appName == "DeskPort",
                                        "DeskPort protocol change missed a running copy")
                        }
                    }
                    try require(refusal(bundle, running, from: "0.4.5", to: "2.0.0") == nil
                        && refusal(bundle, running, from: "0.4.0", to: "0.4.4") == nil
                        && refusal(bundle, running, source: "Sparkle") == nil,
                        "DeskPort version or source exception changed")
                }
                // A saved launch path can survive removal of the entire bundle.
                try fm.removeItem(at: copy)
                try require(!fm.fileExists(atPath: copy.path), "DeskPort copy still present")
                for process in [saved, short] {
                    try require(refusal(copy, process) is AppMustQuitBeforeUpdate,
                                "missing bundle lost its DeskPort process")
                    try require(refusal(copy == other ? target : other, process) == nil,
                                "unlinked DeskPort matched a sibling")
                    try require(refusal(copy, process, from: "0.4.5", to: "2.0.0") == nil
                        && refusal(copy, process, source: "Homebrew") == nil,
                        "missing bundle changed the DeskPort protocol or source rule")
                }
            }
        }
        print("CASE deskport-removed-copy")
    }

    // Keep a real worker running and change just the installed declaration.
    // A path that cannot be traversed must not exempt an unrelated executable
    // even when URL normalization would make the paths and arguments match.
    func checkDeclarations() throws {
        let fm = FileManager.default
        let plist = host.appendingPathComponent("Contents/Library/LaunchAgents/fixture.plist")
        func declare(_ relative: String, format: PropertyListSerialization.PropertyListFormat = .xml) throws {
            let info: [String: Any] = ["BundleProgram": relative, "ProgramArguments": ["Worker", "--service"]]
            try PropertyListSerialization.data(fromPropertyList: info, format: format, options: 0).write(to: plist)
        }
        let absent = host.appendingPathComponent("Missing")
        try fm.createSymbolicLink(at: host.appendingPathComponent("Broken"), withDestinationURL: absent)
        let file = host.appendingPathComponent("File")
        try Data().write(to: file, options: .withoutOverwriting)
        try observe(worker, argument: "--service") { sample in
            func checkInvalid() throws {
                for bundle in [host, linked] {
                    try require(Guard.launchAgents(inBundle: bundle.path).isEmpty, "invalid service was published")
                    let error = Guard.refusal(bundle, appName: "Fixture") { [sample] }
                    try require(error?.blockers.map(\.pid) == [sample.pid], "invalid declaration hid a live worker")
                }
            }
            // Unlike a dangling link, this resolves to a real executable.
            // Its sibling bundle shares the host's entire name prefix.
            let outside = sibling.appendingPathComponent(helper)
            let link = host.appendingPathComponent("Outside")
            try fm.createSymbolicLink(at: link, withDestinationURL: outside)
            guard let resolved = realpath(link.path, nil) else { throw Failure("sibling link did not resolve") }
            defer { free(resolved) }
            try require(String(cString: resolved) == outside.path && fm.isExecutableFile(atPath: link.path),
                        "wrong sibling link target")
            for program in ["Outside", "../" + sibling.lastPathComponent + "/" + helper, outside.path, "/" + helper] {
                try declare(program)
                try checkInvalid()
            }
            print("CASE external-service-target")

            let cases: [(String, Int32, String)] = [
                ("Missing", ENOENT, "missing-component"),
                ("Broken", ENOENT, "broken-link"),
                ("File", ENOTDIR, "non-directory"),
            ]
            for (component, code, name) in cases {
                let program = component + "/../" + helper
                var info = stat()
                let result = stat(host.path + "/" + program, &info)
                let failure = errno
                try require(result != 0 && failure == code, "unexpected declaration fixture")
                try declare(program)
                try checkInvalid()
                print("CASE " + name)
            }
            let invalid = helper + "\0suffix"
            try declare(invalid, format: .binary)
            let contents = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
            try require((contents as? [String: Any])?["BundleProgram"] as? String == invalid,
                        "binary declaration did not preserve the embedded NUL")
            try checkInvalid()
            print("CASE embedded-nul")

            // Traverse the link first. Removing "Via/.." as text points
            // at the other running worker and would reverse the decision.
            let sub = host.appendingPathComponent("A/Sub")
            let physical = host.appendingPathComponent("A/" + helper)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: host.appendingPathComponent("Via"), withDestinationURL: sub)
            try fm.createDirectory(at: physical.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: worker, to: physical)
            try declare("Via/../" + helper)
            try observe(physical, argument: "--service") { actual in
                for bundle in [host, linked] {
                    let declarations = Guard.launchAgents(inBundle: bundle.path)
                    try require(declarations.map(\.program) == [physical.resolvingSymlinksInPath().path],
                                "parent component did not follow the directory symlink")
                    let error = Guard.refusal(bundle, appName: "Fixture") { [actual, sample] }
                    try require(error?.blockers.map(\.pid) == [sample.pid], "wrong worker exempted")
                }
            }
            print("CASE physical-traversal")
            for valid in [helper, "Contents/Helpers/Service"] {
                try declare(valid)
                try require(Guard.refusal(linked, appName: "Fixture") { [sample] } == nil,
                            "valid service was refused after refresh")
                try fm.removeItem(at: plist)
                let error = Guard.refusal(linked, appName: "Fixture") { [sample] }
                try require(error?.blockers.map(\.pid) == [sample.pid], "stale service exemption survived removal")
            }
        }
        print("CASE refreshed-declaration")

        // Synthetic ancestry with known arguments. Losing an intermediate
        // link cannot turn the service into an ordinary parent for this check.
        let directory = host.appendingPathComponent("Sub")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: host.appendingPathComponent("Link"), withDestinationURL: directory)
        let agent = "Contents/Helpers/Agent"
        try Data().write(to: host.appendingPathComponent(agent), options: .withoutOverwriting)
        try declare("Link/../" + agent)
        func children(_ argument: String, expected: [pid_t]) throws {
            let parent = Sample(pid: 801, parentPID: 1, executablePath: host.path + "/" + agent,
                                isRegularApp: false, arguments: ["Agent", argument])
            let child = Sample(pid: 802, parentPID: 801, executablePath: worker.path, isRegularApp: false)
            for bundle in [host, linked] {
                let refusal = Guard.refusal(bundle, appName: "Fixture") { [parent, child] }
                let declarations = Guard.launchAgents(inBundle: bundle.path)
                let direct = Guard.blockers(bundlePath: host.path, processes: [parent, child], launchAgents: declarations)
                try require((refusal?.blockers.map(\.pid) ?? []) == expected, "service child decision changed")
                try require(direct.map(\.pid) == expected, "public declaration reader lost the child decision")
            }
        }
        try children("--service", expected: [802])
        try children("--other", expected: [])
        try fm.removeItem(at: directory)
        try children("--service", expected: [802])
        try children("--other", expected: [])
        print("CASE lost-service-link")
        print("CASE lost-service-public-api")

        // Keep both real copies alive while only their executable disappears.
        // Supply saved paths and an unreadable-argv variant explicitly. The
        // child record models the known service's independent nested helper.
        try declare(helper)
        try observe(worker, argument: "--service") { service in
            try observe(worker, argument: "--independent") { independent in
                func verify(_ samples: [Sample], _ expected: [pid_t]) throws {
                    for bundle in [host, linked] {
                        let declarations = Guard.launchAgents(inBundle: bundle.path)
                        let direct = Guard.blockers(bundlePath: host.path, processes: samples, launchAgents: declarations)
                        let refused = Guard.refusal(bundle, appName: "Fixture") { samples }
                        try require(direct.map(\.pid) == expected && (refused?.blockers.map(\.pid) ?? []) == expected,
                                    "service identity or child changed across unlink")
                    }
                }
                func check(_ agent: Sample, _ other: Sample) throws {
                    let unreadable = Sample(pid: other.pid, parentPID: other.parentPID,
                                            executablePath: other.executablePath, launchedPath: other.launchedPath,
                                            isRegularApp: false)
                    let child = Sample(pid: 875, parentPID: agent.pid,
                                       executablePath: host.path + "/Contents/Helpers/Child.app/Contents/MacOS/Child",
                                       isRegularApp: false)
                    try verify([agent], [])
                    try verify([other], [other.pid])
                    try verify([unreadable], [unreadable.pid])
                    try verify([agent, child], [child.pid])
                }
                try check(service, independent)
                try fm.removeItem(at: worker)
                try require(!fm.fileExists(atPath: worker.path), "fixture was not unlinked")
                func saved(_ sample: Sample) -> Sample {
                    Sample(pid: sample.pid, parentPID: sample.parentPID, executablePath: nil,
                           launchedPath: worker.path, isRegularApp: false, arguments: sample.arguments)
                }
                let retained = saved(service)
                try check(retained, saved(independent))
                // The snapshot taken before unlink has no saved path. The
                // missing-file exception needs the kernel's saved identity.
                try verify([service], [service.pid])
                print("CASE saved-launch-path")
                print("CASE unlinked-service")
                let directory = worker.deletingLastPathComponent()
                try fm.createSymbolicLink(at: host.appendingPathComponent("Executables"), withDestinationURL: directory)
                for valid in ["./" + helper, "Executables/" + worker.lastPathComponent] {
                    try declare(valid)
                    try check(retained, saved(independent))
                }
                print("CASE unlinked-service-parent")
                for invalid in ["Missing/../", "Broken/../", "File/../", "/"] {
                    try declare(invalid + helper)
                    for bundle in [host, linked] {
                        try require(Guard.launchAgents(inBundle: bundle.path).isEmpty,
                                    "invalid service published after unlink")
                    }
                    try verify([retained], [retained.pid])
                }
                print("CASE unlinked-invalid-declaration")
                try fm.createDirectory(at: worker, withIntermediateDirectories: false)
                try declare(helper + "/.")
                for bundle in [host, linked] {
                    try require(Guard.launchAgents(inBundle: bundle.path).isEmpty, "published directory as program")
                }
                try verify([retained], [retained.pid])
                try fm.removeItem(at: worker)
                print("CASE directory-is-not-program")
                try declare(helper)
                try fm.createSymbolicLink(at: worker, withDestinationURL: absent)
                try verify([retained], [retained.pid])
                try fm.removeItem(at: worker.deletingLastPathComponent())
                try verify([retained], [retained.pid])
                print("CASE unlinked-missing-parent")
            }
        }
    }

    // A leading combining mark can join the preceding slash in a Swift
    // Character. It still starts a distinct POSIX path component.
    func checkPathSeparators() throws {
        let base = "/tmp/\u{301}Example.app"
        let independent = Sample(pid: 901, parentPID: 1,
                                 executablePath: "/private" + base + "/" + helper, isRegularApp: false)
        try require(Guard.blockers(bundlePath: base, processes: [independent]).map(\.pid) == [901],
                    "combining mark obscured the directory alias")

        let program = "Contents/Helpers/Accent.app/Contents/MacOS/\u{301}Worker"
        let fm = FileManager.default
        let executable = host.appendingPathComponent(program)
        let parent = executable.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try fm.copyItem(atPath: try Observation().path, toPath: executable.path)
        let record = ["BundleProgram": program]
        let plist = host.appendingPathComponent("Contents/Library/LaunchAgents/fixture.plist")
        try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0).write(to: plist)
        let saved = Sample(pid: 902, parentPID: 1, executablePath: nil,
                           launchedPath: executable.path, isRegularApp: false, arguments: ["Worker"])
        try fm.removeItem(at: executable)
        try require(Guard.refusal(host, appName: "Fixture") { [saved] } == nil,
                    "missing leaf was not recognized")
        try fm.removeItem(at: parent)
        let blocked = Guard.refusal(host, appName: "Fixture") { [saved] }
        try require(blocked?.blockers.map(\.pid) == [902], "missing parent treated as part of the file name")
    }

    func checkAliases() throws {
        for directory in ["tmp", "var", "etc"] {
            let path = "/\(directory)/Example.app"
            for (bundle, physical) in [(path, "/private" + path), ("/private" + path, path)] {
                let target = physical + "/" + helper
                let agent = Guard.LaunchAgent(program: bundle + "/" + helper, arguments: ["Worker", "--service"])
                let service = Sample(pid: 501, parentPID: 1, executablePath: target,
                                     isRegularApp: false, arguments: ["worker", "--service"])
                let tool = Sample(pid: 502, parentPID: 1, executablePath: target,
                                  isRegularApp: false, arguments: ["worker", "--independent"])
                let blockers = Guard.blockers(bundlePath: bundle + "/", processes: [service, tool], launchAgents: [agent])
                try require(blockers.map(\.pid) == [502], "path spelling changed the instance decision")
            }
        }
    }
}

func run() throws {
    func report(_ data: Data) throws {
        let output = FileHandle.standardOutput
        try output.write(contentsOf: data)
        try output.close()
        _ = FileHandle.standardInput.readDataToEndOfFile()
    }
    switch ProcessInfo.processInfo.environment["DUO_NESTED_ROLE"] {
    case "observe":
        try report(JSONEncoder().encode(Observation()))
    case "parent":
        guard let path = realpath(".", nil) else { throw Failure("fixture root unavailable") }
        defer { free(path) }
        let directory = String(cString: path)
        try require(directory.range(of: "^/private/tmp/duo-nested-[A-Za-z0-9]{8}$", options: .regularExpression) != nil,
                    "unexpected fixture directory")
        try Fixture(root: URL(fileURLWithPath: directory)).inspectChild()
        try report(Data("observed child\n".utf8))
    case nil:
        var template = Array("/private/tmp/duo-nested-XXXXXXXX".utf8CString)
        guard let path = mkdtemp(&template) else { throw Failure("temporary directory unavailable") }
        let root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        do {
            try Fixture(root: root).run()
        } catch {
            try FileManager.default.removeItem(at: root)
            throw error
        }
        try FileManager.default.removeItem(at: root)
        try require(!FileManager.default.fileExists(atPath: root.path), "fixture remained after cleanup")
        print("CASE cleanup")
    default:
        throw Failure("unknown role")
    }
}

do {
    try run()
} catch {
    let reason = (error as? Failure)?.reason ?? "fixture setup, transfer or cleanup failed"
    try? FileHandle.standardError.write(contentsOf: Data("FAIL \(reason)\n".utf8))
    exit(1)
}
