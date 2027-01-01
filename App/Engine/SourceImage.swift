import CoreGraphics
import Foundation
import PixCodecs
import UniformTypeIdentifiers

/// What the canvas needs to draw an image.
struct DisplayImage: @unchecked Sendable {
    let cgImage: CGImage
    let width: Int
    let height: Int
}

/// Facts about the original shown in the status bar.
struct OriginalInfo: Sendable {
    let name: String
    let formatName: String
    let width: Int
    let height: Int
    let fileSize: Int
}

/// An image opened in the editor.
struct SourceImage: @unchecked Sendable {
    let url: URL?
    let name: String
    let fileSize: Int
    let formatName: String
    let rgba: RGBAImage
    let cgImage: CGImage
    /// Set for an animated GIF, WebP or PNG. `rgba` and `cgImage` are its first frame.
    var animation: AnimatedImage?
    /// Plays it in the preview.
    var player: FrameReader?

    var width: Int { rgba.width }
    var height: Int { rgba.height }
    var display: DisplayImage { DisplayImage(cgImage: cgImage, width: width, height: height) }
    var info: OriginalInfo { OriginalInfo(name: name, formatName: formatName, width: width, height: height, fileSize: fileSize) }

    /// First, fast stage of opening: the file bytes and ImageIO's decode, enough to show the original.
    struct Opened: @unchecked Sendable {
        let url: URL
        let data: Data
        let cgImage: CGImage?
        var info: OriginalInfo? {
            guard let cgImage else { return nil }
            let ext = url.pathExtension.lowercased()
            let format = UTType(filenameExtension: ext)?.preferredFilenameExtension?.uppercased() ?? ext.uppercased()
            return OriginalInfo(name: url.lastPathComponent, formatName: format, width: cgImage.width,
                                height: cgImage.height, fileSize: data.count)
        }
        var display: DisplayImage? {
            cgImage.map { DisplayImage(cgImage: $0, width: $0.width, height: $0.height) }
        }
    }

    static func read(url: URL) throws -> Opened {
        let data = try Data(contentsOf: url)
        return Opened(url: url, data: data, cgImage: ImageBridge.decodeWithImageIO(data))
    }

    /// Second stage: RGBA pixels for the encoders.
    static func finish(_ opened: Opened) throws -> SourceImage {
        let url = opened.url, data = opened.data
        let rgba: RGBAImage
        if let cg = opened.cgImage {
            rgba = try ImageBridge.rgba(from: cg)
        } else {
            rgba = try decodePixels(data, url: url)
        }
        guard let display = opened.cgImage ?? ImageBridge.cgImage(from: rgba) else {
            throw LoadError.unreadable(url.lastPathComponent)
        }
        let ext = url.pathExtension.lowercased()
        let format = UTType(filenameExtension: ext)?.preferredFilenameExtension?.uppercased() ?? ext.uppercased()
        let animation = FrameReader.animation(in: data)
        return SourceImage(url: url, name: url.lastPathComponent, fileSize: data.count, formatName: format,
                           rgba: rgba, cgImage: display, animation: animation,
                           player: animation == nil ? nil : FrameReader(data))
    }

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
