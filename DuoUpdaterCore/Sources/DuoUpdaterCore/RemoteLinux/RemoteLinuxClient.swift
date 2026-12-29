import CryptoKit
import Foundation

public enum RemoteLinuxError: LocalizedError {
    case invalidDestination
    case invalidExecutablePath
    case invalidManifest
    case invalidFingerprintIndex
    case observationFailed(LinuxScanCoverage)
    case unsupportedABI
    case syncRequired(LinuxCLISyncRequest)
    case syncVerificationFailed
    case syncTargetChanged
    case removalTargetChanged
    case hostKey
    case authentication
    case remotePermission
    case commandFailed(stage: String, status: Int32)
    case timedOut(stage: String)
    case incompatibleHandshake
    case unavailableSource
    case unsupportedSchema(LinuxPackageOperation, required: Int, offered: [Int])
    case invalidResponse
    case outputLimit
    case invalidArchive

    public var errorDescription: String? {
        switch self {
        case .invalidDestination: String(localized: "Enter an SSH alias or a destination such as user@host.")
        case .invalidExecutablePath: String(localized: "Enter the absolute path to the Linux CLI.")
        case .invalidManifest: String(localized: "The Linux CLI manifest is invalid.")
        case .invalidFingerprintIndex: String(localized: "Fingerprint index unavailable")
        case .observationFailed(let coverage): coverage.explanation
        case .unsupportedABI: String(localized: "This client has no Linux CLI for the device’s user-space ABI.")
        case .syncRequired(let request):
            request.damaged ? String(localized: "The remote Linux CLI failed verification.")
                    : String(localized: "The Linux CLI is missing from this device.")
        case .syncVerificationFailed: String(localized: "The synchronized Linux CLI could not be verified or executed.")
        case .removalTargetChanged: String(localized: "Could not confirm the host and CLI. Test the connection again before removing it.")
        case .syncTargetChanged: String(localized: "The SSH device or selected build changed. Refresh before confirming sync again.")
        case .hostKey: String(localized: "SSH could not verify the host key. Verify the device in Terminal before retrying.")
        case .authentication: String(localized: "SSH authentication failed. Check the SSH account and key.")
        case .remotePermission: String(localized: "The SSH account cannot read the managed Linux CLI path.")
        case .commandFailed(let stage, let status):
            String(localized: "SSH failed during \(stage) (exit \(status)).")
        case .timedOut(let stage): String(localized: "SSH timed out during \(stage).")
        case .unavailableSource: String(localized: "The remote package source is unavailable.")
        case .incompatibleHandshake: String(localized: "The remote Linux CLI is incompatible with this client or its manifest.")
        case .unsupportedSchema(let operation, let required, let offered):
            String(localized: "No common \(operation.rawValue) schema. This client supports \(String(required)). The remote supports [\(offered.map(String.init).joined(separator: ", "))].")
        case .invalidResponse: String(localized: "The remote Linux CLI returned an invalid or incomplete response.")
        case .outputLimit: String(localized: "The remote command exceeded its output limit.")
        case .invalidArchive: String(localized: "The bundled Linux archive failed verification.")
        }
    }
}

public struct LinuxCLISyncRequest: Sendable {
    public let build: LinuxCLIManifest.Build
    fileprivate let repairIdentity: String?
    public var damaged: Bool { repairIdentity != nil }
    fileprivate let peer: LinuxSSHIdentity
    public fileprivate(set) var otherBuildPresent = false
    public fileprivate(set) var security: RemoteLinuxClient.Security?

    func permits(_ current: Self) -> Bool {
        peer == current.peer && build.sha256 == current.build.sha256
            && repairIdentity == current.repairIdentity && otherBuildPresent == current.otherBuildPresent
    }
}

public struct RemoteLinuxClient: Sendable {
    public struct Destination: Sendable {
        public let host: String
        public let identityFile: URL?
        public let port: UInt16?

