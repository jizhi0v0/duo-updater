import AppKit
import SwiftUI

/// The observable result of a walkthrough. Never implies a permission grant.
public enum GuideEnd: Equatable, Sendable {
  case dismissed, finished, targetClosed, unavailable, replaced
}

public enum GuideAction: Equatable, Sendable {
  case highlight(Int, text: String? = nil, dragApp: Bool = false)
  case finish
}

/// Window hints are scoped to the target application. Sizes are in points.
public struct GuideSnapshot: Sendable {
  public let sheets: [CGSize]
  public let hasPrivacyMenu: Bool
  public let hasPicker: Bool
  /// A drop landed in the picker. Selection and Add availability remain unknown.
  public let droppedInPicker: Bool
  /// Seconds observed while the target window was in the foreground.
  public let elapsed: TimeInterval
  public init(
    sheets: [CGSize] = [], hasPrivacyMenu: Bool = false, hasPicker: Bool = false,
    droppedInPicker: Bool = false, elapsed: TimeInterval = 0
  ) {
    self.sheets = sheets
    self.hasPrivacyMenu = hasPrivacyMenu
    self.hasPicker = hasPicker
    self.droppedInPicker = droppedInPicker
    self.elapsed = elapsed
  }
}

/// Pass a new flow for each presentation. Methods run on the main actor.
@MainActor public protocol GuideFlow {
  var title: String { get }
  var steps: [String] { get }
  /// Zero-based rows that need space for a drag icon before they become active.
  var dragStepIndices: Set<Int> { get }
  var targetBundleIdentifier: String? { get }
  mutating func open() -> Bool
  mutating func update(_ snapshot: GuideSnapshot) -> GuideAction
}

extension GuideFlow {
  public var dragStepIndices: Set<Int> { [] }

  public var targetBundleIdentifier: String? {
    Bundle(url: URL(fileURLWithPath: "/System/Applications/System Settings.app"))?.bundleIdentifier
  }
}

public struct GuideStyle {
  public var accent: Color
  public var width: CGFloat
  public init(accent: Color = .blue, width: CGFloat = 280) {
    self.accent = accent
    self.width = max(240, width)
  }
}

public struct GuideStrings: Sendable {
  public static let languages = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de", "es"]
  public let language: String
  public let appName: String
  private let overrides: [String: String]
  public init(language: String? = nil, appName: String? = nil, overrides: [String: String] = [:]) {
    let preferences = language.map { [$0] } ?? Locale.preferredLanguages
    self.language =
      Bundle.preferredLocalizations(from: Self.languages, forPreferences: preferences).first ?? "en"
    self.appName =
      appName ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
      ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
      ?? ProcessInfo.processInfo.processName
    self.overrides = overrides
  }
  public subscript(key: String) -> String {
    let value = overrides[key] ?? Self.table(language)[key] ?? Self.table("en")[key] ?? key
    return value.replacingOccurrences(of: "{app}", with: appName)
  }
  static func table(_ language: String) -> [String: String] { tables[language] ?? [:] }
  private static let tables = Dictionary(
    uniqueKeysWithValues: languages.map { language -> (String, [String: String]) in
      guard let root = Bundle.module.resourceURL else { return (language, [:]) }
      let url = root.appendingPathComponent(language + ".lproj/Localizable.strings")
      guard let data = try? Data(contentsOf: url),
        let entries = try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: String]
      else { return (language, [:]) }
      return (language, entries)
    })
}

public enum PermissionGuide: String, CaseIterable, Sendable {
  case deviceControl, screenRecording, fullDiskAccess, appManagement
  public func title(_ strings: GuideStrings) -> String { strings[rawValue + ".title"] }
  public func detail(_ strings: GuideStrings) -> String {
    self == .fullDiskAccess || self == .appManagement
      ? strings[rawValue + ".1"] : strings[rawValue + ".detail"]
  }
}

