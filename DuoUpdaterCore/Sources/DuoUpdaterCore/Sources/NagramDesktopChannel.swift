import Foundation

enum NagramDesktopChannel {
    // The Qt updater reads these one-byte preferences from its working
    // directory. The vendor's macOS default uses AppName, including the space.
    static var defaultDataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nagram Desktop/tdata", isDirectory: true)
    }

    static func resolve(dataDirectory: URL = defaultDataDirectory) -> ResolvedChannel? {
        do {
            let ci = try readFlag("ciupdates", in: dataDirectory)
            if ci == true { return ResolvedChannel(channel: .canary) }
            let beta = try readFlag("devversion", in: dataDirectory)
            return beta.map { ResolvedChannel(channel: $0 ? .beta : .stable) }
        } catch {
            return ResolvedChannel(channel: .undetermined)
        }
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
