import PixCodecs
import PixWorkflow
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
        try snapshot(model, name: "pixpress-inspector.png")

        let palette = EditorModel()
        palette.settings.palette.enabled = true
        palette.settings.palette.options.colors = 8
        palette.settings.palette.options.mode = .halftone
        try snapshot(palette, name: "pixpress-inspector-halftone.png")

        palette.settings.palette.options.mode = .latticeBoltzmann
        try snapshot(palette, name: "pixpress-inspector-lattice.png")
    }

    private func snapshot(_ model: EditorModel, name: String) throws {
        let view = InspectorView(model: model, presets: PresetStore())
            .frame(width: 300, height: 760)
            .background(Theme.panel)
            .environment(\.colorScheme, .dark)
        let png = try Self.render(view, size: CGSize(width: 300, height: 760))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try png.write(to: out)
        print("SNAPSHOT \(out.path)")
    }
}
