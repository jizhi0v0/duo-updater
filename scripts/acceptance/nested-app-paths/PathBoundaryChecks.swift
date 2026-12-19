import Foundation
import DuoUpdaterCore

extension Fixture {
    // The protocol change also consumes RunningProcess.path. The sample is
    // our own signed executable, never an installed copy of DeskPort.
    func checkDeskPort() throws {
        let fm = FileManager.default
        let target = root.appendingPathComponent("DeskPort.app")
        let other = root.appendingPathComponent("DeskPort.app.old.app")
        let alias = root.appendingPathComponent("LinkedDeskPort.app")
        let executable = "Contents/MacOS/DeskPort"
        func createCopy(at bundle: URL) throws {
            let file = bundle.appendingPathComponent(executable)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: worker, to: file)
        }
        try createCopy(at: target)
        try createCopy(at: other)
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
            // The first removal check ended and its process has exited.
            // Restore that sibling before testing the reverse direction.
            if copy == target { try createCopy(at: other) }
            try require([target, other].allSatisfy {
                fm.isExecutableFile(atPath: $0.appendingPathComponent(executable).path)
            }, "missing live sibling control")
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
                    try require((refusal(alias, process) is AppMustQuitBeforeUpdate) == (copy == target),
                                "surviving link lost DeskPort identity")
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

