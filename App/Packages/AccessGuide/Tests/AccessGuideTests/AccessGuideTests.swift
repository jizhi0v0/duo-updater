import Foundation
import Testing

@testable import AccessGuide

@Test func translations() {
  let base = GuideStrings.table("en")
  #expect(!base.isEmpty)
  for language in GuideStrings.languages {
    let table = GuideStrings.table(language)
    #expect(table.keys == base.keys)
    let strings = GuideStrings(language: language, appName: "A%{x} **")
    #expect(strings.language == language)
    for (key, value) in base {
      #expect(table[key]?.isEmpty == false)
      for token in ["{target}", "{app}"] {
        #expect(table[key]?.contains(token) == value.contains(token))
      }
    }
    #expect(strings["deviceControl.2"].contains("A%{x} **"))
  }
  #expect(GuideStrings(language: "zh-TW").language == "zh-Hant")
  #expect(GuideStrings(language: "xx").language == "en")
  #expect(
    GuideStrings(language: "ja", appName: "Demo", overrides: ["picker": "file {app}"])["picker"]
      == "file Demo")
}

@MainActor @Test func controlTransitions() {
  var flow = BuiltInFlow(kind: .deviceControl, strings: .init())
  let choice = CGSize(width: 540, height: 338)
  let warning = CGSize(width: 540, height: 600)
  let auth = CGSize(width: 260, height: 424)
  #expect(flow.advance(.init(sheets: [warning])) == .highlight(0))
  #expect(flow.advance(.init(hasPrivacyMenu: true)) == .highlight(1))
  #expect(flow.advance(.init(sheets: [choice], elapsed: 1)) == .highlight(2))
  #expect(flow.advance(.init(elapsed: 1.2)) == .highlight(2))
  #expect(flow.advance(.init(sheets: [warning], elapsed: 1.4)) == .highlight(3))
  #expect(flow.advance(.init(sheets: [auth, warning], elapsed: 2)) == .highlight(4))
  #expect(flow.advance(.init(sheets: [warning], elapsed: 2.5)) == .highlight(4))
  var cancelled = flow
  #expect(cancelled.advance(.init(sheets: [warning], elapsed: 3.3)) == .highlight(3))
  #expect(flow.advance(.init(elapsed: 2.7)) == .highlight(4))
  #expect(flow.advance(.init(sheets: [auth, warning], elapsed: 2.9)) == .highlight(4))
  #expect(flow.advance(.init(elapsed: 3)) == .highlight(4))
  #expect(flow.advance(.init(elapsed: 4)) == .highlight(0))
  #expect(flow.advance(.init(sheets: [auth], elapsed: 7)) == .highlight(0))
  var scoped = BuiltInFlow(
    kind: .deviceControl, strings: .init(language: "en"), selectedApp: "Editor")
  #expect(scoped.steps[3].contains("Editor"))
  #expect(!scoped.steps.joined().contains("Override System Protections"))
  #expect(scoped.advance(.init(sheets: [choice])) == .highlight(2))
  let list = CGSize(width: 460, height: 352)
  #expect(scoped.advance(.init(sheets: [list])) == .highlight(3))
  #expect(scoped.advance(.init(hasPicker: true, elapsed: 0.3)) == .highlight(3))
  _ = scoped.advance(.init(elapsed: 0.6))
  #expect(
    scoped.advance(.init(hasPicker: true, elapsed: 2))
      == .highlight(1, text: scoped.strings["picker"], dragApp: true))
  #expect(
    scoped.advance(.init(sheets: [auth, warning], elapsed: 26))
      == .highlight(2, text: scoped.strings["scoped.cancel"]))
  #expect(
    scoped.advance(.init(sheets: [auth, list])) == .highlight(4, text: scoped.strings["scoped.5"]))
  let held = GuideAction.highlight(4, text: scoped.strings["scoped.5"])
  #expect(scoped.advance(.init(sheets: [list], elapsed: 0.2)) == held)
  #expect(scoped.advance(.init(sheets: [list], hasPicker: true, elapsed: 0.3)) == .highlight(3))
  #expect(
    flow.advance(.init(sheets: [list], hasPicker: true))
      == .highlight(3, text: flow.strings["scoped.generic"]))
}

