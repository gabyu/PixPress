import CPixCodecs
import Foundation

/// How "Reduce palette" maps pixels onto the palette.
public enum DitherMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case none
    case floydSteinberg, stucki, atkinson
    case bayer2, bayer4, bayer8, random
    case halftone
    case latticeBoltzmann

    public var id: String { rawValue }

    public enum Group: String, CaseIterable, Sendable, Identifiable {
        case plain = "None"
        case errorDiffusion = "Error diffusion"
        case ordered = "Ordered and noise"
        case halftone = "Halftone"
        case physics = "Lattice-Boltzmann"
        public var id: String { rawValue }
    }

    public var displayName: String {
        switch self {
        case .none: "None"
        case .floydSteinberg: "Floyd–Steinberg"
        case .stucki: "Stucki"
        case .atkinson: "Atkinson"
        case .bayer2: "Bayer 2×2"
        case .bayer4: "Bayer 4×4"
        case .bayer8: "Bayer 8×8"
        case .random: "Random noise"
        case .halftone: "Halftone dots"
        case .latticeBoltzmann: "Lattice-Boltzmann"
        }
    }

    public var group: Group {
        switch self {
        case .none: .plain
        case .floydSteinberg, .stucki, .atkinson: .errorDiffusion
        case .bayer2, .bayer4, .bayer8, .random: .ordered
        case .halftone: .halftone
        case .latticeBoltzmann: .physics
        }
    }

    public static func modes(in group: Group) -> [DitherMode] { allCases.filter { $0.group == group } }

    /// Modes with a 0-1 strength slider.
    public var hasAmount: Bool { self != .none && self != .latticeBoltzmann }

    /// What the amount slider means, for its label.
    public var amountLabel: String {
        switch self {
        case .floydSteinberg, .stucki, .atkinson: "Error strength"
        case .bayer2, .bayer4, .bayer8, .random, .halftone: "Spread"
        default: "Amount"
        }
    }

    var cValue: Int32 {
        switch self {
        case .none: Int32(PIX_DITHER_NONE.rawValue)
        case .floydSteinberg: Int32(PIX_DITHER_FLOYD_STEINBERG.rawValue)
        case .stucki: Int32(PIX_DITHER_STUCKI.rawValue)
        case .atkinson: Int32(PIX_DITHER_ATKINSON.rawValue)
        case .bayer2: Int32(PIX_DITHER_BAYER2.rawValue)
        case .bayer4: Int32(PIX_DITHER_BAYER4.rawValue)
        case .bayer8: Int32(PIX_DITHER_BAYER8.rawValue)
        case .random: Int32(PIX_DITHER_RANDOM.rawValue)
        case .halftone: Int32(PIX_DITHER_HALFTONE.rawValue)
        case .latticeBoltzmann: Int32(PIX_DITHER_LATTICE_BOLTZMANN.rawValue)
        }
    }
}

/// Squoosh's "Reduce palette" step (libimagequant), extended with dither modes.
public struct PaletteOptions: Sendable, Equatable, Codable {
    public var colors = 256
    public var mode = DitherMode.floydSteinberg
    /// 0-1: error strength for diffusion modes, threshold spread for ordered, random and halftone.
    public var amount: Float = 1.0
    /// Halftone cell size in pixels (3 and up).
    public var dotSize = 6
    /// Halftone screen angle in degrees.
    public var angle: Float = 45
    /// Lattice-Boltzmann iteration cap: more is cleaner and slower.
    public var iterations = 120
    /// Dither at twice the size, then scale down to the target size. Smoother, but the result is full
    /// colour (no longer indexed), so files can be larger, and it takes about four times the work.
    public var antiAlias = false

    public init() {}

    public static let minDotSize = 3

    /// Colours Lattice-Boltzmann can produce: an even grid of `levels` per channel.
    public var latticeLevels: Int { max(2, Self.cubeRootFloor(colors)) }
    private static func cubeRootFloor(_ n: Int) -> Int {
        var k = 1
        while (k + 1) * (k + 1) * (k + 1) <= n { k += 1 }
        return k
    }

