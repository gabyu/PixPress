import SwiftUI
import XCTest
@testable import PixPress

/// Renders views to PNG so the UI can be reviewed without driving the live app.
@MainActor
final class SnapshotTests: XCTestCase {
    /// Draws a SwiftUI view in a never-shown borderless window, so AppKit-backed controls render too.
    static func render<V: View>(_ view: V, size: CGSize) throws -> Data {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testInspectorSnapshot() throws {
        let model = EditorModel()
        model.settings.resize.enabled = true
        model.settings.resize.width = 1920
        model.settings.resize.height = 1080
        model.codec = .avif
        let view = InspectorView(model: model, presets: PresetStore())
            .frame(width: 300, height: 760)
            .background(Theme.panel)
            .environment(\.colorScheme, .dark)
        let png = try Self.render(view, size: CGSize(width: 300, height: 760))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-inspector.png")
        try png.write(to: out)
        print("SNAPSHOT \(out.path)")
    }
}
