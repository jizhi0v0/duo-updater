import Foundation

extension AppRuntimeDetector {
    public static let nsGoModule = "github.com/nsgo-dev/nsgo"
    public static let fyneModule = "fyne.io/fyne/v2"
    public static let gioModule = "gioui.org"

    static func goRuntime(_ info: GoBuildInfo, image: RuntimeImage?) -> AppRuntime? {
        goEntry(info, image: image)?.runtime
    }

    static func goVersion(_ runtime: AppRuntime, in image: RuntimeImage) -> String? {
        guard let info = image.goBuildInfo, let entry = goEntry(info, image: image),
              entry.runtime == runtime, let path = entry.module else { return nil }
        return info.module(path)?.builtVersion
    }

    /// A module may supply just a helper package. Resolve linked loops by
    /// module before grouping them by framework so a logger can't own the version.
    private static func goEntry(
        _ info: GoBuildInfo, image: RuntimeImage?
    ) -> (runtime: AppRuntime, module: String?)? {
        var candidates: [(runtime: AppRuntime, module: String, entries: [String])] = []
        if info.module(myGoModule) != nil {
            candidates.append((.mygo, myGoModule, ["\(myGoModule).(*Application).Run"]))
        }
        for path in wailsModules where info.module(path) != nil {
            let entries: [String]
            if path.hasSuffix("/v3") {
                entries = [path + "/pkg/application.(*App).Run"]
            } else if path.hasSuffix("/v2") {
                // The package-level wrapper may be inlined or bypassed.
                entries = [path + ".Run", path + "/pkg/application.(*Application).Run"]
            } else {
                entries = [path + ".(*App).Run"]
            }
            candidates.append((.wails, path, entries))
        }
        if info.module(nsGoModule) != nil {
            candidates.append((.nsgo, nsGoModule, ["\(nsGoModule)/internal/platform/macos.Run"]))
        }
        if info.module(fyneModule) != nil {
            candidates.append((.fyne, fyneModule, [
                "\(fyneModule)/app.(*fyneApp).Run", "\(fyneModule)/internal/driver/glfw.(*window).ShowAndRun",
            ]))
        }
        if info.module(gioModule) != nil {
            candidates.append((.gio, gioModule, ["\(gioModule)/app.Main", "\(gioModule)/app.osMain"]))
        }
        // Preserve legacy single-module detection even without a function table.
        if candidates.count == 1, let only = candidates.first, only.runtime == .mygo || only.runtime == .wails {
            return (only.runtime, only.module)
        }
        guard !candidates.isEmpty, let image, let names = goFunctionNames(in: image) else { return nil }
        let matches = candidates.filter { candidate in
            candidate.entries.contains { RuntimeComposition.contains(names, "\0" + $0 + "\0") }
        }
        guard let first = matches.first, matches.allSatisfy({ $0.runtime == first.runtime }) else { return nil }
        // Multiple Wails loops agree on the badge but not the major version.
        return (first.runtime, matches.count == 1 ? first.module : nil)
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
