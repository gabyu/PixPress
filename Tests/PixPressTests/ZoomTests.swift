import XCTest
@testable import PixPress

@MainActor
final class ZoomTests: XCTestCase {
    func testStepsThroughFixedStopsBothWays() {
        let model = EditorModel()
        model.zoomToActualSize()
        XCTAssertEqual(model.displayPercentText, "100%")

        model.stepZoom(1)
        XCTAssertEqual(model.displayPercentText, "125%")
        model.stepZoom(-1); model.stepZoom(-1)
        XCTAssertEqual(model.displayPercentText, "90%")

        // From an in-between zoom (pinch), the next stop above and below.
        model.zoom = CGFloat(47.0 / 100) / model.pixelScale
        model.stepZoom(1)
        XCTAssertEqual(model.displayPercentText, "50%")
        model.zoom = CGFloat(47.0 / 100) / model.pixelScale
        model.stepZoom(-1)
        XCTAssertEqual(model.displayPercentText, "40%")
    }

    func testListedStopsAndFractionalLabels() {
        let model = EditorModel()
        for stop in [5.0, 12.5, 33.3, 66.6] {
            model.zoom = CGFloat(stop / 100.0) / model.pixelScale
            XCTAssertEqual(model.displayPercentText, stop == stop.rounded() ? "\(Int(stop))%" : "\(stop)%")
        }
        model.zoom = CGFloat(5.0 / 100.0) / model.pixelScale
        model.stepZoom(-1)
        XCTAssertEqual(model.displayPercentText, "5%", "stays at the lowest stop")
    }
}
