import CPixCodecs
import Foundation

/// 8-bit RGBA pixels, row stride = width * 4, straight (non-premultiplied) alpha.
public struct RGBAImage: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4, "RGBA buffer size mismatch")
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

public enum PixCodecError: Error, Equatable, CustomStringConvertible {
    case invalidArguments
    case outOfMemory
    case codecFailed(ImageCodec)
    case decodeUnsupported(ImageCodec)
    case resizeFailed
    case paletteFailed

    init(code: Int32, codec: ImageCodec) {
        switch code {
        case Int32(PIX_ERR_ARGS): self = .invalidArguments
        case Int32(PIX_ERR_MEMORY): self = .outOfMemory
        default: self = .codecFailed(codec)
        }
    }

    public var description: String {
        switch self {
        case .invalidArguments: "Invalid arguments"
        case .outOfMemory: "Out of memory"
        case .codecFailed(let codec): "\(codec.displayName) failed"
        case .decodeUnsupported(let codec): "\(codec.displayName) cannot decode"
        case .resizeFailed: "Resize failed"
        case .paletteFailed: "Palette reduction failed"
        }
    }
}

/// The encoders PixPress offers, matching Squoosh's list.
public enum ImageCodec: String, CaseIterable, Sendable, Identifiable, Codable {
    case mozjpeg
    case webp
    case avif
    case jxl
    case wp2
    case oxipng
    case qoi

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mozjpeg: "MozJPEG"
        case .webp: "WebP"
        case .avif: "AVIF"
        case .jxl: "JPEG XL"
        case .wp2: "WebP v2"
        case .oxipng: "OxiPNG"
        case .qoi: "QOI"
        }
    }

    public var fileExtension: String {
        switch self {
        case .mozjpeg: "jpg"
        case .webp: "webp"
        case .avif: "avif"
        case .jxl: "jxl"
        case .wp2: "wp2"
        case .oxipng: "png"
        case .qoi: "qoi"
        }
    }

    /// Library and version backing this codec, read from the linked library where it exposes one.
    public var libraryVersion: String {
        switch self {
        case .mozjpeg:
            return "mozjpeg \(String(cString: pix_mozjpeg_version()))"
        case .webp:
            let v = Int(pix_webp_version())
            return "libwebp \(v >> 16).\((v >> 8) & 0xff).\(v & 0xff)"
        case .avif:
            return "libavif \(String(cString: pix_avif_version()))"
        case .jxl:
            let v = Int(pix_jxl_version())
            return "libjxl \(v / 1_000_000).\((v / 1_000) % 1_000).\(v % 1_000)"
        case .wp2:
            return "libwebp2 (experimental)"
        case .oxipng:
            return "oxipng 10.2.1"
        case .qoi:
            return "qoi (phoboslab)"
        }
    }
}

// MARK: - Options (Squoosh defaults)

public struct MozJPEGOptions: Sendable, Equatable, Codable {
    public enum ColorSpace: Int32, Sendable, Codable { case grayscale = 1, rgb = 2, ycbcr = 3 }

    public var quality = 75
    public var baseline = false
    public var arithmetic = false
    public var progressive = true
    public var optimizeCoding = true
    public var smoothing = 0
    public var colorSpace = ColorSpace.ycbcr
    public var quantTable = 3
    public var trellisMultipass = false
    public var trellisOptZero = false
    public var trellisOptTable = false
    public var trellisLoops = 1
    public var autoSubsample = true
    public var chromaSubsample = 2
    public var separateChromaQuality = false
    public var chromaQuality = 75

    public init() {}

    var c: pix_mozjpeg_options {
        pix_mozjpeg_options(
            quality: Int32(quality), baseline: baseline, arithmetic: arithmetic,
            progressive: progressive, optimize_coding: optimizeCoding,
            smoothing: Int32(smoothing), color_space: colorSpace.rawValue,
            quant_table: Int32(quantTable), trellis_multipass: trellisMultipass,
            trellis_opt_zero: trellisOptZero, trellis_opt_table: trellisOptTable,
            trellis_loops: Int32(trellisLoops), auto_subsample: autoSubsample,
            chroma_subsample: Int32(chromaSubsample),
            separate_chroma_quality: separateChromaQuality,
            chroma_quality: Int32(chromaQuality))
    }
}

