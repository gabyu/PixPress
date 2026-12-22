import XCTest
@testable import PixPress

final class UpdateTests: XCTestCase {
    /// Without these an installed copy could never update itself.
    func testTheAppKnowsItsFeedAndKey() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["SUFeedURL"] as? String,
                       "https://github.com/gabyu/PixPress/releases/latest/download/appcast.xml")
        let key = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(info["SUPublicEDKey"] as? String)))
        XCTAssertEqual(key.count, 32)
        XCTAssertNotNil(Int(try XCTUnwrap(info["CFBundleVersion"] as? String)))
    }
}
