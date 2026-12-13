import Foundation

/// Install and stash verification both compare SHA-512 in base64.
enum SHA512Checksum {
    static func base64(fromHex checksum: String) -> String? {
        guard checksum.count == 128, checksum.allSatisfy(\.isHexDigit) else { return nil }
        var bytes = Data()
        var index = checksum.startIndex
        while index != checksum.endIndex {
            let end = checksum.index(index, offsetBy: 2)
            guard let byte = UInt8(checksum[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        return bytes.base64EncodedString()
    }
}
