import Foundation
import Synchronization

/// A source browser can carry both crate paths and Rust type names. Require the
/// compiler's references to those paths too. This is the layout observed in
/// stripped 64-bit rustc images, not a stable ABI. Unknown layouts give no proof.
enum RustSourceLocations {
    /// dyld's chained_ptr_64_rebase has a 36-bit target, high8, seven reserved
    /// bits, a 12-bit next link and a bind bit. Only untagged rebases into our
    /// own C strings are useful here. Format 6 counts from the image base.
    private enum Pointers {
        case absolute, chainedAddress, chainedOffset

        static func read(_ commands: MachOImports.LoadCommands, segment index: Int, from file: FileHandle) -> Self? {
            guard let fixups = commands.chainedFixups else { return .absolute }
            // dyld_chained_fixups_header -> starts_in_image -> starts_in_segment.
            // The format precedes the variable-length page table.
            guard fixups.size >= 28,
                  let header = CLIRuntimeDetector.readBytes(from: file, fixups.offset, Int(min(fixups.size, 65536)))
            else { return nil }
            return header.withUnsafeBytes { bytes -> Self? in
                func word(_ offset: Int) -> Int {
                    Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian)
                }
                let starts = word(4)
                guard word(0) == 0, starts >= 28, starts + 8 + 4 * index <= bytes.count,
                      index < word(starts) else { return nil }
                let entry = word(starts + 4 + 4 * index)
                guard entry > 0, starts + entry + 8 <= bytes.count else { return nil }
                switch bytes.loadUnaligned(fromByteOffset: starts + entry + 6, as: UInt16.self).littleEndian {
                case 2: return .chainedAddress
                case 6: return .chainedOffset
                default: return nil
                }
            }
        }

