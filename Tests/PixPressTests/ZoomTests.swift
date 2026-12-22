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

    func testLabelsAreWholePercentsAndStopsAreKept() {
        let model = EditorModel()
        for (zoom, label) in [(5.0, "5%"), (12.5, "13%"), (33.3, "33%"), (66.6, "67%"), (185.1, "185%"), (3200, "3200%")] {
            model.zoom = CGFloat(zoom / 100.0) / model.pixelScale
            XCTAssertEqual(model.displayPercentText, label)
        }
        model.zoom = CGFloat(5.0 / 100.0) / model.pixelScale
        model.stepZoom(-1)
        XCTAssertEqual(model.displayPercentText, "5%", "stays at the lowest stop")
    }
}

final class ScrollIntentTests: XCTestCase {
    func testWheelZoomsTrackpadPansModifiersZoom() {
        XCTAssertEqual(ScrollIntent.of(precise: false, command: false, option: false), .zoom, "mouse wheel")
        XCTAssertEqual(ScrollIntent.of(precise: true, command: false, option: false), .pan, "trackpad scroll")
        XCTAssertEqual(ScrollIntent.of(precise: true, command: true, option: false), .zoom)
        XCTAssertEqual(ScrollIntent.of(precise: true, command: false, option: true), .zoom)
    }

    func testZoomFactorDirectionAndLimits() {
        XCTAssertGreaterThan(ScrollIntent.zoomFactor(deltaY: 1, precise: false), 1, "scroll up zooms in")
        XCTAssertLessThan(ScrollIntent.zoomFactor(deltaY: -1, precise: false), 1)
        XCTAssertEqual(ScrollIntent.zoomFactor(deltaY: 1, precise: false), 1.15, accuracy: 1e-9)
        XCTAssertEqual(ScrollIntent.zoomFactor(deltaY: 100, precise: false),
                       ScrollIntent.zoomFactor(deltaY: 6, precise: false), "fast wheel spins are capped")
        XCTAssertEqual(ScrollIntent.zoomFactor(deltaY: 0, precise: true), 1)
    }

    @MainActor
    func testWheelZoomKeepsThePointUnderTheCursorStill() {
        let model = EditorModel()
        model.canvasSize = CGSize(width: 800, height: 600)
        model.zoom = 1
        let anchor = CGPoint(x: 600, y: 200)
        // Image point under the cursor before and after zooming in.
        func imagePoint() -> CGPoint {
            let center = CGPoint(x: 400 + model.offset.width, y: 300 + model.offset.height)
            return CGPoint(x: (anchor.x - center.x) / model.zoom, y: (anchor.y - center.y) / model.zoom)
        }
        let before = imagePoint()
        model.zoom(by: ScrollIntent.zoomFactor(deltaY: 3, precise: false), anchor: anchor)
        let after = imagePoint()
        XCTAssertEqual(before.x, after.x, accuracy: 0.01)
        XCTAssertEqual(before.y, after.y, accuracy: 0.01)
        XCTAssertGreaterThan(model.zoom, 1)
    }
}
