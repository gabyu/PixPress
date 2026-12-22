import SwiftUI
import XCTest
@testable import PixPress

final class SliderScaleTests: XCTestCase {
    private let colors = 2.0...256.0

    func testLogarithmicScaleGivesLowCountsMostOfTheTrack() {
        let s = SliderScale.logarithmic
        XCTAssertEqual(s.fraction(of: 2, in: colors), 0, accuracy: 1e-9)
        XCTAssertEqual(s.fraction(of: 256, in: colors), 1, accuracy: 1e-9)
        XCTAssertEqual(s.fraction(of: 64, in: colors), 5.0 / 7, accuracy: 1e-9, "2 to 64 takes 5 of the 7 doublings")
        XCTAssertEqual(SliderScale.linear.fraction(of: 64, in: colors), 62.0 / 254, accuracy: 1e-9)
    }

    func testEveryColorCountRoundTripsThroughItsPosition() {
        for n in 2...256 {
            let f = SliderScale.logarithmic.fraction(of: Double(n), in: colors)
            XCTAssertEqual(SliderScale.logarithmic.value(at: f, in: colors, step: 1), Double(n))
        }
    }

    /// The inspector's track is about 258 pt wide: a one-point drag must be able to land on every low count.
    func testDraggingCanReachEveryCountUpTo32() {
        let reached = Set((0...258).map { SliderScale.logarithmic.value(at: Double($0) / 258, in: colors, step: 1) })
        for n in 2...32 { XCTAssertTrue(reached.contains(Double(n)), "\(n)") }
    }

    func testOutOfRangePositionsClamp() {
        XCTAssertEqual(SliderScale.logarithmic.value(at: -1, in: colors, step: 1), 2)
        XCTAssertEqual(SliderScale.logarithmic.value(at: 2, in: colors, step: 1), 256)
    }

    func testTypedCountsClampToTheRange() {
        var stored = 16
        let b = CountRow.clamped(Binding(get: { stored }, set: { stored = $0 }), to: 2...256)
        b.wrappedValue = 0; XCTAssertEqual(stored, 2)
        b.wrappedValue = 999; XCTAssertEqual(stored, 256)
        b.wrappedValue = 11; XCTAssertEqual(stored, 11)
    }
}

@MainActor
final class ToolbarControlsTests: XCTestCase {
    private func size<V: View>(_ view: V) -> CGSize { NSHostingView(rootView: view).fittingSize }

    func testReadoutHasRoomAroundTheWidestZoomAndNeverResizes() {
        let bare = size(Text("3200%").font(.system(size: 12)).monospacedDigit().fixedSize()).width
        XCTAssertGreaterThanOrEqual(size(ZoomReadout(text: "3200%")).width, bare + 12)
        XCTAssertEqual(size(ZoomReadout(text: "5%")).width, size(ZoomReadout(text: "3200%")).width)
    }

    func testExportButtonIsAsTallAsACollapsedSectionRow() {
        let row = size(InspectorSection(title: "Resize", isEnabled: .constant(false)) { EmptyView() }.frame(width: 300))
        let button = size(ExportButton(action: {}).frame(width: 300))
        XCTAssertEqual(row.height, 40)
        XCTAssertEqual(button.height, row.height)
    }

    func testPillsAreSizedToTheirLabels() {
        XCTAssertLessThan(size(ModeSwitch(mode: .constant(.editor))).width, 195, "three labels, no spare room")
        XCTAssertLessThan(size(ZoomControls(model: EditorModel())).width, 125, "was 130")
    }
}