public struct WebPOptions: Sendable, Equatable, Codable {
    public var quality: Float = 75
    public var method = 4
    public var snsStrength = 50
    public var filterStrength = 60
    public var filterSharpness = 0
    public var filterType = 1
    public var partitions = 0
    public var segments = 4
    public var pass = 1
    public var preprocessing = 0
    public var autofilter = false
    public var partitionLimit = 0
    public var alphaCompression = 1
    public var alphaFiltering = 1
    public var alphaQuality = 100
    public var lossless = false
    public var exact = false
    public var imageHint = 0
    public var targetSize = 0
    public var targetPSNR: Float = 0
    public var nearLossless = 100
    public var useSharpYUV = false

    public init() {}

    var c: pix_webp_options {
        pix_webp_options(
            quality: quality, method: Int32(method), sns_strength: Int32(snsStrength),
            filter_strength: Int32(filterStrength), filter_sharpness: Int32(filterSharpness),
            filter_type: Int32(filterType), partitions: Int32(partitions),
            segments: Int32(segments), pass: Int32(pass), preprocessing: Int32(preprocessing),
            autofilter: autofilter, partition_limit: Int32(partitionLimit),
            alpha_compression: Int32(alphaCompression), alpha_filtering: Int32(alphaFiltering),
            alpha_quality: Int32(alphaQuality), lossless: lossless, exact: exact,
            image_hint: Int32(imageHint), target_size: Int32(targetSize),
            target_psnr: targetPSNR, near_lossless: Int32(nearLossless),
            use_sharp_yuv: useSharpYUV)
    }
}

public struct AVIFOptions: Sendable, Equatable, Codable {
    public enum Subsample: UInt32, Sendable, Codable { case yuv400 = 0, yuv420 = 1, yuv422 = 2, yuv444 = 3 }
    public enum Tune: UInt32, Sendable, Codable { case auto = 0, psnr = 1, ssim = 2 }

    public var quality = 50
    public var qualityAlpha = -1
    public var denoiseLevel = 0
    public var tileRowsLog2 = 0
    public var tileColsLog2 = 0
    public var speed = 6
    public var subsample = Subsample.yuv420
    public var chromaDeltaQ = false
    public var sharpness = 0
    public var tune = Tune.auto
    public var enableSharpYUV = false
    public var lossless = false

    public init() {}

    var c: pix_avif_options {
        pix_avif_options(
            quality: Int32(quality), quality_alpha: Int32(qualityAlpha),
            denoise_level: Int32(denoiseLevel), tile_rows_log2: Int32(tileRowsLog2),
            tile_cols_log2: Int32(tileColsLog2), speed: Int32(speed),
            subsample: pix_avif_subsample(subsample.rawValue), chroma_delta_q: chromaDeltaQ,
            sharpness: Int32(sharpness), tune: pix_avif_tune(tune.rawValue),
            enable_sharp_yuv: enableSharpYUV, lossless: lossless, max_threads: 0)
    }
}

public struct JXLOptions: Sendable, Equatable, Codable {
    public var effort = 7
    public var quality: Float = 75
    public var progressive = false
    public var epf = -1
    public var lossyPalette = false
    public var decodingSpeedTier = 0
    public var photonNoiseISO: Float = 0
    public var lossyModular = false

    public init() {}

    var c: pix_jxl_options {
        pix_jxl_options(
            effort: Int32(effort), quality: quality, progressive: progressive,
            epf: Int32(epf), lossy_palette: lossyPalette,
            decoding_speed_tier: Int32(decodingSpeedTier),
            photon_noise_iso: photonNoiseISO, lossy_modular: lossyModular)
    }
}

/// WebP v2 (experimental upstream; files may not open in future versions).
public struct WP2Options: Sendable, Equatable, Codable {
    public enum UVMode: Int32, Sendable, Codable { case adapt = 0, yuv420 = 1, yuv444 = 2, auto = 3 }
    public enum ColorSpace: Int32, Sendable, Codable { case ycocg = 0, ycbcr = 1, custom = 2, yiq = 3 }

