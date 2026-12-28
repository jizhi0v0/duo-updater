import Foundation
import DuoUpdaterCore
import Sparkle

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

func diagnostic(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func observe(_ name: String) {
    FileHandle.standardOutput.write(Data("CASE \(name)\n".utf8))
}

// Include every production warning, even when several gates for the same
// app describe different offers. No parallel list of English reasons.
func warnings() throws -> Set<String> {
    let gates = OneClickGateRegistry.gates
    let installed = gates.filter { if case .installedVersion = $0.requirement { true } else { false } }
    let manual = gates.filter { if case .manualOnly = $0.requirement { true } else { false } }
    let native = gates.filter { if case .migratedMajor = $0.requirement { true } else { false } }
    try require(!installed.isEmpty && !native.isEmpty, "Missing a class of migration warnings")
    let unnamed = try RamboxOffers().reason
    return Set((installed + native + manual).map(\.reason)).union([unnamed])
}

// A catalog entry alone is insufficient. Ask the same formatter the app uses
// for stored English notes in a process whose active language is this locale.
private func checkCatalog(_ language: String) throws {
    guard let resources = Bundle.main.resourceURL else { throw Failure("No app resources") }
    let file = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
    let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
    guard let translations = values as? [String: String] else {
        throw Failure("Cannot read \(language) strings")
    }
    let reasons = try warnings()
    var missing: [String] = []
    var distinct = Set<String>()
    for key in reasons.sorted() {
        let text = AutomaticUpdateReasonText.display(key)
        // Preserve identifiers a user needs to choose the right channel,
        // version or download. A generic translated warning cannot replace them.
        let terms = key.matches(of: #/v?[0-9]+(?:\.[0-9]+)*|[a-z]+\.(?:ai|com|io|org)(?:/download)?|Developer ID|Mac App Store|Keep Awake|Next Alpha|Classic|DuoUpdater/#)
        let expected = language == "en" ? key : translations[key]
        guard expected == text, AutomaticUpdateReasonText.isKnown(key),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              language != "ja" || !key.hasPrefix("MuseScore 4 ") || text.contains("上書きせず"),
              (language == "en") == (text == key), distinct.insert(text).inserted,
              terms.allSatisfy({ text.contains(String($0.output)) }) else {
            missing.append(key)
            continue
        }
    }
    diagnostic("\(language) checked \(reasons.count) warnings, \(missing.count) failed")
    try require(missing.isEmpty, "\(language) missing or incorrect guidance: \(missing.joined(separator: " | "))")
}

private func checkFallback() throws {
    // The first choice is a private-use language with no resources. Explicitly
    // select English next, independent of the user's preferred languages.
    try require(UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first == "qaa"
                && !Bundle.main.localizations.contains("qaa"), "Missing unsupported-language fixture")
    for reason in try warnings() {
        try require(AutomaticUpdateReasonText.display(reason) == reason, "English guidance changed: \(reason)")
    }
}

private func checkSparkleVersion() throws {
    guard let url = Bundle.main.url(forResource: "AppPins", withExtension: "json"),
          let lock = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          let pins = lock["pins"] as? [[String: Any]],
          let state = pins.first(where: { $0["identity"] as? String == "sparkle" })?["state"] as? [String: String],
          let expected = state["version"] else {
        throw Failure("Missing Sparkle version in App pins")
    }
    let framework = Bundle(for: SPUStandardUpdaterController.self)
    let actual = framework.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    try require(actual == expected, "Expected Sparkle \(expected), loaded \(actual ?? "unknown")")
}

private func checkBinaryDelta() throws {
    guard let tool = Bundle.main.url(forAuxiliaryExecutable: "BinaryDelta") else {
        throw Failure("Missing bundled BinaryDelta")
    }
    let files = FileManager.default
    let root = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("DeltaFixture")
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    let result = Result { () throws -> Void in
        func run(_ operation: String, _ output: String, _ patch: String) throws -> Int32 {
            let args = [tool.path, operation, "old", output, patch].enumerated().map { index, value in
                index < 2 ? value : root.appendingPathComponent(value).path
            }
            var argv = args.map { strdup($0) } + [nil]
            var envp = [strdup("TMPDIR=\(root.path)/"), nil]
            defer { (argv + envp).forEach { free($0) } }
            var pid: pid_t = 0
            guard !argv.dropLast().contains(nil), envp[0] != nil,
                  posix_spawn(&pid, tool.path, nil, nil, &argv, &envp) == 0 else {
                throw Failure("Could not start BinaryDelta")
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 {
                if errno != EINTR { throw Failure("Could not wait for BinaryDelta") }
            }
            try require(status & 0xff == 0, "BinaryDelta terminated abnormally")
            return status >> 8
        }
        let old = root.appendingPathComponent("old")
        let new = root.appendingPathComponent("new")
        let original = root.appendingPathComponent("original")
        try files.createDirectory(at: old, withIntermediateDirectories: false)
        try Data("before".utf8).write(to: old.appendingPathComponent("item"))
        try files.copyItem(at: old, to: original)
        try files.createDirectory(at: new, withIntermediateDirectories: false)
        try Data("after".utf8).write(to: new.appendingPathComponent("item"))
        try Data("extra".utf8).write(to: new.appendingPathComponent("added"))
        try require(try run("create", "new", "patch") == 0, "Delta creation failed")
        try require(try run("apply", "rebuilt", "patch") == 0, "Delta application failed")
        try require(files.contentsEqual(atPath: new.path, andPath: root.appendingPathComponent("rebuilt").path),
                    "Incorrect rebuilt directory")
        let patch = try Data(contentsOf: root.appendingPathComponent("patch"))
        try patch.prefix(8).write(to: root.appendingPathComponent("truncated"))
        try require(try run("apply", "rejected", "truncated") != 0, "Accepted truncated delta")
        try require(files.contentsEqual(atPath: old.path, andPath: original.path), "Delta changed the source")
    }
    try files.removeItem(at: root)
    try result.get()
}

@main @MainActor
private enum Acceptance {
    static func main() {
        do {
            guard Bundle.main.bundleIdentifier == "com.duoupdater.acceptance.manual-guidance" else {
                throw Failure("Unexpected application bundle")
            }
            if CommandLine.arguments.count > 1 {
                try runChild()
                return
            }
            try checkSparkleVersion()
            observe("sparkle-version-linked")
            try checkBinaryDelta()
            observe("sparkle-delta-roundtrip")
            for (id, reason) in [
                ("sparkle.app", "The official Sparkle installer checked for this integration was unsigned."),
                ("www.itdp.cn", "The official Notepad-- app failed signature verification."),
                ("com.auto-plugin.milkup", "The official milkup app failed signature verification.")
            ] {
                let page = URL(string: "https://github.com/example/app/releases")!
                let app = InstalledApp(name: id, bundleID: id, shortVersion: "1.0", buildVersion: nil,
                                       path: URL(fileURLWithPath: "/Applications/Fixture.app"),
                                       isMASApp: false, sparkleFeedURL: nil)
                let remote = RemoteVersion(shortVersion: "2.0", version: nil, downloadURL: page,
                                           pageURL: page, sourceName: "GitHub", requiresManualInstaller: true)
                let result = UpdateResult(app: app, remote: remote, status: .updateAvailable(latest: "2.0"))
                try require(detectionOnlyHelp(.openPage(page), result: result) == reason, id)
            }
            observe("desktop-package-help")
            let resources = Set(Bundle.main.localizations).subtracting(["Base"])
            let supported = ["en", "de", "es", "fr", "it", "ja", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]
            try require(resources.isSuperset(of: supported), "Missing a supported language")
            var localized = true
            for language in resources.sorted() {
                if try !launch("catalog", language: language) { localized = false }
            }
            if localized { observe("manual-guidance-catalog") }

            var failed = !localized
            if let url = Bundle.main.url(forResource: "GalleryProduct", withExtension: "txt"),
               try String(contentsOf: url, encoding: .utf8).contains("Mach-O 64-bit executable arm64") {
                observe("row-gallery-linked")
            } else {
                diagnostic("FAIL row-gallery-linked: no linked arm64 gallery")
                failed = true
            }
            if try launch("fallback", language: "en") {
                observe("manual-guidance-fallback")
            } else {
                failed = true
            }
            for language in Language.allCases {
                if try !launch("store", language: language.identifier) { failed = true }
                if try !launch("rows", language: language.identifier) { failed = true }
            }
            if failed { exit(1) }
        } catch {
            let detail = (error as? Failure)?.description ?? "Probe I/O failed (code \((error as NSError).code))"
            diagnostic("FAIL manual guidance: \(detail)")
            exit(1)
        }
    }

    // The supervisor owns the unpacked working directory on each machine.
    // It can also clean up this home after a timeout. Reusing its exact name
    // deliberately makes a leftover from one language block the next one.
    private static var home: String { FileManager.default.currentDirectoryPath + "/GuidanceHome" }

    private static func launch(_ mode: String, language: String) throws -> Bool {
        guard let executable = Bundle.main.executableURL?.path else { throw Failure("No executable") }
        let files = FileManager.default
        let directory = home
        try files.createDirectory(atPath: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        let result = Result { () throws -> Bool in
            try files.createDirectory(atPath: directory + "/State", withIntermediateDirectories: false)
            if mode == "rows", language == Language.en.identifier {
                // DBX rollback checks the resolved Application Support path before writing its fixture.
                try files.createDirectory(atPath: directory + "/Library/Application Support",
                                          withIntermediateDirectories: true)
            }
            let preferences = mode == "fallback" ? "(qaa,en)" : "(\"\(language)\")"
            // Changing only SwiftUI's environment locale leaves Foundation's
            // localized strings in the language selected at launch.
            let arguments = [executable, mode, language, "-AppleLanguages", preferences,
                             "-AppleLocale", language.replacingOccurrences(of: "-", with: "_"),
                             "-ApplePersistenceIgnoreState", "YES"]
            let environment = ["HOME=\(directory)", "CFFIXED_USER_HOME=\(directory)",
                               "TMPDIR=\(directory)/", "DUO_STATE_DIR=\(directory)/State"]
            var argv = arguments.map { strdup($0) } + [nil]
            var envp = environment.map { strdup($0) } + [nil]
            defer { (argv + envp).forEach { free($0) } }
            guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else {
                throw Failure("Could not prepare \(language) process")
            }
            // Inherit the supervisor's process group for cancellation.
            var pid: pid_t = 0
            guard posix_spawn(&pid, executable, nil, nil, &argv, &envp) == 0 else {
                throw Failure("Could not launch \(language) process")
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 {
                if errno != EINTR { throw Failure("Could not wait for \(language) process") }
            }
            return status == 0
        }
        try files.removeItem(atPath: directory)
        try require(!files.fileExists(atPath: directory), "Fixture cleanup failed")
        return try result.get()
    }

    private static func runChild() throws {
        let arguments = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        guard arguments.count >= 3, environment["HOME"] == home, environment["CFFIXED_USER_HOME"] == home,
              environment["DUO_STATE_DIR"] == home + "/State", DuoStateDirectory.base.path == home + "/State",
              Bundle.main.preferredLocalizations.first == arguments[2] else {
            throw Failure("Expected isolated data and the requested language")
        }
        let unknown = "Unrecognized note for Keep Awake (example 2.0)"
        let quoted = try "Another updater: \(RamboxOffers().reason)."
        for note in [unknown, quoted] {
            try require(AutomaticUpdateReasonText.display(note) == note
                        && !AutomaticUpdateReasonText.isKnown(note), "Unknown note changed")
        }
        switch arguments[1] {
        case "catalog": try checkCatalog(arguments[2])
        case "fallback": try checkFallback()
        case "rows", "store":
            guard let language = Language.allCases.first(where: { $0.identifier == arguments[2] }) else {
                throw Failure("Unexpected language for the controls")
            }
            checkRows(language, store: arguments[1] == "store")
        default: throw Failure("Unexpected check")
        }
    }
}
