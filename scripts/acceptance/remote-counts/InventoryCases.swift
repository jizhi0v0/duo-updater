
private actor InventoryTransport: RemotePackageQuerying {
    private var first = true
    func queryManaged(
        _ operations: [LinuxPackageOperation], manifest: LinuxCLIManifest, approval: LinuxCLISyncRequest?,
        manualOnly: Bool,
        verified: @escaping @Sendable (LinuxCLIManifest.Build, RemoteLinuxClient.Security, [LinuxPackageSource]) async -> Void,
        missingInventory: @escaping @Sendable () async -> Set<String>,
        receive: @escaping @Sendable (String, LinuxPackageOperation, Result<LinuxPackageSnapshot, any Error>) async -> Void
    ) async throws {
        guard operations == [.list], let build = manifest.builds.first else { throw CountFailure("Expected list") }
        await verified(build, try LinuxPackageSnapshot.countSecurity(), [.legacy])
        if first {
            first = false
            let date = Date(timeIntervalSince1970: 1_700_086_400)
            await receive("apt", .list, .success(try .inventorySample("replacement", date: date)))
        } else {
            await receive("apt", .list, .failure(RemoteLinuxError.invalidResponse))
        }
    }
}

private extension RemoteLinuxWorkbenchModel {
    static func inventoryFixture() -> RemoteLinuxWorkbenchModel {
        let transport = InventoryTransport()
        return RemoteLinuxWorkbenchModel(defaults: countDefaults, frequency: { .hourly }, networkPath: { .assumedUsable }, makeClient: { _ in transport })
    }

    func exerciseInventory(_ device: Device, saved: Date, observe: (Date?) throws -> Void) throws {
        try verifyInventoryStorage(saved)
        var enabled = device
        enabled.backgroundEnabled = true
        devices = [enabled]
        let latest = saved.addingTimeInterval(86400)
        func requireLatest(_ model: RemoteLinuxWorkbenchModel) throws {
            guard model.visiblePackages.map(\.row.name) == ["replacement"],
                  model.results[device.id]?.sources["apt"]?.snapshots[.list]?.receivedAt == latest else {
                throw CountFailure("Expected the newest successful inventory")
            }
        }
        for failed in [false, true] {
            if failed { defaults.set(Date.distantPast, forKey: device.inventoryDateKey) }
            refreshVisibleInventory()
            guard isRunning(enabled) else { throw CountFailure("No foreground refresh") }
            let deadline = Date().addingTimeInterval(4)
            while isRunning(enabled), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            }
            guard !isRunning(enabled), let state = results[device.id]?.sources["apt"],
                  (state.errors[.list] != nil) == failed else { throw CountFailure("Wrong foreground result") }
            try requireLatest(self)
            if !failed { try observe(nil) }
        }
        let fresh = RemoteLinuxWorkbenchModel(defaults: countDefaults)
        fresh.devices = [device]
        guard let build = try manifest.get().builds.first else { throw CountFailure("No bundled CLI") }
        fresh.prepareVerified(device, build: build, security: try LinuxPackageSnapshot.countSecurity(),
                              sources: [.legacy], operations: [.check])
        try requireLatest(fresh)
        devices = [device]
        results = fresh.results
        rebuildPackages()
        try observe(latest)
    }

    func verifyInventoryStorage(_ date: Date) throws {
        let device = Device(host: "private-host.invalid", identityPath: "/private-identity")
        let other = Device(host: device.host, identityPath: device.identityPath)
        let security = try LinuxPackageSnapshot.countSecurity()
        let check = LinuxPackageSnapshot.countSample(operation: .check, count: 1, unresolved: 0, receivedAt: date)
        let directory = DuoStateDirectory.cachesBase.appendingPathComponent("com.duoupdater.app/RemoteInventory")
        func seed(_ target: Device, _ name: String) throws {
            let list = try LinuxPackageSnapshot.inventorySample(name, date: date, sensitive: true)
            try LinuxInventoryCache(deviceID: target.id).save([list, check], for: target.destination(), security: security)
        }
        try seed(device, "first-installed")
        try seed(other, "second-installed")
        let files = FileManager.default
        guard try files.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700 else {
            throw CountFailure("Inventory directory is not private")
        }
        for (target, expected, excluded) in [(device, "first-installed", "second-installed"),
                                             (other, "second-installed", "first-installed")] {
            let file = directory.appendingPathComponent(target.id.uuidString)
            let text = try String(contentsOf: file, encoding: .utf8)
            let forbidden = [excluded, "private-", "fixture", "pkg-0", "1.1", "example.invalid",
                             "summary", "wireOutput", "aptPaths", "candidateVersion", "candidateSources",
                             Data("private-wire".utf8).base64EncodedString()]
            guard try files.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600,
                  text.contains(expected), !forbidden.contains(where: { text.contains($0) }) else {
                throw CountFailure("Inventory isolation, permissions or serialized fields failed")
            }
        }

        guard let build = try manifest.get().builds.first else { throw CountFailure("No bundled CLI") }
        func restore(_ target: Device, _ peer: RemoteLinuxClient.Security, _ sources: [LinuxPackageSource],
                     expected: [String] = []) throws {
            try seed(device, "first-installed")
            let model = RemoteLinuxWorkbenchModel(defaults: countDefaults)
            model.devices = [target]
            model.rebuildPackages()
            guard model.visiblePackages.isEmpty else { throw CountFailure("Restored before verification") }
            model.prepareVerified(target, build: build, security: peer, sources: sources, operations: [.check])
            guard model.visiblePackages.map(\.row.name) == expected,
                  model.results[target.id]?.snapshots.flatMap(\.packages).map(\.name) == expected else {
                throw CountFailure("Unexpected cold restore for connection or source capabilities")
            }
        }
        var changed = device
        changed.port = 2222
        try restore(device, security, [.legacy], expected: ["first-installed"])
        try restore(changed, security, [.legacy])
        try restore(device, LinuxPackageSnapshot.countSecurity(key: "another"), [.legacy])
        try restore(device, LinuxPackageSnapshot.otherAccount(), [.legacy])
        try restore(device, security, [.countOther])
        try restore(device, security, [.countCheckOnly])
        try restore(device, security, [.countNewSchema])
    }
}
