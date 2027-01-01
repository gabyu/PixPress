import Foundation
import PixCodecs

/// Squoosh's "Resize" step, plus size modes so presets work on any image.
public struct ResizeOptions: Equatable, Codable, Sendable {
    public enum Mode: String, CaseIterable, Codable, Sendable, Identifiable {
        case exact, percent, fitWithin
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .exact: "Exact size"
            case .percent: "Percentage"
            case .fitWithin: "Fit within"
            }
        }
    }

    public var enabled = false
    public var mode = Mode.exact
    /// Exact size, or the bounding box for `fitWithin` (0 = unconstrained side).
    public var width = 0
    public var height = 0
    public var percent: Double = 50
    public var keepAspectRatio = true
    public var method = ResizeMethod.lanczos3
    public var premultiplyAlpha = true
    public var linearRGB = true

    public init() {}

    /// Output size for a source of `w` × `h`, or nil when the step does nothing.
    public func targetSize(forWidth w: Int, height h: Int) -> (width: Int, height: Int)? {
        guard enabled, w > 0, h > 0 else { return nil }
        let size: (Int, Int)
        switch mode {
        case .exact:
            guard width > 0, height > 0 else { return nil }
            size = (width, height)
        case .percent:
            let f = max(percent, 1) / 100
            size = (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
        case .fitWithin:
            let bw = width > 0 ? Double(width) : .infinity
            let bh = height > 0 ? Double(height) : .infinity
            let f = min(bw / Double(w), bh / Double(h), 1)  // never upscale
            guard f.isFinite else { return nil }
            size = (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
        }
        return size == (w, h) ? nil : size
    }
}

/// Squoosh's "Reduce palette" step.
public struct PaletteStep: Equatable, Codable, Sendable {
    public var enabled = false
    public var options = PaletteOptions()
    public init() {}

    /// Floyd–Steinberg used to be the default, so presets saved with this step off all carry it untouched.
    /// Load those with today's default (no dithering); a step that is on keeps exactly what was saved.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        options = try c.decode(PaletteOptions.self, forKey: .options)
        if !enabled, options.mode == .floydSteinberg, options.amount == 1 { options.mode = .none }
    }
}

/// Everything that decides the output file. Presets store this.
public struct ProcessSettings: Equatable, Codable, Sendable {
    public var resize = ResizeOptions()
    public var palette = PaletteStep()
    public var encoder = EncoderSettings.defaults(for: .webp)
    /// Export only the first frame of an animated source.
    public var firstFrameOnly = false
    public init() {}
    public init(encoder: EncoderSettings) { self.encoder = encoder }

    /// An animated source stays animated with these settings.
    public var keepsAnimation: Bool { encoder.codec.supportsAnimation && !firstFrameOnly }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resize = try c.decode(ResizeOptions.self, forKey: .resize)
        palette = try c.decode(PaletteStep.self, forKey: .palette)
        encoder = try c.decode(EncoderSettings.self, forKey: .encoder)
        firstFrameOnly = try c.decodeIfPresent(Bool.self, forKey: .firstFrameOnly) ?? false  // newer than some presets
    }

    /// One-line description, e.g. "WebP q75 · fit 1920×1080 · 64 colors".
    public var summary: String {
        var parts = [encoder.codec.displayName + (encoder.quality.map { " q\($0)" } ?? (encoder.codec == .gif ? "" : " lossless"))]
        if resize.enabled {
            switch resize.mode {
            case .exact: parts.append("\(resize.width)×\(resize.height)")
            case .percent: parts.append("\(Int(resize.percent))%")
            case .fitWithin: parts.append("fit \(resize.width)×\(resize.height)")
            }
        }
        if palette.enabled {
            parts.append("\(palette.options.colors) colors")
        }
        return parts.joined(separator: " · ")
    }
}

/// The encode pipeline without any UI: resize, reduce palette, encode, optional size target.
public enum Pipeline {
    public struct Output: Sendable {
        public let data: Data
        public let width: Int
        public let height: Int
        public let settings: ProcessSettings
        /// False when a size target was asked and even the lowest quality is larger.
        public let fitsTarget: Bool
    }

