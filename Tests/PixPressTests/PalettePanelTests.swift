import PixCodecs
import SwiftUI
import XCTest
@testable import PixPress

@MainActor
final class PalettePanelTests: XCTestCase {
    /// Text the rendered view exposes to accessibility.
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

    func testPanelShowsNoDitherAmountByDefaultAndNoAntiAlias() async throws {
        var options = PaletteOptions()
        func text() async throws -> [String] {
            let view = VStack(alignment: .leading, spacing: 12) { PalettePanel(options: .constant(options)) }
                .padding(14).frame(width: 300).background(Theme.panel)
            return try await visibleText(view, size: CGSize(width: 300, height: 600))
        }
        var found = try await text()
        XCTAssertTrue(found.contains("Dithering"), "sanity: the panel's text is readable here: \(found)")
        XCTAssertFalse(found.contains("Anti-alias"), "\(found)")
        XCTAssertFalse(found.contains(DitherMode.floydSteinberg.amountLabel), "\(found)")

        options.mode = .floydSteinberg
        found = try await text()
        XCTAssertTrue(found.contains(DitherMode.floydSteinberg.amountLabel), "\(found)")
    }
}