    public var quality: Float = 75
    public var alphaQuality: Float = 75
    public var effort = 5
    public var pass = 1
    public var uvMode = UVMode.auto
    public var sns: Float = 50
    public var colorSpace = ColorSpace.ycocg
    public var errorDiffusion = 0
    public var useRandomMatrix = false

    public init() {}

    var c: pix_wp2_options {
        pix_wp2_options(
            quality: quality, alpha_quality: alphaQuality, effort: Int32(effort), pass: Int32(pass),
            uv_mode: uvMode.rawValue, sns: sns, csp_type: colorSpace.rawValue,
            error_diffusion: Int32(errorDiffusion), use_random_matrix: useRandomMatrix)
    }
}

public struct OxiPNGOptions: Sendable, Equatable, Codable {
    public var level = 2          // 0-6, Squoosh "effort"
    public var interlace = false
    public init() {}
}

/// Squoosh's "Reduce palette" preprocessing step (libimagequant).
public struct PaletteOptions: Sendable, Equatable, Codable {
    public var colors = 256
    public var dither: Float = 1.0
    public init() {}
}

/// Encoder settings for one codec, as stored in presets.
public enum EncoderSettings: Sendable, Equatable, Codable {
    case mozjpeg(MozJPEGOptions)
    case webp(WebPOptions)
    case avif(AVIFOptions)
    case jxl(JXLOptions)
    case wp2(WP2Options)
    case oxipng(OxiPNGOptions)
    case qoi

    public var codec: ImageCodec {
        switch self {
        case .mozjpeg: .mozjpeg
        case .webp: .webp
        case .avif: .avif
        case .jxl: .jxl
        case .wp2: .wp2
        case .oxipng: .oxipng
        case .qoi: .qoi
        }
    }

    public static func defaults(for codec: ImageCodec) -> EncoderSettings {
        switch codec {
        case .mozjpeg: .mozjpeg(.init())
        case .webp: .webp(.init())
        case .avif: .avif(.init())
        case .jxl: .jxl(.init())
        case .wp2: .wp2(.init())
        case .oxipng: .oxipng(.init())
        case .qoi: .qoi
        }
    }
}

// MARK: - Encode / decode

public enum PixCodecs {
    public static func encode(_ image: RGBAImage, settings: EncoderSettings) throws -> Data {
        let codec = settings.codec
        return try image.pixels.withUnsafeBufferPointer { px -> Data in
            let rgba = px.baseAddress
            let w = Int32(image.width), h = Int32(image.height)
            var out = pix_buffer()
            let rc: Int32
            switch settings {
            case .mozjpeg(let o):
                var c = o.c
                rc = pix_mozjpeg_encode(rgba, w, h, &c, &out)
            case .webp(let o):
                var c = o.c
                rc = pix_webp_encode(rgba, w, h, &c, &out)
            case .avif(let o):
                var c = o.c
                rc = pix_avif_encode(rgba, w, h, &c, &out)
            case .jxl(let o):
                var c = o.c
                rc = pix_jxl_encode(rgba, w, h, &c, &out)
            case .wp2(let o):
                var c = o.c
                rc = pix_wp2_encode(rgba, w, h, &c, &out)
            case .oxipng(let o):
                rc = pix_oxipng_encode(rgba, w, h, Int32(o.level), o.interlace, &out)
            case .qoi:
                rc = pix_qoi_encode(rgba, w, h, &out)
            }
            guard rc == Int32(PIX_OK), let data = out.data else {
                throw PixCodecError(code: rc, codec: codec)
            }
            defer { pix_buffer_free(&out) }
            return Data(bytes: data, count: out.size)
        }
    }