@MainActor struct BuiltInFlow: GuideFlow {
  var dragStepIndices: Set<Int> { [1] }
  let kind: PermissionGuide
  let strings: GuideStrings
  var selectedApp: String? = nil
  var title: String { selectedApp == nil ? kind.title(strings) : strings["scoped.title"] }
  var steps: [String] {
    if let selectedApp {
      return [
        strings["deviceControl.1"], strings["deviceControl.2"], strings["scoped.3"],
        strings["scoped.4"].replacingOccurrences(of: "{target}", with: selectedApp),
        strings["scoped.5"],
      ]
    }
    if kind == .fullDiskAccess {
      return [
        "fullDiskAccess.1", "screenRecording.2", "fullDiskAccess.verify", "fullDiskAccess.choice",
        "fullDiskAccess.warnings", "authenticate",
      ].map { strings[$0] }
    }
    if kind == .appManagement {
      return [
        strings[kind.rawValue + ".1"], strings["screenRecording.2"], strings["screenRecording.3"],
        strings["enable"],
      ]
    }
    return (1...(kind == .deviceControl ? 5 : 4)).map { strings[kind.rawValue + "." + String($0)] }
  }
  func open() -> Bool {
    let pane =
      switch kind {
      case .deviceControl: "Accessibility"
      case .screenRecording: "ScreenCapture"
      case .fullDiskAccess: "AllFiles"
      case .appManagement: "AppBundles"
      }
    guard
      ProcessInfo.processInfo.isOperatingSystemAtLeast(
        .init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    else { return false }
    if kind == .deviceControl {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    let extensionURL = URL(
      fileURLWithPath: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")
    guard let identifier = Bundle(url: extensionURL)?.bundleIdentifier,
      let url = URL(string: "x-apple.systempreferences:\(identifier)?Privacy_\(pane)")
    else { return false }
    return NSWorkspace.shared.open(url)
  }
  mutating func update(_ s: GuideSnapshot) -> GuideAction {
    if kind == .deviceControl && selectedApp == nil && !s.hasPicker && s.sheets.isEmpty
      && AXIsProcessTrusted()
    {
      return .finish
    }
    return advance(s)
  }

  // macOS 27.3 RC geometry hints. No window titles or contents are read.
  var lastTargetList: TimeInterval?
  var lastPicker: TimeInterval?
  var folderMode = false
  var lastWarning: TimeInterval?
  var lastSelection: TimeInterval?
  var recording = RecordingPhase.idle
  enum RecordingPhase { case idle, picker, authenticating, alert, check }
  private var previousStep: GuideAction?
  private var quitPrompt: GuideAction?
  var sawRestartPrompt: Bool { quitPrompt != nil || recording == .alert }
  private var fallbackStarted: TimeInterval?
  private var fallbackStep: Int?
  private var missingSince: TimeInterval?

  // A warning may be briefly uncovered before the next alert. Wait for a
  // continuous fallback, but bound alternating empty and warning samples.
  private mutating func holding(_ step: Int?, at time: TimeInterval) -> Bool {
    if let step {
      let start = fallbackStarted ?? time
      fallbackStarted = start
      if fallbackStep != step {
        fallbackStep = step
        missingSince = time
      }
      if let missingSince, time - missingSince < 0.7, time - start < 1.4 { return true }
    }
    fallbackStep = nil
    fallbackStarted = nil
    missingSince = nil
    return false
  }

  mutating func advance(_ s: GuideSnapshot) -> GuideAction {
    // We can observe the alert closing, not which button was pressed.
    let compactAlert = s.sheets.contains { $0.width < 350 && $0.height < 260 }
    if let quitPrompt {
      let unexpectedFullControl = selectedApp != nil
        && s.sheets.contains { (470...580).contains($0.width) && $0.height > 460 }
      if !unexpectedFullControl { return compactAlert ? quitPrompt : .finish }
      self.quitPrompt = nil
    }
    let action = observe(s)
    guard case .highlight(let next, _, _) = action else { return action }
    if compactAlert, !s.hasPicker, !s.hasPrivacyMenu {
      let finalStep = steps.count - 1
      let afterControl: Bool
      if case .highlight(let prior, _, _) = previousStep {
        afterControl = kind == .deviceControl && prior >= 3 && next != 2
      } else {
        afterControl = false
      }
      if afterControl || ((kind == .fullDiskAccess || kind == .appManagement) && next == finalStep) {
        let prompt = GuideAction.highlight(finalStep, text: strings["fullDiskAccess.quit"])
        quitPrompt = prompt
        return prompt
      }
    }
    var fallback: Int?
    if case .highlight(let prior, _, _) = previousStep, !s.hasPicker, !s.hasPrivacyMenu {
      let warning = (kind == .deviceControl && prior == 4 && next == 3)
        || (kind == .fullDiskAccess && prior == 5 && next == 4)
      let gap = s.sheets.isEmpty || kind == .fullDiskAccess || (kind == .deviceControl && prior == 4)
      if warning || (next == 0 && gap) { fallback = next }
    }
    if holding(fallback, at: s.elapsed), let previousStep {
      return previousStep
    }
    // A settled return to the list ends the picker request. A new password
    // prompt belongs to the next attempt, not to the cancelled selection.
    if next == 0 && recording == .picker {
      lastPicker = nil
      recording = .check
    }
    // Retain the instruction, never the ability to drag into a vanished picker.
    if case .highlight(_, let text, _) = action, next > 0 {
      previousStep = .highlight(next, text: text)
    } else {
      previousStep = nil
    }
    return action
  }

  private mutating func observe(_ s: GuideSnapshot) -> GuideAction {
    let narrow = s.sheets.first { $0.width < 350 }
    switch kind {
    case .deviceControl:
      // The second picker is for controlled apps. Never offer the host as its drag source.
      let targetList = s.sheets.contains { (440..<470).contains($0.width) && $0.height > 280 }
      if selectedApp != nil
        && s.sheets.contains(where: { (470...580).contains($0.width) && $0.height > 460 })
      {
        lastWarning = nil
        lastTargetList = nil
        return .highlight(2, text: strings["scoped.cancel"])
      }
      if targetList
        || ((lastTargetList.map { s.elapsed - $0 < 0.6 } ?? false) && s.hasPicker
          && !s.hasPrivacyMenu)
      {
        lastTargetList = s.elapsed
        lastWarning = s.elapsed
        if let narrow, narrow.height >= 330 {
          return .highlight(4, text: strings["scoped.5"])
        }
        return .highlight(3, text: selectedApp == nil ? strings["scoped.generic"] : nil)
      }
      if s.hasPrivacyMenu || s.hasPicker {
        lastTargetList = nil
        lastWarning = nil
        lastSelection = s.elapsed
        return .highlight(1, text: s.hasPicker ? strings["picker"] : nil, dragApp: s.hasPicker)
      }
      if let narrow, narrow.height >= 330, let warning = lastWarning, s.elapsed - warning < 2 {
        lastWarning = s.elapsed
        lastSelection = s.elapsed
        return .highlight(4)
      }
      if let choice = s.sheets.first(where: { (470...580).contains($0.width) }),
        (lastSelection.map { s.elapsed - $0 < 2 } ?? false)
          || (choice.width == 540 && choice.height == 338)
      {
        lastSelection = s.elapsed
        lastTargetList = nil
        if choice.height > 460 {
          lastWarning = s.elapsed
          return .highlight(3)
        }
        lastWarning = nil
        return .highlight(2)
      }

      return .highlight(0)
    case .screenRecording, .fullDiskAccess, .appManagement:
      if kind == .fullDiskAccess {
        // Choosing folders navigates away from Full Disk Access. Its picker
        // accepts directories, so never present the host application's icon.
        if s.sheets.contains(where: { (510...565).contains($0.width) }) { folderMode = false }
        if s.sheets.contains(where: { (440..<470).contains($0.width) && $0.height > 280 }) {
          folderMode = true
        }
        if folderMode {
          if s.sheets.isEmpty && !s.hasPicker { return .finish }
          return .highlight(3, text: strings["fullDiskAccess.folders"])
        }
        if let sheet = s.sheets.first(where: { (510...565).contains($0.width) }) {
          recording = .check
          if narrow != nil { return .highlight(5) }
          return .highlight(sheet.height > 460 ? 4 : 3)
        }
      }
      if s.hasPicker {
        lastPicker = s.elapsed
        recording = .picker
        return s.droppedInPicker ? .highlight(2) : .highlight(1, dragApp: true)
      }
      if let narrow {
        let afterPicker =
          (kind == .fullDiskAccess && previousStep != nil) || recording == .authenticating
          || (lastPicker.map { s.elapsed - $0 < 3 } ?? false)
        if recording == .alert || (kind == .screenRecording && afterPicker && narrow.height < 330) {
          recording = .alert
          return .highlight(3)
        }
        if afterPicker {
          lastPicker = s.elapsed
          recording = .authenticating
          let index = kind == .fullDiskAccess ? 5 : (kind == .screenRecording ? 2 : 3)
          return .highlight(index, text: strings["authenticate"])
        }
        recording = .idle
        return .highlight(0, text: strings["authenticate"])
      }
      if recording == .alert { return .finish }
      if recording != .idle {
        if recording != .picker { recording = .check }
        return .highlight(0, text: strings["check"])
      }
      return .highlight(0)
    }
  }
}
