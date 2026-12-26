import AppKit
import ApplicationServices

private let files = FileManager.default
private let key = "CustomScanPaths"
private let preferences = UserDefaults(suiteName: "com.duoupdater.app")!
private let root = URL(fileURLWithPath: "/tmp/DuoScan-\(UUID().uuidString.prefix(8))")
private let control = root.appendingPathComponent("Control/leaf")
// The picker exposes only the current directory's name after navigation.
// Do not accept an unrelated "My Tools" left over from a previous dialog.
private let folder = root.appendingPathComponent("My Tools \(root.lastPathComponent.suffix(8))")
private let selected = folder.appendingPathComponent("leaf")
private let appChoice = folder.appendingPathComponent("Choice.app")
private let version = "891.2.3"
private let banner = Data("leaf \(version)\n".utf8)

private func note(_ text: String) {
    print(text)
    fflush(stdout)
}

private func prepare() throws {
    // Leaf reads this version banner without executing the file. Control is
    // always discoverable, even in a VM with no other command-line tools.
    for file in [control, selected, folder.appendingPathComponent("Nested/leaf"),
                 folder.appendingPathComponent("luvus")] {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (file.lastPathComponent == "luvus" ? Data("unrelated\n".utf8) : banner).write(to: file)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
}

private func process(_ binary: URL, _ arguments: [String]) -> Process {
    let p = Process()
    p.executableURL = binary
    p.arguments = arguments
    var env = ProcessInfo.processInfo.environment
    env["DUO_STATE_DIR"] = root.appendingPathComponent("State").path
    env["LEAF_INSTALL_DIR"] = control.deletingLastPathComponent().path
    p.environment = env
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    return p
}

private func stop(_ process: Process?) {
    guard let process, process.isRunning else { return }
    process.terminate()
    if (try? waitFor("Test process failed to stop", seconds: 10, { process.isRunning ? nil : true })) == nil,
       process.isRunning {
        kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
    }
}

private func checkCLI(_ build: URL, added: Bool) throws {
    let output = root.appendingPathComponent("inventory")
    defer { try? files.removeItem(at: output) }
    try Data().write(to: output)
    let handle = try FileHandle(forWritingTo: output)
    defer { try? handle.close() }
    let cli = process(build.appendingPathComponent("duo"), ["list", "--json"])
    cli.standardOutput = handle
    try cli.run()
    defer { stop(cli) }
    try waitFor("CLI timed out", seconds: 90) { cli.isRunning ? nil : () }
    guard cli.terminationStatus == 0 else { throw Failure("CLI list failed") }
    let lines = try Data(contentsOf: output).split(separator: 10)
    var paths = [String]()
    for line in lines {
        guard let row = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw Failure("Invalid CLI row")
        }
        guard var path = row["path"] as? String else { continue }
        // Both spellings refer to this fixture. A stale /private/tmp row
        // must not disappear from the comparison after removal.
        if path.hasPrefix("/private" + root.path + "/") { path.removeFirst("/private".count) }
        guard path.hasPrefix(root.path + "/") else { continue }
        guard row["tool"] as? String == "leaf", row["installedVersion"] as? String == version else {
            throw Failure("CLI accepted an unrelated executable or reported a wrong version")
        }
        paths.append(path)
    }
    let expected = added ? [control.path, selected.path] : [control.path]
    guard paths.sorted() == expected.sorted() else { throw Failure("CLI inventory differs from expected paths") }
    note("PASS CLI control and exact paths (custom \(added ? "present" : "absent"))")
}

// The supervisor signs only observed cases after a clean exit and cleanup.
// Emit each identifier at the assertion that proves it, never from the plan.
private func passed(_ scenario: String) {
    note("CASE \(scenario)")
}

@discardableResult
private func refreshEvents(_ ui: Interface, since baseline: String = "") throws -> String {
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("refresh.sh")
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/bin/bash")
    reader.arguments = [script.path, String(ui.pid), baseline]
    let output = Pipe()
    reader.standardOutput = output
    try reader.run()
    defer { stop(reader) }
    try waitFor("Timed out reading CLI refresh events", seconds: 90) { reader.isRunning ? nil : () }
    let events = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard reader.terminationStatus == 0, !events.isEmpty else {
        throw Failure("Unexpected Workbench refresh events")
    }
    return events
}

