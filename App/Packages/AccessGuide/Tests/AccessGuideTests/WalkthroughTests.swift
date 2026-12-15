import AppKit
import Testing
@testable import AccessGuide

@MainActor @Test func everyRowAndCancellation() {
  #expect(Set(Walkthrough.routes.map(\.kind)) == Set(PermissionGuide.allCases))
  for route in Walkthrough.routes {
    for language in GuideStrings.languages {
      let initial = route.makeFlow(language)
      #expect(initial.steps.count == route.path.count, "Update the route for \(route.kind)")
      for index in route.path.indices {
        var flow = initial
        var previous: Scene?
        var now = 0.0
        for scene in route.excursion(to: index) {
          let context = "\(route.kind) scoped=\(route.scoped) row \(index + 1) → \(scene)"
          if previous == .quit {
            #expect(flow.advance(scene.sample(now)) == .finish, Comment(rawValue: context))
            #expect(flow.sawRestartPrompt)
            break
          }
          // Sample the entire debounce interval. An endpoint-only assertion
          // would miss a flash of row one or a stale drag source.
          for offset in [0.0, 0.14, 0.28, 0.42, 0.56, 0.84, 1.12] {
            let action = flow.advance(scene.sample(now + offset))
            let backing = scene == .list || previous.flatMap { route.parent[$0] } == scene
            let held = backing && previous != nil && offset < 0.7
            let expected = held ? previous : scene
            guard case .highlight(let row, _, let drag) = action else {
              Issue.record("Unexpected end: \(context)")
              break
            }
            #expect(row == route.path.firstIndex(where: { $0 == expected }), Comment(rawValue: context))
            #expect(drag == (scene == .picker), Comment(rawValue: context))
            #expect(!flow.sawRestartPrompt || scene == .quit)
          }
          previous = scene
          now += 1.26
        }
      }
    }
  }
}

@MainActor @Test func firstAndLastSheet() {
  for route in Walkthrough.routes {
    var flow = route.makeFlow()
    if route.kind != .deviceControl {
      #expect(flow.advance(Scene.password.sample(0)) == .highlight(0, text: flow.strings["authenticate"]))
      #expect(flow.advance(Scene.list.sample(1)) == .highlight(0))
    }
    for (index, scene) in route.path.enumerated() {
      _ = flow.advance(scene.sample(Double(index) + 2))
    }
    let end = Double(route.path.count) + 2
    if route.path.last != .quit {
      var cancelled = flow
      _ = cancelled.advance(Scene.list.sample(end))
      guard case .highlight(0, _, false) = cancelled.advance(Scene.list.sample(end + 1)) else {
        Issue.record("Expected list after all sheets closed for \(route.kind)")
        continue
      }
      #expect(!cancelled.sawRestartPrompt)
      _ = flow.advance(Scene.list.sample(end))
      #expect(flow.advance(Scene.quit.sample(end + 0.28))
        == .highlight(route.path.count - 1, text: flow.strings["fullDiskAccess.quit"]))
    }
    #expect(flow.advance(Scene.list.sample(end + 1)) == .finish)
    #expect(flow.sawRestartPrompt)
  }
}

@MainActor @Test func nestedPickerReturnsToParent() {
  for route in Walkthrough.routes where route.kind == .deviceControl || route.kind == .fullDiskAccess {
    var flow = route.makeFlow()
    let parent = flow.advance(Scene.targets.sample(0))
    guard case .highlight(3, _, false) = parent else {
      Issue.record("Expected a list of apps or folders")
      continue
    }
    for start in [0.14, 1.40] {
      #expect(flow.advance(Scene.nested.sample(start)) == parent)
      #expect(flow.advance(Scene.picker.sample(start + 0.14)) == parent)
      #expect(flow.advance(Scene.targets.sample(start + 0.42)) == parent)
    }
    _ = flow.advance(Scene.list.sample(2))
    #expect(flow.advance(Scene.list.sample(3)) == (route.kind == .fullDiskAccess ? .finish : .highlight(0)))
    #expect(!flow.sawRestartPrompt)
  }
}

// Exercise the Back button without opening System Settings or requesting access.
@MainActor private struct PreviewFlow: GuideFlow {
  let source: BuiltInFlow
  var title: String { source.title }
  var steps: [String] { source.steps }
  var dragStepIndices: Set<Int> { source.dragStepIndices }
  var targetBundleIdentifier: String? { "example.invalid" }
  func open() -> Bool { true }
  func update(_ snapshot: GuideSnapshot) -> GuideAction { .highlight(0) }
}