        func target(_ pointer: UInt64) -> UInt64? {
            if self == .absolute { return pointer }
            guard pointer & 0x8007_fff0_0000_0000 == 0 else { return nil }
            return pointer & 0x0000_000f_ffff_ffff
        }
    }

    typealias Marker = AppRuntimeDetector.BinaryMarker

    /// Never retain a handle or file contents between scans. A new file at
    /// the same path, even with a matching timestamp, needs a fresh proof.
    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let length: off_t
        let changed: Int
        let nanos: Int

        init?(_ file: FileHandle) {
            var value = stat()
            guard fstat(file.fileDescriptor, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
            device = value.st_dev
            inode = value.st_ino
            length = value.st_size
            changed = value.st_ctimespec.tv_sec
            nanos = value.st_ctimespec.tv_nsec
        }

        func stillAt(_ url: URL) -> Bool {
            var value = stat()
            return stat(url.path, &value) == 0 && value.st_dev == device && value.st_ino == inode
                && value.st_size == length && value.st_ctimespec.tv_sec == changed
                && value.st_ctimespec.tv_nsec == nanos
        }
    }

    private struct Proof {
        let identity: Identity
        let candidates: Set<Marker>
        let crates: Set<Marker>
    }

    private static let cache = Mutex<[String: Proof]>([:])

    static func confirmed(
        at url: URL, candidates: Set<Marker>, constants: AppRuntimeDetector.ConstantReader?,
        legacyTauri: () -> Bool
    ) -> Set<Marker> {
        guard !candidates.isDisjoint(with: [.gpui, .egui, .nshCore, .tauri]),
              let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let identity = Identity(file) else { return [] }

        // The scan's string-table pass is only a prefilter. Load commands,
        // WebKit, implementation names, paths, fixups and records all come
        // from this descriptor. A supplied filter can veto but never add one.
        let extra = constants?(url)
        let proof: Proof
        if let hit = cache.withLock({ $0[url.path] }), hit.identity == identity {
            proof = hit
        } else {
            guard let result = read(file, identity: identity), identity == Identity(file) else { return [] }
            proof = result
            if !proof.crates.isEmpty {
                cache.withLock {
                    if $0.count >= 128 { $0.removeAll(keepingCapacity: true) }
                    $0[url.path] = proof
                }
            }
        }
        // A replaced file can add a conflicting UI, a higher-priority runner
        // or an incomplete Tauri backend. Never decide from a partial set.
        guard proof.candidates.isSubset(of: candidates) else { return [] }
        var crates = proof.crates
        if constants != nil {
            for (marker, value) in implementations where crates.contains(marker) {
                if !RuntimeComposition.contains(extra ?? Data(), value.rawValue) { crates.remove(marker) }
            }
        }
        if crates.contains(.tauri), !crates.contains(.tauriWry),
           proof.candidates.contains(.tauriWry) || !legacyTauri() {
            crates.remove(.tauri)
        }
        return identity.stillAt(url) ? crates : []
    }

    private static let implementations: [Marker: AppRuntimeDetector.RustConstant] = [
        .gpui: .gpui, .egui: .egui, .nshPlatform: .nsh,
    ]

    private static func read(_ file: FileHandle, identity: Identity) -> Proof? {
        guard let commands = MachOImports.loadCommands(from: file),
              let strings = commands.section("__TEXT", "__cstring"),
              strings.range.offset > 0, strings.range.size > 0,
              strings.range.size <= AppRuntimeDetector.cstringLimit,
              // Older deployment layouts place these same records in __DATA.
              let locations = commands.section("__DATA_CONST", "__const") ?? commands.section("__DATA", "__const"),
              let base = commands.imageBase, strings.address >= base,
              locations.range.offset > 0, locations.range.size >= 24,
              locations.range.size <= AppRuntimeDetector.cstringLimit,
              let pointers = Pointers.read(commands, segment: locations.segmentIndex, from: file),
              let names = CLIRuntimeDetector.readBytes(from: file, strings.range.offset, Int(strings.range.size))
        else { return nil }

        let candidates = names.withUnsafeBytes(Marker.found).subtracting([.bloodWindow, .bloodRuntime])
        var pending = candidates
        if !MachOImports.links(Set(commands.dylibs.keys), framework: "WebKit") {
            pending.subtract([.tauri, .tauriWry])
        }
        for (marker, value) in implementations where pending.contains(marker) {
            guard let section = commands.section("__TEXT", "__const"),
                  AppRuntimeDetector.containsConstant(in: file, section: section.range, value: value)
            else { pending.remove(marker); continue }
        }
        guard !pending.isEmpty else { return nil }
        let records = locations.range
        guard let end = try? file.seekToEnd(), records.offset <= end, records.size <= end - records.offset,
              (try? file.seek(toOffset: records.offset)) != nil else { return nil }
        let start = pointers == .chainedOffset ? strings.address - base : strings.address
        // Location in these images is (&str { data, byte length }, u32 line,
        // u32 column). Each crate must independently own its records. Tauri's
        // Wry runtime often concentrates all but one location in src/lib.rs.
        var lines: [Data: UInt32] = [:]
        var confirmed: [Marker: Set<String>] = [:]
        let needles = pending.map { ($0, Array($0.rawValue.utf8)) }
        let complete = names.withUnsafeBytes { (paths: UnsafeRawBufferPointer) in
            let size = UInt64(paths.count)
            // A record crossing a chunk boundary starts 8 or 16 bytes before it.
            return ExecutableBytes.forEachChunk(
                ofDescriptor: file.fileDescriptor, overlap: 16,
                chunkSize: min(Int(records.size), 64 << 10), length: Int(records.size)
            ) { bytes, _, _ in
                for i in stride(from: 0, through: bytes.count - 24, by: 8) {
                    let raw = bytes.loadUnaligned(fromByteOffset: i, as: UInt64.self).littleEndian
                    guard let address = pointers.target(raw), address >= start, address - start < size else { continue }
                    let offset = Int(address - start)
                    let length = bytes.loadUnaligned(fromByteOffset: i + 8, as: UInt64.self).littleEndian
                    guard length > 3, length < PATH_MAX, length < paths.count - offset,
                          offset == 0 || paths[offset - 1] == 0, paths[offset + Int(length)] == 0 else { continue }
                    let line = bytes.loadUnaligned(fromByteOffset: i + 16, as: UInt32.self).littleEndian
                    let column = bytes.loadUnaligned(fromByteOffset: i + 20, as: UInt32.self).littleEndian
                    guard line > 0, column > 0 else { continue }
                    let range = offset..<(offset + Int(length))
                    let path = UnsafeRawBufferPointer(rebasing: paths[range.lowerBound...range.upperBound])
                    for (marker, needle) in needles where pending.contains(marker) {
                        guard memmem(path.baseAddress!, path.count, needle, needle.count) != nil,
                              !paths[range].contains(0), String(bytes: paths[range], encoding: .utf8) != nil,
                              let source = AppRuntimeDetector.crateSource(path, marker.rawValue) else { continue }
                        // Core-only packages need versioned Cargo locations on
                        // this descriptor. A version elsewhere in the file or
                        // remembered for another executable cannot supply one.
                        if marker == .tauri, !candidates.contains(.tauriWry), !source.versioned { continue }
                        let key = Data(paths[range])
                        if let first = lines[key] {
                            guard first != line else { continue }
                            confirmed[marker, default: []].insert(source.file)
                            if confirmed[marker]?.count == (marker == .tauriWry ? 1 : 2) {
                                pending.remove(marker)
                                if pending.isEmpty { return false }
                            }
                        } else {
                            lines[key] = line
                        }
                    }
                }
                return true
            }
        }
        guard complete else { return nil }
        return Proof(identity: identity, candidates: candidates, crates: Set(needles.map { $0.0 }).subtracting(pending))
    }
}
