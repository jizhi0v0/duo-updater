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

    typealias Identity = RuntimeImage.Identity

    private struct Proof {
        let identity: Identity
        let candidates: Set<Marker>
        let crates: Set<Marker>
        // nil means the badge was conclusive before the version was known.
        // Only a complete version search can return .absent.
        let tauriVersion: RuntimeVersion.Probe?
    }

    private static let cache = Mutex<[String: Proof]>([:])

    /// Detection and the detail view must use the same core records, including
    /// when the version is unknown. A Wry backend can have a different version.
    static func tauriVersion(in image: RuntimeImage) -> RuntimeVersion.Probe {
        guard let answer = proof(for: image, resolvingVersion: true)?.tauriVersion,
              image.isCurrent else { return .unreadable }
        return answer
    }

    private static func proof(for image: RuntimeImage, resolvingVersion: Bool) -> Proof? {
        let path = image.url.path
        if let hit = cache.withLock({ $0[path] }), hit.identity == image.identity,
           !resolvingVersion || hit.tauriVersion != nil { return hit }
        guard let proof = read(image, resolvingVersion: resolvingVersion), image.isCurrent else { return nil }
        if !proof.crates.isEmpty {
            cache.withLock {
                // A concurrent list scan must not displace a completed detail read.
                if let hit = $0[path], hit.identity == image.identity, hit.tauriVersion != nil { return }
                if $0.count >= 128 { $0.removeAll(keepingCapacity: true) }
                $0[path] = proof
            }
        }
        return proof
    }

    static func confirmed(
        in image: RuntimeImage?, candidates: Set<Marker>, constants: AppRuntimeDetector.ConstantReader?,
        legacyTauri: (RuntimeImage) -> Bool
    ) -> Set<Marker> {
        guard let image, !candidates.isDisjoint(with: [.gpui, .egui, .nshCore, .tauri]) else { return [] }
        // The scan's string-table pass is only a prefilter. Load commands,
        // WebKit, implementation names, paths, fixups and records all come
        // from this descriptor. A supplied filter can veto but never add one.
        let extra = constants?(image.url)
        guard let proof = proof(for: image, resolvingVersion: false) else { return [] }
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
           proof.candidates.contains(.tauriWry) || !legacyTauri(image) {
            crates.remove(.tauri)
        }
        return image.isCurrent ? crates : []
    }

    private static let implementations: [Marker: AppRuntimeDetector.RustConstant] = [
        .gpui: .gpui, .egui: .egui, .nshPlatform: .nsh,
    ]

    private static func read(_ image: RuntimeImage, resolvingVersion: Bool) -> Proof? {
        let file = image.file
        guard let commands = image.commands,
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
        // Two distinct core files must agree. Never use a version from
        // another crate, an unrelated string or the first of multiple builds.
        var tauriFiles: [String?: Set<String>] = [:]
        var verifiedCoreOffsets = Set<Int>()
        // With a Wry backend, a second qualifying core build can change only
        // the version, not the badge. Legacy packages need a unique version
        // even during detection. Still require every other candidate's proof.
        let deferVersion = !resolvingVersion && candidates.contains(.tauriWry)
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
                    if verifiedCoreOffsets.contains(offset) { continue }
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
                        if marker == .tauri, !candidates.contains(.tauriWry), source.version == nil { continue }
                        let key = Data(paths[range])
                        if let first = lines[key] {
                            guard first != line else { continue }
                            if marker == .tauri {
                                tauriFiles[source.version, default: []].insert(source.file)
                                verifiedCoreOffsets.insert(offset)
                                if deferVersion, tauriFiles[source.version]?.count == 2 {
                                    pending.remove(.tauri)
                                    if pending.isEmpty { return false }
                                }
                                continue
                            }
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
        let versions = tauriFiles.filter { $0.value.count >= 2 }.keys
        if !versions.isEmpty { pending.remove(.tauri) }
        let version = versions.count == 1 ? versions.first ?? nil : nil
        return Proof(identity: image.identity, candidates: candidates,
                     crates: Set(needles.map { $0.0 }).subtracting(pending),
                     tauriVersion: deferVersion && !versions.isEmpty ? nil : version.map(RuntimeVersion.Probe.found) ?? .absent)
    }
}
