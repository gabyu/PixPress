import CoreGraphics
import Foundation
import PixCodecs
import PixWorkflow

/// An encode for the editor: the bytes plus a decoded preview of them.
struct EncodeResult: @unchecked Sendable {
    let data: Data
    let preview: CGImage
    let width: Int
    let height: Int
    let duration: Duration
    let settings: ProcessSettings
    let fitsTarget: Bool
    /// Plays the encoded file; nil for a still image.
    var player: FrameReader?
}

/// The editor's side of `Pipeline`: timing and a preview image decoded from the real output.
enum Processing {
    enum Failure: LocalizedError {
        case preview
        var errorDescription: String? { "Could not display the encoded image." }
    }

    static func run(_ source: RGBAImage, animation: AnimatedImage? = nil, settings: ProcessSettings,
                    targetBytes: Int? = nil) throws -> EncodeResult {
        let clock = ContinuousClock()
        let start = clock.now
        let output = try Pipeline.run(source, animation: animation, settings: settings, targetBytes: targetBytes)
        let duration = clock.now - start
        let player = animation != nil && settings.keepsAnimation ? FrameReader(output.data) : nil
        let preview = try player?.image(0) ?? previewImage(output.data, codec: output.settings.encoder.codec)
        return EncodeResult(data: output.data, preview: preview, width: output.width, height: output.height,
                            duration: duration, settings: output.settings, fitsTarget: output.fitsTarget, player: player)
    }

    /// Decode the encoded bytes for display, so the preview shows real codec artifacts.
    static func previewImage(_ data: Data, codec: ImageCodec) throws -> CGImage {
        if codec == .oxipng || codec == .gif {
            guard let cg = ImageBridge.decodeWithImageIO(data) else { throw Failure.preview }
            return cg
        }
        let rgba = try PixCodecs.decode(data, as: codec)
        guard let cg = ImageBridge.cgImage(from: rgba) else { throw Failure.preview }
        return cg
    }
}
