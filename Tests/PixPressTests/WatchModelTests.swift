import PixCodecs
import PixWorkflow
import SwiftUI
import XCTest
@testable import PixPress

/// Watched folders on disk, with the real loop, file events and encoders.
@MainActor
final class WatchModelTests: XCTestCase {
    private var root: URL!
    private var inbox: URL!
    private var model: WatchModel!
    private let preset = Preset(name: "Web", settings: ProcessSettings(encoder: .defaults(for: .webp)))

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressWatch-\(UUID().uuidString)")
        inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        model = makeModel()
    }

    override func tearDown() async throws {
        model.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> WatchModel {
        let m = WatchModel(directory: root.appendingPathComponent("support"), settle: 0.3)
        m.preset = { [preset] in $0 == preset.id ? preset : nil }
        return m
    }

    private func png(_ size: Int = 64) throws -> Data {
        try PixCodecs.encode(PixCodecs.testImage(width: size, height: size), settings: .oxipng(.init()))
    }

    private func files(_ folder: String = "Optimized") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: inbox.appendingPathComponent(folder).path)) ?? []).sorted()
    }

    /// Long enough for several scans.
    private func idle() async throws { try await Task.sleep(for: .seconds(1.5)) }

    func testNewFilesAreProcessedOnceAndExistingOnesOnRequest() async throws {
        try png().write(to: inbox.appendingPathComponent("old.png"))
        model.start()
        XCTAssertTrue(model.add(inbox, presetID: preset.id))
        XCTAssertFalse(model.add(inbox, presetID: preset.id), "no duplicates")
        try await idle()
        XCTAssertEqual(files(), [], "what was there stays untouched")

        try png().write(to: inbox.appendingPathComponent("new.png"))
        try await Fixture.wait { self.files() == ["new.webp"] }
        try await idle()
        XCTAssertEqual(files(), ["new.webp"], "once")
        XCTAssertEqual(model.activity.count, 1)

        model.processExisting(model.folders[0].id)
        try await Fixture.wait { self.files().contains("old.webp") }
        try await idle()
        XCTAssertEqual(files(), ["new.webp", "old.webp"], "what was done is not done again")

        let view = WatchView(watch: model, store: PresetStore(), settings: AppSettings())
            .frame(width: 1100, height: 560).environment(\.colorScheme, .dark)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-watch.png")
        try SnapshotTests.render(view, size: CGSize(width: 1100, height: 560)).write(to: out)
    }

    func testOutputNextToTheOriginalIsNeverInput() async throws {
        var output = OutputSettings()
        output.destination = .sameFolder
        model.start()
        model.add(inbox, presetID: preset.id)
        var folder = model.folders[0]
        folder.output = output
        folder.includeSubfolders = true
        model.update(folder)
        try await idle()
        try png().write(to: inbox.appendingPathComponent("a.png"))
        try await Fixture.wait { self.files(".").contains("a.webp") }
        try await idle()
        XCTAssertEqual(files("."), ["a.png", "a.webp"])
    }

    func testReplaceNeverTouchesFilesPixPressDidNotMake() async throws {
        var output = OutputSettings()
        output.destination = .sameFolder
        output.conflict = .overwrite
        model.start()
        model.add(inbox, presetID: preset.id)
        var folder = model.folders[0]
        folder.output = output
        model.update(folder)
        let mine = Data("my own picture".utf8)
        try mine.write(to: inbox.appendingPathComponent("a.webp"))
        try await idle()
        try png().write(to: inbox.appendingPathComponent("a.png"))
        try await Fixture.wait { self.files(".").contains("a 2.webp") }
        XCTAssertEqual(try Data(contentsOf: inbox.appendingPathComponent("a.webp")), mine)
    }

    func testAFileStillBeingWrittenIsNotReadHalfway() async throws {
        model.start()
        model.add(inbox, presetID: preset.id)
        try await idle()
        for (name, data) in [("slow.png", try png(256)),
                             ("slow.jpg", try PixCodecs.encode(PixCodecs.testImage(width: 256, height: 256),
                                                               settings: .defaults(for: .mozjpeg)))] {
            let stem = (name as NSString).deletingPathExtension
            let url = inbox.appendingPathComponent(name)
            // Half the file, then a pause much longer than the settle time (a stalled download).
            try data.prefix(data.count / 2).write(to: url)
            try await Fixture.wait { self.model.activity.contains { $0.url.lastPathComponent == name } }
            XCTAssertFalse(files().contains { $0.hasPrefix(stem) }, "half of \(name) was used")
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: data.suffix(from: data.count / 2))
            try handle.close()
            try await Fixture.wait { self.files() == ["\(stem).webp"] }
            XCTAssertEqual(model.activity.filter { $0.url.lastPathComponent == name }.count, 1, "the failure line is gone")
            try FileManager.default.removeItem(at: inbox.appendingPathComponent("Optimized"))
        }
    }

    func testFilesAddedWhilePausedOrClosedArePickedUp() async throws {
        model.start()
        model.add(inbox, presetID: preset.id)
        try await idle()
        model.stop()
        XCTAssertFalse(model.isActive)
        try png().write(to: inbox.appendingPathComponent("later.png"))

        model = makeModel()  // a new launch
        XCTAssertEqual(model.folders.map(\.path), [inbox.standardizedFileURL.path])
        model.start()
        XCTAssertTrue(model.isActive)
        try await Fixture.wait { self.files() == ["later.webp"] }

        var folder = model.folders[0]
        folder.enabled = false
        model.update(folder)
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(model.status(of: folder), .paused)
        try png().write(to: inbox.appendingPathComponent("paused.png"))
        try await idle()
        XCTAssertEqual(files(), ["later.webp"])
        folder.enabled = true
        model.update(folder)
        try await Fixture.wait { self.files() == ["later.webp", "paused.webp"] }
    }

    func testMissingPresetAndMissingFolder() async throws {
        model.start()
        model.add(inbox, presetID: UUID())
        XCTAssertEqual(model.status(of: model.folders[0]), .needsPreset)
        model.add(root.appendingPathComponent("gone"), presetID: preset.id)
        try await Fixture.wait { self.model.status(of: self.model.folders[1]) == .unavailable }
    }

    func testManyFilesWithTheSameNameAllGetTheirOwnOutput() async throws {
        model.concurrency = { 4 }
        model.start()
        model.add(inbox, presetID: preset.id)
        try await idle()
        let image = PixCodecs.testImage(width: 32, height: 32)
        try png(32).write(to: inbox.appendingPathComponent("x.png"))
        try PixCodecs.encode(image, settings: .defaults(for: .mozjpeg)).write(to: inbox.appendingPathComponent("x.jpg"))
        try PixCodecs.encode(image, settings: .qoi).write(to: inbox.appendingPathComponent("x.qoi"))
        try await Fixture.wait { self.files().count == 3 }
        XCTAssertEqual(files(), ["x 2.webp", "x 3.webp", "x.webp"])
    }
}
