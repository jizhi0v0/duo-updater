import Foundation
import DuoUpdaterCore

/// The word beside a running install's spinner: its stage, or "Cancelling…"
/// once its Cancel was accepted, until the row settles. Shared so the popover
/// row measures the text it will draw (`AppRow.showsStageLabel`).
func installProgressLabel(_ stage: InstallStage, cancel: InstallCancelState?) -> String {
    cancel == .cancelling ? String(localized: "Cancelling…") : installStageLabel(stage)
}

func installProgressHelp(_ stage: InstallStage, cancel: InstallCancelState?, appName: String) -> String {
    let title = String(localized: "\(installProgressLabel(stage, cancel: cancel)) \(appName)")
    guard cancel != .cancelling else { return title }
    switch stage {
    case .backingUp:
        return title + "\n" + String(localized: "Keeping the previous version so you can roll back after the update.")
    case .temporaryBackup:
        return title + "\n" + String(localized: "This temporary copy helps recover the app if installation is interrupted. It’s deleted after success. Turn off install protection in Settings → Backups.")
    default:
        return title
    }
}

func installStageLabel(_ stage: InstallStage) -> String {
    switch stage {
    case .queued: return String(localized: "Queued")
    case .checking: return String(localized: "Checking")
    case .backingUp, .temporaryBackup: return String(localized: "Backing Up")
    case .downloading(let f): return String(localized: "\(Int(f * 100))%")
    case .verifyingSignature, .verifyingCodeSignature: return String(localized: "Verifying")
    case .extracting: return String(localized: "Extracting")
    case .installing: return String(localized: "Installing")
    case .runningCommand: return String(localized: "Installing")
    case .done: return String(localized: "Installed")
    }
}