        public init(host: String, identityFile: URL? = nil, port: UInt16? = nil) throws {
            // Use the token as one OpenSSH destination, never as part of a command.
            let endpoint = host.hasPrefix("ssh://") ? host.dropFirst(6) : host[...]
            if let at = endpoint.lastIndex(of: "@") {
                let user = endpoint[..<at]
                guard !user.isEmpty, !user.contains(":"), !user.contains("@"),
                      endpoint.index(after: at) != endpoint.endIndex else { throw RemoteLinuxError.invalidDestination }
            }
            guard port != 0, !endpoint.isEmpty, !endpoint.hasPrefix("-"),
                  endpoint.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                      || (97...122).contains($0) || "-_.:@[]".utf8.contains($0) }) else {
                throw RemoteLinuxError.invalidDestination
            }
            self.host = host
            self.identityFile = identityFile
            self.port = port
        }
    }

    public enum Selection: Sendable {
        case existing(absolutePath: String)
        case managed(LinuxCLIManifest)
    }

    private let destination: Destination

    public init(destination: Destination) {
        self.destination = destination
    }

    public struct Security: Sendable {
        let peer: LinuxSSHIdentity
        public func matches(_ identity: LinuxSSHIdentity) -> Bool { identity == peer }
        public var account: String { String(peer.account.dropFirst().dropLast()) }
        public var fingerprint: String { peer.hostKey }
        public let keyExchange: String?
        public let authentication: String?
        public let hostKeyType: String?
        public var hybrid: Bool { keyExchange.map(RemoteLinuxClient.isHybrid) ?? false }

        init(diagnostic: String) throws {
            peer = try LinuxSSHIdentity(diagnostic: diagnostic)
            let lines = diagnostic.split(whereSeparator: \.isNewline)
            func token(_ prefix: String) -> String? {
                guard let line = lines.first(where: { $0.hasPrefix(prefix) }),
                      let value = line.dropFirst(prefix.count).split(separator: " ").first,
                      value.count <= 100, value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.@+".contains($0)) })
                else { return nil }
                return String(value)
            }
            keyExchange = token("debug1: kex: algorithm: ")
            hostKeyType = token("debug1: kex: host key algorithm: ")
            authentication = lines.first(where: { $0.hasPrefix("Authenticated to ") })?
                .components(separatedBy: " using \"").dropFirst().last?.split(separator: "\"").first.map(String.init)
        }
    }

    private static func isHybrid(_ name: String) -> Bool {
        ["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com"].contains(name)
    }

    // Only undo macOS's P-256 promotion when the complete effective list is
    // otherwise the stock OpenSSH list. Never add an algorithm or change a custom list.
    static func preferredKex(effective: [String], stock: [String]) -> [String] {
        let p256 = "ecdh-sha2-nistp256"
        guard stock.contains(p256), stock.first.map(isHybrid) == true,
              effective == [p256] + stock.filter({ $0 != p256 }) else { return [] }
        return ["-o", "KexAlgorithms=" + stock.joined(separator: ",")]
    }

    static func usesSystemPromotion(_ diagnostic: String) -> Bool {
        let lines = diagnostic.split(whereSeparator: \.isNewline)
        let entries = lines.indices.filter { lines[$0].hasPrefix("debug3: kex names ok:") }
        guard entries.count == 1, let index = entries.first, index > 0 else { return false }
        return lines[index - 1] == "debug1: Reading configuration data /etc/ssh/crypto.conf"
            && lines[index] == "debug3: kex names ok: [ecdh-sha2-nistp256]"
    }

    private func keyExchangeOptions(_ route: [String], command: String) async throws -> [String] {
        func algorithms(_ options: [String], system: Bool = false) async throws -> [String] {
            // Match command and Match sessiontype must see the same exec request.
            let args = [system ? "-vvvG" : "-G", "-T", "-o", "RemoteCommand=none"] + options
            let result = try await SSHSession.launch(args + ["--", destination.host, command],
                                                     stage: "SSH configuration", timeout: 4)
            guard !system || Self.usesSystemPromotion(String(decoding: result.standardError, as: UTF8.self)),
                  result.succeeded, let line = String(decoding: result.standardOutput, as: UTF8.self)
                .split(separator: "\n").first(where: { $0.hasPrefix("kexalgorithms ") }) else { return [] }
            return line.dropFirst("kexalgorithms ".count).split(separator: ",").map(String.init)
        }
        let effective = try await algorithms(route, system: true)
        guard effective.first == "ecdh-sha2-nistp256" else { return [] }
        return try await Self.preferredKex(effective: effective, stock: algorithms(["-F", "none"]))
    }

    static func removalCommand(_ build: LinuxCLIManifest.Build) -> String {
        """
        set -eu
        unset CDPATH
        cd -P "${HOME:?}"
        for part in .local share duo builds \(build.sha256); do
            test ! -L "$part"
            cd -P "./$part"
        done
        test ! -L duo
        test -f duo
        test "$(sha256sum < duo)" = '\(build.sha256)  -'
        # Claim the entry first. A replacement at the public path must never
        # be unlinked, even if another client installs while we are checking.
        stage=$(mktemp -d ./.remove.XXXXXXXX)
        restore() {
            if [ -e "$stage/duo" ] || [ -L "$stage/duo" ]; then
                mv -nT -- "$stage/duo" ./duo || return 1
            fi
            rmdir -- "$stage"
        }
        trap restore EXIT
        trap 'exit 1' HUP INT TERM
        mv -- ./duo "$stage/duo"
        test ! -L "$stage/duo"
        test -f "$stage/duo"
        test "$(sha256sum < "$stage/duo")" = '\(build.sha256)  -'
        rm -- "$stage/duo"
        test ! -e duo && test ! -L duo
        """
    }

    public func uninstall(_ manifest: LinuxCLIManifest, build: LinuxCLIManifest.Build, security: Security) async throws {
        try await withSession(manifest) { session in
            guard session.peer == security.peer,
                  let current = try? verifiedBuild(on: session), current.sha256 == build.sha256 else {
                throw RemoteLinuxError.removalTargetChanged
            }
            try Task.checkCancellation()
            let result = try await session.run(Self.removalCommand(current), stage: "CLI removal", timeout: 15)
            try session.requireSuccess(result, stage: "CLI removal")
        }
    }

    public enum CLIStatus: Sendable {
        case verified(LinuxCLIManifest.Build)
        case required(LinuxCLISyncRequest)
        case unavailable(String)
    }

    /// Inspect the same authenticated session without uploading or reading package data.
    public func testConnection(manifest: LinuxCLIManifest) async throws -> (system: String, status: CLIStatus, security: Security) {
        try await withSession(manifest) { session in
            let label = try session.preflight().system
            do {
                let build = try verifiedBuild(on: session)
                _ = try await identify(build.managedExecutable, expected: build, on: session)
                return (label, .verified(build), session.security)
            } catch RemoteLinuxError.syncRequired(let request) {
                return (label, .required(request), session.security)
            } catch let error as RemoteLinuxError {
                return (label, .unavailable(error.localizedDescription), session.security)
            }
        }
    }

    public func sync(_ manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest) async throws -> (LinuxCLIManifest.Build, Security) {
        try await withSession(manifest) { session in
            (try await synchronize(manifest, on: session, approval: approval).0, session.security)
        }
    }

    public func query(
        _ operation: LinuxPackageOperation, using selection: Selection, sourceID: String? = nil,
        captureWireOutput: Bool = false, catalogDirectories: [URL] = []
    ) async throws -> LinuxPackageSnapshot {
        if case .existing(let path) = selection,
           !path.hasPrefix("/") || !path.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }) {
            throw RemoteLinuxError.invalidExecutablePath
        }
        let manifest: LinuxCLIManifest?
        if case .managed(let value) = selection { manifest = value } else { manifest = nil }
        return try await withSession(manifest) { session in
            let executable: String
            let expected: LinuxCLIManifest.Build?
            switch selection {
            case .existing(let path):
                executable = SSHSession.quote(path)
                expected = nil
            case .managed:
                let build = try verifiedBuild(on: session)
                executable = build.managedExecutable
                expected = build
            }
            let identity = try await identify(executable, expected: expected, on: session)
            let source = try identity.capabilities?.source(sourceID) ?? LinuxPackageSource.legacy
            guard sourceID == nil || sourceID == source.id else { throw RemoteLinuxError.unavailableSource }
            return try await read(operation, executable: executable, identity: identity, source: source,
                                  managed: expected != nil, catalogDirectories: manifest.map { [$0.directory] } ?? catalogDirectories,
                                  captureWireOutput: captureWireOutput, on: session).snapshot
        }
    }

    private func read(
        _ operation: LinuxPackageOperation, executable: String, identity: Negotiation,
        source target: LinuxPackageSource = .legacy, managed: Bool = false, catalogDirectories: [URL] = [],
        manualOnly: Bool = false, captureWireOutput: Bool = false, reportChannelRefusal: Bool = false,
        observationRequest: LinuxObservationRequest? = nil, on session: SSHSession
    ) async throws -> (snapshot: LinuxPackageSnapshot, catalog: BundledFingerprintIndex.Catalog?) {
        let directed = identity.capabilities?.directed == true
        let original = try target.schema(for: operation, directed: directed)
        var observations = target.isFingerprintSource && identity.capabilities?.supportsObservations == true
            ? (observationRequest ?? LinuxObservationRequest()) : nil
        if identity.capabilities?.supportsBindings != true { observations?.bindings = nil }
        let schema = observations == nil ? original : 4
        let sourceFlag = directed ? " --source " + SSHSession.quote(target.id) : ""
        // Release matches report files only. There is no package installation mark to filter.
        let filterPackages = manualOnly && !target.isFingerprintSource
        if filterPackages && identity.capabilities?.manualOnly != true {
            throw RemoteLinuxError.incompatibleHandshake
        }
        let scope = filterPackages ? " --manual-only" : ""
        let response = LinuxPackageResponse(operation, schema: schema, sourceID: target.id)
        let selector = identity.capabilities == nil ? "" : " --schema \(schema)"
        let cache = managed && target.id == "apt" && identity.capabilities?.queryCache == true ? " --cache" : ""
        var command = "exec \(executable) \(operation.rawValue)\(sourceFlag) --json\(selector)\(cache)\(scope)"
        var index: BundledFingerprintIndex?
        defer { try? index?.input.close() }
        if target.isFingerprintSource {
            guard let flag = identity.capabilities?.indexFlag else {
                throw RemoteLinuxError.unavailableSource
            }
            let selected = try await offCooperativePool { [observations] in
                try BundledFingerprintIndex.load(from: catalogDirectories, request: observations)
            }
            index = selected
            command += " \(flag) current \(selected.catalogDigest)"
        }
        if let observations, let index {
            let result = try await session.run(command, stage: operation.rawValue, input: index.input,
                                               output: .capture, stdoutLimit: LinuxObservations.maximumBytes)
            if reportChannelRefusal, SSHSession.ChannelRefused.matches(result) { throw SSHSession.ChannelRefused() }
            try session.requireSuccess(result, stage: operation.rawValue)
            let snapshot = try LinuxObservations.snapshot(result.standardOutput, request: observations, index: index,
                                                          cli: identity.cli, peer: session.peer, capture: captureWireOutput)
            return (snapshot, index.catalog)
        }
        let result = try await session.run(
            command, stage: operation.rawValue, input: index?.input, output: captureWireOutput ? .capture : .discard,
            stdoutLimit: LinuxPackageResponse.maximumBytes, onOutput: { response.receive($0) })
        if reportChannelRefusal, SSHSession.ChannelRefused.matches(result) {
            throw SSHSession.ChannelRefused()
        }
        try session.requireSuccess(result, stage: operation.rawValue)
        let snapshot = try response.finish(cli: identity.cli, peer: session.peer, wireOutput: captureWireOutput ? result.standardOutput : nil)
        return (try index?.identified(snapshot) ?? snapshot, nil)
    }

    /// Publishes remote bytes after the user has selected Sync for this host and build.
    public func sync(_ manifest: LinuxCLIManifest) async throws -> LinuxCLIManifest.Build {
        try await withSession(manifest) { session in
            let (build, identity) = try await synchronize(manifest, on: session, approval: nil)
            if identity.capabilities == nil {
                _ = try await read(.list, executable: build.managedExecutable, identity: identity, on: session)
            }
            return build
        }
    }

    /// Reserve the scan before the first suspension on SSH. Neither aliases
    /// nor a value supplied by the remote executable identify a saved host.
    private func withObservationSession(
        _ manifest: LinuxCLIManifest, includePaths: Bool, history: CLIHistoryTicket.Purpose?, device: UUID?, route: UUID? = nil,
        _ body: (SSHSession, Result<CLIHistoryContext?, LocalIdentityStore.Failure>) async throws -> Void
    ) async throws {
        let store = LocalIdentityStore.shared
        var ticket: CLIHistoryTicket?
        var check: LocalIdentityStore.Verification?
        if let device {
            if let history { ticket = try? await store.begin(.remote(device, route: route), purpose: history) }
            else { check = await store.beginVerification(device: device, route: route) }
        }
        do {
            try await withSession(manifest, includePaths: includePaths) { session in
                let reservation: Result<CLIHistoryContext?, LocalIdentityStore.Failure>
                do {
                    if let ticket {
                        reservation = .success(try await store.whenWritable {
                            try await store.prepare(ticket, scope: .linux(session.peer))
                        })
                    } else {
                        if let check { try await store.verified(session.security, check: check) }
                        reservation = .success(nil)
                    }
                } catch LocalIdentityStore.Failure.stale {
                    // A reset invalidates fingerprint evidence only. Keep the
                    // authenticated session for independent package sources.
                    reservation = .failure(.stale)
                }
                try Task.checkCancellation()
                try await body(session, reservation)
            }
        } catch {
            if let ticket { await store.finish(ticket) }
            throw error
        }
        // A failed inventory source may coexist with successful package
        // sources. Only an outstanding ticket can still be marked failed.
        if let ticket { await store.finish(ticket) }
    }

    /// Explicit selection reuses the authenticated, already installed CLI.
    /// No upload or synchronization fallback. Only this entry receives a
    /// one-time challenge. Neither the product nor the name crosses SSH.
    public func associate(_ name: String, with product: CLIProduct, device: UUID, route: UUID? = nil,
                          manifest: LinuxCLIManifest, verified: Security) async throws {
        let salt = CLIIdentityToken.random()
        _ = try LinuxObservationRequest().selecting(name, salt: salt)
        try await withObservationSession(manifest, includePaths: false, history: .selection, device: device, route: route) { session, reservation in
            guard let context = try reservation.get(), verified.matches(session.peer) else { throw CLIAssociationError.changed }
            let build = try verifiedBuild(on: session)
            let identity = try await identify(build.managedExecutable, expected: build, on: session)
            guard let caps = identity.capabilities, caps.supportsBindings else { throw CLIAssociationError.unsupported }
            let choice = try context.request.selecting(name, salt: salt)
            let result = try await read(.list, executable: build.managedExecutable, identity: identity,
                                        source: caps.source("fingerprints"), managed: true,
                                        catalogDirectories: [manifest.directory], observationRequest: choice, on: session)
            guard let catalog = result.catalog else { throw CLIAssociationError.unsupported }
            try await LocalIdentityStore.shared.associate(context, choice: choice, product: product,
                                                         snapshot: result.snapshot, catalog: catalog)
        }
    }

    /// Use the very same authenticated master for the peer check and the
    /// restricted helper. Neither SSH configuration nor CLI sync grants sudo.
    public func maintain(_ request: LinuxMaintenanceRequest, verified: Security, manifest: LinuxCLIManifest,
                         willExecute: @Sendable (String) async -> Void = { _ in }) async throws -> LinuxMaintenanceResponse {
        let command = try request.command
        return try await withSession(manifest) { session in
            guard session.peer == verified.peer else { throw LinuxMaintenanceError.changed }
            let build = try verifiedBuild(on: session)
            let identity = try await identify(build.managedExecutable, expected: build, on: session)
            guard let features = identity.capabilities, features.directed,
                  features.sources.contains(where: { $0.id == request.source && $0.supports(.check) })
            else { throw LinuxMaintenanceError.unsupported }
            let data = try JSONEncoder().encode(request)
            guard data.count <= 128 * 1024, let file = tmpfile() else { throw LinuxMaintenanceError.failed }
            defer { fclose(file) }
            let input = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
            try input.write(contentsOf: data)
            try input.seek(toOffset: 0)
            try Task.checkCancellation()
            // The verified peer, capabilities and input are ready. Persist the request
            // before handing it to SSH, without recording failed preflights.
            if request.action == .execute { await willExecute(request.id) }
            let result = try await session.run(command, stage: "package maintenance",
                                               timeout: request.action == .execute ? 1800 : 90,
                                               input: input, stdoutLimit: 2 * 1024 * 1024)
            // A failed process after submission is not proof of refusal. Keep
            // the ID for a status check unless a valid helper reply says otherwise.
            if request.action != .execute, result.terminationStatus == 1, !result.timedOut, !result.uncaughtSignal {
                throw LinuxMaintenanceError.denied
            }
            try session.requireSuccess(result, stage: "package maintenance")
            return try request.decode(result.standardOutput, account: verified.account)
        }
    }

    /// Bypass shared query snapshots after a transaction. Both reads remain
    /// scoped to the confirmed source, even in the All Hosts view.
    public func recheckPackages(_ source: String, verified: Security, manifest: LinuxCLIManifest,
                                receive: @escaping @Sendable (LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void) async throws {
        try await withSession(manifest, includePaths: source == "apt") { session in
            guard session.peer == verified.peer else { throw LinuxMaintenanceError.changed }
            let build = try verifiedBuild(on: session)
            let identity = try await identify(build.managedExecutable, expected: build, on: session)
            guard ["apt", "dnf5"].contains(source), let features = identity.capabilities, features.directed,
                  let target = features.sources.first(where: { $0.id == source }) else { throw RemoteLinuxError.unavailableSource }
            for op in LinuxPackageOperation.allCases {
                do {
                    var snapshot = try await read(op, executable: build.managedExecutable, identity: identity,
                                                  source: target, manualOnly: true, on: session).snapshot
                    if op == .list && source == "apt" { snapshot.aptPaths = try session.preflight().paths }
                    await receive(op, .success(snapshot))
                } catch { await receive(op, .failure(error)) }
            }
        }
    }

    public func queryManaged(
        _ operations: [LinuxPackageOperation], manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest?,
        manualOnly: Bool = false, includeFingerprints: Bool = false, identityDeviceID: UUID? = nil,
        identityRoute: UUID? = nil,
        verified: @escaping @Sendable (LinuxCLIManifest.Build, Security, [LinuxPackageSource]) async -> Void,
        receive: @escaping @Sendable (String, LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws {
        let list = operations.contains(.list)
        try await withObservationSession(manifest, includePaths: list, history: includeFingerprints && list ? .inventory : nil,
                                         device: identityDeviceID, route: identityRoute) { session, reservation in
            let build: LinuxCLIManifest.Build
            let identity: Negotiation
            if let approval {
                (build, identity) = try await synchronize(manifest, on: session, approval: approval)
            } else {
                build = try verifiedBuild(on: session)
                identity = try await identify(build.managedExecutable, expected: build, on: session)
            }
            let sources = identity.capabilities?.sources ?? [.legacy]
            let queries = LinuxSourceQuery.plan(sources, operations: operations, includeFingerprints: includeFingerprints)
            if case .success(let context?) = reservation, !queries.contains(where: { $0.source.isFingerprintSource }) {
                do { try await LocalIdentityStore.shared.finishLegacy(context.ticket) }
                catch LocalIdentityStore.Failure.stale {} // There is no inventory result to publish.
            }
            await verified(build, session.security, sources)
            let paths = try session.preflight().paths
            try Task.checkCancellation()
            @Sendable func run(
                _ query: LinuxSourceQuery, reportChannelRefusal: Bool
            ) async -> Result<LinuxPackageSnapshot, any Error> {
                do {
                    let context = query.source.isFingerprintSource ? try reservation.get() : nil
                    let result = try await read(query.operation, executable: build.managedExecutable,
                                                identity: identity, source: query.source, managed: true,
                                                catalogDirectories: [manifest.directory], manualOnly: manualOnly,
                                                reportChannelRefusal: reportChannelRefusal,
                                                observationRequest: context?.request, on: session)
                    var snapshot = result.snapshot
                    if query.source.isFingerprintSource, let context {
                        try Task.checkCancellation()
                        let store = LocalIdentityStore.shared
                        if snapshot.schema == 3 {
                            try await store.finishLegacy(context.ticket)
                        } else {
                            guard let catalog = result.catalog else { throw RemoteLinuxError.invalidResponse }
                            let batch = try CLIObservationBatch(snapshot: snapshot, context: context, catalog: catalog)
                            _ = try await store.whenWritable { try await store.commit(context, batch: batch) }
                        }
                    }
                    if query.operation == .list && query.source.id == "apt" { snapshot.aptPaths = paths }
                    return .success(snapshot)
                } catch {
                    return .failure(error)
                }
            }

            let refused = await withTaskGroup(of: (LinuxSourceQuery, Result<LinuxPackageSnapshot, any Error>).self) { group in
                for query in queries {
                    group.addTask { (query, await run(query, reportChannelRefusal: queries.count > 1)) }
                }
                var refused: [LinuxSourceQuery] = []
                for await (query, outcome) in group {
                    if case .failure(let error) = outcome, error is SSHSession.ChannelRefused {
                        refused.append(query)
                    } else if !Task.isCancelled {
                        await receive(query.source.id, query.operation, outcome)
                    }
                }
                return refused
            }
            // MaxSessions=1 refuses a channel before starting its command. The
            // server may still be processing the first channel's close when its
            // mux client exits, so give that exchange time on the same connection.
            let delays: [Duration] = [.milliseconds(150), .milliseconds(350), .seconds(1)]
            for query in refused {
                for (index, delay) in delays.enumerated() {
                    try await Task.sleep(for: delay)
                    let outcome = await run(query, reportChannelRefusal: index < delays.count - 1)
                    if case .failure(let error) = outcome, error is SSHSession.ChannelRefused { continue }
                    if !Task.isCancelled { await receive(query.source.id, query.operation, outcome) }
                    break
                }
            }
            try Task.checkCancellation()
        }
    }

    private func verifiedBuild(on session: SSHSession) throws -> LinuxCLIManifest.Build {
        let probe = try session.preflight()
        let build = try probe.selectedBuild()
        try Self.validateVerification(probe.verification, build: build, peer: session.peer)
        return build
    }

    private func synchronize(
        _ manifest: LinuxCLIManifest, on session: SSHSession, approval: LinuxCLISyncRequest?
    ) async throws -> (LinuxCLIManifest.Build, Negotiation) {
        let probe = try session.preflight()
        let build = try probe.selectedBuild()
        if let approval, approval.peer != session.peer || approval.build.sha256 != build.sha256 {
            throw RemoteLinuxError.syncTargetChanged
        }
        do {
            try Self.validateVerification(probe.verification, build: build, peer: session.peer)
        } catch RemoteLinuxError.syncRequired(let current) {
            if let approval, !approval.permits(current) { throw RemoteLinuxError.syncRequired(current) }
            try await upload(build, from: manifest.directory, replacing: current.repairIdentity, on: session)
            do {
                try await verifyRemote(build, on: session)
            } catch RemoteLinuxError.syncRequired {
                throw RemoteLinuxError.syncVerificationFailed
            }
        }
        let identity = try await identify(build.managedExecutable, expected: build, on: session)
        return (build, identity)
    }

    struct Preflight: Sendable {
        let system: String
        let verification: String
        let paths: LinuxAPTPaths?
        private let build: LinuxCLIManifest.Build?

        // /bin/sh supplies the executable class and little-endian e_machine.
        // A 64-bit kernel can be running a 32-bit userland.
        private static let platforms = [
            "Linux x86_64 64 2-62": "x86_64", "Linux aarch64 64 2-183": "aarch64",
            "Linux i686 32 1-3": "i686", "Linux x86_64 32 1-3": "i686",
            "Linux armv7l 32 1-40": "armv7", "Linux armv8l 32 1-40": "armv7",
            "Linux aarch64 32 1-40": "armv7", "Linux ppc64le 64 2-21": "powerpc64le",
            "Linux riscv64 64 2-243": "riscv64"
        ]

        static func command(_ manifest: LinuxCLIManifest, includePaths: Bool) -> String {
            let cases = platforms.sorted(by: { $0.key < $1.key }).compactMap { platform, abi -> String? in
                guard let build = manifest.builds.first(where: { $0.abi == abi }) else { return nil }
                return "'\(platform)') cli=\(build.managedExecutable) ;;"
            }.joined(separator: "\n")
            // Keep optional path discovery bounded and independent of verification.
            let paths = includePaths ? """
                if apt=$(command -v apt) && dirs=$(timeout -k 1 4 apt-config shell STATUS Dir::State::status/f LISTS Dir::State::lists/d 2>/dev/null); then
                    printf '%s\\n%s\\n' "$apt" "$dirs"
                fi
                """ : ""
            return """
                kernel=$(uname -sm) || exit 1
                platform="$kernel unavailable"
                if bits=$(getconf LONG_BIT) && elf=$(LC_ALL=C od -An -v -tu1 -N40 /bin/sh); then
                    set -- $elf
                    if [ "$#" = 40 ] && [ "$1:$2:$3:$4:$6:$7:${20}" = 127:69:76:70:1:1:0 ]; then
                        # ARM EABI hard-float requires EF_ARM_ABI_FLOAT_HARD.
                        if [ "${19}" != 40 ] || [ "$(( ${38} & 6 ))" = 4 ]; then
                            platform="$kernel $bits $5-${19}"
                        fi
                    fi
                fi
                printf '%s\\000%s\\000' "$kernel" "$platform"
                if [ -r /etc/os-release ]; then sed -n 's/^PRETTY_NAME=//p' /etc/os-release; fi
                printf '\\000'
                cli=
                case "$platform" in
                \(cases)
                *) ;;
                esac
                if [ -n "$cli" ]; then
                    (
                        \(verificationCommand(path: "\"$cli\""))
                    ) || printf 'failed\\n'
                fi
                printf '\\000'
                \(paths)
                printf '\\000'
                """
        }

        init(_ output: Data, manifest: LinuxCLIManifest) throws {
            let parts = output.split(separator: 0, omittingEmptySubsequences: false)
            guard parts.count == 6, parts[5].isEmpty else { throw RemoteLinuxError.invalidResponse }
            let kernel = String(decoding: parts[0], as: UTF8.self)
            let platform = String(decoding: parts[1], as: UTF8.self)
            guard kernel.hasPrefix("Linux "), platform.hasPrefix(kernel + " ") else {
                throw RemoteLinuxError.unsupportedABI
            }
            let name = String(decoding: parts[2], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'\n"))
            let description = [name.isEmpty ? "Linux" : name, String(kernel.dropFirst(6))].joined(separator: " · ")
            system = String(description.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl
            }.prefix(160))
            build = manifest.builds.first { $0.abi == Self.platforms[platform] }
            verification = String(decoding: parts[3], as: UTF8.self)
            paths = LinuxAPTPaths(Data(parts[4]))
        }

        func selectedBuild() throws -> LinuxCLIManifest.Build {
            guard let build else { throw RemoteLinuxError.unsupportedABI }
            return build
        }
    }

    // Renaming a claimed file changes its ctime. Bind consent to the inode,
    // ownership, mode, size, mtime and contents, all stable across rename.
    static let fileIdentity = """
        file_identity() {
            test ! -L "$1" && test -f "$1" || return 1
            meta=$(LC_ALL=C stat -c '%d:%i:%f:%u:%g:%s:%y' -- "$1") || return 1
            sum=$(sha256sum < "$1") || return 1
            printf '%s\\n%s\\n' "$meta" "$sum" | sha256sum
        }
        """

    private static func verificationCommand(path: String) -> String {
        """
            \(fileIdentity)
            target=\(path)
            if info=$(LC_ALL=C stat -c '%F' -- "$target" 2>&1); then
                if [ ! -r "$target" ] || [ ! -f "$target" ] || [ -L "$target" ]; then
                    printf 'inaccessible\\n'
                else
                    dir=$(dirname -- "$target") || exit 1
                    expected=$(basename -- "$dir") || exit 1
                    digest=$(sha256sum < "$target") || exit 1
                    if [ -x "$target" ] && [ "$digest" = "$expected  -" ]; then
                        printf '%s\\n' "$digest"
                    else
                        fingerprint=$(file_identity "$target") || exit 1
                        printf 'repair %s\\n' "$fingerprint"
                    fi
                fi
            else
                case "$info" in
                    *'No such file or directory')
                        status=missing
                        for file in "$HOME"/.local/share/duo/builds/*/duo; do
                            if [ -f "$file" ] && [ -x "$file" ]; then status=other; break; fi
                        done
                        printf '%s\\n' "$status" ;;
                    *'Permission denied') printf 'inaccessible\\n' ;;
                    *) exit 1 ;;
                esac
            fi
            """
    }

    private func verifyRemote(_ build: LinuxCLIManifest.Build, on session: SSHSession) async throws {
        let result = try await session.run(Self.verificationCommand(path: build.managedExecutable),
                                           stage: "CLI verification")
        try session.requireSuccess(result, stage: "CLI verification")
        try Self.validateVerification(String(decoding: result.standardOutput, as: UTF8.self),
                                      build: build, peer: session.peer)
    }

    static func validateVerification(_ value: String, build: LinuxCLIManifest.Build, peer: LinuxSSHIdentity) throws {
        if value == "failed\n" { throw RemoteLinuxError.commandFailed(stage: "CLI verification", status: 1) }
        if value == "inaccessible\n" { throw RemoteLinuxError.remotePermission }
        if value == "missing\n" || value == "other\n" {
            throw RemoteLinuxError.syncRequired(.init(build: build, repairIdentity: nil, peer: peer,
                                                      otherBuildPresent: value == "other\n"))
        }
        if value == "\(build.sha256)  -\n" { return }
        let identity = String(value.dropFirst("repair ".count).prefix(64))
        guard LinuxCLIManifest.isSHA256(identity), value == "repair \(identity)  -\n" else {
            throw RemoteLinuxError.invalidResponse
        }
        throw RemoteLinuxError.syncRequired(.init(build: build, repairIdentity: identity, peer: peer))
    }

    private struct Negotiation {
        let cli: LinuxCLIIdentity
        let capabilities: LinuxCapabilities?
    }

    static let legacyUsage = """
        Usage: duo <list|check> [--json]

          list   List installed deb packages.
          check  Show newer candidates from the local APT indexes.

          --json  Write newline-delimited JSON.

        """

    private func identify(_ executable: String, expected: LinuxCLIManifest.Build?, on session: SSHSession) async throws -> Negotiation {
        let result = try await session.run("exec \(executable) capabilities --json", stage: "handshake")
        if !result.timedOut, !result.uncaughtSignal, result.terminationStatus == 2,
           result.standardOutput.isEmpty,
           result.standardError.suffix(Self.legacyUsage.utf8.count) == Data(Self.legacyUsage.utf8) {
            let version = try await session.run("exec \(executable) --version", stage: "version")
            try session.requireSuccess(version, stage: "version")
            guard version.standardOutput == Data("duo 0.1.0\n".utf8),
                  expected == nil || expected?.version == "0.1.0" else {
                throw RemoteLinuxError.incompatibleHandshake
            }
            return Negotiation(
                cli: expected?.identity ?? LinuxCLIIdentity(version: "0.1.0", build: nil, channel: nil),
                capabilities: nil)
        }
        try session.requireSuccess(result, stage: "handshake")
        guard LinuxWireJSON.isUTF8WithoutTrailingCommas(result.standardOutput),
              let capabilities = try? JSONDecoder().decode(LinuxCapabilities.self, from: result.standardOutput) else {
            throw RemoteLinuxError.invalidResponse
        }
        if let expected {
            guard capabilities.version == expected.version, capabilities.build == expected.build,
                  capabilities.channel == expected.channel else {
                throw RemoteLinuxError.incompatibleHandshake
            }
        }
        try capabilities.validate()
        return Negotiation(
            cli: LinuxCLIIdentity(version: capabilities.version, build: capabilities.build, channel: capabilities.channel),
            capabilities: capabilities)
    }

    private func upload(_ build: LinuxCLIManifest.Build, from directory: URL, replacing: String?, on session: SSHSession) async throws {
        let archive = directory.appendingPathComponent(build.archive)
        let extracted = try await ChildProcess.run(
            "/usr/bin/tar", ["-xOzf", archive.path, "duo"],
            deadline: .init(terminateAfter: .seconds(10), killAfter: .seconds(11)),
            onCancel: .terminateChild, outputLimits: .init(stdout: build.size, stderr: 16_384))
        guard extracted.succeeded, !extracted.timedOut,
              extracted.standardOutput.count == build.size,
              SHA256.hash(data: extracted.standardOutput).map({ String(format: "%02x", $0) }).joined() == build.sha256 else {
            throw RemoteLinuxError.invalidArchive
        }

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("duo")
        try extracted.standardOutput.write(to: file)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let result = try await session.run(Self.uploadCommand(build, replacing: replacing),
                                           stage: "CLI sync", input: input)
        try session.requireSuccess(result, stage: "CLI sync")
    }

    static func uploadCommand(_ build: LinuxCLIManifest.Build, replacing: String?) -> String {
        let claim = replacing.map { identity in
            """
            \(fileIdentity)
            test "$(file_identity ./duo)" = '\(identity)  -'
            mv -- ./duo "$stage/previous"
            test "$(file_identity "$stage/previous")" = '\(identity)  -'
            """
        } ?? ""
        return """
            set -eu
            umask 077
            unset CDPATH
            cd -P "$HOME"
            uid=$(id -u)
            private_directory() {
                test "$(stat -c %u .)" = "$uid"
                mode=$(stat -c %a .)
                test "$((0$mode & 0022))" -eq 0
            }
            private_directory
            for part in .local share duo builds \(build.sha256); do
                test ! -L "$part"
                if [ ! -d "$part" ]; then mkdir -- "$part" || test -d "$part"; fi
                test ! -L "$part"
                cd -P "./$part"
                private_directory
            done
            stage=$(mktemp -d ./.upload.XXXXXXXX)
            cleanup() {
                if [ -e "$stage/previous" ] || [ -L "$stage/previous" ]; then
                    mv -nT -- "$stage/previous" ./duo || return 1
                fi
                rm -f -- "$stage/new"
                rmdir -- "$stage"
            }
            trap cleanup EXIT
            trap 'exit 1' HUP INT TERM
            cat > "$stage/new"
            test "$(sha256sum < "$stage/new")" = '\(build.sha256)  -'
            chmod 700 "$stage/new"
            \(claim)
            if ! ln -T -- "$stage/new" ./duo; then
                test ! -e "$stage/previous"
                test ! -L ./duo && test -f ./duo || exit 1
                test "$(sha256sum < ./duo)" = '\(build.sha256)  -'
            fi
            rm -f -- "$stage/previous"
            """
    }

    private func withSession<T: Sendable>(
        _ manifest: LinuxCLIManifest?, includePaths: Bool = false,
        _ body: (SSHSession) async throws -> T
    ) async throws -> T {
        // The mux socket lives in an account-private directory. This short path
        // also stays within sockaddr_un.sun_path on macOS.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("duo-ssh-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let socket = directory.appendingPathComponent("s").path
        let log = directory.appendingPathComponent("log")
        let route = (destination.port.map { ["-p", String($0)] } ?? [])
          + (destination.identityFile.map { ["-o", "IdentitiesOnly=yes", "-i", $0.path] } ?? [])
        let arguments = [
            "-T", "-n", "-v", "-E", log.path, "-M", "-S", socket,
            "-o", "ControlPersist=15", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
            "-o", "UpdateHostKeys=no", "-o", "FingerprintHash=sha256", "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no",
            "-o", "ForwardX11=no", "-o", "PermitLocalCommand=no", "-o", "ConnectTimeout=10",
            "-o", "EscapeChar=none", "-o", "RemoteCommand=none",
        ] + route
        do {
            let command = manifest.map {
                "/bin/sh -c " + SSHSession.quote(Preflight.command($0, includePaths: includePaths))
            } ?? "true"
            // APT has its own four-second timeout and one-second kill grace.
            // Reserve that time separately from the connection and verification budget.
            let deadline = includePaths ? 21 : 15
            let kex = (try? await keyExchangeOptions(route, command: command)) ?? []
            try Task.checkCancellation()
            let result = try await SSHSession.launch(arguments + kex + ["--", destination.host, command],
                                                     stage: "connection", timeout: deadline)
            let handle = try FileHandle(forReadingFrom: log)
            let logBytes = try handle.read(upToCount: 65_537) ?? Data()
            try handle.close()
            guard logBytes.count <= 65_536 else { throw RemoteLinuxError.outputLimit }
            let diagnostic = String(decoding: logBytes, as: UTF8.self)
            try SSHSession.requireSuccess(result, stage: "connection", diagnostic: diagnostic)
            let security = try Security(diagnostic: diagnostic)
            let probe = try manifest.map { try Preflight(result.standardOutput, manifest: $0) }
            let value: T
            do {
                value = try await body(SSHSession(socket: socket, security: security, probe: probe))
            } catch RemoteLinuxError.syncRequired(var request) {
                request.security = security
                throw RemoteLinuxError.syncRequired(request)
            }
            await SSHSession.close(socket)
            try? FileManager.default.removeItem(at: directory)
            return value
        } catch {
            await SSHSession.close(socket)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

private extension LinuxSSHIdentity {
    init(diagnostic: String) throws {
        let lines = diagnostic.split(whereSeparator: \.isNewline)
        let key = lines.first { $0.hasPrefix("debug1: Server host key: ")
            || $0.hasPrefix("debug1: Server host certificate: ") }
        let user = lines.first { $0.hasPrefix("debug1: Authenticating to ") }
        guard let key, let fingerprint = key.split(separator: " ").first(where: { $0.hasPrefix("SHA256:") }),
              let user, let account = user.components(separatedBy: " as ").last,
              account.hasPrefix("'"), account.hasSuffix("'") else {
            throw RemoteLinuxError.invalidResponse
        }
        self.init(hostKey: String(fingerprint), account: account)
    }
}

private struct SSHSession: Sendable {
    struct ChannelRefused: Error {
        static func matches(_ result: ChildProcess.Outcome) -> Bool {
            result.terminationStatus == 255
                && String(decoding: result.standardError, as: UTF8.self).hasPrefix(
                    "mux_client_request_session: session request failed: Session open refused by peer"
                )
        }
    }

    let socket: String
    let security: RemoteLinuxClient.Security
    var peer: LinuxSSHIdentity { security.peer }
    let probe: RemoteLinuxClient.Preflight?

    func preflight() throws -> RemoteLinuxClient.Preflight {
        guard let probe else { throw RemoteLinuxError.invalidResponse }
        return probe
    }

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A mux client must fail closed if the socket is gone. Its dummy
    /// destination and inert proxy ensure this invocation cannot dial a host.
    private static func mux(_ socket: String) -> [String] {
        ["-F", "/dev/null", "-S", socket, "-o", "ControlMaster=no",
         "-o", "ProxyCommand=/usr/bin/false", "-o", "BatchMode=yes", "-T"]
    }

    static func close(_ socket: String) async {
        _ = try? await launch(mux(socket) + ["-O", "exit", "--", "duo-mux"],
                              stage: "connection cleanup", timeout: 2, onCancel: .runToCompletion)
    }

    func run(
        _ command: String, stage: String, timeout: Int = 60, input: FileHandle? = nil,
        output: ChildProcess.OutputPolicy = .capture, stdoutLimit: Int = 65_536,
        onOutput: (@Sendable (Data) -> Void)? = nil
    ) async throws -> ChildProcess.Outcome {
        var args = Self.mux(socket)
        if input == nil { args.append("-n") }
        args += ["--", "duo-mux", "/bin/sh -c " + Self.quote(command)]
        return try await Self.launch(args, stage: stage, timeout: timeout, input: input, output: output,
                                     stdoutLimit: stdoutLimit, onOutput: onOutput)
    }

    static func launch(
        _ args: [String], stage: String, timeout: Int, input: FileHandle? = nil,
        output: ChildProcess.OutputPolicy = .capture, stdoutLimit: Int = 65_536,
        onOutput: (@Sendable (Data) -> Void)? = nil,
        onCancel: ChildProcess.Cancellation = .terminateChild
    ) async throws -> ChildProcess.Outcome {
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        do {
            return try await ChildProcess.run(
                "/usr/bin/ssh", args, environment: environment, standardOutput: output,
                deadline: .init(terminateAfter: .seconds(timeout), killAfter: .seconds(timeout + 2)),
                onCancel: onCancel, onOutputChunk: onOutput, inputFile: input,
                outputLimits: .init(stdout: stdoutLimit, stderr: 16_384))
        } catch is ChildProcess.OutputLimitExceeded {
            throw RemoteLinuxError.outputLimit
        }
    }

    func requireSuccess(_ result: ChildProcess.Outcome, stage: String) throws {
        try Self.requireSuccess(result, stage: stage, diagnostic: String(decoding: result.standardError, as: UTF8.self))
    }

    static func requireSuccess(_ result: ChildProcess.Outcome, stage: String, diagnostic: String) throws {
        if result.timedOut { throw RemoteLinuxError.timedOut(stage: stage) }
        guard result.succeeded else {
            if result.terminationStatus == 255 {
                if diagnostic.contains("Host key verification failed")
                    || diagnostic.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
                    throw RemoteLinuxError.hostKey
                }
                if diagnostic.split(whereSeparator: \.isNewline).contains(where: { $0.contains(": Permission denied (") }) {
                    throw RemoteLinuxError.authentication
                }
            }
            // SSH diagnostics can contain credentials or private file paths.
            throw RemoteLinuxError.commandFailed(stage: stage, status: result.terminationStatus)
        }
    }
}