@MainActor @Test func recordingAndDisk() {
  let auth = CGSize(width: 260, height: 348)
  let later = CGSize(width: 260, height: 220)
  for kind in [PermissionGuide.screenRecording, .fullDiskAccess, .appManagement] {
    var flow = BuiltInFlow(kind: kind, strings: .init())
    #expect(
      flow.advance(.init(sheets: [auth])) == .highlight(0, text: flow.strings["authenticate"]))
    #expect(flow.advance(.init(hasPicker: true)) == .highlight(1, dragApp: true))
    #expect(flow.advance(.init(hasPicker: true, droppedInPicker: true)) == .highlight(2))
    _ = flow.advance(.init(sheets: [auth]))
    _ = flow.advance(.init(sheets: [auth], elapsed: 35))
    _ = flow.advance(.init(elapsed: 35.5))
    let result = flow.advance(.init(sheets: [later], elapsed: 36))
    if kind == .screenRecording {
      #expect(result == .highlight(3))
      #expect(flow.sawRestartPrompt)
      #expect(flow.advance(.init(elapsed: 38)) == .finish)
    } else {
      let index = kind == .fullDiskAccess ? 5 : 3
      #expect(result == .highlight(index, text: flow.strings["fullDiskAccess.quit"]))
      #expect(flow.sawRestartPrompt)
      #expect(flow.advance(.init(elapsed: 38)) == .finish)
    }
  }
}

@MainActor @Test func diskChoicesAndCancellation() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let choice = CGSize(width: 540, height: 320)
  let warning = CGSize(width: 540, height: 600)
  let auth = CGSize(width: 260, height: 404)
  #expect(disk.advance(.init(sheets: [choice])) == .highlight(3))
  #expect(disk.advance(.init(sheets: [warning])) == .highlight(4))
  #expect(disk.advance(.init(sheets: [auth, warning])) == .highlight(5))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 50)) == .highlight(5))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 51)) == .highlight(4))
  #expect(
    disk.advance(.init(sheets: [.init(width: 460, height: 332)], hasPicker: true))
      == .highlight(3, text: disk.strings["fullDiskAccess.folders"]))
  #expect(disk.advance(.init()) == .finish)
  #expect(!disk.sawRestartPrompt)
}

@MainActor @Test func diskPickerHandoff() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let choice = CGSize(width: 540, height: 320)
  #expect(disk.advance(.init(hasPicker: true, droppedInPicker: true, elapsed: 10)) == .highlight(2))
  #expect(disk.advance(.init(elapsed: 10.14)) == .highlight(2))
  #expect(disk.advance(.init(elapsed: 10.42)) == .highlight(2))
  var cancelled = disk
  var other = disk
  #expect(disk.advance(.init(sheets: [choice], elapsed: 10.5)) == .highlight(3))
  let retry = GuideAction.highlight(0, text: disk.strings["check"])
  #expect(disk.advance(.init(elapsed: 10.55)) == .highlight(3))
  #expect(disk.advance(.init(elapsed: 11.4)) == retry)
  #expect(other.advance(.init(sheets: [.init(width: 500, height: 320)], elapsed: 10.5)) == .highlight(2))
  #expect(cancelled.advance(.init(elapsed: 11)) == retry)
  #expect(cancelled.advance(.init(hasPicker: true, elapsed: 12)) == .highlight(1, dragApp: true))
  #expect(cancelled.advance(.init(elapsed: 12.14)) == .highlight(1))
  #expect(cancelled.advance(.init(elapsed: 13)) == retry)
}

@MainActor @Test func cardFitsVisibleInstructions() {
  for language in GuideStrings.languages {
    let strings = GuideStrings(language: language, appName: "Example Editor")
    let flow = BuiltInFlow(kind: .deviceControl, strings: strings)
    let state = PanelState()
    state.maxHeight = 1200
    let view = GuideHost(rootView: Card(
      title: flow.title, steps: flow.steps, backTitle: strings["back"], style: GuideStyle(),
      dragStepIndices: flow.dragStepIndices, progress: state, back: {}))
    let initial = view.fittingSize
    for row in [0, 1] {
      let expanded = Array(repeating: flow.steps[row], count: 3).joined(separator: "\n")
      state.action = .highlight(row, text: expanded)
      view.layoutSubtreeIfNeeded()
      #expect(view.fittingSize.height > initial.height)
      state.action = .highlight(row)
      view.layoutSubtreeIfNeeded()
      #expect(view.fittingSize == initial)
    }
  }
}

