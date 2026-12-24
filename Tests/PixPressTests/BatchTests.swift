import PixCodecs
import PixWorkflow
import XCTest
@testable import PixPress

/// End-to-end checks of what the batch queue and the editor export do on disk.
final class BatchTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        // A JPEG and a PNG made with the codecs themselves.
        let image = PixCodecs.testImage(width: 320, height: 200)
        try PixCodecs.encode(image, settings: .defaults(for: .mozjpeg)).write(to: folder.appendingPathComponent("a.jpg"))
        try PixCodecs.encode(image, settings: .oxipng(.init())).write(to: folder.appendingPathComponent("sub/b.png"))
        try Data("not an image".utf8).write(to: folder.appendingPathComponent("sub/notes.txt"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func job(_ name: String, settings: ProcessSettings, output: OutputSettings, target: Int? = nil) -> BatchModel.Job {
        BatchModel.Job(id: UUID(), url: folder.appendingPathComponent(name), index: 3, settings: settings,
                       presetName: "Web", targetBytes: target, output: output)
    }

    func testProcessWritesIntoSubfolderWithTemplate() throws {
        var settings = ProcessSettings(encoder: .defaults(for: .webp))
        settings.resize.enabled = true
        settings.resize.mode = .fitWithin
        settings.resize.width = 160
        var output = OutputSettings()
        output.destination = .subfolder
        output.template = "{name}-{width}w-{preset}-{n}"

        let status = BatchModel.process(job("a.jpg", settings: settings, output: output))
        guard case .done(let url, let size) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(url.lastPathComponent, "a-160w-Web-003.webp")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Optimized")
        XCTAssertGreaterThan(size, 0)
        let decoded = try PixCodecs.decode(Data(contentsOf: url), as: .webp)
        XCTAssertEqual(decoded.width, 160)
        XCTAssertEqual(decoded.height, 100)
    }

    func testConflictPoliciesAndSourceProtection() {
        var output = OutputSettings()
        output.destination = .sameFolder
        output.conflict = .overwrite
        let png = ProcessSettings(encoder: .oxipng(.init()))

        // Same name, same folder, "overwrite": the original must survive under a new name.
        let status = BatchModel.process(job("sub/b.png", settings: png, output: output))
        guard case .done(let url, _) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(url.lastPathComponent, "b 2.png")

        output.conflict = .skip
        let again = BatchModel.process(job("sub/b.png", settings: png, output: output))
        XCTAssertEqual(again, .done(output: folder.appendingPathComponent("sub/b 3.png").standardizedFileURL,
                                    size: (try? Data(contentsOf: folder.appendingPathComponent("sub/b 3.png")).count) ?? -1),
                       "the source file itself is never a 'skip', it gets a new number")
    }

    func testTargetSizeAndFailure() {
        let output = OutputSettings()
        var custom = output
        custom.destination = .customFolder
        custom.customFolderPath = folder.appendingPathComponent("out").path
        let status = BatchModel.process(job("a.jpg", settings: .init(encoder: .defaults(for: .avif)),
                                            output: custom, target: 2_000))
        guard case .done(_, let size) = status else { return XCTFail("\(status)") }
        XCTAssertLessThanOrEqual(size, 2_000)

        let bad = BatchModel.process(job("sub/notes.txt", settings: .init(), output: custom))
        guard case .failed = bad else { return XCTFail("expected failure, got \(bad)") }
    }

    // MARK: The list

    private var run = BatchRun(settings: .init(encoder: .defaults(for: .webp)), output: OutputSettings())

    /// "Trash" is a folder here, so the tests leave the real one alone.
    @MainActor
    private func makeBatch(failingTrash: Bool = false) throws -> BatchModel {
        let trash = folder.appendingPathComponent(".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let batch = BatchModel(originals: folder.appendingPathComponent(".originals")) { url in
            if failingTrash { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
        batch.configuration = { self.run }
        return batch
    }

    private func names(_ path: String = "") throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(path).path)
            .filter { !$0.hasPrefix(".") })
    }

    private func data(_ path: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(path)) }

    @MainActor
    func testAddExpandsFoldersToImagesOnlyAndCompressesAtOnce() async throws {
        let batch = try makeBatch()
        batch.add([folder])
        XCTAssertEqual(Set(batch.items.map(\.name)), ["a.jpg", "b.png"])
        batch.add([folder.appendingPathComponent("a.jpg")])
        XCTAssertEqual(batch.items.count, 2, "no duplicates")
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(batch.finishedCount, 2)
        XCTAssertEqual(try names("Optimized"), ["a.webp"])
        XCTAssertEqual(try names("sub/Optimized"), ["b.webp"])
        XCTAssertFalse(batch.isOutdated)

        batch.clear()
        XCTAssertTrue(batch.items.isEmpty)
        batch.add([folder])
        XCTAssertEqual(Set(batch.items.map(\.name)), ["a.jpg", "b.png"], "our own output is not input")
        try await Fixture.wait { !batch.isRunning }
    }

    @MainActor
    func testRecompressReplacesThePreviousResult() async throws {
        run.output.destination = .sameFolder
        let batch = try makeBatch()
        batch.add([folder.appendingPathComponent("a.jpg")])
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try names(), ["a.jpg", "a.webp", "sub"])

        run.settings.encoder = .defaults(for: .avif)
        XCTAssertTrue(batch.isOutdated)
        batch.recompress()
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try names(), ["a.jpg", "a.avif", "sub"])

        batch.recompress()
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try names(), ["a.jpg", "a.avif", "sub"], "no numbered copies")
    }

    @MainActor
    func testReplaceOriginalThenRecompressFromTheUntouchedOriginal() async throws {
        let original = try data("a.jpg")
        run.output.destination = .sameFolder
        run.replaceOriginals = true
        let batch = try makeBatch()
        batch.add([folder.appendingPathComponent("a.jpg")])
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try names(), ["a.webp", "sub"], "a different name: the source is in the Trash")
        XCTAssertEqual(try data(".trash/a.jpg"), original)

        // Same name now: the result takes the original's place, and is made from the original, not from the WebP.
        run.settings.encoder = .defaults(for: .mozjpeg)
        for _ in 0..<2 {
            batch.recompress()
            try await Fixture.wait { !batch.isRunning }
            XCTAssertEqual(try names(), ["a.jpg", "sub"])
            let expected = try Pipeline.run(SourceImage.decodePixels(original, url: folder.appendingPathComponent("a.jpg")),
                                            settings: run.settings, targetBytes: nil).data
            XCTAssertEqual(try data("a.jpg"), expected)
        }

        // Option off again: the original comes back.
        run.replaceOriginals = false
        run.output.destination = .subfolder
        batch.recompress()
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try data("a.jpg"), original)
        XCTAssertEqual(try names("Optimized"), ["a.jpg"])
    }

    @MainActor
    func testReplaceNeverCostsAnotherFile() async throws {
        run.output.destination = .sameFolder
        run.output.conflict = .overwrite
        run.replaceOriginals = true
        try Data("precious".utf8).write(to: folder.appendingPathComponent("a.webp"))
        let batch = try makeBatch()
        batch.add([folder.appendingPathComponent("a.jpg")])
        try await Fixture.wait { !batch.isRunning }
        XCTAssertEqual(try data("a.webp"), Data("precious".utf8))
        XCTAssertEqual(try names(), ["a.webp", "a 2.webp", "sub"])
    }

    @MainActor
    func testOriginalStaysWhenItCannotBeTrashed() async throws {
        let original = try data("a.jpg")
        run.output.destination = .sameFolder
        run.settings.encoder = .defaults(for: .mozjpeg)
        run.replaceOriginals = true
        let batch = try makeBatch(failingTrash: true)
        batch.add([folder.appendingPathComponent("a.jpg")])
        try await Fixture.wait { !batch.isRunning }
        guard case .failed = batch.items[0].status else { return XCTFail("\(batch.items[0].status)") }
        XCTAssertEqual(try data("a.jpg"), original)
        XCTAssertEqual(try names(), ["a.jpg", "sub"])
    }

    func testUppercaseExtensionIsStillTheSource() throws {
        let source = folder.appendingPathComponent("a.JPG")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("a.jpg"), to: source)
        let original = try Data(contentsOf: source)
        var output = OutputSettings()
        output.destination = .sameFolder
        output.conflict = .overwrite
        let status = BatchModel.process(job("a.JPG", settings: .init(encoder: .defaults(for: .mozjpeg)), output: output))
        guard case .done = status else { return XCTFail("\(status)") }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    @MainActor
    func testScreenOptionsDecideTheOutput() {
        let settings = AppSettings()
        let saved = (settings.output, settings.batchFolderPath, settings.batchReplacesOriginals, settings.batchPresetID)
        defer {
            (settings.output, settings.batchFolderPath, settings.batchReplacesOriginals, settings.batchPresetID) = saved
        }
        settings.output = OutputSettings()
        settings.batchFolderPath = nil
        settings.batchReplacesOriginals = false
        XCTAssertEqual(settings.batchOutput.destination, .subfolder)
        settings.batchReplacesOriginals = true
        XCTAssertEqual(settings.batchOutput.destination, .sameFolder)
        settings.batchFolderPath = "/tmp/out"
        XCTAssertEqual(settings.batchOutput.destination, .customFolder)
        XCTAssertEqual(settings.batchOutput.customFolderPath, "/tmp/out")

        settings.batchPresetID = UUID()  // deleted
        XCTAssertEqual(BatchRun(settings: settings, library: .starter)?.presetName, PresetLibrary.starter.presets[0].name)
        XCTAssertNil(BatchRun(settings: settings, library: PresetLibrary()))
    }

    @MainActor
    func testBatchSnapshots() async throws {
        let settings = AppSettings(), store = PresetStore()
        let batch = try makeBatch()
        func snapshot(_ name: String) throws {
            let size = CGSize(width: 980, height: 480)
            let view = BatchView(batch: batch, settings: settings, store: store)
                .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)
                .environment(\.controlActiveState, .key)  // accent buttons are grey in an inactive window
            let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try SnapshotTests.render(view, size: size).write(to: out)
            print("SNAPSHOT \(out.path)")
        }
        try snapshot("pixpress-batch-empty.png")
        batch.add([folder, folder.appendingPathComponent("sub/notes.txt")])
        try await Fixture.wait { !batch.isRunning }
        try snapshot("pixpress-batch.png")
        run.settings.encoder = .defaults(for: .avif)
        try snapshot("pixpress-batch-outdated.png")
    }
}
