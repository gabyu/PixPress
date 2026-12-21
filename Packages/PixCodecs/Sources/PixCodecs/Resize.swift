import CPixCodecs
import Foundation

/// Squoosh's resize step: the same filters (Rust `resize` crate) plus hqx for pixel art.
public enum ResizeMethod: String, CaseIterable, Sendable, Codable, Identifiable {
    case triangle, catrom, mitchell, lanczos3, hqx

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .triangle: "Triangle (bilinear)"
        case .catrom: "Catmull-Rom"
        case .mitchell: "Mitchell"
        case .lanczos3: "Lanczos3"
        case .hqx: "hqx (pixel art)"
        }
    }

    var filterIndex: UInt32 {
        switch self {
        case .triangle: 0
        case .catrom: 1
        case .mitchell: 2
        case .lanczos3, .hqx: 3
        }
    }
}

extension PixCodecs {
    /// Resample to `width` × `height`. `premultiply` avoids colour fringes at transparent edges;
    /// `linearRGB` blends in linear light (Squoosh's "Linear RGB" switch).
    public static func resize(_ image: RGBAImage, width: Int, height: Int, method: ResizeMethod,
                              premultiply: Bool = true, linearRGB: Bool = true) throws -> RGBAImage {
        guard width > 0, height > 0 else { throw PixCodecError.invalidArguments }
        if width == image.width && height == image.height { return image }

        var source = image
        if method == .hqx {
            // hqx scales by 2, 3 or 4; pick the smallest factor that reaches the target,
            // then let Lanczos3 finish the exact size (as Squoosh does).
            let needed = max(Double(width) / Double(image.width), Double(height) / Double(image.height))
            let factor = min(max(Int(needed.rounded(.up)), 2), 4)
            var up = [UInt8](repeating: 0, count: image.width * factor * image.height * factor * 4)
            let rc = image.pixels.withUnsafeBufferPointer { src in
                up.withUnsafeMutableBufferPointer { dst in
                    pix_hqx_rgba(src.baseAddress, UInt32(image.width), UInt32(image.height),
                                 UInt32(factor), dst.baseAddress)
                }
            }
            guard rc == 0 else { throw PixCodecError.resizeFailed }
            source = RGBAImage(width: image.width * factor, height: image.height * factor, pixels: up)
            if source.width == width && source.height == height { return source }
        }

        var out = [UInt8](repeating: 0, count: width * height * 4)
        let rc = source.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                pix_resize_rgba(src.baseAddress, UInt32(source.width), UInt32(source.height),
                                dst.baseAddress, UInt32(width), UInt32(height),
                                method.filterIndex, premultiply, linearRGB)
            }
        }
        guard rc == 0 else { throw PixCodecError.resizeFailed }
        return RGBAImage(width: width, height: height, pixels: out)
    }
}