@MainActor @Test func diskFolderAndAuthenticationHandoffs() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let choice = CGSize(width: 540, height: 320)
  let warning = CGSize(width: 540, height: 600)
  let auth = CGSize(width: 260, height: 404)
  #expect(disk.advance(.init(sheets: [choice])) == .highlight(3))
  #expect(disk.advance(.init(elapsed: 8)) == .highlight(3))
  var folders = disk
  #expect(folders.advance(.init(sheets: [.init(width: 460, height: 332)], elapsed: 8.4))
    == .highlight(3, text: disk.strings["fullDiskAccess.folders"]))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 8.3)) == .highlight(4))
  #expect(disk.advance(.init(sheets: [auth], elapsed: 20)) == .highlight(5, text: disk.strings["authenticate"]))
  #expect(disk.advance(.init(elapsed: 30)) == .highlight(5, text: disk.strings["authenticate"]))
  #expect(disk.advance(.init(elapsed: 30.5)) == .highlight(5, text: disk.strings["authenticate"]))
  var exited = disk
  #expect(disk.advance(.init(sheets: [warning], elapsed: 30.6)) == .highlight(5, text: disk.strings["authenticate"]))
  #expect(exited.advance(.init(elapsed: 31)) == .highlight(0, text: disk.strings["check"]))
  #expect(exited.advance(.init(sheets: [auth], elapsed: 31.2)) == .highlight(0, text: disk.strings["authenticate"]))
}

@MainActor @Test func diskAuthenticationReappears() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let auth = CGSize(width: 260, height: 404)
  _ = disk.advance(.init(hasPicker: true))
  for time in [1.0, 5.0] {
    #expect(disk.advance(.init(sheets: [auth], elapsed: time)) == .highlight(5, text: disk.strings["authenticate"]))
  }
  _ = disk.advance(.init(elapsed: 5.1))
  _ = disk.advance(.init(elapsed: 5.9))
  #expect(disk.advance(.init(sheets: [auth], elapsed: 6)) == .highlight(5, text: disk.strings["authenticate"]))
}

@MainActor @Test func diskAuthenticationToQuit() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let warning = CGSize(width: 540, height: 600)
  let auth = CGSize(width: 260, height: 370)
  let quit = CGSize(width: 260, height: 170)
  #expect(disk.advance(.init(sheets: [auth, warning])) == .highlight(5))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 3)) == .highlight(5))
  #expect(disk.advance(.init(elapsed: 3.2)) == .highlight(5))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 3.6)) == .highlight(5))
  let prompt = GuideAction.highlight(5, text: disk.strings["fullDiskAccess.quit"])
  #expect(disk.advance(.init(sheets: [quit, warning], elapsed: 3.9)) == prompt)
  #expect(disk.advance(.init(sheets: [quit], elapsed: 5)) == prompt)
  #expect(disk.advance(.init(elapsed: 6)) == .finish)
}

@MainActor @Test func fastDiskAuthenticationAndQuit() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let warning = CGSize(width: 540, height: 600)
  let quit = CGSize(width: 260, height: 170)
  _ = disk.advance(.init(sheets: [warning]))
  #expect(disk.advance(.init(sheets: [quit], elapsed: 1))
    == .highlight(5, text: disk.strings["fullDiskAccess.quit"]))
  #expect(disk.advance(.init(sheets: [warning], elapsed: 2)) == .finish)
}

@MainActor @Test func mixedPickerTransitions() {
  for kind in [PermissionGuide.screenRecording, .appManagement, .fullDiskAccess] {
    for gap in [0.14, 0.28, 0.56] {
      var flow = BuiltInFlow(kind: kind, strings: .init())
      for start in [0.0, 10.0] {
        #expect(flow.advance(.init(hasPicker: true, elapsed: start)) == .highlight(1, dragApp: true))
        #expect(flow.advance(.init(hasPicker: true, droppedInPicker: true, elapsed: start + 1)) == .highlight(2))
        #expect(flow.advance(.init(elapsed: start + 1.14)) == .highlight(2))
        #expect(flow.advance(.init(elapsed: start + 1.14 + gap)) == .highlight(2))
        #expect(flow.advance(.init(elapsed: start + 2)) == .highlight(0, text: flow.strings["check"]))
      }
    }
  }
}

