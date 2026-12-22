import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

final class CanvasPointerTests: XCTestCase {
    private func pointer(_ x: CGFloat, panning: Bool = false, movingSplit: Bool = false) -> CanvasPointer {
        .of(overDivider: CanvasPointer.isOverDivider(x: x, splitX: 400), panning: panning, movingSplit: movingSplit)
    }

    func testResizePointerOnlyAtTheDivider() {
        XCTAssertEqual(pointer(400), .moveSplit)
        XCTAssertEqual(pointer(390), .moveSplit)
        XCTAssertEqual(pointer(380), .grab)
        XCTAssertEqual(pointer(700), .grab)
    }

    func testDragsKeepTheirPointer() {
        XCTAssertEqual(pointer(400, panning: true), .grabbing, "panning across the divider stays a closed hand")
        XCTAssertEqual(pointer(700, movingSplit: true), .moveSplit, "a fast divider drag keeps its arrows")
    }
}

@MainActor
final class TargetSizeSwitchTests: XCTestCase {
    func testOffByDefaultAndFollowsPresets() {
        let model = EditorModel()
        XCTAssertFalse(model.targetSizeEnabled)
        XCTAssertNil(model.activeTargetSizeKB)

        model.apply(Preset(name: "Small", settings: ProcessSettings(), targetSizeKB: 500))
        XCTAssertEqual(model.activeTargetSizeKB, 500)
        XCTAssertFalse(model.isModified)

        model.setTargetSizeEnabled(false)
        XCTAssertTrue(model.isModified, "dropping the preset's target is a change")

        model.apply(Preset(name: "Plain", settings: ProcessSettings()))
        XCTAssertFalse(model.targetSizeEnabled)
        XCTAssertFalse(model.isModified)
    }

    func testTurningItOnStartsAtTheCurrentSizeAndOffLeavesTheResultAlone() async throws {
        let model = try await openedModel()
        let bytes = try XCTUnwrap(model.referenceBytes)
        let settings = model.settings
        model.setTargetSizeEnabled(true)
        XCTAssertEqual(model.targetSizeKB, Double(bytes) / 1024, accuracy: 1e-9)
        XCTAssertFalse(model.isEncoding)
        model.setTargetSizeEnabled(false)
        XCTAssertEqual(model.settings, settings)
        XCTAssertEqual(model.result?.data.count, bytes)
    }

    func testTurningItOffDuringASearchCancelsIt() async throws {
        let model = try await openedModel()
        let settings = model.settings
        model.setTargetSizeEnabled(true)
        model.targetSizeKB = 0.1
        model.fitToTargetSize()
        model.setTargetSizeEnabled(false)
        XCTAssertFalse(model.isFittingSize)
        try await wait { !model.isEncoding }
        XCTAssertEqual(model.settings, settings, "the cancelled search must not change the quality")
    }

    /// The window with an image open: Export is active, bottom right, level with the status bar.
    func testWindowSnapshotWithAnImage() async throws {
        let model = try await openedModel()
        let view = EditorView(model: model, presets: PresetStore())
            .frame(width: 1100, height: 640).environment(\.colorScheme, .dark)
        let png = try SnapshotTests.render(view, size: CGSize(width: 1100, height: 640))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-window.png")
        try png.write(to: out)
        print("SNAPSHOT \(out.path)")
    }

    private func wait(_ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !condition() {
            if Date() > end { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func openedModel() async throws -> EditorModel {
        let w = 480, h = 320
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            px[i] = UInt8(x * 255 / w); px[i + 1] = UInt8(y * 255 / h); px[i + 2] = UInt8((x ^ y) & 255)
        } }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-\(UUID().uuidString).png")
        try PixCodecs.encode(RGBAImage(width: w, height: h, pixels: px), settings: .oxipng(.init())).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel()
        model.open(url)
        try await wait { model.result != nil && !model.isEncoding }
        return model
    }
}
