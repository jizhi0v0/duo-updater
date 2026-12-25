import Darwin
import DuoUpdaterCore
import Foundation

public enum NestedAppPathsProbe {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message) }
    }

    private static func makeHelper(at executable: URL) async throws {
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: executable)
        let sealed = try await ChildProcess.run(
            "/usr/bin/codesign", ["--force", "--sign", "-", executable.path], onCancel: .terminateChild)
        try require(sealed.succeeded, "Could not seal fixture helper")
    }

    private static func spawnHelper(at executable: URL) throws -> pid_t {
        var pid: pid_t = 0
        var argv = [strdup(executable.path), strdup("60"), nil]
        defer { argv.forEach { free($0) } }
        var envp: [UnsafeMutablePointer<CChar>?] = [nil]
        var attrs: posix_spawnattr_t?
        guard posix_spawnattr_init(&attrs) == 0 else {
            throw Failure("Could not initialize posix_spawnattr")
        }
        defer { posix_spawnattr_destroy(&attrs) }
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        guard posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)) == 0,
              posix_spawnattr_setsigdefault(&attrs, &defaultSignals) == 0,
              posix_spawnattr_setsigmask(&attrs, &emptyMask) == 0,
              argv[0] != nil, argv[1] != nil,
              posix_spawn(&pid, executable.path, nil, &attrs, &argv, &envp) == 0 else {
            throw Failure("Could not spawn fixture helper")
        }
        return pid
    }

    private static func reapHelper(_ pid: pid_t, reaped: inout Bool) throws {
        let signalled = kill(pid, SIGTERM) == 0
        var status: Int32 = 0
        var waited: pid_t
        repeat { waited = waitpid(pid, &status, 0) } while waited == -1 && errno == EINTR
        if waited == pid { reaped = true }
        try require(signalled && waited == pid && (status & 0x7f) == SIGTERM,
                    "Helper exited unexpectedly (signalled=\(signalled), waited=\(waited), status=\(status))")
    }

    private static func writePlist(_ dictionary: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        try data.write(to: url)
    }

    /// Exercise a real spawned helper under `/var/folders/…` where `proc_pidpath`
    /// returns `/private/var/folders/…` and Foundation drops `/private`.
    private static func checkPrivateVarRefusal() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "DuoNestedVar-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        var cleaned = false
        defer { if !cleaned { try? fm.removeItem(at: root) } }

        let bundle = root.appendingPathComponent("Sample.app", isDirectory: true)
        let sibling = root.appendingPathComponent("Sample.app.old", isDirectory: true)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        let helper = bundle.appendingPathComponent("Contents/Helpers/Companion.app/Contents/MacOS/Companion")
        try await makeHelper(at: helper)

        let pid = try spawnHelper(at: helper)
        var reaped = false
        defer { if !reaped { _ = kill(pid, SIGTERM); var s: Int32 = 0; _ = waitpid(pid, &s, 0) } }

        let processes = NestedAppGuard.liveProcesses()
        let live = processes.first { $0.pid == pid }
        try require(live?.executablePath?.hasPrefix("/private/var/") == true,
                    "Expected kernel proc_pidpath under /private/var/")

        let viaVar = NestedAppGuard.refusal(bundle, appName: "Sample", processes: { processes })
        let privatePath = bundle.path.hasPrefix("/var/") ? "/private" + bundle.path : bundle.path
        let viaPrivate = NestedAppGuard.refusal(
            URL(fileURLWithPath: privatePath), appName: "Sample", processes: { processes })
        try require(viaVar?.appName == "Sample"
                    && viaVar?.blockers.map(\.name) == ["Companion"]
                    && viaVar?.blockers.map(\.pid) == [pid]
                    && viaPrivate == viaVar,
                    "Refusal missed live helper across /var and /private/var")
        try require(NestedAppGuard.refusal(sibling, appName: "Sample", processes: { processes }) == nil,
                    "Sibling bundle falsely claimed the running helper")

        try reapHelper(pid, reaped: &reaped)
        try require(NestedAppGuard.refusal(bundle, appName: "Sample", processes: NestedAppGuard.liveProcesses) == nil,
                    "Refusal remained after helper exited")
        try fm.removeItem(at: root)
        try require(!fm.fileExists(atPath: root.path), "Could not remove /var fixture")
        cleaned = true
        print("CASE private-var-refusal")
        fflush(stdout)
    }

    /// Exercise `/tmp` vs `/private/tmp` for live refusal and LaunchAgent
    /// exemption + invalid-program rejection inside the bundle.
    private static func checkPrivateTmpRefusal() async throws {
        let fm = FileManager.default
        let name = "DuoNestedTmp-\(UUID().uuidString)"
        let tmpRoot = URL(fileURLWithPath: "/tmp/" + name, isDirectory: true)
        let privateRoot = URL(fileURLWithPath: "/private/tmp/" + name, isDirectory: true)
        try fm.createDirectory(at: privateRoot, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        var cleaned = false
        defer { if !cleaned { try? fm.removeItem(at: privateRoot) } }

        let tmpBundle = tmpRoot.appendingPathComponent("Sample.app", isDirectory: true)
        let privateBundle = privateRoot.appendingPathComponent("Sample.app", isDirectory: true)
        let helper = privateBundle.appendingPathComponent("Contents/Helpers/Companion.app/Contents/MacOS/Companion")
        let agentRel = "Contents/Resources/Agent.app/Contents/MacOS/Agent"
        let agentExec = privateBundle.appendingPathComponent(agentRel)
        try await makeHelper(at: helper)
        try await makeHelper(at: agentExec)

        let agentsDir = privateBundle.appendingPathComponent("Contents/Library/LaunchAgents", isDirectory: true)
        try writePlist(["BundleProgram": agentRel, "ProgramArguments": ["Agent", "--bg"]],
                       to: agentsDir.appendingPathComponent("valid.plist"))
        // Leading slash targeting the existing in-bundle executable so removing
        // the absolute-path guard would admit it.
        try writePlist(["BundleProgram": "/" + agentRel],
                       to: agentsDir.appendingPathComponent("absolute.plist"))
        // Embedded NUL before an existing executable must not truncate inside realpath.
        let nulData = try PropertyListSerialization.data(
            fromPropertyList: ["BundleProgram": agentRel + "\0/Other"], format: .binary, options: 0)
        try nulData.write(to: agentsDir.appendingPathComponent("nul.plist"))
        // Existing sibling executable outside the bundle exercises containment.
        let outsideTool = privateRoot.appendingPathComponent("Outside/tool")
        try await makeHelper(at: outsideTool)
        try writePlist(["BundleProgram": "../Outside/tool"],
                       to: agentsDir.appendingPathComponent("outside.plist"))
        try writePlist(["BundleProgram": "Contents/Missing/../Resources/Agent.app/Contents/MacOS/Agent"],
                       to: agentsDir.appendingPathComponent("missing-dotdot.plist"))
        let dangling = privateBundle.appendingPathComponent("Contents/Resources/Dangling.app")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/nonexistent/Outside.app")
        try writePlist(["BundleProgram": "Contents/Resources/Dangling.app"],
                       to: agentsDir.appendingPathComponent("dangling.plist"))

        let readViaPrivate = NestedAppGuard.launchAgents(inBundle: privateBundle.path)
        let readViaTmp = NestedAppGuard.launchAgents(inBundle: tmpBundle.path)
        let expectedAgent = NestedAppGuard.LaunchAgent(
            program: tmpBundle.path + "/" + agentRel, arguments: ["Agent", "--bg"])
        try require(readViaPrivate == [expectedAgent] && readViaTmp == [expectedAgent],
                    "launchAgents diverged or accepted invalid plists across /tmp and /private/tmp")

        let pid = try spawnHelper(at: helper)
        var reaped = false
        defer { if !reaped { _ = kill(pid, SIGTERM); var s: Int32 = 0; _ = waitpid(pid, &s, 0) } }

        let liveProcesses = NestedAppGuard.liveProcesses()
        let live = liveProcesses.first { $0.pid == pid }
        try require(live?.executablePath?.hasPrefix("/private/tmp/") == true,
                    "Expected kernel proc_pidpath under /private/tmp/")

        let syntheticPID = (liveProcesses.map(\.pid).max() ?? pid) + 1000
        let syntheticAgent = NestedAppGuard.RunningProcess(
            pid: syntheticPID, parentPID: 1,
            executablePath: agentExec.path, isRegularApp: false,
            arguments: ["Agent", "--bg"])
        let combined = liveProcesses + [syntheticAgent]
        let viaTmp = NestedAppGuard.refusal(tmpBundle, appName: "Sample", processes: { combined })
        let viaPrivate = NestedAppGuard.refusal(privateBundle, appName: "Sample", processes: { combined })
        try require(viaTmp?.appName == "Sample"
                    && viaTmp?.blockers.map(\.name) == ["Companion"]
                    && viaTmp?.blockers.map(\.pid) == [pid],
                    "Refusal via /tmp did not block helper or falsely blocked declared LaunchAgent")
        try require(viaPrivate == viaTmp,
                    "Refusal via /private/tmp did not block helper or falsely blocked declared LaunchAgent")

        try reapHelper(pid, reaped: &reaped)
        let onlyAgent = NestedAppGuard.refusal(tmpBundle, appName: "Sample", processes: { [syntheticAgent] })
        try require(onlyAgent == nil, "Declared LaunchAgent was refused under /tmp")
        try fm.removeItem(at: privateRoot)
        try require(!fm.fileExists(atPath: privateRoot.path), "Could not remove /tmp fixture")
        cleaned = true
        print("CASE private-tmp-refusal")
        fflush(stdout)
    }

    /// Exercise combining-mark boundary safety (including live-process metadata
    /// collection), `/etc` vs `/private/etc` alias normalization, host-child
    /// exemption, and sibling isolation.
    private static func checkCombiningMarkAndExemption() async throws {
        let bundle = "/var/folders/zz/Sample.app"
        let host = NestedAppGuard.RunningProcess(
            pid: 901, parentPID: 1,
            executablePath: "/private/var/folders/zz/Sample.app/Contents/MacOS/Sample",
            isRegularApp: true)
        let hostChild = NestedAppGuard.RunningProcess(
            pid: 902, parentPID: 901,
            executablePath: "/private/var/folders/zz/Sample.app/Contents/Helpers/Child.app/Contents/MacOS/Child",
            isRegularApp: false)
        let combinedBlocker = NestedAppGuard.RunningProcess(
            pid: 903, parentPID: 1,
            executablePath: "/private/var/folders/zz/Sample.app/\u{0301}Helpers/Companion.app/Contents/MacOS/Companion",
            isRegularApp: false)
        let combinedFramework = NestedAppGuard.RunningProcess(
            pid: 904, parentPID: 1,
            executablePath: "/private/var/folders/zz/Sample.app/Contents/Frameworks/\u{0301}Sub.app/Contents/MacOS/Sub",
            isRegularApp: false)
        let sibling = NestedAppGuard.RunningProcess(
            pid: 905, parentPID: 1,
            executablePath: "/private/var/folders/zz/Sample.app.backup/Contents/Helpers/Other.app/Contents/MacOS/Other",
            isRegularApp: false)

        let blockers = NestedAppGuard.blockers(
            bundlePath: bundle,
            processes: [host, hostChild, combinedBlocker, combinedFramework, sibling])
        try require(blockers.map(\.name) == ["Companion"] && blockers.map(\.pid) == [903],
                    "Unexpected blockers across combining mark, host child and sibling: \(blockers)")

        // Exercise the `/private/etc/` normalization branch for both refusal and
        // declared LaunchAgent exemption without touching `/etc/` on disk.
        let etcBlocker = NestedAppGuard.RunningProcess(
            pid: 906, parentPID: 1,
            executablePath: "/private/etc/Sample.app/Contents/Helpers/Companion.app/Contents/MacOS/Companion",
            isRegularApp: false)
        let etcAgent = NestedAppGuard.LaunchAgent(
            program: "/private/etc/Sample.app/Contents/Resources/Agent.app/Contents/MacOS/Agent",
            arguments: ["Agent", "--etc"])
        let etcAgentProc = NestedAppGuard.RunningProcess(
            pid: 907, parentPID: 1,
            executablePath: "/etc/Sample.app/Contents/Resources/Agent.app/Contents/MacOS/Agent",
            isRegularApp: false, arguments: ["Agent", "--etc"])
        let etcResult = NestedAppGuard.blockers(
            bundlePath: "/etc/Sample.app",
            processes: [etcBlocker, etcAgentProc],
            launchAgents: [etcAgent])
        try require(etcResult.map(\.name) == ["Companion"] && etcResult.map(\.pid) == [906],
                    "Unexpected blockers across /etc and /private/etc: \(etcResult)")

        // Verify liveProcesses() collects argv even when a combining mark
        // follows `/` after the outer `.app` directory.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "DuoNestedComb-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        var cleaned = false
        defer { if !cleaned { try? fm.removeItem(at: root) } }
        let combinedBundle = root.appendingPathComponent("Sample.app", isDirectory: true)
        let combinedHelper = combinedBundle.appendingPathComponent(
            "\u{0301}Helpers/Companion.app/Contents/MacOS/Companion")
        try await makeHelper(at: combinedHelper)
        let pid = try spawnHelper(at: combinedHelper)
        var reaped = false
        defer { if !reaped { _ = kill(pid, SIGTERM); var s: Int32 = 0; _ = waitpid(pid, &s, 0) } }
        let live = NestedAppGuard.liveProcesses().first { $0.pid == pid }
        try require(live?.arguments?.last == "60",
                    "liveProcesses did not read arguments for combining-mark nested helper")
        try reapHelper(pid, reaped: &reaped)
        try fm.removeItem(at: root)
        try require(!fm.fileExists(atPath: root.path), "Could not remove combining-mark fixture")
        cleaned = true
        print("CASE combining-mark-and-exemption")
        fflush(stdout)
    }

    public static func run() async throws {
        try await checkPrivateVarRefusal()
        try await checkPrivateTmpRefusal()
        try await checkCombiningMarkAndExemption()
    }
}
