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
        static let chainedFixups: UInt32 = 0x8000_0034
    }

    /// The main executable prefers ARM64. A library is selected for
    /// the process loading it, including an Intel-only launcher.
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
        let cpuType: UInt32
        /// File bounds of the selected universal slice. Nil for thin images.
        let slice: FileRange?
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
            from file: FileHandle, matching names: Set<String>, symbol: ((String, Int) -> Void)? = nil
        ) -> [String: Set<String>] {
            guard let symbols else { return [:] }
            var result: [String: Set<String>] = [:]
            // N_UNDF | N_EXT
            forEachSymbol(from: file, matching: names, type: 1) { name, ordinal, index in
                guard ordinal > 0, ordinal <= symbols.libraries.count, ordinal < 0xfe else { return }
                result[name, default: []].insert(symbols.libraries[ordinal - 1])
                symbol?(name, index)
            }
            return result
        }

        /// A dlsym name in the launcher has no library ordinal. Require the
        /// target itself to define the corresponding public symbol. A string,
        /// another import or a private definition cannot establish this.
        func definitions(from file: FileHandle, matching names: Set<String>) -> Set<String>? {
            var result = Set<String>()
            // N_SECT | N_EXT
            let read = forEachSymbol(from: file, matching: names, type: 0x0f) { name, _, _ in result.insert(name) }
            // An unreadable table cannot establish that a lookup failed.
            return read ? result : nil
        }

        @discardableResult
        private func forEachSymbol(
            from file: FileHandle, matching names: Set<String>, type: UInt8, visit: (String, Int, Int) -> Void
        ) -> Bool {
            guard let symbols else { return false }
            let entries = symbols.entries, strings = symbols.strings
            guard entries.size > 0, entries.size <= 8 << 20, strings.size > 0, strings.size <= 16 << 20,
                  let table = read(file, at: entries.offset, count: Int(entries.size)),
                  table.count == entries.size,
                  let data = read(file, at: strings.offset, count: Int(strings.size)),
                  data.count == strings.size else { return false }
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
            return true
        }

        /// Resolve in-image pointers only when a caller needs the data section.
        /// File offsets include a possible fat header. VM addresses never do.
        let imageBase: UInt64?
        let chainedFixups: FileRange?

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
        let segmentIndex: Int

        public init(segment: String, name: String, range: FileRange) {
            self.init(segment: segment, name: name, range: range, address: 0, segmentIndex: 0)
        }

        init(segment: String, name: String, range: FileRange, address: UInt64, segmentIndex: Int) {
            self.segmentIndex = segmentIndex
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

    /// A damaged or unreadable image must not fall through to an unstructured
    /// version search just because its load commands could not be decoded.
    static func hasMachOHeader(_ handle: FileHandle) -> Bool? {
        guard let magic = read32(handle, at: 0, bigEndian: false) else { return nil }
        return [Magic.macho64, Magic.macho32, Magic.fat, Magic.fat64].contains(magic)
    }

    static func loadCommands(from handle: FileHandle, matching cpu: UInt32? = nil) -> LoadCommands? {
        guard var magic = read32(handle, at: 0, bigEndian: false) else { return nil }
        var slice: FileRange?
        if magic == Magic.fat || magic == Magic.fat64 {
            guard let selected = selectSlice(handle, is64BitTable: magic == Magic.fat64, matching: cpu),
                  let word = read32(handle, at: selected.offset, bigEndian: false) else { return nil }
            slice = selected
            magic = word
        }
        guard magic == Magic.macho64 || magic == Magic.macho32,
              let type = read32(handle, at: (slice?.offset ?? 0) + 4, bigEndian: false),
              cpu == nil || cpu == type else { return nil }
        return commands(handle, slice: slice, cpuType: type, is64Bit: magic == Magic.macho64)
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

    /// A requested CPU is mandatory. Only an unspecialized reader may
    /// fall back to the first architecture when ARM64 is unavailable.
    private static func selectSlice(
        _ handle: FileHandle, is64BitTable: Bool, matching cpu: UInt32?
    ) -> FileRange? {
        guard let count = read32(handle, at: 4, bigEndian: true), count > 0, count < 64,
              let length = try? handle.seekToEnd() else { return nil }
        let entrySize: UInt64 = is64BitTable ? 32 : 20
        var choice: (base: UInt64, type: UInt32)?
        for index in 0..<UInt64(count) {
            let base = 8 + index * entrySize
            guard let type = read32(handle, at: base, bigEndian: true) else { return nil }
            if type == (cpu ?? cpuTypeARM64) {
                choice = (base, type)
                break
            }
            if cpu == nil && index == 0 { choice = (base, type) }
        }
        // Validate only the selected row and its corresponding Mach header.
        guard let choice else { return nil }
        func field(_ at: UInt64) -> UInt64? {
            is64BitTable ? read64(handle, at: choice.base + at, bigEndian: true)
                : read32(handle, at: choice.base + at, bigEndian: true).map(UInt64.init)
        }
        guard let offset = field(8), let size = field(is64BitTable ? 16 : 12),
              offset >= 8 + entrySize * UInt64(count), offset <= length, size >= 28, size <= length - offset,
              read32(handle, at: offset + 4, bigEndian: false) == choice.type else { return nil }
        return FileRange(offset: offset, size: size)
    }

    // MARK: - Load commands

    private static func commands(
        _ handle: FileHandle, slice: FileRange?, cpuType: UInt32, is64Bit: Bool
    ) -> LoadCommands? {
        let sliceOffset = slice?.offset ?? 0
        // mach_header: magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds,
        // flags — plus a `reserved` word in the 64-bit variant, which is why the
        // commands start 4 bytes later there.
        let headerSize: UInt64 = is64Bit ? 32 : 28
        guard let commandCount = read32(handle, at: sliceOffset + 16, bigEndian: false),
              let commandBytes = read32(handle, at: sliceOffset + 20, bigEndian: false),
              commandBytes > 0, commandBytes <= maxLoadCommandBytes,
              headerSize + UInt64(commandBytes) <= (slice?.size ?? UInt64.max)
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
        var imageBase: UInt64?, chainedFixups: FileRange?
        var segmentIndex = 0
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
            } else if cmd == LoadCommand.chainedFixups, size >= 16,
                      let offset = region.u32(at: cursor + 8), let length = region.u32(at: cursor + 12) {
                chainedFixups = FileRange(offset: sliceOffset + UInt64(offset), size: UInt64(length))
            } else if cmd == LoadCommand.segment64,
                      let found = segmentSections(in: region, segmentAt: cursor, size: Int(size)) {
                let segment = region.cString(from: cursor + 8, upTo: cursor + 24)
                if segment == "__TEXT" { imageBase = region.u64(at: cursor + 24) }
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
                        address: section.address, segmentIndex: segmentIndex)
                    sections.append(placed)
                    // By name alone and in whichever segment holds it, as Go's own
                    // `debug/buildinfo` looks it up (`machoExe.DataStart`, Go
                    // 1.27.1). It sat in `__DATA` in every Go binary looked at.
                    if goBuildInfo == nil, section.name == "__go_buildinfo", section.offset > 0 {
                        goBuildInfo = placed.range
                    }
                }
            }
            if cmd == LoadCommand.segment64 { segmentIndex += 1 }
            cursor += Int(size)
        }
        if let slice {
            // Every offset supplied by a load command is relative to this slice.
            // A table or a file-backed section cannot extend into another CPU.
            func fits(_ range: FileRange) -> Bool {
                let offset = range.offset - slice.offset
                return offset <= slice.size && range.size <= slice.size - offset
            }
            if let (entries, strings) = symbolRanges, !fits(entries) || !fits(strings) { return nil }
            if let indirect, !fits(indirect) { return nil }
            if sections.contains(where: { $0.range.offset != 0 && !fits($0.range) }) { return nil }
        }
        return LoadCommands(cpuType: cpuType, slice: slice,
                            dylibs: names, buildSDK: BuildSDK.preferred(among: sdks),
                            goBuildInfo: goBuildInfo, sections: sections, runPaths: runPaths,
                            symbols: symbolRanges.map {
                                SymbolTable(entries: $0.0, strings: $0.1, libraries: libraries,
                                            slice: sliceOffset, indirect: indirect,
                                            stubIndex: stubIndex, stubSize: stubSize)
                            },
                            imageBase: imageBase, chainedFixups: chainedFixups)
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
    enum LoaderCall { case open, symbol, realpath, format, directory, executablePath }

    enum LoaderPath {
        case literal(String)
        case split(directory: String, image: String)
        case globalArgument
    }

    // Use addresses in the image, not offsets in a read window. The call
    // tested by a branch may belong to a different handle or chunk.
    struct LoaderLookup {
        let site: Int
        let name: String
        let requirements: [Int: Bool]
    }

    struct LoaderBinding {
        let path: LoaderPath
        let lookups: [LoaderLookup]
        var openedBeforeLookup = true
        var names: Set<String> { Set(lookups.map(\.name)) }
    }

    /// Attach each lookup to the open that returned its handle. A printed
    /// path or API name is not evidence that a launcher used either one.
    func loaderBindings(
        from file: FileHandle, imports: [Int: LoaderCall], strings: Data, constants: Data?, matching names: Set<String>
    ) -> [LoaderBinding]? {
        guard !imports.isEmpty else { return nil }
        guard let symbols, let indirect = symbols.indirect,
              let stubs = section("__TEXT", "__stubs"), let text = section("__TEXT", "__text"),
              let pool = section("__TEXT", "__cstring"), pool.range.size == strings.count,
              cpuType == 0x0100_000c || cpuType == 0x0100_0007,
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
        guard calls.values.contains(.open), calls.values.contains(.symbol) else { return nil }
        let arrays = section("__TEXT", "__const")
        func literal(_ address: Int, _ section: MachOImports.Section, _ data: Data, limit: Int) -> String? {
            guard address >= 0, UInt64(address) >= section.address else { return nil }
            let i = address - Int(section.address)
            guard i < data.count, let end = data[i..<min(i + limit, data.count)].firstIndex(of: 0), end > i else {
                return nil
            }
            return String(data: data[i..<end], encoding: .utf8)
        }
        func path(_ address: Int) -> String? {
            if let value = literal(address, pool, strings, limit: Int(PATH_MAX)) { return value }
            guard let arrays, let constants else { return nil }
            return literal(address, arrays, constants, limit: Int(PATH_MAX))
        }
        func name(_ address: Int) -> String? {
            // A plugin entry such as ShowNotes can make a later engine
            // fallback unreachable even though it is not an engine itself.
            literal(address, pool, strings, limit: 256)
        }

        // Each open is visited once. Include enough bytes on either side to
        // follow its arguments and the resulting handle across chunk seams.
        let count = Int(text.range.size), step = 256 << 10
        var result: [LoaderBinding] = []
        // Start with one group of opened libraries. An image opened
        // after a lookup may be confined to its failure path. Keep such
        // an image for ambiguity checks, never as proof of an entry.
        var sawLookup = false
        func record(_ binding: LoaderBinding?) {
            guard var binding else { return }
            binding.openedBeforeLookup = !sawLookup
            result.append(binding)
        }
        for start in stride(from: 0, to: count, by: step) {
            let upper = min(count, start + step)
            let lower = max(0, start - 256)
            let size = min(count, upper + LoaderWindow.limit + 32) - lower
            guard let code = MachOImports.read(file, at: text.range.offset + UInt64(lower), count: size),
                  code.count == size else { return nil }
            let window = LoaderWindow(code: code, base: Int(text.address) + lower, calls: calls)
            let range = (start - lower)..<(upper - lower)
            if cpuType == 0x0100_000c {
                code.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    for i in stride(from: range.lowerBound, to: range.upperBound - 3, by: 4) {
                        let word = raw.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian
                        guard word >> 26 == 0x25 else { continue }
                        switch window.armCall(word, at: i) {
                        case .symbol: sawLookup = true
                        case .open: record(window.armBinding(at: i, path: path, name: name))
                        default: break
                        }
                    }
                }
            } else {
                for i in range where code[i] == 0xe8 {
                    switch window.intelCall(at: i) {
                    case .symbol: sawLookup = true
                    case .open: record(window.intelBinding(at: i, path: path, name: name))
                    default: break
                    }
                }
            }
        }
        guard result.contains(where: { !$0.names.isDisjoint(with: names) }) else { return [] }
        return result
    }

    /// Track one returned handle through the short sequences used by desktop
    /// launchers. A lookup on a second handle never supplies names to the first.
    private struct LoaderWindow {
        static let limit = 384
        let code: Data
        let base: Int
        let calls: [Int: LoaderCall]

        func armCall(_ word: UInt32, at pc: Int) -> LoaderCall? {
            calls[base + pc + Int(Int32(bitPattern: word << 6) >> 4)]
        }

        private func armAddress(_ word: UInt32, at pc: Int) -> Int {
            let delta = (Int(Int32(bitPattern: word << 8) >> 13) << 2) | Int(word >> 29 & 3)
            return word >> 31 == 0 ? base + pc + delta : ((base + pc) & ~4095) + delta * 4096
        }

        // Literal address set up with ADR, ADRP/ADD or a register copy.
        private func argument(_ register: UInt32, before pc: Int) -> Int? {
            var reg = register
            for i in stride(from: pc - 4, through: max(pc - 24, 0), by: -4) {
                guard let op = code.u32(at: i) else { break }
                // Unoptimized Clang spills the flags before a second open.
                if op == 0xd503_201f || op & 0xffc0_03ff == 0xb900_03e1 { continue }
                if op & 0xffe0_ffe0 == 0xaa00_03e0 {
                    if op & 31 == reg { reg = op >> 16 & 31 }
                    continue
                }
                if op & 31 != reg, op & 0x7f80_0000 == 0x5280_0000 || op & 0xffc0_0000 == 0x9100_0000 { continue }
                guard op & 31 == reg, reg != 31 else { break }
                if op & 0x9f00_0000 == 0x1000_0000 { return armAddress(op, at: i) }
                if op & 0xffc0_0000 == 0x9100_0000,
                   let page = code.u32(at: i - 4), page & 0x9f00_0000 == 0x9000_0000,
                   page & 31 == op >> 5 & 31, page & 31 != 31 {
                    return armAddress(page, at: i - 4) + Int(op >> 10 & 4095)
                }
                break
            }
            return nil
        }

        // Clang can inline snprintf(buffer, size, "%s", constant). Follow
        // only contiguous load/store pairs to the exact stack argument. A
        // path passed to puts, or copied to another buffer, is unrelated.
        private func copiedString(endingAt end: Int, stack: Int, path: (Int) -> String?) -> String? {
            var source: UInt32?, first: Int?, last = 0
            for i in stride(from: end - 8, through: max(0, end - 64), by: -8) {
                guard let load = code.u32(at: i), let store = code.u32(at: i + 4),
                      store >> 5 & 31 == 31, load & 31 == store & 31 else { break }
                let rn = load >> 5 & 31
                if let source, source != rn { break }
                source = rn
                func span(_ word: UInt32) -> (offset: Int, size: Int)? {
                    switch word & 0xffc0_0000 {
                    case 0xad00_0000, 0xad40_0000: // STP/LDP Q
                        return (Int(Int32(bitPattern: word << 10) >> 25) * 16, 32)
                    case 0x3d80_0000, 0x3dc0_0000: // STR/LDR Q
                        return (Int(word >> 10 & 4095) * 16, 16)
                    case 0xf900_0000, 0xf940_0000: // STR/LDR X
                        return (Int(word >> 10 & 4095) * 8, 8)
                    case 0x3c80_0000, 0x3cc0_0000, 0xf800_0000, 0xf840_0000: // STUR/LDUR
                        guard word & 0xc00 == 0 else { return nil }
                        return (Int(Int32(bitPattern: word << 11) >> 23), word >> 24 == 0x3c ? 16 : 8)
                    default: return nil
                    }
                }
                guard load & 0x0040_0000 != 0, store & 0x0040_0000 == 0,
                      let from = span(load), let to = span(store), from.size == to.size,
                      from.size != 32 || load & 0x7c00 == store & 0x7c00,
                      from.offset >= 0, from.offset + stack == to.offset else { break }
                let upper = from.offset + from.size
                if let first, first > upper || from.offset > first { break }
                first = from.offset
                last = max(last, upper)
                if from.offset == 0, let address = argument(rn, before: i),
                   let value = path(address), value.utf8.count + 1 == last { return value }
            }
            return nil
        }

        // CBZ, CBNZ and B.cond store a signed word offset in bits 5...23.
        private func branchOffset(_ word: UInt32) -> Int {
            Int(Int32(bitPattern: word << 8) >> 13) << 2
        }

        private func isCall(_ kind: LoaderCall, at i: Int) -> Bool {
            guard let op = code.u32(at: i), op >> 26 == 0x25 else { return false }
            return armCall(op, at: i) == kind
        }

        // A successful call may jump over a failure report before its
        // returned pointer is saved. Do not walk across unrelated calls.
        private func returning(_ kind: LoaderCall, before i: Int) -> Int? {
            if isCall(kind, at: i - 4) { return i - 4 }
            // _NSGetExecutablePath reports success with zero in W0.
            // dirname and realpath return non-null pointers in X0.
            let success: UInt32 = kind == .executablePath ? 0x3400_0000 : 0xb500_0000
            if let test = code.u32(at: i - 4), test & 0xff00_001f == (success ^ 0x0100_0000),
               branchOffset(test) > 4, isCall(kind, at: i - 8) { return i - 8 }
            for j in stride(from: i - 8, through: max(4, i - 64), by: -4) {
                guard let branch = code.u32(at: j), branch & 0xff00_001f == success,
                      j + branchOffset(branch) == i, isCall(kind, at: j - 4) else { continue }
                return j - 4
            }
            return nil
        }

        private func resolvedPath(at call: Int, path: (Int) -> String?) -> String? {
            if let address = argument(0, before: call) { return path(address) }
            // Chromium constructs "%s/%s" from the executable's directory
            // and an immutable relative path. Follow both arguments at the
            // variadic stack store, and require realpath to take that buffer.
            let format = call - 12
            guard code.u32(at: call - 4) == 0xd280_0001,
                  let restore = code.u32(at: call - 8), restore & 0xffe0_ffff == 0xaa00_03e0,
                  isCall(.format, at: format), let address = argument(2, before: format), path(address) == "%s/%s"
            else { return nil }
            let buffer = restore >> 16 & 31
            guard (19...28).contains(buffer) else { return nil }
            // Only address loads and setting the size may separate the save,
            // the paired arguments, and snprintf. A second buffer is not it.
            var suffix: String?, directory: UInt32?
            for j in stride(from: format - 4, through: max(0, format - 48), by: -4) {
                guard let op = code.u32(at: j) else { return nil }
                if op == 0xd503_201f { continue }
                if op & 0xffff_83e0 == 0xa900_03e0 {
                    guard directory == nil, let address = argument(op >> 10 & 31, before: j) else { return nil }
                    suffix = path(address)
                    directory = op & 31
                    continue
                }
                if op == (0xaa00_03e0 | buffer), let directory, (19...28).contains(directory),
                   directory != buffer, let suffix, suffix.hasPrefix("../") {
                    return executableDirectory(directory, before: j) ? suffix : nil
                }
                guard op & 31 != 0, op & 31 != 31, op & 31 != buffer, op & 31 != directory,
                      op & 0x1f00_0000 == 0x1000_0000 || op & 0xffc0_0000 == 0x9100_0000 else { return nil }
            }
            return nil
        }

        private func executableDirectory(_ saved: UInt32, before end: Int) -> Bool {
            // dirname gets the same saved buffer filled by _NSGetExecutablePath.
            // Both success edges must arrive at the corresponding MOV.
            for i in stride(from: end - 4, through: max(0, end - 48), by: -4) {
                guard let op = code.u32(at: i) else { return false }
                if op == (0xaa00_03e0 | saved) {
                    guard let call = returning(.directory, before: i),
                          let source = code.u32(at: call - 4), source & 0xffe0_ffff == 0xaa00_03e0 else { return false }
                    let buffer = source >> 16 & 31
                    guard (19...28).contains(buffer), let fill = returning(.executablePath, before: call - 4),
                          let size = code.u32(at: fill - 4), size & 0xffc0_03ff == 0x9100_03e1 else { return false }
                    return code.u32(at: fill - 8) == (0xaa00_03e0 | buffer)
                }
                if op >> 26 == 0x25 { continue }
                guard op & 31 != saved, op & 0xffe0_ffe0 == 0xaa00_03e0 || op & 0xffc0_0000 == 0x9100_0000
                else { return false }
            }
            return false
        }

        // Recover the two Darwin variadic arguments stored at [SP]. Clang
        // can keep an address in a saved register across diagnostics, or
        // derive an adjacent array from the address of the first one.
        private func arrayAddress(_ register: UInt32, before pc: Int) -> Int? {
            var reg = register, offset = 0
            for i in stride(from: pc - 4, through: max(0, pc - 64), by: -4) {
                guard reg != 31, let op = code.u32(at: i) else { break }
                if op == 0xd503_201f { continue }
                if op >> 26 == 0x25 {
                    guard (19...28).contains(reg) else { break }
                    continue
                }
                if op & 0x1f00_0000 == 0x1000_0000 {
                    if op & 31 == reg { return armAddress(op, at: i) + offset }
                } else if op & 0xffc0_0000 == 0x9100_0000 {
                    if op & 31 == reg {
                        offset += Int(op >> 10 & 4095)
                        reg = op >> 5 & 31
                    }
                } else if op & 0xffe0_ffe0 == 0xaa00_03e0 {
                    if op & 31 == reg { reg = op >> 16 & 31 }
                } else { break }
            }
            return nil
        }

        private func formattedPath(before end: Int, stack: Int, path: (Int) -> String?) -> LoaderPath? {
            let call = end - 4
            guard isCall(.format, at: call), let size = code.u32(at: call - 4),
                  size & 0xffe0_001f == 0x5280_0001,
                  code.u32(at: call - 8) == (0x9100_03e0 | UInt32(stack) << 10),
                  let format = argument(2, before: call - 8), path(format) == "%s/%s",
                  let pair = code.u32(at: call - 20), pair & 0xffff_83e0 == 0xa900_03e0,
                  let root = arrayAddress(pair & 31, before: call - 20),
                  let image = arrayAddress(pair >> 10 & 31, before: call - 20),
                  let directory = path(root), let leaf = path(image),
                  directory.utf8.count + leaf.utf8.count + 2 <= Int(size >> 5 & 65535)
            else { return nil }
            return .split(directory: directory, image: leaf)
        }

        private func armPath(before pc: Int, path: (Int) -> String?) -> LoaderPath? {
            if let address = argument(0, before: pc) { return path(address).map(LoaderPath.literal) }
            // Launchers can pass a stack buffer, realpath result or an
            // incoming CEF path. Do not promote NULL or an
            // unrecognized first argument to a path found in diagnostics.
            var i = pc - 4
            if let op = code.u32(at: i), op & 0x7f80_001f == 0x5280_0001 { i -= 4 }
            guard let op = code.u32(at: i) else { return nil }
            if op & 0xffc0_03ff == 0x9100_03e0 {
                let offset = Int(op >> 10 & 4095)
                if let value = copiedString(endingAt: i, stack: offset, path: path) { return .literal(value) }
                return formattedPath(before: i, stack: offset, path: path)
            }
            // A libc++ string layout alone says nothing about its contents.
            // Never substitute a diagnostic from the constant or string pool.
            if op & 0xffff_ffe0 == 0xaa00_03e0, let previous = code.u32(at: i - 4) {
                if let call = returning(.realpath, before: i) {
                    return resolvedPath(at: call, path: path).map(LoaderPath.literal)
                }
                // A guarded argument and global handle do not identify a
                // library. The caller needs separate application evidence.
                if previous & 0xff00_001f == 0xb400_0000,
                   let store = code.u32(at: pc + 4), store & 0xffc0_001f == 0xf900_0000,
                   case .global = slot(for: store, at: pc + 4, frame: nil) { return .globalArgument }
            }
            return nil
        }

        // Normalize SP- and FP-relative accesses to one frame. If the
        // prologue is out of view, a store via either base may alias the other.
        private func frameOffset(before pc: Int) -> Int? {
            for i in stride(from: pc - 4, through: max(pc - 128, 0), by: -4) {
                guard let op = code.u32(at: i) else { break }
                if op & 0xffc0_03ff == 0x9100_03fd { return Int(op >> 10 & 4095) }
                if op == 0xd503_201f || op >> 26 == 0x25 { continue }
                // Offset stores do not update either base.
                if op & 0xffc0_0000 == 0xa900_0000 || op & 0xbfc0_0000 == 0xb900_0000
                    || op & 0xbfe0_0c00 == 0xb800_0000 { continue }
                guard op & 31 != 29, op & 31 != 31,
                      op & 0x1f00_0000 == 0x1000_0000 || op & 0xffc0_0000 == 0x9100_0000
                      || op & 0xffe0_ffe0 == 0xaa00_03e0 || op & 0x7f80_0000 == 0x5280_0000
                else { break }
            }
            return nil
        }

        private enum Slot: Hashable {
            case stack(UInt32, Int)
            case global(Int)

            func overlaps(_ other: Slot) -> Bool {
                switch (self, other) {
                case let (.stack(a, x), .stack(b, y)): a != b || abs(x - y) < 8
                case let (.global(x), .global(y)): abs(x - y) < 8
                default: false
                }
            }
        }

        private func slot(for op: UInt32, at pc: Int, frame: Int?) -> Slot? {
            let rn = op >> 5 & 31
            let offset = op & 0x0100_0000 == 0
                ? Int(Int32(bitPattern: op << 11) >> 23) : Int(op >> 10 & 4095) * 8
            if rn == 29, let frame { return .stack(31, frame + offset) }
            if rn == 29 || rn == 31 { return .stack(rn, offset) }
            // CEF stashes the dlopen result in a global next to its API
            // table. Match the address, even with different page registers.
            for j in stride(from: pc - 4, through: max(0, pc - 128), by: -4) {
                guard let word = code.u32(at: j) else { return nil }
                // A call's low bits are a displacement, not a destination
                // register. Only a saved page register survives that call.
                if word >> 26 == 0x25 {
                    guard (19...28).contains(rn) else { return nil }
                    continue
                }
                guard word & 31 == rn else { continue }
                if word & 0x9f00_0000 == 0x9000_0000 {
                    return .global(armAddress(word, at: j) + offset)
                }
                if word & 0xffc0_0000 == 0x9100_0000, let address = argument(rn, before: j + 4) {
                    return .global(address + offset)
                }
                if word & 0xffc0_0000 == 0xf900_0000 { continue }
                return nil
            }
            return nil
        }

        // Track returned function pointers through the very same moves,
        // calls and spills as the handle. A test of a different value must
        // not make a later lookup depend on this one.
        private enum Value: Equatable {
            case handle
            case lookup(Int)
        }

        private func lookupBranch(_ branch: UInt32, at pc: Int, registers: [UInt32: Value]) -> (site: Int, success: Bool)? {
            if branch & 0xfe00_0000 == 0xb400_0000,
               case .lookup(let site) = registers[branch & 31] {
                return (site, branch & 0x0100_0000 != 0)
            }
            if branch & 0xff00_001e == 0x5400_0000, let cmp = code.u32(at: pc - 4),
               cmp & 0xffff_fc1f == 0xf100_001f, case .lookup(let site) = registers[cmp >> 5 & 31] {
                return (site, branch & 1 != 0)
            }
            return nil
        }

        func armBinding(at pc: Int, path: (Int) -> String?, name: (Int) -> String?) -> LoaderBinding? {
            guard let source = armPath(before: pc, path: path) else { return nil }
            let frame = frameOffset(before: pc)
            // The same destination can be reached by several failed
            // lookups. Keep their conditions separate and cap the total work.
            var found: [LoaderLookup] = [], budget = Self.limit * 2
            var firstQuery = Int.max
            var pending = [(pc + 4, [UInt32(0): Value.handle], [Slot: Value](), [Int: Bool]())]
            while var (i, registers, slots, requirements) = pending.popLast() {
                while i < pc + Self.limit, registers.values.contains(.handle) || slots.values.contains(.handle), let op = code.u32(at: i) {
                    guard budget > 0 else { return nil }
                    budget -= 1
                    defer { i += 4 }
                    let rd = op & 31
                    // Stop before an instruction changes the frame bases.
                    if (rd == 29 || rd == 31) && op & 0xffc0_0000 == 0x9100_0000 { break }
                    if op >> 26 == 0x25 { // BL
                        let lookup = armCall(op, at: i) == .symbol
                        if registers[0] == .handle, lookup,
                           let address = argument(1, before: i), let api = name(address) {
                            found.append(LoaderLookup(site: base + i, name: api, requirements: requirements))
                        }
                        registers = registers.filter { (19...28).contains($0.key) }
                        if lookup {
                            firstQuery = min(firstQuery, i)
                            registers[0] = .lookup(base + i)
                        }
                    } else if op & 0xffc0_03ff == 0xb940_03e1 { // LDR w1, [sp, #offset]
                        registers[1] = nil
                    } else if op & 0xffe0_ffe0 == 0xaa00_03e0 { // MOV
                        guard rd != 29 else { break }
                        if rd != 31 { registers[rd] = registers[op >> 16 & 31] }
                    } else if op & 0xff80_0000 == 0xf900_0000 || op & 0xffa0_0c00 == 0xf800_0000 {
                        let key = slot(for: op, at: i, frame: frame)
                        if op & 0x0040_0000 == 0 { // STR, STUR
                            guard let key else { slots.removeAll(); continue }
                            slots = slots.filter { !$0.key.overlaps(key) }
                            slots[key] = registers[rd]
                        } else { // LDR, LDUR
                            guard rd != 29 else { break }
                            if rd != 31 { registers[rd] = key.flatMap { slots[$0] } }
                        }
                    } else if op & 0x7e00_0000 == 0x3400_0000 || op & 0xff00_0010 == 0x5400_0000 {
                        let jump = branchOffset(op)
                        if let test = lookupBranch(op, at: i, registers: registers) {
                            guard jump > 0 else { break }
                            if jump == 4 { continue }
                            if let prior = requirements[test.site] {
                                if prior == test.success { i += jump - 4 }
                                continue
                            }
                            if i + jump < pc + Self.limit {
                                requirements[test.site] = test.success
                                pending.append((i + jump, registers, slots, requirements))
                            }
                            requirements[test.site] = !test.success
                        } else {
                            // The early-return shortcut applies only to opening
                            // handles. An unrecognized test after any dlsym,
                            // even on another handle, makes fallthrough unknown.
                            guard i < firstQuery else { break }
                            guard jump > 4 && i + jump < pc + Self.limit else { continue }
                            // CBNZ/B.NE over an early error return. The test
                            // may be for the second of two required handles.
                            let cbnz = op & 0xff00_0000 == 0xb500_0000
                            let bne = op & 0xff00_001f == 0x5400_0001
                            let exits = code.u32(at: i + jump - 4).map { $0 >> 26 == 0x05 } == true
                            if cbnz && registers[rd] == .handle || (cbnz || bne) && exits { i += jump - 4 }
                        }
                    } else if op == 0xd503_201f || op == 0x1400_0001 || op & 0xffe0_0c10 == 0xfa40_0800 {
                        continue // NOP, branch to next instruction, CCMP
                    } else if op & 0x9f00_0000 == 0x9000_0000 || op & 0x9f00_0000 == 0x1000_0000
                                || op & 0xffc0_0000 == 0x9100_0000 || op & 0x7f80_0000 == 0x5280_0000
                                || op & 0xffc0_001f == 0xf100_001f {
                        guard rd != 29 else { break }
                        registers[rd] = nil
                    } else {
                        break
                    }
                }
            }
            return found.isEmpty ? nil : LoaderBinding(path: source, lookups: found)
        }

        func intelCall(at i: Int) -> LoaderCall? {
            guard let rel = code.u32(at: i + 1) else { return nil }
            return calls[base + i + 5 + Int(Int32(bitPattern: rel))]
        }

        // Recognize the small x86_64 launcher sequence, stopping on
        // unsupported instructions rather than scanning past a clobber.
        func intelBinding(at pc: Int, path: (Int) -> String?, name: (Int) -> String?) -> LoaderBinding? {
            func literal(at i: Int, register: UInt8) -> Int? {
                guard i >= 0, i + 7 <= code.count, code[i] == 0x48, code[i+1] == 0x8d,
                      code[i+2] == register, let disp = code.u32(at: i + 3) else { return nil }
                return base + i + 7 + Int(Int32(bitPattern: disp))
            }
            // Short or near JE/JNE immediately following TEST reg,reg.
            func branch(at j: Int) -> (next: Int, target: Int, success: Bool)? {
                guard j + 2 <= code.count else { return nil }
                if code[j] == 0x74 || code[j] == 0x75 {
                    return (j + 2, j + 2 + Int(Int8(bitPattern: code[j+1])), code[j] == 0x75)
                }
                guard code[j] == 0x0f, code[j+1] == 0x84 || code[j+1] == 0x85,
                      let delta = code.u32(at: j + 2) else { return nil }
                return (j + 6, j + 6 + Int(Int32(bitPattern: delta)), code[j+1] == 0x85)
            }
            // LEA path(%rip),%rdi; optional MOV $flags,%esi; CALL open.
            let lea = pc >= 5 && code[pc-5] == 0xbe ? pc - 12 : pc - 7
            guard let address = literal(at: lea, register: 0x3d), let library = path(address) else { return nil }
            var found: [LoaderLookup] = [], budget = Self.limit * 2
            var firstQuery = Int.max
            var pending = [(pc + 5, [0: Value.handle], [UInt8: Value](), [Int: Bool]())]
            while var (i, registers, slots, requirements) = pending.popLast() {
                var api: String?
                while i + 3 <= code.count, i < pc + Self.limit, registers.values.contains(.handle) || slots.values.contains(.handle) {
                    guard budget > 0 else { return nil }
                    budget -= 1
                    let rex = code[i], op = code[i+1], modRM = code[i+2]
                    if let pointer = literal(at: i, register: 0x35) { // LEA name(%rip),%rsi
                        api = name(pointer)
                        registers[6] = nil
                        i += 7
                    } else if literal(at: i, register: 0x3d) != nil {
                        registers[7] = nil
                        i += 7
                    } else if rex == 0xe8 {
                        let lookup = intelCall(at: i) == .symbol
                        if lookup, registers[7] == .handle, let api {
                            found.append(LoaderLookup(site: base + i, name: api, requirements: requirements))
                        }
                        registers = registers.filter { [3, 12, 13, 14, 15].contains($0.key) }
                        if lookup {
                            firstQuery = min(firstQuery, i)
                            registers[0] = .lookup(base + i)
                        }
                        api = nil
                        i += 5
                    } else if (0x48...0x4f).contains(rex), op == 0x85, modRM >= 0xc0 {
                        let lhs = Int(modRM >> 3 & 7) + (rex & 4 == 0 ? 0 : 8)
                        let rhs = Int(modRM & 7) + (rex & 1 == 0 ? 0 : 8)
                        i += 3
                        if lhs == rhs, case .lookup(let site) = registers[lhs], let test = branch(at: i) {
                            if let prior = requirements[site] {
                                guard test.target >= test.next else { break }
                                i = prior == test.success ? test.target : test.next
                                continue
                            }
                            guard test.target >= test.next else { break }
                            if test.target != test.next {
                                if test.target < pc + Self.limit {
                                    requirements[site] = test.success
                                    pending.append((test.target, registers, slots, requirements))
                                }
                                requirements[site] = !test.success
                            }
                            i = test.next
                        }
                    } else if (0x48...0x4f).contains(rex), op == 0x89 || op == 0x8b {
                        let reg = Int(modRM >> 3 & 7) + (rex & 4 == 0 ? 0 : 8)
                        let rm = Int(modRM & 7) + (rex & 1 == 0 ? 0 : 8)
                        if modRM >= 0xc0 {
                            let (src, dst) = op == 0x89 ? (reg, rm) : (rm, reg)
                            registers[dst] = registers[src]
                            if dst == 6 { api = nil }
                            i += 3
                        } else if modRM & 0xc0 == 0x40, rm == 5, i + 4 <= code.count {
                            let slot = code[i+3]
                            if op == 0x89 {
                                let offset = Int(Int8(bitPattern: slot))
                                slots = slots.filter { abs(Int(Int8(bitPattern: $0.key)) - offset) >= 8 }
                                slots[slot] = registers[reg]
                            } else {
                                registers[reg] = slots[slot]
                                if reg == 6 { api = nil }
                            }
                            i += 4
                        } else { break }
                    } else if (0xb8...0xbf).contains(rex) { // MOV imm32, register
                        registers[Int(rex - 0xb8)] = nil
                        if rex == 0xbe { api = nil }
                        i += 5
                    } else if rex == 0x41, (0xb8...0xbf).contains(op) { // MOV imm32, r8d...r15d
                        registers[Int(op - 0xb8) + 8] = nil
                        i += 6
                    } else if rex == 0x0f, op == 0x95, modRM >= 0xc0 { // SETNE r8
                        registers[Int(modRM & 3)] = nil
                        i += 3
                    } else if rex == 0x20, op >= 0xc0 { // AND r8, r8
                        registers[Int(op & 3)] = nil
                        i += 2
                    } else if rex == 0x80, op >= 0xf8 { i += 3 } // CMP imm8, r8
                    else if rex == 0x48, op == 0x83, modRM == 0x7d { i += 5 }
                    else if rex == 0x74 || rex == 0x75 {
                        // Only the recognized TEST/branch pair above can
                        // establish a fallback after a lookup.
                        guard i < firstQuery else { break }
                        // A short JNE over a return block ending in JMP.
                        let target = i + 2 + Int(Int8(bitPattern: op))
                        if rex == 0x75, target > i + 3, target < code.count, code[target - 2] == 0xeb {
                            i = target
                        } else { i += 2 }
                    }
                    else if rex == 0x0f, op == 0x84 || op == 0x85, i < firstQuery { i += 6 }
                    else if rex == 0x90 { i += 1 }
                    else { break }
                }
            }
            return found.isEmpty ? nil : LoaderBinding(path: .literal(library), lookups: found)
        }
    }
}
