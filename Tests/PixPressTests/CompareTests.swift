import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

@MainActor
final class CompareTests: XCTestCase {
    func testTheTwoSidesHaveTheirOwnSettingsAndShareTheImage() async throws {
        let model = try await Fixture.openedModel()
        XCTAssertNil(model.compare)
        XCTAssertTrue(model.inspected === model)

        model.setComparing(true)
        let left = try XCTUnwrap(model.compare)
        XCTAssertEqual(left.settings, model.settings, "starts as a copy")
        XCTAssertEqual(left.result?.data, model.result?.data, "no second encode needed")

        let leftBytes = left.result?.data
        model.codec = .mozjpeg
        try await Fixture.wait { model.result?.settings == model.settings && !model.isEncoding }
        XCTAssertEqual(left.codec, .webp)
        XCTAssertEqual(left.result?.data, leftBytes, "changing the right leaves the left alone")

        model.editingLeft = true
        XCTAssertTrue(model.inspected === left)
        left.codec = .avif
        try await Fixture.wait { left.result?.settings == left.settings && !left.isEncoding }
        XCTAssertEqual(model.codec, .mozjpeg)
        XCTAssertEqual(left.result?.width, model.result?.width)

        try render(model, name: "pixpress-compare.png")

        model.copyToOtherSide()
        XCTAssertEqual(model.codec, .avif, "left copied to the right")

        model.setComparing(false)
        XCTAssertNil(model.compare)
        XCTAssertFalse(model.editingLeft)
        XCTAssertTrue(model.inspected === model)
    }

    func testOpeningAnotherImageFeedsBothSides() async throws {
        let model = try await Fixture.openedModel()
        model.setComparing(true)
        let left = try XCTUnwrap(model.compare)
        left.codec = .mozjpeg
        let url = try Fixture.imageFile(width: 200, height: 100)
        defer { try? FileManager.default.removeItem(at: url) }
        model.open(url)
        try await Fixture.wait { model.result?.width == 200 && left.result?.width == 200 && !left.isEncoding }
        XCTAssertEqual(left.source?.url, url)
        XCTAssertEqual(left.codec, .mozjpeg)
        XCTAssertEqual(left.settings.resize.width, 200)
    }

    func testComparingBeforeOpeningAnImage() async throws {
        let model = EditorModel()
        model.setComparing(true)
        model.compare?.codec = .qoi
        let url = try Fixture.imageFile(width: 64, height: 64)
        defer { try? FileManager.default.removeItem(at: url) }
        model.open(url)
        try await Fixture.wait { model.result != nil && model.compare?.result != nil }
        XCTAssertEqual(model.compare?.result?.settings.encoder.codec, .qoi)
    }

    private func render(_ model: EditorModel, name: String) throws {
        let view = EditorView(model: model, presets: PresetStore())
            .frame(width: 1100, height: 640).environment(\.colorScheme, .dark)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try SnapshotTests.render(view, size: CGSize(width: 1100, height: 640)).write(to: out)
        print("SNAPSHOT \(out.path)")
    }
}
