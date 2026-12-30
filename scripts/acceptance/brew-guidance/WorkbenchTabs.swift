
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

// Read the actual background in the same layout pass as the row, so a
// delayed insertion cannot pass just because the tint was requested.
private struct JumpBackground: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct JumpRow: Equatable {
    let version: String
    let index: Int
    let tinted: Bool
    let frame: CGRect
    let viewportHeight: CGFloat
}

@MainActor private final class JumpSample {
    static let shared = JumpSample()
    var rows: [String: [Int: JumpRow]] = [:]
    var initialTop: CGFloat = 0
    var finished = false

    private var requested: (version: String, index: Int)?
    private var firstVisible: JumpRow?

    func request(_ version: String, _ index: Int) -> BreakingChangesJump {
        requested = (version, index)
        firstVisible = nil
        return BreakingChangesJump(version: version)
    }

    func observe(_ row: JumpRow) {
        rows[row.version, default: [:]][row.index] = row
        if firstVisible == nil, row.version == requested?.version, row.index == requested?.index,
           row.frame.maxY > 0, row.frame.minY < row.viewportHeight {
            firstVisible = row
        }
    }
    func remove(_ version: String, _ index: Int) { rows[version]?[index] = nil }

    func check(_ version: String, _ index: Int) {
        guard firstVisible?.tinted == true,
              let row = rows[version]?[index], row.tinted, row.frame.height > 0,
              row.frame.maxY <= row.viewportHeight,
              index == 0 ? abs(row.frame.minY - initialTop) < 2 : abs(row.frame.minY) < 2
        else { fatalError("Missing breaking row \(version) at \(index): \(String(describing: rows[version]?[index]))") }
    }
}

private struct JumpFixture: View {
    @State private var jump: BreakingChangesJump?
    @State private var refreshed = false

    var body: some View {
        let offsets = refreshed ? [5, 60] : [50, 7, 95, 0, 37]
        let entries = offsets.enumerated().map { i, offset in
            Changelog.Entry(version: "1.\(i)", date: nil, items: (0..<(offset + 45)).map { row in
                row == offset ? "BREAKING: target \(i)" : "Notes \(row)"
            })
        }
        ChangelogEntriesView(changelog: Changelog(entries: entries),
                             breakingVersions: entries.map(\.version), breakingJump: jump)
            .task {
                let sample = JumpSample.shared
                try? await Task.sleep(for: .milliseconds(400))
                guard let top = sample.rows["1.0"]?[0]?.frame.minY, top > 16 else {
                    fatalError("Missing initial title and padding")
                }
                sample.initialTop = top
                for i in [0, 1, 2, 3, 4, 0, 2, 1, 0] {
                    jump = sample.request("1.\(i)", offsets[i])
                    try? await Task.sleep(for: .milliseconds(450))
                    sample.check("1.\(i)", offsets[i])
                }
                print("CASE breaking-jumps")
                refreshed = true
                jump = BreakingChangesJump(version: "1.2")
                try? await Task.sleep(for: .milliseconds(450))
                guard let first = sample.rows["1.0"]?[0], !first.tinted,
                      first.frame.minY >= 0, first.frame.maxY < 150,
                      sample.rows["1.0"]?[5]?.tinted == false else { fatalError("Stale jump after refresh") }
                jump = sample.request("1.1", 60)
                try? await Task.sleep(for: .milliseconds(450))
                sample.check("1.1", 60)
                print("CASE breaking-refresh")
                sample.finished = true
            }
    }
}

@MainActor
func testBreakingJumps() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 450),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: JumpFixture())
    window.center()
    window.orderFrontRegardless()
    let deadline = Date().addingTimeInterval(20)
    while !JumpSample.shared.finished {
        guard Date() < deadline else { fatalError("Changelog did not finish") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
