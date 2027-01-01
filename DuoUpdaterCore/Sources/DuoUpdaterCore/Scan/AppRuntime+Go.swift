import Foundation

extension AppRuntimeDetector {
    public static let nsGoModule = "github.com/nsgo-dev/nsgo"
    public static let fyneModule = "fyne.io/fyne/v2"
    public static let gioModule = "gioui.org"

    /// A module may supply just a helper package. Require a linked event loop
    /// for the new frameworks and to resolve competing Go frameworks. Keep the
    /// existing single-module MyGo and Wails paths independent of symbol layout.
    static func goRuntime(_ info: GoBuildInfo, image: RuntimeImage?) -> AppRuntime? {
        var candidates: [AppRuntime: [String]] = [:]
        if info.module(myGoModule) != nil {
            candidates[.mygo] = ["\(myGoModule).(*Application).Run"]
        }
        for path in wailsModules where info.module(path) != nil {
            // v1 and v3 expose a method on App. Only v2 has a package-level Run.
            let entry: String
            if path.hasSuffix("/v3") {
                entry = path + "/pkg/application.(*App).Run"
            } else if path.hasSuffix("/v2") {
                entry = path + ".Run"
            } else {
                entry = path + ".(*App).Run"
            }
            candidates[.wails, default: []].append(entry)
        }
        if info.module(nsGoModule) != nil {
            candidates[.nsgo] = ["\(nsGoModule)/internal/platform/macos.Run"]
        }
        if info.module(fyneModule) != nil {
            candidates[.fyne] = ["\(fyneModule)/app.(*fyneApp).Run",
                                 "\(fyneModule)/internal/driver/glfw.(*window).ShowAndRun"]
        }
        if info.module(gioModule) != nil {
            candidates[.gio] = ["\(gioModule)/app.Main", "\(gioModule)/app.osMain"]
        }
        if candidates.count == 1, let only = candidates.keys.first, only == .mygo || only == .wails {
            return only
        }
        guard !candidates.isEmpty, let image, let names = goFunctionNames(in: image) else { return nil }
        let matches = candidates.filter { _, entries in
            entries.contains { RuntimeComposition.contains(names, "\0" + $0 + "\0") }
        }
        return matches.count == 1 ? matches.keys.first : nil
    }

    /// Go 1.18+ 64-bit little-endian pcHeader. Read just funcnametab, bounded
    /// by the next table (cutab), excluding source paths and line metadata.
    private static func goFunctionNames(in image: RuntimeImage) -> Data? {
        guard let range = image.commands?.sections.first(where: {
            $0.name == "__gopclntab"
        })?.range, range.offset > 0, range.size >= 72,
              let header = CLIRuntimeDetector.readBytes(from: image.file, range.offset, 48),
              header.starts(with: [0xf0, 0xff, 0xff, 0xff]) || header.starts(with: [0xf1, 0xff, 0xff, 0xff]),
              header[7] == 8 else { return nil }
        let start = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 32, as: UInt64.self) }
        let end = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 40, as: UInt64.self) }
        guard start >= 72, start < end, end <= range.size, end - start <= 16 << 20,
              end <= UInt64.max - range.offset else { return nil }
        return CLIRuntimeDetector.readBytes(from: image.file, range.offset + start, Int(end - start))
    }
}
