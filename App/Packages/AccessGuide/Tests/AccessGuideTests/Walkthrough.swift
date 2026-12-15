import Foundation
@testable import AccessGuide

// 27.3 RC window observations. Keep the expected rows independent of the reducer.
// Rows here are one-based to match the card and the manual walkthrough.
enum Scene: String {
  case list, menu, picker, dropped, choice, warning, auth, password, targets, nested, scopedAuth, quit

  func sample(_ time: Double) -> GuideSnapshot {
    let warning = CGSize(width: 540, height: 600)
    let auth = CGSize(width: 260, height: 404)
    let targets = CGSize(width: 460, height: 352)
    switch self {
    case .list: return .init(elapsed: time)
    case .menu: return .init(hasPrivacyMenu: true, elapsed: time)
    case .picker, .dropped:
      return .init(hasPicker: true, droppedInPicker: self == .dropped, elapsed: time)
    case .choice: return .init(sheets: [.init(width: 540, height: 338)], elapsed: time)
    case .warning: return .init(sheets: [warning], elapsed: time)
    case .auth: return .init(sheets: [auth, warning], elapsed: time)
    case .password: return .init(sheets: [auth], elapsed: time)
    case .targets, .nested: return .init(sheets: [targets], hasPicker: self == .nested, elapsed: time)
    case .scopedAuth: return .init(sheets: [auth, targets], elapsed: time)
    case .quit: return .init(sheets: [.init(width: 260, height: 220)], elapsed: time)
    }
  }
}

struct Walkthrough {
  let kind: PermissionGuide
  var scoped = false
  let path: [Scene]
  // Cancelling an inner sheet may reveal its parent instead of the root list.
  var parent: [Scene: Scene] = [:]

  static let routes: [Self] = [
    .init(kind: .deviceControl, path: [.list, .menu, .choice, .warning, .auth],
          parent: [.auth: .warning]),
    .init(kind: .deviceControl, scoped: true, path: [.list, .picker, .choice, .targets, .scopedAuth],
          parent: [.scopedAuth: .targets]),
    .init(kind: .fullDiskAccess, path: [.list, .picker, .dropped, .choice, .warning, .auth],
          parent: [.auth: .warning]),
    .init(kind: .appManagement, path: [.list, .picker, .dropped, .password]),
    .init(kind: .screenRecording, path: [.list, .picker, .dropped, .quit]),
  ]

  @MainActor func makeFlow(_ language: String = "en") -> BuiltInFlow {
    BuiltInFlow(kind: kind, strings: .init(language: language, appName: "AccessGuide"),
                selectedApp: scoped ? "Editor" : nil)
  }

  // A complete prefix followed by Cancel, then re-enter the same step. The
  // restart notice closes the walkthrough. It has no system Cancel button.
  func excursion(to index: Int) -> [Scene] {
    let step = path[index]
    var result = Array(path[...index])
    if step == .quit { return result + [.list] }
    if let parent = parent[step] {
      result += [parent, step]
    } else if index > 0 {
      result += [.list] + path[1...index]
    }
    return result
  }
}