@MainActor @Test func controlAuthenticationRecovery() {
  let auth = CGSize(width: 260, height: 380)
  let list = CGSize(width: 460, height: 350)
  let warning = CGSize(width: 540, height: 600)
  var scoped = BuiltInFlow(kind: .deviceControl, strings: .init(), selectedApp: "Editor")
  let held = scoped.advance(.init(sheets: [auth, list]))
  #expect(scoped.advance(.init(sheets: [list], elapsed: 1)) == held)
  var conflict = scoped
  #expect(conflict.advance(.init(sheets: [warning], elapsed: 1.1))
    == .highlight(2, text: scoped.strings["scoped.cancel"]))
  #expect(scoped.advance(.init(elapsed: 1.5)) == held)
  #expect(scoped.advance(.init(sheets: [list], elapsed: 2)) == held)
  #expect(scoped.advance(.init(elapsed: 2.5)) == .highlight(0))
}

@MainActor @Test func controlPickerAndUnclassifiedSheet() {
  var flow = BuiltInFlow(kind: .deviceControl, strings: .init())
  _ = flow.advance(.init(hasPicker: true))
  #expect(flow.advance(.init(elapsed: 0.14)) == .highlight(1, text: flow.strings["picker"]))
  let list = CGSize(width: 460, height: 350)
  let auth = CGSize(width: 260, height: 380)
  let held = flow.advance(.init(sheets: [auth, list], elapsed: 3))
  #expect(flow.advance(.init(sheets: [.init(width: 540, height: 600)], elapsed: 3.1)) == held)
}

@MainActor @Test func controlQuitAndLater() {
  let auth = CGSize(width: 260, height: 380)
  let quit = CGSize(width: 260, height: 170)
  for scoped in [false, true] {
    var flow = BuiltInFlow(kind: .deviceControl, strings: .init(), selectedApp: scoped ? "Editor" : nil)
    let sheet = scoped ? CGSize(width: 460, height: 350) : CGSize(width: 540, height: 600)
    #expect(flow.advance(.init(sheets: [quit])) == .highlight(0))
    _ = flow.advance(.init(hasPrivacyMenu: true))
    _ = flow.advance(.init(sheets: [sheet], elapsed: 1))
    _ = flow.advance(.init(sheets: [auth, sheet], elapsed: 2))
    _ = flow.advance(.init(sheets: [sheet], elapsed: 2.2))
    let prompt = GuideAction.highlight(4, text: flow.strings["fullDiskAccess.quit"])
    #expect(flow.advance(.init(sheets: [quit], elapsed: 2.4)) == prompt)
    #expect(flow.advance(.init(sheets: [quit], hasPicker: true, elapsed: 3)) == prompt)
    #expect(flow.advance(.init(sheets: [quit], hasPrivacyMenu: true, elapsed: 4)) == prompt)
    #expect(flow.advance(.init(sheets: [quit], elapsed: 15)) == prompt)
    #expect(flow.sawRestartPrompt)
    #expect(flow.advance(.init(elapsed: 16)) == .finish)
  }
}

@MainActor @Test func diskUnstableCancelWithoutRestart() {
  var disk = BuiltInFlow(kind: .fullDiskAccess, strings: .init())
  let auth = CGSize(width: 260, height: 380)
  let warning = CGSize(width: 540, height: 600)
  #expect(disk.advance(.init(sheets: [auth, warning])) == .highlight(5))
  for time in [2.0, 2.5, 3.0] {
    #expect(disk.advance(.init(sheets: time == 2.5 ? [] : [warning], elapsed: time)) == .highlight(5))
  }
  #expect(disk.advance(.init(elapsed: 3.5)) == .highlight(0, text: disk.strings["check"]))
  #expect(!disk.sawRestartPrompt)
}