private func run(_ build: URL, negativeControl: Bool) throws -> Bool {
    guard AXIsProcessTrusted() else { throw Failure("Accessibility permission is required for the test driver") }
    guard preferences.object(forKey: key) == nil || preferences.stringArray(forKey: key) == [] else {
        throw Failure("Use a test account with no custom scan paths")
    }
    let prior = preferences.stringArray(forKey: key)
    let original = prior ?? []
    let withFixture = original + [folder.path]
    try prepare()
    var launched: Process?
    defer {
        stop(launched)
        // The picker may have saved the wrong directory. Drop only entries
        // inside the private fixture, leaving concurrent user changes alone.
        if let paths = preferences.stringArray(forKey: key) {
            let roots = [root.path, "/private" + root.path]
            let rest = paths.filter { path in
                !roots.contains { path == $0 || path.hasPrefix($0 + "/") }
            }
            if prior == nil && rest.isEmpty { preferences.removeObject(forKey: key) }
            else if paths != rest { preferences.set(rest, forKey: key) }
        } else if let prior, preferences.object(forKey: key) == nil {
            preferences.set(prior, forKey: key)
        }
        if !preferences.synchronize() { note("ERROR Could not flush scan folder cleanup") }
    }

    func start() throws -> Interface {
        let app = process(build.appendingPathComponent("DuoUpdater.app/Contents/MacOS/DuoUpdater"), [
            "-AppleLanguages", "(en)", "-ApplePersistenceIgnoreState", "YES",
            "-CheckFrequency", "manual", "-AutomaticUpdates", "NO", "-SUEnableAutomaticChecks", "NO",
            "-SUAutomaticallyUpdate", "NO", "-hasCompletedOnboarding", "YES"
        ])
        try app.run()
        launched = app
        let ui = Interface(pid: app.processIdentifier)
        try ui.workbench()
        try ui.search(control.deletingLastPathComponent().path)
        try waitFor("No positive control in Workbench", seconds: 75) {
            ui.hasRow(control.path, version: version) ? () : nil
        }
        note("PASS Workbench control")
        return ui
    }

    func quit(_ ui: Interface) throws {
        guard let app = launched, app.processIdentifier == ui.pid else { throw Failure("Wrong test process") }
        try ui.quit()
        try waitFor("Quit timed out") { app.isRunning ? nil : () }
        guard app.terminationReason == .exit, app.terminationStatus == 0 else {
            throw Failure("Test app exited abnormally during quit")
        }
    }

    func checkAbsent(_ ui: Interface, _ path: String) throws {
        try ui.search(path)
        try waitFor("Unexpected Workbench match", seconds: 45) { ui.noResults(path) ? () : nil }
    }

    func checkPresent(_ ui: Interface, behindSettings: Bool = false) throws -> Bool {
        do {
            try waitFor("Expected one matching custom CLI row", seconds: 45) {
                if behindSettings { try ui.requireSettingsInFront() }
                return ui.hasCount(1, query: folder.path) && ui.hasRow(selected.path, version: version) ? () : nil
            }
            if behindSettings { try ui.requireSettingsInFront() }
            note("PASS Workbench exact path and version")
            return true
        } catch let error as WaitTimeout {
            guard ui.noResults(folder.path) else { throw error }
            note("FAIL Workbench returned No Results for the configured folder")
            return false
        }
    }

    try checkCLI(build, added: false)
    var ui = try start()
    try checkAbsent(ui, folder.path)
    passed("initial-absence")
    let beforeAdd = try refreshEvents(ui)
    let direct = try ui.add(folder, folder: folder)
    if !direct {
        note("FAIL folder selected but Add disabled. Trying the app inside to check discovery independently")
        // An app inside the directory would also add its parent. Do not
        // create one until direct selection has already failed.
        try files.createDirectory(at: appChoice, withIntermediateDirectories: false)
        guard try ui.add(appChoice, folder: folder) else { throw Failure("Cannot select app either") }
    }
    try waitFor("Folder not persisted by Settings") {
        preferences.stringArray(forKey: key) == withFixture ? () : nil
    }
    if direct { passed("add-folder") }
    try checkCLI(build, added: true)
    passed("cli-discovery")
    // The original query is still active behind Settings. Refocusing the
    // Workbench here would trigger its own rescan and mask a missed refresh.
    let live = try checkPresent(ui, behindSettings: true)
    if live {
        try refreshEvents(ui, since: beforeAdd)
        try ui.requireSettingsInFront()
        passed("live-discovery")
        try ui.workbench()
        if !negativeControl {
            try checkAbsent(ui, folder.appendingPathComponent("Nested").path)
            passed("exclude-nested")
        }
        try checkAbsent(ui, folder.appendingPathComponent("luvus").path)
        passed("exclude-unrelated")
        if !negativeControl {
            try ui.search(folder.path)
            try ui.closeWorkbench()
            guard try checkPresent(ui) else { throw Failure("Lost custom row after reopening") }
            passed("window-reopen")
        }
    }
    try quit(ui)
    ui = try start()
    try ui.search(folder.path)
    let cold = try checkPresent(ui)
    if cold { passed("process-relaunch") }
    // Keep both copies visible so an empty list cannot pass for a live
    // removal. Focusing Workbench again may cause an independent refresh.
    try ui.search(root.path)
    try waitFor("Removal control missing") {
        ui.hasCount(cold ? 2 : 1, query: root.path) && ui.hasRow(control.path, version: version) &&
        (!cold || ui.hasRow(selected.path, version: version)) ? () : nil
    }
    let beforeRemove = try refreshEvents(ui)
    guard preferences.synchronize(), preferences.stringArray(forKey: key) == withFixture else {
        throw Failure("Scan folders changed before removal")
    }
    try ui.remove(folder)
    try waitFor("Folder preference not removed") {
        preferences.stringArray(forKey: key) == original ? () : nil
    }
    try checkCLI(build, added: false)
    passed("cli-removal")
    try waitFor("Removal did not refresh Workbench", seconds: 45) {
        try ui.requireSettingsInFront()
        return ui.hasCount(1, query: root.path) && ui.hasRow(control.path, version: version) &&
        !ui.hasRow(selected.path) ? () : nil
    }
    if cold { try refreshEvents(ui, since: beforeRemove) }
    try ui.requireSettingsInFront()
    try ui.workbench()
    try ui.search(control.path)
    try waitFor("Control disappeared after removal") { ui.hasRow(control.path, version: version) ? () : nil }
    // A transient empty inventory while rescanning is insufficient.
    try checkAbsent(ui, folder.path)
    if cold { passed("live-removal") }
    try quit(ui)
    guard files.isExecutableFile(atPath: selected.path), try Data(contentsOf: selected) == banner else {
        throw Failure("Remove changed the executable")
    }
    passed("file-preserved")
    guard preferences.synchronize(), preferences.stringArray(forKey: key) == original else {
        throw Failure("Folder returned at quit")
    }
    try checkCLI(build, added: false)
    return direct && live && cold
}

do {
    let flags = Array(CommandLine.arguments.dropFirst(2))
    guard CommandLine.arguments.count >= 2, flags.isEmpty || flags == ["--negative-control"] else {
        throw Failure("usage: scan-folders <Release directory> [--negative-control]")
    }
    let build = URL(fileURLWithPath: CommandLine.arguments[1])
    let prior = preferences.stringArray(forKey: key)
    try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let result = Result { try run(build, negativeControl: !flags.isEmpty) }
    try files.removeItem(at: root)
    guard preferences.synchronize(), preferences.stringArray(forKey: key) == prior else {
        throw Failure("Scan folder cleanup failed")
    }
    guard try result.get() else { exit(1) }
    passed("restore-preferences")
} catch {
    note("ERROR \(error)")
    exit(2)
}
