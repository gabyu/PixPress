import SwiftUI
import XCTest
@testable import PixPress

@MainActor
final class AboutTests: XCTestCase {
    func testEveryLinkedLibraryShipsItsLicense() throws {
        let entries = LicenseEntry.all
        let names = Set(entries.map(\.name))
        XCTAssertEqual(names.count, entries.count)
        for name in ["PixPress", "Squoosh", "MozJPEG", "libwebp", "libwebp2", "libavif", "libaom", "dav1d", "libjxl", "Brotli",
                     "Highway", "skcms", "libimagequant", "QOI", "oxipng", "resize", "hqx", "zopfli", "Sparkle"] {
            XCTAssertTrue(names.contains(name), name)
        }
        for e in entries { XCTAssertNotNil(URL(string: e.url), e.name) }

        let view = AboutView().frame(width: 800, height: 600).environment(\.colorScheme, .dark)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-about.png")
        try SnapshotTests.render(view, size: CGSize(width: 800, height: 600)).write(to: out)
    }
}
