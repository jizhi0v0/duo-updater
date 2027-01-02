import Foundation

/// The shared libraries a Mach-O executable links against, read from its load
/// commands — and, from the same pass, the SDK it was linked against (`BuildSDK`).
///
/// This exists because a bundle's *layout* can only answer half of "what is this
/// app built with". `Contents/Frameworks/Electron Framework.framework` is a fact
/// on disk; "this is an AppKit app" is not — nothing in the directory tree says
/// so. The load commands do, and they are the linker's own record rather than
/// anything we infer.
///
/// Reading load commands touches only the header region: the Mach-O header names how many bytes of load
/// commands follow (`sizeofcmds`), and that is all we fetch. A `FileHandle` is
/// used rather than `Data(contentsOf:.mappedIfSafe)` on purpose — "ifSafe" is
/// allowed to fall back to reading the whole file, and app executables here run to
/// hundreds of megabytes (Warp is 795 MB, Zed 403 MB). Two bounded reads cost the
/// same for those as for a 200 KB launcher. Only explicit symbol queries
/// read the separate symbol and string tables.
///
/// Anything unexpected — a big-endian image, a truncated header, a load-command
/// region larger than `maxLoadCommandBytes` — returns nil rather than a partial
/// answer, so a caller can distinguish "links nothing we recognize" (empty set)
/// from "could not read" (nil) and fail closed.
public enum MachOImports {

    /// Mach-O magics as they read when the first four bytes are loaded in host
    /// (little-endian) order. `fat` and `fat64` look byte-swapped because a fat
    /// header is stored big-endian on disk.
    private enum Magic {
        static let macho64: UInt32 = 0xfeed_facf
        static let macho32: UInt32 = 0xfeed_face
        static let fat: UInt32 = 0xbeba_feca
        static let fat64: UInt32 = 0xbfba_feca
    }

    /// The four load commands that name a linked dylib. `LC_REQ_DYLD` (0x8000_0000)
    /// is set on the weak/reexport/upward variants.
    private enum LoadCommand {
        static let rpath: UInt32 = 0x8000_001c
        static let symtab: UInt32 = 0x0000_0002
        static let dysymtab: UInt32 = 0x0000_000b
        static let loadDylib: UInt32 = 0x0000_000c
        static let loadWeakDylib: UInt32 = 0x8000_0018
        static let reexportDylib: UInt32 = 0x8000_001f
        static let loadUpwardDylib: UInt32 = 0x8000_0023

        static func namesADylib(_ cmd: UInt32) -> Bool {
            cmd == loadDylib || cmd == loadWeakDylib || cmd == reexportDylib || cmd == loadUpwardDylib
        }

        /// `build_version_command`: platform, minos, sdk, ntools.
        static let buildVersion: UInt32 = 0x0000_0032
        /// `version_min_command`: version, sdk. The older form, which a binary
        /// linked before `LC_BUILD_VERSION` existed carries instead — WeLink 7.53.9's
        /// main executable, checked 2026-09-15, is one.
        static let versionMinMacOSX: UInt32 = 0x0000_0024
        static let versionMinIPhoneOS: UInt32 = 0x0000_0025

        /// `segment_command_64`, followed by its `section_64` headers. Only walked
        /// for the one section `GoBuildInfo` needs; see `goBuildInfo`.
        static let segment64: UInt32 = 0x0000_0019
    }

    /// `CPU_TYPE_ARM64` — the slice we prefer inside a universal binary. DuoUpdater
    /// is arm64-only (see `App/project.yml`), so this is also the slice that would
    /// actually run here; the linked-library list is the same in every slice of a
    /// normally-built universal binary, so the preference only decides which one we
    /// pay to parse.
    private static let cpuTypeARM64: UInt32 = 0x0100_000c

