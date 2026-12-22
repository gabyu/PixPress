import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

/// Renders the main window with its real toolbar, to review the toolbar controls.
@MainActor
final class ToolbarSnapshotTests: XCTestCase {
    func testToolbarSnapshot() async throws {
        let editor = EditorModel()
        editor.zoom = 1.851 / editor.pixelScale
        let root = RootView(mode: .constant(.editor), editor: editor, settings: AppSettings(),
                            presets: PresetStore(), batch: BatchModel(), watch: WatchModel())
            .frame(width: 1100, height: 640)
            .preferredColorScheme(.dark)
        let controller = NSHostingController(rootView: root)
        controller.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unifiedCompact
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(CGSize(width: 1100, height: 640))
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(800))
        let frame = try XCTUnwrap(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-toolbar.png")
        try png.write(to: out)
        print("SNAPSHOT \(out.path)")
    }

    /// The focus ring must not paint anything outside the button's own bounds.
    func testFocusRingStaysInsideTheButton() throws {
        let margin: CGFloat = 10
        func bitmap(focused: Bool) throws -> NSBitmapImageRep {
            let button = Button("Editor") {}
                .buttonStyle(CompactToolbarButtonStyle(selected: true, focused: focused, padding: 11))
                .fixedSize().padding(margin).background(Color.black)
            let png = try SnapshotTests.render(button, size: NSHostingView(rootView: button).fittingSize)
            let name = "pixpress-focus-\(focused).png"
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name))
            return try XCTUnwrap(NSBitmapImageRep(data: png))
        }
        let off = try bitmap(focused: false), on = try bitmap(focused: true)
        let scale = CGFloat(on.pixelsHigh) / (20 + 2 * margin)
        let inset = Int(margin * scale)
        var inside = 0, outside = 0
        for y in 0..<on.pixelsHigh {
            for x in 0..<on.pixelsWide where on.colorAt(x: x, y: y) != off.colorAt(x: x, y: y) {
                let isIn = (inset..<on.pixelsWide - inset).contains(x) && (inset..<on.pixelsHigh - inset).contains(y)
                if isIn { inside += 1 } else { outside += 1 }
            }
        }
        XCTAssertGreaterThan(inside, 100, "sanity: the ring is drawn")
        XCTAssertEqual(outside, 0)
    }
}
