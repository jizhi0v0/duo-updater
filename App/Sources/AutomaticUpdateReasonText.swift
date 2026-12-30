import Foundation

/// A deferral reason in the viewer's language. Rows store the English text the
/// pass wrote (they are shared with `duo events` and the sanitized report's
/// counts), so the known ones are translated here, when shown. Anything else —
/// an installer's own error, a note already localized when it was written — is
/// shown as stored.
enum AutomaticUpdateReasonText {
    /// Whether `display` has a translation for this reason (for tests).
    static func isKnown(_ reason: String, appName: String? = nil) -> Bool {
        fixed[reason] != nil || manualUpdateReasons[reason] != nil
            || deskPortGuidance(reason, appName: appName) != nil
            || patterns.contains { text(in: reason, $0) != nil }
    }

    private static let deskPortManual: LocalizedStringResource =
        "This DeskPort update needs administrator authorization. Quit DeskPort and install the new version from its release page."

    /// A live row and a saved failure both have a bundle ID. A different
    /// app can occupy the same path or have the same display name.
    static func installGuidance(_ reason: String, appName: String, bundleID: String?) -> String? {
        guard bundleID == "io.github.keithxc.DeskPort" else { return nil }
        return deskPortGuidance(reason, appName: appName)
    }

    /// Core records the installed copy's display name, which can differ from
    /// its executable name. Automatic-update events have no bundle ID, so
    /// match the complete instruction against the event's own app name.
    private static func deskPortGuidance(_ reason: String, appName: String?) -> String? {
        if reason == deskPortManual.key { return String(localized: deskPortManual) }
        guard let appName, !appName.isEmpty, reason == "Quit \(appName), then update again." else { return nil }
        return String(localized: "Quit \(appName), then update again.")
    }

    /// The exact English reasons also identify stored notes and CLI events.
    /// Keep the keys extractable by the compiler and check them against the
    /// installed-version and major-migration gates in the App tests.
    static let manualUpdateReasons: [String: String] = {
        let resources: [LocalizedStringResource] = [
            "Use the official Sogou Input for Mac installer. A background service can keep running the old version.",
            "a Memoh build from GitHub, which may run its own local server; download the current build from memoh.ai",
            "this is a Hyper canary build; one-click installs only stable over stable",
            "the Classic update requires a Classic installation",
            "the Next update requires a Next Alpha installation",
            "a Readest nightly build; update it from Readest's own updater",
            "the Mac App Store copy has no readable version",
            "use Cinetry’s own updater for preview builds",
            "Panic removed Transmit Disk in Transmit 5.6. Review Panic's migration instructions before updating",
            "this is Rambox 2 and the update is Rambox 3, which moves your account one way; install Rambox 3 yourself when you are ready to switch",
            "this copy is not Rambox 2 and the update is a Rambox 2 build; update it from Rambox's own updater",
            "the update on offer is not a package DuoUpdater has tied to this copy's edition; update it from its own updater",
            "install Alfred 6 separately and follow its Migration Assistant",
            "this package is for the Alfred 5 update track",
            "Install StrokeMouse 0.0.40 or later manually once to switch to its Developer ID signature.",
            "Install Perch 0.4.0 or later manually once to switch to its Developer ID signature.",
            "BoxPlayer 6 is a rewrite. Review the migration before installing it from the release page",
            "back up your Breeze data before updating from version 2 to 3 on the release page",
            "this is the first-generation Hoppscotch app; install the current one from hoppscotch.com/download",
            "massCode 6 cannot open a library from massCode 4 or earlier; migrate it with massCode 5.12.0 first (see the v6.0.0 release notes), then update by hand",
            "Museeks 0.20 replaced the Electron app with a rewrite whose library and playlists do not carry over; export playlists first, then install it from museeks.io",
            "this is a Ferdium nightly or beta build; update it from Ferdium's own updater",
            "MuseScore 4 installs beside MuseScore 3, not over it; download it from musescore.org",
            "open One Switch and use Check for Updates to migrate its Keep Awake helper",
        ]
        return Dictionary(uniqueKeysWithValues: resources.map { ($0.key, String(localized: $0)) })
    }()

    /// Row notes can also contain an installer's own text. Only translate
    /// an entire known manual-update reason, leaving that other text alone.
    static func manualGuidance(_ reason: String) -> String {
        manualUpdateReasons[reason] ?? reason
    }

    private static let patterns = [
        #"^The app is running, and its update has been waiting less than (\d+) minutes\.$"#,
        #"^The app is running, and it was quit for an update less than (\d+) minutes ago\.$"#,
        #"^The app did not quit, or updating it failed (\d+) times\. Waiting for a newer version\.$"#,
        #"^Updating it failed (\d+) times\. Waiting for a newer version\.$"#,
        #"^The app is running and busy \((.+)\)\.$"#,
        #"^Background processes are still running \((.+)\)\. Automatic updating is paused for this app\.$"#,
    ]

