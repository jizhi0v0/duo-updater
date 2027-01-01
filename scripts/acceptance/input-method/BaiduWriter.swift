import Darwin
import Foundation
import Synchronization

// Run InPlaceSwap's actual authenticated command as the non-root supervisor.
// The exported writer maps uid/gid, parent paths and the fixture signer only.
// This observes the protected-tree checks, not a real administrator prompt.
enum BaiduWriter {
    enum Fault: Sendable { case none, cancel, badStage, badService, writable }
    private enum Failure: Error { case isolation, signature, permissions, action, exchange, injection }
    private typealias Identity = BaiduBundleExchange.Identity

    private struct Copy: Sendable, Equatable {
        let outer: Identity
        let contents: Identity
        let hash: String

        init() throws {
            let app = BaiduLab.target
            guard let outer = try Identity.read(app), let live = try Identity.read(app.appending(path: "Contents")),
                  let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app),
                  let signer = try SignatureVerifier.teamIdentifier(at: Bundle.main.bundleURL),
                  try SignatureVerifier.teamIdentifier(at: app) == signer,
                  try SignatureVerifier.teamIdentifier(at: app.appending(path: "Contents/baiduService")) == signer
            else { throw Failure.signature }
            self.outer = outer
            contents = live
            self.hash = hash
        }
    }

    private struct State: Sendable {
        let fault: Fault
        var attempts = 0
        var action = false
        var before: Copy?
        var stagedOuter: String?
        var staged: String?
        var succeeded = false
        var observedRefusal = false
    }

    private static let state = Mutex(State(fault: .none))
    static var attempts: Int { state.withLock { $0.attempts } }
    static var attemptedProcessAction: Bool { state.withLock { $0.action } }
    static var staging: Bool {
        let parent = BaiduLab.target.deletingLastPathComponent()
        let entries = try? FileManager.default.contentsOfDirectory(atPath: parent.path)
        return entries?.contains {
            $0.hasPrefix(".duoupdater-baidu-") && FileManager.default.fileExists(atPath: parent.appending(path: $0 + "/ready").path)
        } == true
    }

    static func reset(_ fault: Fault = .none) { state.withLock { $0 = State(fault: fault) } }
    static func processAction() { state.withLock { $0.action = true } }

    // At the child-process boundary, count attempts before they can escape
    // the fixture, even when the caller swallows a failed launch.
    static func observe(_ executable: String, _ arguments: [String]) throws {
        guard BaiduLab.active else { return }
        let command = URL(fileURLWithPath: executable).lastPathComponent.lowercased()
        let args = arguments.joined(separator: " ").lowercased()
        if ["launchctl", "open", "baiduiminstaller", "baiduservice", "baiduim", "enableinput"].contains(command)
            || args.contains("baiduim://") || args.contains("baiduinput_mac_1000e.pkg")
            || args.contains("launchctl") || args.contains("baiduiminstaller.app/contents/macos/baiduiminstaller") {
            processAction()
            throw Failure.action
        }
    }

    static func run(_ shell: String) async throws -> ChildProcess.Outcome {
        // Count entry even when inspecting the installed signer throws.
        state.withLock { $0.attempts += 1 }
        let target = BaiduLab.target
        let before = try Copy()
        let fault = state.withLock { current in
            current.before = before
            return current.fault
        }
        guard geteuid() != 0, target.path.hasPrefix(DuoStateDirectory.base.path + "/"),
              target.resolvingSymlinksInPath().path == target.path,
              shell.contains("T=" + InPlaceSwap.shellQuote(target.path) + "\n"),
              attempts == 1 else { throw Failure.isolation }
        if fault == .cancel {
            return try await ChildProcess.run("/bin/sh", ["-c", "echo 'User cancelled (-128)' >&2; exit 1"],
                                              onCancel: .runToCompletion)
        }

        // Disturb the private copy *after* it is made. Never replace the
        // preflight, the copy operation or any of the production checks.
        let injection: String
        switch fault {
        case .badStage:
            injection = #"printf '\n' >> "$D/BaiduIM.app/Contents/Info.plist""#
        case .badService:
            // A valid Apple signature, but not the expected developer.
            injection = #"""
            /bin/cp -X /usr/bin/true "$D/BaiduIM.app/Contents/baiduService"
            /usr/bin/codesign --verify --strict "$D/BaiduIM.app/Contents/baiduService"
            """#
        case .writable:
            injection = #"/bin/chmod 777 "$D/BaiduIM.app/Contents/baiduService""#
        default: injection = ""
        }
        let copied = #"/bin/cp -RPX "$S" "$D/BaiduIM.app""#
        guard shell.components(separatedBy: copied).count == 2 else { throw Failure.injection }
        let command = shell.replacingOccurrences(of: copied, with: """
            \(copied)
            \(injection)
            /usr/bin/stat -f 'OUTER %d:%i' "$D/BaiduIM.app"
            /usr/bin/stat -f 'STAGED %d:%i' "$D/BaiduIM.app/Contents"
            """)
        // Do not echo the JXA source into stderr. It contains the literal
        // EPERM marker used to distinguish a real App Management denial.
        let traced = command.replacingOccurrences(of: "/usr/bin/osascript -l JavaScript", with: "set +x\n/usr/bin/osascript -l JavaScript")
        let outcome = try await ChildProcess.run("/bin/sh", ["-xc", traced], onCancel: .runToCompletion)
        let output = String(decoding: outcome.standardOutput, as: UTF8.self)
        let trace = String(decoding: outcome.standardError, as: UTF8.self)
        let outer = output.split(separator: "\n").first { $0.hasPrefix("OUTER ") }?.dropFirst(6)
        let id = output.split(separator: "\n").first { $0.hasPrefix("STAGED ") }?.dropFirst(7)
        guard let outer, !outer.isEmpty, let id, !id.isEmpty else { throw Failure.injection }
        let refused: Bool
        switch fault {
        case .badService:
            refused = trace.contains("code failed to satisfy specified code requirement")
        case .badStage:
            refused = trace.contains("invalid Info.plist") || trace.contains("invalid signature")
                || trace.contains("a sealed resource is missing or invalid")
        case .writable:
            refused = trace.contains("invalid=") && trace.contains("Contents/baiduService")
                && !trace.contains("codesign --verify")
        case .none:
            refused = trace.contains("Exchange cancelled (-2700)")
        case .cancel: refused = false
        }
        state.withLock {
            $0.stagedOuter = String(outer)
            $0.staged = String(id)
            $0.succeeded = outcome.succeeded
            $0.observedRefusal = refused && !outcome.succeeded
        }
        return outcome
    }

    static func verify(applied: Bool) throws {
        let observed = state.withLock { $0 }
        guard !observed.action else { throw Failure.action }
        let live = try Copy()
        guard observed.attempts == 1, let before = observed.before,
              (before.outer != live.outer) == applied, observed.succeeded == applied,
              !staging else { throw Failure.exchange }
        if applied {
            guard observed.fault == .none, before.hash != live.hash, before.contents != live.contents,
                  observed.stagedOuter == "\(live.outer.device):\(live.outer.inode)",
                  observed.staged == "\(live.contents.device):\(live.contents.inode)" else { throw Failure.exchange }
        } else {
            guard before == live, observed.fault == .cancel || observed.observedRefusal else { throw Failure.injection }
        }
        // A read-only native control makes the distinction explicit. The
        // system binary has 0:0 ownership, the isolated tree never does.
        try verifyTree(URL(fileURLWithPath: "/usr/bin/true"), owner: 0, group: 0)
        try verifyTree(BaiduLab.target, owner: geteuid(), group: getegid())
        do {
            try verifyTree(BaiduLab.target, owner: 0, group: 0)
            throw Failure.isolation
        } catch Failure.permissions {}
    }

    // Inspect every live inode independently after cleanup. These inert
    // fixtures contain no framework links or other special files.
    static func verifyTree(_ item: URL, owner: uid_t, group: gid_t) throws {
        var metadata = stat()
        guard lstat(item.path, &metadata) == 0, metadata.st_uid == owner, metadata.st_gid == group,
              metadata.st_mode & 0o6022 == 0 else { throw Failure.permissions }
        if metadata.st_mode & S_IFMT == S_IFDIR {
            for child in try FileManager.default.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                try verifyTree(child, owner: owner, group: group)
            }
        } else {
            guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_nlink == 1 else { throw Failure.permissions }
        }
    }
}
