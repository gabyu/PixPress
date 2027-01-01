import CoreGraphics
import Foundation
import ImageIO
import PixCodecs

/// Frames of an animated GIF, WebP or PNG, read through ImageIO (which returns each one fully composed).
/// Not thread safe: every encode and the player open their own.
final class FrameReader: @unchecked Sendable {
    let delays: [Int]  // milliseconds, as stored
    private let source: CGImageSource
    private let ends: [Int]  // when each frame ends on screen

    /// Nil for a still image, and for formats whose extra images are not animation frames (HEIC, TIFF, icons).
    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 1,
              let type = CGImageSourceGetType(source) as String?, let keys = Self.keys[type] else { return nil }
        self.source = source
        delays = (0..<CGImageSourceGetCount(source)).map { i in
            let all = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let seconds = (all?[keys.dictionary] as? [CFString: Any])?[keys.delay] as? Double ?? 0
            return Int((seconds * 1000).rounded())
        }
        var end = 0
        ends = delays.map { end += Self.shown($0); return end }
    }

    private static let keys: [String: (dictionary: CFString, delay: CFString, loop: CFString)] = [
        "com.compuserve.gif": (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime,
                               kCGImagePropertyGIFLoopCount),
        "public.png": (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime,
                       kCGImagePropertyAPNGLoopCount),
        "org.webmproject.webp": (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime,
                                 kCGImagePropertyWebPLoopCount),
    ]

    /// Browsers show frames of 10 ms or less for 100 ms; the preview does the same.
    private static func shown(_ delay: Int) -> Int { delay <= 10 ? 100 : delay }

    var duration: Int { ends.last ?? 0 }
    func index(at time: Int) -> Int { ends.firstIndex { time < $0 } ?? ends.count - 1 }
    func start(of index: Int) -> Int { index == 0 ? 0 : ends[index - 1] }
    func end(of index: Int) -> Int { ends[index] }

    func image(_ index: Int) -> CGImage? { CGImageSourceCreateImageAtIndex(source, index, nil) }

    enum Failure: LocalizedError {
        case frame(Int)
        var errorDescription: String? {
            switch self { case .frame(let i): "Frame \(i + 1) of the animation can't be read." }
        }
    }

    /// How many times the animation plays; 0 = forever.
    private func plays(_ data: Data) -> Int {
        guard let type = CGImageSourceGetType(source) as String?, let keys = Self.keys[type] else { return 0 }
        if type == "com.compuserve.gif" {
            // The file stores repeats after the first play, and ImageIO's reading of it has varied: take the bytes.
            guard let mark = data.range(of: Data("NETSCAPE2.0\u{03}\u{01}".utf8)), mark.upperBound + 2 <= data.endIndex
            else { return 1 }
            let repeats = Int(data[mark.upperBound]) | Int(data[mark.upperBound + 1]) << 8
            return repeats == 0 ? 0 : repeats + 1
        }
        let all = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        return (all?[keys.dictionary] as? [CFString: Any])?[keys.loop] as? Int ?? 0
    }

    /// The animation in `data` for the encoders, or nil when it is a still image.
    static func animation(in data: Data) -> AnimatedImage? {
        guard let first = FrameReader(data) else { return nil }
        return AnimatedImage(delays: first.delays, plays: first.plays(data)) {
            guard let reader = FrameReader(data) else { throw Failure.frame(0) }
            return { i in
                guard let image = reader.image(i) else { throw Failure.frame(i) }
                return try ImageBridge.rgba(from: image)
            }
        }
    }
}

/// Runs work off the main actor and, unlike a bare detached task, stops it when the calling task is cancelled.
func inBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
    let task = Task.detached(priority: .userInitiated) { try work() }
    return await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
}
