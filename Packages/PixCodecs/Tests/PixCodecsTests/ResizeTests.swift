import XCTest
@testable import PixCodecs

final class ResizeTests: XCTestCase {
    func testEveryMethodProducesRequestedSize() throws {
        let image = PixCodecs.testImage(width: 40, height: 30)
        for method in ResizeMethod.allCases {
            for linear in [false, true] {
                let out = try PixCodecs.resize(image, width: 97, height: 61, method: method,
                                               premultiply: true, linearRGB: linear)
                XCTAssertEqual(out.width, 97, method.displayName)
                XCTAssertEqual(out.height, 61, method.displayName)
                XCTAssertEqual(out.pixels.count, 97 * 61 * 4)
            }
        }
    }

    func testDownscaleKeepsFlatColor() throws {
        let px = [UInt8](repeating: 0, count: 64 * 64 * 4).enumerated().map { i, _ in
            [UInt8(200), 100, 50, 255][i % 4]
        }
        let flat = RGBAImage(width: 64, height: 64, pixels: px)
        let out = try PixCodecs.resize(flat, width: 16, height: 16, method: .lanczos3)
        XCTAssertEqual(Array(out.pixels[0..<4]), [200, 100, 50, 255])
    }

    func testHqxDoublesExactly() throws {
        let image = PixCodecs.testImage(width: 8, height: 8)
        let out = try PixCodecs.resize(image, width: 16, height: 16, method: .hqx)
        XCTAssertEqual(out.width, 16)
    }
}
