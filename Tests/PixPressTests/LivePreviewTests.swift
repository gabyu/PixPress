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

    func testPaletteAndDitheringUpdateTheResult() async throws {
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
        try await waitUntil("full colour PNG") { model.result?.settings == model.settings && !model.isEncoding }
        let full = try XCTUnwrap(model.result)

        model.settings.palette.enabled = true
        model.settings.palette.options.colors = 8
        XCTAssertEqual(model.settings.palette.options.mode, DitherMode.none, "no dithering unless it is chosen")
        try await waitUntil("8 colours") { model.result?.settings == model.settings && !model.isEncoding }
        let plain = try XCTUnwrap(model.result)
        XCTAssertLessThan(plain.data.count, full.data.count)

        model.settings.palette.options.mode = .floydSteinberg
        try await waitUntil("dithered") { model.result?.settings == model.settings && !model.isEncoding }
        let dithered = try XCTUnwrap(model.result)
        XCTAssertNotEqual(dithered.data, plain.data)
        XCTAssertEqual(dithered.preview.width, 160)
    }
}
