
// Appended to the exported AppListModel.swift for private-set fixture inputs.
// A real write to results drives the same route invalidation as a rescan.
extension AppListModel {
    func supplyGuidanceResult(_ result: UpdateResult, digest: Bool, running: Bool = false) {
        runningAppPaths = running ? [UpdatePolicy.runtimeBundlePath(result.app.path)] : []
        prefs.allowsDigestOnlyInstalls = digest
        results = [result]
    }

    // Rollback publishes the restored row before clearing its install stage.
    func supplyRestoredRow(_ result: UpdateResult) {
        installing[result.id] = .installing
        supplyGuidanceResult(result, digest: false, running: true)
        installing[result.id] = nil
    }

    func supplyGuidanceNote(_ note: String?, for result: UpdateResult) {
        installNotes[result.id] = note
    }
}

@MainActor
enum GuidanceLaunchLog {
    static var paths: [URL] = []
}