@MainActor @Test func backDismissesOnceAtEveryStep() throws {
  _ = NSApplication.shared
  let presenter = GuidePresenter()
  defer { presenter.dismiss() }
  for route in Walkthrough.routes {
    let source = route.makeFlow()
    for index in source.steps.indices {
      var ends: [GuideEnd] = []
      presenter.present(flow: PreviewFlow(source: source)) { ends.append($0) }
      let host = try #require(presenter.panel.contentView as? GuideHost)
      let state = host.rootView.progress
      #expect(state.index == 0)
      var flow = source
      for (time, scene) in route.path.prefix(index + 1).enumerated() {
        state.action = flow.advance(scene.sample(Double(time)))
      }
      #expect(state.index == index)
      host.rootView.back()
      #expect(ends == [.dismissed])
      #expect(!presenter.isPresenting)
      presenter.dismiss()
      #expect(ends == [.dismissed])
      #expect(!presenter.isPresenting)
      #expect(presenter.panel.contentView == nil)
    }
  }
}

@MainActor @Test func reopenDuringCancellation() {
  for route in Walkthrough.routes {
    for index in route.path.indices.dropFirst() where route.path[index] != .quit {
      var flow = route.makeFlow()
      for (time, scene) in route.path.prefix(index + 1).enumerated() {
        _ = flow.advance(scene.sample(Double(time)))
      }
      let time = Double(index) + 0.14
      let scene = route.path[index]
      let parent = route.parent[scene] ?? .list
      let held = flow.advance(parent.sample(time))
      guard case .highlight(index, _, false) = held else {
        Issue.record("Incorrect hold for \(route.kind) at \(scene)")
        continue
      }
      let reopened = route.parent[scene] == nil ? Scene.picker : scene
      // A picker immediately following the targets list is still ambiguous.
      // Keep host dragging off until the outer menu identifies the new request.
      if scene == .targets {
        #expect(flow.advance(Scene.picker.sample(time + 0.14)) == held)
        #expect(flow.advance(Scene.menu.sample(time + 0.28)) == .highlight(1))
      }
      let actual = flow.advance(reopened.sample(time + 0.42))
      guard case .highlight(let row, _, let drag) = actual else {
        Issue.record("Unexpected end on reopen")
        continue
      }
      #expect(row == (reopened == .picker ? 1 : index))
      #expect(drag == (reopened == .picker))
    }
  }
}

@MainActor @Test func passwordAfterPickerCancellationStartsAtFirstRow() {
  for kind in [PermissionGuide.appManagement, .screenRecording, .fullDiskAccess] {
    for step in [Scene.picker, .dropped] {
      var flow = BuiltInFlow(kind: kind, strings: GuideStrings())
      _ = flow.advance(step.sample(0))
      _ = flow.advance(Scene.list.sample(0.14))
      #expect(flow.advance(Scene.list.sample(0.98)) == .highlight(0, text: flow.strings["check"]))
      #expect(flow.advance(Scene.password.sample(1.12)) == .highlight(0, text: flow.strings["authenticate"]))
    }
  }
}

@MainActor @Test func clearNestedSheetWhenSpacePermits() {
  let area = CGRect(x: 0, y: 0, width: 1100, height: 900)
  for sheet in [
    CGRect(x: 100, y: 100, width: 880, height: 400),
    CGRect(x: 120, y: 400, width: 880, height: 400),
    CGRect(x: 30, y: 200, width: 760, height: 500),
    CGRect(x: 310, y: 200, width: 760, height: 500),
  ] {
    let frame = GuidePresenter.panelFrame(
      size: CGSize(width: 280, height: 320), avoiding: [sheet], area: area, top: 610)
    #expect(area.contains(frame))
    #expect(!frame.intersects(sheet))
  }
}

@MainActor @Test func staggeredDialogsLeaveSpaceBesideSettings() {
  let windows = [
    CGRect(x: 300, y: 100, width: 500, height: 700),
    CGRect(x: 100, y: 400, width: 550, height: 352),
    CGRect(x: 500, y: 650, width: 550, height: 200),
  ]
  let area = CGRect(x: 0, y: 0, width: 1100, height: 900)
  for mirror in [false, true] {
    let obstacles = windows.map { rect in
      mirror ? CGRect(x: area.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
    }
    let frame = GuidePresenter.panelFrame(
      size: CGSize(width: 280, height: 320), avoiding: obstacles, area: area, top: 610)
    #expect(area.contains(frame))
    #expect(!obstacles.contains { frame.intersects($0) })
  }
}