    /// Refuse to read a load-command region larger than this. Real ones are a few
    /// kilobytes; a larger value means the header is corrupt or we are not looking
    /// at a Mach-O at all, and the only sane response is "cannot read".
    private static let maxLoadCommandBytes: UInt32 = 2 * 1024 * 1024

    /// The dylib install names the image at `url` links against — e.g.
    /// `/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit`,
    /// `@rpath/Sparkle.framework/Versions/B/Sparkle`.
    ///
    /// Returns nil when the file cannot be read as a Mach-O image at all.
    public static func linkedLibraries(at url: URL) -> Set<String>? {
        loadedDylibs(at: url).map { Set($0.keys) }
    }

    /// The same list with each entry's `current_version` — the version the linker
    /// recorded for the library that was linked against, which is often the only
    /// place a bundled toolkit's version survives. Qt is the case in hand: apps
    /// that ship it as frameworks carry a readable `Info.plist`, apps that ship it
    /// as `libQt6Core.6.dylib` do not, and both record `5.15.2` here.
    public static func loadedDylibs(at url: URL) -> [String: String]? {
        loadCommands(at: url)?.dylibs
    }

    /// The SDK the image at `url` was linked against. Nil when the file cannot be
    /// read as a Mach-O image, and also when it can but records no SDK — see
    /// `BuildSDK` for the one shape that does that.
    public static func buildSDK(at url: URL) -> BuildSDK? {
        loadCommands(at: url)?.buildSDK
    }

    /// Everything this reader takes out of one image's load commands, from one
    /// pass over them. The scan asks for both halves of every app, and the two
    /// accessors above each pay for the open and the two bounded reads.
    public struct LoadCommands: Sendable, Equatable {
        /// Install name → packed `current_version`, as `loadedDylibs(at:)`.
        public let dylibs: [String: String]
        public let buildSDK: BuildSDK?
        /// Where the Go toolchain's `__go_buildinfo` section sits in the file —
        /// absolute, so a fat binary's slice offset is already added. Nil for
        /// every binary Go did not link, which is nearly all of them; recorded
        /// here because the section headers are in the region this pass already
        /// holds, so finding it costs a comparison per section and no extra read.
        /// `GoBuildInfo` reads what is in it.
        public let goBuildInfo: FileRange?
        /// Every section of every 64-bit segment, in load-command order, with
        /// its place in the file. Recorded for `CLIRuntimeDetector`, whose
        /// strongest evidence is a section a packager or compiler had to write —
        /// Bun's `__BUN,__bun`, Node's `NODE_SEA`, Swift's `__swift5_entry` —
        /// and which reads one bounded section rather than a whole binary. Like
        /// `goBuildInfo`, it costs nothing but the headers already in hand.
        public let sections: [Section]
        /// LC_RPATH order decides which copy satisfies an @rpath import.
        let runPaths: [String]
        fileprivate let symbols: SymbolTable?

        /// Match only undefined external symbols and keep their library ordinal.
        /// A matching name in a string, local definition or sibling library is
        /// not an import from the selected framework.
        func imports(
            at url: URL, matching names: Set<String>, symbol: ((String, Int) -> Void)? = nil
        ) -> [String: Set<String>] {
            guard let symbols else { return [:] }
            var result: [String: Set<String>] = [:]
            // N_UNDF | N_EXT
            forEachSymbol(at: url, matching: names, type: 1) { name, ordinal, index in
                guard ordinal > 0, ordinal <= symbols.libraries.count, ordinal < 0xfe else { return }
                result[name, default: []].insert(symbols.libraries[ordinal - 1])
                symbol?(name, index)
            }
            return result
        }

        /// A dlsym name in the launcher has no library ordinal. Require the
        /// target itself to define the corresponding public symbol. A string,
        /// another import or a private definition cannot establish this.
        func definitions(at url: URL, matching names: Set<String>) -> Set<String> {
            var result = Set<String>()
            // N_SECT | N_EXT
            forEachSymbol(at: url, matching: names, type: 0x0f) { name, _, _ in result.insert(name) }
            return result
        }

