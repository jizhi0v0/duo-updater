import Foundation

enum NagramDesktopChannel {
    private static let ciMarker = "-ci.%1".data(using: .utf16LittleEndian)!

    // The Qt updater reads these one-byte preferences from its working
    // directory. The vendor's macOS default uses AppName, including the space.
    static var defaultDataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nagram Desktop/tdata", isDirectory: true)
    }

    static func resolve(
        bundleURL: URL? = nil, executable: String? = nil, dataDirectory: URL = defaultDataDirectory
    ) -> ResolvedChannel? {
        let portable = bundleURL.flatMap(portableDataDirectory(for:))
        let directory = portable ?? dataDirectory
        do {
            if portable != nil, ["alpha", "beta"].contains(where: {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            }) {
                return ResolvedChannel(channel: .alpha)
            }
            let ci = try readFlag("ciupdates", in: directory)
            if ci == true { return ResolvedChannel(channel: .canary) }
            if ci == nil, let bundleURL {
                // With no override, CI builds follow CI by default. The vendor
                // compiles its CI version suffix into Qt's UTF-16 string section.
                guard let followsCI = isCIBuild(bundleURL: bundleURL, executable: executable) else {
                    return ResolvedChannel(channel: .undetermined)
                }
                if followsCI { return ResolvedChannel(channel: .canary) }
            }
            let beta = try readFlag("devversion", in: directory)
            return beta.map { ResolvedChannel(channel: $0 ? .beta : .stable) }
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }
    }

    private static func portableDataDirectory(for bundle: URL) -> URL? {
        let parent = bundle.deletingLastPathComponent()
        for name in ["NagramForcePortable", "NagramAlpha_data", "NagramBeta_data"] {
            let portable = parent.appendingPathComponent(name, isDirectory: true)
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: portable.path, isDirectory: &directory), directory.boolValue {
                return portable.appendingPathComponent("tdata", isDirectory: true)
            }
        }
        return nil
    }

    private static func isCIBuild(bundleURL: URL, executable: String?) -> Bool? {
        guard let executable, !executable.isEmpty, !executable.contains("/"), executable != ".", executable != ".."
        else { return nil }
        let binary = bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
        guard let section = MachOImports.loadCommands(at: binary)?.section("__TEXT", "__ustring"),
              section.range.offset > 0, section.range.size > 0, section.range.size <= 4 << 20,
              let bytes = CLIRuntimeDetector.readBytes(binary, section.range.offset, Int(section.range.size))
        else { return nil }
        return bytes.range(of: ciMarker) != nil
    }

    private static func readFlag(_ name: String, in directory: URL) throws -> Bool? {
        guard let bytes = try ChannelBinding.readSmallPreferenceFile(
            at: directory.appendingPathComponent(name), limit: 1)
        else { return nil }
        switch bytes.first {
        case 0x30: return false
        case 0x31: return true
        default: throw CocoaError(.fileReadCorruptFile)
        }
    }
}
