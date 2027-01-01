import Darwin
import Foundation

/// One administrator request for setup, the production writer and teardown.
/// No fixture is executed. The only writable control is the one-byte reply.
enum BaiduPrivileged {
    private enum Failure: Error { case isolation, signature, handshake, exchange, cleanup }
    private typealias Identity = BaiduBundleExchange.Identity

    static func run() async throws {
        let files = FileManager.default
        guard geteuid() != 0 else { throw Failure.isolation }
        let work = DuoStateDirectory.base.appending(path: "PrivilegedFixtures-" + UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }

        func fixture(_ name: String, _ build: String) async throws -> (URL, String) {
            guard let zip = Bundle.main.url(forResource: name, withExtension: "zip") else { throw Failure.isolation }
            let scratch = work.appending(path: name)
            try files.createDirectory(at: scratch, withIntermediateDirectories: false)
            let app = try await ArchiveExtractor.extractApp(from: zip, workDir: scratch)
            guard app.resolvingSymlinksInPath().path == scratch.resolvingSymlinksInPath().appending(path: "unzipped/" + name + ".app").path,
                  !app.path.contains(where: \.isNewline),
                  SignatureVerifier.infoPlist(of: app)["CFBundleVersion"] as? String == build,
                  let hash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app)
            else { throw Failure.signature }
            return (app, hash)
        }

        let (previous, oldHash) = try await fixture("BaiduOld", "6.0.3.66")
        let (incoming, newHash) = try await fixture("BaiduNew", "6.2.1.9")
        guard oldHash != newHash else { throw Failure.signature }
        let sandbox = URL(fileURLWithPath: "/private/tmp/duo-baidu-" + UUID().uuidString, isDirectory: true)
        let parent = sandbox.appending(path: "Library/Input Methods")
        let writer = BaiduRootShell(directory: parent.appending(path: ".duoupdater-baidu-" + UUID().uuidString),
                                    target: parent.appending(path: "BaiduIM.app"), source: incoming,
                                    currentHash: oldHash, newHash: newHash)
        let command = transaction(sandbox: sandbox, previous: previous, writer: writer)
        let finished = DispatchSemaphore(value: 0)
        let child = Task {
            defer { finished.signal() }
            return try await ChildProcess.run("/usr/bin/osascript", ["-e", command], onCancel: .runToCompletion)
        }
        let expected: [String]
        do {
            expected = try await offCooperativePool {
                while finished.wait(timeout: .now() + 0.1) == .timedOut {
                    guard FileManager.default.fileExists(atPath: writer.directory.appending(path: "ready").path) else { continue }
                    return try approve(sandbox: sandbox, writer: writer)
                }
                throw Failure.handshake
            }
        } catch {
            _ = await child.result
            throw error
        }
        let result = try await child.value
        let report = String(decoding: result.standardOutput, as: UTF8.self)
            .split(whereSeparator: \.isNewline).map(String.init)
        guard result.succeeded, report == expected, !BaiduWriter.attemptedProcessAction else { throw Failure.exchange }
        guard InPlaceSwap.isAbsent(sandbox) else { throw Failure.cleanup }
        print("CASE baidu-privileged-exchange")
    }

    private static func transaction(sandbox: URL, previous: URL, writer: BaiduRootShell) -> String {
        let quote = InPlaceSwap.shellQuote
        // mkdir without -p atomically claims a fresh directory in the root-
        // owned sticky parent. The writer's own stage cleanup runs in a
        // subshell. The outer trap covers the entire disposable installation.
        let shell = #"""
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
        umask 022
        test "$(/usr/bin/id -u)" = 0
        for ancestor in / /private /private/tmp; do
            test ! -L "$ancestor"
            mode=40755
            if test "$ancestor" = /private/tmp; then mode=41777; fi
            test "$(/usr/bin/stat -f '%u:%g:%p' "$ancestor")" = "0:0:$mode"
            acl=$(/usr/bin/find "$ancestor" -prune -acl -print)
            test -z "$acl"
        done
        sandbox=\#(quote(sandbox.path))
        /bin/mkdir -m 700 "$sandbox"
        trap '/bin/rm -r "$sandbox"' EXIT
        test "$(/usr/bin/stat -f '%u:%g:%p' "$sandbox")" = 0:0:40700
        /bin/mkdir "$sandbox/Library" "$sandbox/Library/Input Methods"
        previous=\#(quote(previous.path))
        initial="$sandbox/Library/Input Methods/BaiduIM.app"
        test ! -L "$previous"
        test ! -L "$previous/Contents"
        /bin/cp -RPX "$previous" "$initial"
        oldApp=$(/usr/bin/stat -f '%d:%i' "$initial")
        oldContents=$(/usr/bin/stat -f '%d:%i' "$initial/Contents")
        (
        \#(writer.shell)
        verified "$T" \#(quote(writer.newHash))
        verified "$D/BaiduIM.app" \#(quote(writer.currentHash))
        /usr/bin/stat -f 'installed %d:%i' "$T" "$T/Contents"
        /usr/bin/stat -f 'displaced %d:%i' "$D/BaiduIM.app" "$D/BaiduIM.app/Contents"
        )
        """#
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    // A competing entry in /private/tmp cannot supply a reply path. Check
    // every ancestor before opening the user-owned file, then check its fd.
    private static func approve(sandbox: URL, writer: BaiduRootShell) throws -> [String] {
        for path in [sandbox, sandbox.appending(path: "Library"), writer.target.deletingLastPathComponent(),
                     writer.directory, writer.directory.appending(path: "ready")] {
            var info = stat()
            guard lstat(path.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_uid == 0, info.st_gid == 0, info.st_mode & 0o022 == 0 else { throw Failure.isolation }
        }
        let fd = open(writer.directory.appending(path: "reply").path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.handshake }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1, info.st_size == 0 else { throw Failure.isolation }
        func inspect(_ app: URL, hash: String) throws -> [String] {
            try BaiduWriter.verifyTree(app, owner: 0, group: 0)
            guard try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: app) == hash else { throw Failure.signature }
            return try [app, app.appending(path: "Contents")].map {
                guard let identity = try Identity.read($0) else { throw Failure.isolation }
                return "\(identity.device):\(identity.inode)"
            }
        }
        do {
            let old = try inspect(writer.target, hash: writer.currentHash)
            let incoming = try inspect(writer.directory.appending(path: "BaiduIM.app"), hash: writer.newHash)
            guard Set(old + incoming).count == 4, ftruncate(fd, 1) == 0 else { throw Failure.handshake }
            return incoming.map { "installed " + $0 } + old.map { "displaced " + $0 }
        } catch {
            _ = ftruncate(fd, 2)
            throw error
        }
    }
}