        private func forEachSymbol(
            at url: URL, matching names: Set<String>, type: UInt8, visit: (String, Int, Int) -> Void
        ) {
            guard let symbols, let file = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? file.close() }
            let entries = symbols.entries, strings = symbols.strings
            guard entries.size > 0, entries.size <= 8 << 20, strings.size > 0, strings.size <= 16 << 20,
                  let table = read(file, at: entries.offset, count: Int(entries.size)),
                  table.count == entries.size,
                  let data = read(file, at: strings.offset, count: Int(strings.size)),
                  data.count == strings.size else { return }
            let limit = (names.map { $0.utf8.count }.max() ?? 0) + 1
            for offset in stride(from: 0, to: table.count, by: 16) {
                // nlist_64: n_strx, n_type, n_sect, n_desc, n_value.
                guard table[offset + 4] == type, (table[offset + 5] == 0) == (type == 1),
                      let index = table.u32(at: offset), index > 0, index < data.count else { continue }
                guard let name = data.cString(from: Int(index), upTo: min(data.count, Int(index) + limit)),
                      names.contains(name), Int(index) + name.utf8.count < data.count,
                      data[Int(index) + name.utf8.count] == 0 else { continue }
                visit(name, Int(table[offset + 7]), offset / 16)
            }
        }

