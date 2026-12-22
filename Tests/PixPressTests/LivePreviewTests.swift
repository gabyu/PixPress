import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

/// Drives the real editor model the way the UI does: open a file, change settings, wait for the preview.
@MainActor
final class LivePreviewTests: XCTestCase {
    func waitUntil(_ what: String, timeout: Double = 20, _ condition: @escaping @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    func testAntiAliasUpdatesThePreviewColorCountAndFileSize() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressLive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var px = [UInt8](repeating: 255, count: 160 * 120 * 4)
        for y in 0..<120 { for x in 0..<160 {
            let i = (y * 160 + x) * 4
            px[i] = UInt8(x * 255 / 159); px[i + 1] = UInt8(y * 255 / 119); px[i + 2] = UInt8((x + y) * 255 / 278)
        } }
        let url = dir.appendingPathComponent("gradient.png")
        try PixCodecs.encode(RGBAImage(width: 160, height: 120, pixels: px), settings: .oxipng(.init())).write(to: url)

        let model = EditorModel()
        model.open(url)
        try await waitUntil("first encode") { model.result != nil && !model.isEncoding }

        model.codec = .oxipng
        model.settings.palette.enabled = true
        model.settings.palette.options.colors = 8
        model.settings.palette.options.mode = .floydSteinberg
        try await waitUntil("indexed preview") { (model.result?.colorCount ?? 99_999) <= 8 && !model.isEncoding }
        let indexed = try XCTUnwrap(model.result)
        XCTAssertEqual(indexed.preview.width, 160)

        model.settings.palette.options.antiAlias = true
        try await waitUntil("anti-aliased preview") { (model.result?.colorCount ?? 0) > 50 && !model.isEncoding }
        let smooth = try XCTUnwrap(model.result)
        XCTAssertGreaterThan(smooth.data.count, indexed.data.count, "full colour should cost bytes")
        XCTAssertEqual(smooth.width, indexed.width, "scaled back to the target size")
        XCTAssertEqual(smooth.preview.width, indexed.preview.width)
        XCTAssertEqual(smooth.settings.palette.options.antiAlias, true)

        // Showing the result in the panel: colors and file size appear under the palette controls.
        let png = try SnapshotTests.render(
            InspectorView(model: model, presets: PresetStore()).frame(width: 300, height: 760)
                .background(Theme.panel).environment(\.colorScheme, .dark),
            size: CGSize(width: 300, height: 760))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-inspector-antialias.png")
        try png.write(to: out)
        print("SNAPSHOT \(out.path)")

        // Turning it off returns to the indexed result.
        model.settings.palette.options.antiAlias = false
        try await waitUntil("indexed again") { (model.result?.colorCount ?? 99_999) <= 8 && !model.isEncoding }
    }

    func testAntiAliasRidesAlongWithAppliedPresets() async throws {
        let model = EditorModel()
        var s = ProcessSettings(encoder: .defaults(for: .oxipng))
        s.palette.enabled = true
        s.palette.options.antiAlias = true
        model.apply(Preset(name: "Soft", settings: s))
        XCTAssertTrue(model.settings.palette.options.antiAlias)
        XCTAssertFalse(model.isModified)
        model.settings.palette.options.antiAlias = false
        XCTAssertTrue(model.isModified, "toggling it counts as changing the preset")
    }
}
