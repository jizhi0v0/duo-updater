import AppKit
import SwiftUI

/// Own one presenter per host. Use a weak capture in the completion if the host retains it.
@MainActor public final class GuidePresenter {
  public let strings: GuideStrings
  public let style: GuideStyle
  public var isPresenting: Bool { active != nil }
  package private(set) var sawRestartPrompt = false
  let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var active: Session?
  private var generation = 0

  public init(strings: GuideStrings = .init(), style: GuideStyle = .init()) {
    self.strings = strings
    self.style = style
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.modalPanelWindow)) + 1)
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
  }

  public func present(_ guide: PermissionGuide, onEnd: @escaping (GuideEnd) -> Void = { _ in }) {
    present(flow: BuiltInFlow(kind: guide, strings: strings), onEnd: onEnd)
  }

  /// Guides the user to Choose Apps. The target name is guidance only, not an enforcement boundary.
  public func presentAppControl(for target: String, onEnd: @escaping (GuideEnd) -> Void = { _ in })
  {
    present(
      flow: BuiltInFlow(kind: .deviceControl, strings: strings, selectedApp: target), onEnd: onEnd)
  }

  public func present(flow: any GuideFlow, onEnd: @escaping (GuideEnd) -> Void = { _ in }) {
    generation += 1
    let request = generation
    if let active { end(active, .replaced) }
    guard request == generation else {
      onEnd(.replaced)
      return
    }
    sawRestartPrompt = false
    let session = Session(flow, onEnd)
    let title = flow.title
    let dragStepIndices = flow.dragStepIndices
    guard generation == request else {
      onEnd(.replaced)
      return
    }
    guard !session.steps.isEmpty, session.target != nil else {
      onEnd(.unavailable)
      return
    }
    active = session
    let card = Card(
      title: title, steps: session.steps, backTitle: strings["back"], style: style,
      dragStepIndices: dragStepIndices, progress: session.state
    ) { [weak self, weak session] in
      if let session { self?.end(session, .dismissed) }
    }
    panel.contentView = GuideHost(rootView: card)
    guard session.flow.open() else {
      end(session, .unavailable)
      return
    }
    guard active === session else { return }
    session.task = Task { [weak self, weak session] in
      while !Task.isCancelled {
        guard let session, self?.active === session else { return }
        self?.tick(session)
        try? await Task.sleep(for: .milliseconds(140))
      }
    }
  }
  public func dismiss() {
    generation += 1
    if let active { end(active, .dismissed) }
  }
  private func end(_ session: Session, _ result: GuideEnd) {
    guard session === active else { return }
    sawRestartPrompt = result == .finished && (session.flow as? BuiltInFlow)?.sawRestartPrompt == true
    active = nil
    session.task?.cancel()
    panel.orderOut(nil)
    panel.contentView = nil
    session.onEnd(result)
  }

  @MainActor private final class Session {
    var flow: any GuideFlow
    let steps: [String]
    let target: String?
    let onEnd: (GuideEnd) -> Void
    let state = PanelState()
    let started = ProcessInfo.processInfo.systemUptime
    var observedTime: TimeInterval = 0
    var previousSample: TimeInterval?
    var anchor: CGWindowID?
    var task: Task<Void, Never>?
    init(_ flow: any GuideFlow, _ onEnd: @escaping (GuideEnd) -> Void) {
      self.flow = flow
      steps = flow.steps
      target = flow.targetBundleIdentifier
      self.onEnd = onEnd
    }
  }

  private func tick(_ session: Session) {
    guard let target = session.target else { return }
    let elapsed = ProcessInfo.processInfo.systemUptime - session.started
    let previous = session.previousSample
    session.previousSample = nil
    let visible = Surface.visible()
    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: target).first?
      .processIdentifier
    let windows = visible.filter { $0.pid == pid }
    guard
      let main = windows.last(where: {
        $0.layer == 0 && (session.anchor == nil || session.anchor == $0.id)
      })
    else {
      panel.orderOut(nil)
      if let anchor = session.anchor {
        if !Surface.exists(anchor) { end(session, .targetClosed) }
      } else if elapsed > 8 {
        end(session, .unavailable)
      }
      return
    }
    session.anchor = main.id
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    guard front == main.pid else {
      panel.orderOut(nil)
      return
    }
    if let previous { session.observedTime += elapsed - previous }
    session.previousSample = elapsed
    let sheets = windows.prefix { $0.id != main.id }.filter { $0.frame.intersects(main.frame) }
    let menu =
      NSRunningApplication(processIdentifier: main.pid)?.bundleURL?.lastPathComponent
      == "System Settings.app"
      && visible.contains { s in
        s.layer == 101 && s.frame.intersects(main.frame)
          && NSRunningApplication(processIdentifier: s.pid)?.executableURL?.lastPathComponent
            == "SecurityPrivacyExtension"
      }
    let picker = sheets.first { $0.layer == 8 && $0.frame.width > 500 }
    let state = session.state
    if picker?.id != state.picker?.id { state.droppedIn = nil }
    state.picker = picker
    let input = GuideSnapshot(
      sheets: sheets.filter { $0.layer == 0 }.map { $0.frame.size }, hasPrivacyMenu: menu,
      hasPicker: picker != nil, droppedInPicker: picker != nil && picker?.id == state.droppedIn,
      elapsed: session.observedTime)
    let action = session.flow.update(input)
    guard session === active else { return }
    guard case .highlight(let index, _, _) = action else {
      end(session, .finished)
      return
    }
    guard session.steps.indices.contains(index) else {
      end(session, .unavailable)
      return
    }
    if state.action != action { state.action = action }
    position(main: main.frame, sheets: sheets)
  }

  func position(main: CGRect, sheets: [Surface]) {
    let dialogs = sheets.filter { $0.layer == 0 || $0.layer == 8 }
    position(around: dialogs.map(\.frame), anchor: main)
  }
}
