import CoreGraphics
import Foundation
import PixCodecs
import UniformTypeIdentifiers

/// An image opened in the editor.
struct SourceImage: @unchecked Sendable {
    let url: URL?
    let name: String
    let fileSize: Int
    let formatName: String
    let rgba: RGBAImage
    let cgImage: CGImage

    var width: Int { rgba.width }
    var height: Int { rgba.height }

    enum LoadError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let name): "PixPress can't read “\(name)”."
            }
        }
    }

    /// Decode any supported file to RGBA (ImageIO first, then PixPress's own decoders).
    static func decodePixels(_ data: Data, url: URL) throws -> RGBAImage {
        if let cg = ImageBridge.decodeWithImageIO(data) { return try ImageBridge.rgba(from: cg) }
        if let decoded = decodeWithCodecs(data, ext: url.pathExtension.lowercased()) { return decoded }
        throw LoadError.unreadable(url.lastPathComponent)
    }

    static func load(url: URL) throws -> SourceImage {
        let data = try Data(contentsOf: url)
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let rgba = try decodePixels(data, url: url)
        guard let display = ImageBridge.cgImage(from: rgba) else { throw LoadError.unreadable(name) }

        let type = UTType(filenameExtension: ext)
        let formatName = type?.preferredFilenameExtension?.uppercased() ?? ext.uppercased()
        return SourceImage(url: url, name: name, fileSize: data.count, formatName: formatName,
                           rgba: rgba, cgImage: display)
    }

    /// Extensions PixPress offers to open (folders dropped on the batch are filtered with this).
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "tif", "tiff", "bmp", "heic", "heif", "webp", "avif", "jxl", "qoi", "wp2",
    ]

    /// Formats ImageIO may lack (QOI, older macOS without JPEG XL), tried by extension first.
    private static func decodeWithCodecs(_ data: Data, ext: String) -> RGBAImage? {
        let byExtension: [String: ImageCodec] = [
            "qoi": .qoi, "wp2": .wp2, "jxl": .jxl, "avif": .avif, "webp": .webp, "jpg": .mozjpeg, "jpeg": .mozjpeg,
        ]
        var order: [ImageCodec] = [.qoi, .jxl, .avif, .webp, .wp2, .mozjpeg]
        if let first = byExtension[ext] {
            order.removeAll { $0 == first }
            order.insert(first, at: 0)
        }
        for codec in order {
            if let image = try? PixCodecs.decode(data, as: codec) { return image }
        }
        return nil
    }
}
