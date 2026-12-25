import AppKit
import Darwin
import DuoUpdaterCore
import SwiftUI

struct NestedFeed: UpdateSource {
    let name = "GitHub"
    static let offer = release("1.1")
    static func release(_ version: String) -> RemoteVersion {
        RemoteVersion(
            shortVersion: version, version: nil,
            downloadURL: URL(string: "https://example.invalid/sample.zip"), sourceName: "GitHub",
            minimumAutoupdateVersion: version == "2.0" ? "2" : nil,
            vendorInstallerKind: .zip, expectedSHA256: String(repeating: "a", count: 64),
            installTrust: .publishedDigestOnly)
    }

    func latestVersion(for app: InstalledApp) async throws -> RemoteVersion? {
        await MainActor.run {
            NestedProbe.checks += 1
            return NestedProbe.release
        }
    }
}

@MainActor
enum NestedProbe {
    static var release = NestedFeed.offer
    static var checks = 0
    static var handoffs: [UpdateResult] = []

    static func stopBeforeDownload(_ result: UpdateResult) -> Bool {
        handoffs.append(result)
        return true
    }
}

private struct NestedRow: View {
    let model: AppListModel
    let surface: NestedSurface

    var body: some View {
        if let result = model.results.first {
            switch surface {
            case .menu:
                AppRow(result: result, model: model, matchedBundleID: nil, onMenuTrackingChange: { _ in })
            case .workbench:
                DetailHeader(result: result, model: model)
            }
        }
    }
}

enum NestedSurface: String, CaseIterable {
    case menu, workbench

    @MainActor
    func exercise(_ model: AppListModel, language: Language, changeOffer: Bool = false) async throws {
        let prefix = changeOffer ? "Changed" : "Sample"
        let app = DuoStateDirectory.base.appendingPathComponent("\(prefix)-\(rawValue).app", isDirectory: true)
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let helper = app.appendingPathComponent("Contents/Helpers/Companion.app/Contents/MacOS/Companion")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: helper)
        // The platform signature on a relocated system binary can cause
        // macOS to kill it at launch. Seal only the temporary helper copy.
        let seal = try await ChildProcess.run(
            "/usr/bin/codesign", ["--force", "--sign", "-", helper.path], onCancel: .terminateChild)
        try require(seal.succeeded, "Could not seal nested helper")
        let info = ["CFBundleIdentifier": "example.nested.\(rawValue)", "CFBundleName": "Sample",
                    "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]
        let bytes = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try bytes.write(to: plist)
        let scanner = AppScanner(toolbox: ToolboxInventory(managedPaths: []),
                                 testflight: TestFlightInventory(macRows: [], accessible: false))
        guard let installed = scanner.scan(bundlesAt: [app]).first else { throw Failure("Missing nested fixture") }
        let offer = UpdateResult(app: installed, remote: NestedFeed.offer,
                                 status: UpdateChecker.evaluate(installed: installed, remote: NestedFeed.offer))
        NestedProbe.release = NestedFeed.offer
        NestedProbe.checks = 0
        NestedProbe.handoffs = []
        model.selectNestedFixture(offer)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: self == .menu ? 420 : 800, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: NestedRow(model: model, surface: self).padding())
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let retry = language == .en ? "Check and Retry" : "检查并重试"
        func action(_ retrying: Bool, enabled: Bool = true, version: String = "1.1") async throws -> ButtonInfo {
            var match: ButtonInfo?
            try await waitFor("Missing or stale nested install action") {
                let buttons = ButtonInfo.current().buttons.filter {
                    $0.label == retry || $0.label == language.update || $0.label == "\(language.update) \(version)"
                }
                guard buttons.count == 1, let button = buttons.first,
                      (button.label == retry) == retrying, button.enabled == enabled else { return false }
                match = button
                return true
            }
            guard let match else { throw Failure("Missing install action") }
            return match
        }
        func settled(after previous: Int) async throws {
            try await waitFor("Click did not finish a fresh check") {
                NestedProbe.checks > previous && model.installing.isEmpty && model.installCancels.isEmpty
            }
        }

        // Spawn in the supervisor's process group. Only the probe closes this child.
        var pid: pid_t = 0
        var argv = [strdup(helper.path), strdup("60"), nil]
        defer { argv.forEach { free($0) } }
        var envp: [UnsafeMutablePointer<CChar>?] = [nil]
        guard argv[0] != nil, argv[1] != nil, posix_spawn(&pid, helper.path, nil, nil, &argv, &envp) == 0 else {
            throw Failure("Could not start nested helper")
        }
        func closeHelper() -> Bool {
            guard pid > 0 else { return false }
            let signalled = kill(pid, SIGTERM) == 0
            var status: Int32 = 0
            var child: pid_t
            repeat { child = waitpid(pid, &status, 0) } while child == -1 && errno == EINTR
            defer { pid = 0 }
            return signalled && child == pid && status == SIGTERM
        }
        defer { if pid > 0 { _ = closeHelper() } }

