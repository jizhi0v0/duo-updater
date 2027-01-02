
// Each phase runs in a fresh copy of the acceptance executable. Only the
// isolated preferences and cache survive the first process exiting.
private extension RemoteLinuxWorkbenchModel {
    static func exerciseRestart(seed: Bool) async throws {
        let transport = CountTransport()
        var date = Date(timeIntervalSince1970: 1_700_000_000)
        let model = RemoteLinuxWorkbenchModel(defaults: countDefaults, now: { date }, frequency: { .hourly }, networkPath: { .assumedUsable }, makeClient: { _ in transport })
        let host = "restart.invalid"
        if seed {
            guard model.defaults.object(forKey: model.devicesKey) == nil else {
                throw CountFailure("Expected empty restart fixture")
            }
            let device = Device(host: host, identityPath: nil)
            model.devices = [device]
            model.save()
            await transport.setFailure(true)
            model.backgroundCheck()
            await model.finishReads()
            guard await transport.take() == [["check", "list"]],
                  model.results[device.id]?.sources["apt"]?.errors[.list] != nil,
                  model.defaults.synchronize() else {
                throw CountFailure("Could not seed failed inventory before exit")
            }
            return
        }

        guard model.devices.count == 1, let device = model.devices.first, device.host == host else {
            throw CountFailure("Relaunch did not restore the saved device")
        }
        date.addTimeInterval(120)
        await transport.setFailure(false)
        model.refreshVisibleInventory()
        await model.finishReads()
        model.backgroundCheck()
        await model.finishReads()
        guard await transport.take() == [["check"]], model.visiblePackages.isEmpty else {
            throw CountFailure("Relaunch retried failed inventory without manual refresh")
        }
        model.refresh(device)
        await model.finishReads()
        let manual = await transport.take()
        guard manual.count == 1, manual.first?.sorted() == ["check-retryable", "list-retryable"],
              model.visiblePackages.count == 2 else {
            throw CountFailure("Manual refresh after relaunch did not restore inventory")
        }
        date.addTimeInterval(60)
        model.refreshVisibleInventory()
        await model.finishReads()
        guard await transport.take() == [["list"]], model.visiblePackages.count == 2 else {
            throw CountFailure("Manual recovery did not re-enable automatic inventory")
        }
        model.remove(device)
        model.defaults.removeObject(forKey: model.devicesKey)
        guard model.defaults.synchronize() else { throw CountFailure("Restart fixture cleanup failed") }
    }
}

private extension CountAcceptance {
    static func runRestartPhase() throws -> Bool {
        guard let phase = CommandLine.arguments.last, phase == "seed" || phase == "recover" else {
            return false
        }
        var result: Result<Void, any Error>?
        Task { @MainActor in
            do {
                try await RemoteLinuxWorkbenchModel.exerciseRestart(seed: phase == "seed")
                result = .success(())
            } catch { result = .failure(error) }
        }
        let deadline = Date().addingTimeInterval(8)
        while result == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
        guard let result else { throw CountFailure("Restart probe did not finish") }
        try result.get()
        return true
    }
}
