import Foundation

/// A source browser can carry both crate paths and Rust type names. Require the
/// compiler's references to those paths too. This is the layout observed in
/// stripped 64-bit rustc images, not a stable ABI. Unknown layouts give no proof.
enum RustSourceLocations {
    /// dyld's chained_ptr_64_rebase has a 36-bit target, high8, seven reserved
    /// bits, a 12-bit next link and a bind bit. Only untagged rebases into our
    /// own C strings are useful here. Format 6 counts from the image base.
    private enum Pointers {
        case absolute, chainedAddress, chainedOffset

        static func read(_ commands: MachOImports.LoadCommands, segment index: Int, at url: URL) -> Self? {
            guard let fixups = commands.chainedFixups else { return .absolute }
            // dyld_chained_fixups_header -> starts_in_image -> starts_in_segment.
            // The format precedes the variable-length page table.
            guard fixups.size >= 28,
                  let header = CLIRuntimeDetector.readBytes(url, fixups.offset, Int(min(fixups.size, 65536)))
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

    static func confirm(_ crate: String, at url: URL) -> Bool {
        guard let commands = MachOImports.loadCommands(at: url),
              let strings = commands.section("__TEXT", "__cstring"),
              // Older deployment layouts place these same records in __DATA.
              let locations = commands.section("__DATA_CONST", "__const") ?? commands.section("__DATA", "__const"),
              let base = commands.imageBase, strings.address >= base,
              locations.range.offset > 0, locations.range.size >= 24,
              locations.range.size <= AppRuntimeDetector.cstringLimit,
              let pointers = Pointers.read(commands, segment: locations.segmentIndex, at: url),
              let names = AppRuntimeDetector.cstrings(at: url, commands: commands),
              let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        let records = locations.range
        guard let end = try? file.seekToEnd(), records.offset <= end, records.size <= end - records.offset,
              (try? file.seek(toOffset: records.offset)) != nil else { return false }
        let start = pointers == .chainedOffset ? strings.address - base : strings.address
        // Location in these images is (&str { data, byte length }, u32 line,
        // u32 column). One incidental string reference, or the same line twice,
        // is insufficient. Require two distinct lines in each of two files.
        var lines: [Data: UInt32] = [:]
        var confirmed = Set<Data>()
        let needle = Array(crate.utf8)
        let complete = names.withUnsafeBytes { (paths: UnsafeRawBufferPointer) in
            // A record crossing a chunk boundary starts 8 or 16 bytes before
            // it. Stop as soon as we have the two independent confirmations.
            ExecutableBytes.forEachChunk(
                ofDescriptor: file.fileDescriptor, overlap: 16,
                chunkSize: min(Int(records.size), 64 << 10), length: Int(records.size)
            ) { bytes, _, _ in
                for i in stride(from: 0, through: bytes.count - 24, by: 8) {
                    let raw = bytes.loadUnaligned(fromByteOffset: i, as: UInt64.self).littleEndian
                    guard let address = pointers.target(raw), address >= start,
                          address - start < paths.count else { continue }
                    let offset = Int(address - start)
                    let length = bytes.loadUnaligned(fromByteOffset: i + 8, as: UInt64.self).littleEndian
                    guard length > needle.count, length < PATH_MAX, length < paths.count - offset,
                          offset == 0 || paths[offset - 1] == 0, paths[offset + Int(length)] == 0 else { continue }
                    let line = bytes.loadUnaligned(fromByteOffset: i + 16, as: UInt32.self).littleEndian
                    let column = bytes.loadUnaligned(fromByteOffset: i + 20, as: UInt32.self).littleEndian
                    guard line > 0, column > 0 else { continue }
                    let range = offset..<(offset + Int(length))
                    let path = UnsafeRawBufferPointer(rebasing: paths[range.lowerBound...range.upperBound])
                    guard memmem(path.baseAddress!, path.count, needle, needle.count) != nil,
                          !paths[range].contains(0), AppRuntimeDetector.containsCratePath(path, crate),
                          String(bytes: paths[range], encoding: .utf8) != nil else { continue }
                    let key = Data(paths[range])
                    if let first = lines[key] {
                        if first != line { confirmed.insert(key) }
                        if confirmed.count == 2 { return false }
                    } else {
                        lines[key] = line
                    }
                }
                return true
            }
        }
        return complete && confirmed.count == 2
    }
}
