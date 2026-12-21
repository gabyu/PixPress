import XCTest
@testable import PixCodecs

final class QualitySearchTests: XCTestCase {
    func testFindsHighestQualityUnderBudget() throws {
        // Fake encoder: size grows with quality.
        let outcome = try QualitySearch.best(targetBytes: 500) { q in (q, q * 10) }
        XCTAssertEqual(outcome.quality, 50)
        XCTAssertTrue(outcome.fits)
    }

    func testReportsWhenBudgetUnreachable() throws {
        let outcome = try QualitySearch.best(targetBytes: 5) { q in (q, 100 + q) }
        XCTAssertEqual(outcome.quality, 0)
        XCTAssertFalse(outcome.fits)
    }

    func testRealEncoderLandsUnderBudget() throws {
        let image = PixCodecs.testImage(width: 256, height: 256)
        let settings = EncoderSettings.defaults(for: .webp)
        let full = try PixCodecs.encode(image, settings: settings.withQuality(100)).count
        let target = full / 2
        let outcome = try QualitySearch.best(targetBytes: target) { q in
            let data = try PixCodecs.encode(image, settings: settings.withQuality(q))
            return (data, data.count)
        }
        XCTAssertTrue(outcome.fits)
        XCTAssertLessThanOrEqual(outcome.size, target)
    }

    func testQualityAccessors() {
        XCTAssertEqual(EncoderSettings.defaults(for: .mozjpeg).quality, 75)
        XCTAssertNil(EncoderSettings.defaults(for: .oxipng).quality)
        var lossless = WebPOptions(); lossless.lossless = true
        XCTAssertNil(EncoderSettings.webp(lossless).quality)
        XCTAssertEqual(EncoderSettings.defaults(for: .jxl).withQuality(100).quality, 99)
    }
}
