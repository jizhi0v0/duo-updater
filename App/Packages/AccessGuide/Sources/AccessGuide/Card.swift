import AppKit
import SwiftUI

struct Surface {
  let id: CGWindowID
  let layer: Int
  let frame: CGRect
  let pid: Int32
  static func exists(_ id: CGWindowID) -> Bool {
    guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) else { return false }
    return CFArrayGetCount(rows) > 0
  }
  static func visible() -> [Self] {
    let list =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
      as? [[String: Any]] ?? []
    return list.compactMap { info in
      guard let id = info[kCGWindowNumber as String] as? CGWindowID,
        let bounds = info[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 60, frame.height > 28,
        let layer = info[kCGWindowLayer as String] as? Int,
        let pid = info[kCGWindowOwnerPID as String] as? Int32
      else { return nil }
      return Self(id: id, layer: layer, frame: frame, pid: pid)
    }
  }
}

@MainActor final class PanelState: ObservableObject {
  @Published var maxHeight: CGFloat = 700
  @Published var action = GuideAction.highlight(0)
  var index: Int {
    if case .highlight(let i, _, _) = action { return i }
    return 0
  }
  var picker: Surface?
  var droppedIn: CGWindowID?
  func acceptDrop(at point: NSPoint) {
    guard let picker, let screen = NSScreen.screens.first else { return }
    let location = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
    guard picker.frame.contains(location),
      Surface.visible().first(where: { $0.frame.contains(location) && $0.layer <= 8 })?.id
        == picker.id
    else { return }
    droppedIn = picker.id
  }
}

final class GuideHost: NSHostingView<Card> {
  var initialHeight: CGFloat?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDrag: NSImageView, NSDraggingSource {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  var accepted: (NSPoint) -> Void = { _ in }
  override func mouseDown(with event: NSEvent) {
    let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
    item.setDraggingFrame(bounds, contents: image)
    beginDraggingSession(with: [item], event: event, source: self)
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    [.copy, .generic, .link]
  }
  func draggingSession(
    _ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation
  ) {
    if !operation.isEmpty { accepted(point) }
  }
}

struct DragIcon: NSViewRepresentable {
  let accepted: (NSPoint) -> Void
  func makeNSView(context: Context) -> AppDrag {
    let icon = AppDrag()
    icon.image = NSApp.applicationIconImage.copy() as? NSImage
    icon.image?.size = NSSize(width: 34, height: 34)
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.accepted = accepted
    icon.setAccessibilityLabel(Bundle.main.bundleURL.lastPathComponent)
    return icon
  }
  func updateNSView(_ nsView: AppDrag, context: Context) {}
}

struct Card: View {
  let title: String
  let steps: [String]
  let backTitle: String
  let style: GuideStyle
  let dragStepIndices: Set<Int>
  @ObservedObject var progress: PanelState
  let back: () -> Void
  func label(_ i: Int) -> String {
    if case .highlight(let index, let replacement, _) = progress.action, index == i, let replacement
    {
      return replacement
    }
    return steps[i]
  }
  var drag: Bool {
    if case .highlight(_, _, let drag) = progress.action { return drag }
    return false
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button(action: back) {
          Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
            .frame(width: 28, height: 28).background(.white.opacity(0.055), in: Circle())
        }.buttonStyle(.plain).contentShape(Circle()).accessibilityLabel(backTitle)
        Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
          .minimumScaleFactor(0.78)
        Spacer(minLength: 0)
      }.padding(.horizontal, 12).frame(height: 52)
      Divider()
      ViewThatFits(in: .vertical) {
        rows.fixedSize(horizontal: false, vertical: true)
        ScrollViewReader { reader in
          ScrollView { rows }
            .onAppear { reader.scrollTo(progress.index, anchor: .center) }
            .onChange(of: progress.index) { _, i in reader.scrollTo(i, anchor: .center) }
        }.frame(height: progress.maxHeight)
      }.frame(maxHeight: progress.maxHeight)
    }.frame(width: style.width).fixedSize(horizontal: false, vertical: true)
      .background(Color(white: 0.145).opacity(0.99))
      .clipShape(RoundedRectangle(cornerRadius: 17))
      .overlay(
        RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.12)).allowsHitTesting(
          false)
      )
      .environment(\.colorScheme, .dark)
  }
  private var rows: some View {
    VStack(spacing: 8) {
      ForEach(steps.indices, id: \.self) { i in
        let current = progress.index == i
        let showIcon = drag && current
        HStack(alignment: .top, spacing: 10) {
          Text("\(i+1)").font(.system(size: 13, weight: .semibold))
            .frame(width: 24, height: 24)
            .background {
              Circle().fill(.white.opacity(0.15))
              Circle().fill(style.accent)
                .animation(.easeInOut(duration: 0.16)) { badge in
                  badge.opacity(current ? 1 : 0)
                }
            }
          Text(verbatim: label(i))
            .font(.body)
            .foregroundStyle(.white.opacity(current ? 0.96 : 0.65))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 3).frame(maxWidth: .infinity, alignment: .leading)
          if dragStepIndices.contains(i) || showIcon {
            Color.clear.frame(width: 34, height: 34)
              .overlay {
                if showIcon {
                  DragIcon(accepted: progress.acceptDrop).transition(.opacity)
                }
              }
              .animation(.easeInOut(duration: 0.16), value: showIcon)
          }
        }.padding(8).background {
          RoundedRectangle(cornerRadius: 8).fill(style.accent)
            .animation(.easeInOut(duration: 0.16)) { highlight in
              highlight.opacity(current ? 0.15 : 0)
            }
        }
      }
    }.padding(.horizontal, 3).padding(.vertical, 9)
  }
}
