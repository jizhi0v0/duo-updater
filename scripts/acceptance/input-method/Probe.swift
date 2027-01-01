import Foundation
import DuoUpdaterCore
import DuoKit

// Run the probe in an empty home before Foundation first resolves any
// support directories. Keep the child in the supervisor's process group.
enum Failure: Error { case isolation, launch, failed, cleanup }
let files = FileManager.default
let home = URL(fileURLWithPath: files.currentDirectoryPath).resolvingSymlinksInPath().appending(path: "InputMethodHome")
guard Bundle.main.bundleIdentifier == "com.duoupdater.acceptance.input-method",
      let executable = Bundle.main.executableURL?.path, geteuid() != 0 else { throw Failure.isolation }
if CommandLine.arguments.count == 1 {
    try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let result = Result { () throws -> Int32 in
        var arguments = [executable, "exercise"].map { strdup($0) } + [nil]
        let variables = ["HOME=\(home.path)", "CFFIXED_USER_HOME=\(home.path)",
                         "TMPDIR=\(home.path)/", "DUO_STATE_DIR=\(home.path)"]
        var environment = variables.map { strdup($0) } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        var pid: pid_t = 0
        guard !arguments.dropLast().contains(nil), !environment.dropLast().contains(nil),
              posix_spawn(&pid, executable, nil, nil, &arguments, &environment) == 0 else { throw Failure.launch }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            if errno != EINTR { throw Failure.launch }
        }
        return status
    }
    try files.removeItem(at: home)
    guard !files.fileExists(atPath: home.path) else { throw Failure.cleanup }
    guard try result.get() == 0 else { throw Failure.failed }
} else {
    guard CommandLine.arguments.dropFirst() == ["exercise"], NSHomeDirectory() == home.path,
          DuoStateDirectory.base.path == home.path else { throw Failure.isolation }
    #if BAIDU_EXCHANGE
    try await BaiduLab.runExchange()
    let registered = Process()
    registered.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Registered")
    registered.arguments = [Bundle.main.resourceURL!.path]
    try registered.run()
    registered.waitUntilExit()
    guard registered.terminationReason == .exit, registered.terminationStatus == 0 else { throw Failure.failed }
    print("CASE baidu-official-package")
    #else
    try await BaiduLab.run(cli: BaiduCLI.apply)
    try await BaiduProfileAcceptance.run()
    try await QianwenAcceptance.run()
    #endif
}
