import XCTest
@testable import PixCodecs

final class PixCodecsTests: XCTestCase {
    func testEveryCodecEncodesAndRoundTrips() {
        for codec in ImageCodec.allCases {
            let result = PixCodecs.selfTest(codec)
            XCTAssertTrue(result.passed, "\(codec.displayName): \(result.error ?? "round trip failed")")
        }
    }

    func testLosslessCodecsAreExact() throws {
        let image = PixCodecs.testImage()
        for settings: EncoderSettings in [.qoi, .webp({ var o = WebPOptions(); o.lossless = true; return o }())] {
            let data = try PixCodecs.encode(image, settings: settings)
            let back = try PixCodecs.decode(data, as: settings.codec)
            XCTAssertEqual(back, image, "\(settings.codec.displayName) should be lossless")
        }
    }

    func testPNGOptimizeShrinksOrKeeps() throws {
        let image = PixCodecs.testImage()
        let png = try PixCodecs.encode(image, settings: .oxipng(.init()))
        let again = try PixCodecs.optimizePNG(png)
        XCTAssertLessThanOrEqual(again.count, png.count + 64)
    }

    func testReducePaletteLimitsColors() throws {
        var options = PaletteOptions()
        options.colors = 8
        options.mode = .none
        let reduced = try PixCodecs.reducePalette(PixCodecs.testImage(), options: options)
        var colors = Set<UInt32>()
        for i in stride(from: 0, to: reduced.pixels.count, by: 4) {
            let p = reduced.pixels
            colors.insert(UInt32(p[i]) << 24 | UInt32(p[i + 1]) << 16 | UInt32(p[i + 2]) << 8 | UInt32(p[i + 3]))
        }
        XCTAssertLessThanOrEqual(colors.count, 8)
    }
}