        /// The section named `name` in segment `segment`, if the image has one.
        public func section(_ segment: String, _ name: String) -> Section? {
            sections.first { $0.segment == segment && $0.name == name }
        }
    }

    fileprivate struct SymbolTable: Sendable, Equatable {
        let entries: FileRange
        let strings: FileRange
        let libraries: [String]
        let slice: UInt64
        let indirect: FileRange?
        let stubIndex: UInt32
        let stubSize: UInt32
    }

    /// One `section_64` header: its segment and section names (each at most 16
    /// bytes, NUL-padded on disk) and where its bytes sit in the file.
    public struct Section: Sendable, Equatable {
        public let segment: String
        public let name: String
        /// Absolute: a fat binary's slice offset is already added. Zero for a
        /// zero-fill section, which has no bytes in the file.
        public let range: FileRange

        let address: UInt64

        public init(segment: String, name: String, range: FileRange) {
            self.init(segment: segment, name: name, range: range, address: 0)
        }

        init(segment: String, name: String, range: FileRange, address: UInt64) {
            self.address = address
            self.segment = segment
            self.name = name
            self.range = range
        }
    }

    /// A byte range of the file on disk.
    public struct FileRange: Sendable, Equatable {
        public let offset: UInt64
        public let size: UInt64

        public init(offset: UInt64, size: UInt64) {
            self.offset = offset
            self.size = size
        }
    }

    public static func loadCommands(at url: URL) -> LoadCommands? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return loadCommands(from: handle)
    }

    static func loadCommands(from handle: FileHandle) -> LoadCommands? {
        guard let magic = read32(handle, at: 0, bigEndian: false) else { return nil }

        switch magic {
        case Magic.macho64, Magic.macho32:
            return commands(handle, sliceOffset: 0, is64Bit: magic == Magic.macho64)
        case Magic.fat, Magic.fat64:
            guard let offset = preferredSliceOffset(handle, is64BitTable: magic == Magic.fat64),
                  let sliceMagic = read32(handle, at: offset, bigEndian: false),
                  sliceMagic == Magic.macho64 || sliceMagic == Magic.macho32
            else { return nil }
            return commands(handle, sliceOffset: offset, is64Bit: sliceMagic == Magic.macho64)
        default:
            // Big-endian images (PowerPC-era) and anything that is not a Mach-O.
            return nil
        }
    }

    /// Every slice's architecture, in the order the image stores them — e.g.
    /// `["x86_64", "arm64"]` for a universal binary. `Bundle.executableArchitectures`
    /// answers this for a bundle's main executable only; `duo diff` asks it of every
    /// Mach-O file in a release, helpers and dylibs included.
    ///
    /// Header reads only, like the rest of this type. Nil when the file is not a
    /// little-endian Mach-O image or a fat file of them.
    public static func architectures(at url: URL) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return architectures(from: handle)
    }

    static func architectures(from handle: FileHandle) -> [String]? {
        guard let magic = read32(handle, at: 0, bigEndian: false) else { return nil }

        func sliceName(at offset: UInt64) -> String? {
            guard let sliceMagic = read32(handle, at: offset, bigEndian: false),
                  sliceMagic == Magic.macho64 || sliceMagic == Magic.macho32,
                  let cpuType = read32(handle, at: offset + 4, bigEndian: false),
                  let subtype = read32(handle, at: offset + 8, bigEndian: false)
            else { return nil }
            return architectureName(cpuType: cpuType, subtype: subtype & 0x00ff_ffff)
        }

        switch magic {
        case Magic.macho64, Magic.macho32:
            return sliceName(at: 0).map { [$0] }
        case Magic.fat, Magic.fat64:
            // Java class files share the fat magic. The word after it is then
            // minor << 16 | major — 52 for a Java 8 class — which this bound does
            // NOT refuse; `sliceName` does, when the "slice" it points at has no
            // Mach-O magic.
            guard let count = read32(handle, at: 4, bigEndian: true), count > 0, count < 64 else { return nil }
            let entrySize: UInt64 = magic == Magic.fat64 ? 32 : 20
            var names: [String] = []
            for index in 0..<UInt64(count) {
                let base = 8 + index * entrySize
                let offset = magic == Magic.fat64
                    ? read64(handle, at: base + 8, bigEndian: true)
                    : read32(handle, at: base + 8, bigEndian: true).map(UInt64.init)
                guard let offset, let name = sliceName(at: offset) else { return nil }
                names.append(name)
            }
            return names
        default:
            return nil
        }
    }

    static func architectureName(cpuType: UInt32, subtype: UInt32) -> String {
        switch cpuType {
        case cpuTypeARM64: return subtype == 2 ? "arm64e" : "arm64"
        case 0x0100_0007: return "x86_64"
        case 0x0200_000c: return "arm64_32"
        case 7: return "i386"
        default: return String(format: "cputype 0x%x", cpuType)
        }
    }

    /// Whether `libraries` contains a link against the framework named `name`.
    /// Matches on the `<name>.framework/` path component, which is stable across
    /// the `@rpath` / absolute / versioned spellings an install name can take.
    public static func links(_ libraries: Set<String>, framework name: String) -> Bool {
        libraries.contains { $0.contains("/\(name).framework/") }
    }

    // MARK: - Fat header

    /// Byte offset of the slice to parse: arm64 when present, otherwise the first.
    private static func preferredSliceOffset(_ handle: FileHandle, is64BitTable: Bool) -> UInt64? {
        guard let count = read32(handle, at: 4, bigEndian: true), count > 0, count < 64 else { return nil }
        let entrySize: UInt64 = is64BitTable ? 32 : 20
        var first: UInt64?
        for index in 0..<UInt64(count) {
            let base = 8 + index * entrySize
            guard let cpuType = read32(handle, at: base, bigEndian: true) else { return nil }
            let offset: UInt64?
            if is64BitTable {
                offset = read64(handle, at: base + 8, bigEndian: true)
            } else {
                offset = read32(handle, at: base + 8, bigEndian: true).map(UInt64.init)
            }
            guard let offset else { return nil }
            if first == nil { first = offset }
            if cpuType == cpuTypeARM64 { return offset }
        }
        return first
    }

    // MARK: - Load commands

    private static func commands(_ handle: FileHandle, sliceOffset: UInt64, is64Bit: Bool) -> LoadCommands? {
        // mach_header: magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds,
        // flags — plus a `reserved` word in the 64-bit variant, which is why the
        // commands start 4 bytes later there.
        let headerSize: UInt64 = is64Bit ? 32 : 28
        guard let commandCount = read32(handle, at: sliceOffset + 16, bigEndian: false),
              let commandBytes = read32(handle, at: sliceOffset + 20, bigEndian: false),
              commandBytes > 0, commandBytes <= maxLoadCommandBytes
        else { return nil }

        guard let region = read(handle, at: sliceOffset + headerSize, count: Int(commandBytes)),
              region.count == Int(commandBytes)
        else { return nil }

        var names: [String: String] = [:]
        var libraries: [String] = []
        var runPaths: [String] = []
        var symbolRanges: (FileRange, FileRange)?
        var indirect: FileRange?
        var stubIndex: UInt32 = 0, stubSize: UInt32 = 0
        var sdks: [BuildSDK] = []
        var goBuildInfo: FileRange?
        var sections: [Section] = []
        var cursor = 0
        for _ in 0..<commandCount {
            guard cursor + 8 <= region.count,
                  let cmd = region.u32(at: cursor),
                  let size = region.u32(at: cursor + 4)
            else { return nil }
            // A zero or unaligned size would loop forever or walk off the end; a
            // header claiming either is not one we can trust the rest of.
            guard size >= 8, size % 4 == 0, cursor + Int(size) <= region.count else { return nil }

            if LoadCommand.namesADylib(cmd), let nameOffset = region.u32(at: cursor + 8) {
                // `dylib.name` is a `lc_str` union: an offset from the start of the
                // command to a NUL-terminated string that runs to the command's end.
                libraries.append("")
                let start = cursor + Int(nameOffset)
                let end = cursor + Int(size)
                if nameOffset >= 8, start < end, let name = region.cString(from: start, upTo: end) {
                    // dylib_command: cmd, cmdsize, name.offset, timestamp,
                    // current_version, compatibility_version — the version is a
                    // packed X.Y.Z, one byte each for Y and Z.
                    let packed = region.u32(at: cursor + 16) ?? 0
                    libraries[libraries.count - 1] = name
                    names[name] = "\(packed >> 16).\((packed >> 8) & 0xff).\(packed & 0xff)"
                }
            } else if cmd == LoadCommand.rpath, size >= 12,
                      let offset = region.u32(at: cursor + 8), offset >= 12, offset < size,
                      let path = region.cString(from: cursor + Int(offset), upTo: cursor + Int(size)) {
                runPaths.append(path)
            } else if cmd == LoadCommand.dysymtab, is64Bit, size >= 80,
                      let offset = region.u32(at: cursor + 56), let count = region.u32(at: cursor + 60) {
                indirect = FileRange(offset: sliceOffset + UInt64(offset), size: 4 * UInt64(count))
            } else if cmd == LoadCommand.symtab, is64Bit, size >= 24,
                      let symoff = region.u32(at: cursor + 8), let nsyms = region.u32(at: cursor + 12),
                      let stroff = region.u32(at: cursor + 16), let strsize = region.u32(at: cursor + 20) {
                symbolRanges = (FileRange(offset: sliceOffset + UInt64(symoff), size: 16 * UInt64(nsyms)),
                                FileRange(offset: sliceOffset + UInt64(stroff), size: UInt64(strsize)))
            } else if cmd == LoadCommand.buildVersion, size >= 24,
                      let platform = region.u32(at: cursor + 8),
                      let sdk = region.u32(at: cursor + 16) {
                if let found = BuildSDK(platformCode: platform, packed: sdk) { sdks.append(found) }
            } else if cmd == LoadCommand.versionMinMacOSX || cmd == LoadCommand.versionMinIPhoneOS,
                      size >= 16, let sdk = region.u32(at: cursor + 12) {
                let platform = cmd == LoadCommand.versionMinMacOSX
                    ? BuildSDK.Platform.macOS : BuildSDK.Platform.iOS
                if let found = BuildSDK(platform: platform, packed: sdk) { sdks.append(found) }
            } else if cmd == LoadCommand.segment64,
                      let found = segmentSections(in: region, segmentAt: cursor, size: Int(size)) {
                // A section's `offset` counts from the start of its own slice,
                // not of the file.
                for (index, section) in found.enumerated() {
                    if section.segment == "__TEXT", section.name == "__stubs" {
                        let base = cursor + 72 + index * 80
                        stubIndex = region.u32(at: base + 68) ?? 0
                        stubSize = region.u32(at: base + 72) ?? 0
                    }
                    let placed = Section(
                        segment: section.segment, name: section.name,
                        range: FileRange(offset: section.offset == 0 ? 0 : sliceOffset + section.offset,
                                         size: section.size),
                        address: section.address)
                    sections.append(placed)
                    // By name alone and in whichever segment holds it, as Go's own
                    // `debug/buildinfo` looks it up (`machoExe.DataStart`, Go
                    // 1.27.1). It sat in `__DATA` in every Go binary looked at.
                    if goBuildInfo == nil, section.name == "__go_buildinfo", section.offset > 0 {
                        goBuildInfo = placed.range
                    }
                }
            }
            cursor += Int(size)
        }
        return LoadCommands(dylibs: names, buildSDK: BuildSDK.preferred(among: sdks),
                            goBuildInfo: goBuildInfo, sections: sections, runPaths: runPaths,
                            symbols: symbolRanges.map {
                                SymbolTable(entries: $0.0, strings: $0.1, libraries: libraries,
                                            slice: sliceOffset, indirect: indirect,
                                            stubIndex: stubIndex, stubSize: stubSize)
                            })
    }

    /// One segment's section headers. Offsets are relative to the slice.
    ///
    /// `segment_command_64` is 72 bytes, `nsects` at 64; each `section_64` after
    /// it is 80 — `sectname[16]`, `segname[16]`, `addr`, `size` (u64 at 40),
    /// `offset` (u32 at 48), then alignment, relocation and flag words. A count
    /// that does not fit in the command is a header this file does not trust, and
    /// its sections are skipped rather than half-read.
    private static func segmentSections(
        in region: Data, segmentAt start: Int, size: Int
    ) -> [(segment: String, name: String, offset: UInt64, size: UInt64, address: UInt64)]? {
        let segmentHeader = 72, sectionHeader = 80
        guard size >= segmentHeader, let count = region.u32(at: start + 64),
              segmentHeader + Int(count) * sectionHeader <= size
        else { return nil }
        func name(at offset: Int) -> String {
            let from = region.index(region.startIndex, offsetBy: offset)
            let raw = region[from..<region.index(from, offsetBy: 16)].prefix { $0 != 0 }
            return String(decoding: raw, as: UTF8.self)
        }
        var found: [(segment: String, name: String, offset: UInt64, size: UInt64, address: UInt64)] = []
        for index in 0..<Int(count) {
            let section = start + segmentHeader + index * sectionHeader
            guard let address = region.u64(at: section + 32), let size = region.u64(at: section + 40),
                  let offset = region.u32(at: section + 48)
            else { continue }
            found.append((name(at: section + 16), name(at: section), UInt64(offset), size, address))
        }
        return found
    }

    // MARK: - Bounded reads

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) -> Data? {
        do {
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private static func read32(_ handle: FileHandle, at offset: UInt64, bigEndian: Bool) -> UInt32? {
        guard let data = read(handle, at: offset, count: 4), data.count == 4 else { return nil }
        let value = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return bigEndian ? value.bigEndian : value.littleEndian
    }

    private static func read64(_ handle: FileHandle, at offset: UInt64, bigEndian: Bool) -> UInt64? {
        guard let data = read(handle, at: offset, count: 8), data.count == 8 else { return nil }
        let value = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        return bigEndian ? value.bigEndian : value.littleEndian
    }
}

private extension Data {
    /// Little-endian word at a byte offset, bounds-checked. `Data` read from a
    /// `FileHandle` is always zero-indexed, but the subscript arithmetic is written
    /// against `startIndex` anyway so a sliced value could not silently misread.
    func u32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        let start = index(startIndex, offsetBy: offset)
        return self[start..<index(start, offsetBy: 4)].withUnsafeBytes {
            $0.loadUnaligned(as: UInt32.self).littleEndian
        }
    }

    func u64(at offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= count else { return nil }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self).littleEndian }
    }

    /// NUL-terminated string starting at `offset`, never reading past `limit`.
    /// An unterminated run to `limit` is still a valid `lc_str` — the pad bytes at
    /// the end of the command are the terminator.
    func cString(from offset: Int, upTo limit: Int) -> String? {
        guard offset >= 0, offset < limit, limit <= count else { return nil }
        let start = index(startIndex, offsetBy: offset)
        let end = index(startIndex, offsetBy: limit)
        let bytes = self[start..<end].prefix { $0 != 0 }
        guard !bytes.isEmpty else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension MachOImports.LoadCommands {
    enum LoaderCall { case open, symbol }

    struct LoaderArguments {
        var names = Set<String>()
        var paths = Set<String>()
    }

    /// For direct calls to the loader stubs, read the literal passed as the
    /// first argument of dlopen or the second argument of dlsym. Diagnostics
    /// can contain exactly the same strings without using them as arguments.
    func loaderArguments(
        at url: URL, imports: [Int: LoaderCall], strings: Data, constants: Data?, matching names: Set<String>
    ) -> LoaderArguments? {
        guard !imports.isEmpty, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let symbols, let indirect = symbols.indirect,
              let stubs = section("__TEXT", "__stubs"), let text = section("__TEXT", "__text"),
              let pool = section("__TEXT", "__cstring"), pool.range.size == strings.count,
              let cpu = MachOImports.read32(file, at: symbols.slice + 4, bigEndian: false),
              cpu == 0x0100_000c || cpu == 0x0100_0007,
              symbols.stubSize > 0, stubs.range.size <= 1 << 20,
              stubs.range.size % UInt64(symbols.stubSize) == 0,
              text.range.size > 0, text.range.size <= 64 << 20,
              [text, pool, stubs].allSatisfy({ $0.address < 1 << 56 && $0.range.offset > symbols.slice })
        else { return nil }

        // LC_DYSYMTAB maps each stub slot to an nlist index. Match only
        // undefined external symbols whose library ordinals were validated.
        let start = 4 * UInt64(symbols.stubIndex)
        let bytes = 4 * (stubs.range.size / UInt64(symbols.stubSize))
        guard bytes > 0, bytes <= 256 << 10, start + bytes <= indirect.size,
              let table = MachOImports.read(file, at: indirect.offset + start, count: Int(bytes)),
              table.count == bytes else { return nil }
        var calls: [Int: LoaderCall] = [:]
        for i in stride(from: 0, to: table.count, by: 4) {
            if let index = table.u32(at: i), let call = imports[Int(index)] {
                calls[Int(stubs.address) + i / 4 * Int(symbols.stubSize)] = call
            }
        }
        guard !calls.isEmpty else { return nil }
        let arrays = section("__TEXT", "__const")
        var result = LoaderArguments()
        func record(_ call: LoaderCall, _ address: Int) {
            func literal(_ section: MachOImports.Section, _ data: Data, limit: Int) -> String? {
                guard address >= 0, UInt64(address) >= section.address else { return nil }
                let i = address - Int(section.address)
                guard i < data.count, let end = data[i..<min(i + limit, data.count)].firstIndex(of: 0), end > i else {
                    return nil
                }
                return String(data: data[i..<end], encoding: .utf8)
            }
            switch call {
            case .symbol:
                if let name = literal(pool, strings, limit: 64), names.contains(name) { result.names.insert(name) }
            case .open:
                var path = literal(pool, strings, limit: Int(PATH_MAX))
                if path == nil, let arrays, let constants { path = literal(arrays, constants, limit: Int(PATH_MAX)) }
                if let path { result.paths.insert(path) }
            }
        }

        // Read a bounded window at a time. Retain the preceding five ARM
        // instructions or the remainder of an x86 LEA/MOV/CALL across a seam.
        let count = Int(text.range.size)
        let step = 256 << 10
        for start in stride(from: 0, to: count, by: step) {
            let upper = min(count, start + step)
            let lower = cpu == 0x0100_000c ? max(0, start - 20) : start
            let size = min(count, upper + (cpu == 0x0100_0007 ? 16 : 0)) - lower
            guard let code = MachOImports.read(file, at: text.range.offset + UInt64(lower), count: size),
                  code.count == size else { return nil }
            let base = Int(text.address) + lower
            if cpu == 0x0100_000c {
                code.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    for i in stride(from: max(4, start - lower), to: upper - lower - 3, by: 4) {
                        let bl = raw.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian
                        guard bl >> 26 == 0x25,
                              let call = calls[base + i + Int(Int32(bitPattern: bl << 6) >> 4)] else { continue }
                        // Follow the argument through register copies and linker NOPs.
                        // Accept ADR, or ADRP/ADD loading a C-string address.
                        var reg: UInt32 = call == .open ? 0 : 1
                        for j in stride(from: i - 4, through: max(i - 16, 0), by: -4) {
                            guard let op = code.u32(at: j) else { break }
                            if op == 0xd503_201f { continue }
                            // MOVZ often sets the other argument (dlopen flags).
                            if op & 0x7f80_0000 == 0x5280_0000, op & 31 != reg { continue }
                            if op & 0xffe0_ffe0 == 0xaa00_03e0 {
                                if op & 31 == reg { reg = op >> 16 & 31 }
                                continue
                            }
                            guard op & 31 == reg, reg != 31 else { break }
                            func distance(_ insn: UInt32) -> Int {
                                (Int(Int32(bitPattern: insn << 8) >> 13) << 2) | Int(insn >> 29 & 3)
                            }
                            if op & 0x9f00_0000 == 0x1000_0000 {
                                record(call, base + j + distance(op))
                            } else if op & 0xffc0_0000 == 0x9100_0000,
                                      let page = code.u32(at: j - 4), page & 0x9f00_0000 == 0x9000_0000,
                                      page & 31 == op >> 5 & 31, page & 31 != 31 {
                                record(call, ((base + j - 4) & ~4095) + distance(page) * 4096 + Int(op >> 10 & 4095))
                            }
                            break
                        }
                    }
                }
            } else {
                // RIP-relative LEA into RDI or RSI, optional flag/handle setup,
                // then a relative CALL to the corresponding stub.
                let end = min(upper - lower, code.count - 11)
                for i in 0..<max(0, end) where code[i] == 0x48 {
                    guard code[i + 1] == 0x8d, let disp = code.u32(at: i + 3) else { continue }
                    let call: LoaderCall
                    var j = i + 7
                    switch code[i + 2] {
                    case 0x35:
                        call = .symbol
                        if code[j] & 0xfb == 0x48, code[j + 1] == 0x89, code[j + 2] & 0xc7 == 0xc7 { j += 3 }
                    case 0x3d:
                        call = .open
                        if code[j] == 0xbe { j += 5 }
                    default: continue
                    }
                    guard j < code.count, code[j] == 0xe8, let rel = code.u32(at: j + 1),
                          calls[base + j + 5 + Int(Int32(bitPattern: rel))] == call else { continue }
                    record(call, base + i + 7 + Int(Int32(bitPattern: disp)))
                }
            }
        }
        return result
    }
}
