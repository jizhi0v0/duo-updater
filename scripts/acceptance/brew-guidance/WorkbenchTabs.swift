
// Appended only to the isolated acceptance build.
private struct TabRowFrame: Equatable {
    let row: CGRect
    let height: CGFloat

    var fullyVisible: Bool {
        row.height > 0 && row.minY >= SidebarSectionMetrics.fixedHeaderHeight && row.maxY <= height
    }
}

@MainActor
private final class TabSample {
    static let shared = TabSample()
    var positions: [String: TabRowFrame] = [:]
    var returning = false
    var flashedTop = false
    var finished = false

    func observe(_ id: String, first: String?, frame: TabRowFrame) {
        positions[id] = frame
        if returning && id == first && frame.row.maxY > 0 && frame.row.minY < frame.height {
            flashedTop = true
        }
    }
}

extension WorkbenchWindowView {
    fileprivate func exerciseTabs() async {
        let sample = TabSample.shared
        let tools = model.cliTools.statuses
        let deep = tools[74].toolID.tag
        let first = tools[0].toolID.tag
        try? await Task.sleep(for: .milliseconds(400))
        model.requestedWorkbenchCLITool = deep
        applyRequestedCLITool()
        try? await Task.sleep(for: .milliseconds(700))
        guard let original = sample.positions[deep], original.fullyVisible,
              selection == deep, detailSelection == deep else { fatalError("Deep reveal failed") }
        switchTab(to: .apps, using: sidebarLists)
        try? await Task.sleep(for: .milliseconds(400))
        guard selectionTab == .apps else { fatalError("Did not leave CLI") }
        sample.positions.removeAll()
        sample.returning = true
        switchTab(to: .cli, using: sidebarLists)
        try? await Task.sleep(for: .milliseconds(500))
        guard selectionTab == .cli, selection == deep, detailSelection == deep,
              !sample.flashedTop, let restored = sample.positions[deep],
              restored.fullyVisible, abs(restored.row.midY - original.row.midY) < 2 else { fatalError("CLI flashed or lost the selected row") }
        sample.returning = false
        print("CASE cli-return-viewport")

        switchTab(to: .apps, using: sidebarLists)
        try? await Task.sleep(for: .milliseconds(400))
        sample.positions.removeAll()
        model.cliTools.statuses = Array(tools.prefix(65))
        try? await Task.sleep(for: .milliseconds(300))
        switchTab(to: .cli, using: sidebarLists)
        try? await Task.sleep(for: .milliseconds(500))
        guard selectionTab == .cli, selection == first, detailSelection == first,
              sample.positions[first]?.fullyVisible == true
        else { fatalError("Missing selection left the first row offscreen") }
        print("CASE cli-missing-selection")
        sample.finished = true
    }
}

@MainActor
func testTabs() throws {
    let model = AppListModel()
    model.cliTools.statuses = (0..<148).map { index in
        let path = NSTemporaryDirectory() + "/node\(index / 5)/lib/node_modules/pkg-\(1000 + index)"
        return CLIToolStatus(kind: .npm, path: path, installedVersion: "1", latestVersion: "1",
                             channel: nil, state: .upToDate, oneClick: nil, withheld: nil,
                             note: nil, detail: .npm(NpmPackage(path: path, version: "1")))
    }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 700),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: WorkbenchWindowView(model: model))
    window.center()
    window.orderFrontRegardless()
    let deadline = Date().addingTimeInterval(20)
    while !TabSample.shared.finished {
        guard Date() < deadline else { fatalError("Workbench did not finish") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
