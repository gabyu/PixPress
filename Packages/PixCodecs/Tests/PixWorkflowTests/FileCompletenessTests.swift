import CoreGraphics
import ImageIO
import PixCodecs
import UniformTypeIdentifiers
import XCTest
@testable import PixWorkflow

final class FileCompletenessTests: XCTestCase {
    private func check(_ data: Data, _ name: String, lastByteMatters: Bool = true, decodes: (Data) -> Bool) {
        XCTAssertTrue(FileCompleteness.isComplete(data), name)
        for cut in [data.count / 4, data.count / 2, data.count * 9 / 10] + (lastByteMatters ? [data.count - 1] : []) {
            let part = Data(data.prefix(cut))
            XCTAssertFalse(FileCompleteness.isComplete(part) && decodes(part), "\(name) cut at \(cut) of \(data.count)")
        }
    }

    func testOurOwnFormats() throws {
        let image = PixCodecs.testImage(width: 200, height: 150)
        for codec in ImageCodec.allCases {
            let data = try PixCodecs.encode(image, settings: .defaults(for: codec))
            check(data, codec.displayName) { (try? PixCodecs.decode($0, as: codec)) != nil }
        }
    }

    func testFilesWrittenByMacOS() throws {
        let image = PixCodecs.testImage(width: 200, height: 150)
        let cg = CGImage(width: 200, height: 150, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 800,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: CGDataProvider(data: Data(image.pixels) as CFData)!, decode: nil,
                         shouldInterpolate: false, intent: .defaultIntent)!
        for type in [UTType.jpeg, .png, .heic, .tiff, .gif, .bmp] {
            let data = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
            // An embedded thumbnail has its own JPEG end marker.
            CGImageDestinationAddImage(dest, cg, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            // The last byte of a GIF or TIFF holds no pixels.
            check(data as Data, type.identifier, lastByteMatters: type != .gif && type != .tiff) {
                CGImageSourceCreateWithData($0 as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } != nil
            }
        }
    }

    func testDataAfterTheImageIsFine() throws {
        let jpeg = try PixCodecs.encode(PixCodecs.testImage(), settings: .defaults(for: .mozjpeg))
        XCTAssertTrue(FileCompleteness.isComplete(jpeg + Data("trailer".utf8)))
        XCTAssertTrue(FileCompleteness.isComplete(Data()))
    }
}