    public static func resize(_ image: RGBAImage, to options: ResizeOptions) throws -> RGBAImage {
        guard let size = options.targetSize(forWidth: image.width, height: image.height) else { return image }
        return try PixCodecs.resize(image, width: size.width, height: size.height, method: options.method,
                                    premultiply: options.premultiplyAlpha, linearRGB: options.linearRGB)
    }

    /// Resize, and for GIF make transparency on/off, so that dithering sees the edges as they will be.
    static func shape(_ source: RGBAImage, settings: ProcessSettings) throws -> RGBAImage {
        let resized = try resize(source, to: settings.resize)
        guard case .gif(let options) = settings.encoder else { return resized }
        return PixCodecs.flatten(resized, options: options)
    }

    /// Resize, then reduce the palette: the pixels handed to the encoder.
    public static func prepare(_ source: RGBAImage, settings: ProcessSettings) throws -> RGBAImage {
        let resized = try shape(source, settings: settings)
        guard settings.palette.enabled else { return resized }
        return try PixCodecs.reducePalette(resized, options: settings.palette.options)
    }

    /// Like `run`, but a source with an animation stays animated when the settings allow it.
    public static func run(_ source: RGBAImage, animation: AnimatedImage?, settings: ProcessSettings,
                           targetBytes: Int? = nil) throws -> Output {
        guard let animation, settings.keepsAnimation else {
            return try run(source, settings: settings, targetBytes: targetBytes)
        }
        var palette = settings.palette.options
        // Animated GIF needs one of its 256 table entries to say "unchanged".
        if settings.encoder.codec == .gif { palette.colors = min(palette.colors, 255) }
        func encode(_ encoder: EncoderSettings) throws -> Data {
            try PixCodecs.encodeAnimation(animation, settings: encoder) { frame in
                let shaped = try shape(frame, settings: settings)
                guard settings.palette.enabled else { return .init(image: shaped) }
                return .init(image: try PixCodecs.reducePalette(shaped, options: palette), reference: shaped)
            }
        }
        let size = settings.resize.targetSize(forWidth: source.width, height: source.height)
            ?? (source.width, source.height)
        guard let targetBytes, settings.encoder.supportsTargetSize else {
            return Output(data: try encode(settings.encoder), width: size.0, height: size.1, settings: settings,
                          fitsTarget: true)
        }
        let outcome = try QualitySearch.best(targetBytes: targetBytes) { q in
            var s = settings
            s.encoder = settings.encoder.withQuality(q)
            let data = try encode(s.encoder)
            return ((s, data), data.count)
        }
        return Output(data: outcome.output.1, width: size.0, height: size.1, settings: outcome.output.0,
                      fitsTarget: outcome.fits)
    }

    /// Encode with `settings`; with `targetBytes`, search the highest quality that fits first.
    public static func run(_ source: RGBAImage, settings: ProcessSettings, targetBytes: Int? = nil) throws -> Output {
        let prepared = try prepare(source, settings: settings)
        return try encode(prepared: prepared, settings: settings, targetBytes: targetBytes)
    }

    public static func encode(prepared: RGBAImage, settings: ProcessSettings, targetBytes: Int? = nil) throws -> Output {
        guard let targetBytes, settings.encoder.supportsTargetSize else {
            let data = try PixCodecs.encode(prepared, settings: settings.encoder)
            return Output(data: data, width: prepared.width, height: prepared.height, settings: settings,
                          fitsTarget: true)
        }
        let outcome = try QualitySearch.best(targetBytes: targetBytes) { q in
            var s = settings
            s.encoder = settings.encoder.withQuality(q)
            let data = try PixCodecs.encode(prepared, settings: s.encoder)
            return ((s, data), data.count)
        }
        return Output(data: outcome.output.1, width: prepared.width, height: prepared.height,
                      settings: outcome.output.0, fitsTarget: outcome.fits)
    }
}
