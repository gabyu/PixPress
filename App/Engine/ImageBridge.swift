import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import PixCodecs

/// Converts between ImageIO/CoreGraphics images and the codecs' straight-alpha RGBA buffers.
enum ImageBridge {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 8-bit RGBA, non-premultiplied alpha, sRGB: what every PixCodecs encoder expects.
    static var rgbaFormat: vImage_CGImageFormat {
        vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue))!
    }

    /// Decode with ImageIO, applying the EXIF orientation. Nil when ImageIO can't read it.
    static func decodeWithImageIO(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func rgba(from cgImage: CGImage) throws -> RGBAImage {
        let buffer = try vImage_Buffer(cgImage: cgImage, format: rgbaFormat)
        defer { buffer.free() }
        return RGBAImage(buffer: buffer)
    }

    static func cgImage(from image: RGBAImage) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(image.pixels) as CFData) else { return nil }
        return CGImage(
            width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: image.width * 4, space: sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension RGBAImage {
    /// Copy a 4-channel 8-bit vImage buffer, dropping any row padding.
    init(buffer: vImage_Buffer) {
        let w = Int(buffer.width), h = Int(buffer.height), stride = w * 4
        var px = [UInt8](repeating: 0, count: stride * h)
        px.withUnsafeMutableBytes { dst in
            for y in 0..<h {
                memcpy(dst.baseAddress! + y * stride, buffer.data + y * buffer.rowBytes, stride)
            }
        }
        self.init(width: w, height: h, pixels: px)
    }

    /// Run `body` on a temporary vImage buffer holding a copy of the pixels.
    func withVImageBuffer<T>(_ body: (inout vImage_Buffer) throws -> T) throws -> T {
        var buffer = try vImage_Buffer(width: width, height: height, bitsPerPixel: 32)
        defer { buffer.free() }
        let stride = width * 4
        pixels.withUnsafeBytes { src in
            for y in 0..<height {
                memcpy(buffer.data + y * buffer.rowBytes, src.baseAddress! + y * stride, stride)
            }
        }
        return try body(&buffer)
    }
}
