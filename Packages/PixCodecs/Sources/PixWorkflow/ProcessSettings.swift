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
}

/// Everything that decides the output file. Presets store this.
public struct ProcessSettings: Equatable, Codable, Sendable {
    public var resize = ResizeOptions()
    public var palette = PaletteStep()
    public var encoder = EncoderSettings.defaults(for: .webp)
    public init() {}
    public init(encoder: EncoderSettings) { self.encoder = encoder }

    /// One-line description, e.g. "WebP q75 · fit 1920×1080 · 64 colors".
    public var summary: String {
        var parts = [encoder.codec.displayName + (encoder.quality.map { " q\($0)" } ?? " lossless")]
        if resize.enabled {
            switch resize.mode {
            case .exact: parts.append("\(resize.width)×\(resize.height)")
            case .percent: parts.append("\(Int(resize.percent))%")
            case .fitWithin: parts.append("fit \(resize.width)×\(resize.height)")
            }
        }
        if palette.enabled {
            parts.append("\(palette.options.colors) colors" + (palette.options.antiAlias ? ", anti-aliased" : ""))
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
        /// Distinct colours in the pixels that were encoded, when Reduce palette is on (nil when off).
        /// With anti-alias this is the smoothed, full-colour count.
        public let colorCount: Int?
    }

    public static func resize(_ image: RGBAImage, to options: ResizeOptions) throws -> RGBAImage {
        guard let size = options.targetSize(forWidth: image.width, height: image.height) else { return image }
        return try PixCodecs.resize(image, width: size.width, height: size.height, method: options.method,
                                    premultiply: options.premultiplyAlpha, linearRGB: options.linearRGB)
    }

    /// Resize, then reduce the palette: the pixels handed to the encoder.
    /// With anti-alias the original is resized straight to twice the target size, dithered there,
    /// and averaged down to the target (one resample, not two).
    public static func prepare(_ source: RGBAImage, settings: ProcessSettings) throws -> RGBAImage {
        guard settings.palette.enabled else { return try resize(source, to: settings.resize) }
        guard settings.palette.options.antiAlias else {
            return try PixCodecs.reducePalette(try resize(source, to: settings.resize), options: settings.palette.options)
        }
        let r = settings.resize
        let small = try resize(source, to: r)   // the sharp target-size picture the palette is chosen from
        let target = (small.width, small.height)
        let big = try PixCodecs.resize(source, width: target.0 * 2, height: target.1 * 2,
                                       method: r.enabled ? r.method : .lanczos3,
                                       premultiply: r.enabled ? r.premultiplyAlpha : true,
                                       linearRGB: r.enabled ? r.linearRGB : true)
        return try PixCodecs.reducePaletteSupersampled(big, paletteFrom: small, options: settings.palette.options)
    }

    /// Encode with `settings`; with `targetBytes`, search the highest quality that fits first.
    public static func run(_ source: RGBAImage, settings: ProcessSettings, targetBytes: Int? = nil) throws -> Output {
        let prepared = try prepare(source, settings: settings)
        return try encode(prepared: prepared, settings: settings, targetBytes: targetBytes)
    }

    public static func encode(prepared: RGBAImage, settings: ProcessSettings, targetBytes: Int? = nil) throws -> Output {
        let colors = settings.palette.enabled ? PixCodecs.countColors(prepared) : nil
        guard let targetBytes, settings.encoder.supportsTargetSize else {
            let data = try PixCodecs.encode(prepared, settings: settings.encoder)
            return Output(data: data, width: prepared.width, height: prepared.height, settings: settings,
                          fitsTarget: true, colorCount: colors)
        }
        let outcome = try QualitySearch.best(targetBytes: targetBytes) { q in
            var s = settings
            s.encoder = settings.encoder.withQuality(q)
            let data = try PixCodecs.encode(prepared, settings: s.encoder)
            return ((s, data), data.count)
        }
        return Output(data: outcome.output.1, width: prepared.width, height: prepared.height,
                      settings: outcome.output.0, fitsTarget: outcome.fits, colorCount: colors)
    }
}
