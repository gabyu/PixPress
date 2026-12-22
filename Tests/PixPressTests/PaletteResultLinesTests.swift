import AppKit
import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

/// "Result colors" and "File size" appear under Reduce palette only while Anti-alias is on.
@MainActor
final class PaletteResultLinesTests: XCTestCase {
    func encodeResult(antiAlias: Bool, colors: Int? = 5708, bytes: Int = 14_336) throws -> EncodeResult {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var settings = ProcessSettings()
        settings.palette.enabled = true
        settings.palette.options.antiAlias = antiAlias
        return EncodeResult(data: Data(count: bytes), preview: try XCTUnwrap(ctx.makeImage()), width: 1, height: 1,
                            duration: .zero, settings: settings, fitsTarget: true, colorCount: colors)
    }

    // MARK: The rule

    func testHiddenWhenAntiAliasIsOffWhateverTheResult() throws {
        XCTAssertNil(PaletteResultLines.lines(antiAlias: false, result: nil))
        XCTAssertNil(PaletteResultLines.lines(antiAlias: false, result: try encodeResult(antiAlias: false)))
        XCTAssertNil(PaletteResultLines.lines(antiAlias: false, result: try encodeResult(antiAlias: true)),
                     "even a result that was anti-aliased: the switch decides")
    }

    func testHiddenUntilThereIsAResult() {
        XCTAssertNil(PaletteResultLines.lines(antiAlias: true, result: nil))
    }

    func testShowsTheNumbersWhenOnAndFresh() throws {
        let lines = try XCTUnwrap(PaletteResultLines.lines(antiAlias: true, result: try encodeResult(antiAlias: true)))
        XCTAssertEqual(lines.colors, 5708.formatted())
        XCTAssertEqual(lines.fileSize, Format.bytes(14_336))
        let noCount = try XCTUnwrap(PaletteResultLines.lines(antiAlias: true, result: try encodeResult(antiAlias: true, colors: nil)))
        XCTAssertEqual(noCount.colors, "—")
    }

    func testNeverShowsStaleNumbersRightAfterSwitchingOn() throws {
        // The switch just went on; the encode on screen is still the indexed one.
        let lines = try XCTUnwrap(PaletteResultLines.lines(antiAlias: true, result: try encodeResult(antiAlias: false, colors: 8)))
        XCTAssertEqual(lines, .init(colors: "…", fileSize: "…"))
    }

    func testFollowsTheLiveResult() throws {
        let first = PaletteResultLines.lines(antiAlias: true, result: try encodeResult(antiAlias: true, colors: 100, bytes: 1_000))
        let second = PaletteResultLines.lines(antiAlias: true, result: try encodeResult(antiAlias: true, colors: 900, bytes: 9_000))
        XCTAssertNotEqual(first, second)
    }

    // MARK: The real panel

    /// Every piece of text VoiceOver would read from a view, found by laying it out in a hidden window.
    func visibleText<V: View>(_ view: V, size: CGSize) async throws -> [String] {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        var found: [String] = []
        func walk(_ element: Any, depth: Int) {
            guard depth < 40 else { return }
            if let e = element as? NSAccessibilityElementProtocol & NSObjectProtocol {
                _ = e
            }
            let obj = element as AnyObject
            for selector in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                if obj.responds(to: Selector(selector)),
                   let value = obj.perform(Selector(selector))?.takeUnretainedValue() as? String, !value.isEmpty {
                    found.append(value)
                }
            }
            if obj.responds(to: Selector(("accessibilityChildren"))),
               let kids = obj.perform(Selector(("accessibilityChildren")))?.takeUnretainedValue() as? [Any] {
                for kid in kids { walk(kid, depth: depth + 1) }
            }
        }
        walk(host, depth: 0)
        return found
    }

    func testThePanelShowsAndHidesTheLinesWithTheSwitch() async throws {
        let model = EditorModel()
        model.settings.palette.enabled = true
        model.settings.palette.options.colors = 8
        model.settings.palette.options.antiAlias = false

        func panelText(_ result: EncodeResult?) async throws -> [String] {
            let options = Binding(get: { model.settings.palette.options }, set: { model.settings.palette.options = $0 })
            let view = VStack(alignment: .leading, spacing: 12) {
                PalettePanel(options: options, result: result, isEncoding: false)
            }
            .padding(14).frame(width: 300).background(Theme.panel)
            return try await visibleText(view, size: CGSize(width: 300, height: 600))
        }

        // Off: a result exists, but the lines are not there.
        var text = try await panelText(try encodeResult(antiAlias: false, colors: 8, bytes: 3_000))
        XCTAssertTrue(text.contains("Anti-alias"), "sanity: the panel's text is readable here: \(text)")
        XCTAssertFalse(text.contains("Result colors"), "\(text)")
        XCTAssertFalse(text.contains("File size"), "\(text)")

        // On, with a fresh result: both lines and their values.
        model.settings.palette.options.antiAlias = true
        text = try await panelText(try encodeResult(antiAlias: true, colors: 5708, bytes: 14_336))
        XCTAssertTrue(text.contains("Result colors"), "\(text)")
        XCTAssertTrue(text.contains("File size"), "\(text)")
        XCTAssertTrue(text.contains(5708.formatted()), "\(text)")

        // On, but nothing encoded yet: nothing to show.
        text = try await panelText(nil)
        XCTAssertFalse(text.contains("Result colors"), "\(text)")

        // And off again: gone.
        model.settings.palette.options.antiAlias = false
        text = try await panelText(try encodeResult(antiAlias: true, colors: 5708))
        XCTAssertFalse(text.contains("Result colors"), "\(text)")
        XCTAssertFalse(text.contains("File size"), "\(text)")
    }
}