    /// Decode with the codec's own library. PNG and other formats are decoded by
    /// the app through ImageIO; this covers the formats ImageIO lacks or decodes differently.
    public static func decode(_ data: Data, as codec: ImageCodec) throws -> RGBAImage {
        try data.withUnsafeBytes { raw -> RGBAImage in
            let bytes = raw.bindMemory(to: UInt8.self).baseAddress
            var img = pix_image()
            let rc: Int32
            switch codec {
            case .mozjpeg: rc = pix_jpeg_decode(bytes, data.count, &img)
            case .webp: rc = pix_webp_decode(bytes, data.count, &img)
            case .avif: rc = pix_avif_decode(bytes, data.count, &img)
            case .jxl: rc = pix_jxl_decode(bytes, data.count, &img)
            case .qoi: rc = pix_qoi_decode(bytes, data.count, &img)
            case .wp2: rc = pix_wp2_decode(bytes, data.count, &img)
            case .oxipng: throw PixCodecError.decodeUnsupported(codec)
            }
            guard rc == Int32(PIX_OK), let px = img.rgba else {
                throw PixCodecError(code: rc, codec: codec)
            }
            defer { pix_image_free(&img) }
            let count = Int(img.width) * Int(img.height) * 4
            return RGBAImage(width: Int(img.width), height: Int(img.height),
                             pixels: Array(UnsafeBufferPointer(start: px, count: count)))
        }
    }

    /// Losslessly re-optimize an existing PNG with oxipng.
    public static func optimizePNG(_ png: Data, options: OxiPNGOptions = .init()) throws -> Data {
        try png.withUnsafeBytes { raw -> Data in
            var out: UnsafeMutablePointer<UInt8>?
            var len = 0
            let rc = pix_oxipng_optimize_png(raw.bindMemory(to: UInt8.self).baseAddress, png.count,
                                             UInt8(clamping: options.level), options.interlace,
                                             &out, &len)
            guard rc == 0, let out else { throw PixCodecError.codecFailed(.oxipng) }
            defer { free(out) }
            return Data(bytes: out, count: len)
        }
    }

    /// Quantize to a palette (libimagequant), returning RGBA again, like Squoosh.
    public static func reducePalette(_ image: RGBAImage, options: PaletteOptions) throws -> RGBAImage {
        var result = [UInt8](repeating: 0, count: image.pixels.count)
        let rc = image.pixels.withUnsafeBufferPointer { src in
            result.withUnsafeMutableBufferPointer { dst in
                pix_imagequant_reduce(src.baseAddress, Int32(image.width), Int32(image.height),
                                      Int32(options.colors), options.dither, dst.baseAddress)
            }
        }
        guard rc == Int32(PIX_OK) else { throw PixCodecError.paletteFailed }
        return RGBAImage(width: image.width, height: image.height, pixels: result)
    }

    public static var imagequantVersion: String { String(cString: pix_imagequant_version()) }
}

// MARK: - Self test

public struct CodecSelfTest: Sendable, Identifiable {
    public let codec: ImageCodec
    public let encodedBytes: Int?
    public let roundTripOK: Bool?
    public let error: String?
    public var id: ImageCodec { codec }
    public var passed: Bool { encodedBytes != nil && roundTripOK != false }
}

extension PixCodecs {
    /// A small gradient with alpha, used to prove each codec is linked and working.
    public static func testImage(width: Int = 64, height: Int = 48) -> RGBAImage {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                px[i] = UInt8(x * 255 / max(width - 1, 1))
                px[i + 1] = UInt8(y * 255 / max(height - 1, 1))
                px[i + 2] = 128
                px[i + 3] = 255
            }
        }
        return RGBAImage(width: width, height: height, pixels: px)
    }

    /// Encode a test image with each codec's defaults and decode it back where possible.
    public static func selfTest(_ codec: ImageCodec) -> CodecSelfTest {
        let image = testImage()
        do {
            let data = try encode(image, settings: .defaults(for: codec))
            var roundTrip: Bool?
            if codec != .oxipng {
                let back = try decode(data, as: codec)
                roundTrip = back.width == image.width && back.height == image.height
            }
            return CodecSelfTest(codec: codec, encodedBytes: data.count, roundTripOK: roundTrip, error: nil)
        } catch {
            return CodecSelfTest(codec: codec, encodedBytes: nil, roundTripOK: nil,
                                 error: String(describing: error))
        }
    }
}
