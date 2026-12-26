
// Appended only to the exported input method fixture.
extension InputMethodHandoff {
    public static func checkWeTypeBuild(_ result: UpdateResult) throws -> Bool {
        let team = "88L2Q4487U"
        var info = ["CFBundleIdentifier": "com.tencent.inputmethod.wetype", "CFBundleExecutable": "WeType",
                    "CFBundleShortVersionString": "2.2.3", "CFBundleVersion": "657",
                    "Wave Build Version Number": "702"]
        guard matchesInstalledCopy(result.app, info: info, team: team),
              !matchesInstalledCopy(result.app, info: info, team: "OTHER") else { return false }
        info["CFBundleVersion"] = "702"
        guard !matchesInstalledCopy(result.app, info: info, team: team) else { return false }
        info["CFBundleShortVersionString"] = "3.0.4"
        try checkPayload(info, for: result)
        for (key, value) in [("CFBundleVersion", "657"), ("CFBundleVersion", "703"),
                             ("CFBundleShortVersionString", "2.2.3"), ("CFBundleExecutable", "WeTypeUpdater"),
                             ("CFBundleIdentifier", "com.tencent.inputmethod.wetype.other")] {
            var changed = info
            changed[key] = value
            do {
                try checkPayload(changed, for: result)
                return false
            } catch VendorInstaller.InstallError.packageVersionMismatch { }
        }
        return true
    }
}
