import Foundation

extension EncoderSettings {
    /// The main quality knob (0-100) for codecs that have one in lossy mode.
    /// `nil` for lossless settings, OxiPNG, GIF and QOI, where target size does not apply.
    public var quality: Int? {
        get {
            switch self {
            case .mozjpeg(let o): o.quality
            case .webp(let o): o.lossless ? nil : Int(o.quality.rounded())
            case .avif(let o): o.lossless ? nil : o.quality
            case .jxl(let o): o.quality >= 100 ? nil : Int(o.quality.rounded())
            case .wp2(let o): o.quality >= 100 ? nil : Int(o.quality.rounded())
            case .oxipng, .gif, .qoi: nil
            }
        }
    }

    /// A copy with the quality knob set (ignored where `quality` is nil).
    public func withQuality(_ q: Int) -> EncoderSettings {
        let q = min(max(q, 0), 100)
        switch self {
        case .mozjpeg(var o): o.quality = q; return .mozjpeg(o)
        case .webp(var o) where !o.lossless: o.quality = Float(q); return .webp(o)
        case .avif(var o) where !o.lossless: o.quality = q; return .avif(o)
        // JPEG XL treats 100 as lossless; keep the search lossy.
        case .jxl(var o) where o.quality < 100: o.quality = Float(min(q, 99)); return .jxl(o)
        case .wp2(var o) where o.quality < 100: o.quality = Float(min(q, 99)); return .wp2(o)
        default: return self
        }
    }

    public var supportsTargetSize: Bool { quality != nil }
}

/// Finds the highest quality whose output fits a byte budget (binary search, ~7 encodes).
public enum QualitySearch {
    public struct Outcome<Output> {
        public let quality: Int
        public let output: Output
        public let size: Int
        /// False when even the lowest quality is over budget; `output` is then that smallest attempt.
        public let fits: Bool
    }

    public static func best<Output>(
        range: ClosedRange<Int> = 0...100,
        targetBytes: Int,
        encode: (Int) throws -> (output: Output, size: Int)
    ) throws -> Outcome<Output> {
        var lo = range.lowerBound, hi = range.upperBound
        var best: Outcome<Output>?
        var smallest: Outcome<Output>?
        while lo <= hi {
            try Task.checkCancellation()
            let mid = (lo + hi) / 2
            let attempt = try encode(mid)
            if smallest == nil || attempt.size < smallest!.size {
                smallest = Outcome(quality: mid, output: attempt.output, size: attempt.size, fits: false)
            }
            if attempt.size <= targetBytes {
                best = Outcome(quality: mid, output: attempt.output, size: attempt.size, fits: true)
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        if let best { return best }
        // Nothing fit: make sure the lowest quality was tried and return it.
        if smallest?.quality != range.lowerBound {
            let attempt = try encode(range.lowerBound)
            return Outcome(quality: range.lowerBound, output: attempt.output, size: attempt.size,
                           fits: attempt.size <= targetBytes)
        }
        return smallest!
    }
}
