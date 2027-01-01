import Darwin
import Foundation

/// launchd runs Contents/baiduService as root. The live app must never
/// contain a user-owned file, even briefly. Only a validated root-owned
/// private copy can be exchanged. Swap the two bundles at the registered
/// path, since App Management can deny a privileged write inside the app.
struct BaiduBundleExchange: Sendable {
    typealias Identity = InputMethodDataBackup.PreparedRestore.Identity

    private static let developer = #"anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "738UU3Y57V""#
    static let requirement = developer + #" and identifier "com.baidu.inputmethod.BaiduIM""#
    static func handles(_ target: URL) -> Bool {
        target.lastPathComponent.caseInsensitiveCompare("BaiduIM.app") == .orderedSame
            && InPlaceSwap.usesContentsRotation(target: target)
    }

    let source: URL
    let target: URL
    let currentHash: String
    let newHash: String
    let outer: Identity
    let contents: Identity
    private let name = ".duoupdater-baidu-" + UUID().uuidString
    private var directory: URL { target.deletingLastPathComponent().appendingPathComponent(name) }
    var staged: URL { directory.appendingPathComponent("BaiduIM.app") }
    private var live: URL { target.appendingPathComponent("Contents") }
    private var replacement: URL { staged.appendingPathComponent("Contents") }