    // A non-spacing mark after the separator is part of the next
    // component, even for policy-specific directory and helper names.
    func checkMarkedRoles() throws {
        let path = "/tmp/Example.app"
        func process(_ pid: pid_t, _ relative: String, _ arguments: [String] = []) -> Sample {
            Sample(pid: pid, parentPID: 1, executablePath: "/private" + path + "/Contents/" + relative,
                   isRegularApp: false, arguments: arguments)
        }
        let entry = "/\u{301}Entry.app/Contents/MacOS/Entry"
        let samples = [process(621, "Library/LoginItems" + entry), process(622, "Frameworks" + entry),
                       process(623, "Helpers" + entry), process(624, "Helpers/Service.framework" + entry),
                       process(625, "Helpers/Service.appex" + entry), process(626, "FrameworksOther" + entry),
                       process(627, "Library/LoginItems2" + entry)]
        let blocked = Guard.blockers(bundlePath: path, processes: samples)
        try require(blocked.map(\.pid) == [623, 626, 627] && blocked.allSatisfy { $0.name == "\u{301}Entry" },
                    "fixed directory or extension exclusion changed")
        print("CASE marked-directory-exclusions")

        let helper = "Helpers/VMPalMachine.app/"
        let marked = helper + "\u{301}Tools/Machine"
        let machine = process(631, marked, ["vm", "--machine", "/tmp/Marked.vmpal"])
        let relay = process(632, marked, ["vm", "--mcp-library"])
        let ordinary = process(633, marked, ["vm", "--mcp-library", "extra"])
        let tool = helper + "Contents/MacOS/VMPalMachine"
        let relayID = process(634, tool, ["vm", "--mcp", UUID().uuidString])
        let invalid = process(635, tool, ["vm", "--mcp", "invalid"])
        let roles = Guard.blockers(bundlePath: path, processes: [machine, relay, ordinary, relayID, invalid])
        try require(roles.map(\.pid) == [631, 633, 635] && roles.first?.vmName == "Marked",
                    "machine or relay instance changed at a separator")
        let launcher = process(636, "Helpers/GeminiAppLauncher.app/\u{301}Tools/Launcher")
        let relaunch = process(637, "Resources/BTTRelaunch.app/\u{301}Tools/Relaunch")
        let host = process(638, "MacOS/Host")
        let alone = Guard.blockers(bundlePath: path, processes: [launcher, relaunch])
        try require(alone.map(\.pid) == [636, 637] && alone.map(\.needsHostRunning) == [true, false]
                    && Guard.blockers(bundlePath: path, processes: [launcher, relaunch, host]).isEmpty,
                    "marked subdirectory changed host-dependent helper behavior")
        print("CASE marked-helper-roles")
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

    // A discovered URL can retain a directory symlink when a swap removes
    // its last component. Only the original bundle's workers should match.
    func checkRemovedBundle() throws {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("Apps")
        let alias = root.appendingPathComponent("LinkedApps")
        let target = directory.appendingPathComponent("Demo.app")
        let linkedTarget = alias.appendingPathComponent("Demo.app")
        let direct = root.appendingPathComponent("Direct.app")
        let relative = root.appendingPathComponent("Relative.app")
        let dotted = root.appendingPathComponent("Dotted.app")
        let loop = root.appendingPathComponent("Loop.app")
        let broken = root.appendingPathComponent("Broken.app")
        try fm.createSymbolicLink(atPath: broken.path, withDestinationPath: "Missing/../Apps/Demo.app")
        try fm.createSymbolicLink(atPath: dotted.path, withDestinationPath: "Apps/./Demo.app")
        try fm.createSymbolicLink(at: direct, withDestinationURL: target)
        try fm.createSymbolicLink(atPath: relative.path, withDestinationPath: "Direct.app")
        try fm.createSymbolicLink(atPath: loop.path, withDestinationPath: "Loop.app")
        let other = alias.appendingPathComponent("Demo.app.old.app")
        let image = target.appendingPathComponent(helper)
        let desk = target.appendingPathComponent("Contents/MacOS/DeskPort")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: directory)
        for file in [image, desk] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(atPath: try Observation().path, toPath: file.path)
        }
        try require(linkedTarget.resolvingSymlinksInPath() == target.resolvingSymlinksInPath(),
                    "linked installation directory did not resolve")
        func verify(_ worker: Sample, _ active: Sample) throws {
            for bundle in [target, linkedTarget, direct, relative, dotted, other, loop, broken] {
                let nested = Guard.refusal(bundle, appName: "Demo") { [worker] }
                let app = InstalledApp(name: "Demo", bundleID: "io.github.keithxc.DeskPort",
                                       shortVersion: "0.4.4", buildVersion: nil, path: bundle,
                                       isMASApp: false, sparkleFeedURL: nil)
                let release = RemoteVersion(shortVersion: "0.4.5", version: nil, downloadURL: nil, sourceName: "GitHub")
                let row = UpdateResult(app: app, remote: release, status: .updateAvailable(latest: "0.4.5"))
                let refusal = InstallCoordinator.processRefusal(for: row, route: .vendor) { [active] }
                if bundle == other || bundle == loop || bundle == broken {
                    try require(nested == nil && refusal == nil, "a sibling claimed a saved process")
                } else {
                    try require(nested?.blockers.map(\.pid) == [worker.pid], "lost worker under linked directory")
                    try require((refusal as? AppMustQuitBeforeUpdate)?.appName == "Demo",
                                "lost DeskPort under linked directory")
                }
            }
        }
        try observe(image, argument: "--independent") { worker in
            try observe(desk, argument: "--desk") { main in
                try verify(worker, main)
                try fm.removeItem(at: target)
                try require(!fm.fileExists(atPath: linkedTarget.path) && fm.fileExists(atPath: alias.path),
                            "installation directory did not survive")
                func saved(_ sample: Sample) -> Sample {
                    Sample(pid: sample.pid, parentPID: sample.parentPID, executablePath: nil,
                           launchedPath: sample.executablePath, isRegularApp: false, arguments: sample.arguments)
                }
                try verify(saved(worker), saved(main))
                try fm.removeItem(at: directory)
                try verify(saved(worker), saved(main))
            }
        }
    }

    // Synthetic paths only. The root volume and installed applications are untouched.
    func checkRemovedRoot() throws {
        let missing = URL(fileURLWithPath: "/Absent-" + UUID().uuidString + "/Demo.app")
        let saved = Sample(pid: 918, parentPID: 1, executablePath: nil,
                           launchedPath: missing.path + "/" + helper, isRegularApp: false)
        try require(Guard.refusal(missing, appName: "Demo") { [saved] }?.blockers.map(\.pid) == [918],
                    "filesystem root introduced an extra slash")
        for root in ["/tmp/Dir\u{600}", "/tmp/e\u{301}", "/tmp/e\u{301}\u{600}"] {
            let physical = "/private" + root.precomposedStringWithCanonicalMapping
            let process = Sample(pid: 919, parentPID: 1, executablePath: physical + "/" + helper, isRegularApp: false)
            for bundle in [root, root + "/"] {
                try require(Guard.blockers(bundlePath: bundle, processes: [process]).map(\.pid) == [919],
                            "separator joined the preceding directory name")
            }
        }
    }

    func checkRootSeparator() throws {
        let fm = FileManager.default
        let program = "\u{301}Tools/Worker.app/Contents/MacOS/Worker"
        let file = host.appendingPathComponent(program)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(atPath: try Observation().path, toPath: file.path)
        let plist = host.appendingPathComponent("Contents/Library/LaunchAgents/fixture.plist")
        let spec: [String: Any] = ["BundleProgram": program, "ProgramArguments": ["Worker", "--service"]]
        try PropertyListSerialization.data(fromPropertyList: spec, format: .binary, options: 0).write(to: plist)
        let running = Sample(pid: 903, parentPID: 1, executablePath: file.path,
                             isRegularApp: false, arguments: ["Worker", "--service"])
        let saved = Sample(pid: 903, parentPID: 1, executablePath: nil, launchedPath: file.path,
                           isRegularApp: false, arguments: running.arguments)
        let other = Sample(pid: 904, parentPID: 1, executablePath: file.path,
                           isRegularApp: false, arguments: ["Worker", "--other"])
        let owned = Sample(pid: 905, parentPID: other.pid, executablePath: host.path + "/" + helper,
                           isRegularApp: false)
        let survivor = Sample(pid: 906, parentPID: running.pid, executablePath: host.path + "/" + helper,
                              isRegularApp: false)
        let expectedPath = file.resolvingSymlinksInPath().path
        for active in [true, false] {
            if !active { try fm.removeItem(at: file) }
            for url in [host, linked] {
                let declarations = Guard.launchAgents(inBundle: url.path)
                try require(declarations.map(\.program) == (active ? [expectedPath] : []),
                            "combining mark changed the published program")
                let inputs = [active ? running : saved, other, owned, survivor]
                let blockers = Guard.blockers(bundlePath: host.path, processes: inputs, launchAgents: declarations)
                try require(blockers.map(\.pid) == [904, 906], "wrong ownership at component boundary")
                let refusal = Guard.refusal(url, appName: "Fixture") { inputs }
                try require(refusal?.blockers == blockers, "component mismatch between public APIs")
            }
        }
    }
}
