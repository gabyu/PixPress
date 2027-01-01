import Foundation

/// Tells a cut-off image file (stalled download, copy in progress) from a whole one by its structure.
/// Needed because ImageIO decodes the first part of such files without any error or status.
public enum FileCompleteness {
    /// false only when the format says there should be more bytes. Formats not listed here (TIFF, raw
    /// JPEG XL, WebP v2) return true: their decoders refuse partial files.
    public static func isComplete(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            let b = Bytes(raw)
            if b.starts(with: [0xFF, 0xD8]) { return jpeg(b) }
            if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return png(b) }
            if b.starts(with: Array("GIF8".utf8)) { return gif(b) }
            if b.starts(with: Array("RIFF".utf8)) { return b.count >= 12 && 8 + b.le32(4) <= b.count }
            if b.starts(with: Array("BM".utf8)) { return b.count >= 6 && b.le32(2) <= b.count }
            if b.starts(with: Array("qoif".utf8)) {
                return b.count >= 22 && (1...8).allSatisfy { b[b.count - $0] == ($0 == 1 ? 1 : 0) }
            }
            if b.matches(Array("ftyp".utf8), at: 4) || b.matches(Array("JXL ".utf8), at: 4) { return boxes(b) }
            return true
        }
    }

    private struct Bytes {
        let raw: UnsafeRawBufferPointer
        init(_ raw: UnsafeRawBufferPointer) { self.raw = raw }
        var count: Int { raw.count }
        subscript(i: Int) -> UInt8 { raw[i] }
        func matches(_ s: [UInt8], at i: Int) -> Bool { i + s.count <= count && s.indices.allSatisfy { raw[i + $0] == s[$0] } }
        func starts(with s: [UInt8]) -> Bool { matches(s, at: 0) }
        func be32(_ i: Int) -> Int { (0..<4).reduce(0) { $0 << 8 | Int(raw[i + $1]) } }
        func le32(_ i: Int) -> Int { (0..<4).reversed().reduce(0) { $0 << 8 | Int(raw[i + $1]) } }
    }

    /// Skip the header segments (an embedded thumbnail has its own end marker), then look for the end marker.
    private static func jpeg(_ b: Bytes) -> Bool {
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF {
            if b[i + 1] == 0xFF { i += 1; continue }  // fill byte
            let isScan = b[i + 1] == 0xDA
            i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
            if isScan { break }
        }
        while i + 1 < b.count {
            if b[i] == 0xFF, b[i + 1] == 0xD9 { return true }
            i += 1
        }
        return false
    }

    private static func png(_ b: Bytes) -> Bool {
        var i = 8
        while i + 12 <= b.count {
            let end = i + 12 + b.be32(i)
            if b.matches(Array("IEND".utf8), at: i + 4) { return end <= b.count }
            i = end
        }
        return false
    }

    /// Walk the blocks: a cut-off animation still decodes, with fewer frames. Some old files lack the end marker,
    /// so ending exactly after an image is fine too.
    private static func gif(_ b: Bytes) -> Bool {
        func tableSize(_ flags: UInt8) -> Int { flags & 0x80 != 0 ? 3 << (Int(flags & 7) + 1) : 0 }
        /// Index after a chain of sub-blocks, nil when it runs past the end.
        func skipBlocks(_ start: Int) -> Int? {
            var i = start
            while i < b.count {
                if b[i] == 0 { return i + 1 }
                i += 1 + Int(b[i])
            }
            return nil
        }
        guard b.count >= 13 else { return false }
        var i = 13 + tableSize(b[10]), images = 0
        while i < b.count {
            let next: Int?
            switch b[i] {
            case 0x21: next = skipBlocks(i + 2)
            case 0x2C:
                guard i + 10 < b.count else { return false }
                next = skipBlocks(i + 10 + tableSize(b[i + 9]) + 1)
                images += 1
            default: return images > 0  // the end marker, or data after the last image
            }
            guard let next else { return false }
            i = next
        }
        return i == b.count && images > 0
    }

    /// HEIC, AVIF and JPEG XL containers: every box must fit in the file.
    private static func boxes(_ b: Bytes) -> Bool {
        var i = 0
        while i < b.count {
            guard i + 8 <= b.count else { return false }
            var size = b.be32(i)
            if size == 0 { return true }  // runs to the end of the file, whatever that is
            if size == 1 {
                guard i + 16 <= b.count, b.be32(i + 8) == 0 else { return false }
                size = b.be32(i + 12)
            }
            guard size >= 8 else { return true }  // not a box: trailing data
            i += size
        }
        return i == b.count
    }
}