    static func prepare(source: URL, target: URL, pin: String,
                        restore: InputMethodDataBackup.PreparedRestore?) throws -> Self {
        let method = InputMethodHandoff.Method.baidu
        let id = com_baidu_inputmethod_BaiduIM.bundleID
        func build(_ app: URL) throws -> String? {
            let info = SignatureVerifier.infoPlist(of: app)
            guard info["CFBundleIdentifier"] as? String == id,
                  info["CFBundleExecutable"] as? String == method.rawValue,
                  method.validRelease(info),
                  try SignatureVerifier.teamIdentifier(at: app) == method.team else { return nil }
            return method.build(info)
        }
        guard InputMethodHandoff.isSystemCopy(target, method: method),
              source.isFileURL, source.pathExtension == "app",
              source.resolvingSymlinksInPath().path != target.path,
              try Identity.read(source) != nil, try Identity.read(source.appendingPathComponent("Contents")) != nil,
              let outer = try Identity.read(target), let contents = try Identity.read(target.appendingPathComponent("Contents")),
              let current = try build(target), let next = try build(source),
              restore.map({ $0.method == method && $0.bundleID == id }) ?? method.advances(from: current, to: next),
              let currentHash = try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: target),
              try SignatureVerifier.verifyCodeSignatureCapturingCdhash(appAt: source) == pin else {
            throw InPlaceSwap.SwapError.invalidTarget("The installed Baidu input method or the replacement changed.")
        }
        return Self(source: source, target: target, currentHash: currentHash, newHash: pin,
                    outer: outer, contents: contents)
    }

    // cp without -p creates files owned by root. -P keeps framework links
    // physical, -X omits ACLs and extended attributes. Check the result, never
    // chmod/chown a path supplied by the download. No unverified tree is
    // searchable by the caller. Only relative links within Frameworks are used.
    var shell: String {
        let quote = InPlaceSwap.shellQuote
        return #"""
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
        umask 022
        D=\#(quote(directory.path))
        T=\#(quote(target.path))
        S=\#(quote(source.path))
        protected() {
            test ! -L "$1"
            test "$(/usr/bin/stat -f '%u:%g:%p' "$1")" = '0:0:40755'
            acl=$(/usr/bin/find "$1" -prune -acl -print)
            test -z "$acl"
        }
        verified() {
            protected "$1"
            protected "$1/Contents"
            test "$(/bin/ls -A "$1")" = Contents
            invalid=$(/usr/bin/find "$1" \( ! -user 0 -o ! -group 0 -o -acl -o \
                \( ! -type l -a -perm +6022 \) -o \( -type f -a -links +1 \) -o \
                \( ! -type d -a ! -type f -a ! -type l \) \) -print -quit)
            test -z "$invalid"
            /usr/bin/find "$1" -type l -exec /bin/sh -ec '
                base=$1
                shift
                for file do
                    case "$file" in "$base/Contents/Frameworks/"*) ;; *) exit 1 ;; esac
                    link=$(/usr/bin/readlink "$file")
                    case "/$link/" in //*|*/../*) exit 1 ;; esac
                done' sh "$1" {} +
            test -f "$1/Contents/baiduService"
            test -x "$1/Contents/baiduService"
            /usr/bin/codesign --verify --deep --strict --all-architectures -R \#(quote("=" + Self.developer)) "$1/Contents/baiduService"
            /usr/bin/codesign --verify --deep --strict --all-architectures -R \#(quote("=" + Self.requirement)) "$1"
            hash=$(/usr/bin/codesign -d --verbose=3 "$1" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p')
            test "$hash" = "$2"
        }
        protected /Library
        protected '/Library/Input Methods'
        /bin/mkdir -m 700 "$D"
        trap '/bin/rm -r "$D"' EXIT
        test ! -L "$S"
        test ! -L "$S/Contents"
        /bin/cp -RPX "$S" "$D/BaiduIM.app"
        verified "$D/BaiduIM.app" \#(quote(newHash))
        verified "$T" \#(quote(currentHash))
        /bin/chmod 711 "$D"
        \#(exchangeShell)
        """#
    }

    // The system mv has no RENAME_SWAP. Bind the Darwin primitive directly
    // from system JavaScript for Automation. Hold both bundle locks through
    // the exchange so launch recovery sees a busy writer at the registered
    // path on either side of the syscall, even if the caller has exited.
    // A one-byte reply authorizes the exchange, any other nonempty reply
    // aborts. No path, command, or identity comes from the reply.
    var exchangeShell: String {
        let quote = InPlaceSwap.shellQuote
        return #"""
        set -eu
        D=\#(quote(directory.path))
        umask 077
        : > "$D/reply"
        /usr/sbin/chown \#(geteuid()) "$D/reply"
        /usr/bin/osascript -l JavaScript -e '
        function run(args) {
            ObjC.bindFunction("mkdir", ["int", ["char *", "unsigned short"]])
            ObjC.bindFunction("open", ["int", ["char *", "int"]])
            ObjC.bindFunction("flock", ["int", ["int", "int"]])
            ObjC.bindFunction("__error", ["int *", []])
            ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]])
            const fs = $.NSFileManager.defaultManager
            const dir = args[0], app = args[1], live = app + "/Contents"
            const staged = dir + "/BaiduIM.app"
            const openDirectory = path => $.open(path, \#(O_RDONLY | O_DIRECTORY | O_NOFOLLOW))
            for (const lock of [openDirectory(app), openDirectory(staged), $.open(dir + "/reply", 0)]) {
                if (lock < 0 || $.flock(lock, \#(LOCK_EX | LOCK_NB)) !== 0) throw Error("Could not lock the exchange")
            }
            const identity = path => {
                const a = fs.attributesOfItemAtPathError(path, null)
                return ["NSFileSystemNumber", "NSFileSystemFileNumber", "NSFileType"]
                    .map(k => ObjC.unwrap(a.objectForKey(k).description)).join(":")
            }
            const incoming = identity(staged), incomingContents = identity(staged + "/Contents")
            if ($.mkdir(dir + "/ready", 448) !== 0) throw Error("Could not prepare the exchange")
            for (let i = 0; i < 600; ++i) {
                const reply = fs.attributesOfItemAtPathError(dir + "/reply", null)
                const count = ObjC.unwrap(reply.objectForKey("NSFileSize"))
                if (count === 0) { $.NSThread.sleepForTimeInterval(0.1); continue }
                if (count !== 1) throw Error("Exchange cancelled")
                if (identity(app) !== "\#(outer.device):\#(outer.inode):NSFileTypeDirectory" ||
                    identity(live) !== "\#(contents.device):\#(contents.inode):NSFileTypeDirectory" ||
                    identity(staged) !== incoming || identity(staged + "/Contents") !== incomingContents ||
                    Number(fs.contentsOfDirectoryAtPathError(app, null).count) !== 1)
                    throw Error("The installed input method changed")
                if ($.renamex_np(staged, app, \#(RENAME_SWAP)) !== 0) {
                    if ($.__error()[0] === \#(EPERM)) throw Error("BaiduIM-RENAME_SWAP-EPERM")
                    throw Error("Could not exchange the input method")
                }
                return
            }
            throw Error("Input method exchange timed out")
        }' "$D" \#(quote(target.path))
        """#
    }

    func apply(restore: InputMethodDataBackup.PreparedRestore?,
               check: @escaping @Sendable () throws -> Void,
               run: @escaping @Sendable (String) async throws -> ChildProcess.Outcome
    ) async throws -> InPlaceSwap.SwapOutcome {
        let finished = DispatchSemaphore(value: 0)
        let child = Task {
            defer { finished.signal() }
            return try await run(shell)
        }
        let landed: Bool
        do {
            landed = try await offCooperativePool {
                let ready = directory.appendingPathComponent("ready")
                while finished.wait(timeout: .now() + 0.1) == .timedOut {
                    guard FileManager.default.fileExists(atPath: ready.path) else { continue }
                    return try respond(restore: restore, check: check)
                }
                return false
            }
        } catch {
            let outcome = try? await child.value
            if error is InPlaceSwap.SwapError, let outcome,
               String(decoding: outcome.standardError, as: UTF8.self).contains("BaiduIM-RENAME_SWAP-EPERM") {
                throw AppManagementRequiredError(targetPath: target.path)
            }
            throw error
        }
        let outcome = try? await child.value
        if landed {
            return outcome?.succeeded == true ? .replaced : .replacedButCleanupFailed("Baidu input method cleanup did not finish.")
        }
        let message = outcome.map { String(decoding: $0.standardError, as: UTF8.self) } ?? ""
        if InPlaceSwap.isAuthorizationDeclined(message) { throw AuthorizationDeclinedError(targetPath: target.path) }
        throw InPlaceSwap.SwapError.notReplaceable("Could not verify or exchange the Baidu input method.")
    }

    private func respond(restore: InputMethodDataBackup.PreparedRestore?, check: () throws -> Void) throws -> Bool {
        let interrupted = InPlaceSwap.SwapError.notReplaceable("The Baidu input method exchange was interrupted.")
        let fd = open(directory.appendingPathComponent("reply").path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw interrupted }
        defer { close(fd) }
        do {
            guard let incoming = try Identity.read(staged), let expected = try Identity.read(replacement),
                  try Identity.read(live) == contents, try Identity.read(target) == outer
            else { throw InPlaceSwap.SwapError.invalidTarget("The installed input method changed.") }
            try check()
            func commit() throws -> Bool {
                guard ftruncate(fd, 1) == 0 else { throw interrupted }
                // Wait for the privileged writer itself, even if the outer
                // osascript died. The bundle and the Contents recorded in
                // the data journal must both land at the registered path.
                while flock(fd, LOCK_EX) != 0 {
                    if errno != EINTR { throw interrupted }
                }
                guard try Identity.read(target) == incoming, try Identity.read(live) == expected else {
                    throw InPlaceSwap.SwapError.notReplaceable("The Baidu input method was not exchanged.")
                }
                return true
            }
            if let restore {
                return try restore.exchange(over: target, stagedContents: replacement, check: check, finish: commit)
            }
            return try commit()
        } catch {
            _ = ftruncate(fd, 2)
            throw error
        }
    }
}