    static func display(_ reason: String, appName: String? = nil) -> String {
        if let text = fixed[reason] ?? manualUpdateReasons[reason] { return text }
        if let text = deskPortGuidance(reason, appName: appName) { return text }
        if let n = number(in: reason, patterns[0]) {
            return String(localized: "The app is running, and its update has been waiting less than \(n) minutes.")
        }
        if let n = number(in: reason, patterns[1]) {
            return String(localized: "The app is running, and it was quit for an update less than \(n) minutes ago.")
        }
        if let n = number(in: reason, patterns[2]) {
            return String(localized: "The app did not quit, or updating it failed \(n) times. Waiting for a newer version.")
        }
        if let n = number(in: reason, patterns[3]) {
            return String(localized: "Updating it failed \(n) times. Waiting for a newer version.")
        }
        if let name = text(in: reason, patterns[4]) {
            return String(localized: "The app is running and busy (\(name)).")
        }
        if let names = text(in: reason, patterns[5]) {
            return String(localized: "Background processes are still running (\(names)). Automatic updating is paused for this app.")
        }
        return reason
    }

    private static let fixed: [String: String] = [
        "Automatic updating is waiting for enough free space on this Mac.":
            String(localized: "Automatic updating is waiting for enough free space on this Mac."),
        "Automatic updating is waiting for the retry deadline, including any delay requested by the server.":
            String(localized: "Automatic updating is waiting for the retry deadline, including any delay requested by the server."),
        "Excluded from automatic updates in Settings.":
            String(localized: "Excluded from automatic updates in Settings."),
        "Updating it needs administrator authorization.":
            String(localized: "Updating it needs administrator authorization."),
        "Requires an interactive or externally managed installation.":
            String(localized: "Requires an interactive or externally managed installation."),
        "Updating it failed in the last day. Trying again after that.":
            String(localized: "Updating it failed in the last day. Trying again after that."),
        "The app or one of its helpers is running.":
            String(localized: "The app or one of its helpers is running."),
        "The app did not quit, most likely to ask about unsaved work. It will not be asked again for this version.":
            String(localized: "The app did not quit, most likely to ask about unsaved work. It will not be asked again for this version."),
        "The app’s own updater has an update waiting for it to quit.":
            String(localized: "The app’s own updater has an update waiting for it to quit."),
        "The app did not quit, or updating it failed, in the last day. Trying again after that.":
            String(localized: "The app did not quit, or updating it failed, in the last day. Trying again after that."),
        "The app is running and in front.":
            String(localized: "The app is running and in front."),
        "The app is running and was used in the last hour.":
            String(localized: "The app is running and was used in the last hour."),
        "The app is running, and the Mac is in use.":
            String(localized: "The app is running, and the Mac is in use."),
        "The app is running a process of its own, such as a shell or a build.":
            String(localized: "The app is running a process of its own, such as a shell or a build."),
        "The app is running, and one of its helpers keeps running when it quits.":
            String(localized: "The app is running, and one of its helpers keeps running when it quits."),
        "Automatic updates are paused.":
            String(localized: "Automatic updates are paused."),
        "Automatic update deferred: running processes could not be checked completely.":
            String(localized: "Automatic update deferred: running processes could not be checked completely."),
        "Automatic update deferred: the app or one of its helpers is running.":
            String(localized: "Automatic update deferred: the app or one of its helpers is running."),
        "Automatic update requires an interactive installer.":
            String(localized: "Automatic update requires an interactive installer."),
        "Automatic update needs administrator authorization.":
            String(localized: "Automatic update needs administrator authorization."),
        "Automatic update deferred: a complete backup could not be created.":
            String(localized: "Automatic update deferred: a complete backup could not be created."),
        "Automatic update eligibility changed before installation.":
            String(localized: "Automatic update eligibility changed before installation."),
        "Automatic update deferred: another installation is already in progress.":
            String(localized: "Automatic update deferred: another installation is already in progress."),
        "Automatic update deferred: the app is running its own updater.":
            String(localized: "Automatic update deferred: the app is running its own updater."),
        "Automatic update deferred: the app’s own installer is active.":
            String(localized: "Automatic update deferred: the app’s own installer is active."),
    ]

    private static func text(in reason: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: reason, range: NSRange(reason.startIndex..., in: reason)),
              let range = Range(match.range(at: 1), in: reason) else { return nil }
        return String(reason[range])
    }

    private static func number(in reason: String, _ pattern: String) -> Int? {
        text(in: reason, pattern).flatMap(Int.init)
    }
}