    // Presets written before dither modes existed stored `dither` (0-1, Floyd–Steinberg level).
    private enum CodingKeys: String, CodingKey { case colors, mode, amount, dotSize, angle, iterations, dither, antiAlias }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colors = try c.decodeIfPresent(Int.self, forKey: .colors) ?? colors
        if let mode = try c.decodeIfPresent(DitherMode.self, forKey: .mode) {
            self.mode = mode
            amount = try c.decodeIfPresent(Float.self, forKey: .amount) ?? amount
        } else if let legacy = try c.decodeIfPresent(Float.self, forKey: .dither) {
            mode = legacy > 0 ? .floydSteinberg : .none
            amount = legacy > 0 ? legacy : 1
        }
        dotSize = max(Self.minDotSize, try c.decodeIfPresent(Int.self, forKey: .dotSize) ?? dotSize)
        angle = try c.decodeIfPresent(Float.self, forKey: .angle) ?? angle
        iterations = try c.decodeIfPresent(Int.self, forKey: .iterations) ?? iterations
        antiAlias = try c.decodeIfPresent(Bool.self, forKey: .antiAlias) ?? false   // older presets: off
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(colors, forKey: .colors)
        try c.encode(mode, forKey: .mode)
        try c.encode(amount, forKey: .amount)
        try c.encode(dotSize, forKey: .dotSize)
        try c.encode(angle, forKey: .angle)
        try c.encode(iterations, forKey: .iterations)
        try c.encode(antiAlias, forKey: .antiAlias)
    }

    var c: pix_palette_options {
        pix_palette_options(colors: Int32(colors), mode: mode.cValue, amount: amount,
                            dot_size: Int32(max(Self.minDotSize, dotSize)), angle: angle,
                            iterations: Int32(iterations))
    }
}

extension PixCodecs {
    /// Reduce to at most `options.colors` colours and dither with `options.mode`, returning RGBA.
    /// With `options.antiAlias` the image is dithered at twice the size and averaged back down,
    /// so the result is full colour rather than indexed.
    public static func reducePalette(_ image: RGBAImage, options: PaletteOptions) throws -> RGBAImage {
        guard options.antiAlias else { return try reducePalette(image, paletteFrom: image, options: options) }
        let big = try resize(image, width: image.width * 2, height: image.height * 2, method: .lanczos3,
                             premultiply: true, linearRGB: true)
        return try reducePaletteSupersampled(big, paletteFrom: image, options: options)
    }

    /// Dither `image` onto a palette chosen from `palette` (usually the same picture, or its
    /// sharp target-size version when `image` is a supersampled copy).
    public static func reducePalette(_ image: RGBAImage, paletteFrom palette: RGBAImage,
                                     options: PaletteOptions) throws -> RGBAImage {
        var result = [UInt8](repeating: 0, count: image.pixels.count)
        var c = options.c
        let rc = palette.pixels.withUnsafeBufferPointer { pal in
            image.pixels.withUnsafeBufferPointer { src in
                result.withUnsafeMutableBufferPointer { dst in
                    pix_palette_reduce_with_source(pal.baseAddress, Int32(palette.width), Int32(palette.height),
                                                   src.baseAddress, Int32(image.width), Int32(image.height),
                                                   &c, dst.baseAddress)
                }
            }
        }
        guard rc == Int32(PIX_OK) else { throw PixCodecError.paletteFailed }
        return RGBAImage(width: image.width, height: image.height, pixels: result)
    }

    /// Anti-aliased palette reduction. `big` is the picture at twice the target size (so the pipeline
    /// can resize the original straight to 2×); the palette is chosen from `small`, the picture at
    /// the target size. Dithers `big`, then averages 2×2 blocks down to `small`'s size.
    public static func reducePaletteSupersampled(_ big: RGBAImage, paletteFrom small: RGBAImage,
                                                 options: PaletteOptions) throws -> RGBAImage {
        guard big.width == small.width * 2, big.height == small.height * 2 else { throw PixCodecError.invalidArguments }
        var scaled = options
        scaled.dotSize = options.dotSize * 2   // dot size is in final pixels, the dithering runs at 2×
        let dithered = try reducePalette(big, paletteFrom: small, options: scaled)
        let w = small.width, h = small.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let rc = dithered.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                pix_box_downscale2(src.baseAddress, Int32(w), Int32(h), dst.baseAddress)
            }
        }
        guard rc == Int32(PIX_OK) else { throw PixCodecError.paletteFailed }
        return RGBAImage(width: w, height: h, pixels: out)
    }

    public static var imagequantVersion: String { String(cString: pix_imagequant_version()) }

    /// Distinct RGB values among pixels that are not fully transparent: the "colour count" of an image.
    public static func countColors(_ image: RGBAImage) -> Int {
        Int(image.pixels.withUnsafeBufferPointer { pix_count_colors($0.baseAddress, Int32(image.width), Int32(image.height)) })
    }

    /// Threshold functions behind the ordered modes (0..<1), exposed for tests.
    public static func bayerThreshold(size: Int, x: Int, y: Int) -> Float {
        pix_bayer_threshold(Int32(size), Int32(x), Int32(y))
    }

    public static func halftoneThreshold(x: Int, y: Int, dotSize: Float, angle: Float) -> Float {
        pix_halftone_threshold(Int32(x), Int32(y), dotSize, angle)
    }
}
