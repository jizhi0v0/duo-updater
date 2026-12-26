import DuoUpdaterCore
import Foundation
import Testing

struct AutomaticUpdateReasonTextTests {
    private let deskPortID = "io.github.keithxc.DeskPort"

    @Test func deskPortManualGuidanceFollowsTheInstallerMessage() throws {
        let reason = try #require(VendorInstaller.InstallError.deskPortNeedsManualUpdate.errorDescription)
        let text = try #require(AutomaticUpdateReasonText.installGuidance(
            reason, appName: "DeskPort", bundleID: deskPortID))
        #expect(AutomaticUpdateReasonText.isKnown(reason))
        #expect(AutomaticUpdateReasonText.display(reason) == text)
        #expect(text.contains("DeskPort"))
        #expect(!AutomaticUpdateReasonText.isKnown(reason + " More details."))
    }

    @Test func quitInstructionRequiresItsExactTarget() throws {
        let name = "DeskPort Lab, 100%"
        let prompt = "Quit \(name), then update again."
        let text = try #require(AutomaticUpdateReasonText.installGuidance(
            prompt, appName: name, bundleID: deskPortID))
        #expect(text.contains(name))
        #expect(AutomaticUpdateReasonText.isKnown(prompt, appName: name))
        #expect(AutomaticUpdateReasonText.display(prompt, appName: name) == text)
        for target in [nil, "", "DeskPort"] as [String?] {
            #expect(!AutomaticUpdateReasonText.isKnown(prompt, appName: target))
            #expect(AutomaticUpdateReasonText.display(prompt, appName: target) == prompt)
        }
        #expect(!AutomaticUpdateReasonText.isKnown("Quit , then update again.", appName: ""))
        for error in [prompt + " More details.", "Error: " + prompt] {
            #expect(AutomaticUpdateReasonText.display(error, appName: name) == error)
        }
        let generic = "Automatic update needs administrator authorization."
        #expect(AutomaticUpdateReasonText.installGuidance(generic, appName: name, bundleID: deskPortID) == nil)
    }

    @Test func unrelatedInstallFailureKeepsItsMessage() throws {
        let manual = try #require(VendorInstaller.InstallError.deskPortNeedsManualUpdate.errorDescription)
        for id in [nil, "invalid.other"] as [String?] {
            for message in [manual, "Quit DeskPort, then update again."] {
                #expect(AutomaticUpdateReasonText.installGuidance(
                    message, appName: "DeskPort", bundleID: id) == nil)
            }
        }
    }

    @Test func manualGuidanceTracksVersionAndMigrationGates() {
        let reasons = Set(OneClickGateRegistry.gates.compactMap { gate -> String? in
            switch gate.requirement {
            case .manualOnly, .installedVersion, .migratedMajor: gate.reason
            default: nil
            }
        })
        // Scoped gates synthesize one more reason when no edition owns the package.
        let copy = InstalledApp(name: "Rambox", bundleID: "com.rambox", shortVersion: "2.7.1",
                                buildVersion: nil, path: FileManager.default.temporaryDirectory
                                    .appendingPathComponent("Rambox.app"), isMASApp: false, sparkleFeedURL: nil)
        let offer = RemoteVersion(shortVersion: "2.7.2", version: nil,
                                  downloadURL: URL(string: "https://example.invalid/RamboxPro.zip"),
                                  sourceName: "GitHub", vendorInstallerKind: .zip)
        guard let gate = OneClickGateRegistry.withholding(copy, offering: offer),
              case .installedVersion = gate.requirement else {
            Issue.record("Expected a withheld package with no matching edition")
            return
        }
        #expect(!reasons.contains(gate.reason))
        let expected = reasons.union([gate.reason])
        #expect(Set(AutomaticUpdateReasonText.manualUpdateReasons.keys) == expected)
        for reason in expected {
            #expect(AutomaticUpdateReasonText.isKnown(reason))
            #expect(AutomaticUpdateReasonText.display(reason) == AutomaticUpdateReasonText.manualGuidance(reason))
        }
    }

    @Test func manualGuidanceLeavesOtherNotesAlone() {
        for note in ["Unknown note for Keep Awake", "Updating it needs administrator authorization."] {
            #expect(AutomaticUpdateReasonText.manualGuidance(note) == note)
        }
    }

    @Test func backgroundProcessDeferralIsLocalizedWithoutLosingItsName() {
        let reason = "Background processes are still running (RustDesk service). Automatic updating is paused for this app."
        #expect(AutomaticUpdateReasonText.isKnown(reason))
        #expect(AutomaticUpdateReasonText.display(reason).contains("RustDesk service"))
    }
    /// Every reason a running app waits for is translated when shown. Mutation:
    /// reword a `RunningAppAutoUpdate.Reason` message without its entry → red.
    @Test func everyRunningAppReasonIsTranslated() {
        let reasons: [RunningAppAutoUpdate.Reason] = [
            .gaveUp, .retryLater, .waitingForSpace, .independentHelper,
        ]
        for reason in reasons {
            #expect(AutomaticUpdateReasonText.isKnown(reason.message), "\(reason.message)")
        }
    }

    @Test func earlierActivityDeferralsStillDisplayFromEventHistory() {
        for reason in [
            "The app is running, and its update has been waiting less than 30 minutes.",
            "The app is running, and it was quit for an update less than 15 minutes ago.",
            "The app is running and in front.",
            "The app is running and was used in the last hour.",
            "The app is running, and the Mac is in use.",
            "The app is running and busy (Playing audio).",
            "The app is running a process of its own, such as a shell or a build.",
        ] {
            #expect(AutomaticUpdateReasonText.isKnown(reason))
        }
    }

    @Test func unknownTextIsShownAsStored() {
        let error = "The download's EdDSA signature did not match the app's public key."
        #expect(!AutomaticUpdateReasonText.isKnown(error))
        #expect(AutomaticUpdateReasonText.display(error) == error)
    }
}
