import Foundation

/// The bounded XAR directory shared by the installer audit and version probes.
public struct FlatPackageMetadata {
    public static let headerLength = 28
    public static let maxMemberBytes = 4 << 20
    private let heap: Int
    private let toc: Data

    public struct Unreadable: Error {
        public let detail: String
    }

    public init(
        header: Data, fetch: (Int, Int) async throws -> Data
    ) async throws {
        guard header.count >= 24 else {
            throw Unreadable(detail: "short body (\(header.count) bytes)")
        }
        guard header.prefix(4) == Data("xar!".utf8) else {
            let magic = header.prefix(4).map { String(format: "%02x", $0) }.joined()
            throw Unreadable(detail: "magic=0x\(magic)")
        }
        let headerSize = Int(header.withUnsafeBytes {
            UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt16.self))
        })
        let tocLength = header.withUnsafeBytes {
            UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
        }
        // Bound the unsigned TOC length before narrowing it to an Int.
        guard tocLength > 0, tocLength <= UInt64(Self.maxMemberBytes) else {
            throw Unreadable(detail: "toc=\(tocLength)")
        }
        heap = headerSize + Int(tocLength)
        let compressed = try await fetch(headerSize, heap - 1)
        guard let toc = Inflate.zlib(compressed) else {
            throw Unreadable(detail: "toc-not-deflate")
        }
        self.toc = toc
    }

    public func member(
        named name: String, fetch: (Int, Int) async throws -> Data
    ) async throws -> Data? {
        // Every offset and length comes from the vendor's TOC. Bound both
        // before adding them or making a range request.
        guard let member = XarTOC.member(named: name, in: toc),
              (1...Self.maxMemberBytes).contains(member.length),
              member.offset >= 0,
              member.offset <= Int.max - heap - member.length else { return nil }
        let start = heap + member.offset
        let raw = try await fetch(start, start + member.length - 1)
        return member.isCompressed ? Inflate.zlib(raw) : raw
    }
}

/// The two TOC fields this needs, so the XML walk lives in one place rather than
/// inline in the reader.
enum XarTOC {
    struct Member { let offset: Int; let length: Int; let isCompressed: Bool }

    static func member(named name: String, in toc: Data) -> Member? {
        guard let doc = try? XMLDocument(data: toc) else { return nil }
        guard let nodes = try? doc.nodes(
            forXPath: "//file[name='\(name)']/data") else { return nil }
        for node in nodes {
            guard let element = node as? XMLElement,
                  let offset = Int(element.elements(forName: "offset").first?.stringValue ?? ""),
                  let length = Int(element.elements(forName: "length").first?.stringValue ?? "")
            else { continue }
            let style = element.elements(forName: "encoding").first?
                .attribute(forName: "style")?.stringValue ?? ""
            return Member(offset: offset, length: length,
                          isCompressed: style.contains("gzip") || style.contains("zlib"))
        }
        return nil
    }
}

enum Inflate {
    /// ⚠️ Read the order carefully, because the obvious reading is backwards.
    /// Apple's `NSData.CompressionAlgorithm.zlib` is **raw DEFLATE** (RFC 1951,
    /// `windowBits = -15`), NOT the RFC 1950 zlib wrapper its name suggests. xar
    /// writes the RFC 1950 form, so the FIRST call here is the raw-deflate attempt
    /// — which fails on xar's 2-byte header — and the `dropFirst(2)` fallback is
    /// what actually reads a real package. The ordering is correct; an earlier
    /// version of this comment described it as "zlib-wrapped first", which inverts
    /// what each branch does and would mislead anyone trying to simplify it.
    ///
    /// Not verbatim-verified against Apple's documentation (those pages render as
    /// SPA shells); rests on Apple's Archive-format docs plus developer-forums
    /// thread 712115, and on the round-trip the unit tests exercise both ways.
    ///
    /// Bounded: nil once the output would pass `limit`, because DEFLATE turns a
    /// few KB into gigabytes and `maxMemberBytes` only caps the input (a 4 MiB
    /// member is ~4 GiB at the ratio measured 2026-10-25).
    ///
    /// The header-skipping retry is gated on the bytes really being an RFC 1950
    /// header (method 8, `(CMF << 8 | FLG) % 31 == 0`). Without the gate, a raw
    /// stream refused for being over `limit` would be retried two bytes in, which
    /// decodes to *something* and hands the bomb back as an answer.
    static func zlib(_ data: Data, limit: Int = maxInflatedBytes) -> Data? {
        if let out = BoundedInflate.rawDeflate(data, limit: limit) { return out }
        guard data.count > 2,
              data[data.startIndex] & 0x0F == 8,
              (Int(data[data.startIndex]) << 8 | Int(data[data.startIndex + 1])) % 31 == 0
        else { return nil }
        return BoundedInflate.rawDeflate(data.dropFirst(2), limit: limit)
    }

    /// What a TOC or member may inflate to. Real ones are KB (Edge's Distribution
    /// is 716 bytes); a TOC for a very large package runs to a few MB.
    static let maxInflatedBytes = 32 << 20
}
