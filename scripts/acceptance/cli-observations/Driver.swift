// Appended to RemoteLinuxWorkbench.swift in the exported acceptance build.
import AppKit
import enum DuoKit.ObservationCommand

private extension RemoteLinuxWorkbenchModel {
    func accept(_ result: Result<LinuxPackageSnapshot, any Error>, source: LinuxPackageSource, round: Int) throws {
        if devices.isEmpty {
            devices = [.init(host: "example.invalid", identityPath: nil, backgroundEnabled: false)]
        }
        guard let device = devices.first else { throw RemoteLinuxError.invalidDestination }
        var state = results[device.id] ?? DeviceState()
        state.prepare([source], operations: [.list, .check], includeFingerprints: true)
        state.sources[source.id]?.receive(.list, round: round, outcome: result)
        state.finish()
        results[device.id] = state
        rebuildPackages()
    }
}

private extension RemoteGroupWarnings {
    func currentReason() -> String? {
        model.states(in: group).first.flatMap { incompleteMessage($0.1) }
    }
}

private struct ObservationScreen: View {
    let model: RemoteLinuxWorkbenchModel
    let device: RemoteLinuxWorkbenchModel.Device
    let source: LinuxPackageSource

    var body: some View {
        let state = model.results[device.id]
        let snapshot = state?.sources[source.id]?.snapshots[.list]
        let linked = model.visiblePackages.first { (snapshot?.linkCounts(for: $0.row)?.hardLinks ?? 0) > 0 }
        VStack(alignment: .leading, spacing: 10) {
            RemoteQueryStatus(state: state)
            RemoteGroupWarnings(model: model, group: source.group)
            RemoteHostsSettingsPage(model: model).observationStatus(device)
            if let linked {
                RemoteLinuxDetail(model: model, package: linked, addHost: {}, manageHosts: {})
            }
            Spacer()
        }
        .padding()
    }
}

@main @MainActor
private enum ObservationAcceptance {
    private enum Failure: Error { case state(Int), rendering(Int) }
    private static func require(_ ok: Bool, _ line: Int = #line) throws {
        guard ok else { throw Failure.state(line) }
    }

    static func main() async throws {
        try require(Bundle.main.bundleIdentifier == "local.duoupdater.acceptance.cli-observations")
        let model = RemoteLinuxWorkbenchModel()
        try require(model.devices.isEmpty)
        let samples = try await ObservationSamples.run(model.manifest.get())
        try await ObservationCommand.verify(model.manifest.get())
        try display(model, samples: samples)
    }

    private static func display(_ model: RemoteLinuxWorkbenchModel, samples: ObservationSamples) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let source = samples.source
        try model.accept(.success(samples.complete), source: source, round: 1)
        let device = model.devices[0]
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 550), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "CLI observations"
        window.contentView = NSHostingView(rootView: ObservationScreen(model: model, device: device, source: source))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let hard = String(localized: "Additional hard links")
        let links = String(localized: "Symbolic links")
        let warning = String(localized: "Check Incomplete")
        let attention = String(localized: "Hosts needing attention: \(1)")
        let limit = String(localized: "The CLI scan reached its file or size limit.")
        let unavailable = String(localized: "The CLI folder is unavailable.")
        let summary = RemoteGroupWarnings(model: model, group: source.group)
        try require(model.visiblePackages.count == 2 && summary.currentReason() == nil)
        try rendered(window, including: [hard, links, 1.formatted(), 2.formatted(), "Graff"],
                     excluding: [limit, warning, attention], rows: [hard: 1.formatted(), links: 2.formatted()])
        print("CASE links-in-details")

        try model.accept(.success(samples.partial), source: source, round: 2)
        try require(model.visiblePackages.count == 2 && summary.currentReason() == limit)
        try rendered(window, including: [hard, links, limit, warning, attention],
                     rows: [hard: 1.formatted(), links: 2.formatted()])
        try model.accept(.success(samples.complete), source: source, round: 3)
        try rendered(window, including: [hard, links], excluding: [limit, warning, attention])
        print("CASE partial-host-warning")

        try model.accept(.failure(samples.failure), source: source, round: 4)
        try require(model.visiblePackages.isEmpty && model.scopedPackages.isEmpty
                    && model.results[device.id]?.sources[source.id]?.snapshots[.list] == nil)
        try rendered(window, including: [unavailable], excluding: [hard, links, limit, "Graff"])
        print("CASE failed-refresh-clears-inventory")
    }

    private static func rendered(_ window: NSWindow, including expected: Set<String>,
                                 excluding forbidden: Set<String> = [], rows: [String: String] = [:],
                                 line: Int = #line) throws {
        func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
            return value
        }
        var values = Set<String>()
        var positions: [String: [CGFloat]] = [:]
        func collect(_ node: AXUIElement) {
            for key in [kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute] {
                guard let value = attribute(node, key) as? String else { continue }
                values.insert(value)
                guard rows[value] != nil || rows.values.contains(value),
                      let raw = attribute(node, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { continue }
                var point = CGPoint.zero
                if AXValueGetValue(raw as! AXValue, .cgPoint, &point) {
                    positions[value, default: []].append(point.y)
                }
            }
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child) }
        }
        let end = Date().addingTimeInterval(10)
        var seen = false
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.displayIfNeeded()
            values.removeAll()
            positions.removeAll()
            collect(AXUIElementCreateApplication(getpid()))
            let aligned = rows.allSatisfy { label, count in
                positions[label, default: []].contains { y in
                    positions[count, default: []].contains { abs($0 - y) < 4 }
                }
            }
            let matches = aligned && values.isSuperset(of: expected) && values.isDisjoint(with: forbidden)
            if matches && seen { return }
            seen = matches
        } while Date() < end
        throw Failure.rendering(line)
    }
}
