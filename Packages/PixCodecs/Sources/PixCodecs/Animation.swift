import CPixCodecs
import Foundation

/// An sRGB colour stored in presets.
public struct RGBColor: Sendable, Equatable, Codable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = RGBColor(red: 255, green: 255, blue: 255)
}

/// GIF pixels are either fully transparent or fully opaque, so soft edges have to be blended onto some colour.
public struct GIFOptions: Sendable, Equatable, Codable {
    /// Off: transparent areas are filled with `matte`.
    public var transparency = true
    /// The colour behind soft edges, or behind everything when `transparency` is off.
    public var matte = RGBColor.white
    /// Pixels less opaque than this (percent) become transparent.
    public var cutoff = 50
    public init() {}
}

extension ImageCodec {
    /// Formats PixPress writes with every frame. The others keep only the first one.
    public var supportsAnimation: Bool { self == .gif || self == .webp }
}

/// A moving image whose frames are decoded when needed: all of them together may not fit in memory.
public struct AnimatedImage: Sendable {
    public typealias Reader = (Int) throws -> RGBAImage

    /// How long each frame shows, in milliseconds.
    public let delays: [Int]
    /// How many times it plays; 0 = forever.
    public let plays: Int
    /// Opens an independent reader, so two encodes can run side by side.
    public let open: @Sendable () throws -> Reader

    public var frameCount: Int { delays.count }

    public init(delays: [Int], plays: Int, open: @escaping @Sendable () throws -> Reader) {
        self.delays = delays
        self.plays = plays
        self.open = open
    }
}

extension PixCodecs {
    /// Make alpha on/off for GIF, blending soft pixels onto the matte colour.
    public static func flatten(_ image: RGBAImage, options: GIFOptions) -> RGBAImage {
        var result = [UInt8](repeating: 0, count: image.pixels.count)
        let threshold = Int32((Double(min(max(options.cutoff, 0), 100)) * 2.55).rounded())
        image.pixels.withUnsafeBufferPointer { src in
            result.withUnsafeMutableBufferPointer { dst in
                pix_flatten_alpha(src.baseAddress, image.width * image.height, options.transparency, threshold,
                                  options.matte.red, options.matte.green, options.matte.blue, dst.baseAddress)
            }
        }
        return RGBAImage(width: image.width, height: image.height, pixels: result)
    }

    /// A frame ready to encode. `reference` is the same frame before palette reduction: GIF stores a pixel again only
    /// when its reference changed, so dithering does not shimmer in still areas.
    public struct PreparedFrame {
        let image: RGBAImage
        let reference: RGBAImage?
        public init(image: RGBAImage, reference: RGBAImage? = nil) {
            self.image = image
            self.reference = reference
        }
    }

    /// Encode every frame as GIF or WebP. `prepare` resizes and recolours each one.
    public static func encodeAnimation(_ animation: AnimatedImage, settings: EncoderSettings,
                                       prepare: (RGBAImage) throws -> PreparedFrame) throws -> Data {
        let codec = settings.codec
        let read = try animation.open()
        guard animation.frameCount > 0 else { throw PixCodecError.invalidArguments }
        let plays = Int32(clamping: animation.plays)
        var gif: OpaquePointer?
        var webp: OpaquePointer?
        defer {
            pix_gif_free(gif)
            pix_webp_anim_free(webp)
        }
        func check(_ rc: Int32) throws {
            guard rc == Int32(PIX_OK) else { throw PixCodecError(code: rc, codec: codec) }
        }

        var size = (width: 0, height: 0)
        for (i, delay) in animation.delays.enumerated() {
            try Task.checkCancellation()
            let frame = try prepare(try read(i))
            if i == 0 {
                size = (frame.image.width, frame.image.height)
                switch settings {
                case .gif: gif = pix_gif_begin(Int32(size.width), Int32(size.height), plays)
                case .webp(let o):
                    var c = o.c
                    webp = pix_webp_anim_begin(Int32(size.width), Int32(size.height), plays, &c)
                default: throw PixCodecError.invalidArguments
                }
                guard gif != nil || webp != nil else { throw PixCodecError.codecFailed(codec) }
            }
            for image in [frame.image, frame.reference ?? frame.image] where (image.width, image.height) != size {
                throw PixCodecError.invalidArguments
            }
            if gif != nil {
                // Callers that reduce the palette have already done this; then it changes nothing.
                var image = frame.image
                if case .gif(let o) = settings { image = flatten(image, options: o) }
                try check(pix_gif_add(gif, image.pixels, (frame.reference ?? image).pixels, Int32(clamping: delay)))
            } else {
                try check(pix_webp_anim_add(webp, frame.image.pixels, Int32(clamping: delay)))
            }
        }

        var out = pix_buffer()
        try check(gif != nil ? pix_gif_finish(gif, &out) : pix_webp_anim_finish(webp, &out))
        defer { pix_buffer_free(&out) }
        return Data(bytes: out.data, count: out.size)
    }
}
