import AppKit

@MainActor extension GuidePresenter {
  func position(around dialogs: [CGRect], anchor: CGRect) {
    guard let first = NSScreen.screens.first, let content = panel.contentView as? GuideHost else { return }
    let windows = ([anchor] + dialogs).map { bounds in
      CGRect(x: bounds.minX, y: first.frame.maxY - bounds.maxY,
             width: bounds.width, height: bounds.height)
    }
    let center = CGPoint(x: anchor.midX, y: first.frame.maxY - anchor.midY)
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(center) })
      ?? first
    let area = screen.visibleFrame.insetBy(dx: 4, dy: 4)
    // Keep the original vertical anchor when instructions change. The existing
    // scroll view handles overflow below that anchor on short displays.
    let progress = content.rootView.progress
    if content.initialHeight == nil {
      progress.maxHeight = max(80, area.height - 56)
      content.layoutSubtreeIfNeeded()
      content.initialHeight = content.fittingSize.height
    }
    guard let initialHeight = content.initialHeight else { return }
    let top = min(area.maxY, max(area.minY + initialHeight, center.y + initialHeight / 2))
    let available = max(80, top - area.minY - 56)
    if progress.maxHeight != available { progress.maxHeight = available }
    content.layoutSubtreeIfNeeded()
    let frame = Self.panelFrame(size: content.fittingSize, avoiding: windows, area: area, top: top)
    if panel.frame != frame { panel.setFrame(frame, display: true) }
    if !panel.isVisible { panel.orderFrontRegardless() }
  }

  static func panelFrame(size: CGSize, avoiding windows: [CGRect], area: CGRect, top: CGFloat) -> CGRect {
    let bounds = windows.reduce(CGRect.null) { $0.union($1) }
    let preferred = adjacentFrame(size: size, beside: bounds, area: area, top: top)
    guard windows.contains(where: { preferred.intersects($0) }) else { return preferred }

    // A staggered stack can leave room inside its bounding box. Try both
    // sides at the original height before moving above or below a dialog.
    let xs = [preferred.minX, area.minX, area.maxX - size.width]
      + windows.flatMap { [$0.maxX, $0.minX - size.width] }
    let ys = [preferred.minY, area.minY, area.maxY - size.height]
      + windows.flatMap { [$0.maxY, $0.minY - size.height] }
    for y in ys {
      for x in xs {
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size).integral
        if area.contains(frame) && !windows.contains(where: { frame.intersects($0) }) {
          return frame
        }
      }
    }
    return preferred
  }

  private static func adjacentFrame(size: CGSize, beside base: CGRect, area: CGRect, top: CGFloat) -> CGRect {
    let right = base.maxX + 8
    let left = base.minX - size.width - 8
    let useRight = right + size.width <= area.maxX || (left < area.minX && base.midX < area.midX)
    let x = useRight ? min(right, area.maxX - size.width) : max(area.minX, left)
    var y = max(area.minY, min(top - size.height, area.maxY - size.height))
    if x < base.maxX && x + size.width > base.minX {
      if base.minY - 8 - size.height >= area.minY {
        y = base.minY - 8 - size.height
      } else if base.maxY + 8 + size.height <= area.maxY {
        y = base.maxY + 8
      }
    }
    return CGRect(origin: CGPoint(x: x, y: y), size: size).integral
  }
}
