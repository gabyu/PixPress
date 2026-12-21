import Accelerate
import CoreGraphics
import Foundation
import PixCodecs

/// Squoosh's "Resize" step.
struct ResizeOptions: Equatable, Codable, Sendable {
    enum Method: String, CaseIterable, Codable, Sendable, Identifiable {
        case lanczos, bilinear
        var id: String { rawValue }
        var label: String {
            switch self {
            case .lanczos: "Lanczos (sharp)"
            case .bilinear: "Bilinear (smooth)"
            }
        }
    }

    var enabled = false
    var width = 0
    var height = 0
    var keepAspectRatio = true
    var method = Method.lanczos
    var premultiplyAlpha = true
}

/// Squoosh's "Reduce palette" step.
struct PaletteStep: Equatable, Codable, Sendable {
    var enabled = false
    var options = PaletteOptions()
}

/// Everything that decides the output: preprocessing plus encoder settings. Presets store this.
struct ProcessSettings: Equatable, Codable, Sendable {
    var resize = ResizeOptions()
    var palette = PaletteStep()
    var encoder = EncoderSettings.defaults(for: .webp)
}

struct EncodeResult: @unchecked Sendable {
    let data: Data
    let preview: CGImage
    let width: Int
    let height: Int
    let duration: Duration
    let settings: ProcessSettings
}

enum Processing {
    enum Failure: LocalizedError {
        case preview
        var errorDescription: String? { "Could not display the encoded image." }
    }

    static func resize(_ image: RGBAImage, to options: ResizeOptions) throws -> RGBAImage {
        guard options.enabled, options.width > 0, options.height > 0,
              options.width != image.width || options.height != image.height
        else { return image }
        return try image.withVImageBuffer { src in
            if options.premultiplyAlpha { vImagePremultiplyData_RGBA8888(&src, &src, vImage_Flags(kvImageNoFlags)) }
            var dst = try vImage_Buffer(width: options.width, height: options.height, bitsPerPixel: 32)
            defer { dst.free() }
            let flags = options.method == .lanczos ? kvImageHighQualityResampling : kvImageNoFlags
            let err = vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(flags))
            guard err == kvImageNoError else { throw PixCodecError.invalidArguments }
            if options.premultiplyAlpha { vImageUnpremultiplyData_RGBA8888(&dst, &dst, vImage_Flags(kvImageNoFlags)) }
            return RGBAImage(buffer: dst)
        }
    }

    /// Resize, then reduce the palette: the pixels handed to the encoder.
    static func prepare(_ source: RGBAImage, settings: ProcessSettings) throws -> RGBAImage {
        var image = try resize(source, to: settings.resize)
        if settings.palette.enabled {
            image = try PixCodecs.reducePalette(image, options: settings.palette.options)
        }
        return image
    }

    static func encode(prepared: RGBAImage, settings: ProcessSettings) throws -> EncodeResult {
        let clock = ContinuousClock()
        let start = clock.now
        let data = try PixCodecs.encode(prepared, settings: settings.encoder)
        let duration = clock.now - start
        let preview = try previewImage(data, codec: settings.encoder.codec)
        return EncodeResult(data: data, preview: preview, width: prepared.width, height: prepared.height,
                            duration: duration, settings: settings)
    }

    static func run(_ source: RGBAImage, settings: ProcessSettings) throws -> EncodeResult {
        try encode(prepared: prepare(source, settings: settings), settings: settings)
    }

    /// Decode the encoded bytes for display, so the preview shows real codec artifacts.
    static func previewImage(_ data: Data, codec: ImageCodec) throws -> CGImage {
        if codec == .oxipng {
            guard let cg = ImageBridge.decodeWithImageIO(data) else { throw Failure.preview }
            return cg
        }
        let rgba = try PixCodecs.decode(data, as: codec)
        guard let cg = ImageBridge.cgImage(from: rgba) else { throw Failure.preview }
        return cg
    }

    /// Highest quality whose file fits `targetBytes`. Preprocessing runs once.
    static func fitToSize(_ source: RGBAImage, settings: ProcessSettings, targetBytes: Int)
        throws -> (settings: ProcessSettings, result: EncodeResult, fits: Bool)
    {
        let prepared = try prepare(source, settings: settings)
        let outcome = try QualitySearch.best(targetBytes: targetBytes) { q in
            var s = settings
            s.encoder = settings.encoder.withQuality(q)
            let data = try PixCodecs.encode(prepared, settings: s.encoder)
            return (s, data.count)
        }
        let result = try encode(prepared: prepared, settings: outcome.output)
        return (outcome.output, result, outcome.fits)
    }
}
