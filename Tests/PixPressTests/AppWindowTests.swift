import AppKit
import XCTest
@testable import PixPress

/// The tests run inside the real app, so they can close its window and open files with it.
@MainActor
final class AppWindowTests: XCTestCase {
    private var windows: [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.closable) } }

    private func openWithApp(_ files: [URL]) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        if files.isEmpty {
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
        } else {
            _ = try await NSWorkspace.shared.open(files, withApplicationAt: Bundle.main.bundleURL, configuration: config)
        }
    }

    /// If closing the window quit the app, this run would crash.
    func testWindowClosesReopensAndOpensFilesWhileWatching() async throws {
        try await Fixture.wait { self.windows.count == 1 }
        let keepRunning = AppDelegate.keepRunning
        AppDelegate.keepRunning = { true }
        defer { AppDelegate.keepRunning = keepRunning }

        windows[0].performClose(nil)
        try await Fixture.wait { self.windows.isEmpty }
        try await Task.sleep(for: .seconds(1))
        try await openWithApp([])  // a click on the Dock icon
        try await Fixture.wait { self.windows.count == 1 }

        let first = try Fixture.imageFile(width: 64, height: 64), second = try Fixture.imageFile(width: 32, height: 32)
        defer { [first, second].forEach { try? FileManager.default.removeItem(at: $0) } }
        try await openWithApp([first])
        try await Fixture.wait { self.windows.map(\.title) == [first.lastPathComponent] }

        windows[0].performClose(nil)
        try await Fixture.wait { self.windows.isEmpty }
        try await openWithApp([second])
        try await Fixture.wait { self.windows.map(\.title) == [second.lastPathComponent] }
    }
}
