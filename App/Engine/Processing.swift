import Accelerate
import CoreGraphics
import Foundation
import PixCodecs

/// Squoosh's "Resize" step, plus size modes so presets work on any image.
struct ResizeOptions: Equatable, Codable, Sendable {
    enum Mode: String, CaseIterable, Codable, Sendable, Identifiable {
        case exact, percent, fitWithin
        var id: String { rawValue }
        var label: String {
            switch self {
            case .exact: "Exact size"
            case .percent: "Percentage"
            case .fitWithin: "Fit within"
            }
        }
    }

    var enabled = false
    var mode = Mode.exact
    /// Exact size, or the bounding box for `fitWithin`.
    var width = 0
    var height = 0
    var percent: Double = 50
    var keepAspectRatio = true
    var method = ResizeMethod.lanczos3
    var premultiplyAlpha = true
    var linearRGB = true

    /// Output size for a source of `w` × `h`, or nil when the step does nothing.
    func targetSize(forWidth w: Int, height h: Int) -> (width: Int, height: Int)? {
        guard enabled, w > 0, h > 0 else { return nil }
        var size: (Int, Int)
        switch mode {
        case .exact:
            guard width > 0, height > 0 else { return nil }
            size = (width, height)
        case .percent:
            let f = max(percent, 1) / 100
            size = (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
        case .fitWithin:
            let bw = width > 0 ? Double(width) : .infinity, bh = height > 0 ? Double(height) : .infinity
            let f = min(bw / Double(w), bh / Double(h), 1)  // never upscale
            guard f.isFinite else { return nil }
            size = (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
        }
        return size == (w, h) ? nil : size
    }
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
        guard let size = options.targetSize(forWidth: image.width, height: image.height) else { return image }
        return try PixCodecs.resize(image, width: size.width, height: size.height, method: options.method,
                                    premultiply: options.premultiplyAlpha, linearRGB: options.linearRGB)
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