        // An ordinary click may discover a newer release before refusal.
        if language == .zh { NestedProbe.release = NestedFeed.release("1.2") }
        try await action(false).press()
        try await settled(after: 0)
        _ = try await action(true)
        try require(model.installErrors[offer.id]?.contains("Companion") == true && NestedProbe.handoffs.isEmpty,
                    "Initial refusal did not name the running helper")
        if language == .zh {
            try require(model.results.first?.remote?.shortVersion == "1.2", "Refusal lost the new offer")
        }
        let checks = NestedProbe.checks
        try await model.duringGuidanceRefresh(installed) { _ in
            _ = try await action(true, enabled: false)
        }
        let button = try await action(true)
        try require(NestedProbe.checks == checks, "Refresh retried an installation")
        try button.press()
        try await settled(after: checks)
        _ = try await action(true)
        try require(NestedProbe.handoffs.isEmpty && model.installErrors[offer.id]?.contains("Companion") == true
                    && (try Data(contentsOf: plist)) == bytes, "Still occupied but entered install preparation")
        try require(closeHelper(), "Nested helper exited without user action or was not reaped")

        let before = NestedProbe.checks
        try await Task.sleep(for: .milliseconds(150))
        try require(NestedProbe.checks == before && NestedProbe.handoffs.isEmpty, "Retried on helper exit")
        let next = try await action(true)
        if changeOffer {
            let newer = NestedFeed.release("1.2")
            NestedProbe.release = newer
            if self == .menu {
                // The list still shows 1.1 when the user clicks. Only the feed changed.
                try next.press()
                try await settled(after: before)
                try require(NestedProbe.checks == before + 1 && model.installNotes[offer.id] != nil
                            && model.results.first?.remote?.shortVersion == "1.2",
                            "Did not stop on the changed feed")
                _ = try await action(false, version: "1.2")
            } else {
                // A refresh publishes the new actionable offer before the click.
                let refreshed = UpdateResult(app: installed, remote: newer,
                    status: UpdateChecker.evaluate(installed: installed, remote: newer))
                model.supplyGuidanceResult(refreshed, digest: true)
                _ = try await action(false, version: "1.2")
                try require(model.installErrors[offer.id] == nil && NestedProbe.checks == before,
                            "Refreshed offer kept the previous refusal or retried automatically")
            }
            try require(NestedProbe.handoffs.isEmpty && (try Data(contentsOf: plist)) == bytes,
                        "Changed release reached installation preparation")
            return
        }
        // Replace the bundle at the same path with the same version and ID.
        // No refresh has told the rendered button that the original copy is gone.
        if language == .zh {
            let staleRetry = model.results.first.flatMap { model.nestedInstallRetryAction(for: $0) }
            try require(staleRetry?.enabled == true, "Missing original retry action before replacement")
            let original = app.appendingPathExtension("original")
            try FileManager.default.moveItem(at: app, to: original)
            try FileManager.default.copyItem(at: original, to: app)
            if self == .menu { NestedProbe.release = NestedFeed.release("2.0") }
            try next.press()
            try await settled(after: before)
            try require(NestedProbe.handoffs.isEmpty && model.installNotes[offer.id] != nil
                        && (try Data(contentsOf: plist)) == bytes, "Retried on a replacement copy")
            if self == .menu {
                try await waitFor("Replacement left a stale one-click update") {
                    guard let row = model.results.first, row.remote?.shortVersion == "2.0",
                          model.rowState(for: row) == .updateAvailable(.majorUpgrade) else { return false }
                    return !ButtonInfo.current().buttons.contains { $0.label == language.update || $0.label == retry }
                }
            } else {
                let replacementUpdate = try await action(false, version: "1.2")
                // Start the replacement copy's helper and let an ordinary click
                // register a second retry identity, then verify the retained
                // action from the original copy cannot authorize the replacement.
                var secondPID: pid_t = 0
                var secondArgv = [strdup(helper.path), strdup("60"), nil]
                defer { secondArgv.forEach { free($0) } }
                var secondEnv: [UnsafeMutablePointer<CChar>?] = [nil]
                guard secondArgv[0] != nil, secondArgv[1] != nil,
                      posix_spawn(&secondPID, helper.path, nil, nil, &secondArgv, &secondEnv) == 0 else {
                    throw Failure("Could not start replacement nested helper")
                }
                var secondReaped = false
                func closeSecondHelper() -> Bool {
                    guard secondPID > 0, !secondReaped else { return false }
                    let target = secondPID
                    let signalled = kill(target, SIGTERM) == 0
                    var status: Int32 = 0
                    var child: pid_t
                    repeat { child = waitpid(target, &status, 0) } while child == -1 && errno == EINTR
                    if child == target { secondReaped = true; secondPID = 0 }
                    return signalled && child == target && status == SIGTERM
                }
                defer { if secondPID > 0, !secondReaped { _ = closeSecondHelper() } }
                let beforeSecond = NestedProbe.checks
                try replacementUpdate.press()
                try await settled(after: beforeSecond)
                _ = try await action(true)
                try require(closeSecondHelper(), "Replacement helper exited without user action or was not reaped")
                let afterSecond = NestedProbe.checks
                staleRetry?.perform()
                try await Task.sleep(for: .milliseconds(150))
                try require(NestedProbe.checks == afterSecond && NestedProbe.handoffs.isEmpty,
                            "Retained retry action authorized a replacement copy")
            }
            return
        }
        try next.press()
        try await settled(after: before)
        try require(NestedProbe.handoffs.count == 1, "Expected exactly one handoff after explicit retry")
        let handoff = NestedProbe.handoffs[0]
        try require(handoff.id == offer.id && handoff.app.bundleID == installed.bundleID
                    && handoff.app.shortVersion == "1.0" && handoff.remote?.shortVersion == "1.1",
                    "Retry targeted the wrong copy or version")
        _ = try await action(false)
    }
}
