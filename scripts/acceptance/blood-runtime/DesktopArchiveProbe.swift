import Foundation
import DuoUpdaterCore

@MainActor
enum DesktopArchiveProbe {
    static func run(app: URL, scan: (URL) -> InstalledApp) throws {
        let fm = FileManager.default
        let contents = app.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        let archive = resources.appendingPathComponent("app.asar")
        let tree = resources.appendingPathComponent("app.asar.unpacked")
        let manifest = tree.appendingPathComponent("package.json")
        let script = tree.appendingPathComponent("index.js")
        let info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: contents.appendingPathComponent("Info.plist")), format: nil
        ) as! [String: Any]

        func expect(_ expected: AppRuntime, line: UInt = #line) {
            let direct = AppRuntimeDetector.read(bundleAt: app, isiOSAppOnMac: false, infoPlist: info)
            let row = scan(app)
            let version = RuntimeVersion.read(.electron, bundleAt: app, scanningBinaries: true)
            precondition(direct.runtime == expected, "Direct archive detection", line: line)
            precondition(row.runtime == expected, "Scanned archive runtime", line: line)
            precondition(version == (expected == .electron ? "41.4.1" : nil), "Archive version", line: line)
        }

        // No loose package or default application can rescue a broken archive.
        try fm.removeItem(at: resources.appendingPathComponent("app"))
        expect(.native)
        let package = Data(#"{"main":"index.js"}"#.utf8)
        let broken = Data(#"{"main":"other.js"}"#.utf8)
        let source = Data("require('electron')".utf8)
        let packed = asar(package: package, source: source)
        try packed.write(to: archive, options: .atomic)
        expect(.electron)
        try asar(package: broken, source: source).write(to: archive, options: .atomic)
        expect(.native)
        try packed.dropLast().write(to: archive, options: .atomic)
        expect(.native)
        try packed.write(to: archive, options: .atomic)
        expect(.electron)
        print("CASE desktop-archive-entry")

        try fm.createDirectory(at: tree, withIntermediateDirectories: false)
        try asar(package: package, source: source, external: ["index.js"]).write(to: archive, options: .atomic)
        expect(.native)
        try source.write(to: script, options: .atomic)
        expect(.electron)
        // Only the sibling changes. A cached archive identity is insufficient.
        try source.dropLast().write(to: script, options: .atomic)
        expect(.native)
        try fm.removeItem(at: script)
        try fm.createDirectory(at: script, withIntermediateDirectories: false)
        expect(.native)
        try fm.removeItem(at: script)
        let foreign = app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try source.write(to: foreign)
        defer { try? fm.removeItem(at: foreign) }
        try fm.createSymbolicLink(at: script, withDestinationURL: foreign)
        expect(.native)
        try fm.removeItem(at: script)
        try source.write(to: script)
        expect(.electron)

        try fm.removeItem(at: script)
        try asar(package: package, source: source, external: ["package.json"]).write(to: archive, options: .atomic)
        expect(.native)
        try package.write(to: manifest, options: .atomic)
        expect(.electron)
        try broken.write(to: manifest, options: .atomic)
        expect(.native)
        try package.write(to: manifest, options: .atomic)
        expect(.electron)

        try asar(package: package, source: source, external: ["package.json", "index.js"])
            .write(to: archive, options: .atomic)
        expect(.native)
        try source.write(to: script)
        expect(.electron)
        try fm.removeItem(at: manifest)
        expect(.native)
        try package.write(to: manifest)
        expect(.electron)
        print("CASE desktop-external-entry")
    }

    // ASAR stores offsets relative to the packed payload. External records
    // carry their original byte length and no offset.
    private static func asar(package: Data, source: Data, external: Set<String> = []) -> Data {
        var payload = Data()
        var records: [String] = []
        for (name, bytes) in [("package.json", package), ("data.json", Data("{}".utf8)), ("index.js", source)] {
            let location: String
            if external.contains(name) {
                location = #""unpacked":true"#
            } else {
                location = #""offset":"\#(payload.count)""#
                payload.append(bytes)
            }
            records.append(#""\#(name)":{"size":\#(bytes.count),\#(location)}"#)
        }
        let index = Data(#"{"files":{\#(records.joined(separator: ","))}}"#.utf8)
        let padded = (index.count + 3) / 4 * 4
        var bytes = Data()
        for word in [4, padded + 8, padded + 4, index.count] {
            withUnsafeBytes(of: UInt32(word).littleEndian) { bytes.append(contentsOf: $0) }
        }
        return bytes + index + Data(count: padded - index.count) + payload
    }
}
