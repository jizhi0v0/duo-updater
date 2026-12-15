import AccessGuide
import AppKit
import SwiftUI

struct Start: View {
  let strings: GuideStrings
  let launch: (PermissionGuide) -> Void
  let message: String
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label("AccessGuide", systemImage: "hand.raised.fill").font(.title.bold())
      Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      ForEach(PermissionGuide.allCases, id: \.self) { guide in
        Divider()
        Button {
          launch(guide)
        } label: {
          HStack {
            Image(
              systemName: guide == .deviceControl
                ? "lock.shield" : "rectangle.inset.filled.and.person.filled"
            )
            .font(.title2).foregroundStyle(Color.blue).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
              Text(guide.title(strings)).font(.headline)
              Text(guide.detail(strings)).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }.padding(24).frame(width: 410)
  }
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate {
  let home = NSWindow(
    contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
  let strings = GuideStrings()
  lazy var presenter = GuidePresenter(strings: strings)
  func applicationDidFinishLaunching(_ notification: Notification) {
    home.title = "AccessGuide"
    home.isReleasedWhenClosed = false
    let menu = NSMenu()
    let sub = NSMenu()
    sub.addItem(
      withTitle: strings["quit"],
      action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let item = NSMenuItem()
    menu.addItem(item)
    item.submenu = sub
    NSApp.mainMenu = menu
    showHome()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !presenter.isPresenting
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if presenter.isPresenting { presenter.dismiss() } else { showHome() }
    return true
  }
  func showHome(_ message: String? = nil) {
    let content = NSHostingView(
      rootView: Start(
        strings: strings, launch: { [weak self] in self?.start($0) },
        message: message ?? strings["intro"]))
    home.contentView = content
    home.setContentSize(content.fittingSize)
    home.center()
    home.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func start(_ guide: PermissionGuide) {
    home.orderOut(nil)
    presenter.present(guide) { [weak self] result in
      guard let self else { return }
      switch result {
      case .unavailable: self.showHome(self.strings["unavailable"])
      case .finished where self.presenter.sawRestartPrompt: self.showHome(self.strings["restartHint"])
      default: self.showHome()
      }
    }
  }
}
let app = NSApplication.shared
let controller = Controller()
app.setActivationPolicy(.regular)
app.delegate = controller
app.run()
